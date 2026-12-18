using AirLane.Services.Transfers;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Utilities.ByteSize;

namespace AirLane.Components.Transfers;

sealed record IncomingReceptionBannerProps(IncomingReceptionState State);

/// <summary>
/// 受信任档后台接收浮层（对齐 macOS DropZone 语义）：非模态小卡片悬浮主窗
/// 右下角——进行中显示「正在接收来自 X 的内容」与进度，完成态显示「已接收
/// 来自 X 的 N 个项目」短窗自动消失。不拦截任何交互。
/// </summary>
sealed class IncomingReceptionBanner : Component<IncomingReceptionBannerProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var state = Props.State;
        var title = state.IsCompleted
            ? t.Message(new("App", "NotificationReceiveCompleteTitle"))
            : t.Message(new("App", "NotificationReceiveProgressTitle"), ("device", state.SenderAlias));
        var body = state.IsCompleted
            // 零项=全判据会话（内容入剪贴板未落盘）：完成正文取剪贴板口径。
            ? state.ItemCount == 0
                ? t.Message(new("App", "WrittenToClipboard"))
                : t.Message(new("App", "NotificationReceiveComplete"), ("count", state.ItemCount), ("device", state.SenderAlias))
            : state.TotalBytes > 0
                ? $"{FormatBytes(state.BytesTransferred)} / {FormatBytes(state.TotalBytes)}"
                : t.Message(new("App", "ReceivingContent"));

        return Card(
                VStack(8,
                    BodyStrong(title)
                        .HeadingLevel(AutomationHeadingLevel.Level2)
                        .TextTrimming(TextTrimming.CharacterEllipsis),
                    !state.IsCompleted && state.TotalBytes > 0
                        ? Progress(
                                state.TotalBytes <= 0
                                    ? 0
                                    : Math.Clamp(state.BytesTransferred * 100d / state.TotalBytes, 0, 100))
                            .MinHeight(4)
                            .HAlign(HorizontalAlignment.Stretch)
                        : Caption(body)
                            .Foreground(Theme.SecondaryText)
                            .TextWrapping(TextWrapping.Wrap)
                            .HAlign(HorizontalAlignment.Left)))
            .Padding(16)
            .MaxWidth(340)
            .WithBorder(Theme.CardStroke, 2)
            .VAlign(VerticalAlignment.Bottom)
            .HAlign(HorizontalAlignment.Right)
            .Margin(16);
    }
}
