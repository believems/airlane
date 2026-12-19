using System.Collections.Immutable;
using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Pages.Web;

sealed class WebSharePage : Component<WebSharePageProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        var items = WebShareLaunch.Items;
        var (share, setShare) = UseState(WebShareState.Inactive);
        var (autoAccept, setAutoAccept) = UseState(false);
        var (pin, setPin) = UseState<string?>(null);
        var (pinDialogOpen, setPinDialogOpen) = UseState(false);
        var (pinOffConfirm, setPinOffConfirm) = UseState(false);
        var (qrUrl, setQrUrl) = UseState<string?>(null);
        var (zoomUrl, setZoomUrl) = UseState<string?>(null);
        var (copyFeedbackVersions, updateCopyFeedbackVersions) =
            UseReducer(ImmutableDictionary<string, int>.Empty);
        var nextCopyFeedbackVersion = UseRef(0);
        var shareSource = UseRef<WindowsShareSource?>();
        var alive = UseRef(true);
        var node = Props.Node;
        var window = UseWindow();
        // 口令生命周期（持久化）：未设而启用→自动生成落盘（存量用户首次升级
        // 同路径）；解析完成前不启动分享（免无门裸奔窗口）。
        var pinReady = pin is not null;
        UseEffect(() =>
        {
            if (pin is not null)
                return;
            var initial = Props.Settings.WebSharePin ?? Services.WebShare.WebSharePinGenerator.Generate(6);
            setPin(initial);
            if (Props.Settings.WebSharePin is null)
                Props.UpdateWebSharePin?.Invoke(initial);
        }, pin is null, Props.Settings.WebSharePin is null);
        var applyPin = UseMemo<Action<string>>(() => next =>
        {
            setPin(next);
            Props.Node?.SetWebSharePin(next);
            Props.UpdateWebSharePin?.Invoke(next);
        });
        var clearPin = UseCallback(() =>
        {
            // 显式关闭（二次确认后）：清口令字段回裸奔（旧 token 随之失效为
            // 普通根路径语义）。
            setPin(null);
            Props.Node?.SetWebSharePin(null);
            Props.UpdateWebSharePin?.Invoke(null);
        });
        var closePinDialog = UseCallback(() => setPinDialogOpen(false));
        var closeQrDialog = UseCallback(() => setQrUrl(null));
        var closeZoomDialog = UseCallback(() => setZoomUrl(null));

        UseEffect(() => () =>
        {
            alive.Current = false;
            nextCopyFeedbackVersion.Current++;
            shareSource.Current?.Dispose();
            shareSource.Current = null;
        });

        UseNavigationLifecycle(
            onNavigatedFrom: _ =>
            {
                shareSource.Current?.Dispose();
                shareSource.Current = null;
                node?.StopWebShare();
            });

        UseEffect(() =>
        {
            if (node is null || Props.Runtime.NodeState != LocalSendNodeState.Running ||
                (Props.Mode == WebShareMode.Send && items.Count == 0) || !pinReady)
                return () => { };

            _ = Props.Mode == WebShareMode.Send
                ? node.StartWebShareAsync(items, new WebShareOptions
                {
                    AutoAccept = autoAccept,
                    Pin = pin,
                    UiCulture = AppLocale.Resolve(Props.Settings.LanguageIndex),
                })
                : node.StartWebReceiveAsync(new WebShareOptions
                {
                    AutoAccept = autoAccept,
                    Pin = pin,
                    UiCulture = AppLocale.Resolve(Props.Settings.LanguageIndex),
                });
            var watch = new CancellationTokenSource();
            _ = WatchAsync(watch.Token);
            return () =>
            {
                watch.Cancel();
                watch.Dispose();
                node.StopWebShare();
            };

            async Task WatchAsync(CancellationToken cancellationToken)
            {
                try
                {
                    setShare(node.GetWebShare());
                    await foreach (var next in node.WatchWebShareAsync(cancellationToken).ConfigureAwait(true))
                        setShare(next);
                }
                catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
                {
                    // Expected when leaving the page or restarting the web-share service.
                }
            }
        }, node is null, Props.Runtime.NodeState, Props.Mode, pinReady);

        // Web 分享走独立明文 HTTP 服务（协议约定 53319）：与主服务端口/加密档无关，
        // 浏览器访问免自签证书警告。多个私有 IPv4 全列出，无地址时退回环地址。
        // 口令启用时分享链接产 /t/<token> 路径形态（API ?pin= 输入形态保守不动，
        // 由访客页 JS 装回 API 请求）；未启用保持根路径明文形态。
        var webPort = LocalSendOptions.DefaultWebSharePort;
        string LinkFor(string address) => pin is null
            ? $"http://{address}:{webPort}/"
            : $"http://{address}:{webPort}/t/{Uri.EscapeDataString(pin)}";
        var urls = AppNetworkAddresses.ListWebShareIpv4(Props.Settings)
            .Select(address => LinkFor(address))
            .ToArray();
        if (urls.Length == 0)
            urls = [LinkFor("127.0.0.1")];

        Element requestBody = share.Requests switch
        {
            [] => TextBlock(t.Message(new("App", "WebShareNoRequests")))
                .Foreground(Theme.SecondaryText),
            _ => VStack(8, [
                .. share.Requests.Select(request =>
                    RequestCard(t, request, node).WithKey(request.SessionId))
            ]),
        };

        return ScrollView(
                VStack(24,
                        TextBlock(t.Message(new("App", "WebShareOpenLink")))
                            .SemiBold(),
                        VStack(8, [
                            .. urls.Select(url =>
                                Components.Web.WebShareLinkBar.LinkBar(
                                    t,
                                    url,
                                    CollectionExtensions.GetValueOrDefault(copyFeedbackVersions, url, 0),
                                    () => _ = CopyWithFeedbackAsync(url),
                                    ShowQr,
                                    setZoomUrl,
                                    () => ShareLink(url)).WithKey(url))
                        ]),
                        share.ListenError is null
                            ? null
                            : TextBlock(t.Message(
                                    new("App", "WebShareListenError"),
                                    ("error", share.ListenError),
                                    ("port", LocalSendOptions.DefaultWebSharePort)))
                                .Foreground(Theme.SystemCritical)
                                .TextWrapping(TextWrapping.WrapWholeWords),
                        VStack(8,
                            BodyStrong(t.Message(new("App", "WebShareRequests"))),
                            requestBody),
                        CheckBox(
                            (bool?)autoAccept,
                            value =>
                            {
                                setAutoAccept(value);
                                node?.SetWebShareAutoAccept(value);
                            },
                            t.Message(new("App", "WebShareAutoAccept"))),
                        CheckBox(
                            (bool?)(pin is not null || pinDialogOpen),
                            value =>
                            {
                                if (value)
                                {
                                    setPinDialogOpen(true);
                                }
                                else
                                {
                                    // 显式关闭走二次确认（警示回裸奔），确认后清口令。
                                    setPinOffConfirm(true);
                                }
                            },
                            t.Message(new("App", "WebShareRequirePin"))),
                        pin is null
                            ? null
                            : VStack(4,
                                TextBlock(t.Message(new("App", "WebSharePinHint"), ("pin", pin)))
                                    .Foreground(Theme.SystemCaution),
                                // 存量迁移提醒（口令启用即常显）：链接含访问令牌，
                                // 旧明文链接不再直接可用（访客需输口令或用新链接）。
                                Caption(t.Message(new("App", "WebSharePinLinkNotice")))
                                    .Foreground(Theme.SecondaryText)
                                    .TextWrapping(Microsoft.UI.Xaml.TextWrapping.WrapWholeWords)),
                        Component<WebSharePinDialog, WebSharePinDialogProps>(new(
                            pinDialogOpen, applyPin, closePinDialog)),
                        Component<WebSharePinOffDialog, WebSharePinOffDialogProps>(new(
                            pinOffConfirm, clearPin, () => setPinOffConfirm(false))),
                        Component<WebShareQrDialog, WebShareQrDialogProps>(new(
                            qrUrl, closeQrDialog)),
                        Component<WebShareZoomDialog, WebShareZoomDialogProps>(new(
                            zoomUrl, pin, closeZoomDialog)))
                    .Padding(AppLayout.PagePadding))
            .HorizontalContentAlignment(HorizontalAlignment.Stretch)
            .AutomationName(t.Message(new(
                "App",
                Props.Mode == WebShareMode.Send ? "WebShareTitle" : "WebReceiveTitle")))
            .Landmark(AutomationLandmarkType.Main);

        void ShowQr(string url)
        {
            setQrUrl(url);
        }

        void ShareLink(string url)
        {
            try
            {
                var nativeWindow = window?.NativeWindow
                                   ?? throw new InvalidOperationException(
                                       t.Message(new("App", "WindowUnavailable")));
                (shareSource.Current ??= new WindowsShareSource(
                    nativeWindow,
                    t.Message(new("App", "WebShareNoLinkAvailable")))).ShareLink(
                    url,
                    t.Message(new("App", Props.Mode == WebShareMode.Receive
                        ? "WebReceiveTitle"
                        : "WebShareTitle")));
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not open the Windows share sheet for a web link", exception);
            }
        }

        async Task CopyWithFeedbackAsync(string url)
        {
            if (!await ClipboardTextService.TryCopyAsync(url, "web share link").ConfigureAwait(true)
                || !alive.Current)
                return;

            var version = ++nextCopyFeedbackVersion.Current;
            updateCopyFeedbackVersions(current => current.SetItem(url, version));
        }
    }

    private static Element RequestCard(IntlAccessor t, WebShareRequest request, LocalSendNode? node) =>
        Border(
                Grid(
                    columns: [GridSize.Star(), GridSize.Auto],
                    rows: [GridSize.Auto],
                    VStack(4,
                            TextBlock(request.DeviceInfo)
                                .Foreground(request.Pending ? Theme.SystemCaution : Theme.PrimaryText),
                            Caption(request.Ip).Foreground(Theme.SecondaryText))
                        .Grid(column: 0),
                    (request.Pending
                        ? (Element)HStack(4,
                            Button(Icon(FontIcon(AppIcons.Cancel)).AccessibilityHidden(),
                                    () => node?.DeclineWebShareRequest(request.SessionId))
                                .SubtleButton()
                                .AutomationName(t.Message(new("App", "Decline")))
                                .MinWidth(40)
                                .MinHeight(40),
                            Button(Icon(FontIcon(AppIcons.Accept)).AccessibilityHidden(),
                                    () => node?.AcceptWebShareRequest(request.SessionId))
                                .SubtleButton()
                                .AutomationName(t.Message(new("App", "Accept")))
                                .MinWidth(40)
                                .MinHeight(40))
                        : Caption(t.Message(new("App", "WebShareAccepted")))
                            .Foreground(Theme.SecondaryText)
                            .VAlign(VerticalAlignment.Center))
                    .Grid(column: 1)))
            .Padding(12)
            .CornerRadius(8)
            .Background(Theme.CardBackground)
            .WithBorder(Theme.CardStroke);
}
