using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Components.Transfers.TransferOverlayVisuals;
using static AirLane.Services.Transfers.TransferPresentation;
using static AirLane.Utilities.ByteSize;

namespace AirLane.Components.Transfers;

sealed record OutgoingTransfersCardProps(IReadOnlyList<AirLane.Services.Transfers.OutgoingTransferRow> Rows);

/// <summary>
/// 「传输记录」列表区（发送页发送卡与设备卡之间）：全量出站会话逐行呈现
/// （设备名+进度+取消；含排队与后台自动同步静默会话）；queued 行显示排队态，
/// 取消走本地分档；完成终态走成功色对勾（无进度条），短窗驻留后自动收口。
/// 卡高随内容（不拉伸填满列，避免尾部死白）。形态对齐 macOS 设置窗
/// activeTransfers 列表。
/// </summary>
sealed class OutgoingTransfersCard : Component<OutgoingTransfersCardProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var highContrast = UseHighContrast();
        return Card(
                VStack(12,
                    [
                        BodyStrong(t.Message(new("App", "TransfersTitle")))
                            .HeadingLevel(AutomationHeadingLevel.Level2),
                        .. Props.Rows.Select(row => BuildRow(t, highContrast, row)),
                    ]))
            .Padding(16)
            .HAlign(HorizontalAlignment.Stretch)
            .VAlign(VerticalAlignment.Top)
            .WithBorder(Theme.CardStroke, 2);
    }

    private Element BuildRow(
        IntlAccessor t,
        bool highContrast,
        AirLane.Services.Transfers.OutgoingTransferRow row) =>
        Grid(
            columns: [GridSize.Star(), GridSize.Auto],
            rows: [GridSize.Auto, GridSize.Auto],
            VStack(6,
                    Body(row.DeviceAlias)
                        .TextTrimming(TextTrimming.CharacterEllipsis)
                        .ToolTip(row.DeviceAlias),
                    Caption(row.ContentSummary)
                        .Foreground(Theme.SecondaryText)
                        .TextTrimming(TextTrimming.CharacterEllipsis)
                        .ToolTip(row.ContentSummary))
                .Grid(row: 0, column: 0),
            // queued=排队态文案（无进度条）；进行中=带轨道进度条+字节计数；
            // 完成终态=成功色对勾+完成文案（短窗驻留，无取消钮、无满格蓝条）。
            row.State == TransferState.Completed
                ? HStack(6,
                        TextBlock(AppIcons.Success)
                            .Foreground(Theme.SystemSuccess)
                            .FontFamily(AppFonts.Symbols)
                            .AccessibilityHidden(),
                        Caption(t.Message(new("App", "TransferComplete")))
                            .Foreground(Theme.SystemSuccess))
                    .VAlign(VerticalAlignment.Center)
                    .Grid(row: 1, column: 0)
                : row.IsQueued
                    ? Caption(t.Message(new("App", "TransferQueued")))
                        .Foreground(Theme.SecondaryText)
                        .Grid(row: 1, column: 0)
                    : VStack(4,
                            Progress(ProgressValue(row))
                                .MinHeight(4)
                                .Background(Theme.ControlFillTertiary)
                                .Grid(row: 0, column: 0),
                            Caption(TransferProgressText(row.BytesTransferred, row.TotalBytes))
                                .Foreground(Theme.SecondaryText))
                        .Grid(row: 1, column: 0),
            row.State == TransferState.Completed
                ? null
                : Button(
                        Icon(AppIcons.Cancel).AccessibilityHidden(),
                        row.Cancel)
                    .AutomationName(t.Message(new("App", row.IsQueued ? "TransferCancelQueued" : "Cancel")))
                    .ToolTip(t.Message(new("App", row.IsQueued ? "TransferCancelQueued" : "Cancel")))
                    .SubtleButton()
                    .CriticalButton(highContrast)
                    .MinWidth(40)
                    .MinHeight(40)
                    .Grid(row: 0, column: 1)
                    .Grid(rowSpan: 2))
            .MinHeight(48)
            .HAlign(HorizontalAlignment.Stretch);

    private static double ProgressValue(AirLane.Services.Transfers.OutgoingTransferRow row) => row.TotalBytes <= 0
        ? 0
        : Math.Clamp(row.BytesTransferred * 100d / row.TotalBytes, 0, 100);
}
