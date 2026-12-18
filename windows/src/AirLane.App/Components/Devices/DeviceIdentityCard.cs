using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Layout;
using Microsoft.UI.Xaml;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Components.Devices.DeviceVisuals;

namespace AirLane.Components.Devices;

sealed record DeviceIdentityCardProps(
    string Alias,
    string? Model,
    LocalSendDeviceType Type,
    string Number,
    Action<FrameworkElement?>? OnClick = null,
    string? AutomationName = null,
    bool IsEnabled = true,
    string? SecondaryGlyph = null,
    string? SecondaryAutomationName = null,
    Action<FrameworkElement?>? OnSecondaryClick = null,
    bool IsFavorite = false,
    string? NavigationAnimationKey = null,
    Action<FrameworkElement?>? ElementChanged = null,
    /// <summary>非 null 时右缘渲染勾选框（发送页多选形态）；null=无勾选框。</summary>
    bool? SelectionState = null,
    Action<bool>? OnToggleSelection = null,
    string? SelectionLabel = null);

sealed class DeviceIdentityCard : Component<DeviceIdentityCardProps>
{
    // 右缘簇几何（横向并排）：勾选 24 / 详情 40 / 间距 8 / 统一右缘距 12。
    // 槽宽贴 glyph（勾选框 20 / 详情图标 24），避免宽槽留白把簇视觉拉散。
    private const double SelectionWidth = 24;
    private const double SecondaryWidth = 40;
    private const double ClusterGap = 8;
    private const double ClusterRightMargin = 12;

    public override Element Render()
    {
        var t = UseIntl();
        var cardRef = UseRef<FrameworkElement?>();
        // Terminal host disposal runs component effect cleanup, but it need
        // not reconcile every native OnUnmount modifier. Release either way.
        UseEffect(() => () => ReleaseCard(cardRef.Current));
        var hasSecondary = Props.OnSecondaryClick is not null && Props.SecondaryGlyph is not null;
        var hasSelection = Props.SelectionState is not null;
        var clusterWidth = (hasSelection ? SelectionWidth : 0)
                           + (hasSecondary ? SecondaryWidth : 0)
                           + (hasSelection && hasSecondary ? ClusterGap : 0);
        var identity = Grid(
            columns: [GridSize.Auto, GridSize.Star()],
            rows: [GridSize.Auto],
            DeviceAvatar(Props.Type).Grid(column: 0),
            VStack(8,
                    FlexRow(
                            BodyLarge(Props.Alias)
                                .TextTrimming(TextTrimming.CharacterEllipsis)
                                .ToolTip(Props.Alias)
                                .Flex(shrink: 1),
                            Props.IsFavorite
                                ? TextBlock(AppIcons.FavoriteIndicator)
                                    .FontFamily(AppFonts.Symbols)
                                    .FontSize(16)
                                    .Foreground(Theme.AccentText)
                                    .ToolTip(t.Message(new("App", "FavoriteIndicator")))
                                    .AccessibilityHidden()
                                    .Flex(shrink: 0)
                                : null) with
                        {
                            AlignItems = FlexAlign.Center,
                            ColumnGap = 8,
                        },
                    HStack(8,
                        DeviceTag(Props.Number),
                        DeviceTag(DeviceModel(t, Props.Model, Props.Type))))
                .Margin(horizontal: 16, vertical: 0)
                .VAlign(VerticalAlignment.Center)
                .Grid(column: 1));
        if (hasSecondary || hasSelection)
            identity = identity.Padding(right: clusterWidth + ClusterRightMargin);

        Element body = Props.OnClick is null
            ? identity
            : Button(identity, () => Props.OnClick(cardRef.Current))
                .MinHeight(104)
                .Padding(16)
                .HAlign(HorizontalAlignment.Stretch)
                .HorizontalContentAlignment(HorizontalAlignment.Stretch)
                .AutomationName(Props.AutomationName ?? Props.Alias)
                .IsEnabled(Props.IsEnabled)
                .GhostButton();

        var card = Card(body)
            .Padding(Props.OnClick is null ? 16 : 0)
            .MinHeight(104)
            .HAlign(HorizontalAlignment.Stretch)
            .WithBorder(Theme.CardStroke, 2)
            .OnMountAdd(element =>
            {
                cardRef.Current = element;
                Props.ElementChanged?.Invoke(element);
            })
            .OnUnmountAdd(ReleaseCard);

        if (Props.NavigationAnimationKey is { } navigationKey)
            card = card.ConnectedAnimation(navigationKey);

        if (!hasSecondary && !hasSelection)
            return card;

        // 右缘控件簇（裁决：同格同 Center 横向簇）：勾选框与详情按钮并排收拢在
        // 卡体右缘同一水平中线（整簇 VAlign(Center)、统一 Margin(right:12)），
        // 消除「勾选贴顶 / 详情居中」的纵向双锚分散观感。勾选框保持独立原生
        // 控件：点击只走自身 toggle，不命中卡体按钮（事件隔离）；无可见标签
        // （卡体已含设备名）——无障碍名单独设置。
        // 同格叠加：两控件各自 overlay 于卡体同一格、同 VAlign(Center)，靠水平
        // Margin 错开成并排右缘簇（勾选在左、详情在右），无 flex 定宽裁切问题。
        var selectionOverlay = hasSelection
            ? CheckBox(
                    Props.SelectionState!.Value,
                    value => Props.OnToggleSelection?.Invoke(value == true),
                    Empty())
                .AutomationName(Props.SelectionLabel ?? Props.Alias)
                // WinUI CheckBox 模板自带 MinWidth（含标签留白），不收敛则 Width
                // 失效、勾选 glyph 落在宽槽左缘，簇横向散开。
                .MinWidth(SelectionWidth)
                .Width(SelectionWidth)
                .HAlign(HorizontalAlignment.Right)
                .VAlign(VerticalAlignment.Center)
                .Margin(right: ClusterRightMargin + (hasSecondary ? SecondaryWidth + ClusterGap : 0))
            : null;
        var secondaryOverlay = hasSecondary
            ? Button(
                    Icon(Props.SecondaryGlyph!).AccessibilityHidden(),
                    () => Props.OnSecondaryClick!(cardRef.Current))
                .AutomationName(Props.SecondaryAutomationName ?? Props.Alias)
                .ToolTip(Props.SecondaryAutomationName ?? Props.Alias)
                .MinWidth(SecondaryWidth)
                .MinHeight(SecondaryWidth)
                .GhostButton()
                .HAlign(HorizontalAlignment.Right)
                .VAlign(VerticalAlignment.Center)
                .Margin(right: ClusterRightMargin)
            : null;

        return Grid(
                columns: [GridSize.Star()],
                rows: [GridSize.Auto],
                card,
                selectionOverlay,
                secondaryOverlay)
            .MinHeight(104)
            .HAlign(HorizontalAlignment.Stretch);

        void ReleaseCard(FrameworkElement? element)
        {
            if (element is null || !ReferenceEquals(cardRef.Current, element))
                return;

            cardRef.Current = null;
            Props.ElementChanged?.Invoke(null);
        }
    }
}
