using AirLane.Services.Automation;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 自动链路 PIN 拒收提示的节流契约（D7 兜底）：同一目标指纹在窗口内只提示
/// 一次（剪贴板高频变化不得触发通知风暴），不同指纹独立计数。
/// </summary>
[TestClass]
public sealed class PeerPinNoticeTests
{
    [TestMethod]
    public void PinNoticeIsThrottledPerDeviceFingerprint()
    {
        var t = new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache());
        var first = $"TEST-{Guid.NewGuid():N}";
        var second = $"TEST-{Guid.NewGuid():N}";

        Assert.IsTrue(PeerPinNotice.NotifyOnce(() => t, first, "Peer A", savedPinRejected: false),
            "窗口内首次调用提示。");
        Assert.IsFalse(PeerPinNotice.NotifyOnce(() => t, first, "Peer A", savedPinRejected: false),
            "同目标窗口期内不重复提示。");
        Assert.IsTrue(PeerPinNotice.NotifyOnce(() => t, second, "Peer B", savedPinRejected: true),
            "不同目标指纹独立计数。");
        Assert.IsFalse(PeerPinNotice.NotifyOnce(null, first, "Peer A", savedPinRejected: false),
            "getIntl 缺席时只留日志，窗口判定照常占用。");
    }

    [TestMethod]
    public void ResetClearsTheNoticeKeyForTheNextRejection()
    {
        var t = new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache());
        var fingerprint = $"TEST-{Guid.NewGuid():N}";

        Assert.IsTrue(PeerPinNotice.NotifyOnce(() => t, fingerprint, "Peer A", savedPinRejected: false),
            "首次被拒通知。");
        Assert.IsFalse(PeerPinNotice.NotifyOnce(() => t, fingerprint, "Peer A", savedPinRejected: false),
            "窗口期内静默。");

        // 发送成功后 Reset（I3）：清除该设备去抖键，下次被拒可再提醒。
        PeerPinNotice.Reset(fingerprint);
        Assert.IsTrue(PeerPinNotice.NotifyOnce(() => t, fingerprint, "Peer A", savedPinRejected: false),
            "Reset 后同设备被拒可再提醒。");
    }

    [TestMethod]
    public void NoticeKeysAreNormalizedAcrossFingerprintShapes()
    {
        var t = new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache());
        // 同一指纹的大小写/空白形态共享去抖键（与 TrustedDeviceStore.Normalize
        // 同族：Trim＋ToUpperInvariant），Reset 亦按同键清除。
        var shaped = $" test-{Guid.NewGuid():N} ";
        var fingerprint = shaped.Trim().ToUpperInvariant();

        Assert.IsTrue(PeerPinNotice.NotifyOnce(() => t, shaped, "Peer A", savedPinRejected: false),
            "首次调用按归一化键占用。");
        Assert.IsFalse(PeerPinNotice.NotifyOnce(() => t, fingerprint, "Peer A", savedPinRejected: false),
            "大小写/空白形态差异不影响窗口判定。");

        PeerPinNotice.Reset(fingerprint.ToLowerInvariant());
        Assert.IsTrue(PeerPinNotice.NotifyOnce(() => t, shaped, "Peer A", savedPinRejected: false),
            "Reset 按同族归一化键清除，可再提醒。");
    }
}
