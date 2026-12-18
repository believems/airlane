using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using AirLane.Components.Shell;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// TransientInfoBarStack 的回归锚（历史缺陷：drop 反馈条挂载炸整树
/// render）。缺陷机理：reduce-motion 分支把 TimeSpan.Zero 喂给
/// LayoutAnimation——合成 KeyFrameAnimation 时长须 >= 1ms，Zero 在挂载
/// 期抛 ArgumentException → Reactor 错误恢复整树重挂 → 刚经 WM_DROPFILES
/// 入列表的拖拽项被清（真 App 合成 HDROP 实测复现）。根修双保险：
/// ①时长钳（AnimationDuration.ClampMinimum/Instant，挂点全量）；
/// ②系统 ClientAreaAnimation 关闭（SPI_GETCLIENTAREAANIMATION，与
/// UISettings.AnimationsEnabled 可分叉）按 reduce-motion 同口径不挂
/// 布局动画。本机（ClientAreaAnimation 关＋AnimationsEnabled 关）跑
/// 抑制分支（无动画）；动画全开的机器走 240ms 布局动画分支（合法时长
/// 正向路径）；进入/退出 transition 生命周期两分支同覆盖。
/// </summary>
[TestClass]
[TestCategory("UI")]
public sealed class TransientInfoBarStackTests
{
    [UITestMethod]
    public async Task MessagesMountAndStackGrowsWithoutRenderFailure()
    {
        var host = new ReactorHostControl() { Width = 480, Height = 400 };
        TestApplication.TestWindow.Content = host;
        var first = Message("first");
        var second = Message("second");
        Action<TransientInfoBarMessage[]>? replace = null;
        host.Mount(context =>
        {
            var initial = context.UseMemo(() => new[] { first }, first);
            var (current, setCurrent) = context.UseState(initial);
            replace = setCurrent;
            return Component<TransientInfoBarStack, TransientInfoBarStackProps>(
                new(current, _ => { }, _ => { }));
        });

        try
        {
            // 文本与条目挂载可能差一帧（Debug 慢布局实测抖动）——并入轮询。
            await UntilAsync(() => Bars(host).Count == 1 && Texts(host).Contains("first"), "first-mount");

            // 增条：持久条目同 key 更新（位移＝布局动画对持久元素的应用
            // 点）＋新 keyed 子元素挂载（历史缺陷的抛错处）。
            replace!([first, second]);
            await UntilAsync(() => Bars(host).Count == 2 && Texts(host).Contains("second"), "second-mount");
        }
        finally
        {
            host.Dispose();
            TestApplication.TestWindow.Content = new Grid();
        }
    }

    /// <summary>
    /// 短命消息全生命周期（进入＋退出 transition 的属性变化路径）：挂载
    /// （初始 Opacity 0/Translation -72）→ MarkEntered 翻转（进入
    /// transition 的属性变化——reduce-motion 档走 1ms Instant）→ 到期
    /// dismiss（退出 transition）→ Remove 摘除。任一 render 抛错（零时长
    /// 族）都会打断链条（条目不出现/不翻转/不消失）＝回归锚。
    /// </summary>
    [UITestMethod]
    public async Task ShortLivedMessageRunsEnterAndExitTransitionsWithoutRenderFailure()
    {
        var host = new ReactorHostControl() { Width = 480, Height = 400 };
        TestApplication.TestWindow.Content = host;
        // 融丝 2.5s：退出路径仍全覆盖（dismiss→transition→Remove），但不
        // 短于测试宿主的冷挂载延迟（600ms 实测会在条目进入可视树前先
        // 到期摘除——条目从未可见≠生命周期回归失败，是时限口径错）。
        var fleeting = Message("fleeting", remainingMilliseconds: 2_500);
        host.Mount(context =>
        {
            var initial = context.UseMemo(() => new[] { fleeting }, fleeting);
            var (current, setCurrent) = context.UseState(initial);
            return Component<TransientInfoBarStack, TransientInfoBarStackProps>(
                new(
                    current,
                    id => setCurrent(current.Select(message =>
                        message.Id == id ? message with { HasEntered = true } : message).ToArray()),
                    id => setCurrent(current.Where(message => message.Id != id).ToArray())));
        });

        try
        {
            await UntilAsync(() => Bars(host).Count == 1, "mount");

            // 进入翻转：HasEntered=true 的 render 把 Translation 归零、
            // Opacity 拉满（隐式 transition 的属性变化触发点）。
            await UntilAsync(() => Bars(host) is { Count: 1 } bars
                && bars[0].Translation.Y == 0
                && bars[0].Opacity == 1, "enter-flip");

            // 到期 dismiss＋Remove：条目经退出 transition 路径摘除。
            await UntilAsync(() => Bars(host).Count == 0, "dismiss-remove");
        }
        finally
        {
            host.Dispose();
            TestApplication.TestWindow.Content = new Grid();
        }
    }

    private static TransientInfoBarMessage Message(
        string text,
        int remainingMilliseconds = 60_000) =>
        new(Guid.NewGuid(), "title", text, InfoBarSeverity.Success, Environment.TickCount64 + remainingMilliseconds);

    private static IReadOnlyList<InfoBar> Bars(DependencyObject root) => Descendants<InfoBar>(root).ToList();

    private static IReadOnlyList<string> Texts(DependencyObject root) =>
        Descendants<TextBlock>(root).Select(static block => block.Text).ToList();

    private static IEnumerable<T> Descendants<T>(DependencyObject root) where T : DependencyObject
    {
        if (root is T match) yield return match;
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
            foreach (var child in Descendants<T>(VisualTreeHelper.GetChild(root, index)))
                yield return child;
    }

    private static async Task UntilAsync(Func<bool> condition, string step = "mount")
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail($"Timed out waiting for the transient InfoBar stack (step: {step}).");
            await Task.Delay(25);
        }
    }
}
