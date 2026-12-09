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
    Func<bool> IsBusy);

/// <summary>广播发送的逐台结果汇总（对齐 macOS 全部尝试+结果汇总语义）。</summary>
enum BroadcastOutcomeKind
{
    AllSucceeded,
    PartiallySucceeded,
    Failed,
}

static class SendBroadcastSummary
{
    public static BroadcastOutcomeKind Classify(int totalDevices, int succeededDevices) => (totalDevices, succeededDevices) switch
    {
        (_, 0) => BroadcastOutcomeKind.Failed,
        (var total, var succeeded) when succeeded == total => BroadcastOutcomeKind.AllSucceeded,
        _ => BroadcastOutcomeKind.PartiallySucceeded,
    };

    /// <summary>结束态标题键：全成功/部分成功/全部失败三态。</summary>
    public static string StatusResourceKey(BroadcastOutcomeKind kind) => kind switch
    {
        BroadcastOutcomeKind.AllSucceeded => "SendBroadcastComplete",
        BroadcastOutcomeKind.PartiallySucceeded => "SendBroadcastPartial",
        _ => "SendBroadcastFailed",
    };
}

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
        var sendCancellationRef = context.UseRef<CancellationTokenSource?>();
        var busy = context.UseRef(false);
        var overlay = context.UseRef<OutgoingTransferViewState?>();
        var liveItems = context.UseRef(selectedItems);
        liveItems.Current = selectedItems;

        return new(isSending, (device, pin, address) => StartItemsAsync(device, pin, address, selectedItems),
            StartItemsAsync, StartBroadcastAsync, () => busy.Current);

        async Task<OutgoingTransferResult> SendAsync(SendRequest request)
        {
            setIsSending(true);
            try
            {
                return await OutgoingTransferService.SendAsync(node!, request, verifyChecksums, t, value =>
                {
                    var next = new SendTransferStatus(
                        value.State, request.Device.Alias, value.BytesTransferred, value.TotalBytes,
                        ProgressMessage(t, value.State, request.Device.Alias), IsError: false);
                    PublishTransferOverlay(request.Device, request.Items, next, new OutgoingOverlayUpdate.Pending());
                }, "send-progress");
            }
            finally
            {
                setIsSending(false);
            }
        }

        async Task StartItemsAsync(
            LocalSendDevice device,
            string? pin,
            string? resolvedManualAddress,
            IReadOnlyList<SelectedSendItem> batch)
        {
            if (node?.State != LocalSendNodeState.Running || batch.Count == 0 || busy.Current)
                return;

            busy.Current = true;
            var awaitingPin = false;
            var items = (SendItem[])[.. batch.Select(static item => item.Item)];
            var totalBytes = batch.Sum(static item => item.Length);
            var cancellation = new CancellationTokenSource();
            sendCancellationRef.Current?.Dispose();
            sendCancellationRef.Current = cancellation;
            var startingState = new SendTransferStatus(
                TransferState.Preparing,
                device.Alias,
                0,
                totalBytes,
                t.Message(new("App", "PreparingForDevice"), ("device", device.Alias)),
                IsError: false);
            PublishTransferOverlay(
                device,
                items,
                startingState,
                new OutgoingOverlayUpdate.Pending());

            try
            {
                var result = await SendAsync(new(
                    Guid.NewGuid(),
                    device,
                    items,
                    totalBytes,
                    pin,
                    cancellation.Token));
                if (result is OutgoingTransferResult.PinRequired pinRequired)
                {
                    var waitingState = new SendTransferStatus(
                        TransferState.WaitingForAcceptance,
                        device.Alias,
                        0,
                        totalBytes,
                        t.Message(new("App", "TargetRequiresPin")),
                        pinRequired.InvalidPin);
                    PublishTransferOverlay(
                        device,
                        items,
                        waitingState,
                        new OutgoingOverlayUpdate.AwaitingPin(new OutgoingPinPrompt(
                            pinRequired.InvalidPin ? t.Message(new("App", "PinIncorrect")) : null,
                            enteredPin =>
                            {
                                busy.Current = false;
                                _ = StartItemsAsync(device, enteredPin, resolvedManualAddress, batch);
                            },
                            () => { busy.Current = false; })));
                    awaitingPin = true;
                    return;
                }

                if (result is OutgoingTransferResult.RateLimited)
                {
                    var errorState = new SendTransferStatus(
                        TransferState.Failed,
                        device.Alias,
                        0,
                        totalBytes,
                        t.Message(new("App", "RateLimited")),
                        IsError: true);
                    PublishTransferOverlay(
                        device,
                        items,
                        errorState,
                        new OutgoingOverlayUpdate.Finished());
                    return;
                }

                var resultState = ResultState(t, result, device.Alias, totalBytes);
                PublishTransferOverlay(
                    device,
                    items,
                    resultState,
                    new OutgoingOverlayUpdate.Finished());
                if (result is not OutgoingTransferResult.Completed)
                    return;

                if (resolvedManualAddress is not null)
                {
                    RecentManualAddressStore.Save(resolvedManualAddress);
                    setRecentManualAddress(resolvedManualAddress);
                }

                OutgoingTransferService.NotifyCompleted(t, device.Alias, batch.Count,
                    batch.Where(static item => !string.IsNullOrWhiteSpace(item.LocalPath))
                        .Select(static item => item.LocalPath!),
                    AppSettingsStore.Load().NotificationDefaultAction, "send-complete");
                if (!keepItemsForMultipleReceivers)
                {
                    var sentIds = batch.Select(item => item.Id).ToHashSet();
                    var remaining = liveItems.Current.Count(item => !sentIds.Contains(item.Id));
                    updateSelectedItems(current => current.Where(item => !sentIds.Contains(item.Id)).ToArray());
                    setPickerMessage(t.Message(new("App", remaining == 0 ? "NothingSelected" : "SendHint")));
                }
            }
            catch (Exception exception)
            {
                var errorState = new SendTransferStatus(
                    TransferState.Failed,
                    device.Alias,
                    0,
                    totalBytes,
                    exception.Message,
                    IsError: true);
                PublishTransferOverlay(
                    device,
                    items,
                    errorState,
                    new OutgoingOverlayUpdate.Finished());
            }
            finally
            {
                if (!awaitingPin) busy.Current = false;
                if (ReferenceEquals(sendCancellationRef.Current, cancellation))
                    sendCancellationRef.Current = null;
                cancellation.Dispose();
            }
        }

        async Task StartBroadcastAsync(IReadOnlyList<LocalSendDevice> devices)
        {
            if (node?.State != LocalSendNodeState.Running
                || liveItems.Current.Count == 0
                || busy.Current
                || devices.Count == 0)
                return;

            busy.Current = true;
            setIsSending(true);
            var cancellation = new CancellationTokenSource();
            sendCancellationRef.Current?.Dispose();
            sendCancellationRef.Current = cancellation;
            var batch = liveItems.Current;
            var items = (SendItem[])[.. batch.Select(static item => item.Item)];
            var totalBytes = batch.Sum(static item => item.Length);
            var succeededDevices = 0;
            string? firstError = null;

            try
            {
                for (var index = 0; index < devices.Count; index++)
                {
                    if (cancellation.IsCancellationRequested)
                        break;

                    var device = devices[index];
                    PublishTransferOverlay(
                        device,
                        items,
                        new SendTransferStatus(
                            TransferState.Preparing,
                            device.Alias,
                            0,
                            totalBytes,
                            t.Message(
                                new("App", "SendBroadcastProgress"),
                                ("index", index + 1),
                                ("count", devices.Count),
                                ("device", device.Alias)),
                            IsError: false),
                        new OutgoingOverlayUpdate.Pending());
                    try
                    {
                        // 广播直接走传输服务：逐台复用 SendAsync 会把 isSending
                        // 复位成中间态，让设备区在相邻两台之间短暂恢复可点。
                        var result = await OutgoingTransferService.SendAsync(
                                node!,
                                new SendRequest(Guid.NewGuid(), device, items, totalBytes, Pin: null, cancellation.Token),
                                verifyChecksums,
                                t,
                                value => PublishTransferOverlay(
                                    device,
                                    items,
                                    new SendTransferStatus(
                                        value.State,
                                        device.Alias,
                                        value.BytesTransferred,
                                        value.TotalBytes,
                                        ProgressMessage(t, value.State, device.Alias),
                                        IsError: false),
                                    new OutgoingOverlayUpdate.Pending()),
                                "send-progress")
                            .ConfigureAwait(true);
                        if (result is OutgoingTransferResult.Completed)
                        {
                            succeededDevices++;
                            continue;
                        }

                        // 广播不逐台弹 PIN：需要 PIN 的设备按该台失败处理并继续。
                        firstError ??= result switch
                        {
                            OutgoingTransferResult.PinRequired => t.Message(new("App", "TargetRequiresPin")),
                            OutgoingTransferResult.RateLimited => t.Message(new("App", "RateLimited")),
                            _ => device.Alias,
                        };
                    }
                    catch (OperationCanceledException) when (cancellation.IsCancellationRequested)
                    {
                        break;
                    }
                    catch (Exception exception)
                    {
                        firstError ??= exception.Message;
                    }
                }
            }
            finally
            {
                busy.Current = false;
                if (ReferenceEquals(sendCancellationRef.Current, cancellation))
                    sendCancellationRef.Current = null;
                cancellation.Dispose();
                setIsSending(false);
            }

            var kind = SendBroadcastSummary.Classify(devices.Count, succeededDevices);
            var status = kind switch
            {
                BroadcastOutcomeKind.AllSucceeded => t.Message(
                    new("App", "SendBroadcastComplete"), ("count", devices.Count)),
                BroadcastOutcomeKind.PartiallySucceeded => t.Message(
                    new("App", "SendBroadcastPartial"),
                    ("success", succeededDevices),
                    ("count", devices.Count)),
                _ => t.Message(new("App", "SendBroadcastFailed")),
            };
            PublishTransferOverlay(
                devices[^1],
                items,
                new SendTransferStatus(
                    kind == BroadcastOutcomeKind.AllSucceeded ? TransferState.Completed : TransferState.Failed,
                    devices[^1].Alias,
                    succeededDevices > 0 ? totalBytes : 0,
                    totalBytes,
                    kind == BroadcastOutcomeKind.PartiallySucceeded ? $"{status}{Environment.NewLine}{firstError}" : status,
                    IsError: kind != BroadcastOutcomeKind.AllSucceeded),
                new OutgoingOverlayUpdate.Finished());
            if (kind == BroadcastOutcomeKind.AllSucceeded)
                OutgoingTransferService.NotifyCompleted(
                    t,
                    t.Message(new("App", "SendBroadcastAllLabel"), ("count", devices.Count)),
                    batch.Count,
                    batch.Where(static item => !string.IsNullOrWhiteSpace(item.LocalPath))
                        .Select(static item => item.LocalPath!),
                    AppSettingsStore.Load().NotificationDefaultAction,
                    "send-complete");
            else
                AppNotificationService.Show(
                    t.Message(new("App", "SendTitle")),
                    firstError is null ? status : $"{status}{Environment.NewLine}{firstError}",
                    "send-broadcast-failed");

            if (!keepItemsForMultipleReceivers && succeededDevices > 0)
            {
                var sentIds = batch.Select(static item => item.Id).ToHashSet();
                var remaining = liveItems.Current.Count(item => !sentIds.Contains(item.Id));
                updateSelectedItems(current => current.Where(item => !sentIds.Contains(item.Id)).ToArray());
                setPickerMessage(t.Message(new("App", remaining == 0 ? "NothingSelected" : "SendHint")));
            }
        }

        void PublishTransferOverlay(
            LocalSendDevice device,
            IReadOnlyList<SendItem> items,
            SendTransferStatus state,
            OutgoingOverlayUpdate update)
        {
            var snapshot = new OutgoingTransferSnapshot(
                runtime.Identity,
                device,
                ContentSummary(t, items),
                state.State,
                state.BytesTransferred,
                state.TotalBytes,
                state.Message,
                () =>
                {
                    sendCancellationRef.Current?.Cancel();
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
                OutgoingOverlayUpdate.Finished =>
                    new OutgoingTransferViewState.Finished(snapshot, state.IsError),
            };
            setTransferOverlay(overlay.Current);
        }
    }
}
