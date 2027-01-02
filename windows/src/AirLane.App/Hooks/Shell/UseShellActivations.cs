using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Navigation;
using AirLane.Cli;

namespace AirLane.Hooks.Shell;

sealed record ShellActivationState(
    ShareTargetPayload? ShareTargetPayload,
    Action<Guid> ConsumeShareTargetPayload,
    string? NavigationFavoriteFingerprint,
    Action<string> ConsumeNavigationFavorite,
    Guid? NavigationHistoryId,
    Action<Guid> ConsumeNavigationHistory);

static class ShellActivationHooks
{
    public static ShellActivationState UseShellActivations(
        this RenderContext context,
        NavigationHandle<AppRoute> navigation,
        ShellNavigationCoordinator navigationCoordinator,
        LocalSendNodeSession nodeSession,
        Action restoreWindow,
        Func<CancellationToken, Task> prepareNavigation,
        bool canPresentDialogs)
    {
        var (shareTargetPayload, setShareTargetPayload) = context.UseState<ShareTargetPayload?>(null);
        var activeSharePayload = context.UseRef<ShareTargetPayload?>(null);
        var pendingSharePayloads = context.UseRef(new Queue<ShareTargetPayload>());
        var (navigationFavoriteFingerprint, setNavigationFavoriteFingerprint) = context.UseState<string?>(null);
        var (navigationHistoryId, setNavigationHistoryId) = context.UseState<Guid?>(null);
        var drainingActivations = context.UseRef(false);
        var sessionRef = context.UseRef(nodeSession);
        sessionRef.Current = nodeSession;
        var navigationHandler =
            context.UseRef<Func<AppNavigationRequest, CancellationToken, Task>>(HandleNavigationAsync);
        navigationHandler.Current = HandleNavigationAsync;

        context.UseEffect(() => canPresentDialogs
            ? AppNavigationService.Connect((request, token) => navigationHandler.Current(request, token))
            : () => { }, canPresentDialogs);

        context.UseEffect(() =>
        {
            EventHandler activationReceived = (_, _) => ScheduleActivationDrain();
            EventHandler notificationActivated = (_, _) => ScheduleActivationDrain();
            ShareTargetActivationBroker.ActivationReceived += activationReceived;
            AppNotificationService.Activated += notificationActivated;
            AppCommandActivation.Queued += activationReceived;
            ScheduleActivationDrain();
            return () =>
            {
                ShareTargetActivationBroker.ActivationReceived -= activationReceived;
                AppNotificationService.Activated -= notificationActivated;
                AppCommandActivation.Queued -= activationReceived;
            };
        });

        return new(
            shareTargetPayload,
            ConsumeShareTargetPayload,
            navigationFavoriteFingerprint,
            ConsumeNavigationFavorite,
            navigationHistoryId,
            ConsumeNavigationHistory);

        async Task HandleNavigationAsync(AppNavigationRequest request, CancellationToken token)
        {
            // This handler starts on the UI dispatcher. Validate before closing
            // an existing dialog, so a stale link cannot disrupt an editor.
            var fingerprint = request.Favorite is null
                ? null
                : FavoriteDeviceStore.Entries.Keys
                      .FirstOrDefault(key => key.Equals(request.Favorite, StringComparison.OrdinalIgnoreCase))
                  ?? throw new CliException(CliText.Get("Favorite fingerprint not found."), 3);
            if (request.History is { } id && ReceiveHistoryStore.Entries.All(entry => entry.Id != id))
                throw new CliException(CliText.Get("History entry not found."), 3);
            if (request.Route is not null)
                await prepareNavigation(token);

            // Dialog teardown can resume off-dispatcher. Re-enter the live UI
            // before changing hook state or touching the navigation host.
            await AppNavigationService.OnUIAsync(() =>
            {
                if (request.Route is { } route)
                {
                    if (request.Payload is { } payload) PublishSharePayload(payload);
                    setNavigationFavoriteFingerprint(fingerprint);
                    setNavigationHistoryId(request.History);
                    if (request.Navigation is { } state)
                        navigationCoordinator.ApplyDeepLink(state);
                    else if (navigation.CurrentRoute != route)
                    {
                        if (AppNavigation.IsDetail(route)) navigation.Navigate(route, AppNavigation.DrillIn);
                        else navigation.Navigate(route);
                    }
                }

                restoreWindow();
                return Task.CompletedTask;
            }, token);
        }

        void ConsumeShareTargetPayload(Guid payloadId)
        {
            if (activeSharePayload.Current?.Id != payloadId) return;
            activeSharePayload.Current = pendingSharePayloads.Current.TryDequeue(out var next) ? next : null;
            setShareTargetPayload(activeSharePayload.Current);
        }

        void PublishSharePayload(ShareTargetPayload payload)
        {
            // Consecutive Send To invocations must not replace/cancel an active
            // folder import. Reuse the existing send-page import pipeline in order.
            if (activeSharePayload.Current is not null) pendingSharePayloads.Current.Enqueue(payload);
            else
            {
                activeSharePayload.Current = payload;
                setShareTargetPayload(payload);
            }
        }

        void ConsumeNavigationFavorite(string fingerprint)
        {
            if (string.Equals(navigationFavoriteFingerprint, fingerprint, StringComparison.Ordinal))
                setNavigationFavoriteFingerprint(null);
        }

        void ConsumeNavigationHistory(Guid historyId)
        {
            if (navigationHistoryId == historyId)
                setNavigationHistoryId(null);
        }

        void ScheduleActivationDrain()
        {
            var dispatcher = ReactorApp.UIDispatcher;
            if (dispatcher is null)
                return;

            if (dispatcher.HasThreadAccess)
                DrainActivations();
            else
                dispatcher.TryEnqueue(DrainActivations);
        }

        void DrainActivations()
        {
            if (drainingActivations.Current)
                return;

            drainingActivations.Current = true;
            try
            {
                // 裸二次启动（无 URI/命令可重放）只携带「激活本应用」语义：
                // 先消费还原请求，再处理可能并列到达的具体激活载荷。
                if (ShareTargetActivationBroker.TryConsumeWindowRestore())
                    restoreWindow();

                while (AppCommandActivation.TryDequeue(out var invocation))
                    _ = invocation!();

                while (AppNotificationService.TryDequeueActivation(out var activation))
                    _ = HandleNotificationActivationAsync(activation);

                while (ShareTargetActivationBroker.TryDequeue(out var payload))
                {
                    if (payload is null)
                        continue;

                    PublishSharePayload(payload);
                    if (navigation.CurrentRoute != AppRoute.Send)
                        navigation.Navigate(AppRoute.Send);
                    restoreWindow();
                }
            }
            finally
            {
                drainingActivations.Current = false;
                if (ShareTargetActivationBroker.HasPendingActivations
                    || AppCommandActivation.HasPending
                    || AppNotificationService.HasPendingActivations)
                    ScheduleActivationDrain();
            }
        }

        Task HandleNotificationActivationAsync(AppNotificationActivation activation) => activation switch
        {
            AppNotificationActivation.IncomingAccept(var requestId) =>
                HandleIncomingNotificationAsync("incoming-accept", requestId),
            AppNotificationActivation.IncomingDecline(var requestId) =>
                HandleIncomingNotificationAsync("incoming-decline", requestId),
            AppNotificationActivation.OpenFile(var path) => Task.FromResult(ShellLauncher.Open(path)),
            AppNotificationActivation.ShowInFolder(var path) => Task.FromResult(ShellLauncher.Reveal(path)),
            AppNotificationActivation.TrustDevice(var fingerprint, var alias) =>
                Task.FromResult(TrustDeviceFromRejectionNotice(fingerprint, alias)),
            AppNotificationActivation.EnableReceiving =>
                Task.FromResult(EnableReceivingFromRejectionNotice()),
            AppNotificationActivation.OpenSettings => OpenSettingsFromNotice(),
            AppNotificationActivation.Open => RestoreNotificationWindow(),
        };

        bool TrustDeviceFromRejectionNotice(string fingerprint, string alias)
        {
            // 拒收通知「信任该设备」处置：复用既有信任写入路径（设备详情/确认卡
            // 同源 TrustedDeviceStore.Trust；空别名回退指纹是 Trust 内建口径）。
            // 信任即全局生效（接收门每请求实时查信任库），无需还原窗口。
            TrustedDeviceStore.Trust(new TrustedDevice(fingerprint, alias));
            AppDiagnostics.LogOperation("Device trusted from a policy rejection notice.");
            return true;
        }

        bool EnableReceivingFromRejectionNotice()
        {
            // 拒收通知「开启接收」处置：Off 档直切 Ask（逐次确认档；无「上次
            // 模式」持久化记录，按合同定档取默认确认语义，不新增设置项）。
            // 接收门每请求实时读设置，即改即生效。已知边界：直写
            // AppSettingsStore 不经壳层 settings reducer——设置页若正开着，其
            // 分段控件不会即时回跳，重新进入设置页后显示新值（与 CLI
            // receive-access set 同形态）。
            AppSettingsStore.Save(AppSettingsStore.Load() with { ReceiveAccess = ReceiveAccessMode.Ask });
            AppDiagnostics.LogOperation("Receiving re-enabled from a policy rejection notice.");
            return true;
        }

        Task OpenSettingsFromNotice()
        {
            navigation.Navigate(AppRoute.Settings);
            restoreWindow();
            return Task.CompletedTask;
        }

        async Task HandleIncomingNotificationAsync(string action, Guid requestId)
        {
            if (!await sessionRef.Current.HandleIncomingActivationAsync(action, requestId).ConfigureAwait(false))
                restoreWindow();
        }

        Task RestoreNotificationWindow()
        {
            restoreWindow();
            return Task.CompletedTask;
        }
    }
}
