using AirLane.Services.Devices;
using LocalSendDotNet;
using Microsoft.Extensions.Logging;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Automation;

/// <summary>
/// 截图监视发送协调器（0.2b 第 2 项，对齐 macOS 截图同步语义）：
/// Screenshots 目录出现新截图即自动发送给设置的唯一目标设备；目标必须在线且在
/// 信任列表中，否则拒发并记诊断日志（单设备选择器没有 broadcast 选项，语义上
/// 等价 macOS 的 broadcast 拒发防御）。命中对端 PIN 保护时凭设备级 PIN 直通，
/// 保存值被拒即作废该设备记忆（I1），未配置或被拒由 PeerPinNotice 节流提示
/// （D7，成功后清键可再提醒）。
/// </summary>
sealed class AutoScreenshotSync
{
    private readonly Func<string, bool> _isTrustedFingerprint;
    private readonly Func<string, string?> _getDevicePin;
    private readonly Func<IntlAccessor>? _getIntl;
    private readonly ScreenshotDirectoryWatcher _watcher = new();

    public AutoScreenshotSync(
        Func<string, bool>? isTrustedFingerprint = null,
        Func<string, string?>? getDevicePin = null,
        Func<IntlAccessor>? getIntl = null)
    {
        _isTrustedFingerprint = isTrustedFingerprint ?? TrustedDeviceStore.Contains;
        _getDevicePin = getDevicePin ?? TrustedDeviceStore.GetPin;
        _getIntl = getIntl;
    }

    /// <summary>目标判定结果：trusted 且在线才放行。</summary>
    public enum ScreenshotTargetDecision
    {
        Ready,
        Disabled,
        NoTargetConfigured,
        TargetOffline,
        TargetNotTrusted,
    }

    public sealed record ScreenshotTarget(
        ScreenshotTargetDecision Decision,
        LocalSendDevice? Device = null);

    /// <summary>目标校验（测试直接驱动）：单设备、必须 trusted；空目标/离线/不信任都拒发。</summary>
    public ScreenshotTarget ResolveTarget(AppSettings settings, IReadOnlyList<LocalSendDevice> devices)
    {
        if (!settings.ScreenshotSyncEnabled)
            return new(ScreenshotTargetDecision.Disabled);

        var fingerprint = settings.ScreenshotSyncTargetFingerprint;
        if (string.IsNullOrWhiteSpace(fingerprint))
            return new(ScreenshotTargetDecision.NoTargetConfigured);

        var device = devices.FirstOrDefault(
            candidate => candidate.Fingerprint.Equals(fingerprint, StringComparison.OrdinalIgnoreCase));
        if (device is null)
            return new(ScreenshotTargetDecision.TargetOffline);

        if (!_isTrustedFingerprint(device.Fingerprint))
            return new(ScreenshotTargetDecision.TargetNotTrusted);

        return new(ScreenshotTargetDecision.Ready, device);
    }

    /// <summary>随 node session 生命周期运行；读最新设置，开关即时生效。</summary>
    public async Task WatchAsync(LocalSendNode node, CancellationToken cancellationToken)
    {
        var directory = ScreenshotDirectoryWatcher.DefaultScreenshotsDirectory();
        if (directory is null)
        {
            AppDiagnostics.Write(
                LogLevel.Information,
                "screenshot-sync",
                "No screenshot directory found; screenshot sync stays idle until the OS creates one.");
            return;
        }

        _watcher.OnScreenshot = path => SendScreenshotAsync(node, path, cancellationToken);
        if (!_watcher.Start(directory))
            return;

        try
        {
            await Task.Delay(Timeout.Infinite, cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
        }
        finally
        {
            _watcher.Stop();
        }
    }

    internal async Task SendScreenshotAsync(LocalSendNode node, string path, CancellationToken cancellationToken)
    {
        try
        {
            var settings = AppSettingsStore.Load();
            var target = ResolveTarget(settings, node.GetDevices());
            switch (target.Decision)
            {
                case ScreenshotTargetDecision.Disabled:
                    return;
                case ScreenshotTargetDecision.NoTargetConfigured:
                case ScreenshotTargetDecision.TargetOffline:
                    AppDiagnostics.Write(
                        LogLevel.Warning,
                        "screenshot-sync",
                        "New screenshot not sent: choose one online target device in settings.");
                    return;
                case ScreenshotTargetDecision.TargetNotTrusted:
                    // 对齐 macOS 拒发警告：必须选择一台受信任设备才自动发送。
                    AppDiagnostics.Write(
                        LogLevel.Warning,
                        "screenshot-sync",
                        "New screenshot not sent: the target device is not in the trusted device list.");
                    return;
            }

            var item = new SendFileItem(path);
            var items = (SendItem[])[item];
            // 设备级 PIN 自动携带（D7）：后台动作无输入机会，命中对端 PIN 保护时
            // 凭保存值直通；未配置或被拒由 PeerPinNotice 节流提示。
            var devicePin = _getDevicePin(target.Device!.Fingerprint);
            var outcome = await node.SendAsync(
                target.Device!,
                items,
                new SendOptions { Pin = devicePin, ComputeSha256 = settings.VerifyChecksumsOnSend },
                progress: null,
                cancellationToken).ConfigureAwait(false);
            var result = CoreTransferOutcomeMapper.Map(outcome);
            if (result is OutgoingTransferResult.PinRequired pinRequired)
            {
                // 跳过该目标＋可见提示（不静默）：同目标窗口期内只提示一次。
                // 分类依据：截图同步 PIN 拒收提示属剪贴板同步分类（设备间
                // 自动链路的提示面）。
                AppDiagnostics.Write(
                    LogLevel.Warning,
                    "screenshot-sync",
                    $"Screenshot was rejected: PIN required (invalid={pinRequired.InvalidPin}).");
                // 保存值被拒（I1）：自动链路无输入面，作废该设备 PIN 记忆——
                // 错值不再被后续发送携带；未配置被拒无记忆可作废。
                if (pinRequired.InvalidPin && TrustedDeviceStore.GetPin(target.Device!.Fingerprint) is not null)
                    TrustedDeviceStore.SetPin(target.Device!.Fingerprint, null);
                if (NotificationGate.CanShow(settings, NotificationCategory.ClipboardSync))
                    PeerPinNotice.NotifyOnce(_getIntl, target.Device!.Fingerprint, target.Device!.Alias, savedPinRejected: devicePin is not null);
                return;
            }

            if (result is OutgoingTransferResult.Completed)
            {
                // 成功即重置该设备去抖键（I3）：下次被拒可再提醒。
                PeerPinNotice.Reset(target.Device!.Fingerprint);
            }

            AppDiagnostics.Write(
                result is OutgoingTransferResult.Completed ? LogLevel.Information : LogLevel.Warning,
                "screenshot-sync",
                result is OutgoingTransferResult.Completed
                    ? "Screenshot sent to the target device."
                    : $"Screenshot to the target device did not complete: {result.GetType().Name}.");
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Could not send a screenshot", exception);
        }
    }
}
