using AirLane.Services.Platform;
using AirLane.TestSupport;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// UAC（EnableLUA）判据层测试：UAC-off 引导纯判据（值 0 唯一命中、缺失/
/// 开启不命中）与真实注册表读冒烟（判读链不经异常兜底，机器无关——不假设
/// 本机 EnableLUA 是什么）。
/// </summary>
[TestClass]
public sealed class UacPolicyTests
{
    [TestMethod]
    [TestCategory("Unit")]
    [DataRow(0, true)]
    [DataRow(1, false)]
    [DataRow(2, false)]
    public void EnableLuaZeroAloneRequestsTheUacOffGuidance(int enableLua, bool expected)
        => Assert.AreEqual(expected, UacPolicy.IsDisabled(enableLua));

    [TestMethod]
    [TestCategory("Unit")]
    public void MissingEnableLuaValueHidesTheGuidance()
        => Assert.IsFalse(UacPolicy.IsDisabled(null));

    /// <summary>
    /// 真实注册表读冒烟：EnableLUA 探测必须不经异常兜底完成（判读链吞异常后
    /// 恒按 UAC 开启不可区分），断言零 Report 且缓存判读结果与纯判据在同一
    /// 原始值上一致。
    /// </summary>
    [TestMethod]
    [TestCategory("Integration")]
    public void EnableLuaProbeReadsTheRealHiveWithoutExceptionFallback()
    {
        using var logDirectory = new TemporaryDirectory();
        var diagnostics = new List<string>();
        AppDiagnostics.LogDirectoryOverride = logDirectory.Path;
        AppDiagnostics.DiagnosticRecorder = (_, message) => diagnostics.Add(message);
        try
        {
            var disabled = UacPolicy.Disabled;

            Assert.AreEqual(0, diagnostics.Count, "EnableLUA probe must not go through the exception fallback.");
            var raw = UacPolicy.ReadEnableLua(); // 生产读取入口：不抛即真读通 HKLM
            Assert.AreEqual(UacPolicy.IsDisabled(raw), disabled);
        }
        finally
        {
            AppDiagnostics.DiagnosticRecorder = null;
            AppDiagnostics.LogDirectoryOverride = null;
        }
    }

    /// <summary>
    /// 拖拽面互斥不变式（机器无关——不假设本机 UAC 状态）：XAML 面与
    /// WM_DROPFILES 原生兜底面判据互补且不同时为真（UAC-off 挂原生面、
    /// UAC-on 挂 XAML 面）。
    /// </summary>
    [TestMethod]
    [TestCategory("Unit")]
    public void DropSurfaceGatesAreMutuallyExclusiveAndFollowTheUacState()
    {
        UacPolicy.ResetCacheForTests();
        var disabled = UacPolicy.Disabled;

        Assert.AreEqual(!disabled, UacPolicy.XamlDropSurfacesActive);
        Assert.AreEqual(disabled, UacPolicy.NativeDropFallbackActive);
        Assert.IsFalse(
            UacPolicy.XamlDropSurfacesActive && UacPolicy.NativeDropFallbackActive,
            "两面不得同时激活。");
    }

    /// <summary>
    /// 缓存重置测试缝：Reset 后再读经真实注册表路径重新判读（与原始值
    /// 一致），不残留旧缓存。
    /// </summary>
    [TestMethod]
    [TestCategory("Integration")]
    public void CacheResetRereadsThePolicyValue()
    {
        var before = UacPolicy.Disabled;
        UacPolicy.ResetCacheForTests();

        Assert.AreEqual(UacPolicy.IsDisabled(UacPolicy.ReadEnableLua()), UacPolicy.Disabled);
        Assert.AreEqual(before, UacPolicy.Disabled, "EnableLUA 运行期不翻转，重读值与重置前一致。");
    }
}
