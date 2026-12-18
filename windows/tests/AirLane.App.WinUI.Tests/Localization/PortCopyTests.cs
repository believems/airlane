using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 端口域 resw 文案契约（六语言）：PortInUseHint 参数化注入新默认且不再含
/// 旧默认口字面；SettingsPortDescription 重写为 TCP-only＋组播常量口表述；
/// 状态行实际口两键（含备选区分）与启动失败处置指引键六目录齐备。
/// </summary>
[TestClass]
[TestCategory("Localization")]
public sealed class PortCopyTests
{
    private static readonly string[] Locales = ["en-US", "zh-CN", "ja-JP", "ko-KR", "fr-FR", "es-ES"];

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void PortInUseHintIsParameterizedAroundTheNewDefault(string locale)
    {
        var intl = Access(locale);
        var message = intl.Message(new("App", "PortInUseHint"), ("port", LocalSendOptions.DefaultPort));
        Assert.IsTrue(message.Contains(LocalSendOptions.DefaultPort.ToString()), $"[{locale}] 参数化注入新默认口。");
        Assert.IsFalse(message.Contains("53317"), $"[{locale}] 旧默认口字面不再作为默认表述出现。");
    }

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void SettingsPortDescriptionStatesTcpOnlySemantics(string locale)
    {
        var message = Access(locale).Message(new("App", "SettingsPortDescription"));
        Assert.IsFalse(string.IsNullOrWhiteSpace(message), $"[{locale}] TCP-only 重写文案齐备。");
        Assert.IsTrue(message.Contains("53317"), $"[{locale}] 组播恒定口作为常量事实陈述保留。");
    }

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void RunningPortStatusKeysExistAndFormatTheActualPort(string locale)
    {
        var intl = Access(locale);
        var running = intl.Message(new("App", "SettingsServerRunningPort"), ("port", 53319));
        Assert.IsTrue(running.Contains("53319"), $"[{locale}] 实际口展示键参数化。");
        var alternate = intl.Message(new("App", "SettingsServerRunningPortAlternate"), ("port", 53319));
        Assert.IsTrue(alternate.Contains("53319"), $"[{locale}] 备选区分键参数化。");
        Assert.AreNotEqual(running, alternate, $"[{locale}] 备选态与常态文案可区分。");
    }

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void NetworkStartFailedGuidanceExistsInEveryLocale(string locale)
    {
        var message = Access(locale).Message(new("App", "NetworkStartFailedGuidance"));
        Assert.IsFalse(string.IsNullOrWhiteSpace(message), $"[{locale}] 启动失败处置指引键齐备。");
    }

    private static IntlAccessor Access(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());
}
