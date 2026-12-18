using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;

namespace AirLane.Services.Platform;

/// <summary>
/// UAC 关闭（EnableLUA=0）环境的 WM_DROPFILES 原生拖拽兜底（Collapse
/// Launcher PR#894 / Win11 记事本同款，通道限制总览见
/// docs/drag-drop-uac-limitation.md）：对窗口 HWND 做 DragAcceptFiles＋
/// ChangeWindowMessageFilterEx 放行拖拽相关消息＋SetWindowLongPtr
/// (GWLP_WNDPROC) subclass；WndProc 收 WM_DROPFILES→DragQueryFile 取
/// 路径列表→经 <see cref="PathsDropped"/> 回调入发送列表（与 XAML 拖拽
/// 面按 UacPolicy 互斥挂接）。WM_DROPFILES 经正常消息泵分派（非 OLE
/// 模态循环），在 WndProc 内同步回调即 UI 线程安全；失败面＝丢一次
/// drop，无 COM 回调/CCW/STA 崩溃链（与进程内 OLE 直挂方案的本质区
/// 别）。限制（WM_DROPFILES 固有）：仅真实本地路径，无虚拟内容、无拖拽
/// 悬停协商与影像——悬停高亮不做（记事本口径，应用内 InfoBar 引导已在）。
/// wParam（HDROP）是任何本地进程都能 PostMessage 伪造的值——入口经
/// <see cref="HandleDrop"/> 伪造探针（本地 DoS 防线，实证矩阵见其注释）。
/// WinUI 3 主窗的 Shell 拖拽命中测试被输入子窗拦截（ExtendsContent-
/// IntoTitleBar 下的 InputNonClientPointerSource／XAML 内容的
/// DesktopChildSiteBridge——WindowFromPoint 对客户区也返回子窗，实测
/// 全窗网格命中），DragAcceptFiles 只挂顶层 HWND 收不到真拖——须把
/// WM_DROPFILES 面挂到整条可见子窗链（<see cref="AttachDescendants"/>），
/// drop 统一路由同一 sink，落点坐标换算回顶层客户区（<see cref=
/// "HandleDrop"/>）。
/// </summary>
internal static partial class WmDropFilesTarget
{
    private const uint WmDropFiles = 0x0233;
    private const uint WmCopyData = 0x004A;
    private const uint WmCopyGlobalData = 0x0049;
    private const uint MsgfltAllow = 1;
    private const uint MsgfltReset = 0;
    private const int GwlpWndProc = -4;

    /// <summary>
    /// 路径回调 sink（赋值式，主壳 AppShell 独占注册）：主窗口与托盘
    /// flyout 的 WM_DROPFILES 均路由到同一入口入发送列表。第二参＝
    /// 来源挂接树顶层 HWND（Attachment.ClientAreaHost：主窗树与 flyout
    /// 树各挂各的顶层，子窗链消息经它换算坐标系）——sink 以「来源树
    /// 顶层 ≠ 主窗顶层」判 flyout 来源（flyout 的 DragAcceptFiles 光标
    /// 已承诺可投，静默拒＝承诺欺骗）。回调在窗口所属 UI 线程同步调用。
    /// </summary>
    internal static Action<IReadOnlyList<string>, nint>? PathsDropped { get; set; }

    private static readonly object Gate = new();
    private static readonly Dictionary<nint, Attachment> Attachments = [];

