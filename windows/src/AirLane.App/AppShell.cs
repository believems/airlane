using LocalSendDotNet;
using Microsoft.UI.Input;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Input;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Reactor.Navigation;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using AirLane.Cli;
using Windows.ApplicationModel.DataTransfer;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane;

sealed class AppShell : Component
{
    internal static readonly ReswResourceProvider Resources = new(defaultLocale: "en-US");

    public override Element Render()
    {
        var (settings, updateSettings) = UseReducer(AppSettingsStore.Load());
        var window = UseWindow();

        UseEffect(() =>
        {
            var cliHost = new CliHost(new AppCliRuntime(CliBridge.Get), AppPlatform.DataDirectory,
                AppDiagnostics.Report);
            cliHost.Start();
            return (Action)cliHost.Dispose;
        });

        UseEffect(() => AppSettingsService.Save(settings), settings);
        UseEffect(() => TaskbarReceiveBadge.SetEnabled(settings.ShowReceiveBadge), settings.ShowReceiveBadge);
        UseEffect(() => TaskbarReceiveBadge.Clear);
        UseEffect(() =>
        {
            try { AppSettingsService.SynchronizeSendTo(); }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not synchronize the Send To shortcut", exception);
            }
        });
        UseEffect(() =>
        {
            if (settings.StartWithWindows)
                WindowsStartup.UpdateLaunchCommand(settings.MinimizeToTray);
        }, settings.StartWithWindows, settings.MinimizeToTray);
        UseEffect(() =>
        {
            var cts = new CancellationTokenSource();
            _ = SyncStartupAsync(cts.Token);
            return cts.Cancel;

            async Task SyncStartupAsync(CancellationToken cancellationToken)
            {
                try
                {
                    var enabled = await WindowsStartup.IsEnabledAsync().ConfigureAwait(true);
                    if (cancellationToken.IsCancellationRequested || enabled == settings.StartWithWindows)
                        return;
                    updateSettings(current => current with { StartWithWindows = enabled });
                }
                catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
                {
                    // The effect was disposed before the startup state query completed.
                }
                catch (Exception exception)
                {
                    AppDiagnostics.Report("Could not synchronize the Windows startup state", exception);
                }
            }
        });

        UseEffect(() => NativeSystemMenuTheme.Apply(settings.ThemeIndex), settings.ThemeIndex);

        var locale = AppLocale.Resolve(settings.LanguageIndex);
        var theme = AppTheme.ToElementTheme(settings.ThemeIndex);
        var reduceMotion = UseReducedMotion();
        var startHidden = settings.MinimizeToTray || AppPlatform.CliBackground;
        var (splashVisible, setSplashVisible) = UseState(!startHidden);
        var (splashDismissing, setSplashDismissing) = UseState(false);

        var shell = LocaleProvider(
                locale,
                Component<LocalizedAppShell, LocalizedAppShellProps>(new(
                    settings,
                    updateSettings,
                    locale,
                    splashVisible)),
                Resources,
                defaultLocale: "en-US")
            .RequestedTheme(theme)
            .Opacity(splashVisible && !splashDismissing ? 0 : 1)
            // 全动画挂点统一判据：reduce-motion 或系统 ClientAreaAnimation
            // 关闭＝瞬时档（1ms，视觉等价零且对两层 API 均合法）。
            .OpacityTransition(SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion)
                ? AnimationDuration.Instant
                : StartupSplashOverlay.FadeDuration)
            .IsHitTestVisible(!splashVisible);

        return Grid(
                columns: [GridSize.Star()],
                rows: [GridSize.Star()],
                shell.Grid(row: 0, column: 0),
                splashVisible
                    ? Component<StartupSplashOverlay, StartupSplashOverlayProps>(
                            new(
                                () => setSplashDismissing(true),
                                () => setSplashVisible(false)))
                        .Grid(row: 0, column: 0)
                    : null)
            .RequestedTheme(theme)
            .Backdrop(BackdropKind.Mica);
    }
}

