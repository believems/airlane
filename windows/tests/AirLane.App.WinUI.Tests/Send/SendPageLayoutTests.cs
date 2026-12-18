using System.Net;
using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using AirLane.Components.Transfers;
using AirLane.Hooks.LocalSendNode;
using AirLane.Pages.Send;
using AirLane.Services.Devices;
using AirLane.Services.Platform;
using AirLane.Services.Transfers;
using AirLane.Utilities;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 发送页传输布局缺陷的 UI 级断言锚（311px 窄列复现 Boss 目视反馈）：
/// 设备卡标题独占整行不逐字竖排、工具行按钮保槽宽换行不裁切、设备空态
/// 引导行渲染在卡内不被底缘裁切、传输完成态成功色对勾无满格蓝条、进行中
/// 进度条带可见轨道、传输卡高随内容不拉伸致死白、左列空态字阶与左内边距
/// 对齐卡标题、截断文件名带 Tooltip。托盘浮层锚定纯函数另见
/// TrayFlyoutPlacementTests（原生图标矩形探测依赖真实 shell，不在此覆盖）。
/// </summary>
[TestClass]
[TestCategory("UI")]
public sealed class SendPageLayoutTests
{
    private const string DevicesEmptyHint = "No nearby devices found. Select Refresh to try again.";
    private const string MultipleReceiversToggleName = "Send to multiple devices";

    [UITestMethod]
    public async Task NarrowColumnTitleOwnsFullRowWithoutVerticalStacking()
    {
        var host = MountSized(311, 640, () => Component<SendDevicesCard, SendDevicesCardProps>(
            DevicesProps(wide: false, [Device("Alpha", 'A', 1), Device("Beta", 'B', 2)])));
        try
        {
            await UntilAsync(() => Descendants<TextBlock>(host).Any(text => text.Text == "Nearby devices"));
            var title = Descendants<TextBlock>(host).Single(text => text.Text == "Nearby devices");
            var refresh = Descendants<Button>(host).Single(button => Name(button) == "Refresh nearby devices");
            await UntilAsync(() => title.ActualWidth > 0 && refresh.ActualWidth > 0);
            // 独占一行＝标题行整体落在工具行之上（不再共排竞争宽度）。
            var titleBottom = title.TransformToVisual(host)
                .TransformPoint(new Windows.Foundation.Point(0, title.ActualHeight)).Y;
            var toolbarTop = refresh.TransformToVisual(host)
                .TransformPoint(new Windows.Foundation.Point(0, 0)).Y;
            Assert.IsTrue(titleBottom <= toolbarTop + 1, $"标题独占一行（标题底 {titleBottom} / 工具行顶 {toolbarTop}）。");
            Assert.IsTrue(title.ActualHeight <= 45, $"标题不逐字竖排（实测高 {title.ActualHeight}）。");
            Assert.IsTrue(title.ActualWidth >= 80, $"标题不被挤成残影（实测宽 {title.ActualWidth}）。");
        }
        finally
        {
            await TeardownAsync(host);
        }
    }

    [UITestMethod]
    public async Task NarrowColumnToolbarKeepsButtonSlotsAndWrapsInsteadOfClipping()
    {
        var host = MountSized(311, 640, () => Component<SendDevicesCard, SendDevicesCardProps>(
            DevicesProps(wide: false, [Device("Alpha", 'A', 1), Device("Beta", 'B', 2)])));
        try
        {
            string[] names =
            [
                "Refresh nearby devices", "Send to address", "Favorites",
                "Share via link", "Send to all devices",
            ];
            await UntilAsync(() => names.All(name => Descendants<Button>(host).Any(button => Name(button) == name))
                && Descendants<ToggleButton>(host).Any(toggle => Name(toggle) == MultipleReceiversToggleName));
            var slots = names.Select(name => Descendants<Button>(host).Single(button => Name(button) == name))
                .Cast<FrameworkElement>()
                .ToList();
            // 多收件人开关按 AutomationName 圈定：ToggleButton 类型在视觉树中
            // 的实例不止此一处来源（模板/控件演进），类型裸匹配会绑错槽位；
            // 唯一性用计数断言显式表达（Any 存在性＋计数，失败信息可读）。
            var multipleReceiversToggleSlots = Descendants<ToggleButton>(host)
                .Where(toggle => Name(toggle) == MultipleReceiversToggleName)
                .ToList();
            Assert.AreEqual(1, multipleReceiversToggleSlots.Count,
                $"多收件人开关按 AutomationName 唯一命中（实测 {multipleReceiversToggleSlots.Count}）。");
            slots.Add(multipleReceiversToggleSlots[0]);
            await UntilAsync(() => slots.All(slot => slot.ActualWidth > 0));
            foreach (var slot in slots)
                Assert.IsTrue(slot.ActualWidth >= 43.5, $"{Name(slot)} 槽宽不被裁切（实测 {slot.ActualWidth}）。");
            var tops = slots
                .Select(slot => slot.TransformToVisual(host).TransformPoint(new Windows.Foundation.Point(0, 0)).Y)
                .ToArray();
            Assert.IsTrue(tops.Max() - tops.Min() > 20, "窄列工具行换行收溢流（而非压缩裁切）。");
        }
        finally
        {
            await TeardownAsync(host);
        }
    }

