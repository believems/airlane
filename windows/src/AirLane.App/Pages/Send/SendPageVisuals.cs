using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Layout;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Components.Devices.DeviceVisuals;
using static AirLane.Components.Transfers.TransferOverlayVisuals;

namespace AirLane.Pages.Send;

static class SendPageVisuals
{
    public static Element SelectionTile(string label, string icon, Action onClick, IntlAccessor t) =>
        Button(
                VStack(8,
                    Icon(icon).AccessibilityHidden(),
                    BodyStrong(label)),
                onClick)
            .MinHeight(104)
            .HAlign(HorizontalAlignment.Stretch)
            .AutomationName(t.Message(new("App", "ChooseItem"), ("item", label)));

    public static Element EmptySelection(
        bool isDropActive,
        string pickerMessage,
        bool expandDragDropToEntireApp,
        IntlAccessor t)
    {
        var nothingSelected = t.Message(new("App", "NothingSelected"));
        var dropText = isDropActive
            ? t.Message(new("App", "ReleaseFilesToAdd"))
            : t.Message(new("App", expandDragDropToEntireApp
                ? "DropFilesOrFoldersAnywhere"
                : "DropFilesOrFolders"));

        // 空态正文 alignSelf 取 Stretch＝左对齐到内容左缘（与卡标题同左内
        // 边距），字阶降为正文档＋次要灰——不得压过卡标题（BodyStrong）；
        // 插图 alignSelf 居中保持视觉锚。
        return (FlexColumn(
                    Image("ms-appx:///Assets/FileDrop.svg")
                        .Size(192, 112)
                        .Flex(alignSelf: FlexAlign.Center)
                        .AccessibilityHidden(),
                    Body(dropText)
                        .Foreground(Theme.SecondaryText)
                        .TextWrapping(TextWrapping.WrapWholeWords)
                        .Flex(alignSelf: FlexAlign.Stretch),
                    pickerMessage == nothingSelected
                        ? null
                        : Caption(pickerMessage)
                            .Foreground(Theme.SecondaryText)
                            .TextWrapping(TextWrapping.WrapWholeWords)
                            .Flex(alignSelf: FlexAlign.Stretch)) with
        {
            RowGap = 12,
            AlignItems = FlexAlign.Center,
            JustifyContent = FlexJustify.Center,
        })
            .MinHeight(280)
            .HAlign(HorizontalAlignment.Stretch)
            .VAlign(VerticalAlignment.Stretch);
    }

    public static Element DeviceCard(
        LocalSendDevice device,
        FavoriteDevice? favorite,
        bool isEnabled,
        Action<FrameworkElement?> onClick,
        Action onDetails,
        Action onFavorite,
        Action onVerify,
        Action? onRemove,
        IntlAccessor t,
        bool? selectionState = null,
        Action<bool>? onToggleSelection = null)
    {
        // 显示名链（与详情页同单源）：收藏名（优先）→本地别名→对端 alias 回落；
        // 别名变更经 AppShell 导航代数键整树重渲（收藏名同机制）。
        var displayName = DeviceAliasStore.DisplayName(
            favorite?.Name,
            DeviceAliasStore.TryGet(device.Fingerprint),
            device.Alias);
        var favoriteCommand = new Command
        {
            Label = t.Message(new("App", favorite is null
                ? "FavoriteAction"
                : "RemoveFavoriteAction")),
            Icon = new FontIconData(favorite is null
                ? AppIcons.FavoriteOutline
                : AppIcons.Favorite),
            Execute = onFavorite,
        };
        var verifyCommand = new Command
        {
            Label = t.Message(new("App", "VerifyAction")),
            Icon = new FontIconData(AppIcons.Verify),
            Execute = onVerify,
        };
        // 移除项可选（未注入回调不渲染）；破坏性动作与常规操作分隔。
        var removeCommand = new Command
        {
            Label = t.Message(new("App", "RemoveDeviceAction")),
            Icon = new FontIconData(AppIcons.Delete),
            Execute = onRemove,
        };
        MenuFlyoutItemBase[] menuItems = onRemove is null
            ? [MenuItem(favoriteCommand), MenuItem(verifyCommand)]
            :
            [
                MenuItem(favoriteCommand),
                MenuItem(verifyCommand),
                MenuSeparator(),
                MenuItem(removeCommand)
            ];

        return Component<DeviceIdentityCard, DeviceIdentityCardProps>(new(
                displayName,
                device.DeviceModel,
                device.DeviceType,
                RemoteDeviceNumber(device),
                OnClick: onClick,
                AutomationName: t.Message(new("App", "SendToDevice"), ("device", displayName)),
                IsEnabled: isEnabled,
                SecondaryGlyph: AppIcons.Details,
                SecondaryAutomationName: t.Message(
                    new("App", "OpenDeviceDetails"),
                    ("device", displayName)),
                OnSecondaryClick: _ => onDetails(),
                IsFavorite: favorite is not null,
                NavigationAnimationKey: DeviceDetailsAnimationKey(device.Fingerprint),
                SelectionState: selectionState,
                OnToggleSelection: onToggleSelection,
                SelectionLabel: t.Message(new("App", "SendToDevice"), ("device", displayName))))
            .WithContextFlyout(MenuItems(menuItems));
    }