sealed record LocalizedAppShellProps(
    AppSettings Settings,
    Action<Func<AppSettings, AppSettings>> UpdateSettings,
    string Locale,
    bool IsSplashVisible);

sealed class LocalizedAppShell : Component<LocalizedAppShellProps>
{
    public override Element Render() => RenderEachTime(context =>
    {
        var t = context.UseIntl();
        // 全动画挂点统一判据（SystemAnimationPolicy.ShouldSuppressMotion）：
        // reduce-motion 或系统 ClientAreaAnimation 关闭＝导航/过渡瞬时切换
        // （NavigationTransition.None，不挂合成层过渡）。
        var suppressMotion = SystemAnimationPolicy.ShouldSuppressMotion(context.UseReducedMotion());
        var window = context.UseWindow();
        var isNarrowWindow = !context.UseBreakpoint(AppLayout.CompactBreakpoint);
        var settings = Props.Settings;
        var useTopNavigation = settings.UseTopNavigationWhenNarrow && isNarrowWindow;
        var useTitleBarPaneToggle = isNarrowWindow && !useTopNavigation;
        var settingsRef = context.UseRef(settings);
        settingsRef.Current = settings;
        var updateSettings = Props.UpdateSettings;
        var navigation = context.UseNavigation(AppRoute.Receive);
        // WM_DROPFILES sink 在窗口生命周期 effect 里注册一次，路由/设置经
        // ref 读实时值（render 局部变量会过期，ref 是稳定锚——settingsRef 同款）。
        var navigationRef = context.UseRef(navigation);
        navigationRef.Current = navigation;
        var favoriteRevision = context.UseExternalStore(
            listener =>
            {
                FavoriteDeviceStore.Changed += listener;
                return () => FavoriteDeviceStore.Changed -= listener;
            },
            static () => FavoriteDeviceStore.Revision);
        // 本地别名变更驱动设备卡显示名链重渲染（收藏名同机制：导航代数键）。
        var aliasRevision = context.UseExternalStore(
            listener =>
            {
                Services.Devices.DeviceAliasStore.Changed += listener;
                return () => Services.Devices.DeviceAliasStore.Changed -= listener;
            },
            static () => Services.Devices.DeviceAliasStore.Revision);
        var incomingReception = context.UseExternalStore(
            listener =>
            {
                Services.Transfers.IncomingReceptionStore.Changed += listener;
                return () => Services.Transfers.IncomingReceptionStore.Changed -= listener;
            },
            static () => Services.Transfers.IncomingReceptionStore.Current);
        var navigationCoordinator = context.UseMemo(
            () => new ShellNavigationCoordinator(navigation), Props.Locale, favoriteRevision);
        context.UseEffect(() => (Action)navigationCoordinator.Dispose, navigationCoordinator);
        context.UsePeopleSuggestions(
            settings.ShowFavoriteDevicesInWindowsShare,
            favoriteRevision);
        var (headerEpoch, bumpHeader) = context.UseReducer(0);
        var headerRight = context.UseRef<PageHeaderRightSlot?>();
        headerRight.Current ??= new PageHeaderRightSlot
        {
            Invalidate = () => bumpHeader(epoch => epoch + 1),
        };
        _ = headerEpoch;
        var (floatingInfoEpoch, bumpFloatingInfo) = context.UseReducer(0);
        var floatingInfo = context.UseRef<FloatingInfoBarSlot?>();
        floatingInfo.Current ??= new FloatingInfoBarSlot
        {
            Invalidate = () => bumpFloatingInfo(epoch => epoch + 1),
        };
        _ = floatingInfoEpoch;
        var navigationViewRef = context.UseRef<NavigationView?>();
        var (isNavigationPaneOpen, setNavigationPaneOpen) = context.UseState(false);
        var (detailsDevice, setDetailsDevice) = context.UseState<LocalSendDevice?>(null);
        var (selectedSendItems, updateSelectedSendItems) =
            context.UseReducer<IReadOnlyList<SelectedSendItem>>([]);
        var (isAppDropActive, setAppDropActive) = context.UseState(false);
        var (dropFeedbacks, updateDropFeedbacks) =
            context.UseReducer<IReadOnlyList<TransientInfoBarMessage>>([]);
        var (outgoingTransfer, setOutgoingTransfer) = context.UseState<OutgoingTransferViewState?>(null);
        var mouseBackHandler = context.UseRef<PointerEventHandler?>();
        var nodeSession = context.UseLocalSendNode(settings, t);
        var runtime = nodeSession.Runtime;
        var windowController = context.UseShellWindow(window, settings.MinimizeToTray, t);

        // UAC 关闭（EnableLUA=0）时 XAML 拖拽管线失效（上游
        // microsoft-ui-xaml #10119）：主窗口改挂 WM_DROPFILES 原生兜底
        // （托盘 flyout 由 TrayFlyoutHost 自挂，drop 同路由到该 sink）。
        // 主窗顶层 HWND 锚（窗口生命周期内不变）：sink 以「来源树顶层 ≠
        // 主窗顶层」判 flyout 来源（DropSourceGate），effect 期一次取值
        // 经 ref 供 sink 回调读。
        var mainWindowHwndRef = context.UseRef<nint>(0);
        context.UseEffect(() =>
        {
            if (window is null || !UacPolicy.NativeDropFallbackActive)
                return () => { };

            mainWindowHwndRef.Current = WinRT.Interop.WindowNative.GetWindowHandle(window.NativeWindow);
            // 局部变量持委托一次：方法组转换每次产生新实例，cleanup 的
            // ReferenceEquals 必须对同一实例判归属。
            Action<IReadOnlyList<string>, nint> handlePathsDropped = HandlePathsDropped;
            WmDropFilesTarget.PathsDropped = handlePathsDropped;
            WmDropFilesTarget.TryAttach(window.NativeWindow);
            return () =>
            {
                if (ReferenceEquals(WmDropFilesTarget.PathsDropped, handlePathsDropped))
                    WmDropFilesTarget.PathsDropped = null;
                mainWindowHwndRef.Current = 0;
                WmDropFilesTarget.TryDetach(window.NativeWindow);
            };
        }, window);

        // 子窗重建补挂（与上方挂接 effect 同窗口生命周期）：XAML 布局形态
        // 变化（导航模式切换/窄窗断点跨越）会重建输入子窗
        // （InputNonClientPointerSource 等），挂接 effect 的 [window] deps
        // 不覆盖——此处按形态 primitive 变化补一次幂等 TryAttach
        // （AttachDescendants 对新子窗补挂、既有同窗登记跳过）；子窗在
        // 布局期才物化的时序差经 Dispatcher 队尾再补一轮（同幂等）。
        context.UseEffect(() =>
        {
            if (window is null || !UacPolicy.NativeDropFallbackActive)
                return () => { };

            WmDropFilesTarget.TryAttach(window.NativeWindow);
            var nativeWindow = window.NativeWindow;
            _ = nativeWindow.DispatcherQueue.TryEnqueue(
                () => WmDropFilesTarget.TryAttach(nativeWindow));
            return () => { };
        }, window, useTopNavigation, isNarrowWindow);

        CliBridge.Current = new(nodeSession, updateSettings, Props.Locale);

        var activations = context.UseShellActivations(
            navigation,
            navigationCoordinator,
            nodeSession,
            windowController.Restore,
            token => AppNavigationDialogs.PrepareAsync(window?.NativeWindow.Content?.XamlRoot,
                t.Message(new("App", "FavoritesTitle")), t.Message(new("App", "HistoryInfoTitle")), token),
            canPresentDialogs: !Props.IsSplashVisible);
        context.UseJumpListIntegration(t, Props.Locale, settings.ShowJumpList);

        TrayFlyoutStore.Restore = windowController.Restore;
        TrayFlyoutStore.StartServer = nodeSession.StartOrRestart;
        TrayFlyoutStore.StopServer = nodeSession.Stop;
        TrayFlyoutStore.SendAsync = request => TraySendCoordinator.SendAsync(
            request,
            nodeSession.Node,
            runtime.Identity,
            settings,
            t,
            setOutgoingTransfer);
        context.UseEffect(
            () => TrayFlyoutStore.Publish(
                runtime,
                outgoingTransfer,
                settings,
                nodeSession.IsServerDesired),
            runtime,
            settings,
            nodeSession.IsServerDesired,
            outgoingTransfer is null,
            outgoingTransfer?.BytesTransferred ?? 0,
            outgoingTransfer?.TotalBytes ?? 0,
            (int?)outgoingTransfer?.State ?? -1);

        context.UseWidgetIntegration(
            runtime,
            settings,
            outgoingTransfer,
            nodeSession.IsServerDesired,
            windowController.Restore,
            nodeSession.StartOrRestart,
            nodeSession.Stop);

        context.UseIncomingWindowActivation(
            runtime.IncomingTransfers.Count,
            settings.NotificationsEnabled,
            settings.ReceiveInBackground,
            AppCliRuntime.HasReceiveClient,
            windowController.Restore);

        // Web 分享口令持久化通道（设置页 apply 同式免重启——口令变更走
        // node.SetWebSharePin 活口，不动主服务）。
        void ApplyWebSharePin(string? pin)
        {
            var next = settingsRef.Current with { WebSharePin = pin };
            AppSettingsService.Save(next);
            settingsRef.Current = next;
            updateSettings(_ => next);
        }

        var paneStatus = Component<NetworkStatusPane, NetworkStatusPaneProps>(new(
            isNavigationPaneOpen,
            useTopNavigation,
            runtime.NodeState,
            runtime.Error,
            runtime.DiscoveryWarning,
            nodeSession.IsServerDesired,
            nodeSession.StartOrRestart,
            nodeSession.Stop));

        var titleBar = Component<ShellTitleBar, ShellTitleBarProps>(new(
            navigation,
            settings.ThemeIndex,
            useTitleBarPaneToggle,
            () =>
            {
                if (navigationViewRef.Current is { } navigationView)
                    navigationView.IsPaneOpen = !navigationView.IsPaneOpen;
            }));

        var content = (NavigationHost(navigation, route =>
                Component<NavigationPage, NavigationPageProps>(new(navigationCoordinator, route switch
                {
                    AppRoute.Receive => Component<ReceivePage, ReceivePageProps>(new(
                        runtime,
                        settings,
                        updateSettings)),
                    AppRoute.History => Component<HistoryPage, HistoryPageProps>(
                        new(
                            settings.DownloadDirectory,
                            activations.NavigationHistoryId,
                            activations.ConsumeNavigationHistory,
                            Node: nodeSession.Node,
                            Runtime: runtime,
                            SetTransferOverlay: setOutgoingTransfer,
                            VerifyChecksumsOnSend: settings.VerifyChecksumsOnSend)),
                    AppRoute.Send => Component<SendPage, SendPageProps>(new(
                        runtime,
                        nodeSession.Node,
                        nodeSession.RefreshAsync,
                        setOutgoingTransfer,
                        activations.ShareTargetPayload,
                        activations.ConsumeShareTargetPayload,
                        selectedSendItems,
                        updateSelectedSendItems,
                        settings.KeepItemsForMultipleReceivers,
                        value => updateSettings(current => current with
                        {
                            KeepItemsForMultipleReceivers = value,
                        }),
                        settings.VerifyChecksumsOnSend,
                        settings.ExpandDragDropToEntireApp,
                        settings.FilePreviewEnabled,
                        settings.PreviewProvider,
                        settings.PreviewProvider switch
                        {
                            FilePreviewProvider.QuickLook => settings.QuickLookExecutablePath,
                            FilePreviewProvider.PowerToysPeek => settings.PowerToysPeekExecutablePath,
                        },
                        device =>
                        {
                            setDetailsDevice(device);
                            navigation.Navigate(AppRoute.DeviceDetails, new NavigateOptions
                            {
                                Transition = suppressMotion
                                    ? NavigationTransition.None
                                    : NavigationTransition.DrillIn(),
                                ConnectedAnimationKey = DeviceVisuals.DeviceDetailsAnimationKey(device.Fingerprint),
                            });
                        },
                        activations.NavigationFavoriteFingerprint,
                        activations.ConsumeNavigationFavorite)),
                    AppRoute.Settings => Component<SettingsPage, SettingsPageProps>(new(
                        settings,
                        runtime,
                        updateSettings,
                        apply =>
                        {
                            var next = apply(settingsRef.Current);
                            AppSettingsService.Save(next);
                            settingsRef.Current = next;
                            updateSettings(_ => next);
                            nodeSession.StartOrRestartWithSettings(next);
                        },
                        nodeSession.Stop,
                        nodeSession.Node)),
                    AppRoute.NetworkInterfaces => Component<NetworkInterfacesPage, NetworkInterfacesPageProps>(
                        new(settings, updateSettings)),
                    AppRoute.WebShare => Component<WebSharePage, WebSharePageProps>(new(
                        nodeSession.Node,
                        runtime,
                        settings,
                        WebShareMode.Send,
                        UpdateWebSharePin: ApplyWebSharePin)),
                    AppRoute.WebReceive => Component<WebSharePage, WebSharePageProps>(new(
                        nodeSession.Node,
                        runtime,
                        settings,
                        WebShareMode.Receive,
                        UpdateWebSharePin: ApplyWebSharePin)),
                    AppRoute.DeviceDetails when detailsDevice is not null =>
                        Component<DeviceDetailsPage, DeviceDetailsPageProps>(new(
                                runtime,
                                detailsDevice,
                                nodeSession.Node))
                            .WithKey(detailsDevice.Fingerprint),
                    AppRoute.DeviceDetails => TextBlock(t.Message(new("App", "PageNotFound"))),
                }))) with
        {
            CacheMode = NavigationCacheMode.Enabled,
            CacheSize = 3,
            Transition = suppressMotion
                ? NavigationTransition.None
                : AppNavigation.IsDetail(navigation.CurrentRoute)
                    ? NavigationTransition.DrillIn()
                    : NavigationTransition.Slide(),
        }).WithKey($"navigation:{Props.Locale}:{favoriteRevision}:{aliasRevision}");

        var navigationView = ((NavigationView(
                        [
                            NavItem(t.Message(new("App", "NavReceive")), icon: AppIcons.Receive,
                                tag: RouteTag(AppRoute.Receive)),
                            NavItem(t.Message(new("App", "NavSend")), icon: AppIcons.Send,
                                tag: RouteTag(AppRoute.Send)),
                            NavItem(t.Message(new("App", "NavSettings")), icon: AppIcons.Settings,
                                tag: RouteTag(AppRoute.Settings)),
                        ],
                        content)
                    .WithNavigation(navigation, RouteTag, ParseRoute)
                    .PaneDisplayMode(useTopNavigation
                        ? NavigationViewPaneDisplayMode.Top
                        : NavigationViewPaneDisplayMode.Auto)
                    .CompactModeThresholdWidth(AppLayout.CompactBreakpoint)
                    .ExpandedModeThresholdWidth(AppLayout.ExpandedBreakpoint)
                    .OpenPaneLength(AppLayout.NavigationOpenPaneLength)
                    .CompactPaneLength(AppLayout.NavigationCompactPaneLength)
                    .PaneFooter(paneStatus)
                    .PaneOpenChanged(setNavigationPaneOpen)
                    .PaneToggleButtonVisible(!useTitleBarPaneToggle && !useTopNavigation)
                    .Landmark(AutomationLandmarkType.Navigation)
                    .AutomationName(t.Message(new("App", "MainNavigation")))
                    .AlwaysShowHeader()
                    .BackButtonVisible(false)
                    .TitleBarAutoPadding(false)
                    .Resources(static resources => resources
                        .Set("NavigationViewHeaderMargin", AppLayout.PageHeaderMargin)
                        .Set("NavigationViewMinimalHeaderMargin", AppLayout.PageHeaderMargin))
                    .OnMountAdd(element =>
                    {
                        if (element is not NavigationView navigationView)
                            return;

                        navigationViewRef.Current = navigationView;
                        NavigationAnimatedIcons.Attach(navigationView);
                        setNavigationPaneOpen(navigationView.IsPaneOpen);
                    })
                    .OnUnmountAdd(element =>
                    {
                        if (ReferenceEquals(navigationViewRef.Current, element))
                            navigationViewRef.Current = null;
                    })
                    .Flex(grow: 1, basis: 0)) with
        {
            IsSettingsVisible = false,
            Header = Component<PageHeader, PageHeaderProps>(new(
                        navigation.CurrentRoute,
                        navigation,
                        headerRight.Current.Owner == navigation.CurrentRoute
                            ? headerRight.Current.Build?.Invoke()
                            : null)),
        }).Provide(PageHeader.RightSlot, headerRight.Current!)
            .Provide(FloatingInfoBarHost.Slot, floatingInfo.Current!);

        var pendingIncoming = runtime.IncomingTransfers.FirstOrDefault();
        var navigationLayer = Grid(
                columns: [GridSize.Star()],
                rows: [GridSize.Star()],
                navigationView.Grid(row: 0, column: 0))
            .IsVisible(pendingIncoming is null)
            .IsHitTestVisible(pendingIncoming is null);

        var contentLayer = Grid(
                columns: [GridSize.Star()],
                rows: [GridSize.Star()],
                Component<OutgoingOverlayNavigator, OutgoingOverlayNavigatorProps>(new(
                        navigationLayer, outgoingTransfer, () => setOutgoingTransfer(null),
                        IsPresented: pendingIncoming is null))
                    .IsVisible(pendingIncoming is null)
                    .Grid(row: 0, column: 0),
                Component<TransferOverlayHost, TransferOverlayHostProps>(new(
                        nodeSession.Node,
                        pendingIncoming,
                        settings,
                        nodeSession.DismissIncoming,
                        pendingIncoming is { } incoming && runtime.AcceptedOverlayRequests.Contains(incoming.RequestId)))
                    .Grid(row: 0, column: 0))
            .Flex(grow: 1, basis: 0);

        var shellContent = FlexColumn(titleBar, contentLayer)
            .Opacity(isAppDropActive ? 0.2 : 1)
            .OnMountAdd(element =>
            {
                void OnPointerPressed(object sender, PointerRoutedEventArgs e)
                {
                    if (e.GetCurrentPoint(element).Properties.PointerUpdateKind
                        != PointerUpdateKind.XButton1Pressed)
                        return;

                    if (!navigation.CanGoBack)
                        return;

                    e.Handled = true;
                    navigation.GoBack();
                }

                PointerEventHandler handler = OnPointerPressed;
                mouseBackHandler.Current = handler;
                element.AddHandler(UIElement.PointerPressedEvent, handler, handledEventsToo: true);
            })
            .OnUnmountAdd(element =>
            {
                if (mouseBackHandler.Current is { } handler)
                    element.RemoveHandler(UIElement.PointerPressedEvent, handler);
            });

        var floatingInfoContent = floatingInfo.Current.Owner == navigation.CurrentRoute
            ? floatingInfo.Current.Build?.Invoke()
            : null;

        Element root = Grid(
            columns: [GridSize.Star()],
            rows: [GridSize.Star()],
            shellContent
                .WithKey("shell-content")
                .Grid(row: 0, column: 0),
            incomingReception is { } reception
                ? Component<Components.Transfers.IncomingReceptionBanner, Components.Transfers.IncomingReceptionBannerProps>(
                        new(reception))
                    .Grid(row: 0, column: 0)
                    .IsHitTestVisible(false)
                : null,
            floatingInfoContent is null
                ? null
                : Component<FloatingInfoBarHost, FloatingInfoBarHostProps>(new(floatingInfoContent))
                    .WithKey("floating-page-infobars")
                    .Grid(row: 0, column: 0),
            isAppDropActive
                ? Grid(
                        columns: [GridSize.Star()],
                        rows: [GridSize.Star()],
                        Border(null)
                            .Background(Theme.Ref("SmokeFillColorDefaultBrush"))
                            .Grid(row: 0, column: 0),
                        Card(
                                HStack(12,
                                    Icon(AppIcons.DragDrop).AccessibilityHidden(),
                                    BodyStrong(t.Message(new("App", "DropFilesAnywherePrompt")))))
                            .Padding(20)
                            .HAlign(HorizontalAlignment.Center)
                            .VAlign(VerticalAlignment.Center)
                            .Grid(row: 0, column: 0))
                    .IsHitTestVisible(false)
                    .WithKey("app-drop-overlay")
                    .Grid(row: 0, column: 0)
                : null,
            dropFeedbacks.Count == 0
                ? null
                : Component<TransientInfoBarStack, TransientInfoBarStackProps>(new(
                        dropFeedbacks,
                        id => updateDropFeedbacks(current =>
                            (TransientInfoBarMessage[])
                            [
                                .. current.Select(message => message.Id == id
                                    ? message with { HasEntered = true }
                                    : message)
                            ]),
                        id => updateDropFeedbacks(current =>
                            (TransientInfoBarMessage[])
                            [.. current.Where(message => message.Id != id)])))
                    .WithKey("drop-feedback-stack")
                    .Grid(row: 0, column: 0));

        if (settings.ExpandDragDropToEntireApp && !Props.IsSplashVisible && UacPolicy.XamlDropSurfacesActive)
        {
            root = root
                .OnDragEnter(args =>
                {
                    if (!args.Data.HasFormat(StandardDataFormats.StorageItems))
                        return;

                    args.AcceptedOperation = DragOperations.Copy;
                    setAppDropActive(true);
                })
                .OnDragOver(args =>
                {
                    if (!args.Data.HasFormat(StandardDataFormats.StorageItems))
                        return;

                    args.AcceptedOperation = DragOperations.Copy;
                    args.UIOverride.Caption = t.Message(new("App", "DropFilesCaption"));
                    args.UIOverride.IsCaptionVisible = true;
                    args.UIOverride.IsGlyphVisible = true;
                })
                .OnDragLeave(_ => setAppDropActive(false))
                .OnDrop(args =>
                {
                    setAppDropActive(false);
                    args.AcceptedOperation = DragOperations.Copy;
                    _ = AddDroppedItemsAsync(args.Data);
                }, acceptedOps: DragOperations.Copy);
        }

        return root;

        async Task AddDroppedItemsAsync(DragData dragData)
        {
            try
            {
                var selected = await SelectedSendItemReader.ReadDroppedAsync(dragData);
                if (selected.Count == 0)
                {
                    AddDropFeedback(
                        Guid.NewGuid(),
                        t.Message(new("App", "DroppedItemsEmpty")),
                        InfoBarSeverity.Warning);
                    return;
                }

                updateSelectedSendItems(current => (SelectedSendItem[])[.. current, .. selected]);
                AddDropFeedback(
                    Guid.NewGuid(),
                    t.Message(new("App", "ItemsAdded"), ("count", selected.Count)),
                    InfoBarSeverity.Success);
                if (navigation.CurrentRoute != AppRoute.Send)
                    navigation.Navigate(AppRoute.Send);
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not add items dropped on the application", exception);
                AddDropFeedback(
                    Guid.NewGuid(),
                    t.Message(new("App", "DropItemsFailed"), ("error", exception.Message)),
                    InfoBarSeverity.Error);
            }
        }

        void HandlePathsDropped(IReadOnlyList<string> paths, nint sourceHwnd) =>
            _ = AddDroppedItemsFromPathsAsync(paths, sourceHwnd);

        /// <summary>
        /// WM_DROPFILES 原生兜底入口（UAC-off 与 XAML 拖拽面互斥）：路径
        /// 列表经 SelectedSendItemReader.FromDroppedPathsAsync 消毒导入，
        /// 反馈/导航与 XAML 整窗面同口径。来源门（DropSourceGate）：主窗
        /// 来源维持与 XAML 面对齐的范围语义——ExpandDragDropToEntireApp=
        /// on 任意页可拖＋导航发送页；off 仅发送页活动时接受（XAML 卡片区
        /// 语义），主窗隐藏期（托盘模式，drop 只能来自明确意图面）无条件
        /// 接受，不静默丢；flyout 来源（来源树顶层 ≠ 主窗顶层）无条件接受——
        /// flyout 的 DragAcceptFiles 光标已承诺可投，可见期静默拒＝光标
        /// 承诺欺骗。托盘隐藏期 drop 顺带拉起主窗（flyout 上 drop 的结果
        /// 立即可见）。
        /// </summary>
        async Task AddDroppedItemsFromPathsAsync(IReadOnlyList<string> paths, nint sourceHwnd)
        {
            try
            {
                if (!DropSourceGate.ShouldAccept(
                        sourceHwnd == mainWindowHwndRef.Current,
                        settingsRef.Current.ExpandDragDropToEntireApp,
                        navigationRef.Current.CurrentRoute == AppRoute.Send,
                        window.IsVisible))
                {
                    return;
                }

                var selected = await SelectedSendItemReader.FromDroppedPathsAsync(paths);
                if (selected.Count == 0)
                {
                    AddDropFeedback(
                        Guid.NewGuid(),
                        t.Message(new("App", "DroppedItemsEmpty")),
                        InfoBarSeverity.Warning);
                    return;
                }

                updateSelectedSendItems(current => (SelectedSendItem[])[.. current, .. selected]);
                AddDropFeedback(
                    Guid.NewGuid(),
                    t.Message(new("App", "ItemsAdded"), ("count", selected.Count)),
                    InfoBarSeverity.Success);
                if (navigationRef.Current.CurrentRoute != AppRoute.Send)
                    navigationRef.Current.Navigate(AppRoute.Send);
                if (!window.IsVisible)
                    windowController.Restore();
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not add items dropped via WM_DROPFILES", exception);
                AddDropFeedback(
                    Guid.NewGuid(),
                    t.Message(new("App", "DropItemsFailed"), ("error", exception.Message)),
                    InfoBarSeverity.Error);
            }
        }

        void AddDropFeedback(Guid id, string message, InfoBarSeverity severity) =>
            updateDropFeedbacks(current =>
                (TransientInfoBarMessage[])
                [
                    new TransientInfoBarMessage(
                        id,
                        t.Message(new("App", "DropFilesCaption")),
                        message,
                        severity,
                        Environment.TickCount64 + TransientInfoBarMessage.LifetimeMilliseconds),
                    .. current,
                ]);
    });

