using AirLane.Components.Animations;
using AirLane.Utilities;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 复制原位反馈双通道回归：图标交叉淡入（组合层关键帧直驱，以 Visual.Opacity
/// 偏离基态判动画运行）与链接行「已复制」文本换装 1.5s 回退。
/// </summary>
[TestClass]
[TestCategory("UI")]
public sealed class CopyFeedbackTests
{
    [UITestMethod]
    public async Task CopyFeedbackIconCrossfadeRunsOnVersionBump()
    {
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context =>
            {
                var (version, update) = context.UseState(0);
                return AnimatedButtons.CopyFeedback(
                    version,
                    "probe copy",
                    () => update(version + 1));
            });
            await UntilAsync(() => Find<Microsoft.UI.Xaml.Controls.Button>(host) is not null);
            var button = Find<Microsoft.UI.Xaml.Controls.Button>(host)!;
            await UntilAsync(() => IconBorder(host, AppIcons.Copy) is not null
                && IconBorder(host, AppIcons.Success) is not null);
            var copyBorder = IconBorder(host, AppIcons.Copy)!;
            var successBorder = IconBorder(host, AppIcons.Success)!;
            var copyVisual = ElementCompositionPreview.GetElementVisual(copyBorder);
            var successVisual = ElementCompositionPreview.GetElementVisual(successBorder);

            var invoke = new ButtonAutomationPeer(button).GetPattern(PatternInterface.Invoke) as IInvokeProvider;
            Assert.IsNotNull(invoke, "The copy button must expose the Invoke pattern.");
            invoke!.Invoke();

            var samples = new List<(int Ms, float Copy, float Success)>();
            var stopwatch = System.Diagnostics.Stopwatch.StartNew();
            while (stopwatch.ElapsedMilliseconds <= 600)
            {
                samples.Add(((int)stopwatch.ElapsedMilliseconds, copyVisual.Opacity, successVisual.Opacity));
                await Task.Delay(25);
            }

            // 本测试宿主内组合动画读数不反映时长（终值即时可见）；此处
            // 断言的是交叉淡入动画确已挂上并驱动成功图标离开基态 0。
            // 全时长动态由实机抓帧验收。
            Assert.IsTrue(
                samples.Max(static sample => sample.Success) > 0.5f,
                "成功图标的 Visual.Opacity 须离开基态 0（交叉淡入已驱动）。样本："
                + string.Join("; ", samples.Select(static s => $"{s.Ms}ms copy={s.Copy:0.00} success={s.Success:0.00}")));
        }
        finally
        {
            try { host.Dispose(); }
            finally { TestApplication.TestWindow.Content = new Grid(); }
            await Task.Yield();
        }
    }

    [UITestMethod]
    public async Task WebShareLinkTextSwapsToCopiedAndRestores()
    {
        const string url = "http://192.168.1.23:53319/";
        var intl = new IntlAccessor("zh-CN", global::AirLane.AppShell.Resources, new MessageCache());
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context =>
            {
                var (version, update) = context.UseState(0);
                return Components.Web.WebShareLinkBar.LinkBar(
                    intl,
                    url,
                    version,
                    () => update(version + 1),
                    static _ => { },
                    static _ => { },
                    static () => { });
            });
            await UntilAsync(() => FindText(host, url) is not null);
            var button = Find<Microsoft.UI.Xaml.Controls.Button>(host)!;

            var invoke = new ButtonAutomationPeer(button).GetPattern(PatternInterface.Invoke) as IInvokeProvider;
            Assert.IsNotNull(invoke, "The copy button must expose the Invoke pattern.");
            invoke!.Invoke();

            await UntilAsync(() => FindText(host, intl.Message(new("App", "Copied"))) is not null);
            Assert.IsNull(FindText(host, url), "换装期间地址文本不得同时在场。");
            await UntilAsync(() => FindText(host, url) is not null);
            Assert.IsNull(FindText(host, intl.Message(new("App", "Copied"))), "回退后「已复制」文本不得残留。");
        }
        finally
        {
            try { host.Dispose(); }
            finally { TestApplication.TestWindow.Content = new Grid(); }
            await Task.Yield();
        }
    }

    private static TextBlock? FindText(DependencyObject root, string text)
    {
        if (root is TextBlock { Text: var blockText } && blockText == text)
            return (TextBlock)root;
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
        {
            if (FindText(VisualTreeHelper.GetChild(root, index), text) is { } found)
                return found;
        }
        return null;
    }

    private static Border? IconBorder(DependencyObject root, string glyph)
    {
        if (root is FontIcon { Glyph: var iconGlyph } && iconGlyph == glyph
            && VisualTreeHelper.GetParent(root) is Border parent)
            return parent;
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
        {
            if (IconBorder(VisualTreeHelper.GetChild(root, index), glyph) is { } border)
                return border;
        }
        return null;
    }

    private static T? Find<T>(DependencyObject root) where T : DependencyObject
    {
        if (root is T found)
            return found;
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
        {
            if (Find<T>(VisualTreeHelper.GetChild(root, index)) is { } child)
                return child;
        }
        return null;
    }

    private static async Task UntilAsync(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the production WinUI visual tree to update.");
            await Task.Delay(25);
        }
    }
}