    /// <summary>
    /// 对窗口 HWND 挂 WM_DROPFILES 面（幂等；顶层＋整条可见子窗链）。
    /// 须在窗口所属 UI 线程调用；非窗口线程时经 DispatcherQueue 调度
    /// （托盘线程开 flyout 的场景）。
    /// </summary>
    internal static void TryAttach(Window window)
    {
        if (window is null)
            return;

        if (window.DispatcherQueue is { } queue && !queue.HasThreadAccess)
        {
            queue.TryEnqueue(() => TryAttach(window));
            return;
        }

        var hwnd = TryGetHandle(window);
        if (hwnd is 0)
            return;

        lock (Gate)
        {
            if (Attachments.TryGetValue(hwnd, out var existing))
            {
                // 同窗口重复挂接＝顶层幂等空操作（子窗链仍走
                // AttachDescendants 补挂——子窗可能在窗口生命周期内重建）。
                if (ReferenceEquals(existing.Window, window))
                {
                    AttachDescendants(hwnd, window);
                    return;
                }

                // 陈旧登记：旧窗口销毁前未 detach（调用方竞态/漏摘）且该
                // HWND 值又指向本窗口（win32k 句柄 age-bit 阻止同值复用，
                // 此为深度防御）——不移除则重挂被旧登记挡住、消息被转给
                // 陈旧 WndProc。移除后按现行窗口重挂。
                Attachments.Remove(hwnd);
            }

            if (TryAttachHwnd(hwnd, window, clientAreaHost: hwnd))
                AttachDescendants(hwnd, window);
        }
    }

    /// <summary>
    /// 对单个 HWND 挂三件套（subclass→DragAcceptFiles→消息放行）并登记。
    /// clientAreaHost＝落点判定与坐标系的锚窗（顶层 HWND；子窗挂接时传
    /// 顶层，HandleDrop 把 DropPoint 换算回顶层客户区）。
    /// </summary>
    private static bool TryAttachHwnd(nint hwnd, Window window, nint clientAreaHost)
    {
        var original = QueryWndProc(hwnd);
        if (original == 0)
        {
            Report("Could not read the window procedure before enabling WM_DROPFILES.",
                new Win32Exception(Marshal.GetLastWin32Error()));
            return false;
        }

        var attachment = new Attachment(hwnd, window, original, new WndProcDelegate(WindowProc), clientAreaHost);
        // 委托实例由 Attachments 持有：SetWindowLongPtr 只存函数指针，
        // 无引用即被 GC，之后消息进入已回收的 thunk。
        if (!TrySetWndProc(hwnd, Marshal.GetFunctionPointerForDelegate(attachment.Proc)))
        {
            Report("Could not subclass the window for WM_DROPFILES.",
                new Win32Exception(Marshal.GetLastWin32Error()));
            return false;
        }

        Attachments[hwnd] = attachment;
        DragAcceptFiles(hwnd, true);
        // Collapse 同款三条消息放行：WM_DROPFILES 主消息，WM_COPYDATA/
        // WM_COPYGLOBALDATA 是拖拽媒介（全局内存句柄）跨完整性级别传递
        // 的伴随放行；UAC-off 全会话 High IL 时非必需，提权混合场景保险。
        AllowDropMessages(hwnd, enabled: true);
        return true;
    }

    /// <summary>
    /// 对顶层的子窗链逐个挂 WM_DROPFILES 面（须持 Gate 调用）。
    /// WinUI 3 的 Shell 拖拽命中测试落在输入子窗上（类头注释实测）：
    /// DragAcceptFiles 不挂子窗＝真拖的 drop 无窗可投。全后代挂接——
    /// 挂接发生在窗口 Show 前（mount 序列 effect），子窗此时尚不可见，
    /// 可见性过滤会把整条链挡掉（实测）；XAML 的隐形退化窗（如 1x1
    /// InputSiteWindowClass）挂上无 drop 命中面、无副作用。同 Window
    /// 的既有子窗登记幂等跳过，异 Window 陈旧登记清后重挂（与顶层同
    /// 款防挡口径）。子窗在窗口生命周期内重建（如标题栏模式变化）后
    /// 调用方须再 TryAttach 补挂——幂等设计使重复调用无副作用。
    /// </summary>
    private static void AttachDescendants(nint hwnd, Window window)
    {
        // EnumChildWindows 递归枚举全部后代；回调在枚举期间同步执行，
        // 局部委托实例存活期覆盖全程，无 GC 回收窗口。
        var children = new List<nint>();
        var callback = new EnumChildProc((child, _) =>
        {
            children.Add(child);
            return true;
        });
        _ = EnumChildWindows(hwnd, Marshal.GetFunctionPointerForDelegate(callback), 0);

        foreach (var child in children)
        {
            if (Attachments.TryGetValue(child, out var existing))
            {
                if (ReferenceEquals(existing.Window, window))
                    continue;

                Attachments.Remove(child);
            }

            _ = TryAttachHwnd(child, window, clientAreaHost: hwnd);
        }
    }

