using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 语言切换重建语义实测（PIN 弹窗存续看护的侦测依据）：locale 变化经
/// LocaleProvider 触发的是子树重渲染（re-render）而非整树重建（remount）
/// ——子组件 UseRef 的盒子跨语言切换保留，看护闭包持有的 overlay 引用在
/// 切换后仍被新树读写，侦测有效，无需世代计数或卸载收口。props 相等的
/// 子组件在切换时被跳过（不重渲染）——既有「整树重建」表述按此实测收窄
/// 为「props 驱动的局部重渲染」。
/// </summary>
[TestClass]
[TestCategory("UI")]
public sealed class LocaleRebuildSemanticsTests
{
    [UITestMethod]
    public async Task LocaleSwitchRerendersSubtreeAndPreservesHookRefs()
    {
        var distinctBoxes = new List<object>();
        var renderCount = 0;
        var lastCulture = "?";
        var gate = new object();
        void Observe(string culture, object box)
        {
            lock (gate)
            {
                renderCount++;
                lastCulture = culture;
                if (!distinctBoxes.Contains(box))
                    distinctBoxes.Add(box);
            }
        }

        Action<string>? setCulture = null;
        var host = new ReactorHostControl();
        TestApplication.TestWindow.Content = host;
        try
        {
            host.Mount(context =>
            {
                var (culture, replace) = context.UseState("en-US");
                setCulture = replace;
                return LocaleProvider(
                    culture,
                    Component<RefProbe, RefProbeProps>(new(culture, Observe)),
                    global::AirLane.AppShell.Resources,
                    defaultLocale: "en-US");
            });

            await UntilAsync(() => Volatile.Read(ref setCulture) is not null && renderCount >= 1);
            setCulture!("zh-CN");
            await UntilAsync(() => renderCount >= 2 && lastCulture == "zh-CN");

            lock (gate)
            {
                Assert.AreEqual(1, distinctBoxes.Count,
                    "The hook ref box must be preserved across the locale switch (re-render, not remount).");
            }
        }
        finally
        {
            try { host.Dispose(); }
            finally { TestApplication.TestWindow.Content = new Grid(); }
            await Task.Yield();
        }
    }

    private static async Task UntilAsync(Func<bool> condition, TimeSpan? timeout = null)
    {
        var deadline = DateTime.UtcNow.Add(timeout ?? TimeSpan.FromSeconds(10));
        while (!condition())
        {
            Assert.IsTrue(DateTime.UtcNow < deadline, "Timed out waiting for the condition.");
            await Task.Delay(50);
        }
    }

    private sealed record RefProbeProps(string Culture, Action<string, object> Observe);

    private sealed class RefProbe : Component<RefProbeProps>
    {
        public override Element Render() => RenderEachTime(context =>
        {
            var box = context.UseRef<string?>();
            Props.Observe(Props.Culture, box);
            return Caption("ref-probe");
        });
    }
}
