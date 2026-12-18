using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Web;

/// <summary>
/// Web 分享地址行（网页链接页与设置页共用形态）：地址文本 + 复制（原位
/// 「已复制」反馈）/二维码/放大/系统分享动作钮。
/// </summary>
internal static class WebShareLinkBar
{
    public static Element LinkBar(
        IntlAccessor t,
        string url,
        int copySuccessVersion,
        Action copy,
        Action<string> showQr,
        Action<string?> setZoom,
        Action share) =>
        Border(
                Grid(
                        columns: [GridSize.Star(), GridSize.Auto, GridSize.Auto, GridSize.Auto, GridSize.Auto],
                        rows: [GridSize.Auto],
                        Component<LinkText, LinkTextProps>(
                            new(url, copySuccessVersion, t.Message(new("App", "Copied"))))
                            .Grid(column: 0),
                        AnimatedButtons.CopyFeedback(
                                copySuccessVersion,
                                t.Message(new("App", "WebShareCopy")),
                                copy,
                                successAnnouncement: t.Message(new("App", "Copied")))
                            .MinWidth(40)
                            .MinHeight(40)
                            .Grid(column: 1),
                        AnimatedButtons.QrCode(
                                t.Message(new("App", "WebShareQr")),
                                () => showQr(url))
                            .Grid(column: 2),
                        AnimatedButtons.DisplayZoom(
                                t.Message(new("App", "WebShareZoom")),
                                () => setZoom(url))
                            .Grid(column: 3),
                        AnimatedButtons.Share(
                                t.Message(new("App", "WebShareSystemShare")),
                                share)
                            .Grid(column: 4)) with
                    {
                        ColumnSpacing = 4,
                    })
            .Padding(horizontal: 16, vertical: 8)
            .CornerRadius(8)
            .Background(Theme.SubtleFill);

    /// <summary>
    /// 地址文本的复制反馈：版本递增时原位换装「已复制」1.5s 后回地址
    /// （Mac copiedFeedbackDuration 口径）；纯状态驱动，不依赖动画可用性。
    /// </summary>
    private sealed record LinkTextProps(string Url, int CopySuccessVersion, string CopiedText);

    private sealed class LinkText : Component<LinkTextProps>
    {
        private const int CopiedVisibleMs = 1500;

        public override Element Render()
        {
            var (showingCopied, showCopied) = UseState(false);
            var previousVersion = UseRef(Props.CopySuccessVersion);
            var restore = UseRef<System.Threading.CancellationTokenSource?>(null);
            UseEffect(() =>
            {
                var incremented = Props.CopySuccessVersion > previousVersion.Current;
                previousVersion.Current = Props.CopySuccessVersion;
                if (!incremented)
                    return;

                restore.Current?.Cancel();
                restore.Current?.Dispose();
                var cancellation = new System.Threading.CancellationTokenSource();
                restore.Current = cancellation;
                showCopied(true);
                _ = RestoreAfterDelayAsync(cancellation.Token, showCopied);
            }, Props.CopySuccessVersion);
            UseEffect(() => () =>
            {
                restore.Current?.Cancel();
                restore.Current?.Dispose();
                restore.Current = null;
            });

            return TextBlock(showingCopied ? Props.CopiedText : Props.Url)
                .TextTrimming(TextTrimming.CharacterEllipsis)
                .IsTextSelectionEnabled()
                .VAlign(VerticalAlignment.Center)
                .ToolTip(Props.Url);
        }

        private static async Task RestoreAfterDelayAsync(
            System.Threading.CancellationToken cancellationToken,
            Action<bool> showCopied)
        {
            try { await Task.Delay(CopiedVisibleMs, cancellationToken).ConfigureAwait(true); }
            catch (TaskCanceledException) { return; }
            showCopied(false);
        }
    }
}
