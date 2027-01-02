using CommunityToolkit.WinUI.Controls;
using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Input;
using Microsoft.UI.Reactor.Layout;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Components.Devices.DeviceVisuals;
using static AirLane.Controls.SegmentedElement;
using static AirLane.Utilities.ByteSize;

namespace AirLane.Components.Tray;

sealed class TrayFlyoutRoot : Component
{
    public override Element Render()
    {
        var snapshot = UseExternalStore(
            static listener =>
            {
                TrayFlyoutStore.Changed += listener;
                return () => TrayFlyoutStore.Changed -= listener;
            },
            static () => TrayFlyoutStore.Snapshot);
        var locale = AppLocale.Resolve(snapshot.Settings.LanguageIndex);
        var theme = AppTheme.ToElementTheme(snapshot.Settings.ThemeIndex);

        return LocaleProvider(
                locale,
                Component<TrayFlyoutPanel, TrayFlyoutPanelProps>(new(snapshot)),
                AppShell.Resources,
                defaultLocale: "en-US")
            .RequestedTheme(theme)
            .Backdrop(BackdropKind.Mica);
    }
}

sealed record TrayFlyoutPanelProps(TrayFlyoutSnapshot Snapshot);

sealed class TrayFlyoutPanel : Component<TrayFlyoutPanelProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var highContrast = UseHighContrast();
        var (isPinned, setPinned) = UseState(TrayFlyoutHost.IsPinned);
        var snapshot = Props.Snapshot;
        var runtime = snapshot.Runtime;
        var statusText = StatusText(t, runtime.NodeState, runtime.DiscoveryWarning);
        var statusColor = runtime.Error is not null || runtime.NodeState == LocalSendNodeState.Faulted
            ? Theme.SystemCritical
            : runtime.DiscoveryWarning is not null
                ? Theme.SystemCaution
                : runtime.NodeState == LocalSendNodeState.Running
                    ? Theme.SystemSuccess
                    : runtime.NodeState is LocalSendNodeState.Starting or LocalSendNodeState.Stopping
                        ? Theme.SystemAttention
                        : Theme.SecondaryText;
        var transfer = ResolveTransfer(t, snapshot);

        var body = FlexColumn(
                Header(t, statusText, statusColor, snapshot, isPinned, pinned =>
                {
                    TrayFlyoutHost.SetPinned(pinned);
                    setPinned(pinned);
                }),
                (transfer is null
                    ? Border(null).Height(0)
                    : TransferCard(transfer))
                .WithKey("tray-transfer"),
                Component<Lists, TrayFlyoutListsProps>(new(snapshot))
                    .WithKey("tray-lists")
                    .Flex(grow: 1, basis: 0),
                Button(t.Message(new("App", "TrayOpen")), OpenApp)
                    .HAlign(HorizontalAlignment.Stretch)
                    .AutomationName(t.Message(new("App", "TrayOpen")))) with
            {
                RowGap = 12,
            };

        return Border(body)
            .Padding(16)
            .Background(Theme.LayerFill)
            .WithBorder(
                highContrast
                    ? Theme.Ref("SystemColorButtonTextColorBrush")
                    : Theme.Ref("SurfaceStrokeColorFlyoutBrush"),
                highContrast ? 2 : 1)
            .CornerRadius(8)
            .AutomationName(AppPlatform.DisplayName)
            .Landmark(AutomationLandmarkType.Main);

        void OpenApp()
        {
            TrayFlyoutHost.Dismiss();
            TrayFlyoutStore.Restore();
        }
    }

    /// <summary>
    /// 托盘 PIN 重试落库（I6，与单发 D1 同口径）：浮层弹窗提交（pin 非空）勾
    /// 「记住此设备」仅重试 2xx 成功终态 SetPin；401/失败/取消不落库（null
    /// 或未勾＝本会话无记忆意图）。
    /// </summary>
    internal static void PersistRememberedTrayPinRetry(
        LocalSendDevice device,
        string? pin,
        bool remember,
        OutgoingTransferResult result)
    {
        if (pin is { Length: > 0 } && remember && result is OutgoingTransferResult.Completed)
            AirLane.Services.Devices.TrustedDeviceStore.SetPin(device.Fingerprint, pin);
    }

    /// <summary>
    /// 托盘发送「保存值被拒」的作废（I1，与主窗 UseSendTransfer 同规）：
    /// 带保存的设备级 PIN 发送被 401 否定即清记忆——错值不再被后续发送
    /// 携带；浮层弹窗提交的用户输入不触发（重弹链当场改输，记忆未被覆盖）。
    /// 静默动作：不弹任何窗，失败呈现仍走内联状态。
    /// </summary>
    internal static void InvalidateSavedTrayPin(
        LocalSendDevice device,
        OutgoingTransferResult result,
        bool usedSavedPin)
    {
        if (result is OutgoingTransferResult.PinRequired { InvalidPin: true } && usedSavedPin)
            AirLane.Services.Devices.TrustedDeviceStore.SetPin(device.Fingerprint, null);
    }

    private static Element Header(
        IntlAccessor t,
        string statusText,
        ThemeRef statusColor,
        TrayFlyoutSnapshot snapshot,
        bool isPinned,
        Action<bool> setPinned) =>
        (FlexRow(
                VStack(2,
                        SubHeading(AppPlatform.DisplayName)
                            .HeadingLevel(AutomationHeadingLevel.Level1),
                        HStack(8,
                            StatusDot(statusColor),
                            Caption(statusText)
                                .Foreground(Theme.SecondaryText)
                                .LiveRegion()
                                .TextWrapping(TextWrapping.NoWrap)
                                .TextTrimming(TextTrimming.CharacterEllipsis)
                                .ToolTip(statusText)))
                    .Flex(grow: 1, basis: 0),
                AnimatedButtons.TrayService(
                    snapshot.ServerDesired,
                    on =>
                    {
                        if (on)
                            TrayFlyoutStore.StartServer();
                        else
                            TrayFlyoutStore.StopServer();
                    },
                    t.Message(new("App", "TrayReceiveService")),
                    snapshot.ServerDesired
                        ? t.Message(new("App", "TrayReceiveOn"))
                        : t.Message(new("App", "TrayReceiveOff"))),
                AnimatedButtons.TrayPin(
                    isPinned,
                    setPinned,
                    t.Message(new("App", isPinned ? "TrayUnpinPanel" : "TrayPinPanel")),
                    t.Message(new("App", isPinned ? "TrayUnpinPanel" : "TrayPinPanel")))) with
            {
                AlignItems = FlexAlign.Center,
                ColumnGap = 12,
            });

    private static Element NearbyList(
        AppRuntimeState runtime,
        IntlAccessor t,
        OutgoingTransferViewState? outgoing,
        string? dropTargetFingerprint,
        bool isSending,
        bool xamlDropActive,
        Action<string?> setDropTarget,
        Action<LocalSendDevice, DragData> sendDropped)
    {
        if (runtime.NodeState == LocalSendNodeState.Faulted)
        {
            return Caption(t.Message(new("App", "NetworkStartFailed")))
                .Foreground(Theme.SystemCritical)
                .TextWrapping(TextWrapping.WrapWholeWords);
        }

        if (runtime.Devices.Count == 0)
        {
            return Caption(
                    runtime.NodeState == LocalSendNodeState.Running
                        ? t.Message(new("App", "SearchingDevices"))
                        : t.Message(new("App", "TrayServiceStoppedHint")))
                .Foreground(Theme.SecondaryText)
                .TextWrapping(TextWrapping.WrapWholeWords);
        }

        return VStack(4, [
            .. runtime.Devices.Take(8).Select((device, index) =>
                DeviceRow(
                        device,
                        t,
                        outgoing,
                        string.Equals(dropTargetFingerprint, device.Fingerprint, StringComparison.Ordinal),
                        isSending,
                        xamlDropActive,
                        setDropTarget,
                        sendDropped)
                    .PositionInSet(index + 1, runtime.Devices.Count)
                    .WithKey(device.Fingerprint))
        ]).HAlign(HorizontalAlignment.Stretch);
    }

    private static Element DeviceRow(
        LocalSendDevice device,
        IntlAccessor t,
        OutgoingTransferViewState? outgoing,
        bool isDropTarget,
        bool isSending,
        bool xamlDropActive,
        Action<string?> setDropTarget,
        Action<LocalSendDevice, DragData> sendDropped)
    {
        var row = Button(
                Grid(
                    columns: [GridSize.Auto, GridSize.Star(), GridSize.Auto],
                    rows: [GridSize.Auto],
                    DeviceAvatar(device.DeviceType, 32)
                        .Grid(column: 0),
                    VStack(2,
                            TextBlock(device.Alias)
                                .TextTrimming(TextTrimming.CharacterEllipsis)
                                .ToolTip(device.Alias),
                            Caption(DeviceModel(t, device.DeviceModel, device.DeviceType))
                                .Foreground(Theme.SecondaryText)
                                .TextTrimming(TextTrimming.CharacterEllipsis))
                        .Margin(left: 12, right: 8)
                        .VAlign(VerticalAlignment.Center)
                        .Grid(column: 1),
                    DeviceRowIndicator(outgoing, t, device)
                        .VAlign(VerticalAlignment.Center)
                        .Grid(column: 2)),
                () =>
                {
                    TrayFlyoutHost.Dismiss();
                    TrayFlyoutStore.Restore();
                })
            .HAlign(HorizontalAlignment.Stretch)
            .HorizontalContentAlignment(HorizontalAlignment.Stretch)
            .SubtleButton()
            .AutomationName(device.Alias);

        // UAC-off 与 XAML 拖拽面互斥：UacPolicy 关闭态设备行 XAML 面不挂，
        // flyout 窗口级 WM_DROPFILES 兜底由 TrayFlyoutHost 挂接（drop 路由
        // 到主壳入发送列表，无逐行悬停协商）。
        if (xamlDropActive)
        {
            row = row
                .OnDragEnter(args =>
                {
                    if (isSending || !args.Data.HasFormat(StandardDataFormats.StorageItems))
                        return;

                    args.AcceptedOperation = DragOperations.Copy;
                    setDropTarget(device.Fingerprint);
                })
                .OnDragOver(args =>
                {
                    if (isSending || !args.Data.HasFormat(StandardDataFormats.StorageItems))
                        return;

                    args.AcceptedOperation = DragOperations.Copy;
                    args.UIOverride.Caption = t.Message(
                        new("App", "TrayDropToSend"),
                        ("device", device.Alias));
                    args.UIOverride.IsCaptionVisible = true;
                    args.UIOverride.IsGlyphVisible = true;
                })
                .OnDragLeave(_ => setDropTarget(null))
                .OnDrop(args =>
                {
                    setDropTarget(null);
                    if (isSending || !args.Data.HasFormat(StandardDataFormats.StorageItems))
                        return;

                    args.AcceptedOperation = DragOperations.Copy;
                    sendDropped(device, args.Data);
                }, acceptedOps: DragOperations.Copy);
        }

        return isDropTarget
            ? row.Background(Theme.SystemAttentionBackground).WithBorder(Theme.SystemAttention)
            : row;
    }

    // Mirrors the macOS menu device item: the row tail shows a live status
    // indicator (idle-online dot, in-flight progress, delivered checkmark)
    // beside the compact icon + name + subtitle layout. 发送态行尾升真进度
    // （百分比+微型进度条，数据源=Snapshot.Outgoing 连续重发布）；顶部
    // TransferCard 已是 determinate 真进度不重造。
    private static Element DeviceRowIndicator(
        OutgoingTransferViewState? outgoing,
        IntlAccessor t,
        LocalSendDevice device) => RowTransferState(outgoing, device.Fingerprint) switch
    {
        TrayDeviceTransferState.Sending => RowSendingTail(outgoing, t, device),
        TrayDeviceTransferState.Sent => TextBlock(AppIcons.Success)
            .FontFamily(AppFonts.Symbols)
            .FontSize(14)
            .Foreground(Theme.Accent)
            .AccessibilityHidden(),
        _ => StatusDot(Theme.SystemSuccess),
    };

    private static Element RowSendingTail(OutgoingTransferViewState? outgoing, IntlAccessor t, LocalSendDevice device)
    {
        var (determinate, percent) = RowTailProgress(outgoing, device.Fingerprint);
        if (!determinate)
            return ProgressIndeterminate()
                .Width(16)
                .Height(16)
                .AutomationName(t.Message(new("App", "SendingToDevice"), ("device", device.Alias)));
        var rounded = (int)Math.Round(percent);
        // 百分比+微型进度条：行尾 16px 转圈的真进度升级（0-100 钳制）。
        return VStack(2,
                Caption($"{rounded}%")
                    .Foreground(Theme.SecondaryText),
                Progress(percent)
                    .Width(48)
                    .MinHeight(3)
                    .AutomationName(t.Message(new("App", "SendingToDevice"), ("device", device.Alias))))
            .HAlign(HorizontalAlignment.Right);
    }

    /// <summary>
    /// 发送行行尾进度（纯函数供单测）：determinate=出站会话在途且 TotalBytes&gt;0
    /// 且 Transferring 态（0-100 百分比，进度流逐帧重算）；Preparing/
    /// WaitingForAcceptance（含 PIN 等待）或 TotalBytes&lt;=0=indeterminate——与
    /// 顶部卡 ResolveTransfer 的 indeterminate 边界同口径维持。
    /// </summary>
    internal static (bool Determinate, double Percent) RowTailProgress(
        OutgoingTransferViewState? outgoing,
        string fingerprint)
    {
        if (outgoing is not { TotalBytes: > 0, State: TransferState.Transferring } active
            || !string.Equals(active.Receiver.Fingerprint, fingerprint, StringComparison.Ordinal))
            return (false, 0);
        return (true, Math.Clamp(active.BytesTransferred * 100d / active.TotalBytes, 0, 100));
    }

    private static TrayDeviceTransferState RowTransferState(
        OutgoingTransferViewState? outgoing,
        string fingerprint)
    {
        if (outgoing is not { } active
            || active.Receiver is not { } receiver
            || !string.Equals(receiver.Fingerprint, fingerprint, StringComparison.Ordinal))
            return TrayDeviceTransferState.Online;

        return active switch
        {
            OutgoingTransferViewState.Finished { IsError: false } => TrayDeviceTransferState.Sent,
            OutgoingTransferViewState.Pending or OutgoingTransferViewState.AwaitingPin =>
                TrayDeviceTransferState.Sending,
            _ => TrayDeviceTransferState.Online,
        };
    }

    private static Element HistoryList(IReadOnlyList<ReceiveHistoryEntry> entries, IntlAccessor t)
    {
        if (entries.Count == 0)
        {
            return Caption(t.Message(new("App", "HistoryEmpty")))
                .Foreground(Theme.SecondaryText)
                .TextWrapping(TextWrapping.WrapWholeWords);
        }

        return VStack(4, [
            .. entries.Take(8).Select((entry, index) =>
                HistoryRow(entry)
                    .PositionInSet(index + 1, entries.Count)
                    .WithKey(entry.Id.ToString("N")))
        ]).HAlign(HorizontalAlignment.Stretch);
    }

    private static Element HistoryRow(ReceiveHistoryEntry entry)
    {
        var when = entry.ReceivedAt.ToLocalTime().ToString("MM-dd HH:mm");
        var detail = $"{entry.SenderAlias}  ·  {when}";
        // 文本条目无落盘路径：图标与标题走预览形态，点击回主窗查看详情。
        var title = entry.DisplayTitle;
        return Button(
                Grid(
                    columns: [GridSize.Auto, GridSize.Star()],
                    rows: [GridSize.Auto],
                    Border(Icon(FileTypeGlyphs.ForKind(entry.GlyphKind)).AccessibilityHidden())
                        .Size(32, 32)
                        .CornerRadius(16)
                        .Background(Theme.SubtleFill)
                        .Grid(column: 0),
                    VStack(2,
                            TextBlock(title)
                                .TextTrimming(TextTrimming.CharacterEllipsis)
                                .ToolTip(title),
                            Caption(detail)
                                .Foreground(Theme.SecondaryText)
                                .TextTrimming(TextTrimming.CharacterEllipsis)
                                .ToolTip(detail))
                        .Margin(left: 12)
                        .VAlign(VerticalAlignment.Center)
                        .Grid(column: 1)),
                () =>
                {
                    if (File.Exists(entry.Path) || Directory.Exists(entry.Path))
                        ShellLauncher.Open(entry.Path);
                    else
                    {
                        TrayFlyoutHost.Dismiss();
                        TrayFlyoutStore.Restore();
                    }
                })
            .HAlign(HorizontalAlignment.Stretch)
            .HorizontalContentAlignment(HorizontalAlignment.Stretch)
            .SubtleButton()
            .AutomationName(title);
    }

    private static Element TransferCard(TrayFlyoutTransfer transfer)
    {
        var progress = transfer.TotalBytes <= 0
            ? 0
            : Math.Clamp(transfer.BytesTransferred * 100d / transfer.TotalBytes, 0, 100);
        return Button(
                VStack(8,
                    BodyStrong(transfer.Title)
                        .TextTrimming(TextTrimming.CharacterEllipsis)
                        .ToolTip(transfer.Title),
                    Caption(transfer.Peer)
                        .Foreground(Theme.SecondaryText)
                        .TextTrimming(TextTrimming.CharacterEllipsis),
                    Caption(transfer.Status)
                        .Foreground(Theme.SecondaryText)
                        .TextWrapping(TextWrapping.WrapWholeWords),
                    transfer.Indeterminate
                        ? ProgressIndeterminate().AutomationName(transfer.Status)
                        : transfer.TotalBytes > 0
                            ? Progress(progress).AutomationName(transfer.Status)
                            : null,
                    transfer is { TotalBytes: > 0, Indeterminate: false }
                        ? Caption($"{FormatBytes(transfer.BytesTransferred)} / {FormatBytes(transfer.TotalBytes)}")
                            .Foreground(Theme.TertiaryText)
                        : null),
                () =>
                {
                    TrayFlyoutHost.Dismiss();
                    TrayFlyoutStore.Restore();
                })
            .Padding(16)
            .CornerRadius(8)
            .Background(Theme.CardBackground)
            .WithBorder(Theme.CardStroke)
            .HAlign(HorizontalAlignment.Stretch)
            .HorizontalContentAlignment(HorizontalAlignment.Stretch)
            .AutomationName($"{transfer.Title}, {transfer.Status}");
    }

    private static TrayFlyoutTransfer? ResolveTransfer(IntlAccessor t, TrayFlyoutSnapshot snapshot)
    {
        if (snapshot.IncomingProgress is { } incoming
            && !string.IsNullOrWhiteSpace(incoming.Title))
        {
            return new(
                incoming.Title,
                t.Message(new("App", "TrayFromPeer"), ("peer", incoming.Peer)),
                incoming.Status,
                incoming.BytesTransferred,
                incoming.TotalBytes,
                incoming.Indeterminate);
        }

        var offer = snapshot.Runtime.IncomingTransfers.FirstOrDefault();
        if (offer is not null)
        {
            var title = offer.Items.Count == 1
                ? offer.Items[0].FileName
                : t.Message(new("App", "ContentItems"), ("count", offer.Items.Count));
            return new(
                title,
                t.Message(new("App", "TrayFromPeer"), ("peer", offer.Sender.Alias)),
                t.Message(new("App", "TrayWaitingReceive")),
                0,
                offer.Items.Sum(static item => item.Size),
                Indeterminate: true);
        }

        if (snapshot.Outgoing is { IsPending: true } outgoing)
        {
            return new(
                outgoing.ContentSummary,
                t.Message(new("App", "TrayToPeer"), ("peer", outgoing.Receiver.Alias)),
                outgoing.Status,
                outgoing.BytesTransferred,
                outgoing.TotalBytes,
                outgoing.TotalBytes <= 0
                || outgoing.State is TransferState.Preparing or TransferState.WaitingForAcceptance);
        }

        return null;
    }

    private static Element StatusDot(ThemeRef color) => Border(null)
        .Size(8, 8)
        .CornerRadius(4)
        .Background(color)
        .VAlign(VerticalAlignment.Center)
        .AccessibilityHidden();

    private static string StatusText(
        IntlAccessor t,
        LocalSendNodeState state,
        string? discoveryWarning) => state switch
    {
        LocalSendNodeState.Starting => t.Message(new("App", "NodeStarting")),
        LocalSendNodeState.Running when discoveryWarning is not null =>
            t.Message(new("App", "NodeDiscoveryLimited")),
        LocalSendNodeState.Running => t.Message(new("App", "NodeRunning")),
        LocalSendNodeState.Faulted => t.Message(new("App", "NodeFaulted")),
        LocalSendNodeState.Stopping => t.Message(new("App", "NodeStopping")),
        LocalSendNodeState.Created or LocalSendNodeState.Stopped or LocalSendNodeState.Disposed =>
            t.Message(new("App", "NodeDisconnected")),
    };

    sealed class Lists : Component<TrayFlyoutListsProps>
    {
        public override Element Render()
        {
            var t = UseIntl();
            var theme = AppTheme.ToElementTheme(Props.Snapshot.Settings.ThemeIndex);
            var runtime = Props.Snapshot.Runtime;
            var history = UseExternalStore(
                static listener =>
                {
                    ReceiveHistoryStore.Changed += listener;
                    return () => ReceiveHistoryStore.Changed -= listener;
                },
                static () => ReceiveHistoryStore.Entries);
            var (tab, setTab) = UseState(0);
            var (dropTargetFingerprint, setDropTargetFingerprint) = UseState<string?>(null);
            var (isSending, setSending) = UseState(false);
            var (dropStatus, setDropStatus) = UseState<TrayDropStatus?>(null);
            var (pendingPin, setPendingPin) = UseState<TrayPendingSend?>(null);
            var (pin, setPin) = UseState(string.Empty);
            // 记住此设备勾选（默认勾，与发送链 D1 同语义）：浮层提交携带
            // remember 位——勾选时仅重试成功终态落库（I6），不勾仅当次使用。
            var (rememberPin, setRememberPin) = UseState(true);
            var nearby = t.Message(new("App", "TrayNearbyTab"));
            var historyTab = t.Message(new("App", "TrayHistoryTab"));
            var tabItems = UseMemo(
                () => new object[]
                {
                    new SegmentedItem { Content = nearby },
                    new SegmentedItem { Content = historyTab },
                },
                nearby,
                historyTab);

            var nearbyContent = ScrollView(
                    NearbyList(
                        runtime,
                        t,
                        Props.Snapshot.Outgoing,
                        dropTargetFingerprint,
                        isSending,
                        UacPolicy.XamlDropSurfacesActive,
                        setDropTargetFingerprint,
                        (device, data) => _ = SendDroppedAsync(device, data)))
                .HorizontalContentAlignment(HorizontalAlignment.Stretch);
            var historyContent = ScrollView(HistoryList(history, t))
                .HorizontalContentAlignment(HorizontalAlignment.Stretch);

            var content = FlexColumn(
                    Segmented(
                            selectedIndex: tab,
                            onSelectedIndexChanged: setTab,
                            items: tabItems)
                        .HAlign(HorizontalAlignment.Stretch)
                        .WithKey("tray-segmented"),
                    dropStatus is not { } status
                        ? null
                        : Caption(status.Message)
                            .Foreground(status.IsError ? Theme.SystemCritical : Theme.SecondaryText)
                            .LiveRegion(status.IsError
                                ? AutomationLiveSetting.Assertive
                                : AutomationLiveSetting.Polite)
                            .TextWrapping(TextWrapping.WrapWholeWords),
                    Component<SegmentedContentSwitcher, SegmentedContentSwitcherProps>(
                            new(tab, nearbyContent, historyContent))
                        .Flex(grow: 1, basis: 0)) with
                {
                    RowGap = 12,
                };

            return Grid(
                columns: [GridSize.Star()],
                rows: [GridSize.Star()],
                content.Grid(row: 0, column: 0),
                Component<TransferPinDialog, TransferPinDialogProps>(new(
                        pendingPin is not null,
                        pendingPin?.Device.Alias ?? string.Empty,
                        pin,
                        setPin,
                        pendingPin?.Error,
                        rememberPin,
                        setRememberPin,
                        ClosePinDialog))
                    .Grid(row: 0, column: 0));

            void ClosePinDialog(ContentDialogResult result)
            {
                var request = pendingPin;
                var submittedPin = pin.Trim();
                setPendingPin(null);
                setPin(string.Empty);
                if (result == ContentDialogResult.Primary
                    && request is not null
                    && submittedPin.Length > 0)
                {
                    _ = SendPayloadAsync(request.Device, request.Payload, submittedPin, rememberPin);
                }
            }

            async Task SendDroppedAsync(
                LocalSendDevice device,
                DragData data)
            {
                try
                {
                    setDropStatus(null);
                    var payload = await DroppedSendItemReader.ReadAsync(data);
                    if (payload.Items.Count == 0)
                    {
                        setDropStatus(new TrayDropStatus.Error(
                            t.Message(new("App", "DroppedItemsEmpty"))));
                        return;
                    }

                    await SendPayloadAsync(device, payload, pin: null);
                }
                catch (Exception exception)
                {
                    AppDiagnostics.Report("Could not prepare files dropped on a tray device", exception);
                    setDropStatus(new TrayDropStatus.Error(t.Message(
                        new("App", "DropItemsFailed"),
                        ("error", exception.Message))));
                }
            }

            async Task SendPayloadAsync(
                LocalSendDevice device,
                DroppedSendPayload payload,
                string? pin,
                bool remember = false)
            {
                // 设备级 PIN 自动携带（D7）：浮层 PIN 输入的重发传用户输入值，
                // 其余路径（拖放首发起）用保存的设备级 PIN。
                var effectivePin = pin ?? AirLane.Services.Devices.TrustedDeviceStore.GetPin(device.Fingerprint);
                setSending(true);
                setDropStatus(new TrayDropStatus.Information(
                    t.Message(new("App", "SendingToDevice"), ("device", device.Alias))));
                try
                {
                    var result = await TrayFlyoutStore.SendAsync(new(
                        device,
                        payload.Items,
                        payload.TotalBytes,
                        effectivePin,
                        payload.LocalPaths));
                    TrayDropStatus? status = result switch
                    {
                        OutgoingTransferResult.Completed => new TrayDropStatus.Information(
                            t.Message(new("App", "SentToDevice"), ("device", device.Alias))),
                        OutgoingTransferResult.PinRequired => null,
                        OutgoingTransferResult.RateLimited => new TrayDropStatus.Error(
                            t.Message(new("App", "RateLimited"))),
                        OutgoingTransferResult.Cancelled => new TrayDropStatus.Information(
                            t.Message(new("App", "TransferCancelled"))),
                        OutgoingTransferResult.Failed failed => new TrayDropStatus.Error(failed.Failure.Message),
                        OutgoingTransferResult.PeerBusy => new TrayDropStatus.Error(
                            t.Message(new("App", "TransferPeerBusy"))),
                        OutgoingTransferResult.Declined declined => new TrayDropStatus.Error(
                            TransferPresentation.DeclinedMessage(t, declined.Reason, device.Alias)),
                    };
                    setDropStatus(status);
                    if (result is OutgoingTransferResult.PinRequired required)
                    {
                        if (pin is not null)
                        {
                            // 浮层弹窗提交的 PIN 被拒：弹窗重开带错因当场重输
                            // （与主窗 PIN 弹窗重试同语义），不引导设置页。
                            // 重弹复位默认勾：上一弹窗的取消勾不跨重弹残留
                            // （与主窗 OutgoingTransferOverlay 同规）。
                            setRememberPin(true);
                            setPendingPin(new(
                                device,
                                payload,
                                required.InvalidPin ? t.Message(new("App", "PinIncorrect")) : null));
                        }
                        else if (effectivePin is not null)
                        {
                            // 保存的设备级 PIN 被拒：先作废该记忆（I1，与主窗同规——
                            // 错值不再被后续托盘发送携带），内联错误引导到设置页更新，
                            // 不转浮层 PIN 输入（保存值已按无输入机会语义携带）。
                            InvalidateSavedTrayPin(device, required, usedSavedPin: true);
                            setDropStatus(new TrayDropStatus.Error(
                                t.Message(new("App", "SendPinRejectedGuide"), ("device", device.Alias))));
                        }
                        else
                        {
                            // 无记忆被拒首弹：不触碰 remember 状态（跨设备重置
                            // 现状保留——重弹复位只作用于提交被拒的重弹分支）。
                            setPendingPin(new(
                                device,
                                payload,
                                required.InvalidPin ? t.Message(new("App", "PinIncorrect")) : null));
                        }
                    }

                    // I6（与单发 D1 同口径）：浮层弹窗提交（pin 非空）勾
                    // 「记住此设备」仅重试 2xx 成功终态落库；401/失败/取消
                    // 不落库（重弹链当场改输，记忆不被错值覆盖）。
                    PersistRememberedTrayPinRetry(device, pin, remember, result);
                }
                catch (OperationCanceledException) when (runtime.NodeState is not LocalSendNodeState.Running)
                {
                    // node 停止/换会话中断：取消口径（协调器终态行同口径呈现）。
                    setDropStatus(new TrayDropStatus.Information(
                        t.Message(new("App", "TransferCancelled"))));
                }
                catch (Exception exception)
                {
                    AppDiagnostics.Report("Could not send files from the tray flyout", exception);
                    setDropStatus(new TrayDropStatus.Error(exception.Message));
                }
                finally
                {
                    setSending(false);
                }
            }
        }
    }
}

sealed record TrayFlyoutListsProps(TrayFlyoutSnapshot Snapshot);

// Tray device-row tail state, matching the macOS menu device item's
// idle / connecting / connected indicator progression.
enum TrayDeviceTransferState
{
    Online,
    Sending,
    Sent,
}

sealed record TrayPendingSend(
    LocalSendDevice Device,
    DroppedSendPayload Payload,
    string? Error);

union TrayDropStatus(TrayDropStatus.Information, TrayDropStatus.Error)
{
    public sealed record Information(string Message);

    public sealed record Error(string Message);

    public string Message => this switch
    {
        Information(var message) => message,
        Error(var message) => message,
    };

    public bool IsError => this is Error;
}

sealed record TrayFlyoutTransfer(
    string Title,
    string Peer,
    string Status,
    long BytesTransferred,
    long TotalBytes,
    bool Indeterminate);
