using AirLane;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// WM_DROPFILES sink 来源门（DropSourceGate）真值表：flyout 来源（来源
/// 树顶层 ≠ 主窗顶层）无条件接受——flyout 的 DragAcceptFiles 光标已承诺
/// 可投，可见期静默拒＝光标承诺欺骗；主窗来源维持既有 gate（expand ‖
/// 发送页活动 ‖ 主窗隐藏——前两项对齐 XAML 面范围语义，主窗隐藏期
/// 无条件接受：托盘模式 drop 只能来自明确意图面）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class DropSourceGateTests
{
    [TestMethod]
    public void FlyoutSourceIsAcceptedUnconditionally()
    {
        // 可见期＋非 Send 路由＋expand off＝范围语义会静默拒的现场：
        // flyout 来源无条件接受——光标承诺可投，静默拒＝承诺欺骗。
        Assert.IsTrue(DropSourceGate.ShouldAccept(
            fromMainWindow: false, expandDragDropToEntireApp: false,
            routeIsSend: false, mainWindowVisible: true),
            "flyout 来源在旧 gate 静默拒现场仍无条件接受。");

        Assert.IsTrue(DropSourceGate.ShouldAccept(
            fromMainWindow: false, expandDragDropToEntireApp: true,
            routeIsSend: false, mainWindowVisible: true));
        Assert.IsTrue(DropSourceGate.ShouldAccept(
            fromMainWindow: false, expandDragDropToEntireApp: false,
            routeIsSend: true, mainWindowVisible: true));
        Assert.IsTrue(DropSourceGate.ShouldAccept(
            fromMainWindow: false, expandDragDropToEntireApp: false,
            routeIsSend: false, mainWindowVisible: false));
    }

    [TestMethod]
    public void MainWindowSourceKeepsTheScopeGate()
    {
        // 主窗来源静默拒现场不变锚：expand off＋非 Send 路由＋主窗可见＝拒。
        Assert.IsFalse(DropSourceGate.ShouldAccept(
            fromMainWindow: true, expandDragDropToEntireApp: false,
            routeIsSend: false, mainWindowVisible: true),
            "主窗来源维持既有 gate（expand off＋非发送页＋可见＝拒，XAML 卡片区语义）。");

        Assert.IsTrue(DropSourceGate.ShouldAccept(
            fromMainWindow: true, expandDragDropToEntireApp: true,
            routeIsSend: false, mainWindowVisible: true),
            "expand on 任意页接受。");
        Assert.IsTrue(DropSourceGate.ShouldAccept(
            fromMainWindow: true, expandDragDropToEntireApp: false,
            routeIsSend: true, mainWindowVisible: true),
            "发送页活动时接受。");
        Assert.IsTrue(DropSourceGate.ShouldAccept(
            fromMainWindow: true, expandDragDropToEntireApp: false,
            routeIsSend: false, mainWindowVisible: false),
            "主窗隐藏期无条件接受（托盘模式 drop 只能来自明确意图面）。");
    }
}