    [UITestMethod]
    public async Task EmptyDeviceStateRendersHintWithinCardBounds()
    {
        var host = MountSized(311, 520, () => Component<SendDevicesCard, SendDevicesCardProps>(
            DevicesProps(wide: true, [])));
        try
        {
            await UntilAsync(() => Descendants<TextBlock>(host).Any(text => text.Text == DevicesEmptyHint));
            var hint = Descendants<TextBlock>(host).Single(text => text.Text == DevicesEmptyHint);
            await UntilAsync(() => hint.ActualHeight > 0);
            var bottom = hint.TransformToVisual(host)
                .TransformPoint(new Windows.Foundation.Point(0, hint.ActualHeight)).Y;
            Assert.IsTrue(bottom <= host.ActualHeight + 1, $"空态引导行底缘在卡内（实测 {bottom} / 卡高 {host.ActualHeight}）。");
            Assert.IsTrue(
                Descendants<TextBlock>(host).Any(text => text.Text == "Make sure both devices are connected to the same local network"),
                "同网段提示保留。");
        }
        finally
        {
            await TeardownAsync(host);
        }
    }

    [UITestMethod]
    public async Task CompletedTransferRowShowsSuccessGlyphAndNoProgressBar()
    {
        var host = MountSized(400, 300, () => Component<OutgoingTransfersCard, OutgoingTransfersCardProps>(
            new((OutgoingTransferRow[])[Row(TransferState.Completed, 100)])));
        try
        {
            await UntilAsync(() => Descendants<TextBlock>(host).Any(text => text.Text == "Transfer complete"));
            Assert.IsFalse(Descendants<ProgressBar>(host).Any(), "完成态不再呈现满格蓝条。");
            var glyph = Descendants<TextBlock>(host).Single(text => text.Text == AppIcons.Success);
            var caption = Descendants<TextBlock>(host).Single(text => text.Text == "Transfer complete");
            var glyphBrush = (SolidColorBrush)glyph.Foreground;
            var captionBrush = (SolidColorBrush)caption.Foreground;
            Assert.AreEqual(glyphBrush.Color, captionBrush.Color, "对勾与完成文案同成功色。");
            AssertMatchesToken(glyphBrush, Theme.SystemSuccess, "成功色取 SystemFillColorSuccess 令牌。");
        }
        finally
        {
            await TeardownAsync(host);
        }
    }

    [UITestMethod]
    public async Task InProgressTransferRowProgressBarHasVisibleTrack()
    {
        var host = MountSized(400, 300, () => Component<OutgoingTransfersCard, OutgoingTransfersCardProps>(
            new((OutgoingTransferRow[])[Row(TransferState.Transferring, 40)])));
        try
        {
            await UntilAsync(() => Descendants<ProgressBar>(host).Any());
            var bar = Descendants<ProgressBar>(host).Single();
            AssertMatchesToken((SolidColorBrush)bar.Background, Theme.ControlFillTertiary, "进度条轨道取 ControlFillTertiary 令牌（可见轨道）。");
        }
        finally
        {
            await TeardownAsync(host);
        }
    }

    [UITestMethod]
    public async Task TransfersCardHeightFollowsContentInsteadOfStretching()
    {
        // 复现生产嵌套：AnimatedReflowPanel 的 Border 槽位撑满列高，卡体
        // 在槽位内按自身对齐落位（卡高随内容＝VAlign Top）。
        var host = MountSized(400, 600, () => Border(Component<OutgoingTransfersCard, OutgoingTransfersCardProps>(
            new((OutgoingTransferRow[])[Row(TransferState.Completed, 100), Row(TransferState.Transferring, 40)]))));
        try
        {
            await UntilAsync(() => Descendants<TextBlock>(host).Any(text => text.Text == "Transfer complete"));
            var card = Descendants<Border>(host).First(border => border.Background is not null);
            await UntilAsync(() => card.ActualHeight > 0);
            Assert.IsTrue(card.ActualHeight < 400, $"卡高随内容（实测 {card.ActualHeight}，宿主 600）。");
            Assert.IsTrue(card.ActualHeight > 80, "卡高含标题与两行内容。");
        }
        finally
        {
            await TeardownAsync(host);
        }
    }

