using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using WinRT.Interop;
using AirLane.Services.Platform;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// WM_DROPFILES 原生兜底的契约：落点区域判定纯函数（DPI 感知口径：
/// drop 点与客户区同物理像素坐标系直接比较）；subclass 挂摘冒烟——
/// 合成 PostMessage(WM_DROPFILES, HDROP) 自证路径解码与 sink 分发（不
/// 依赖真实拖拽交互）；非客户区/超界落点拒收；detach 后不再消费；
/// 伪 HDROP（任何本地进程可 PostMessage 伪造的 wParam）吞收不崩；
/// Closed 后 detach 清登记（兑现「窗口已销毁时仅清登记」承诺）＋漏
/// 摘竞态后清残留、新窗口重挂；子窗链契约（每个可见子窗均挂＋投递点
/// 选客户原点在顶层客户区内的子窗）＋子窗重建后幂等补挂。
/// </summary>
[TestClass]
public sealed unsafe partial class WmDropFilesTargetTests
{
    private const uint WmDropFilesMessage = 0x0233;
    private const uint GmemMoveable = 0x0002;
    private const uint GmemZeroInit = 0x0040;

    [TestMethod]
    [TestCategory("Unit")]
    public void ClientAreaHitTestAcceptsInteriorAndRejectsEdgesAndOutside()
    {
        Assert.IsTrue(WmDropFilesTarget.IsDropInsideClientArea(0, 0, 100, 200), "客户区原点命中。");
        Assert.IsTrue(WmDropFilesTarget.IsDropInsideClientArea(99, 199, 100, 200), "右下内边界命中。");
        Assert.IsFalse(WmDropFilesTarget.IsDropInsideClientArea(-1, 5, 100, 200), "客户区左侧之外拒收。");
        Assert.IsFalse(WmDropFilesTarget.IsDropInsideClientArea(5, -1, 100, 200), "客户区上侧之外拒收。");
        Assert.IsFalse(WmDropFilesTarget.IsDropInsideClientArea(100, 5, 100, 200), "右边界（开区间）拒收。");
        Assert.IsFalse(WmDropFilesTarget.IsDropInsideClientArea(5, 200, 100, 200), "下边界（开区间）拒收。");
        Assert.IsFalse(WmDropFilesTarget.IsDropInsideClientArea(5, 5, 0, 0), "零尺寸客户区拒收。");
    }

    [TestMethod]
    [TestCategory("Unit")]
    public void DropHandleDecodesWideCharPathList()
    {
        var handle = BuildDropHandle(["C:\\传输\\file one.txt", "C:\\file2.bin"], 4, 4, inClientArea: true);
        try
        {
            var paths = WmDropFilesTarget.ReadDropPaths(handle);

            CollectionAssert.AreEqual(
                new[] { "C:\\传输\\file one.txt", "C:\\file2.bin" },
                (System.Collections.ICollection)paths,
                "HDROP 解码＝UTF-16 路径列表原样（含空格与非 ASCII）。");
        }
        finally
        {
            GlobalFree(handle);
        }
    }

    [TestMethod]
    [TestCategory("Unit")]
    public void EmptyDropHandleDecodesToNoPaths()
    {
        var handle = BuildDropHandle([], 4, 4, inClientArea: true);
        try
        {
            Assert.AreEqual(0, WmDropFilesTarget.ReadDropPaths(handle).Count);
        }
        finally
        {
            GlobalFree(handle);
        }
    }

