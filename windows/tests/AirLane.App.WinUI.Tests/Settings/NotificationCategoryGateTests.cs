using System.Text.Json;
using AirLane.Services.Activation;
using AirLane.Services.Settings;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 通知分类门控契约：母闸关=全关（子值保留）＋分类矩阵；四分类子开关的
/// JSON 持久化往返与缺键默认（存量 settings.json 零迁移即默认全开）。
/// </summary>
[TestClass]
public sealed class NotificationCategoryGateTests
{
    [TestMethod]
    public void CategoryTogglesDefaultOnForLegacySettingsWithoutKeys()
    {
        var legacy = JsonSerializer.Deserialize("{}", AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.IsTrue(legacy.NotificationsIncomingEnabled);
        Assert.IsTrue(legacy.NotificationsTransfersEnabled);
        Assert.IsTrue(legacy.NotificationsClipboardSyncEnabled);
        Assert.IsTrue(legacy.NotificationsWebShareEnabled);
    }

    [TestMethod]
    [DataRow(true)]
    [DataRow(false)]
    public void CategoryTogglesRoundTripThroughJson(bool enabled)
    {
        var saved = AppSettings.Default with
        {
            NotificationsIncomingEnabled = enabled,
            NotificationsTransfersEnabled = enabled,
            NotificationsClipboardSyncEnabled = enabled,
            NotificationsWebShareEnabled = enabled,
        };
        var json = JsonSerializer.Serialize(AppSettingsFile.FromSettings(saved), AppSettingsJsonContext.Default.AppSettingsFile);
        var restored = JsonSerializer.Deserialize(json, AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(enabled, restored.NotificationsIncomingEnabled);
        Assert.AreEqual(enabled, restored.NotificationsTransfersEnabled);
        Assert.AreEqual(enabled, restored.NotificationsClipboardSyncEnabled);
        Assert.AreEqual(enabled, restored.NotificationsWebShareEnabled);
    }

    /// <summary>独立翻转任一分类不牵连其余分类（每键独立持久化）。</summary>
    [TestMethod]
    public void EachCategoryRoundTripsIndependently()
    {
        var saved = AppSettings.Default with
        {
            NotificationsIncomingEnabled = false,
            NotificationsClipboardSyncEnabled = false,
        };
        var json = JsonSerializer.Serialize(AppSettingsFile.FromSettings(saved), AppSettingsJsonContext.Default.AppSettingsFile);
        var restored = JsonSerializer.Deserialize(json, AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.IsFalse(restored.NotificationsIncomingEnabled);
        Assert.IsTrue(restored.NotificationsTransfersEnabled, "未触碰的分类保持默认开。");
        Assert.IsFalse(restored.NotificationsClipboardSyncEnabled);
        Assert.IsTrue(restored.NotificationsWebShareEnabled, "未触碰的分类保持默认开。");
    }

    /// <summary>门控矩阵：母闸开=看分类子开关；母闸关=全关（子值在场也不放行）。</summary>
    [TestMethod]
    public void MasterGateOffSuppressesEveryCategoryEvenWhenTogglesAreOn()
    {
        foreach (var category in (NotificationCategory[])[NotificationCategory.Incoming, NotificationCategory.Transfers,
                     NotificationCategory.ClipboardSync, NotificationCategory.WebShare])
            Assert.IsFalse(NotificationGate.CanShow(AppSettings.Default with { NotificationsEnabled = false }, category),
                $"母闸关闭时 {category} 分类必须全关。");
    }

    [TestMethod]
    public void EachCategoryToggleTurnsOffOnlyItsOwnCategory()
    {
        var categories = (NotificationCategory[])[NotificationCategory.Incoming, NotificationCategory.Transfers,
            NotificationCategory.ClipboardSync, NotificationCategory.WebShare];
        foreach (var offCategory in categories)
        {
            var settings = AppSettings.Default with
            {
                NotificationsIncomingEnabled = offCategory != NotificationCategory.Incoming,
                NotificationsTransfersEnabled = offCategory != NotificationCategory.Transfers,
                NotificationsClipboardSyncEnabled = offCategory != NotificationCategory.ClipboardSync,
                NotificationsWebShareEnabled = offCategory != NotificationCategory.WebShare,
            };
            foreach (var category in categories)
                Assert.AreEqual(category != offCategory, NotificationGate.CanShow(settings, category),
                    $"{offCategory} 关闭时 {category} 分类判定错误。");
        }
    }

    /// <summary>委托出口：未命中分类返回无操作（不弹也不抛），命中返回通知出口。</summary>
    [TestMethod]
    public void ShowOrIgnoreReturnsSilentNoOpWhenTheCategoryIsOff()
    {
        var show = NotificationGate.ShowOrIgnore(
            AppSettings.Default with { NotificationsWebShareEnabled = false },
            NotificationCategory.WebShare);
        show("title", "message", "kind");
        Assert.AreNotSame(show, AppNotificationService.Show);
    }
}
