using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// UAC 关闭环境拖拽通道差异的引导文案契约（六语言）：DragDropUacOffGuidance
/// 六目录齐备且非空、六语互异（防漏翻拷贝）；zh-CN 语义锚含「UAC」「拖拽」
/// 「原生通道」三个事实要素（WM_DROPFILES 原生兜底已上线，文案不得再称
/// 拖拽不可用）。
/// </summary>
[TestClass]
[TestCategory("Localization")]
public sealed class DragDropUacOffCopyTests
{
    private static readonly string[] Locales = ["en-US", "zh-CN", "ja-JP", "ko-KR", "fr-FR", "es-ES"];

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void GuidanceExistsInEveryLocale(string locale)
    {
        var message = Access(locale).Message(new("App", "DragDropUacOffGuidance"));
        Assert.IsFalse(string.IsNullOrWhiteSpace(message), $"[{locale}] UAC-off 拖拽引导键齐备非空。");
    }

    [TestMethod]
    public void GuidanceIsDistinctAcrossLocales()
    {
        var messages = Locales
            .Select(locale => Access(locale).Message(new("App", "DragDropUacOffGuidance")))
            .ToArray();
        Assert.AreEqual(Locales.Length, messages.Distinct(StringComparer.Ordinal).Count(), "六语互异：不得出现漏翻拷贝。");
    }

    [TestMethod]
    public void ChineseGuidanceStatesTheNativeChannelAndItsLimit()
    {
        var message = Access("zh-CN").Message(new("App", "DragDropUacOffGuidance"));
        Assert.IsTrue(message.Contains("UAC", StringComparison.Ordinal), "引导必须点名 UAC 关闭成因。");
        Assert.IsTrue(message.Contains("拖拽", StringComparison.Ordinal), "引导必须点名拖拽通道。");
        Assert.IsTrue(message.Contains("原生通道", StringComparison.Ordinal), "引导必须点名原生兜底通道。");
        Assert.IsFalse(message.Contains("不可用", StringComparison.Ordinal), "原生兜底已上线，不得再称拖拽不可用。");
    }

    private static IntlAccessor Access(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());
}