    /// <summary>
    /// 合成 WM_DROPFILES 自证冒烟（读数入报告）：挂 subclass 后
    /// PostMessage 合成 HDROP，路径经 WmDropFilesTarget 解码进 sink。
    /// </summary>
    [UITestMethod]
    public async Task SubclassReceivesSyntheticDropFilesAndDetachesCleanly()
    {
        var window = TestApplication.TestWindow;
        var received = new List<IReadOnlyList<string>>();
        WmDropFilesTarget.PathsDropped = (paths, _) => received.Add(paths);
        WmDropFilesTarget.TryAttach(window);
        try
        {
            var handle = BuildDropHandle(
                ["C:\\drop\\a.txt", "C:\\drop\\b.txt"],
                8,
                8,
                inClientArea: true);
            if (!PostMessage(WindowNative.GetWindowHandle(window), WmDropFilesMessage, handle, 0))
                throw new Win32Exception(Marshal.GetLastWin32Error());

            await UntilAsync(() => received.Count == 1);
            CollectionAssert.AreEqual(
                new[] { "C:\\drop\\a.txt", "C:\\drop\\b.txt" },
                (System.Collections.ICollection)received[0],
                "合成 drop 的路径列表经消息泵进 sink。");
        }
        finally
        {
            WmDropFilesTarget.TryDetach(window);
            WmDropFilesTarget.PathsDropped = null;
        }

        // detach 后不再消费：合成 drop 转发原 WndProc（消息链无恙），
        // 无人释放 HDROP，测试侧手动 GlobalFree。
        var orphan = BuildDropHandle(["C:\\drop\\after-detach.txt"], 8, 8, inClientArea: true);
        try
        {
            _ = PostMessage(WindowNative.GetWindowHandle(window), WmDropFilesMessage, orphan, 0);
            await Task.Delay(150);
            Assert.AreEqual(1, received.Count, "detach 后 WM_DROPFILES 不再进 sink。");
        }
        finally
        {
            GlobalFree(orphan);
        }
    }

    /// <summary>
    /// 子窗链挂接契约（真拖路径）：WinUI 3 的 Shell 拖拽命中测试落在输入
    /// 子窗上（InputNonClientPointerSource/DesktopChildSiteBridge——主窗
    /// DragAcceptFiles 收不到真拖的实测根因），可见子窗必须同挂 WM_DROPFILES
    /// 面；投给子窗的合成 drop 经落点坐标换算（子窗客户区→顶层客户区）
    /// 进 sink。断言口径：①每个可见子窗均挂（AttachDescendants 全后代
    /// 无可见性过滤）；②投递点选「客户原点落在顶层客户区内且留有落点
    /// 余量」的子窗——挂接面含隐形退化窗（1x1 InputSiteWindowClass 等），
    /// 其原点可在顶层客户区外，投它＝换算后超界拒收，不代表真拖路径。
    /// </summary>
    [UITestMethod]
    public async Task ChildInputWindowsReceiveSyntheticDropFilesForRealDragRouting()
    {
        var window = TestApplication.TestWindow;
        var received = new List<IReadOnlyList<string>>();
        WmDropFilesTarget.PathsDropped = (paths, _) => received.Add(paths);
        WmDropFilesTarget.TryAttach(window);
        try
        {
            var host = WindowNative.GetWindowHandle(window);
            var visibleChildren = EnumAllChildren(host).Where(IsWindowVisible).ToList();
            Assert.IsTrue(
                visibleChildren.Count > 0,
                "WinUI 内容窗存在可见子窗（DesktopChildSiteBridge 等）。");

            var unattached = visibleChildren
                .Where(child => !WmDropFilesTarget.IsAttachedForTests(child))
                .ToList();
            Assert.AreEqual(
                0,
                unattached.Count,
                $"每个可见子窗均挂 WM_DROPFILES 面（未挂：{string.Join(", ", unattached)}）。");

            Assert.IsTrue(GetClientRect(host, out var hostRect), "顶层客户区矩形可读。");
            Assert.IsTrue(ClientToScreen(host, out var hostOrigin), "顶层客户原点可读。");
            var target = visibleChildren.FirstOrDefault(child =>
                ClientToScreen(child, out var childOrigin)
                && childOrigin.X - hostOrigin.X >= 0
                && childOrigin.Y - hostOrigin.Y >= 0
                && childOrigin.X - hostOrigin.X + DropPointMargin < hostRect.Right
                && childOrigin.Y - hostOrigin.Y + DropPointMargin < hostRect.Bottom);
            Assert.AreNotEqual(
                nint.Zero,
                target,
                "存在客户原点在顶层客户区内且留有落点余量的可见子窗。");

            var handle = BuildDropHandle(["C:\\drop\\via-child.txt"], 8, 8, inClientArea: true);
            try
            {
                _ = PostMessage(target, WmDropFilesMessage, handle, 0);
                await UntilAsync(() => received.Count == 1);
                CollectionAssert.AreEqual(
                    new[] { "C:\\drop\\via-child.txt" },
                    (System.Collections.ICollection)received[0],
                    "投给子窗的合成 drop 经坐标换算进 sink（真拖路由路径）。");
            }
            finally
            {
                GlobalFree(handle);
            }
        }
        finally
        {
            WmDropFilesTarget.TryDetach(window);
            WmDropFilesTarget.PathsDropped = null;
        }
    }

