using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Layout;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Controls.AnimatedReflowPanelElement;
using static AirLane.Components.Transfers.TransferOverlayVisuals;
using static AirLane.Pages.Send.SelectedSendItemOperations;
using Microsoft.UI.Reactor.Localization;
using static AirLane.Pages.Send.SendPageVisuals;
using static AirLane.Services.Devices.SendDeviceResolver;

namespace AirLane.Pages.Send;

sealed class SendPage : Component<SendPageProps>
{
    public override Element Render() => RenderEachTime(context =>
    {
        var t = context.UseIntl();
        var window = context.UseWindow();
        var reduceMotion = context.UseReducedMotion();
        var (observedWindowWidth, _) = context.UseWindowSize();
        var currentWindowWidth = window?.NativeWindow.Bounds.Width ?? observedWindowWidth;
        var isWideLayout = currentWindowWidth >= AppLayout.WideBreakpoint;
        var (_, refreshCachedPage) = context.UseReducer(0);
        var navigation = context.UseNavigation<AppRoute>();
        var selectedItems = Props.SelectedItems;
        var updateSelectedItems = Props.UpdateSelectedItems;
        var (pickerMessage, setPickerMessage) = context.UseState(t.Message(new("App", "NothingSelected")));
        var (text, setText) = context.UseState(string.Empty);
        var (showTextDialog, setShowTextDialog) = context.UseState(false);
        var (showAddressDialog, setShowAddressDialog) = context.UseState(false);
        var (renameItemId, setRenameItemId) = context.UseState<Guid?>(null);
        var (renameFileName, setRenameFileName) = context.UseState(string.Empty);
        var (showFavoritesDialog, setShowFavoritesDialog) = context.UseState(false);
        var (favoriteEdit, setFavoriteEdit) = context.UseState<FavoriteDeviceEdit?>(null);
        var (favoriteToDelete, setFavoriteToDelete) = context.UseState<FavoriteDevice?>(null);
        var (deviceFavoriteDraft, setDeviceFavoriteDraft) = context.UseState<FavoriteDevice?>(null);
        var (deviceFavoriteToDelete, setDeviceFavoriteToDelete) = context.UseState<FavoriteDevice?>(null);
        var (deviceToRemove, setDeviceToRemove) = context.UseState<LocalSendDevice?>(null);
        var (verificationDevice, setVerificationDevice) = context.UseState<LocalSendDevice?>(null);
        var (showBroadcastDialog, setShowBroadcastDialog) = context.UseState(false);
        var (manualAddress, setManualAddress) = context.UseState(string.Empty);
        var (manualAddressError, setManualAddressError) = context.UseState<string?>(null);
        var (isResolvingAddress, setResolvingAddress) = context.UseState(false);
        var (recentManualAddress, setRecentManualAddress) = context.UseState(RecentManualAddressStore.Load());
        var favorites = context.UseExternalStore(
            listener =>
            {
                FavoriteDeviceStore.Changed += listener;
                return () => FavoriteDeviceStore.Changed -= listener;
            },
            static () => FavoriteDeviceStore.Entries);
        // 多选集合会话态：勾选只进本会话内存（发送页是即时操作面，不入设置持久化）；
        // 版本镜像触发重渲染，与待发内容状态完全隔离（点卡即发不消费勾选集合）。
        var (_, updateSelectionVersion) = context.UseReducer(0);
        var selectionRef = context.UseRef<SendTargetsSelection?>();
        var selection = selectionRef.Current ??= new SendTargetsSelection();
        context.UseEffect(() =>
        {
            void OnSelectionChanged() => updateSelectionVersion(version => version + 1);
            selection.Changed += OnSelectionChanged;
            return () => selection.Changed -= OnSelectionChanged;
        }, selection);
        // 出站传输列表区（全量会话，含排队与后台自动同步）。
        var transferRows = context.UseExternalStore(
            listener =>
            {
                Services.Transfers.OutgoingTransferListStore.Changed += listener;
                return () => Services.Transfers.OutgoingTransferListStore.Changed -= listener;
            },
            static () => Services.Transfers.OutgoingTransferListStore.Rows);
        // 批次汇总区（单槽呈现态）：最近一次含失败批次的完整失败清单，逐行
        // 挂共享重发（RetryOutgoingTransfer 经本页发送控制器标准链提交）。
        var batchSummary = context.UseExternalStore(
            listener =>
            {
                Services.Transfers.OutgoingBatchSummaryStore.Changed += listener;
                return () => Services.Transfers.OutgoingBatchSummaryStore.Changed -= listener;
            },
            static () => Services.Transfers.OutgoingBatchSummaryStore.Current);
        var shareSource = context.UseRef<WindowsShareSource?>();
        var transfer = context.UseSendTransfer(
            Props.Node,
            Props.Runtime,
            selectedItems,
            updateSelectedItems,
            Props.KeepItemsForMultipleReceivers,
            Props.VerifyChecksums,
            Props.SetTransferOverlay,
            setPickerMessage,
            setRecentManualAddress,
            t);
        var enqueueFavoriteShare = context.UseFavoriteShareSend(Props.Node, Props.Runtime, transfer,
            t, setPickerMessage, setResolvingAddress);
        var itemSelection = context.UseSendItemSelection(
            pickerMessage,
            setPickerMessage,
            Props.ShareTargetPayload,
            Props.ConsumeShareTargetPayload,
            updateSelectedItems,
            enqueueFavoriteShare,
            t);

        context.UseEffect(() => () =>
        {
            shareSource.Current?.Dispose();
            shareSource.Current = null;
        });

        // A cached page keeps its previous hook state while it is outside the active tree.
        // Reconcile it before the transition and read the live window bounds so a resize
        // performed on another page is reflected immediately when Send becomes visible.
        context.UseNavigationLifecycle(
            onNavigatingTo: _ => refreshCachedPage(value => value + 1));

        var previousNavigationFavorite = context.UseRef<string?>();
        context.UseEffect(() =>
        {
            if (Props.NavigationFavoriteFingerprint is not null)
                setShowFavoritesDialog(true);
            else if (previousNavigationFavorite.Current is not null)
                setShowFavoritesDialog(false);
            previousNavigationFavorite.Current = Props.NavigationFavoriteFingerprint;
        }, Props.NavigationFavoriteFingerprint);

        // Clipboard APIs require the UI/STA thread. Use a synchronous command dispatcher
        // to start the existing async flow there; an ExecuteAsync command is intentionally
        // avoided because UseCommand runs async command bodies on the thread pool.
        var pasteCommand = context.UseCommand(StandardCommand.Paste(() =>
            {
                _ = itemSelection.AddClipboardAsync();
            }) with
        {
            Label = t.Message(new("App", "Clipboard")),
            Description = t.Message(
                    new("App", "ChooseItem"),
                    ("item", t.Message(new("App", "Clipboard")))),
            DebounceMs = 250,
        });

        var selectionGrid = Grid(
                columns:
                [
                    GridSize.Star().MinSize(88),
                    GridSize.Star().MinSize(88),
                    GridSize.Star().MinSize(88),
                    GridSize.Star().MinSize(88),
                ],
                rows: [GridSize.Auto],
                AnimatedButtons.FileSelection(
                        t.Message(new("App", "File")),
                        t.Message(
                            new("App", "ChooseItem"),
                            ("item", t.Message(new("App", "File")))),
                        () => _ = itemSelection.PickFileAsync())
                    .Grid(column: 0),
                AnimatedButtons.FolderSelection(
                        t.Message(new("App", "Folder")),
                        t.Message(
                            new("App", "ChooseItem"),
                            ("item", t.Message(new("App", "Folder")))),
                        () => _ = itemSelection.PickFolderAsync())
                    .Grid(column: 1),
                AnimatedButtons.TextSelection(
                        t.Message(new("App", "Text")),
                        t.Message(
                            new("App", "ChooseItem"),
                            ("item", t.Message(new("App", "Text")))),
                        () => setShowTextDialog(true))
                    .Grid(column: 2),
                AnimatedButtons.ClipboardSelection(
                        t.Message(new("App", "Clipboard")),
                        t.Message(
                            new("App", "ChooseItem"),
                            ("item", t.Message(new("App", "Clipboard")))),
                        () => pasteCommand.Execute?.Invoke(),
                        pasteCommand.IsEnabled)
                    .Grid(column: 3)) with
        {
            ColumnSpacing = 12,
        };

        Element selectedItemsCard = Component<SendItemsCard, SendItemsCardProps>(new(
                selectedItems,
                updateSelectedItems,
                pickerMessage,
                setPickerMessage,
                isWideLayout,
                Props.ExpandDragDropToEntireApp,
                Props.FilePreviewEnabled,
                Props.PreviewProvider,
                Props.PreviewExecutablePath,
                window?.NativeWindow is not null,
                ShareItemAsync,
                item =>
                {
                    setRenameFileName(ProtocolLeafName(item.Item.FileName));
                    setRenameItemId(item.Id);
                },
                itemSelection.AddDroppedItemsAsync))
            .HAlign(HorizontalAlignment.Stretch)
            .VAlign(VerticalAlignment.Stretch);

        Element nearbyDevicesCard = Component<SendDevicesCard, SendDevicesCardProps>(new(
                Props.Runtime,
                favorites,
                isWideLayout,
                transfer.IsSending,
                isResolvingAddress,
                showAddressDialog,
                showFavoritesDialog,
                Props.KeepItemsForMultipleReceivers,
                Props.SetKeepItemsForMultipleReceivers,
                Props.RefreshAsync,
                OpenAddressDialog,
                OpenFavoritesDialog,
                () =>
                {
                    if (selectedItems.Count == 0)
                    {
                        setPickerMessage(t.Message(new("App", "SelectContentFirst")));
                        return;
                    }

                    if (Props.Node?.State != LocalSendNodeState.Running)
                        return;
                    WebShareLaunch.Items = (SendItem[])
                    [
                        .. selectedItems.Select(static item => item.Item)
                    ];
                    // DrillIn 消费点（render 上下文）：reduce-motion 经
                    // AppNavigation.DrillInFor 并入统一动画判据。
                    navigation.Navigate(AppRoute.WebShare, AppNavigation.DrillInFor(reduceMotion));
                },
                () =>
                {
                    if (selectedItems.Count == 0)
                    {
                        setPickerMessage(t.Message(new("App", "SelectContentFirst")));
                        return;
                    }

                    setShowBroadcastDialog(true);
                },
                (device, source) =>
                {
                    if (selectedItems.Count == 0)
                    {
                        setPickerMessage(t.Message(new("App", "SelectContentFirst")));
                        return;
                    }

                    _ = transfer.StartAsync(device, null, null);
                },
                Props.OpenDeviceDetails,
                (device, favorite) =>
                {
                    if (favorite is null)
                        setDeviceFavoriteDraft(CreateFavorite(device));
                    else
                        setDeviceFavoriteToDelete(favorite);
                },
                device => setVerificationDevice(device),
                RemoveDevice: device => setDeviceToRemove(device),
                IsTargetSelected: device => selection.IsSelected(device.Fingerprint),
                ToggleTargetSelection: device => selection.Toggle(device.Fingerprint),
                StartSelectedSend: devices => _ = transfer.StartSelectedAsync(devices),
                SelectedTargetCount: selection.Count,
                HasSendableContent: selectedItems.Count > 0))
            .HAlign(HorizontalAlignment.Stretch)
            .VAlign(VerticalAlignment.Stretch);

        // Stable native slots let Composition animate the same cards across breakpoints.
        // 进行中的传输列表区落在发送卡与设备卡之间；无进行中会话不占位。
        var contentSlots = new List<Element>
        {
            Border(selectedItemsCard).WithKey("selected-items"),
        };
        if (transferRows.Count > 0)
        {
            contentSlots.Add(Border(
                    Component<Components.Transfers.OutgoingTransfersCard, Components.Transfers.OutgoingTransfersCardProps>(
                        new(transferRows)))
                .WithKey("outgoing-transfers"));
        }

        if (batchSummary is { } summary)
        {
            contentSlots.Add(Border(
                    Component<Components.Transfers.OutgoingBatchSummaryCard, Components.Transfers.OutgoingBatchSummaryCardProps>(
                        new(summary, BatchSummaryStatusText(t, summary), row => RetryBatchRowAsync(row, summary.SourcePaths))))
                .WithKey("outgoing-batch-summary"));
        }

        contentSlots.Add(Border(nearbyDevicesCard).WithKey("nearby-devices"));
        Element contentCards = (AnimatedReflowPanel(children: [.. contentSlots]) with
        {
            Orientation = isWideLayout ? Orientation.Horizontal : Orientation.Vertical,
            Spacing = 16,
            // 布局动画判据并轨（统一挂载判据）：reduce-motion 或系统
            // ClientAreaAnimation 关任一成立＝不挂 reflow 位移动画。
            AnimationsEnabled = !SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion),
        }).HAlign(HorizontalAlignment.Stretch);
        if (isWideLayout)
            contentCards = contentCards.VAlign(VerticalAlignment.Stretch).Flex(grow: 1, basis: 0);

        var pageBody = (FlexColumn(
                    VStack(12,
                        // UAC 关闭环境 WinUI XAML drag-drop 管线失效（上游
                        // microsoft-ui-xaml #10119），拖拽发送改走 WM_DROPFILES
                        // 原生兜底：顶部常驻引导说明通道差异（仅本地文件/
                        // 文件夹，虚拟内容不支持；选择文件/文件夹/文本/剪贴
                        // 板、命令行与托盘发送不受影响）。
                        UacPolicy.Disabled
                            ? (InfoBar(
                                    t.Message(new("App", "SettingsExpandDragDrop")),
                                    t.Message(new("App", "DragDropUacOffGuidance"))) with
                                {
                                    Severity = InfoBarSeverity.Warning,
                                    IsOpen = true,
                                    IsClosable = false,
                                })
                                .HAlign(HorizontalAlignment.Stretch)
                            : null,
                        Subtitle(t.Message(new("App", "ChooseContent")))
                            .HeadingLevel(AutomationHeadingLevel.Level2),
                        selectionGrid),
                    contentCards) with
        {
            RowGap = 20,
        })
            .VAlign(isWideLayout ? VerticalAlignment.Stretch : VerticalAlignment.Top);

        var pageContainer = CommandHost(
            [pasteCommand],
            Border(pageBody)
                .Padding(AppLayout.PagePadding)
                .MaxWidth(AppLayout.PageMaxWidth)
                .HAlign(HorizontalAlignment.Stretch)
                .VAlign(isWideLayout ? VerticalAlignment.Stretch : VerticalAlignment.Top)
                .AutomationName(t.Message(new("App", "SendTitle")))
                .Landmark(AutomationLandmarkType.Main));

        var page = Grid(
            columns: [GridSize.Star()],
            rows: [GridSize.Star()],
            pageContainer.Grid(row: 0, column: 0),
            Component<SendTextDialog, SendTextDialogProps>(new(
                    showTextDialog,
                    text,
                    setText,
                    value =>
                    {
                        var item = new SendTextItem(value);
                        itemSelection.Add((SelectedSendItem[])
                        [
                            new(
                                Guid.NewGuid(),
                                item,
                                t.Message(new("App", "TextMessage")),
                                TextLength(value),
                                SelectedSendItemKind.Text)
                        ]);
                    },
                    () => setShowTextDialog(false)))
                .Grid(row: 0, column: 0),
            Component<SendAddressDialog, SendAddressDialogProps>(new(
                    showAddressDialog,
                    manualAddress,
                    setManualAddress,
                    value => TryParseAddress(value, out _, out _),
                    manualAddressError,
                    () => setManualAddressError(null),
                    isResolvingAddress,
                    recentManualAddress,
                    UseRecentAddress,
                    value => _ = SendToAddressAsync(value),
                    () => setShowAddressDialog(false)))
                .Grid(row: 0, column: 0),
            RenameDialog().Grid(row: 0, column: 0),
            Component<FavoriteDevicesDialog, FavoriteDevicesDialogProps>(new(
                    favorites,
                    Props.NavigationFavoriteFingerprint,
                    showFavoritesDialog,
                    SendFavorite,
                    () => setShowFavoritesDialog(false),
                    () => setFavoriteEdit(new FavoriteDeviceEdit.Create(
                        new FavoriteDevice(
                            $"manual:{Guid.NewGuid():N}",
                            string.Empty,
                            string.Empty,
                            LocalSendOptions.DefaultPort))),
                    favorite => setFavoriteEdit(new FavoriteDeviceEdit.Update(favorite)),
                    setFavoriteToDelete,
                    () =>
                    {
                        setShowFavoritesDialog(false);
                        if (Props.NavigationFavoriteFingerprint is { } fingerprint)
                            Props.ConsumeNavigationFavorite(fingerprint);
                    }))
                .Grid(row: 0, column: 0),
            favoriteEdit is null
                ? null
                : Component<FavoriteDeviceDialog, FavoriteDeviceDialogProps>(new(
                        favoriteEdit switch
                        {
                            FavoriteDeviceEdit.Create(var device) => device,
                            FavoriteDeviceEdit.Update(var device) => device,
                        },
                        favoriteEdit is FavoriteDeviceEdit.Create,
                        FavoriteDeviceStore.Upsert,
                        () =>
                        {
                            setFavoriteEdit(null);
                            setShowFavoritesDialog(true);
                        }))
                    .Grid(row: 0, column: 0),
            Component<DeleteFavoriteDialog, DeleteFavoriteDialogProps>(new(
                    favoriteToDelete?.Name ?? string.Empty,
                    favoriteToDelete is not null,
                    () =>
                    {
                        if (favoriteToDelete is { } target)
                            FavoriteDeviceStore.Remove(target.Fingerprint);
                    },
                    () =>
                    {
                        setFavoriteToDelete(null);
                        setShowFavoritesDialog(true);
                    }))
                .Grid(row: 0, column: 0),
            deviceFavoriteDraft is null
                ? null
                : Component<FavoriteDeviceDialog, FavoriteDeviceDialogProps>(new(
                        deviceFavoriteDraft,
                        IsNew: true,
                        FavoriteDeviceStore.Upsert,
                        () => setDeviceFavoriteDraft(null)))
                    .WithKey(deviceFavoriteDraft.Fingerprint)
                    .Grid(row: 0, column: 0),
            Component<DeleteFavoriteDialog, DeleteFavoriteDialogProps>(new(
                    deviceFavoriteToDelete?.Name ?? string.Empty,
                    deviceFavoriteToDelete is not null,
                    () =>
                    {
                        if (deviceFavoriteToDelete is { } target)
                            FavoriteDeviceStore.Remove(target.Fingerprint);
                    },
                    () => setDeviceFavoriteToDelete(null)))
                .Grid(row: 0, column: 0),
            // 移除设备链：确认后清注册表条目与收藏/信任/别名映射，刷新设备列表。
            Component<RemoveDeviceConfirmDialog, RemoveDeviceConfirmDialogProps>(new(
                    deviceToRemove is null
                        ? string.Empty
                        : DeviceAliasStore.DisplayName(
                            favorites.GetValueOrDefault(deviceToRemove.Fingerprint)?.Name,
                            DeviceAliasStore.TryGet(deviceToRemove.Fingerprint),
                            deviceToRemove.Alias),
                    deviceToRemove is not null,
                    () =>
                    {
                        if (deviceToRemove is not { } target)
                            return;
                        Props.Node?.RemoveDevice(target.Fingerprint);
                        FavoriteDeviceStore.Remove(target.Fingerprint);
                        TrustedDeviceStore.Remove(target.Fingerprint);
                        DeviceAliasStore.Remove(target.Fingerprint);
                        _ = Props.RefreshAsync();
                    },
                    () => setDeviceToRemove(null)))
                .Grid(row: 0, column: 0),
            Component<BroadcastConfirmDialog, BroadcastConfirmDialogProps>(new(
                    showBroadcastDialog,
                    Props.Runtime.Devices.Count,
                    selectedItems.Count,
                    () =>
                    {
                        setShowBroadcastDialog(false);
                        _ = transfer.StartBroadcastAsync(Props.Runtime.Devices);
                    },
                    () => setShowBroadcastDialog(false)))
                .Grid(row: 0, column: 0),
            verificationDevice is null
                ? null
                : Component<DeviceVerificationDialog, DeviceVerificationDialogProps>(new(
                        verificationDevice,
                        Props.Runtime.Identity?.Fingerprint,
                        IsOpen: true,
                        () => setVerificationDevice(null)))
                    .WithKey(verificationDevice.Fingerprint)
                    .Grid(row: 0, column: 0));

        // Keep the scroll host mounted in both modes; replacing it would remount the cards.
        return (ScrollView(page) with
            {
                VerticalScrollBarVisibility = isWideLayout ? ScrollingScrollBarVisibility.Hidden : ScrollingScrollBarVisibility.Auto,
            })
            .ContentOrientation(isWideLayout ? ScrollingContentOrientation.None : ScrollingContentOrientation.Vertical)
            .VerticalScrollMode(isWideLayout ? ScrollingScrollMode.Disabled : ScrollingScrollMode.Auto)
            .HorizontalContentAlignment(HorizontalAlignment.Stretch)
            .VerticalContentAlignment(isWideLayout ? VerticalAlignment.Stretch : VerticalAlignment.Top);

        Element RenameDialog()
            => Component<RenameItemDialog, RenameItemDialogProps>(new(
                renameItemId is not null,
                renameFileName,
                setRenameFileName,
                fileName =>
                {
                    if (renameItemId is not { } itemId)
                        return;

                    updateSelectedItems(current => (SelectedSendItem[])
                    [
                        .. current.Select(item => item.Id == itemId
                            ? Rename(item, fileName)
                            : item)
                    ]);
                },
                () =>
                {
                    setRenameItemId(null);
                    setRenameFileName(string.Empty);
                }));

        void OpenAddressDialog()
        {
            if (selectedItems.Count == 0)
            {
                setPickerMessage(t.Message(new("App", "SelectContentFirst")));
                return;
            }

            if (Props.Node?.State != LocalSendNodeState.Running)
                return;

            setManualAddressError(null);
            setManualAddress(recentManualAddress ?? string.Empty);
            setShowAddressDialog(true);
        }

        void OpenFavoritesDialog()
        {
            if (Props.Node?.State != LocalSendNodeState.Running)
                return;

            setShowFavoritesDialog(true);
        }

        void SendFavorite(FavoriteDevice favorite)
        {
            setShowFavoritesDialog(false);
            if (selectedItems.Count == 0)
            {
                setPickerMessage(t.Message(new("App", "SelectContentFirst")));
                return;
            }

            enqueueFavoriteShare(new(Guid.NewGuid(), favorite.Fingerprint, selectedItems.ToArray()));
        }

        void UseRecentAddress()
        {
            if (recentManualAddress is not { } address)
                return;

            setManualAddress(address);
            setShowAddressDialog(false);
            _ = SendToAddressAsync(address);
        }

        async Task SendToAddressAsync(string value)
        {
            if (!TryParseAddress(value, out var address, out var port))
            {
                setManualAddressError(t.Message(new("App", "InvalidDeviceAddress")));
                setShowAddressDialog(true);
                return;
            }

            var normalizedAddress = FormatAddress(address, port);
            setManualAddress(normalizedAddress);
            setManualAddressError(null);
            setResolvingAddress(true);
            try
            {
                DeviceResolution resolution = Props.Node is { } node
                    ? await ResolveAsync(
                            node,
                            address,
                            port,
                            Props.Runtime.Identity?.Protocol ?? LocalSendProtocol.Https,
                            expectedFingerprint: null)
                        .ConfigureAwait(true)
                    : new DeviceResolutionFailure(new InvalidOperationException(
                        "The LocalSend node is not running."));
                var resolvedDevice = resolution switch
                {
                    ResolvedDevice(var device) => device,
                    DeviceResolutionFailure => null,
                };
                if (resolvedDevice is not null)
                {
                    await transfer.StartAsync(resolvedDevice, null, normalizedAddress).ConfigureAwait(true);
                    return;
                }

                setManualAddressError(t.Message(
                    new("App", "DeviceAddressNotFound"),
                    ("address", normalizedAddress)));
                setShowAddressDialog(true);
            }
            finally
            {
                setResolvingAddress(false);
            }
        }

        async Task ShareItemAsync(SelectedSendItem item)
        {
            if (window?.NativeWindow is not { } nativeWindow || item.LocalPath is not { } path)
                return;

            var source = shareSource.Current ??= new WindowsShareSource(
                nativeWindow,
                t.Message(new("App", "ShareFileFailed")));
            if (!await source.ShareFileAsync(path, item.DisplayName).ConfigureAwait(true))
                setPickerMessage(t.Message(new("App", "ShareFileFailed")));
        }

        static string BatchSummaryStatusText(IntlAccessor t, Services.Transfers.OutgoingBatchSummary summary)
        {
            var kind = Services.Transfers.SendBroadcastSummary.Classify(summary.TotalCount, summary.SucceededCount);
            return kind switch
            {
                Services.Transfers.BroadcastOutcomeKind.AllSucceeded => t.Message(
                    new("App", "SendBroadcastComplete"), ("count", summary.TotalCount)),
                Services.Transfers.BroadcastOutcomeKind.PartiallySucceeded => t.Message(
                    new("App", "SendBroadcastPartial"),
                    ("success", summary.SucceededCount),
                    ("count", summary.TotalCount)),
                _ => t.Message(new("App", "SendBroadcastFailed")),
            };
        }

        // 批次失败行共享重发：解析（设备在线+文件存在守卫）→标准发送链提交
        // （PIN 门走页内 overlay 契约）；失败回执（离线/缺失）走单台失败通知
        // 通道。行重试即出列，重试结果由传输行/通知/历史承载。
        async Task RetryBatchRowAsync(
            Services.Transfers.OutgoingBatchSummaryRow row,
            IReadOnlyList<string> sourcePaths)
        {
            var resolution = Services.Transfers.RetryOutgoingTransfer.Resolve(
                Props.Runtime.Devices, row.Fingerprint, sourcePaths, t);
            if (resolution is Services.Transfers.OutgoingRetryResolution.Ready ready)
            {
                Services.Transfers.OutgoingBatchSummaryStore.RemoveRow(row.Fingerprint);
                await transfer.StartItemsAsync(ready.Device, null, null, ready.Items).ConfigureAwait(true);
            }
            else if (resolution is Services.Transfers.OutgoingRetryResolution.Failed { Reason: { } reason }
                     && NotificationGate.CanShow(AppSettingsStore.Load(), NotificationCategory.Transfers))
            {
                AppNotificationService.Show(t.Message(new("App", "SendTitle")), reason, "send-failed");
            }
        }
    });
}
