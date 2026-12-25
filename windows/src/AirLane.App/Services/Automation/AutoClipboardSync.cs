using AirLane.Services.Devices;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.Extensions.Logging;
using Microsoft.UI.Reactor.Localization;
using static AirLane.Services.Transfers.TransferPresentation;

namespace AirLane.Services.Automation;

/// <summary>
/// 剪贴板持续同步协调器（对齐 macOS 剪贴板同步语义）：用户复制的文本/图片
/// 按设置里的目标设备列表逐台静默发送（无信任限定，空目标静默）；图片走
/// 64MB 预检（超限不发并通知）与 PNG 负载（clipboard.png）。无人值守链路
/// 受 <see cref="AutoSyncBackoffGate"/> 目标级退避约束（连续失败达阈值暂停，
/// 手动发送成功解除）。接收侧内容接受后经 <see cref="AutoClipboardSyncGateway"/>
/// 写回本机剪贴板并抑制本次变化。发送器与通知器以委托注入（测试 fake，
/// 生产走 node 与应用通知）。
/// </summary>
sealed class AutoClipboardSync(
    Func<IntlAccessor>? getIntl = null,
    Func<LocalSendDevice, IReadOnlyList<SendItem>, bool, CancellationToken, Task<bool>>? sendToDevice = null,
    Action? notifyImageTooLarge = null,
    Func<string, string?>? getDevicePin = null)
{
    private readonly ClipboardWatcher _watcher = new(new WindowsClipboardProbe());
    private readonly Func<IntlAccessor>? _getIntl = getIntl;
    private readonly Action? _notifyImageTooLarge = notifyImageTooLarge;
    private readonly Func<string, string?> _getDevicePin = getDevicePin ?? TrustedDeviceStore.GetPin;

    /// <summary>随 node session 生命周期运行（绑定写回网关）；每轮读最新设置，开关即时生效。</summary>
    public async Task WatchAsync(LocalSendNode node, CancellationToken cancellationToken)
    {
        var sender = sendToDevice ?? ((device, items, verifyChecksums, token) =>
            SendItemsToDeviceAsync(node, device, items, verifyChecksums, token, _getDevicePin, _getIntl));
        // 无人值守发送链脱离轮询循环派发（对齐 macOS 回调内分离 Task 先例）：
        // 轮询节奏不被目标会话时长拖住（队列积压时逐台 await 会令剪贴板变化
        // 错过轮询窗），成败记账在链内逐目标完成。
        _watcher.OnNewText = text =>
        {
            _ = SendTextToTargetsAsync(sender, node, text, cancellationToken);
            return Task.CompletedTask;
        };
        _watcher.OnNewImage = image =>
        {
            _ = SendImageToTargetsAsync(sender, node, image, cancellationToken);
            return Task.CompletedTask;
        };
        AutoClipboardSyncGateway.Bind(_watcher);
        try
        {
            await _watcher.RunAsync(cancellationToken).ConfigureAwait(false);
        }
        finally
        {
            AutoClipboardSyncGateway.Bind(null);
        }
    }

    /// <summary>目标解析：设置指纹列表 ∩ 在线设备（fingerprint 比对忽略大小写），保持设置顺序。</summary>
    public static IReadOnlyList<LocalSendDevice> ResolveTargets(
        AppSettings settings,
        IReadOnlyList<LocalSendDevice> devices)
    {
        if (settings.ClipboardSyncTargetFingerprints.Count == 0 || devices.Count == 0)
            return [];

        var byFingerprint = devices.ToDictionary(
            static device => device.Fingerprint,
            static device => device,
            StringComparer.OrdinalIgnoreCase);
        return settings.ClipboardSyncTargetFingerprints
            .Where(byFingerprint.ContainsKey)
            .Select(fingerprint => byFingerprint[fingerprint])
            .ToArray();
    }

    /// <summary>接收侧文本写回入口（overlay 文本接受后调用）；watcher 未运行时仍写板（无监听即无回环）。</summary>
    public static Task WriteBackReceivedTextAsync(string text) =>
        AutoClipboardSyncGateway.WriteBackAsync(text);

    /// <summary>
    /// 接收侧图片写回入口（PNG 负载，gif/bmp 等已在调用侧归一）；带序列号抑制。
    /// 返回是否写板成功（失败由调用方通知 ClipboardImageWriteFailed）。
    /// </summary>
    public static Task<bool> WriteBackReceivedImageAsync(byte[] png) =>
        AutoClipboardSyncGateway.WriteBackImageAsync(png);

    private async Task SendTextToTargetsAsync(
        Func<LocalSendDevice, IReadOnlyList<SendItem>, bool, CancellationToken, Task<bool>> sender,
        LocalSendNode node,
        string text,
        CancellationToken cancellationToken)
    {
        try
        {
            var settings = AppSettingsStore.Load();
            if (node.State != LocalSendNodeState.Running)
                return;

            await SendTextAsync(
                    sender,
                    ResolveTargets(settings, node.GetDevices()),
                    settings,
                    text,
                    cancellationToken)
                .ConfigureAwait(false);
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Could not sync clipboard text to target devices", exception);
        }
    }

    /// <summary>
    /// 文本自动同步决策与逐台发送（测试直接驱动，与 SendImageAsync 同形态）：
    /// 开关关闭静默不发；无目标静默（与 macOS 一致，仅诊断日志）；负载形态
    /// clipboard.txt / text/plain（双端自动同步统一约定）；逐台独立尝试，
    /// 单台失败不阻断其余目标（对齐 macOS 逐组 Task 语义）。逐台发送前经
    /// 退避闸检查：连续失败达阈值的目标跳过（诊断日志），全部暂停时整轮
    /// 静默；发送结局逐目标记账（成功归零、失败/取消推进计数）。
    /// </summary>
    internal static async Task SendTextAsync(
        Func<LocalSendDevice, IReadOnlyList<SendItem>, bool, CancellationToken, Task<bool>> sender,
        IReadOnlyList<LocalSendDevice> targets,
        AppSettings settings,
        string text,
        CancellationToken cancellationToken)
    {
        if (!settings.ClipboardSyncEnabled)
            return;

        if (targets.Count == 0)
        {
            AppDiagnostics.Write(
                LogLevel.Information,
                "clipboard-sync",
                "Clipboard text changed but no target device is online; nothing sent.");
            return;
        }

        // 全暂停预检（对齐 macOS）：所有目标都处于连续失败暂停中时整轮静默，
        // 不进发送管道；任一目标手动发送成功即恢复。
        if (targets.All(static device => AutoSyncBackoffGate.IsSuppressed(device.Fingerprint)))
        {
            AppDiagnostics.Write(
                LogLevel.Information,
                "clipboard-sync",
                "Clipboard text auto sync is paused: every target is suppressed after consecutive failures; send once manually to restore.");
            return;
        }

        foreach (var device in targets)
        {
            if (cancellationToken.IsCancellationRequested)
                return;

            // 目标级退避（对齐 macOS isSuppressed 过滤）：连续失败达阈值的
            // 目标本轮跳过，其余目标照常。
            if (AutoSyncBackoffGate.IsSuppressed(device.Fingerprint))
            {
                AppDiagnostics.Write(
                    LogLevel.Information,
                    "clipboard-sync",
                    $"Clipboard text auto sync to {device.Alias} is suppressed after consecutive failures; skipped until a manual send restores it.");
                continue;
            }

            var items = (SendItem[])[new SendTextItem(text, "clipboard.txt")];
            var completed = await SendToTargetAsync(sender, device, items, settings.VerifyChecksumsOnSend, cancellationToken)
                .ConfigureAwait(false);
            if (completed)
                AutoSyncBackoffGate.RecordSuccess(device.Fingerprint);
            else
                AutoSyncBackoffGate.RecordFailure(device.Fingerprint);
        }
    }

    /// <summary>
    /// 单目标发送结局观测（文本/图片分支共用）：委托正常返回即以其结论为
    /// 准；取消（OperationCanceledException）按未完成收口——对齐 macOS
    /// 「取消按失败计」，用户取消自动同步卡片即停止向该目标自动发送的信号。
    /// </summary>
    private static async Task<bool> SendToTargetAsync(
        Func<LocalSendDevice, IReadOnlyList<SendItem>, bool, CancellationToken, Task<bool>> sender,
        LocalSendDevice device,
        IReadOnlyList<SendItem> items,
        bool verifyChecksums,
        CancellationToken cancellationToken)
    {
        try
        {
            return await sender(device, items, verifyChecksums, cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            return false;
        }
    }

    private async Task SendImageToTargetsAsync(
        Func<LocalSendDevice, IReadOnlyList<SendItem>, bool, CancellationToken, Task<bool>> sender,
        LocalSendNode node,
        byte[] image,
        CancellationToken cancellationToken)
    {
        try
        {
            var settings = AppSettingsStore.Load();
            if (node.State != LocalSendNodeState.Running)
                return;

            var targets = ResolveTargets(settings, node.GetDevices());
            await SendImageAsync(
                    sender,
                    targets,
                    settings,
                    image,
                    _notifyImageTooLarge is { } injected ? injected : NotifyImageTooLarge,
                    cancellationToken)
                .ConfigureAwait(false);
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Could not sync clipboard image to target devices", exception);
        }
    }

    /// <summary>
    /// 图片自动同步决策与逐台发送（测试直接驱动）：开关关闭静默不发；超限
    /// 不发并触发通知；目标逐台独立尝试，单台失败不阻断。退避闸与文本分支
    /// 同口径：全暂停整轮静默、暂停目标逐台跳过、结局逐目标记账。
    /// </summary>
    internal static async Task SendImageAsync(
        Func<LocalSendDevice, IReadOnlyList<SendItem>, bool, CancellationToken, Task<bool>> sender,
        IReadOnlyList<LocalSendDevice> targets,
        AppSettings settings,
        byte[] image,
        Action notifyImageTooLarge,
        CancellationToken cancellationToken)
    {
        if (!settings.ClipboardImageSyncEnabled)
            return;

        // 发送侧预检（与接收判定共用常量，双端同值）：超限不发并通知。
        // 分类依据：超限预检提示属剪贴板同步分类（发送侧预检面）。
        if (image.Length > ClipboardImageByteLimit)
        {
            if (NotificationGate.CanShow(settings, NotificationCategory.ClipboardSync))
                notifyImageTooLarge();
            return;
        }

        if (targets.Count == 0)
        {
            AppDiagnostics.Write(
                LogLevel.Information,
                "clipboard-sync",
                "Clipboard image changed but no target device is online; nothing sent.");
            return;
        }

        // 全暂停预检：与文本分支同口径。
        if (targets.All(static device => AutoSyncBackoffGate.IsSuppressed(device.Fingerprint)))
        {
            AppDiagnostics.Write(
                LogLevel.Information,
                "clipboard-sync",
                "Clipboard image auto sync is paused: every target is suppressed after consecutive failures; send once manually to restore.");
            return;
        }

        foreach (var device in targets)
        {
            if (cancellationToken.IsCancellationRequested)
                return;

            if (AutoSyncBackoffGate.IsSuppressed(device.Fingerprint))
            {
                AppDiagnostics.Write(
                    LogLevel.Information,
                    "clipboard-sync",
                    $"Clipboard image auto sync to {device.Alias} is suppressed after consecutive failures; skipped until a manual send restores it.");
                continue;
            }

            var items = (SendItem[])[BuildClipboardImageItem(image)];
            var completed = await SendToTargetAsync(sender, device, items, settings.VerifyChecksumsOnSend, cancellationToken)
                .ConfigureAwait(false);
            if (completed)
                AutoSyncBackoffGate.RecordSuccess(device.Fingerprint);
            else
                AutoSyncBackoffGate.RecordFailure(device.Fingerprint);
        }
    }

    /// <summary>图片负载形态：单文件 clipboard.png / image/png（双端自动同步统一约定）。</summary>
    internal static SendStreamItem BuildClipboardImageItem(byte[] image) => new(
        "clipboard.png",
        image.Length,
        _ => ValueTask.FromResult<Stream>(new MemoryStream(image, writable: false)),
        "image/png");

    private void NotifyImageTooLarge()
    {
        // 分类门控在上游 SendImageAsync 预检处（剪贴板同步分类），此处只出文案。
        if (_notifyImageTooLarge is { } injected)
        {
            injected();
            return;
        }

        try
        {
            if (_getIntl is not { } resolve)
                return;
            var t = resolve();
            AppNotificationService.Show(
                t.Message(new("App", "ClipboardImage")),
                t.Message(new("App", "ImageTooLargeToSync")),
                "clipboard-image-too-large");
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not show the clipboard-image-too-large notification", exception);
        }
    }

    /// <summary>
    /// 单目标静默发送编排；返回会话是否完成（Completed=true，其余终态与
    /// 取消=false）。会合点：work 终局经 TaskCompletionSource 回传给 await
    /// 方——无人值守退避闸逐目标记账的数据源；任何终局路径（work 收尾、
    /// 排队期取消移除）都恰好落定一次（TrySetResult 幂等）。
    /// </summary>
    internal static async Task<bool> SendItemsToDeviceAsync(
        LocalSendNode node,
        LocalSendDevice device,
        IReadOnlyList<SendItem> items,
        bool verifyChecksums,
        CancellationToken cancellationToken,
        Func<string, string?>? getDevicePin,
        Func<IntlAccessor>? getIntl)
    {
        // 静默后台会话同样进共享队列（K 全局约束）与传输列表区（不进焦点行）。
        var transferId = Guid.NewGuid();
        var summary = items is [var item] ? item.FileName : items.Count.ToString();
        OutgoingQueueTicket? sessionTicket = null;
        var completion = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);

        var ticket = OutgoingTransferQueue.Shared.Submit(async session =>
        {
            sessionTicket = session;
            var cancellation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            var completed = false;
            // 设备级 PIN 自动携带（D7）：后台动作无输入机会，命中对端 PIN 保护时
            // 凭保存值直通；未配置或被拒由 PeerPinNotice 节流提示。
            var devicePin = getDevicePin?.Invoke(device.Fingerprint);
            try
            {
                // 进行中取消：本地 token 中断（node 内部 POST /cancel）。
                OutgoingTransferQueue.Shared.RegisterCancelHandler(
                    session,
                    () => cancellation.CancelAsync());

                var progress = new Progress<TransferProgress>(value =>
                    OutgoingTransferListStore.Upsert(new OutgoingTransferRow(
                        transferId,
                        device.Alias,
                        summary,
                        value.State,
                        value.BytesTransferred,
                        value.TotalBytes,
                        IsQueued: false,
                        Cancel: () => OutgoingTransferQueue.Shared.Cancel(session))));
                var outcome = await node.SendAsync(
                    device,
                    items,
                    new SendOptions { Pin = devicePin, ComputeSha256 = verifyChecksums },
                    progress,
                    cancellation.Token).ConfigureAwait(false);
                var result = CoreTransferOutcomeMapper.Map(outcome);
                if (result is OutgoingTransferResult.Completed)
                {
                    completed = true;
                    // 成功即重置该设备去抖键（I3）：下次被拒可再提醒。
                    PeerPinNotice.Reset(device.Fingerprint);
                    AppDiagnostics.Write(
                        LogLevel.Information,
                        "clipboard-sync",
                        "Clipboard content sent to the target device.");
                }
                else if (result is OutgoingTransferResult.PinRequired pinRequired)
                {
                    // 跳过该目标＋可见提示（不静默）：同目标窗口期内只提示一次。
                    // 分类依据：剪贴板同步 PIN 拒收提示属剪贴板同步分类。
                    AppDiagnostics.Write(
                        LogLevel.Warning,
                        "clipboard-sync",
                        $"Clipboard content was rejected: PIN required (invalid={pinRequired.InvalidPin}).");
                    // 保存值被拒（I1）：自动链路无输入面，作废该设备 PIN 记忆——
                    // 错值不再被后续发送携带；未配置被拒无记忆可作废。
                    if (pinRequired.InvalidPin && TrustedDeviceStore.GetPin(device.Fingerprint) is not null)
                        TrustedDeviceStore.SetPin(device.Fingerprint, null);
                    if (NotificationGate.CanShow(AppSettingsStore.Load(), NotificationCategory.ClipboardSync))
                        PeerPinNotice.NotifyOnce(getIntl, device.Fingerprint, device.Alias, savedPinRejected: devicePin is not null);
                }
                else
                {
                    AppDiagnostics.Write(
                        LogLevel.Warning,
                        "clipboard-sync",
                        $"Clipboard content did not complete: {result.GetType().Name}.");
                }
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                AppDiagnostics.Report("Could not send clipboard content", exception);
            }
            catch (OperationCanceledException)
            {
                // 取消/中断按未完成收口（退避闸口径：取消按失败计）。
            }
            finally
            {
                completion.TrySetResult(completed);
                cancellation.Dispose();
                OutgoingTransferListStore.Remove(transferId);
            }
        });

        // 行发布在 Submit 之后：取消闭包持有已签发的 ticket；queued 分档
        // 取消时行由本地终态移除（work 未运行，终态清理不会发生），会合点
        // 就地收口，await 方不悬挂。
        OutgoingTransferListStore.Upsert(new OutgoingTransferRow(
            transferId,
            device.Alias,
            summary,
            TransferState.Preparing,
            0,
            TotalBytes: 0,
            IsQueued: true,
            Cancel: () =>
            {
                var outcome = OutgoingTransferQueue.Shared.Cancel(sessionTicket ?? ticket);
                if (outcome == OutgoingCancelOutcome.RemovedFromQueue)
                {
                    OutgoingTransferListStore.Remove(transferId);
                    completion.TrySetResult(false);
                }
            }));

        return await completion.Task.ConfigureAwait(false);
    }
}