    /// <summary>
    /// 子窗重建补挂契约（AppShell 形态 primitive 变化后重跑 TryAttach 的
    /// 依赖原语）：同一顶层下新子窗出现（XAML 布局形态变化重建输入子窗的
    /// 等价现场）时，幂等重挂对其补挂、既有登记保留；投给新子窗的合成
    /// drop 经坐标换算进 sink。
    /// </summary>
    [UITestMethod]
    public async Task ReattachAfterChildWindowRebuildAttachesNewChildren()
    {
        var window = TestApplication.TestWindow;
        var received = new List<IReadOnlyList<string>>();
        WmDropFilesTarget.PathsDropped = (paths, _) => received.Add(paths);
        WmDropFilesTarget.TryAttach(window);
        try
        {
            var host = WindowNative.GetWindowHandle(window);
            var attachedBefore = EnumAllChildren(host)
                .Where(WmDropFilesTarget.IsAttachedForTests)
                .ToList();
            Assert.IsTrue(attachedBefore.Count > 0, "初次挂接覆盖子窗链。");

            // 同一顶层新建可见子窗（WS_CHILD 定位于顶层客户区内）＝重建现场。
            const uint WsChild = 0x40000000;
            const uint WsVisible = 0x10000000;
            var rebuilt = CreateWindowEx(
                0,
                "STATIC",
                string.Empty,
                WsChild | WsVisible,
                16,
                16,
                64,
                64,
                host,
                0,
                GetModuleHandleNull(),
                0);
            Assert.AreNotEqual(nint.Zero, rebuilt, "重建子窗创建成功。");
            try
            {
                Assert.IsFalse(
                    WmDropFilesTarget.IsAttachedForTests(rebuilt),
                    "新子窗补挂前无登记。");

                // AppShell 补挂 effect 的等价动作：幂等重挂。
                WmDropFilesTarget.TryAttach(window);

                Assert.IsTrue(
                    WmDropFilesTarget.IsAttachedForTests(rebuilt),
                    "重建子窗经补挂进登记。");
                foreach (var existing in attachedBefore)
                {
                    Assert.IsTrue(
                        WmDropFilesTarget.IsAttachedForTests(existing),
                        $"既有子窗登记保留（幂等）：{existing}");
                }

                var handle = BuildDropHandle(["C:\\drop\\via-rebuilt.txt"], 8, 8, inClientArea: true);
                try
                {
                    _ = PostMessage(rebuilt, WmDropFilesMessage, handle, 0);
                    await UntilAsync(() => received.Count == 1);
                    CollectionAssert.AreEqual(
                        new[] { "C:\\drop\\via-rebuilt.txt" },
                        (System.Collections.ICollection)received[0],
                        "投给重建子窗的合成 drop 经坐标换算进 sink。");
                }
                finally
                {
                    GlobalFree(handle);
                }
            }
            finally
            {
                _ = DestroyWindow(rebuilt);
            }
        }
        finally
        {
            WmDropFilesTarget.TryDetach(window);
            WmDropFilesTarget.PathsDropped = null;
        }
    }

