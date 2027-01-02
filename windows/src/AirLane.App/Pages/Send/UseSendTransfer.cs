using System.Collections.Concurrent;
using AirLane.Models;
using AirLane.Services.Automation;
using AirLane.Services.Devices;
using AirLane.Services.Platform;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using static AirLane.Services.Transfers.TransferPresentation;

namespace AirLane.Pages.Send;

sealed record SendTransferController(
    bool IsSending,
    Func<LocalSendDevice, string?, string?, Task> StartAsync,
    Func<LocalSendDevice, string?, string?, IReadOnlyList<SelectedSendItem>, Task> StartItemsAsync,
    Func<IReadOnlyList<LocalSendDevice>, Task> StartBroadcastAsync,
    /// <summary>多选群发（发送到已选 N 台）：每台独立标准会话经队列并行。</summary>
    Func<IReadOnlyList<LocalSendDevice>, Task> StartSelectedAsync,
    Func<bool> IsBusy);

static class SendTransferHooks
{
    public static SendTransferController UseSendTransfer(
        this RenderContext context,
        LocalSendNode? node,
        AppRuntimeState runtime,
        IReadOnlyList<SelectedSendItem> selectedItems,
        Action<Func<IReadOnlyList<SelectedSendItem>, IReadOnlyList<SelectedSendItem>>> updateSelectedItems,
        bool keepItemsForMultipleReceivers,
        bool verifyChecksums,
        Action<OutgoingTransferViewState?> setTransferOverlay,
        Action<string> setPickerMessage,
        Action<string?> setRecentManualAddress,
        IntlAccessor t)
    {
        var (isSending, setIsSending) = context.UseState(false);
        var focusRef = context.UseRef<OutgoingTransferFocusTracker?>();
        var focus = focusRef.Current ??= new OutgoingTransferFocusTracker();
        var pendingPinRef = context.UseRef(false);
        var liveItems = context.UseRef(selectedItems);
        liveItems.Current = selectedItems;
        var overlay = context.UseRef<OutgoingTransferViewState?>();
        // PIN 弹窗互斥：仅手动单发路径弹窗（单槽 overlay 一次一个，提交/放弃
        // 回调首行释放）；群发批路径不弹（D2：被拒台静默终态入批汇总首因）。
        var pinGateRef = context.UseRef<SemaphoreSlim?>();
        var pinGate = pinGateRef.Current ??= new SemaphoreSlim(1, 1);
        // 保存 PIN 被拒并作废前置的指纹记录（fingerprint → 作废前捕获的 hadSavedPin）：
        // 批次收尾的「保存值被拒」引导改判本记录——作废后 GetPin 已空，原判据
        // 会令引导静默消失（批汇总引导只在批次失败首因命中时消费，跨批残留
        // 无误报面：首因来自本批结果，本批该台必经作废前置写入）。UseRef 持
        // 久化跨渲染稳定（同实例累积，渲染重建零拷贝）。
        var rejectedPinRef = context.UseRef<ConcurrentDictionary<string, bool>?>();
        var rejectedSavedPin = rejectedPinRef.Current ??=
            new ConcurrentDictionary<string, bool>(StringComparer.OrdinalIgnoreCase);

        return new(
            isSending,
            (device, pin, address) => StartItemsAsync(device, pin, address, selectedItems),
            StartItemsAsync,
            StartBroadcastAsync,
            StartSelectedAsync,
            () => !OutgoingTransferQueue.Shared.IsIdle || pendingPinRef.Current);

        /// <summary>
        /// 单会话入队（点卡即发/多选/广播共用）：前台标记由调用方先行完成
        /// （批次一批 transferId 一次标记，单发一台标记，避免逐台提交互相替换焦点）。
        /// 返回「提交即终态」的等待源。
        /// </summary>
        /// <param name="pinToRemember">
        /// 「记住此设备」的落库候选（弹窗提交携带）：仅重试 2xx 成功终态才
        /// SetPin 落库；重试仍 401/失败/取消不落库（null＝本会话无记忆意图）。
        /// </param>
        /// <param name="sourcePaths">
        /// 选择层源路径按位表（与 items 同序，null 位=该项无源路径）：历史
        /// 收账与批汇总重发输入的捕获面——流式项（文件对话框选入）的补位，
        /// SendFileItem 的路径权威不受影响。
        /// </param>
        Task<OutgoingTransferResult> SubmitSessionAsync(
            Guid transferId,
            LocalSendDevice device,
            IReadOnlyList<SendItem> items,
            long totalBytes,
            string? pin,
            bool allowPinPrompt,
            bool notifyPerDevice,
            string? pinToRemember = null,
            IReadOnlyList<string?>? sourcePaths = null)
        {
            var completion = new TaskCompletionSource<OutgoingTransferResult>(
                TaskCreationOptions.RunContinuationsAsynchronously);
            var cancellation = new CancellationTokenSource();
            var summary = ContentSummary(t, items);

            var ticket = OutgoingTransferQueue.Shared.Submit(async sessionTicket =>
            {
                try
                {
                    // 进行中取消的既有路径：本地 token 中断，node 内部自动 POST /cancel。
                    OutgoingTransferQueue.Shared.RegisterCancelHandler(
                        sessionTicket,
                        () => cancellation.CancelAsync());

                    var request = new SendRequest(
                        transferId, device, items, totalBytes,
                        pin ?? TrustedDeviceStore.GetPin(device.Fingerprint),
                        cancellation.Token);
                    var result = await OutgoingTransferService.SendAsync(
                            node!,
                            request,
                            verifyChecksums,
                            t,
                            value => OnSessionProgress(transferId, device, summary, totalBytes, value, sessionTicket),
                            "send-progress")
                        .ConfigureAwait(true);

                    await CompleteSessionAsync(
                            transferId, device, items, summary, totalBytes, result, allowPinPrompt, notifyPerDevice, cancellation.Token, completion, pinToRemember, sourcePaths)
                        .ConfigureAwait(true);
                }
                catch (Exception exception) when (exception is not OperationCanceledException)
                {
                    var result = new OutgoingTransferResult.Failed(
                        transferId, [], new("failed", exception.Message, null));
                    await CompleteSessionAsync(
                            transferId, device, items, summary, totalBytes, result, allowPinPrompt, notifyPerDevice, cancellation.Token, completion, pinToRemember, sourcePaths)
                        .ConfigureAwait(true);
                }
                catch (OperationCanceledException) when (cancellation.IsCancellationRequested
                    || node?.State != LocalSendNodeState.Running)
                {
                    // 会话取消（用户/队列）或 node 停止换会话：取消终态（现状行为）。
                    var result = new OutgoingTransferResult.Cancelled(transferId, []);
                    await CompleteSessionAsync(
                            transferId, device, items, summary, totalBytes, result, allowPinPrompt, notifyPerDevice, cancellation.Token, completion, pinToRemember, sourcePaths)
                        .ConfigureAwait(true);
                }
                catch (OperationCanceledException exception)
                {
                    // 非取消来源的 OCE（超时/底层中断的逃逸形态）按失败终态
                    // 收口，不静默为「已取消」——失败可见才有排障面。
                    var result = new OutgoingTransferResult.Failed(
                        transferId, [], new("failed", exception.Message, null));
                    await CompleteSessionAsync(
                            transferId, device, items, summary, totalBytes, result, allowPinPrompt, notifyPerDevice, cancellation.Token, completion, pinToRemember, sourcePaths)
                        .ConfigureAwait(true);
                }
                finally
                {
                    cancellation.Dispose();
                    // 队列执行单元在池线程收尾：IsSending 回落封送回 UI 线程
                    // （池线程不直接 setState）；dispatcher 缺席（测试宿主）时
                    // 直跑，保持测试可见。
                    var dispatcher = Microsoft.UI.Reactor.ReactorApp.UIDispatcher;
                    if (dispatcher is null || !dispatcher.TryEnqueue(RefreshSendingState))
                        RefreshSendingState();
                }
            });

            // 行发布在 Submit 之后：取消闭包持有已签发的 ticket。
            PublishRow(new OutgoingTransferRow(
                transferId,
                device.Alias,
                summary,
                TransferState.Preparing,
                0,
                totalBytes,
                IsQueued: true,
                Cancel: () => CancelSession(transferId, ticket)));
            // 活弹窗钉住单槽 overlay：其他会话（或本台 PIN 重试）的 Pending
            // 快照不得抢占正在等待输入的 PIN 框；弹窗收口（pendingPinRef=false）
            // 后遗留的 AwaitingPin 是死状态，照常发布覆盖。
            if (focus.ShouldPublishToFocus(transferId)
                && (overlay.Current is not OutgoingTransferViewState.AwaitingPin || !pendingPinRef.Current))
                PublishSnapshot(
                    device,
                    summary,
                    totalBytes,
                    new SendTransferStatus(
                        TransferState.Preparing,
                        device.Alias,
                        0,
                        totalBytes,
                        t.Message(new("App", "PreparingForDevice"), ("device", device.Alias)),
                        IsError: false),
                    new OutgoingOverlayUpdate.Pending(),
                    () => CancelSession(transferId, ticket));

            return completion.Task;
        }

        /// <summary>分档取消（行按钮与 overlay 取消共用）：queued=本地终态行移除；进行中=本地中断+远端 cancel，并限时收敛。</summary>
        void CancelSession(Guid transferId, OutgoingQueueTicket ticket)
        {
            var outcome = OutgoingTransferQueue.Shared.Cancel(ticket);
            if (outcome == OutgoingCancelOutcome.Unknown)
                return;

            if (outcome == OutgoingCancelOutcome.ForwardedCancel)
            {
                // 进行中取消的收敛兜底：会话应随本地中断+远端 cancel 迅速终态；
                // 超过时限仍未终态（远端收尾挂起等），本地先行收口，面板不滞留
                // 「正在取消传输…」。终态晚到时各清理幂等。UI 态收口封送回 UI
                // 线程（池线程不直接 setState）。
                _ = Task.Delay(TimeSpan.FromSeconds(8)).ContinueWith(
                    _ => Microsoft.UI.Reactor.ReactorApp.UIDispatcher?.TryEnqueue(() =>
                    {
                        if (!focus.ShouldPublishToFocus(transferId))
                            return;
                        focus.MarkFinished(transferId);
                        OutgoingTransferListStore.Remove(transferId);
                        if (!focus.HasFocus && overlay.Current is not OutgoingTransferViewState.AwaitingPin)
                            ClearFocusOverlay();
                        RefreshSendingState();
                    }),
                    TaskScheduler.Default);
                return;
            }

            // queued 分档：远端会话不存在不发 cancel，本地终态——行移除、前台焦点行清空。
            var wasForeground = focus.ShouldPublishToFocus(transferId);
            focus.MarkFinished(transferId);
            OutgoingTransferListStore.Remove(transferId);
            if (wasForeground && !focus.HasFocus && overlay.Current is not OutgoingTransferViewState.AwaitingPin)
                ClearFocusOverlay();
            RefreshSendingState();
        }

        void OnSessionProgress(
            Guid transferId,
            LocalSendDevice device,
            string summary,
            long totalBytes,
            TransferProgress value,
            OutgoingQueueTicket ticket)
        {
            var total = value.TotalBytes > 0 ? value.TotalBytes : totalBytes;
            PublishRow(new OutgoingTransferRow(
                transferId,
                device.Alias,
                summary,
                value.State,
                value.BytesTransferred,
                total,
                IsQueued: false,
                Cancel: () => CancelSession(transferId, ticket)));

            if (!focus.ShouldPublishToFocus(transferId))
                return;

            // PIN 等待期间单槽 overlay 钉住弹窗：其他共用焦点行的会话进度快照
            // 不得抢占正在等待输入的 PIN 框（弹窗仅手动单发路径，批路径不弹）；
            // 弹窗收口后的遗留 AwaitingPin 是死状态，进度照常发布覆盖。
            if (overlay.Current is OutgoingTransferViewState.AwaitingPin && pendingPinRef.Current)
                return;

            PublishSnapshot(
                device,
                summary,
                total,
                new SendTransferStatus(
                    value.State,
                    device.Alias,
                    value.BytesTransferred,
                    total,
                    ProgressMessage(t, value.State, device.Alias),
                    IsError: false),
                new OutgoingOverlayUpdate.Pending(),
                () => CancelSession(transferId, ticket));
        }

        /// <summary>
        /// 终态统一处理：行移除、焦点分流、PIN 弹窗（仅手动单发路径；批路径
        /// <paramref name="allowPinPrompt"/>=false 不弹，被拒台静默终态入批汇总
        /// 首因）、通知与内容清理。PIN 弹窗期间 completion 挂起（弹窗的提交/
        /// 放弃给出最终结论后 set），其余终态在本方法末尾 set。
        /// </summary>
        async Task CompleteSessionAsync(
            Guid transferId,
            LocalSendDevice device,
            IReadOnlyList<SendItem> items,
            string summary,
            long totalBytes,
            OutgoingTransferResult result,
            bool allowPinPrompt,
            bool notifyPerDevice,
            CancellationToken cancellationToken,
            TaskCompletionSource<OutgoingTransferResult> completion,
            string? pinToRemember,
            IReadOnlyList<string?>? sourcePaths)
        {
            var isForeground = focus.ShouldPublishToFocus(transferId);

            // 前台会话的 PIN（仅手动单发路径——批路径 allowPinPrompt=false）：
            // 焦点保持（等待重试或放弃），重试入队后由新会话接管焦点。保存值被
            // 对端否定（401 InvalidPin）时先行作废（I1，单发/批次同规）：清记忆
            // 后守卫的「无保存值」条件成立，当次交互内直接弹窗重记（重记态提示
            // PinReplaceRemembered）；作废前捕获的 hadSavedPin 供「保存值被拒」
            // 引导判据（作废后 GetPin 已空，原判据会静默消失）。gate 的释放不单
            // 靠弹窗回调：排队等待、弹窗构建、弹窗存续各有兜底（回调丢失——如
            // 语言切换整树重建——由 watchdog 收口），任何一条路径都不让队列永久
            // 挂起。排队等待可被本地取消中断：用户取消沿外层 OCE 分档以取消
            // 终态收口，不坐等 5 分钟超时。
            var hadSavedPin = TrustedDeviceStore.GetPin(device.Fingerprint) is not null;
            if (result is OutgoingTransferResult.PinRequired { InvalidPin: true } && hadSavedPin)
            {
                TrustedDeviceStore.SetPin(device.Fingerprint, null);
                rejectedSavedPin[device.Fingerprint] = true;
            }

            var finalResult = result;
            if (isForeground && allowPinPrompt && result is OutgoingTransferResult.PinRequired pinRequired
                && string.IsNullOrEmpty(TrustedDeviceStore.GetPin(device.Fingerprint)))
            {
                if (await pinGate.WaitAsync(TimeSpan.FromMinutes(5), cancellationToken).ConfigureAwait(true))
                {
                    try
                    {
                        pendingPinRef.Current = true;
                        OutgoingTransferListStore.Remove(transferId);
                        PublishSnapshot(
                            device,
                            summary,
                            totalBytes,
                            new SendTransferStatus(
                                TransferState.WaitingForAcceptance,
                                device.Alias,
                                0,
                                totalBytes,
                                t.Message(new("App", "TargetRequiresPin")),
                                pinRequired.InvalidPin),
                            new OutgoingOverlayUpdate.AwaitingPin(new OutgoingPinPrompt(
                                hadSavedPin
                                    ? t.Message(new("App", "PinReplaceRemembered"))
                                    : pinRequired.InvalidPin ? t.Message(new("App", "PinIncorrect")) : null,
                                (enteredPin, remember) =>
                                {
                                    ReleasePinGate();
                                    pendingPinRef.Current = false;
                                    focus.MarkFinished(transferId);
                                    var retryId = Guid.NewGuid();
                                    // 叠加式接管：保留仍在集合的批次兄弟——迟到的
                                    // PinRequired 台仍按前台分流弹窗，兄弟终态也不提前清焦点行。
                                    focus.AddForeground(retryId);
                                    _ = ResolveRetryAsync(
                                        SubmitSessionAsync(
                                            retryId, device, items, totalBytes, enteredPin, allowPinPrompt: true, notifyPerDevice,
                                            pinToRemember: remember ? enteredPin : null,
                                            sourcePaths: sourcePaths),
                                        completion);
                                },
                                () =>
                                {
                                    ReleasePinGate();
                                    pendingPinRef.Current = false;
                                    focus.MarkFinished(transferId);
                                    completion.TrySetResult(new OutgoingTransferResult.Cancelled(transferId, []));
                                    ClearFocusOverlay();
                                })),
                            null);
                        _ = WatchPinPromptLiveness(transferId, completion);
                    }
                    catch (Exception exception)
                    {
                        // 弹窗构建失败就地收口，不再外抛：外抛会进 SubmitSessionAsync
                        // 的外层 catch 二次 CompleteSessionAsync——completion 的
                        // TrySetResult 虽幂等，失败通知会重复触发。构建失败上报
                        // 诊断日志，不留静默盲区。
                        AppDiagnostics.Report("Could not present the PIN prompt", exception);
                        ReleasePinGate();
                        pendingPinRef.Current = false;
                        focus.MarkFinished(transferId);
                        completion.TrySetResult(new OutgoingTransferResult.Failed(
                            transferId, [], new("failed", exception.GetBaseException().Message, null)));
                    }

                    return;
                }

                // gate 超时：降级为失败终态，与常规终态同规收口——行移除、焦点
                // 释放、失败通知（单发）或批汇总首因（批次），不残留 Preparing
                // 僵尸行与焦点泄漏；用户取消由 WaitAsync 的 token 沿外层 OCE
                // 分档承接，不落入本分支。
                finalResult = new OutgoingTransferResult.Failed(
                    transferId, [], new("failed", t.Message(new("App", "PinGateTimeout")), null));
            }

            // D1 成功才存：勾「记住此设备」的输入只在重试 2xx 成功终态落库；
            // 重试仍 401/失败/取消不落库——守卫的「无保存值」条件保持成立，
            // 当次会话立即重弹，记忆不被错值覆盖。
            if (pinToRemember is not null && finalResult is OutgoingTransferResult.Completed)
                TrustedDeviceStore.SetPin(device.Fingerprint, pinToRemember);

            completion.TrySetResult(finalResult);

            // 完成终态行短窗驻留（裁决值 5s）后自动收口；取消/失败终态即时
            // 移除（取消是用户主动作、失败原因由通知承载）。两种收口都记
            // 墓碑：迟到的末帧进度不得复活行。
            if (finalResult is OutgoingTransferResult.Completed)
                OutgoingTransferListStore.Complete(new OutgoingTransferRow(
                    transferId,
                    device.Alias,
                    summary,
                    TransferState.Completed,
                    totalBytes,
                    totalBytes,
                    IsQueued: false,
                    Cancel: static () => { }));
            else
                OutgoingTransferListStore.Remove(transferId);
            var wasForeground = focus.ShouldPublishToFocus(transferId);
            focus.MarkFinished(transferId);
            // 集合清空（全部前台会话终态）才清焦点行：批次兄弟未终态时不清
            // （避免闪烁），且不得清掉正在等待输入的 PIN 弹窗（单槽钉住，弹窗
            // 自身的提交/放弃回调负责收口）。清除动 UI 状态，封送回 UI 线程。
            if (wasForeground && !focus.HasFocus && overlay.Current is not OutgoingTransferViewState.AwaitingPin)
                RunOnUi(ClearFocusOverlay);

            switch (finalResult)
            {
                case OutgoingTransferResult.Completed:
                {
                    // 手动发送成功即恢复该目标的自动同步（退避闸解除，对齐
                    // macOS 手动发送解除语义；手动路径本身不经闸不受限）。
                    AutoSyncBackoffGate.Reset(device.Fingerprint);
                    // 成功终态即 PIN 关系已修复：顺手清掉该指纹的「保存值被
                    // 拒」标记（跨批残留卫生件，防字典累积）。
                    rejectedSavedPin.TryRemove(device.Fingerprint, out _);
                    if (notifyPerDevice)
                        NotifyCompletedForItems(device.Alias, items);
                    break;
                }
                case OutgoingTransferResult.Cancelled:
                    // 用户主动取消：行与焦点行即时消失即可，不出通知。
                    break;
                default:
                    // 终态不再驻留 overlay：失败/被拒/限流原因由通知承载；携带
                    // 设备级 PIN 被拒的失败以引导文案指向设置页更新。
                    // 分类依据：外发失败通知属传输结果分类（失败）。批次
                    // （notifyPerDevice=false）逐台失败通知与批汇总通知重复，
                    // 失败面收敛到批汇总一处。
                    if (notifyPerDevice
                        && NotificationGate.CanShow(AppSettingsStore.Load(), NotificationCategory.Transfers))
                        AppNotificationService.Show(
                            t.Message(new("App", "SendTitle")),
                            ShouldGuideRejectedPin(finalResult, hadSavedPin)
                                ? t.Message(new("App", "SendPinRejectedGuide"), ("device", device.Alias))
                                : ResultState(t, finalResult, device.Alias, totalBytes).Message,
                            "send-failed");
                    break;
            }

            // 发送历史收账（记录点=终态统一处理，批次与单发主路径同点——单发
            // 不走 OutgoingBatchRunner 也在此入史；取消终态不入史）：对端指纹、
            // 文件集（含源路径——选择层按位表补流式项）与失败短码为历史行与
            // 共享重发的持久化输入。
            OutgoingHistoryStore.TryRecord(device, items, totalBytes, finalResult, sourcePaths);
        }

        /// <summary>PIN 重试的最终结果回接原会话 completion（批次汇总按真实结论计数）。</summary>
        async Task ResolveRetryAsync(
            Task<OutgoingTransferResult> retry,
            TaskCompletionSource<OutgoingTransferResult> target) =>
            target.TrySetResult(await retry.ConfigureAwait(true));

        /// <summary>gate 幂等释放：回调与 watchdog 并发收口时多释放一次不致命化。</summary>
        void ReleasePinGate()
        {
            try { pinGate.Release(); }
            catch (SemaphoreFullException) { }
        }

        /// <summary>
        /// PIN 弹窗存续看护：弹窗消失（含语言切换整树重建等不经回调的清除）后
        /// 15 秒内把会话以取消收口并释放 gate——回调链永远不再执行时队列不死锁。
        /// fire-and-forget 任务，整体异常兜底只记日志退场：弹窗与回调链可能仍在，
        /// 会话收口交回调或 gate 超时兜底，不得替代抢占。已知边界：看护自身死亡
        /// 且弹窗回调同时丢失时，持 gate 会话无任何超时兜底——gate 的 5 分钟
        /// 超时只保护排队台，持 gate 台的 completion 永不落定。
        /// </summary>
        async Task WatchPinPromptLiveness(Guid transferId, TaskCompletionSource<OutgoingTransferResult> completion)
        {
            try
            {
                while (!completion.Task.IsCompleted)
                {
                    await Task.Delay(TimeSpan.FromSeconds(15)).ConfigureAwait(false);
                    if (completion.Task.IsCompleted)
                        return;
                    if (overlay.Current is OutgoingTransferViewState.AwaitingPin)
                        continue;
                    // 弹窗已收口（提交/放弃回调跑过）：后续由回调发起的重试会话
                    // 自行收口 completion，看护退场——重试期间 overlay 非
                    // AwaitingPin 是正常态，不得误判为弹窗丢失。
                    if (!pendingPinRef.Current)
                        return;

                    ReleasePinGate();
                    pendingPinRef.Current = false;
                    focus.MarkFinished(transferId);
                    completion.TrySetResult(new OutgoingTransferResult.Cancelled(transferId, []));
                    OutgoingTransferListStore.Remove(transferId);
                    return;
                }
            }
            catch (Exception exception)
            {
                // 兜底防 unobserved task exception：看护异常退场仅记日志。
                AppDiagnostics.Report("Could not watch the PIN prompt liveness", exception);
            }
        }

        async Task StartItemsAsync(
            LocalSendDevice device,
            string? pin,
            string? resolvedManualAddress,
            IReadOnlyList<SelectedSendItem> batch)
        {
            if (node?.State != LocalSendNodeState.Running || batch.Count == 0)
                return;

            var items = (SendItem[])[.. batch.Select(static item => item.Item)];
            var totalBytes = batch.Sum(static item => item.Length);
            var transferId = Guid.NewGuid();
            focus.MarkForeground(transferId);
            setIsSending(true);
            AppDiagnostics.LogOperation(
                $"Outgoing transfer started ({items.Length} items, {totalBytes} B)");
            var result = await SubmitSessionAsync(
                    transferId, device, items, totalBytes, pin, allowPinPrompt: true, notifyPerDevice: true,
                    sourcePaths: SourcePathsOf(batch))
                .ConfigureAwait(true);
            if (result is not OutgoingTransferResult.Completed)
                return;

            // 单发收尾（地址记录/内容清理）与批次同规：池线程延续封送回 UI。
            RunOnUi(() =>
            {
                if (resolvedManualAddress is not null)
                {
                    RecentManualAddressStore.Save(resolvedManualAddress);
                    setRecentManualAddress(resolvedManualAddress);
                }

                ClearSentItems(batch);
            });
        }

        Task StartSelectedAsync(IReadOnlyList<LocalSendDevice> devices) => RunBatchAsync(devices);

        Task StartBroadcastAsync(IReadOnlyList<LocalSendDevice> devices) => RunBatchAsync(devices);

        /// <summary>
        /// 多选群发/广播批次：每台独立会话经队列并行（K 约束），三态汇总走通知。
        /// 批路径不逐台弹 PIN（D2）：pin 传 null 经 <c>pin ?? GetPin(fp)</c> 回退
        /// 保留有记忆台直通；被拒台静默终态进批汇总首因（有记忆台 401 仍先行
        /// 作废，pinGate 仅手动单发用），失败面收敛到单次批通知。
        /// </summary>
        async Task RunBatchAsync(IReadOnlyList<LocalSendDevice> devices)
        {
            if (node?.State != LocalSendNodeState.Running
                || liveItems.Current.Count == 0
                || devices.Count == 0)
                return;

            var batch = liveItems.Current;
            var items = (SendItem[])[.. batch.Select(static item => item.Item)];
            var totalBytes = batch.Sum(static item => item.Length);
            var transferIds = devices.Select(_ => Guid.NewGuid()).ToArray();
            focus.MarkForeground(transferIds);
            setIsSending(true);
            AppDiagnostics.LogOperation(
                $"Outgoing transfer started for {devices.Count} devices ({items.Length} items, {totalBytes} B)");

            var transferByDevice = new Dictionary<LocalSendDevice, Guid>();
            foreach (var (device, transferId) in devices.Zip(transferIds))
                transferByDevice[device] = transferId;
            var outcome = await OutgoingBatchRunner.RunAsync(
                devices,
                device => SubmitSessionAsync(
                    transferByDevice[device],
                    device,
                    items,
                    totalBytes,
                    pin: null,
                    allowPinPrompt: false,
                    notifyPerDevice: false,
                    sourcePaths: SourcePathsOf(batch)),
                exception => exception.Message).ConfigureAwait(true);

            // 批次收尾（通知/内容清理）动 UI 状态：async 延续默认落池线程
            // （WinUI 按钮回调无 SynchronizationContext），dispatch 必须封送
            // 回 UI 线程才触发重渲。
            RunOnUi(() =>
            {
                var status = outcome.Kind switch
                {
                    BroadcastOutcomeKind.AllSucceeded => t.Message(
                        new("App", "SendBroadcastComplete"), ("count", outcome.TotalCount)),
                    BroadcastOutcomeKind.PartiallySucceeded => t.Message(
                        new("App", "SendBroadcastPartial"),
                        ("success", outcome.SucceededCount),
                        ("count", outcome.TotalCount)),
                    _ => t.Message(new("App", "SendBroadcastFailed")),
                };
                // 分类依据：批次汇总通知（全成/含失败首因）属传输结果分类
                // （完成+失败）；汇总通知整卡一开关，不按成败拆分。
                var notificationSettings = AppSettingsStore.Load();
                var transfersNotified = NotificationGate.CanShow(
                    notificationSettings,
                    NotificationCategory.Transfers);
                if (outcome.Kind == BroadcastOutcomeKind.AllSucceeded)
                {
                    if (transfersNotified)
                        OutgoingTransferService.NotifyCompleted(
                            t,
                            t.Message(new("App", "SendBroadcastAllLabel"), ("count", outcome.TotalCount)),
                            batch.Count,
                            batch.Where(static item => !string.IsNullOrWhiteSpace(item.LocalPath))
                                .Select(static item => item.LocalPath!),
                            notificationSettings.NotificationDefaultAction,
                            "send-complete");
                }
                else
                {
                    // 失败全清单：通知正文走 toast 截断（前 3 台＋「等 N 台」，
                    // BatchFailureBody 纯函数钉死口径），完整清单发布到发送页
                    // 汇总区（OutgoingBatchSummaryStore，逐行挂共享重发）。
                    var summary = new OutgoingBatchSummary(
                        outcome.TotalCount,
                        outcome.SucceededCount,
                        (OutgoingBatchSummaryRow[])
                        [
                            .. outcome.Failures.Select(failure => new OutgoingBatchSummaryRow(
                                failure.DisplayName,
                                failure.Fingerprint,
                                BatchFirstFailureText(t, failure.FailureCode, failure.DisplayName) ?? failure.FailureCode))
                        ],
                        (string[])[.. batch.Where(static item => !string.IsNullOrWhiteSpace(item.LocalPath))
                            .Select(static item => item.LocalPath!)]);
                    OutgoingBatchSummaryStore.Publish(summary);
                    if (transfersNotified)
                    {
                        var body = BatchFailureBody(t, status, outcome.Failures);
                        // 首因=保存的 PIN 被拒：批汇总补引导文案指向设置页更新，与
                        // 单台失败通知同条件（作废前置捕获过保存值才是「保存的
                        // PIN 被拒」——作废后 GetPin 已空，改判 rejectedSavedPin
                        // 记录；其余 pin 形态走弹窗当场重输，无需引导）。
                        if (ShouldGuideRejectedPinBatch(outcome.FirstError, outcome.PinRejectedFingerprint, rejectedSavedPin))
                            body += "\n" + t.Message(
                                new("App", "SendPinRejectedGuide"), ("device", outcome.PinRejectedAlias ?? string.Empty));
                        AppNotificationService.Show(
                            t.Message(new("App", "SendTitle")),
                            body,
                            "send-broadcast-failed");
                    }
                }

                if (!keepItemsForMultipleReceivers && outcome.SucceededCount > 0)
                    ClearSentItems(batch);
            });
        }

        /// <summary>UI 线程封送：dispatcher 缺席（测试宿主）时直跑保持可见。</summary>
        void RunOnUi(Action action)
        {
            var dispatcher = Microsoft.UI.Reactor.ReactorApp.UIDispatcher;
            if (dispatcher is null || !dispatcher.TryEnqueue(() => action()))
                action();
        }

        /// <summary>
        /// 选择层源路径按位表（SelectedSendItem.LocalPath，与派生 items 同序）：
        /// 历史收账与 PIN 重试转发的捕获输入——流式项（文件对话框选入）在
        /// SendItem 层无路径，源路径只存在于选择层；SendFileItem 的路径权威
        /// 不受按位表影响（BuildEntry 先认 SendFileItem）。
        /// </summary>
        static string?[] SourcePathsOf(IReadOnlyList<SelectedSendItem> batch) =>
            [.. batch.Select(static item => item.LocalPath)];

        void ClearSentItems(IReadOnlyList<SelectedSendItem> batch)
        {
            if (keepItemsForMultipleReceivers)
                return;

            var sentIds = batch.Select(item => item.Id).ToHashSet();
            var remaining = liveItems.Current.Count(item => !sentIds.Contains(item.Id));
            updateSelectedItems(current => current.Where(item => !sentIds.Contains(item.Id)).ToArray());
            setPickerMessage(t.Message(new("App", remaining == 0 ? "NothingSelected" : "SendHint")));
        }

        void NotifyCompletedForItems(string deviceAlias, IReadOnlyList<SendItem> items)
        {
            // 分类依据：单台外发完成通知属传输结果分类（完成）。
            var settings = AppSettingsStore.Load();
            if (!NotificationGate.CanShow(settings, NotificationCategory.Transfers))
                return;
            var batch = liveItems.Current;
            OutgoingTransferService.NotifyCompleted(
                t,
                deviceAlias,
                items.Count,
                batch.Where(static item => !string.IsNullOrWhiteSpace(item.LocalPath))
                    .Select(static item => item.LocalPath!),
                settings.NotificationDefaultAction,
                "send-complete");
        }

        void RefreshSendingState() => setIsSending(!OutgoingTransferQueue.Shared.IsIdle);

        void PublishRow(OutgoingTransferRow row) => OutgoingTransferListStore.Upsert(row);

        void PublishSnapshot(
            LocalSendDevice device,
            string summary,
            long totalBytes,
            SendTransferStatus state,
            OutgoingOverlayUpdate update,
            Action? cancel)
        {
            var snapshot = new OutgoingTransferSnapshot(
                runtime.Identity,
                device,
                summary,
                state.State,
                state.BytesTransferred,
                state.TotalBytes,
                state.Message,
                () =>
                {
                    cancel?.Invoke();
                    if (overlay.Current is OutgoingTransferViewState.Pending pending)
                    {
                        overlay.Current = pending with
                        {
                            Transfer = pending.Transfer with { Status = t.Message(new("App", "CancellingTransfer")) },
                        };
                        setTransferOverlay(overlay.Current);
                    }
                });
            overlay.Current = update switch
            {
                OutgoingOverlayUpdate.Pending => new OutgoingTransferViewState.Pending(snapshot),
                OutgoingOverlayUpdate.AwaitingPin(var prompt) =>
                    new OutgoingTransferViewState.AwaitingPin(snapshot, prompt),
                // 终态即焦点行清空（不推 Finished 快照），失败原因走通知。
                _ => throw new ArgumentOutOfRangeException(nameof(update)),
            };
            setTransferOverlay(overlay.Current);
        }

        void ClearFocusOverlay()
        {
            overlay.Current = null;
            setTransferOverlay(null);
        }
    }

    /// <summary>
    /// 「保存的 PIN 被拒」引导判据（单发失败通知）：终态为 PIN 被拒且作废前置
    /// 捕获过保存值（hadSavedPin）——作废后 GetPin 已空，直接判库存会令引导
    /// 静默消失。批汇总同判据见 <see cref="ShouldGuideRejectedPinBatch"/>。
    /// </summary>
    internal static bool ShouldGuideRejectedPin(OutgoingTransferResult result, bool hadSavedPin) =>
        result is OutgoingTransferResult.PinRequired { InvalidPin: true } && hadSavedPin;

    /// <summary>
    /// 「保存的 PIN 被拒」引导判据（批汇总通知）：首因 pin-rejected 且该指纹在
    /// 作废前置中捕获过保存值（rejectedSavedPin 记录，fingerprint → hadSavedPin）。
    /// </summary>
    internal static bool ShouldGuideRejectedPinBatch(
        string? firstError,
        string? fingerprint,
        IReadOnlyDictionary<string, bool> rejectedSavedPin) =>
        firstError == "pin-rejected"
        && fingerprint is not null
        && rejectedSavedPin.TryGetValue(fingerprint, out var hadSavedPin)
        && hadSavedPin;
}
