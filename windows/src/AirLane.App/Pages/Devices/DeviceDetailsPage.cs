using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using AirLane.Services.Devices;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Components.Devices.DeviceVisuals;

namespace AirLane.Pages.Devices;

sealed class DeviceDetailsPage : Component<DeviceDetailsPageProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var (_, refreshCachedPage) = UseReducer(0);
        var navigation = UseNavigation<AppRoute>();
        var highContrast = UseHighContrast();
        // NavigationHost caches this page by AppRoute.DeviceDetails. A cache hit restores
        // its previous element tree without calling the route factory, so request one
        // reconciliation before the transition to pick up the newly selected device props.
        UseNavigationLifecycle(onNavigatingTo: _ => refreshCachedPage(value => value + 1));
        var favorites = UseExternalStore(
            listener =>
            {
                FavoriteDeviceStore.Changed += listener;
                return () => FavoriteDeviceStore.Changed -= listener;
            },
            static () => FavoriteDeviceStore.Entries);
        // 订阅驱动 Changed 重渲染；查表走 Contains 归一化入口。
        var trustedDevices = UseExternalStore(
            listener =>
            {
                TrustedDeviceStore.Changed += listener;
                return () => TrustedDeviceStore.Changed -= listener;
            },
            static () => TrustedDeviceStore.Entries);
        // 别名表订阅同构：本地别名变更驱动显示名链重渲染（查表走订阅快照）。
        var aliases = UseExternalStore(
            listener =>
            {
                DeviceAliasStore.Changed += listener;
                return () => DeviceAliasStore.Changed -= listener;
            },
            static () => DeviceAliasStore.Entries);
        var currentDevice =
            Props.Runtime.Devices.FirstOrDefault(candidate => candidate.Fingerprint == Props.Device.Fingerprint) ??
            Props.Device;
        var favorite = favorites.GetValueOrDefault(currentDevice.Fingerprint);
        // 显示名链（与设备卡同单源）：收藏名（优先）→本地别名→对端 alias 回落。
        var alias = aliases.GetValueOrDefault(currentDevice.Fingerprint);
        var displayName = DeviceAliasStore.DisplayName(favorite?.Name, alias, currentDevice.Alias);
        var isTrusted = TrustedDeviceStore.Contains(currentDevice.Fingerprint);
        var (showVerification, setShowVerification) = UseState(false);
        var (favoriteDraft, setFavoriteDraft) = UseState<FavoriteDevice?>(null);
        var (showRemoveFavorite, setShowRemoveFavorite) = UseState(false);
        var (showRemoveTrust, setShowRemoveTrust) = UseState(false);
        var (showRemoveDevice, setShowRemoveDevice) = UseState(false);
        var (aliasDialogOpen, setAliasDialogOpen) = UseState(false);
        var activity = Props.Runtime.DeviceActivity.GetValueOrDefault(currentDevice.Fingerprint)
                       ?? [];
        var page = FlexColumn(
                Component<DeviceIdentityCard, DeviceIdentityCardProps>(new(
                        displayName,
                        currentDevice.DeviceModel,
                        currentDevice.DeviceType,
                        RemoteDeviceNumber(currentDevice),
                        NavigationAnimationKey: DeviceDetailsAnimationKey(currentDevice.Fingerprint)))
                    .MaxWidth(AppLayout.NarrowContentWidth)
                    .HAlign(HorizontalAlignment.Stretch),
                HStack(12,
                        ActionButton(
                            favorite is null ? AppIcons.FavoriteOutline : AppIcons.Favorite,
                            favorite is null
                                ? t.Message(new("App", "FavoriteAction"))
                                : t.Message(new("App", "RemoveFavoriteAction")),
                            () =>
                            {
                                if (favorite is null)
                                    OpenFavoriteDialog(currentDevice);
                                else
                                    setShowRemoveFavorite(true);
                            },
                            accent: favorite is not null),
                        ActionButton(
                            AppIcons.Contact,
                            t.Message(isTrusted
                                ? new("App", "RemoveTrustAction")
                                : new("App", "TrustAction")),
                            () =>
                            {
                                if (!isTrusted)
                                    TrustedDeviceStore.Trust(new TrustedDevice(
                                        currentDevice.Fingerprint,
                                        currentDevice.Alias,
                                        currentDevice.DeviceType)
                                    {
                                        TrustedAt = DateTimeOffset.Now,
                                    });
                                else
                                    setShowRemoveTrust(true);
                            },
                            accent: isTrusted),
                        ActionButton(
                            AppIcons.Rename,
                            t.Message(new("App", alias is null ? "SetAliasAction" : "EditAliasAction")),
                            () => setAliasDialogOpen(true)),
                        ActionButton(
                            AppIcons.Verify,
                            t.Message(new("App", "VerifyAction")),
                            () => setShowVerification(true)),
                        ActionButton(
                            AppIcons.Delete,
                            t.Message(new("App", "RemoveDeviceAction")),
                            () => setShowRemoveDevice(true),
                            danger: true,
                            highContrast: highContrast))
                    .HAlign(HorizontalAlignment.Center),
                InfoCard(t, currentDevice),
                ActivityCard(t, activity),
                Component<DeviceVerificationDialog, DeviceVerificationDialogProps>(new(
                    currentDevice,
                    Props.Runtime.Identity?.Fingerprint,
                    showVerification,
                    () => setShowVerification(false))),
                aliasDialogOpen
                    ? Component<DeviceAliasDialog, DeviceAliasDialogProps>(new(
                            currentDevice,
                            alias,
                            next => DeviceAliasStore.Upsert(currentDevice.Fingerprint, next),
                            () => DeviceAliasStore.Remove(currentDevice.Fingerprint),
                            () => setAliasDialogOpen(false)))
                        .WithKey($"alias:{currentDevice.Fingerprint}")
                    : null,
                favoriteDraft is null
                    ? null
                    : Component<FavoriteDeviceDialog, FavoriteDeviceDialogProps>(new(
                        favoriteDraft,
                        IsNew: true,
                        FavoriteDeviceStore.Upsert,
                        () => setFavoriteDraft(null))),
                Component<DeleteFavoriteDialog, DeleteFavoriteDialogProps>(new(
                    displayName,
                    showRemoveFavorite,
                    () => FavoriteDeviceStore.Remove(currentDevice.Fingerprint),
                    () => setShowRemoveFavorite(false))),
                Component<RemoveTrustConfirmDialog, RemoveTrustConfirmDialogProps>(new(
                        displayName,
                        showRemoveTrust,
                        () => TrustedDeviceStore.Remove(currentDevice.Fingerprint),
                        () => setShowRemoveTrust(false))),
                Component<RemoveDeviceConfirmDialog, RemoveDeviceConfirmDialogProps>(new(
                    displayName,
                    showRemoveDevice,
                    RemoveCurrentDevice,
                    () => setShowRemoveDevice(false)))) with
        {
            RowGap = 20,
        };

        return ScrollView(
                Border(page)
                    .Padding(AppLayout.PagePadding)
                    .MaxWidth(AppLayout.DetailsContentWidth)
                    .HAlign(HorizontalAlignment.Stretch)
                    .AutomationName(t.Message(new("App", "DeviceDetailsTitle")))
                    .Landmark(AutomationLandmarkType.Main))
            .HorizontalContentAlignment(HorizontalAlignment.Stretch);

        void OpenFavoriteDialog(LocalSendDevice device)
        {
            var endpoint = device.PreferredEndpoint;
            setFavoriteDraft(new FavoriteDevice(
                device.Fingerprint,
                device.Alias,
                endpoint?.Address.ToString() ?? string.Empty,
                endpoint?.Port ?? LocalSendOptions.DefaultPort,
                device.DeviceType));
        }

        // 移除链单源：注册表条目与收藏/信任/别名一并清除，避免残留映射让
        // 同指纹设备下次发现时继承旧收藏名或自动信任；详情页随之回设备列表。
        void RemoveCurrentDevice()
        {
            Props.Node?.RemoveDevice(currentDevice.Fingerprint);
            FavoriteDeviceStore.Remove(currentDevice.Fingerprint);
            TrustedDeviceStore.Remove(currentDevice.Fingerprint);
            DeviceAliasStore.Remove(currentDevice.Fingerprint);
            navigation.Navigate(AppRoute.Send);
        }
    }

    private static Element ActionButton(
        string glyph,
        string label,
        Action onClick,
        bool accent = false,
        bool danger = false,
        bool highContrast = false)
    {
        var button = Button(
                VStack(6,
                    Icon(glyph).AccessibilityHidden(),
                    Caption(label)),
                onClick)
            .MinWidth(104)
            .MinHeight(68)
            .AutomationName(label);

        if (danger)
            return button.CriticalButton(highContrast);
        return accent ? button.AccentButton() : button;
    }

    private static Element InfoCard(IntlAccessor t, LocalSendDevice device)
    {
        var endpoints = device.Endpoints.Count == 0
            ? t.Message(new("App", "DeviceInfoNoAddress"))
            : string.Join(Environment.NewLine, device.Endpoints.Select(static endpoint =>
                $"{endpoint.Protocol.ToString().ToUpperInvariant()}  {endpoint.Address}:{endpoint.Port}"));

        return Card(
            FlexColumn(
                    Subtitle(t.Message(new("App", "DeviceInformation")))
                        .HeadingLevel(AutomationHeadingLevel.Level2),
                    DetailRow(t.Message(new("App", "Name")), device.Alias),
                    DetailRow(t.Message(new("App", "DeviceModelLabel")),
                        DeviceModel(t, device.DeviceModel, device.DeviceType)),
                    DetailRow(t.Message(new("App", "ProtocolVersion")), device.ProtocolVersion),
                    DetailRow(t.Message(new("App", "Address")), endpoints),
                    DetailRow(t.Message(new("App", "LastSeen")), device.LastSeen.ToLocalTime().ToString("G")),
                    DetailRow(t.Message(new("App", "FingerprintLabel")), device.Fingerprint)) with
            {
                RowGap = 12,
            });
    }

    private static Element DetailRow(string label, string value) =>
        Grid(
            columns: [GridSize.Px(128), GridSize.Star()],
            rows: [GridSize.Auto],
            BodyStrong(label).Grid(column: 0),
            TextBlock(value)
                .TextWrapping(TextWrapping.WrapWholeWords)
                .Grid(column: 1));

    private static Element ActivityCard(IntlAccessor t, IReadOnlyList<DeviceActivityEntry> activity) =>
        Card(
            FlexColumn(
                    Subtitle(t.Message(new("App", "DeviceLog")))
                        .HeadingLevel(AutomationHeadingLevel.Level2),
                    activity.Count == 0
                        ? TextBlock(t.Message(new("App", "DeviceLogEmpty")))
                            .Foreground(Theme.SecondaryText)
                        : VStack(8,
                        [
                            .. activity.Reverse().Select((entry, index) =>
                                ActivityRow(t, entry)
                                    .PositionInSet(index + 1, activity.Count)
                                    .WithKey($"{entry.Timestamp.UtcTicks}:{index}"))
                        ])) with
            {
                RowGap = 12,
            });

    private static Element ActivityRow(IntlAccessor t, DeviceActivityEntry entry)
    {
        var action = entry.Kind switch
        {
            DeviceChangeKind.Added => t.Message(new("App", "DeviceLogAdded")),
            DeviceChangeKind.Removed => t.Message(new("App", "DeviceLogRemoved")),
            DeviceChangeKind.Updated => t.Message(new("App", "DeviceLogUpdated")),
        };
        var endpoints = entry.Endpoints.Count == 0
            ? string.Empty
            : " · " + string.Join(", ", entry.Endpoints.Select(static endpoint =>
                $"{endpoint.Protocol.ToString().ToUpperInvariant()} {endpoint.Address}:{endpoint.Port}"));

        return Border(
                TextBlock($"[{entry.Timestamp.ToLocalTime():HH:mm:ss}] {action}{endpoints}")
                    .TextWrapping(TextWrapping.WrapWholeWords))
            .Padding(horizontal: 0, vertical: 4);
    }
}