    [UITestMethod]
    public async Task DropsOutsideTheClientAreaAreRejected()
    {
        var window = TestApplication.TestWindow;
        var received = new List<IReadOnlyList<string>>();
        WmDropFilesTarget.PathsDropped = (paths, _) => received.Add(paths);
        WmDropFilesTarget.TryAttach(window);
        try
        {
            var hwnd = WindowNative.GetWindowHandle(window);

            // fNC=1（非客户区落点）：DragQueryPoint 返回 FALSE，拒收。
            // 兜底 GlobalFree：被消费路径的 HDROP 已由 HandleDrop 的
            // DragFinish 释放（GlobalFree 对已释放句柄为无害 no-op，
            // 实证 GetLastError=ERROR_INVALID_HANDLE）；未被消费（时序/
            // 挂接缺失）时防泄漏。
            var titleBar = BuildDropHandle(["C:\\drop\\titlebar.txt"], -5, -5, inClientArea: false);
            try
            {
                _ = PostMessage(hwnd, WmDropFilesMessage, titleBar, 0);
            }
            finally
            {
                GlobalFree(titleBar);
            }

            // fNC=0 但坐标超客户区矩形：区域判定拒收。
            var outOfBounds = BuildDropHandle(["C:\\drop\\outside.txt"], int.MaxValue, int.MaxValue, inClientArea: true);
            try
            {
                _ = PostMessage(hwnd, WmDropFilesMessage, outOfBounds, 0);
            }
            finally
            {
                GlobalFree(outOfBounds);
            }

            await Task.Delay(200);
            Assert.AreEqual(0, received.Count, "非客户区与超界落点均不进 sink。");
        }
        finally
        {
            WmDropFilesTarget.TryDetach(window);
            WmDropFilesTarget.PathsDropped = null;
        }
    }

    /// <summary>
    /// 伪 HDROP 防线（本地 DoS：UAC-off 全会话 High IL，任何本地进程可
    /// PostMessage 伪造 wParam）：三类实证伪值——未映射高位值、小值
    /// （GMEM_FIXED 假象，GlobalLock 原值返回）、有效只读映射（模块页，
    /// 亦 fixed 假象）——全部吞收不崩（断言与后续真合成 drop 进 sink＝
    /// 进程存活与消息链无恙的强证据）、sink 零新增。
    /// </summary>
    [UITestMethod]
    public async Task ForgedDropFilesWParamsAreSwallowedWithoutCrash()
    {
        var window = TestApplication.TestWindow;
        var received = new List<IReadOnlyList<string>>();
        WmDropFilesTarget.PathsDropped = (paths, _) => received.Add(paths);
        WmDropFilesTarget.TryAttach(window);
        try
        {
            var hwnd = WindowNative.GetWindowHandle(window);
            var forged = new[]
            {
                0x1,
                unchecked((nint)0xDEADBEEFDEADBEEF),
                GetModuleHandle("kernel32.dll") + 0x1000,
            };
            foreach (var wParam in forged)
            {
                if (!PostMessage(hwnd, WmDropFilesMessage, wParam, 0))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
            }

            await Task.Delay(200);
            Assert.AreEqual(0, received.Count, "伪 HDROP 零进 sink。");

            // 进程存活强证据：伪值未打断消息链，真合成 drop 仍进 sink。
            var healthy = BuildDropHandle(["C:\\drop\\after-forged.txt"], 8, 8, inClientArea: true);
            try
            {
                _ = PostMessage(hwnd, WmDropFilesMessage, healthy, 0);
                await UntilAsync(() => received.Count == 1);
                CollectionAssert.AreEqual(
                    new[] { "C:\\drop\\after-forged.txt" },
                    (System.Collections.ICollection)received[0],
                    "伪值攻击后通道仍健康（消息链存活）。");
            }
            finally
            {
                GlobalFree(healthy);
            }
        }
        finally
        {
            WmDropFilesTarget.TryDetach(window);
            WmDropFilesTarget.PathsDropped = null;
        }
    }