    [UITestMethod]
    public async Task EmptySelectionBodyUsesSecondaryTypeAndAlignsLeftWithHeader()
    {
        var props = new SendItemsCardProps(
            Items: (SelectedSendItem[])[],
            UpdateItems: _ => { },
            PickerMessage: "Nothing selected",
            SetPickerMessage: _ => { },
            IsWideLayout: false,
            ExpandDragDropToEntireApp: false,
            FilePreviewEnabled: false,
            PreviewProvider: FilePreviewProvider.QuickLook,
            PreviewExecutablePath: "",
            HasNativeWindow: false,
            ShareItemAsync: _ => Task.CompletedTask,
            RenameItem: _ => { },
            AddDroppedItemsAsync: _ => Task.CompletedTask);
        var host = MountSized(311, 640, () => Component<SendItemsCard, SendItemsCardProps>(props));
        try
        {
            const string dropText = "Drop files or folders here";
            await UntilAsync(() => Descendants<TextBlock>(host).Any(text => text.Text == dropText));
            var body = Descendants<TextBlock>(host).Single(text => text.Text == dropText);
            var header = Descendants<TextBlock>(host).Single(text => text.Text == "Nothing selected");
            await UntilAsync(() => body.ActualWidth > 0 && header.ActualWidth > 0);
            Assert.IsTrue(body.FontSize <= 14, $"空态正文不压过卡标题字阶（实测 {body.FontSize}）。");
            var bodyLeft = body.TransformToVisual(host).TransformPoint(new Windows.Foundation.Point(0, 0)).X;
            var headerLeft = header.TransformToVisual(host).TransformPoint(new Windows.Foundation.Point(0, 0)).X;
            Assert.AreEqual(headerLeft, bodyLeft, 1.0, "空态正文与卡标题左内边距对齐。");
            AssertMatchesToken((SolidColorBrush)body.Foreground, Theme.SecondaryText, "空态正文次要灰。");
        }
        finally
        {
            await TeardownAsync(host);
        }
    }

    [UITestMethod]
    public async Task TruncatedTransferFileNameCarriesTooltip()
    {
        var row = new OutgoingTransferRow(
            Guid.NewGuid(), "Mac", "a-very-long-file-name-that-truncates.png",
            TransferState.Transferring, 10, 100, IsQueued: false, Cancel: () => { });
        var host = MountSized(300, 300, () => Component<OutgoingTransfersCard, OutgoingTransfersCardProps>(
            new((OutgoingTransferRow[])[row])));
        try
        {
            await UntilAsync(() => Descendants<TextBlock>(host).Any(text => text.Text == row.ContentSummary));
            var summary = Descendants<TextBlock>(host).Single(text => text.Text == row.ContentSummary);
            Assert.AreEqual(row.ContentSummary, ToolTipService.GetToolTip(summary), "文件名截断行带 Tooltip 全文。");
        }
        finally
        {
            await TeardownAsync(host);
        }
    }

    private static void AssertMatchesToken(SolidColorBrush brush, ThemeRef token, string message)
    {
        var light = (SolidColorBrush)ThemeRef.Resolve(token.ResourceKey, isDark: false)!;
        var dark = (SolidColorBrush)ThemeRef.Resolve(token.ResourceKey, isDark: true)!;
        Assert.IsTrue(brush.Color == light.Color || brush.Color == dark.Color, message);
    }

    private static SendDevicesCardProps DevicesProps(bool wide, LocalSendDevice[] devices) => new(
        AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Running, Devices = devices },
        new Dictionary<string, FavoriteDevice>(), wide,
        IsSending: false, IsResolvingAddress: false, IsAddressDialogOpen: false, IsFavoritesDialogOpen: false,
        KeepItemsForMultipleReceivers: false,
        SetKeepItemsForMultipleReceivers: _ => { },
        SearchingAnimation: Empty(),
        RefreshAsync: () => Task.CompletedTask,
        OpenAddress: () => { },
        OpenFavorites: () => { },
        OpenWebShare: () => { },
        OpenBroadcast: () => { },
        SelectDevice: (_, _) => { },
        OpenDetails: _ => { },
        ChangeFavorite: (_, _) => { },
        VerifyDevice: _ => { });

    private static OutgoingTransferRow Row(TransferState state, long bytes) => new(
        Guid.NewGuid(), "Mac", "clipboard.png", state, bytes, 100, IsQueued: false, Cancel: () => { });

    private static LocalSendDevice Device(string alias, char fingerprint, byte lastOctet) => new(
        alias, "2.1", "Synthetic model", LocalSendDeviceType.Desktop, new string(fingerprint, 64), false,
        (DeviceEndpoint[])[new(IPAddress.Parse($"192.0.2.{lastOctet}"), 53317, LocalSendProtocol.Https)], DateTimeOffset.UtcNow);

    private static ReactorHostControl MountSized(double width, double height, Func<Element> root)
    {
        var host = new ReactorHostControl
        {
            Width = width,
            Height = height,
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Top,
        };
        TestApplication.TestWindow.Content = host;
        host.Mount(context => LocaleProvider(
            "en-US", root(), global::AirLane.AppShell.Resources, defaultLocale: "en-US"));
        return host;
    }

    private static async Task TeardownAsync(ReactorHostControl host)
    {
        try { host.Dispose(); }
        finally { TestApplication.TestWindow.Content = new Grid(); }
        await Task.Yield();
    }

    private static string Name(DependencyObject element) => AutomationProperties.GetName(element);

    private static IEnumerable<T> Descendants<T>(DependencyObject root) where T : DependencyObject
    {
        if (root is T found) yield return found;
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
            foreach (var child in Descendants<T>(VisualTreeHelper.GetChild(root, index))) yield return child;
    }

    private static async Task UntilAsync(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline) Assert.Fail("Timed out waiting for the send page layout under test.");
            await Task.Delay(25);
        }
    }
}