    private static string RouteTag(AppRoute route) => route switch
    {
        AppRoute.Receive => "receive",
        AppRoute.History => "receive",
        AppRoute.Send => "send",
        AppRoute.Settings => "settings",
        AppRoute.NetworkInterfaces => "settings",
        AppRoute.WebShare => "send",
        AppRoute.WebReceive => "receive",
        AppRoute.DeviceDetails => "send",
    };

    private static AppRoute ParseRoute(string tag) => tag switch
    {
        "send" => AppRoute.Send,
        "settings" => AppRoute.Settings,
        _ => AppRoute.Receive,
    };
}

/// <summary>
/// WM_DROPFILES sink 的来源门（单测锚点）：flyout 来源（来源树顶层 ≠
/// 主窗顶层）无条件接受——flyout 的 DragAcceptFiles 光标已承诺可投，
/// 可见期静默拒＝光标承诺欺骗；主窗来源维持与 XAML 面对齐的范围语义
/// （expand on 任意页／发送页活动／主窗隐藏期无条件接受——托盘模式
/// drop 只能来自明确意图面）。
/// </summary>
internal static class DropSourceGate
{
    internal static bool ShouldAccept(
        bool fromMainWindow,
        bool expandDragDropToEntireApp,
        bool routeIsSend,
        bool mainWindowVisible) =>
        !fromMainWindow
        || expandDragDropToEntireApp
        || routeIsSend
        || !mainWindowVisible;
}
