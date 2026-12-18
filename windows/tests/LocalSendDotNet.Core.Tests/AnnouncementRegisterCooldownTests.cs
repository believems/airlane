namespace LocalSendDotNet.Core.Tests;

/// <summary>
/// announce→register 冷却契约：冷却键以 announce 指纹自洽（发送记录即回发
/// 事实，判定只看记录不看设备表包含）；无发送记录即回发（首见或仅收侧
/// 入表）；30s 广播＋60s 冷却窗＝每分钟一次出站 register（对端同量级，
/// 含抖动合计 2-3 次/min）；身份不匹配失败也记窗；记录随设备表过期清理
/// 一并收缩。时间轴以显式时刻驱动（无睡眠等待，全程确定性）。
/// </summary>
[TestClass]
public sealed class AnnouncementRegisterCooldownTests
{
    private static readonly TimeSpan Window = TimeSpan.FromSeconds(60);
    private static readonly DateTimeOffset T0 = new(2026, 12, 13, 12, 0, 0, TimeSpan.Zero);

    [TestMethod]
    public void DeviceWithoutASentRecordRegistersImmediately()
    {
        var cooldown = new AnnouncementRegisterCooldown(Window);
        // 首见与仅收侧入表（register 收侧键=证书指纹）从未回发的 announce
        // 指纹同口径：无发送记录即回发。
        Assert.IsTrue(cooldown.ShouldRegister("F", T0), "无发送记录的指纹立即回发 register。");
    }

    /// <summary>过期清理后的再现身（记录已出窗）按无记录口径立即回发，旧记录不拖延迟可见期。</summary>
    [TestMethod]
    public void ReappearingDeviceAfterExpiryRegistersImmediately()
    {
        var cooldown = new AnnouncementRegisterCooldown(Window);
        cooldown.Record("F", T0);
        Assert.IsTrue(cooldown.ShouldRegister("F", T0.Add(Window).AddSeconds(1)),
            "记录出窗后的 announce 立即回发（过期再现身与首见同口径）。");
    }

    [TestMethod]
    public void RecordWithinTheWindowIsSkipped()
    {
        var cooldown = new AnnouncementRegisterCooldown(Window);
        cooldown.Record("F", T0);
        Assert.IsFalse(cooldown.ShouldRegister("F", T0.AddSeconds(30)),
            "冷却窗内的重复 announce 不得再回发（30s 广播下的第二个 announce 即此态）。");
        Assert.IsTrue(cooldown.ShouldRegister("F", T0.AddSeconds(60)),
            "冷却窗外（含边界）的下一条 announce 恢复回发。");
    }

    /// <summary>
    /// 证书指纹异于 announce 指纹的形态：回发因身份校验失败（永久形态），
    /// 调用方按 announce 指纹记窗——窗内后续 announce 不再逐条重发注定失败
    /// 的 register（冷却记录优先于任何表包含判定）。
    /// </summary>
    [TestMethod]
    public void IdentityMismatchFailureRecordsTheCooldownWindow()
    {
        var cooldown = new AnnouncementRegisterCooldown(Window);

        // 首条 announce：无记录即回发。
        Assert.IsTrue(cooldown.ShouldRegister("ANNOUNCE-FP", T0));
        // 回发因证书指纹异于 announce 指纹失败：节点按 announce 指纹记窗。
        cooldown.Record("ANNOUNCE-FP", T0);

        Assert.IsFalse(cooldown.ShouldRegister("ANNOUNCE-FP", T0.AddSeconds(30)),
            "身份不匹配失败的冷却必须仍生效（不再逐 announce 重发）。");
        Assert.IsTrue(cooldown.ShouldRegister("ANNOUNCE-FP", T0.AddSeconds(60)),
            "窗外恢复重试（重试仍失败则再次记窗，节奏恒定）。");
    }

    /// <summary>心跳量级回归：10 分钟 30s 广播＝20 条 announce，出站 register 恰 10 次。</summary>
    [TestMethod]
    public void ThirtySecondBroadcastsYieldOneRegisterPerMinute()
    {
        var cooldown = new AnnouncementRegisterCooldown(Window);
        var sent = 0;
        for (var tick = 0; tick < 20; tick++)
        {
            var now = T0.AddSeconds(30 * tick);
            if (!cooldown.ShouldRegister("F", now))
                continue;
            sent++;
            cooldown.Record("F", now);
        }

        Assert.AreEqual(10, sent, "60s 冷却窗＋30s 广播 → 1 次/min 出站 register（对端同量级，合计 2-3 次/min）。");
    }

    /// <summary>冷却记录随设备表过期清理一并收缩：过期记录移除、在场记录保留、移除后再现身立即回发。</summary>
    [TestMethod]
    public void ExpiredRecordsAreRemovedWithTheDeviceExpirySweep()
    {
        var cooldown = new AnnouncementRegisterCooldown(Window);
        // cutoff 模拟设备过期线（在场界）：GONE 落线前，PRESENT 落线内。
        var cutoff = T0.AddMinutes(-5);
        cooldown.Record("GONE", T0.AddMinutes(-10));
        cooldown.Record("PRESENT", T0.AddSeconds(-30));

        var removed = cooldown.RemoveExpired(cutoff);

        Assert.AreEqual(1, removed, "仅过期记录被收缩。");
        Assert.IsTrue(cooldown.ShouldRegister("GONE", T0), "被收缩的记录再现身按无记录口径立即回发。");
        Assert.IsFalse(cooldown.ShouldRegister("PRESENT", T0), "在场记录的冷却窗不受收缩影响。");
    }
}
