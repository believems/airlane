using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Layout;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Pages.Send.SendPageVisuals;

namespace AirLane.Pages.Send;

sealed record SendDevicesCardProps(
    AppRuntimeState Runtime,
    IReadOnlyDictionary<string, FavoriteDevice> Favorites,
    bool IsWideLayout,
    bool IsSending,
    bool IsResolvingAddress,
    bool IsAddressDialogOpen,
    bool IsFavoritesDialogOpen,
    bool KeepItemsForMultipleReceivers,
    Action<bool> SetKeepItemsForMultipleReceivers,
    Func<Task> RefreshAsync,
    Action OpenAddress,
    Action OpenFavorites,
    Action OpenWebShare,
    Action OpenBroadcast,
    Action<LocalSendDevice, FrameworkElement?> SelectDevice,
    Action<LocalSendDevice> OpenDetails,
    Action<LocalSendDevice, FavoriteDevice?> ChangeFavorite,
    Action<LocalSendDevice> VerifyDevice,
    /// <summary>多选集合勾选态（fingerprint → 是否勾选）。</summary>
    Func<LocalSendDevice, bool> IsTargetSelected = null!,
    /// <summary>勾选/取消勾选一台设备（独立控件点击，不触发卡体即发）。</summary>
    Action<LocalSendDevice> ToggleTargetSelection = null!,
    /// <summary>多选群发入口（发送到已选 N 台）。</summary>
    Action<IReadOnlyList<LocalSendDevice>> StartSelectedSend = null!,
    /// <summary>当前勾选台数（按钮文案与可用态）。</summary>
    int SelectedTargetCount = 0,
    /// <summary>是否有待发内容（未选中/无内容时按钮空态）。</summary>
    bool HasSendableContent = false,
    /// <summary>移除设备入口（未注入时设备卡菜单无移除项）。</summary>
    Action<LocalSendDevice>? RemoveDevice = null,
    Element? SearchingAnimation = null);