    /// <summary>
    /// Closed 路径 detach：窗口销毁后补 detach 仍清登记（不碰死句柄）——
    /// 残登记会让 HWND 值被新窗口复用时挡住重挂。
    /// </summary>
    [UITestMethod]
    public async Task DetachAfterCloseClearsRegistrationWithoutTouchingDeadHwnd()
    {
        var window = new Window { Content = new Grid(), Title = "AirLane detach-after-close" };
        var received = new List<IReadOnlyList<string>>();
        WmDropFilesTarget.PathsDropped = (paths, _) => received.Add(paths);
        WmDropFilesTarget.TryAttach(window);
        try
        {
            var hwnd = WindowNative.GetWindowHandle(window);
            Assert.IsTrue(WmDropFilesTarget.IsAttachedForTests(hwnd), "挂接登记在。");

            window.Close();
            await UntilAsync(() => !IsWindow(hwnd));

            // Closed 后 WinUI wrapper 已交回句柄（GetWindowHandle 返回 0）：
            // detach 走 Window 引用定位登记，仍须清掉（兑现「窗口已销毁时
            // 仅清登记」承诺——残登记持 wrapper 引用＝泄漏之源）。
            WmDropFilesTarget.TryDetach(window);
            Assert.IsFalse(
                WmDropFilesTarget.IsAttachedForTests(hwnd),
                "窗口销毁后 detach 清登记（死句柄上不做还原动作）。");
        }
        finally
        {
            WmDropFilesTarget.TryDetach(window);
            WmDropFilesTarget.PathsDropped = null;
        }
    }

    /// <summary>
    /// 漏摘竞态生命周期：旧窗口销毁未 detach（登记残留持 wrapper 引用
    /// ＝泄漏之源；同值 HWND 复用被 win32k 句柄 age-bit 设计性阻止，陈旧
    /// 登记的实际危害＝泄漏而非误挂）→ Closed 后补 detach 按引用清登记
    /// → 新窗口（新 HWND 值）重挂，合成 drop 恢复进 sink。
    /// </summary>
    [UITestMethod]
    public async Task ReattachAfterMissedDetachReplacesStaleRegistration()
    {
        var first = new Window { Content = new Grid(), Title = "AirLane stale-a" };
        var received = new List<IReadOnlyList<string>>();
        WmDropFilesTarget.PathsDropped = (paths, _) => received.Add(paths);
        WmDropFilesTarget.TryAttach(first);
        var hwndFirst = WindowNative.GetWindowHandle(first);
        try
        {
            first.Close();
            await UntilAsync(() => !IsWindow(hwndFirst));
            // 不 detach：登记残留（模拟竞态/漏摘）。
            Assert.IsTrue(
                WmDropFilesTarget.IsAttachedForTests(hwndFirst),
                "漏摘时登记残留（竞态现场）。");

            // Closed 后补 detach：按 Window 引用定位登记清掉（死句柄不还原）。
            WmDropFilesTarget.TryDetach(first);
            Assert.IsFalse(
                WmDropFilesTarget.IsAttachedForTests(hwndFirst),
                "补 detach 清掉残留登记。");

            // 新窗口重挂（新 HWND 值，age-bit 保证与旧值不同）：通道恢复。
            var second = new Window { Content = new Grid(), Title = "AirLane stale-b" };
            try
            {
                WmDropFilesTarget.TryAttach(second);
                var hwndSecond = WindowNative.GetWindowHandle(second);
                Assert.IsTrue(WmDropFilesTarget.IsAttachedForTests(hwndSecond), "新窗口重挂成功。");

                var handle = BuildDropHandle(["C:\\drop\\after-reuse.txt"], 8, 8, inClientArea: true);
                try
                {
                    _ = PostMessage(hwndSecond, WmDropFilesMessage, handle, 0);
                    await UntilAsync(() => received.Count == 1);
                    CollectionAssert.AreEqual(
                        new[] { "C:\\drop\\after-reuse.txt" },
                        (System.Collections.ICollection)received[0],
                        "清残留后新窗口合成 drop 进 sink。");
                }
                finally
                {
                    GlobalFree(handle);
                }
            }
            finally
            {
                WmDropFilesTarget.TryDetach(second);
            }
        }
        finally
        {
            WmDropFilesTarget.TryDetach(first);
            WmDropFilesTarget.PathsDropped = null;
        }
    }