    /// <summary>
    /// 摘除 WM_DROPFILES 面（幂等，卸载顺序与挂载相反）：先关拖拽接收与
    /// 消息放行，再还原 WndProc。按 Window 引用定位该窗口的全部登记
    /// （顶层＋子窗链；Closed 后 WinUI wrapper 已交回句柄——
    /// GetWindowHandle 返回 0，HWND 主键不可用，引用身份最稳）。登记先
    /// 行清（无论窗口死活）：残留登记持有 wrapper 与委托引用＝泄漏之
    /// 源。还原动作只在登记句柄仍是活句柄时执行（IsWindow 假＝死键——
    /// 死键上的 SetWindowLongPtr/DragAcceptFiles 是对陌生窗口的误操
    /// 作）。detach 还原 WndProc 后，已 Post 未分派的在途 WM_DROPFILES
    /// 落到原 WndProc 不被消费、HDROP 不释放——win32 消息不可撤回的固
    /// 有缺口，量级＝一次竞态泄一个 HDROP（全局内存，进程退出归还）；
    /// 抽走消息需 PeekMessage 抢泵（消息重排副作用），不做。
    /// </summary>
    internal static void TryDetach(Window window)
    {
        if (window is null)
            return;

        if (window.DispatcherQueue is { } queue && !queue.HasThreadAccess)
        {
            queue.TryEnqueue(() => TryDetach(window));
            return;
        }

        lock (Gate)
        {
            // 按 Window 引用收集全部登记（顶层＋子窗链——同一 Window 挂
            // 接时登记数＝顶层＋其可见子窗数）。
            List<Attachment> attachments = [];
            foreach (var candidate in Attachments.Values)
            {
                if (ReferenceEquals(candidate.Window, window))
                    attachments.Add(candidate);
            }

            // 无登记＝幂等。
            if (attachments.Count == 0)
                return;

            foreach (var attachment in attachments)
            {
                // 登记先行清（无论窗口死活）。
                Attachments.Remove(attachment.Hwnd);

                // 登记句柄仍是活句柄才做还原（Closed 瞬态：销毁未完，逐
                // 窗还原三件套＝挂载序的逆序；已销毁的顶层/子窗＝死键，仅
                // 清登记兑现承诺——死键上的 SetWindowLongPtr/
                // DragAcceptFiles 是对陌生窗口的误操作；win32k 句柄
                // age-bit 阻止同值复用，IsWindow 即足够判活）。
                if (!IsWindow(attachment.Hwnd))
                    continue;

                DragAcceptFiles(attachment.Hwnd, false);
                AllowDropMessages(attachment.Hwnd, enabled: false);
                _ = TrySetWndProc(attachment.Hwnd, attachment.OriginalWndProc);
            }
        }
    }

