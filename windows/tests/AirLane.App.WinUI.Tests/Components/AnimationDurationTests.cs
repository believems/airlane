using AirLane.Components.Animations;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 动画时长下限钳的纯函数锚：TimeSpan.Zero/负值/亚毫秒一律归一到 1ms
/// （合成 KeyFrameAnimation.Duration 的合法下限），合法时长原样通过——
/// 零时长挂载抛 ArgumentException → Reactor 整树重挂清态的根修保险
/// （挂载路径行为由 TransientInfoBarStackTests 覆盖）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class AnimationDurationTests
{
    [TestMethod]
    [DataRow(0, 1, DisplayName = "TimeSpan.Zero（历史缺陷值）→ 1ms")]
    [DataRow(-1000, 1, DisplayName = "负值 → 1ms")]
    [DataRow(0.5, 1, DisplayName = "亚毫秒 → 1ms")]
    [DataRow(1, 1, DisplayName = "下限原样通过")]
    [DataRow(240, 240, DisplayName = "常规时长原样通过")]
    [DataRow(1433, 1433, DisplayName = "交叉淡时长原样通过")]
    public void ClampMinimumNormalizesIllegalDurationsAndKeepsLegalOnes(
        double milliseconds,
        double expectedMilliseconds)
    {
        var clamped = AnimationDuration.ClampMinimum(TimeSpan.FromMilliseconds(milliseconds));

        Assert.AreEqual(
            TimeSpan.FromMilliseconds(expectedMilliseconds),
            clamped,
            $"钳后时长＝{clamped.TotalMilliseconds}ms（入参 {milliseconds}ms）。");
    }

    [TestMethod]
    public void InstantIsTheLegalMinimum()
    {
        Assert.AreEqual(AnimationDuration.Minimum, AnimationDuration.Instant, "「瞬时」档＝合法下限。");
        Assert.AreEqual(1, AnimationDuration.Minimum.TotalMilliseconds, "下限＝1ms。");
    }
}