    /// <summary>
    /// 来源 HWND 透传契约（sink 判别来源的原语）：主窗与 flyout 两棵
    /// 挂接树并存时，sink 第二参＝各自挂接树的顶层 HWND——flyout 消息锚
    /// flyout 顶层，主窗子窗链消息锚主窗顶层（Attachment.ClientAreaHost
    /// 换算坐标系同源）；sink 以「来源树顶层 ≠ 主窗顶层」判 flyout 来源
    /// （DropSourceGate 真值表另测）。
    /// </summary>
    [UITestMethod]
    public async Task DropSourceHwndIsTheAttachingTreeTopLevelWindow()
    {
        var mainWindow = TestApplication.TestWindow;
        var flyout = new Window { Content = new Grid(), Title = "AirLane flyout-source" };
        var received = new List<(IReadOnlyList<string> Paths, nint SourceHwnd)>();
        WmDropFilesTarget.PathsDropped = (paths, sourceHwnd) => received.Add((paths, sourceHwnd));
        // flyout 须可见：落点判定读 ClientAreaHost 客户区矩形，未显示窗的
        // 客户区为 0x0、合成 drop 点恒界外拒收（真实 flyout 恒为可见窗）。
        flyout.Activate();
        WmDropFilesTarget.TryAttach(mainWindow);
        WmDropFilesTarget.TryAttach(flyout);
        try
        {
            var mainHwnd = WindowNative.GetWindowHandle(mainWindow);
            var flyoutHwnd = WindowNative.GetWindowHandle(flyout);

            // flyout 顶层投递：来源＝flyout 顶层（≠ 主窗顶层 → sink 判 flyout 来源）。
            // GlobalFree 在消费断言之后（PostMessage 异步：分派前释放句柄＝
            // 探针 GlobalLock 拒收吞消息——与 SubclassReceives 同款口径）。
            var viaFlyout = BuildDropHandle(["C:\\drop\\via-flyout.txt"], 8, 8, inClientArea: true);
            _ = PostMessage(flyoutHwnd, WmDropFilesMessage, viaFlyout, 0);
            await UntilAsync(() => received.Count == 1);
            GlobalFree(viaFlyout);
            CollectionAssert.AreEqual(
                new[] { "C:\\drop\\via-flyout.txt" },
                (System.Collections.ICollection)received[0].Paths,
                "flyout 顶层合成 drop 的路径进 sink。");
            Assert.AreEqual(
                flyoutHwnd,
                received[0].SourceHwnd,
                "flyout 顶层 drop 的来源 HWND＝flyout 顶层（≠ 主窗顶层）。");

            // 主窗子窗链投递（真拖路由）：来源仍＝主窗顶层——子窗消息的
            // 坐标换算锚（ClientAreaHost）即来源判别锚。
            var target = EnumAllChildren(mainHwnd)
                .Where(IsWindowVisible)
                .Where(WmDropFilesTarget.IsAttachedForTests)
                .FirstOrDefault(child =>
                    ClientToScreen(child, out var childOrigin)
                    && ClientToScreen(mainHwnd, out var hostOrigin)
                    && childOrigin.X - hostOrigin.X >= 0
                    && childOrigin.Y - hostOrigin.Y >= 0);
            Assert.AreNotEqual(nint.Zero, target, "存在已挂接且原点在主窗客户区内的可见子窗。");
            var viaChild = BuildDropHandle(["C:\\drop\\via-main-child.txt"], 8, 8, inClientArea: true);
            _ = PostMessage(target, WmDropFilesMessage, viaChild, 0);
            await UntilAsync(() => received.Count == 2);
            GlobalFree(viaChild);
            Assert.AreEqual(
                mainHwnd,
                received[1].SourceHwnd,
                "主窗子窗 drop 的来源 HWND＝主窗顶层（子窗链消息锚挂接树顶层）。");
        }
        finally
        {
            WmDropFilesTarget.TryDetach(flyout);
            WmDropFilesTarget.TryDetach(mainWindow);
            WmDropFilesTarget.PathsDropped = null;
            flyout.Close();
        }
    }

