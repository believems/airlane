using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml.Controls;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Controls.SettingsCardElement;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 记忆面板清除-only 行卡视觉契约（孤儿 dim 边界）：孤儿行 dim（0.36）
/// 仅作用信息区文字（别名＋短缀＋offline），清除按钮保持正常观感可点
/// （Opacity=1 且可用）；在线行信息区不 dim（纯字符串形态，与信任列表行
/// 同构）。孤儿行信息区传 TextBlock 与字符串呈现的字面属性（字号/字族/
/// 字重/前景）一致——dim 实现不引入视觉漂移。行模型不承载 PIN 值（无值
/// 回显的行卡面）。
/// </summary>
[TestClass]
[TestCategory("UI")]
public sealed class RememberedPinRowCardTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [UITestMethod]
    public async Task OrphanRowDimsOnlyTheInfoTextAndKeepsTheClearActionClickable()
    {
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context => LocaleProvider(
                "en-US",
                AirLane.Pages.Settings.RememberedPinRowCard.Create(
                    English,
                    new AirLane.Pages.Settings.RememberedPinRow(
                        "FP-ORPHAN-TEST", "Orphan peer", "FP-ORPHAN-TE", IsOffline: true, NeedsReenter: false)),
                global::AirLane.AppShell.Resources,
                defaultLocale: "en-US"));
            await UntilAsync(() => HeaderText(host, "Orphan peer") is not null
                && HeaderText(host, "FP-ORPHAN-TE · offline peer") is not null
                && Find<Button>(host) is not null,
                () => "blocks=" + string.Join("|", Descendants<TextBlock>(host).Select(static b => b.Text)));
            var header = HeaderText(host, "Orphan peer")!;
            var description = HeaderText(host, "FP-ORPHAN-TE · offline peer")!;
            var button = Find<Button>(host)!;

            Assert.AreEqual(AirLane.Pages.Settings.RememberedPinRowCard.OrphanDimOpacity, header.Opacity, 0.001,
                "孤儿行的别名文字 dim（0.36）。");
            Assert.IsTrue(description.Text.Contains("offline peer", StringComparison.Ordinal),
                "孤儿行的短缀＋offline 标注在信息区呈现。");
            Assert.AreEqual(AirLane.Pages.Settings.RememberedPinRowCard.OrphanDimOpacity, description.Opacity, 0.001,
                "孤儿行的短缀文字 dim（0.36）。");
            Assert.AreEqual(1, button.Opacity, "清除按钮不随孤儿 dim（正常观感）。");
            Assert.IsTrue(button.IsEnabled, "清除按钮可点。");
        }
        finally
        {
            try { host.Dispose(); }
            finally { TestApplication.TestWindow.Content = new Grid(); }
            await Task.Yield();
        }
    }

    [UITestMethod]
    public async Task OnlineRowKeepsTheInfoTextAtFullOpacity()
    {
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context => LocaleProvider(
                "en-US",
                AirLane.Pages.Settings.RememberedPinRowCard.Create(
                    English,
                    new AirLane.Pages.Settings.RememberedPinRow(
                        "FP-ONLINE-TEST", "Online peer", "FP-ONLINE-TE", IsOffline: false, NeedsReenter: false)),
                global::AirLane.AppShell.Resources,
                defaultLocale: "en-US"));
            await UntilAsync(() => HeaderText(host, "Online peer") is not null);
            var header = HeaderText(host, "Online peer")!;

            Assert.AreEqual(1, header.Opacity, "在线行的别名文字不 dim。");
        }
        finally
        {
            try { host.Dispose(); }
            finally { TestApplication.TestWindow.Content = new Grid(); }
            await Task.Yield();
        }
    }

    /// <summary>
    /// 孤儿行信息区的 TextBlock 呈现与字符串 header 呈现字面属性一致：
    /// dim 实现不引入字体/前景漂移（BodyStrong 与 SettingsCard 字符串模板
    /// 同字面）。
    /// </summary>
    [UITestMethod]
    public async Task OrphanHeaderTextBlockMatchesTheStringHeaderTypography()
    {
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context => LocaleProvider(
                "en-US",
                VStack(8,
                    AirLane.Pages.Settings.RememberedPinRowCard.Create(
                        English,
                        new AirLane.Pages.Settings.RememberedPinRow(
                            "FP-ORPHAN-TYPO", "Typo orphan", "FP-ORPHAN-T", IsOffline: true, NeedsReenter: false)),
                    SettingsCard(
                        header: "Typo string",
                        description: "desc",
                        isClickEnabled: false,
                        isActionIconVisible: false,
                        content: null)),
                global::AirLane.AppShell.Resources,
                defaultLocale: "en-US"));
            await UntilAsync(
                () => HeaderText(host, "Typo orphan") is not null
                    && HeaderText(host, "Typo string") is not null
                    && HeaderText(host, "desc") is not null);
            var elementHeader = HeaderText(host, "Typo orphan")!;
            var stringHeader = HeaderText(host, "Typo string")!;
            var elementDescription = HeaderText(host, "FP-ORPHAN-T · offline peer")!;
            var stringDescription = HeaderText(host, "desc")!;

            Assert.AreEqual(stringHeader.FontSize, elementHeader.FontSize, "header 字号一致（dim 不漂移字号）。");
            Assert.AreEqual(stringHeader.FontFamily?.Source, elementHeader.FontFamily?.Source, "header 字族一致。");
            Assert.AreEqual(stringHeader.FontWeight.Weight, elementHeader.FontWeight.Weight, "header 字重一致。");
            Assert.AreEqual(
                stringHeader.Foreground?.ToString(),
                elementHeader.Foreground?.ToString(),
                "header 前景一致（dim 走 Opacity 不动前景色）。");
            Assert.AreEqual(stringDescription.FontSize, elementDescription.FontSize, "description 字号一致。");
            Assert.AreEqual(stringDescription.FontWeight.Weight, elementDescription.FontWeight.Weight, "description 字重一致。");
        }
        finally
        {
            try { host.Dispose(); }
            finally { TestApplication.TestWindow.Content = new Grid(); }
            await Task.Yield();
        }
    }

    private static TextBlock? HeaderText(ReactorHostControl host, string text)
    {
        foreach (var block in Descendants<TextBlock>(host))
            if (block.Text == text)
                return block;
        return null;
    }

    private static T? Find<T>(Microsoft.UI.Xaml.DependencyObject root)
        where T : Microsoft.UI.Xaml.DependencyObject
    {
        if (root is T found)
            return found;
        for (var index = 0; index < Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChildrenCount(root); index++)
        {
            if (Find<T>(Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(root, index)) is { } child)
                return child;
        }
        return null;
    }

    private static IEnumerable<T> Descendants<T>(Microsoft.UI.Xaml.DependencyObject root)
        where T : Microsoft.UI.Xaml.DependencyObject
    {
        if (root is T found) yield return found;
        for (var index = 0; index < Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChildrenCount(root); index++)
            foreach (var child in Descendants<T>(Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(root, index)))
                yield return child;
    }

    private static async Task UntilAsync(Func<bool> condition, Func<string>? diagnostic = null)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the remembered PIN row card visual tree. " + diagnostic?.Invoke());
            await Task.Delay(25);
        }
    }
}
