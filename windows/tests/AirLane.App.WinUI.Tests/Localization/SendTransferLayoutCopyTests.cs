using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 发送页传输布局域 resw 文案契约（六语言）：设备空态刷新引导
/// （DevicesEmptyHint）与传输记录卡标题（TransfersTitle，取代语义不符的
/// 「进行中的传输」）两枚键全部语言目录齐备且非空；zh-CN 与 en-US 文案
/// 精确对齐锁定契约，其余四语语义对齐仅验非空；每枚键六语两两互异。
/// </summary>
[TestClass]
[TestCategory("Localization")]
public sealed class SendTransferLayoutCopyTests
{
    private static readonly string[] Locales = ["en-US", "zh-CN", "ja-JP", "ko-KR", "fr-FR", "es-ES"];

    private static readonly string[] Keys = ["DevicesEmptyHint", "TransfersTitle"];

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void BothKeysAreNonEmptyInEveryLocale(string locale)
    {
        var intl = Access(locale);
        foreach (var key in Keys)
        {
            var message = intl.Message(new("App", key));
            Assert.IsFalse(string.IsNullOrWhiteSpace(message) || message.StartsWith("[??", StringComparison.Ordinal), $"[{locale}] 键 {key} 文案齐备且非空，缺键占位形态视同缺失。");
        }
    }

    [TestMethod]
    public void BothKeysDifferAcrossAllSixLocales()
    {
        foreach (var key in Keys)
        {
            var values = Locales.Select(locale => Access(locale).Message(new("App", key))).ToArray();
            Assert.AreEqual(Locales.Length, values.Distinct().Count(), $"{key} 六语文案两两互异，杜绝某语种漏翻回退到占位或重复值。");
        }
    }

    [TestMethod]
    public void ChineseCopyMatchesTheLockedContractExactly()
    {
        var intl = Access("zh-CN");
        Assert.AreEqual("未发现附近设备，点刷新重试", intl.Message(new("App", "DevicesEmptyHint")), "设备空态刷新引导精确对齐。");
        Assert.AreEqual("传输记录", intl.Message(new("App", "TransfersTitle")), "传输记录卡标题精确对齐。");
    }

    [TestMethod]
    public void EnglishCopyMatchesTheLockedContractExactly()
    {
        var intl = Access("en-US");
        Assert.AreEqual("No nearby devices found. Select Refresh to try again.", intl.Message(new("App", "DevicesEmptyHint")), "Device empty-state refresh hint matches.");
        Assert.AreEqual("Transfers", intl.Message(new("App", "TransfersTitle")), "Transfers card title matches.");
    }

    private static IntlAccessor Access(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());
}