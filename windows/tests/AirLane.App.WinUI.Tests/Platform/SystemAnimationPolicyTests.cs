using AirLane.Services.Platform;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 全动画挂点统一挂载判据的纯逻辑锚：ShouldSuppressMotion 是
/// 「reduce-motion（hook 值）或系统 ClientAreaAnimation 关闭」的并集——
/// 任一成立即不挂合成动画（挂载路径行为由 TransientInfoBarStackTests
/// 覆盖；ClientAreaAnimationEnabled 的环境实读不可注入，此处断言逻辑
/// 关系而非环境值）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class SystemAnimationPolicyTests
{
    [TestMethod]
    public void ReduceMotionAlwaysSuppressesRegardlessOfSystemSwitch()
    {
        Assert.IsTrue(
            SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion: true),
            "reduce-motion 成立即抑制（无论 ClientAreaAnimation 实读值）。");
    }

    [TestMethod]
    public void SystemSwitchAloneFollowsItsOwnReading()
    {
        // 关系式锚：reduce-motion 不成立时，判据完全由系统开关实读决定。
        var expected = !SystemAnimationPolicy.ClientAreaAnimationEnabled;
        Assert.AreEqual(
            expected,
            SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion: false),
            "reduce-motion 不成立时＝!ClientAreaAnimationEnabled。");
    }
}