    private static List<nint> EnumAllChildren(nint hwnd)
    {
        var children = new List<nint>();
        var callback = new EnumChildProc((child, _) =>
        {
            children.Add(child);
            return true;
        });
        _ = EnumChildWindows(hwnd, Marshal.GetFunctionPointerForDelegate(callback), 0);
        return children;
    }

    private delegate bool EnumChildProc(nint hwnd, nint lParam);

    private static async Task UntilAsync(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the synthetic WM_DROPFILES to be dispatched.");
            await Task.Delay(25);
        }
    }

    /// <summary>
    /// 构造合成 HDROP（DROPFILES 头＋UTF-16 双 null 结尾路径串）：DropPoint
    /// 与 fNC 由参数控制，供落点区域判定两分支自证。
    /// </summary>
    private static nint BuildDropHandle(string[] paths, int x, int y, bool inClientArea)
    {
        var headerSize = sizeof(DropFilesHeader);
        var chars = paths.Sum(static path => path.Length + 1) + 1;
        var handle = GlobalAlloc(GmemMoveable | GmemZeroInit, (nuint)(headerSize + chars * sizeof(char)));
        if (handle == 0)
            throw new Win32Exception(Marshal.GetLastWin32Error());

        var locked = GlobalLock(handle);
        if (locked == 0)
        {
            _ = GlobalFree(handle);
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }

        try
        {
            var header = new DropFilesHeader
            {
                Offset = (uint)headerSize,
                X = x,
                Y = y,
                InNonClientArea = inClientArea ? 0 : 1,
                WideChars = 1,
            };
            Marshal.StructureToPtr(header, locked, fDeleteOld: false);
            var cursor = (byte*)locked + headerSize;
            foreach (var path in paths)
            {
                fixed (char* source = path)
                {
                    Buffer.MemoryCopy(source, cursor, path.Length * sizeof(char), path.Length * sizeof(char));
                }

                cursor += path.Length * sizeof(char);
                *(char*)cursor = '\0';
                cursor += sizeof(char);
            }

            *(char*)cursor = '\0';
        }
        finally
        {
            _ = GlobalUnlock(handle);
        }

        return handle;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DropFilesHeader
    {
        public uint Offset;
        public int X;
        public int Y;
        public int InNonClientArea;
        public int WideChars;
    }

    /// <summary>合成 drop 的落点偏移（BuildDropHandle 的 (8,8)）——子窗选取时须留的余量。</summary>
    private const int DropPointMargin = 8;

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [LibraryImport("user32.dll", EntryPoint = "PostMessageW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool PostMessage(nint hWnd, uint message, nint wParam, nint lParam);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool ClientToScreen(nint hWnd, out NativePoint lpPoint);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetClientRect(nint hWnd, out NativeRect lpRect);

    [LibraryImport("user32.dll", EntryPoint = "CreateWindowExW", SetLastError = true)]
    private static partial nint CreateWindowEx(
        uint dwExStyle,
        [MarshalAs(UnmanagedType.LPWStr)] string lpClassName,
        [MarshalAs(UnmanagedType.LPWStr)] string lpWindowName,
        uint dwStyle,
        int x,
        int y,
        int nWidth,
        int nHeight,
        nint hWndParent,
        nint hMenu,
        nint hInstance,
        nint lpParam);

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool DestroyWindow(nint hWnd);

    [LibraryImport("kernel32.dll", EntryPoint = "GetModuleHandleW", SetLastError = true)]
    private static partial nint GetModuleHandleNull();

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool IsWindow(nint hWnd);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool IsWindowVisible(nint hWnd);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool EnumChildWindows(nint hWnd, nint lpEnumFunc, nint lParam);

    [LibraryImport("kernel32.dll", EntryPoint = "GetModuleHandleW", SetLastError = true)]
    private static partial nint GetModuleHandle([MarshalAs(UnmanagedType.LPWStr)] string name);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial nint GlobalAlloc(uint flags, nuint bytes);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial nint GlobalLock(nint handle);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GlobalUnlock(nint handle);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial nint GlobalFree(nint handle);
}
