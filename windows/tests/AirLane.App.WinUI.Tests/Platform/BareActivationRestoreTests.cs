using AirLane.Services.Activation;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 裸二次启动的「激活本应用」语义锚：无参启动激活（packaged 的空 Launch
/// 参数路径）登记窗口还原请求且恰好消费一次、不排队业务调用；还原信号
/// 由壳层激活排水（UseShellActivations）消费，主窗还原行为由活体验收
/// 覆盖（裸二次启动 exe → 主窗还原前置）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class BareActivationRestoreTests
{
    [TestInitialize]
    public void ResetRestoreRequest()
    {
        // 进程级信号：清掉任何残留，保证用例互相独立。
        _ = ShareTargetActivationBroker.TryConsumeWindowRestore();
    }

    [TestMethod]
    [DataRow(null, DisplayName = "null 参数")]
    [DataRow("", DisplayName = "空串参数")]
    [DataRow("   ", DisplayName = "空白参数")]
    public void BareLaunchRequestsWindowRestoreExactlyOnce(string? arguments)
    {
        AppCommandActivation.EnqueueLaunch(arguments);

        Assert.IsTrue(ShareTargetActivationBroker.TryConsumeWindowRestore(), "裸启动激活应登记窗口还原请求。");
        Assert.IsFalse(ShareTargetActivationBroker.TryConsumeWindowRestore(), "还原请求应恰好消费一次。");
        Assert.IsFalse(AppCommandActivation.HasPending, "裸启动不应排队业务调用。");
    }

    [TestMethod]
    public void RestoreRequestConsumesExactlyOnceWithoutEnqueue()
    {
        ShareTargetActivationBroker.RequestWindowRestore();

        Assert.IsTrue(ShareTargetActivationBroker.TryConsumeWindowRestore(), "登记后首次消费应成功。");
        Assert.IsFalse(ShareTargetActivationBroker.TryConsumeWindowRestore(), "无重复登记时二次消费应为假。");
        Assert.IsFalse(AppCommandActivation.HasPending, "还原请求不产生业务调用。");
    }
}
