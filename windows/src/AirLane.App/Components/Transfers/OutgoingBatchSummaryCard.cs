using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Layout;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Transfers;

sealed record OutgoingBatchSummaryCardProps(
    OutgoingBatchSummary Summary,
    string StatusText,
    Func<OutgoingBatchSummaryRow, Task> RetryRow);

/// <summary>
/// 「批次汇总」卡（发送页传输记录卡与设备卡之间）：最近一次含失败批次的
/// 完整失败清单——通知正文截断的剩余明细在此全量呈现，逐行挂共享重发
/// （RetryOutgoingTransfer，经发送控制器标准链提交）。行重试即出列；
/// 手动收起（Dismiss）后由新批次覆盖。
/// </summary>
sealed class OutgoingBatchSummaryCard : Component<OutgoingBatchSummaryCardProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var summary = Props.Summary;
        var canRetry = summary.SourcePaths.Count > 0;

        return Card(
                VStack(12,
                    [
                        FlexRow(
                                BodyStrong(Props.StatusText)
                                    .TextTrimming(TextTrimming.CharacterEllipsis)
                                    .ToolTip(Props.StatusText)
                                    .HeadingLevel(AutomationHeadingLevel.Level2)
                                    .Flex(shrink: 1),
                                // 手动收起：单槽呈现态，新批次覆盖重开。
                                Button(Icon(AppIcons.Cancel).AccessibilityHidden(), OutgoingBatchSummaryStore.Dismiss)
                                    .AutomationName(t.Message(new("App", "Close")))
                                    .ToolTip(t.Message(new("App", "Close")))
                                    .SubtleButton()
                                    .MinWidth(40)
                                    .MinHeight(40)
                                    .Flex(shrink: 0)) with
                        {
                            AlignItems = FlexAlign.Center,
                            ColumnGap = 8,
                        },
                        .. summary.Failures.Select(row => BuildRow(t, row, canRetry)),
                    ]))
            .Padding(16)
            .HAlign(HorizontalAlignment.Stretch)
            .VAlign(VerticalAlignment.Top)
            .WithBorder(Theme.CardStroke, 2);

        Element BuildRow(IntlAccessor t, OutgoingBatchSummaryRow row, bool retryable) =>
            Grid(
                    columns: [GridSize.Star(), GridSize.Auto],
                    rows: [GridSize.Auto],
                    VStack(4,
                            Body(row.DisplayName)
                                .TextTrimming(TextTrimming.CharacterEllipsis)
                                .ToolTip(row.DisplayName),
                            Caption(row.FailureText)
                                .Foreground(Theme.SystemCaution)
                                .TextTrimming(TextTrimming.CharacterEllipsis)
                                .ToolTip(row.FailureText))
                        .VAlign(VerticalAlignment.Center)
                        .Grid(column: 0),
                    // 无源路径的批次（纯文本会话）无可重发输入：行只呈现不挂动作。
                    retryable
                        ? Button(
                                HStack(6,
                                    Icon(AppIcons.Send).AccessibilityHidden(),
                                    Caption(t.Message(new("App", "Retry")))),
                                () => _ = Props.RetryRow(row))
                            .AutomationName(t.Message(
                                new("App", "RetrySendToDevice"), ("device", row.DisplayName)))
                            .SubtleButton()
                            .MinHeight(36)
                            .VAlign(VerticalAlignment.Center)
                            .Grid(column: 1)
                        : null)
                .MinHeight(48)
                .HAlign(HorizontalAlignment.Stretch);
    }
}