    public static FavoriteDevice CreateFavorite(LocalSendDevice device)
    {
        var endpoint = device.PreferredEndpoint;
        return new FavoriteDevice(
            device.Fingerprint,
            device.Alias,
            endpoint?.Address.ToString() ?? string.Empty,
            endpoint?.Port ?? LocalSendOptions.DefaultPort,
            device.DeviceType);
    }

    public static Element EmptyDevices(
        IntlAccessor t,
        LocalSendNodeState state,
        string? discoveryWarning,
        Element? searchingAnimation = null)
    {
        var description = state switch
        {
            LocalSendNodeState.Running =>
                t.Message(new("App", discoveryWarning is not null ? "DiscoveryScanHint" : "SameNetworkHint")),
            LocalSendNodeState.Faulted => t.Message(new("App", "PortInUseHint"), ("port", LocalSendOptions.DefaultPort)),
            LocalSendNodeState.Created or LocalSendNodeState.Stopped or LocalSendNodeState.Disposed =>
                t.Message(new("App", "StartServerToDiscover")),
            LocalSendNodeState.Starting or LocalSendNodeState.Stopping => null,
        };

        // 插图占剩余高度（Star），文本行随内容自适应（Auto）——底缘永不
        // 被容器裁切；运行态追加刷新重试引导行。
        return Grid(
                columns: [GridSize.Star()],
                rows: [GridSize.Star(), GridSize.Auto],
                (searchingAnimation ?? Component<SendDiscoveryVisual, SendDiscoveryVisualProps>(new(state)))
                    .HAlign(HorizontalAlignment.Center)
                    .VAlign(VerticalAlignment.Bottom)
                    .Grid(row: 0),
                VStack(12,
                        Subtitle(state switch
                        {
                            LocalSendNodeState.Running => t.Message(new("App", "SearchingDevices")),
                            LocalSendNodeState.Faulted => t.Message(new("App", "NetworkStartFailed")),
                            LocalSendNodeState.Starting => t.Message(new("App", "NodeStarting")),
                            LocalSendNodeState.Stopping => t.Message(new("App", "NodeStopping")),
                            LocalSendNodeState.Created or LocalSendNodeState.Stopped or LocalSendNodeState.Disposed =>
                                t.Message(new("App", "SettingsServerStopped")),
                        })
                            .TextAlignment(TextAlignment.Center)
                            .TextWrapping(TextWrapping.WrapWholeWords),
                        description is null ? null : TextBlock(description)
                            .Foreground(Theme.SecondaryText)
                            .TextAlignment(TextAlignment.Center)
                            .TextWrapping(TextWrapping.WrapWholeWords),
                        state == LocalSendNodeState.Running
                            ? Caption(t.Message(new("App", "DevicesEmptyHint")))
                                .Foreground(Theme.SecondaryText)
                                .TextAlignment(TextAlignment.Center)
                                .TextWrapping(TextWrapping.WrapWholeWords)
                            : null)
                    .Margin(top: 12)
                    .VAlign(VerticalAlignment.Top)
                    .Grid(row: 1));
    }
}
