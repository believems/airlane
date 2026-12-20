using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;

namespace AirLane.Windowing;

/// <summary>
/// 托盘 flyout 的前台哨。AttachThreadInput 抢前台的后遗症：flyout 被外部
/// 窗口顶掉前台后仍保有线程级 active 态（实测 GetGUIThreadInfo：前台已易
/// 主、active 恒为 flyout）——<c>WM_ACTIVATE(WA_INACTIVE)</c> 不会到来，
/// WinUI <c>Window.Activated</c> 与 ReactorWindow.<c>Deactivated</c> 双双
/// 失明，「点外部收起」链断。本哨改看 <c>EVENT_SYSTEM_FOREGROUND</c>
/// （WinEvent 前台变更事件，系统级投递、消息泵驱回调）：前台落到 flyout
/// 之外的任何窗口（无论何进程）即派发失焦回调。回调由调用方注入
/// （TrayFlyoutHost.OnDeactivated 守卫链：IsPinned/发送保持/起播守卫全数
/// 生效），经窗口调度器延迟派发（不在事件回调内同步做窗口操作）。
/// 单 flyout 生命周期单槽登记（TryFind 保证单窗），Closed 摘钩幂等。
/// </summary>
internal static partial class TrayFlyoutActivationWatcher
{
    private const uint EventSystemForeground = 0x0003;
    private const int ObjidWindow = 0;
    private const uint WineventOutOfContext = 0x0000;

    private static readonly object Gate = new();
    private static Attachment? _attachment;

    /// <summary>
    /// 对 flyout 挂前台观察（幂等；须在窗口所属 UI 线程调用，非窗口线程
    /// 时经 DispatcherQueue 调度——托盘线程开 flyout 的场景）。
    /// </summary>
    internal static void TryAttach(Window window, Action onDeactivated)
    {
        if (window is null)
            return;

        if (window.DispatcherQueue is { } queue && !queue.HasThreadAccess)
        {
            queue.TryEnqueue(() => TryAttach(window, onDeactivated));
            return;
        }

        var hwnd = TryGetHandle(window);
        if (hwnd is 0)
            return;

        lock (Gate)
        {
            if (_attachment is { } existing && ReferenceEquals(existing.Window, window))
                return;

            // 异窗重挂：先摘旧钩（旧 flyout 未走 Closed 的竞态兜底）。
            DetachLocked();

            // 委托实例由 _attachment 持有：SetWinEventHook 只存函数指针，
            // 无引用即被 GC，之后事件进入已回收的 thunk。
            var proc = new WinEventProc(OnWinEvent);
            var hook = SetWinEventHook(
                EventSystemForeground, EventSystemForeground,
                0, Marshal.GetFunctionPointerForDelegate(proc), 0, 0,
                WineventOutOfContext);
            if (hook == 0)
            {
                Report("Could not install the foreground watcher for the tray flyout.",
                    new Win32Exception(Marshal.GetLastWin32Error()));
                return;
            }

            _attachment = new Attachment(hook, window, hwnd, proc, onDeactivated);
        }
    }

    /// <summary>摘除观察（幂等；须在窗口所属 UI 线程调用）。</summary>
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
            if (_attachment is { } existing && ReferenceEquals(existing.Window, window))
                DetachLocked();
        }
    }

    /// <summary>测试观察缝：当前是否有登记中的前台观察（生产不调用）。</summary>
    internal static bool IsAttachedForTests()
    {
        lock (Gate)
        {
            return _attachment is not null;
        }
    }

    /// <summary>
    /// WinEvent 回调（在装钩线程＝UI 线程的消息泵节拍派发）：前台落到
    /// flyout 之外的任何窗口即经调度器延迟派发失焦回调。flyout 自身成为
    /// 前台（开面板的抢夺沿）不触发。
    /// </summary>
    private static void OnWinEvent(nint hook, uint eventType, nint hwnd, int idObject, int idChild, uint eventThread, uint eventTime)
    {
        Attachment? attachment;
        lock (Gate)
        {
            attachment = _attachment;
        }

        if (attachment is null || idObject != ObjidWindow || hwnd == attachment.FlyoutHwnd)
            return;

        if (attachment.Window.DispatcherQueue is { } queue)
        {
            var callback = attachment.OnDeactivated;
            queue.TryEnqueue(() => callback());
        }
    }

    private static void DetachLocked()
    {
        var attachment = _attachment;
        _attachment = null;
        if (attachment is not null)
            _ = UnhookWinEvent(attachment.Hook);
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
            Report("Could not resolve the window handle for the foreground watcher.", exception);
            return 0;
        }
    }

    private static void Report(string message, Exception exception) =>
        AppDiagnostics.Report(message, exception);

    private delegate void WinEventProc(
        nint hook, uint eventType, nint hwnd, int idObject, int idChild, uint eventThread, uint eventTime);

    /// <summary>钩句柄／Window 引用（同窗幂等与异窗重挂判据）／flyout HWND
    /// （前台归属判据）／WinEvent 委托（ rooting 于本登记）／失焦回调。</summary>
    private sealed record Attachment(
        nint Hook,
        Window Window,
        nint FlyoutHwnd,
        WinEventProc Proc,
        Action OnDeactivated);

    [LibraryImport("user32.dll", SetLastError = true)]
    private static partial nint SetWinEventHook(
        uint eventMin, uint eventMax, nint hmodWinEventProc, nint pfnWinEventProc,
        uint idProcess, uint idThread, uint dwFlags);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool UnhookWinEvent(nint hWinEventHook);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool IsWindow(nint hWnd);
}