/// <summary>
/// 当前活跃 watcher 的静态网关（参照 TrayFlyoutStore 的委托模式）：
/// UI 侧（IncomingTransferOverlay）不持有 node session 对象也能触发带抑制的写回。
/// </summary>
static class AutoClipboardSyncGateway
{
    private static readonly Lock Gate = new();
    private static ClipboardWatcher? _active;

    public static void Bind(ClipboardWatcher? watcher)
    {
        lock (Gate)
            _active = watcher;
    }

    public static async Task WriteBackAsync(string text)
    {
        ClipboardWatcher? watcher;
        lock (Gate)
            watcher = _active;

        // 未绑定时（node 未运行）退化为普通写板：无监听即无回环风险。
        var copied = watcher is null
            ? await new WindowsClipboardProbe().TrySetTextAsync(text).ConfigureAwait(false)
            : await watcher.WriteBackAsync(text).ConfigureAwait(false);
        if (!copied)
            AppDiagnostics.Write(
                LogLevel.Warning,
                "clipboard-sync",
                "Could not write received text back to the clipboard.");
    }

    /// <summary>图片写回（PNG 负载）：未绑定时退化直写；返回是否写板成功。</summary>
    public static async Task<bool> WriteBackImageAsync(byte[] png)
    {
        ClipboardWatcher? watcher;
        lock (Gate)
            watcher = _active;

        return watcher is null
            ? await new WindowsClipboardProbe().TrySetImageAsync(png).ConfigureAwait(false)
            : await watcher.WriteBackImageAsync(png).ConfigureAwait(false);
    }
}