sealed class SendDevicesCard : Component<SendDevicesCardProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var devices = Props.Runtime.Devices;
        // 多选注入缺省（既有调用方未传）时退化为「无勾选/无群发」形态。
        var multiSelectEnabled = Props.IsTargetSelected is not null;
        var isTargetSelected = Props.IsTargetSelected ?? (static _ => false);
        var toggleTargetSelection = Props.ToggleTargetSelection ?? (static _ => { });
        var startSelectedSend = Props.StartSelectedSend ?? (static _ => { });
        var deviceBody = devices switch
        {
            [] => EmptyDevices(
                    t,
                    Props.Runtime.NodeState,
                    Props.Runtime.DiscoveryWarning,
                    Props.SearchingAnimation)
                .VAlign(VerticalAlignment.Stretch),
            _ => VStack(8,
            [
                .. devices.Select((device, index) =>
                {
                    var favorite = Props.Favorites.GetValueOrDefault(device.Fingerprint);
                    return DeviceCard(
                            device,
                            favorite,
                            // busy 锁已解除为队列：设备卡不再因会话进行中禁用（发起即入队）。
                            isEnabled: Props.Runtime.NodeState == LocalSendNodeState.Running,
                            onClick: source => Props.SelectDevice(device, source),
                            onDetails: () => Props.OpenDetails(device),
                            onFavorite: () => Props.ChangeFavorite(device, favorite),
                            onVerify: () => Props.VerifyDevice(device),
                            onRemove: Props.RemoveDevice is null
                                ? null
                                : () => Props.RemoveDevice(device),
                            t,
                            selectionState: multiSelectEnabled ? isTargetSelected(device) : null,
                            onToggleSelection: _ => toggleTargetSelection(device))
                        .PositionInSet(index + 1, devices.Count)
                        .WithKey(device.Fingerprint);
                })
            ]),
        };

        // Keep the device cards attached when crossing the responsive breakpoint.
        // Replacing their ScrollView with its content unmounts connected-animation
        // sources, including while this page is hidden by an incoming transfer.
        var deviceScroll = ScrollView(deviceBody)
            .HorizontalContentAlignment(HorizontalAlignment.Stretch)
            .VerticalContentAlignment(VerticalAlignment.Stretch);
        // 空态不滚动：禁滚后视口给出有限高度，插图/文本行在可见区内分配
        // （文本行随内容自适应，底缘不被裁切）；有设备时保持列表滚动。
        if (devices.Count == 0)
            deviceScroll = deviceScroll
                .VerticalScrollMode(ScrollingScrollMode.Disabled)
                .ContentOrientation(ScrollingContentOrientation.None);
        Element deviceContent = deviceScroll;
        if (Props.IsWideLayout)
            deviceContent = deviceContent.Flex(grow: 1, basis: 0);

        var selectedTargets = Props.Runtime.Devices
            .Where(device => multiSelectEnabled && isTargetSelected(device))
            .ToArray();
        var canSendSelected = Props is
        {
            SelectedTargetCount: > 0,
            HasSendableContent: true,
            Runtime.NodeState: LocalSendNodeState.Running,
        };
        // 多选未注入时不渲染群发按钮（既有消费方形态零变化）。
        Element? selectedSendButton = multiSelectEnabled
            ? Button(
                    HStack(8,
                        Icon(FontIcon(AppIcons.Send)).AccessibilityHidden(),
                        TextBlock(canSendSelected
                            ? t.Message(new("App", "SendTargetSelection"), ("count", Props.SelectedTargetCount))
                            : t.Message(new("App", "SendTargetSelectionEmpty"))))
                , canSendSelected ? () => startSelectedSend(selectedTargets) : () => { })
                .AutomationName(canSendSelected
                    ? t.Message(new("App", "SendTargetSelection"), ("count", Props.SelectedTargetCount))
                    : t.Message(new("App", "SendTargetSelectionEmpty")))
                .IsEnabled(canSendSelected)
                .MinWidth(40)
                .MinHeight(40)
                .HAlign(HorizontalAlignment.Stretch)
                .Margin(horizontal: 4, vertical: 0)
            : null;
        var canUseDeviceActions = Props is
            { IsSending: false, IsResolvingAddress: false, Runtime.NodeState: LocalSendNodeState.Running };
        var card = Card(
                FlexColumn(
                        // 标题独占一行：与工具行分行排布，窄列下标题有整行宽度
                        // 可用（按词换行，不逐字竖排）。
                        BodyStrong(t.Message(new("App", "NearbyDevices")))
                            .HeadingLevel(AutomationHeadingLevel.Level2)
                            .TextWrapping(TextWrapping.WrapWholeWords)
                            .HAlign(HorizontalAlignment.Stretch),
                        // 工具行整行换行：按钮保持内容槽宽（shrink 0），窄列收溢流
                        // 走换行而非裁切；广播入口与其余按钮同尺寸同样式。
                        FlexRow(
                                AnimatedButtons.Refresh(
                                    t.Message(new("App", "RefreshDevices")),
                                    () => _ = Props.RefreshAsync(),
                                    isEnabled: !Props.IsSending)
                                    .Flex(shrink: 0),
                                AnimatedButtons.AddressTarget(
                                    t.Message(new("App", "SendToAddress")),
                                    Props.OpenAddress,
                                    isEnabled: canUseDeviceActions,
                                    isDialogOpen: Props.IsAddressDialogOpen)
                                    .Flex(shrink: 0),
                                AnimatedButtons.Favorites(
                                    t.Message(new("App", "FavoritesTitle")),
                                    Props.OpenFavorites,
                                    isEnabled: canUseDeviceActions,
                                    isDialogOpen: Props.IsFavoritesDialogOpen)
                                    .Flex(shrink: 0),
                                AnimatedButtons.Link(
                                    t.Message(new("App", "WebShareTitle")),
                                    Props.OpenWebShare,
                                    isEnabled: Props is
                                        { IsSending: false, Runtime.NodeState: LocalSendNodeState.Running })
                                    .Flex(shrink: 0),
                                // 广播入口不做动画图标：与其余按钮同尺寸同样式，
                                // 语义为一次性触发的批动作而非状态切换。
                                Button(
                                        Icon(FontIcon(AppIcons.Send)).AccessibilityHidden(),
                                        Props.OpenBroadcast)
                                    .AutomationName(t.Message(new("App", "SendToAllDevices")))
                                    .ToolTip(t.Message(new("App", "SendToAllDevices")))
                                    .Size(44, 40)
                                    .Padding(0, 0)
                                    .IsEnabled(Props is
                                    {
                                        IsSending: false,
                                        Runtime.NodeState: LocalSendNodeState.Running,
                                    } && devices.Count > 0)
                                    .Flex(shrink: 0),
                                AnimatedButtons.MultipleReceivers(
                                    Props.KeepItemsForMultipleReceivers,
                                    Props.SetKeepItemsForMultipleReceivers,
                                    t.Message(new("App", "MultipleReceivers")),
                                    t.Message(new("App", "MultipleReceiversDescription")),
                                    isEnabled: !Props.IsSending)
                                    .Flex(shrink: 0)) with
                            {
                                AlignItems = FlexAlign.Center,
                                ColumnGap = 8,
                                RowGap = 8,
                                Wrap = FlexWrap.Wrap,
                            },
                        deviceContent,
                        // 设备区底部：多选群发入口（「发送到已选 N 台」）。
                        selectedSendButton) with
                    {
                        RowGap = 12,
                        AlignItems = FlexAlign.Stretch,
                    })
            .VAlign(VerticalAlignment.Stretch);
        return card.HAlign(HorizontalAlignment.Stretch);
    }
}
