using System.Net;
using AirLane.Application;
using AirLane.Hooks.LocalSendNode;
using AirLane.Services.Devices;
using LocalSendDotNet;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 默认口三路径一致性（GUI 手动地址/CLI URI/CLI 裸 IP）与意图口快照数据面：
/// Application 分层基座不依赖 Core，常量双表述的值同步由此断言守护；
/// needsRestart 判据的 AppliedPort 传导经 reducer 纯逻辑断言承载。
/// </summary>
[TestClass]
public sealed class DefaultPortConsistencyTests
{
    [TestMethod]
    public void DeviceAddressFormatOmitsOnlyTheNewDefault()
    {
        // 双源常量同步经此判据隐式守护：Application 常量与 Core 新默认若漂移
        // （如漂回官方口位 53317），Format 对 DeviceAddress.DefaultPort 将显式
        // 写出端口而断言失败——两 const 直比会被分析器视为编译期恒真。
        Assert.AreEqual("192.168.1.5", DeviceAddress.Format(IPAddress.Parse("192.168.1.5"), DeviceAddress.DefaultPort),
            "双源默认口收敛：新默认省略不写（格式化判据随常量收敛自动跟随）。");
        Assert.AreEqual("192.168.1.5:53317", DeviceAddress.Format(IPAddress.Parse("192.168.1.5"), 53317),
            "官方客户端口位显式写出。");
    }

    [TestMethod]
    public void ManualAddressParsingFallsBackToTheCoreDefault()
    {
        Assert.IsTrue(SendDeviceResolver.TryParseAddress("192.168.1.5", out _, out var port));
        Assert.AreEqual(LocalSendOptions.DefaultPort, port, "GUI 手动地址无口输入取 Core 新默认（单源引用）。");
    }

    [TestMethod]
    public void RuntimeReducerCarriesAppliedPortIntoState()
    {
        var state = LocalSendNodeRuntimeReducer.Reduce(AppRuntimeState.Initial, new AppRuntimeAction.Started(
            LocalSendNodeState.Running,
            Identity: null,
            Devices: [],
            AppliedMulticastGroup: "224.0.0.167",
            AppliedReceivePin: null,
            DiscoveryWarning: null,
            AppliedNetworkWhitelist: null,
            AppliedNetworkBlacklist: null,
            AppliedPort: LocalSendOptions.DefaultPort));
        Assert.AreEqual(LocalSendOptions.DefaultPort, state.AppliedPort,
            "意图口快照经 Started 进 runtime 状态（needsRestart 判据数据面）。");
    }
}
