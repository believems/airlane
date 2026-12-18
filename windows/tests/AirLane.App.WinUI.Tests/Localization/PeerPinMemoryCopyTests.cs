using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 对端 PIN 记忆域 resw 文案契约（六语言）：十三枚键（记住勾选/重记替换提示/
/// 管理面列表、空态引导与计数/行内清除/离线孤儿标注/需重记行内标/存储不可用
/// 状态行/批汇总被拒首因/保存值被拒作废引导/自动同步被拒与未配置引导）
/// 全部语言目录齐备且非空；zh-CN 与 en-US 文案精确对齐锁定契约，其余四语
/// 语义对齐仅验非空。
/// </summary>
[TestClass]
[TestCategory("Localization")]
public sealed class PeerPinMemoryCopyTests
{
    private static readonly string[] Locales = ["en-US", "zh-CN", "ja-JP", "ko-KR", "fr-FR", "es-ES"];

    private static readonly string[] Keys =
    [
        "PinRememberDevice",
        "PinReplaceRemembered",
        "SettingsRememberedPins",
        "SettingsRememberedPinsEmpty",
        "SettingsRememberedPinsCount",
        "SettingsRememberedPinClear",
        "RememberedPinOffline",
        "RememberedPinNeedsReenter",
        "SettingsRememberedPinStorageUnavailable",
        "BatchPinRejected",
        "SendPinRejectedGuide",
        "AutoSyncPinRejected",
        "AutoSyncPinNotConfigured",
    ];

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void AllThirteenKeysAreNonEmptyInEveryLocale(string locale)
    {
        var intl = Access(locale);
        foreach (var key in Keys)
        {
            var message = intl.Message(new("App", key));
            Assert.IsFalse(string.IsNullOrWhiteSpace(message) || message.StartsWith("[??", StringComparison.Ordinal), $"[{locale}] 键 {key} 文案齐备且非空，缺键占位形态视同缺失。");
        }
    }

    [TestMethod]
    public void PinRememberDeviceCopyDiffersAcrossAllSixLocales()
    {
        var values = Locales.Select(locale => Access(locale).Message(new("App", "PinRememberDevice"))).ToArray();
        Assert.AreEqual(Locales.Length, values.Distinct().Count(),
            "PinRememberDevice 六语文案两两互异，杜绝某语种漏翻回退到占位或重复值。");
    }

    [TestMethod]
    public void ChineseCopyMatchesTheLockedContractExactly()
    {
        var intl = Access("zh-CN");
        Assert.AreEqual("记住此设备", intl.Message(new("App", "PinRememberDevice")), "记住此设备勾选文案精确对齐。");
        Assert.AreEqual("输入将替换该设备已记住的 PIN", intl.Message(new("App", "PinReplaceRemembered")), "重记替换提示精确对齐。");
        Assert.AreEqual("已记住 PIN 的设备", intl.Message(new("App", "SettingsRememberedPins")), "管理面列表标题精确对齐。");
        Assert.AreEqual("发送时输入 PIN 并勾选「记住此设备」即可加入", intl.Message(new("App", "SettingsRememberedPinsEmpty")), "管理面空态引导精确对齐。");
        Assert.AreEqual("{count, plural, other {已记忆 # 台设备}}", intl.Message(new("App", "SettingsRememberedPinsCount")), "管理面计数精确对齐（复数形态；=0 不可达——count0 时 Description 已置为未设（Unset），分支不设）。");
        Assert.AreEqual("清除", intl.Message(new("App", "SettingsRememberedPinClear")), "管理面行内清除精确对齐。");
        Assert.AreEqual("离线设备", intl.Message(new("App", "RememberedPinOffline")), "孤儿条目离线标注精确对齐。");
        Assert.AreEqual("需重记", intl.Message(new("App", "RememberedPinNeedsReenter")), "解密失败需重记标注精确对齐。");
        Assert.AreEqual("PIN 存储不可用，部分设备需重记", intl.Message(new("App", "SettingsRememberedPinStorageUnavailable")), "存储不可用状态行精确对齐。");
        Assert.AreEqual("部分设备因 PIN 保护拒绝接收", intl.Message(new("App", "BatchPinRejected")), "批汇总被拒首因精确对齐。");
        Assert.AreEqual("保存的 PIN 已被对端拒绝并自动作废；下次发送时重新输入并勾选「记住此设备」。", intl.Message(new("App", "SendPinRejectedGuide")), "保存值被拒作废引导精确对齐（设值唯一入口=401 记住勾选）。");
        Assert.AreEqual("自动同步携带的 PIN 被拒已自动作废；请手动单发一次重新输入并勾选记住，之后自动同步直通。", intl.Message(new("App", "AutoSyncPinRejected")), "自动同步被拒引导精确对齐。");
        Assert.AreEqual("该设备未记住 PIN；请手动单发一次输入并勾选记住，之后自动同步即可直通。", intl.Message(new("App", "AutoSyncPinNotConfigured")), "自动同步未配置引导精确对齐。");
    }

    [TestMethod]
    public void EnglishCopyMatchesTheLockedContractExactly()
    {
        var intl = Access("en-US");
        Assert.AreEqual("Remember this device", intl.Message(new("App", "PinRememberDevice")), "Remember checkbox copy matches.");
        Assert.AreEqual("Input will replace the PIN remembered for this device", intl.Message(new("App", "PinReplaceRemembered")), "Replace hint copy matches.");
        Assert.AreEqual("Devices with remembered PIN", intl.Message(new("App", "SettingsRememberedPins")), "Management list title matches.");
        Assert.AreEqual("Send with a PIN and check \"Remember this device\" to add one", intl.Message(new("App", "SettingsRememberedPinsEmpty")), "Management empty-state guidance matches.");
        Assert.AreEqual("{count, plural, one {# remembered PIN} other {# remembered PINs}}", intl.Message(new("App", "SettingsRememberedPinsCount")), "Management count matches (no =0 branch; count 0 leaves the description unset).");
        Assert.AreEqual("Clear", intl.Message(new("App", "SettingsRememberedPinClear")), "Row clear action copy matches.");
        Assert.AreEqual("offline peer", intl.Message(new("App", "RememberedPinOffline")), "Offline orphan annotation matches.");
        Assert.AreEqual("Re-enter required", intl.Message(new("App", "RememberedPinNeedsReenter")), "Re-enter annotation matches.");
        Assert.AreEqual("PIN storage unavailable; some devices need re-entry", intl.Message(new("App", "SettingsRememberedPinStorageUnavailable")), "Storage unavailable status line matches.");
        Assert.AreEqual("Some devices declined due to PIN protection", intl.Message(new("App", "BatchPinRejected")), "Batch declined primary reason matches.");
        Assert.AreEqual("The saved PIN was rejected by the peer and has been discarded automatically; re-enter it on the next send and check \"Remember this device\".", intl.Message(new("App", "SendPinRejectedGuide")), "Rejected-and-discarded guidance copy matches.");
        Assert.AreEqual("The PIN carried by auto sync was rejected and has been discarded automatically; send manually once to re-enter it and check Remember this device, then auto sync will go through directly.", intl.Message(new("App", "AutoSyncPinRejected")), "Auto sync rejected guidance copy matches.");
        Assert.AreEqual("No PIN is remembered for this device; send manually once to enter it and check Remember this device, then auto sync will go through directly.", intl.Message(new("App", "AutoSyncPinNotConfigured")), "Auto sync unconfigured guidance copy matches.");
    }

    private static IntlAccessor Access(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());
}
