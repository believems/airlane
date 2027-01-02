using AirLane.Models;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 策略拒收提示契约：判据纯函数（Reject ∧ mode ∈ {TrustedOnly, Off}——off 档
/// 与 trusted_only 档同样提示，双端统一口径）；每（归一化指纹, 原因）10 分钟窗
/// 一次（窗内第二次拒绝静默、恰达窗界放行、跨窗再提示、不同原因独立计数）；
/// 指纹 Trim＋大小写折叠归一（TrustedDeviceStore.Normalize 同口径）；窗记录
/// 有界（访问时惰性清理过窗键、256 键上限淘汰最旧键）；Transfers 分类门控
/// （含母闸）关闭即静默且不记账；空指纹请求落固定哨兵键；getIntl 缺席时窗
/// 记录照常占用。通知投递成败不回滚窗记录（拒收必然再来，纯重试提示是
/// 打扰）——返回值语义＝本次是否占用提示机会。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class ReceivePolicyRejectionNotifierTests
{
    [TestCleanup]
    public void RestoreClock()
    {
        ReceivePolicyRejectionNotifier.Clock = static () => DateTimeOffset.UtcNow;
        ReceivePolicyRejectionNotifier.ThrottleWindow = TimeSpan.FromMinutes(10);
    }

    [TestMethod]
    public void TriggerRequiresRejectDecisionUnderTrustedOnlyOrOffMode()
    {
        Assert.IsTrue(ReceivePolicyRejectionNotifier.IsPolicyRejection(
            ReceiveAccessDecision.Reject, ReceiveAccessMode.TrustedOnly), "仅信任档非信任拒收提示。");
        Assert.IsTrue(ReceivePolicyRejectionNotifier.IsPolicyRejection(
            ReceiveAccessDecision.Reject, ReceiveAccessMode.Off), "off 档拒收同提示（双端统一口径）。");
        Assert.IsFalse(ReceivePolicyRejectionNotifier.IsPolicyRejection(
            ReceiveAccessDecision.Confirm, ReceiveAccessMode.Ask), "ask 档走确认窗不提示。");
        Assert.IsFalse(ReceivePolicyRejectionNotifier.IsPolicyRejection(
            ReceiveAccessDecision.Allow, ReceiveAccessMode.TrustedOnly), "已信任放行不提示。");
        Assert.IsFalse(ReceivePolicyRejectionNotifier.IsPolicyRejection(
            ReceiveAccessDecision.Allow, ReceiveAccessMode.FullAccess), "放行裁决不提示。");
    }

    [TestMethod]
    public void ReasonUnspecifiedNeverNotifies()
    {
        // 防御性收口：非策略路径（原因未指明）不经提示器占用任何记录。
        var t = Intl();
        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, $"TEST-{Guid.NewGuid():N}", "Device A", TransferDeclineReason.Unspecified),
            "未指明原因不提示不记账。");
    }

    [TestMethod]
    public void SecondRejectionWithinTheWindowIsSilent()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var now = DateTimeOffset.Parse("2027-01-02T10:00:00Z");
        ReceivePolicyRejectionNotifier.Clock = () => now;

        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "窗内首次拒收提示。");
        ReceivePolicyRejectionNotifier.Clock = () => now.AddMinutes(9);
        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "同（指纹, 原因）窗内第二次拒绝静默。");
    }

    [TestMethod]
    public void ExactlyAtTheWindowBoundaryNotifiesAgain()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var now = DateTimeOffset.Parse("2027-01-02T10:00:00Z");
        ReceivePolicyRejectionNotifier.Clock = () => now;

        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted));
        // 半开窗语义：间隔恰为 600 秒即放行（窗内＝严格小于窗长）。
        ReceivePolicyRejectionNotifier.Clock = () => now.Add(TimeSpan.FromMinutes(10));
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "恰达 600 秒边界即再提示。");
    }

    [TestMethod]
    public void RejectionBeyondTheWindowNotifiesAgain()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var now = DateTimeOffset.Parse("2027-01-02T10:00:00Z");
        ReceivePolicyRejectionNotifier.Clock = () => now;

        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted));
        ReceivePolicyRejectionNotifier.Clock = () => now.AddMinutes(11);
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "跨窗再提示（关错过唯一提示后仍可被告知）。");
    }

    [TestMethod]
    public void DifferentReasonsCountIndependently()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        ReceivePolicyRejectionNotifier.Clock = static () => DateTimeOffset.Parse("2027-01-02T10:00:00Z");

        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted));
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.ReceivingOff),
            "同指纹不同原因独立计数。");
        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.ReceivingOff),
            "同（指纹, 原因）窗内第二次静默。");
    }

    [TestMethod]
    public void MissingFingerprintSharesTheSentinelKey()
    {
        var t = Intl();
        ReceivePolicyRejectionNotifier.Clock = static () => DateTimeOffset.Parse("2027-01-02T10:00:00Z");

        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, null, "Device A", TransferDeclineReason.Untrusted),
            "空指纹首次拒收提示（哨兵键）。");
        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, string.Empty, "Device B", TransferDeclineReason.Untrusted),
            "空/白指纹共享同一哨兵窗（不可区分的未知发送方）。");
    }

    [TestMethod]
    public void GateClosedSilencesWithoutOccupyingSessionMemory()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var closed = AppSettings.Default with { NotificationsTransfersEnabled = false };

        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, closed, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "Transfers 分类关闭即静默。");
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "门控关闭不记账，开启后首次拒收可提示。");
    }

    [TestMethod]
    public void MasterGateClosedSilencesWithoutOccupyingSessionMemory()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var closed = AppSettings.Default with { NotificationsEnabled = false };

        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, closed, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "母闸关闭即静默。");
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "母闸关闭不记账。");
    }

    [TestMethod]
    public void MissingIntlAccessorStillOccupiesSessionMemory()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        // 测试进程未注册通知服务时投递返回 false：该断言恰好隐式覆盖
        // 「投递失败仍返回 true（窗记录已占用）」契约。
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            null, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "getIntl 缺席时占窗记录、只留诊断不弹通知。");
        var t = Intl();
        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "已占用窗记录，窗内后续同键静默。");
    }

    [TestMethod]
    public void CaseVariantFingerprintsShareTheSameWindow()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        ReceivePolicyRejectionNotifier.Clock = static () => DateTimeOffset.Parse("2027-06-01T00:00:00Z");

        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint, "Device A", TransferDeclineReason.Untrusted),
            "基准形态首次拒收提示。");
        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            () => t, AppSettings.Default, fingerprint.ToUpperInvariant(), "Device A", TransferDeclineReason.Untrusted),
            "大小写变体指纹折叠为同键（TrustedDeviceStore.Normalize 同口径），窗内第二次静默。");
    }

    [TestMethod]
    public void OverflowBeyondTheKeyLimitEvictsTheOldestEntry()
    {
        // 过去基时钟：既有残留键（本用例之前各用例的键时刻均晚于本基）恒为
        // 「未来时刻」——对惰性清理（间隔为负）与最旧淘汰（非最旧）均惰性，
        // 淘汰序完全由本用例键决定；残留数经计数观察面纳入循环预算。
        var time = DateTimeOffset.Parse("2026-01-01T00:00:00Z");
        ReceivePolicyRejectionNotifier.Clock = () => time;
        var stale = ReceivePolicyRejectionNotifier.TrackedKeyCount;
        var first = $"TEST-{Guid.NewGuid():N}";
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            null, AppSettings.Default, first, "Device A", TransferDeclineReason.Untrusted));
        string? second = null;
        // 逐键推进 1 秒（时间戳严格递增＝淘汰序确定）；循环量＝上限−残留数，
        // 使淘汰恰落一枚（首键）。
        var loopKeys = ReceivePolicyRejectionNotifier.MaxTrackedKeys - stale;
        for (var i = 1; i <= loopKeys; i++)
        {
            time = time.AddSeconds(1);
            var fingerprint = $"TEST-{Guid.NewGuid():N}";
            second ??= fingerprint;
            Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
                null, AppSettings.Default, fingerprint, $"Device {i}", TransferDeclineReason.Untrusted),
                $"第 {i} 个互异键首次拒收提示。");
        }

        Assert.AreEqual(ReceivePolicyRejectionNotifier.MaxTrackedKeys, ReceivePolicyRejectionNotifier.TrackedKeyCount,
            "键数恒不超过上限。");
        Assert.IsFalse(ReceivePolicyRejectionNotifier.NotifyOnce(
            null, AppSettings.Default, second, "Device 1", TransferDeclineReason.Untrusted),
            "次新键仍在窗内被压制（淘汰只落在最旧键）。");
        time = time.AddSeconds(1);
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            null, AppSettings.Default, first, "Device A", TransferDeclineReason.Untrusted),
            "超限淘汰最旧键：首键的窗记录被淘汰，窗内重提示不再被压制。");
    }

    [TestMethod]
    public void ExpiredEntriesAreLazilyRemovedOnAccess()
    {
        // 最晚基时钟：此前所有用例的键时刻均早于本基，本用例推进 11 分钟后
        // 全部过窗——惰性清理的净效果可唯一断言。
        var time = DateTimeOffset.Parse("2027-08-01T00:00:00Z");
        ReceivePolicyRejectionNotifier.Clock = () => time;
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            null, AppSettings.Default, $"TEST-{Guid.NewGuid():N}", "Device A", TransferDeclineReason.Untrusted));
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            null, AppSettings.Default, $"TEST-{Guid.NewGuid():N}", "Device B", TransferDeclineReason.ReceivingOff));

        // 两键均过窗后的任意一次访问触发惰性清理（本调用自身也记账）：
        // 过窗键剔除，窗记录只剩本次新记键（此前测试的残留键同批清理）。
        time = time.AddMinutes(11);
        Assert.IsTrue(ReceivePolicyRejectionNotifier.NotifyOnce(
            null, AppSettings.Default, $"TEST-{Guid.NewGuid():N}", "Device C", TransferDeclineReason.Untrusted));
        Assert.AreEqual(1, ReceivePolicyRejectionNotifier.TrackedKeyCount,
            "过窗键在访问时被惰性清理，窗记录只剩本次新记键。");
    }

    private static IntlAccessor Intl() =>
        new("en-US", global::AirLane.AppShell.Resources, new MessageCache());
}
