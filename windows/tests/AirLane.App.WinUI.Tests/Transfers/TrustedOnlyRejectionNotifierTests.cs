using AirLane.Models;
using AirLane.Services.Transfers;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// TrustedOnly 拒收提示契约：判据纯函数四案（off 静默/ask 走确认窗/
/// 已信任放行不拒收）；每设备每会话一次；Transfers 分类门控关闭即静默
/// 且不占用会话记忆。通知投递成败不回滚会话记忆（拒收必然再来，纯
/// 重试提示是打扰）——返回值语义＝本次是否占用会话提示机会。
/// </summary>
[TestClass]
public sealed class TrustedOnlyRejectionNotifierTests
{
    [TestMethod]
    public void TriggerRequiresRejectDecisionUnderTrustedOnlyMode()
    {
        Assert.IsTrue(TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(
            ReceiveAccessDecision.Reject, ReceiveAccessMode.TrustedOnly), "仅信任档非信任拒收。");
        Assert.IsFalse(TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(
            ReceiveAccessDecision.Reject, ReceiveAccessMode.Off), "off 档用户明确全关保持静默。");
        Assert.IsFalse(TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(
            ReceiveAccessDecision.Confirm, ReceiveAccessMode.Ask), "ask 档走确认窗不涉气泡。");
        Assert.IsFalse(TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(
            ReceiveAccessDecision.Allow, ReceiveAccessMode.TrustedOnly), "已信任放行不拒收。");
    }

    [TestMethod]
    public void RejectionNoticeIsThrottledPerDevicePerSession()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var settings = AppSettings.Default;

        // 测试进程未注册通知服务时 TryShow 返回 false：该断言恰好隐式覆盖
        // 「投递失败仍返回 true（会话记忆已占用）」契约。
        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, settings, fingerprint, "Device A"),
            "会话内首次拒收提示。");
        Assert.IsFalse(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, settings, fingerprint, "Device A"),
            "同设备同会话第二次静默。");
        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, settings, $"TEST-{Guid.NewGuid():N}", "Device B"),
            "不同设备独立计数。");
    }

    [TestMethod]
    public void GateClosedSilencesWithoutOccupyingSessionMemory()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var closed = AppSettings.Default with { NotificationsTransfersEnabled = false };

        Assert.IsFalse(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, closed, fingerprint, "Device A"),
            "Transfers 分类关闭即静默。");
        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, AppSettings.Default, fingerprint, "Device A"),
            "门控关闭不占用会话记忆，开启后首次拒收可提示。");
    }

    [TestMethod]
    public void MasterGateClosedSilencesWithoutOccupyingSessionMemory()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var closed = AppSettings.Default with { NotificationsEnabled = false };

        Assert.IsFalse(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, closed, fingerprint, "Device A"),
            "母闸关闭即静默。");
        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, AppSettings.Default, fingerprint, "Device A"),
            "母闸关闭不占用会话记忆。");
    }

    [TestMethod]
    public void MissingIntlAccessorStillOccupiesSessionMemory()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(null, AppSettings.Default, fingerprint, "Device A"),
            "getIntl 缺席时占会话记忆、只留诊断不弹通知。");
        var t = Intl();
        Assert.IsFalse(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, AppSettings.Default, fingerprint, "Device A"),
            "已占用会话记忆，后续同设备静默。");
    }

    private static IntlAccessor Intl() =>
        new("en-US", global::AirLane.AppShell.Resources, new MessageCache());
}