    private static nint TryGetHandle(Window? window)
    {
        if (window is null)
            return 0;

        try
        {
            var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window);
            return hwnd is 0 || !IsWindow(hwnd) ? 0 : hwnd;
        }
        catch (Exception exception)
        {
            Report("Could not resolve the window handle for WM_DROPFILES.", exception);
            return 0;
        }
    }

    private static nint QueryWndProc(nint hwnd)
    {
        // GetWindowLong(Ptr) 成功路径不清 last error（残留上次值），前置
        // 归零让失败分支的 Win32Exception 只读本次调用错误。
        SetLastError(0);
        return nint.Size == 8 ? GetWindowLongPtr(hwnd, GwlpWndProc) : GetWindowLong(hwnd, GwlpWndProc);
    }

    private static bool TrySetWndProc(nint hwnd, nint wndProc) =>
        nint.Size == 8
            ? SetWindowLongPtr(hwnd, GwlpWndProc, wndProc) != 0
            : SetWindowLong(hwnd, GwlpWndProc, unchecked((int)wndProc)) != 0;

    /// <summary>窗口客户区原点的屏幕坐标（HandleDrop 的子窗落点换算用）。</summary>
    private static bool TryGetClientOrigin(nint hwnd, out NativePoint origin)
    {
        origin = default;
        return ClientToScreen(hwnd, ref origin);
    }

    private static nint WindowProc(nint hwnd, uint message, nint wParam, nint lParam)
    {
        Attachment? attachment;
        lock (Gate)
        {
            // 摘除后仍在途的消息走系统默认处理（不再持有原 WndProc 引用）；
            // 若该消息是 WM_DROPFILES，HDROP 不被消费也不被释放——detach
            // 竞态固有缺口（量级与不处置的理由见 TryDetach 注释）。
            if (!Attachments.TryGetValue(hwnd, out attachment))
                return DefWindowProc(hwnd, message, wParam, lParam);
        }

        if (message == WmDropFiles && HandleDrop(wParam, attachment))
            return 0;

        return CallWindowProc(attachment.OriginalWndProc, hwnd, message, wParam, lParam);
    }

    /// <summary>
    /// 处理一次 WM_DROPFILES。入口先过伪造探针（本地 DoS 防线：UAC-off
    /// 全会话 High IL，任何本地进程可向本窗口 PostMessage 伪造 wParam，
    /// 本进程内无完整性边界拦它）：GlobalLock(hDrop) 对未映射值/伪 fixup
    /// 形态/已释放句柄返回 0（GetLastError=ERROR_INVALID_HANDLE，不崩）；
    /// 对指针对齐的 GMEM_FIXED 假象值（0x1、任意模块/数据页地址——
    /// WM_DROPFILES 的合法 HDROP 恒 GMEM_MOVEABLE，GlobalLock 基址≠句柄
    /// 本身）原值返回＝返回值与句柄相等。两类拒收值一律吞消息（返回
    /// true）：不 GlobalUnlock、不 DragFinish——DragFinish 对 fixed 假象
    /// 值的 GlobalFree 路径同样原生 AV（.NET 不可捕获崩溃，只能不碰）。
    /// 通过探针后句柄为可信 GMEM_MOVEABLE，再做 DROPFILES 头界内校验
    /// （见 <see cref="HasPlausibleDropFilesHeader"/>——防「合法句柄+垃圾
    /// 内容」），然后走现行消费逻辑。DragFinish 无论如何都执行（消息链
    /// 里 XAML 原生 WndProc 不消费该消息、不会替我们释放 HDROP 全局内
    /// 存）。返回 false＝落点不在客户区，消息转发原 WndProc（转发时句柄
    /// 已释放，不被再解引用：DefWindowProc 对 WM_DROPFILES 无操作）。
    /// 剩余面：攻击者已能读本进程内存时可 PostMessage 一个合法 moveable
    /// 句柄值（GlobalSize 界内校验挡住 pFiles 越界类），该前提下存在更
    /// 直接的进程破坏路径，非本防线职责。
    /// </summary>
    private static bool HandleDrop(nint hDrop, Attachment attachment)
    {
        // 伪造探针：0＝句柄验证失败；与句柄相等＝GMEM_FIXED 假象。拒收
        // 即吞消息，句柄一概不碰。
        var probe = GlobalLock(hDrop);
        if (probe is 0 || probe == hDrop)
            return true;

        _ = GlobalUnlock(hDrop);
        try
        {
            if (!HasPlausibleDropFilesHeader(hDrop))
                return true;

            // 落点判定锚定 ClientAreaHost（顶层）：DropPoint 是相对「收到
            // 消息窗口」客户区的坐标——子窗链挂接时 Shell 把 WM_DROPFILES
            // 投给命中的子窗，须把点换算回顶层客户区再判界。换算在 drop
            // 时实时取两窗客户原点（窗口可在挂接后移动）。
            var insideClientArea =
                DragQueryPoint(hDrop, out var point)
                    && GetClientRect(attachment.ClientAreaHost, out var client)
                    && TryGetClientOrigin(attachment.Hwnd, out var messageOrigin)
                    && TryGetClientOrigin(attachment.ClientAreaHost, out var hostOrigin)
                    && IsDropInsideClientArea(
                        point.X + messageOrigin.X - hostOrigin.X,
                        point.Y + messageOrigin.Y - hostOrigin.Y,
                        client.Right,
                        client.Bottom);
            if (!insideClientArea)
                return false;

            var paths = ReadDropPaths(hDrop);
            if (paths.Count == 0)
                return true;

            PathsDropped?.Invoke(paths, attachment.ClientAreaHost);
            return true;
        }
        catch (Exception exception)
        {
            Report("Could not handle a WM_DROPFILES message.", exception);
            return true;
        }
        finally
        {
            DragFinish(hDrop);
        }
    }

    /// <summary>
    /// DROPFILES 头界内校验（第二层防线，防「合法 GMEM_MOVEABLE 句柄+
    /// 垃圾内容」——攻击者须先读到本进程合法句柄值）：GlobalSize 界内
    /// 读头（块至少容下 20 字节头＋双 null 终尾），pFiles（路径区偏移）
    /// 须在 [头长, 块长-2]——pFiles 指向块外时 DragQueryFile 越界扫描
    /// 原生 AV；fWide 须为 W 形态（真 shell drop 恒 W，ANSI 块按 W 解
    /// 码出垃圾路径）。界内扫描实证安全（无终止时 DragQueryFile 按块
    /// 界返回）。校验失败＝吞消息（句柄合法，仍走 DragFinish 释放）。
    /// </summary>
    private static unsafe bool HasPlausibleDropFilesHeader(nint hDrop)
    {
        const uint HeaderSize = 20; // DROPFILES：pFiles + pt(8) + fNC + fWide
        const uint MinimumBytes = HeaderSize + sizeof(char) * 2;

        var size = GlobalSize(hDrop);
        if (size < MinimumBytes)
            return false;

        var header = (uint*)GlobalLock(hDrop);
        if (header is null)
            return false;

        try
        {
            var pFiles = header[0];
            var wide = *(int*)(header + 4);
            var pathLimit = (uint)(size - sizeof(char) * 2);
            return pFiles >= HeaderSize && pFiles <= pathLimit && wide == 1;
        }
        finally
        {
            _ = GlobalUnlock(hDrop);
        }
    }

    /// <summary>
    /// 从 HDROP 解码文件路径列表（不调 DragFinish——由调用方统一释放；
    /// 供 WndProc 与合成 HDROP 冒烟测试共用）。
    /// </summary>
    internal static unsafe IReadOnlyList<string> ReadDropPaths(nint hDrop)
    {
        var count = DragQueryFile(hDrop, 0xFFFFFFFF, null, 0);
        if (count == 0)
            return [];

        var paths = new List<string>((int)count);
        for (uint index = 0; index < count; index++)
        {
            // 查询模式（缓冲为空）返回不含结尾 null 的字符数。
            var length = DragQueryFile(hDrop, index, null, 0);
            if (length == 0)
                continue;

            var buffer = new char[checked((int)length + 1)];
            fixed (char* pinned = buffer)
            {
                if (DragQueryFile(hDrop, index, pinned, (uint)buffer.Length) == 0)
                    continue;

                paths.Add(new string(pinned));
            }
        }

        return paths;
    }

    /// <summary>
    /// 落点区域判定（单测锚点）：drop 点与客户区矩形同取自 Win32 物理像素
    /// 坐标系（Per-Monitor v2 进程下 DragQueryPoint 与 GetClientRect 单位
    /// 一致；子窗链挂接时点已由调用方换算到 ClientAreaHost 客户区），
    /// 直接比较即 DPI 感知，不做 dip 换算。
    /// </summary>
    internal static bool IsDropInsideClientArea(int x, int y, int clientWidth, int clientHeight) =>
        x >= 0 && y >= 0 && x < clientWidth && y < clientHeight;

    private static void AllowDropMessages(nint hwnd, bool enabled)
    {
        var action = enabled ? MsgfltAllow : MsgfltReset;
        AllowDropMessage(hwnd, WmDropFiles, action);
        AllowDropMessage(hwnd, WmCopyData, action);
        AllowDropMessage(hwnd, WmCopyGlobalData, action);
    }

    private static void AllowDropMessage(nint hwnd, uint message, uint action)
    {
        if (ChangeWindowMessageFilterEx(hwnd, message, action, 0))
            return;

        // UAC-off（本兜底启用态）无 UIPI 过滤恒成功；提权混合场景放行
        // 失败＝drop 消息可能被隔离——落诊断不阻断挂接/摘除。
        Report($"Could not {(action == MsgfltAllow ? "allow" : "reset")} the window message filter (message 0x{message:X}).",
            new Win32Exception(Marshal.GetLastWin32Error()));
    }

    /// <summary>测试观察缝：HWND 是否仍在 WM_DROPFILES 挂接登记中（生产不调用）。</summary>
    internal static bool IsAttachedForTests(nint hwnd)
    {
        lock (Gate)
        {
            return Attachments.ContainsKey(hwnd);
        }
    }

    private static void Report(string message, Exception exception) =>
        AppDiagnostics.Report(message, exception);

    private delegate nint WndProcDelegate(nint hwnd, uint message, nint wParam, nint lParam);

    /// <summary>EnumChildWindows 回调签名（AttachDescendants 的收集委托）。</summary>
    private delegate bool EnumChildProc(nint hwnd, nint lParam);

    /// <summary>Hwnd／Window 引用（陈旧登记判据：同 HWND 但 Window 不同＝
    /// 旧窗口已销毁未摘，须移除重挂）／原 WndProc／subclass 委托／落点
    /// 判定锚窗（顶层 HWND：子窗挂接时 DropPoint 须换算回顶层客户区）。</summary>
    private sealed record Attachment(
        nint Hwnd,
        Window Window,
        nint OriginalWndProc,
        WndProcDelegate Proc,
        nint ClientAreaHost);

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

    [LibraryImport("kernel32.dll")]
    private static partial void SetLastError(uint dwErrCode);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial nint GlobalLock(nint hMem);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GlobalUnlock(nint hMem);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial nuint GlobalSize(nint hMem);

    [LibraryImport("user32.dll", EntryPoint = "GetWindowLongPtrW", SetLastError = true)]
    private static partial nint GetWindowLongPtr(nint hWnd, int nIndex);

    [LibraryImport("user32.dll", EntryPoint = "GetWindowLongW", SetLastError = true)]
    private static partial nint GetWindowLong(nint hWnd, int nIndex);

    [LibraryImport("user32.dll", EntryPoint = "SetWindowLongPtrW", SetLastError = true)]
    private static partial nint SetWindowLongPtr(nint hWnd, int nIndex, nint dwNewLong);

    [LibraryImport("user32.dll", EntryPoint = "SetWindowLongW", SetLastError = true)]
    private static partial int SetWindowLong(nint hWnd, int nIndex, int dwNewLong);

    [LibraryImport("user32.dll", EntryPoint = "CallWindowProcW")]
    private static partial nint CallWindowProc(nint lpPrevWndFunc, nint hWnd, uint msg, nint wParam, nint lParam);

    [LibraryImport("user32.dll", EntryPoint = "DefWindowProcW")]
    private static partial nint DefWindowProc(nint hWnd, uint msg, nint wParam, nint lParam);

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool ChangeWindowMessageFilterEx(nint hWnd, uint message, uint action, nint pChangeFilterStruct);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetClientRect(nint hWnd, out NativeRect lpRect);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool IsWindow(nint hWnd);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool EnumChildWindows(nint hWnd, nint lpEnumFunc, nint lParam);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool ClientToScreen(nint hWnd, ref NativePoint lpPoint);

    [LibraryImport("shell32.dll")]
    private static partial void DragAcceptFiles(nint hWnd, [MarshalAs(UnmanagedType.Bool)] bool fAccept);

    [LibraryImport("shell32.dll", EntryPoint = "DragQueryFileW", SetLastError = true)]
    private static unsafe partial uint DragQueryFile(nint hDrop, uint iFile, char* lpszFile, uint cch);

    [LibraryImport("shell32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool DragQueryPoint(nint hDrop, out NativePoint lppt);

    [LibraryImport("shell32.dll")]
    private static partial void DragFinish(nint hDrop);
}
