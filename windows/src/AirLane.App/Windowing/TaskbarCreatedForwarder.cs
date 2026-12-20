using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;

namespace AirLane.Windowing;

/// <summary>
/// 把外壳的 <c>TaskbarCreated</c> 广播转发给 Reactor 的托盘回调窗。
/// Reactor 的托盘回调窗是 message-only 窗，而 Windows 的
/// <c>HWND_BROADCAST</c> 只投递给顶层窗——Explorer 重启重建任务栏时
/// Reactor 收不到该广播，托盘图标因此不会被重新注册。本转发器持有一个
/// 普通隐藏顶层窗（在 UI 线程创建、并入调度器消息泵），收到广播后把同号
/// 消息重投给 Reactor 的 message-only 窗，让 Reactor 自己的重挂链执行。
/// Reactor 包本体不改动。
/// </summary>
/// <remarks>
/// 进程级单例：转发器不持有任何逐图标状态，创建一次后不拆除（Reactor 的
/// 托盘回调窗同样是进程级单例）。<see cref="EnsureStarted"/> 幂等，须在
/// UI 线程调用，使窗口加入调度器消息泵。
/// </remarks>
internal static unsafe partial class TaskbarCreatedForwarder
{
    private const string ReactorTrayWindowClass = "ReactorTrayHiddenWindow";
    private const string WindowClassName = "AirLaneTaskbarWatch";
    private static readonly nint HwndMessage = -3;
    private static nint _hwnd;
    private static uint _taskbarCreatedMessage;

    [StructLayout(LayoutKind.Sequential)]
    private struct WndClassExW
    {
        public uint cbSize;
        public uint style;
        public delegate* unmanaged[Stdcall]<nint, uint, nuint, nint, nint> lpfnWndProc;
        public int cbClsExtra;
        public int cbWndExtra;
        public nint hInstance;
        public nint hIcon;
        public nint hCursor;
        public nint hbrBackground;
        public char* lpszMenuName;
        public char* lpszClassName;
        public nint hIconSm;
    }

    /// <summary>
    /// 创建广播监听窗（幂等）。必须在 UI 线程调用，窗口随后由调度器的
    /// 消息泵驱动。
    /// </summary>
    public static void EnsureStarted()
    {
        if (_hwnd != 0)
            return;

        _taskbarCreatedMessage = RegisterWindowMessageW("TaskbarCreated");
        fixed (char* lpszClassName = WindowClassName)
        {
            var windowClass = new WndClassExW
            {
                cbSize = (uint)sizeof(WndClassExW),
                lpfnWndProc = &WndProc,
                hInstance = GetModuleHandleW(null),
                lpszClassName = lpszClassName,
            };
            RegisterClassExW(ref windowClass);
            // 无父、不可见的普通顶层窗：只有这类窗口会收到 HWND_BROADCAST
            // 投递。窗口永不显示，存在的唯一意义是听见任务栏重建通告。
            _hwnd = CreateWindowExW(
                0,
                WindowClassName,
                WindowClassName,
                0,
                0, 0, 0, 0,
                0,
                0,
                GetModuleHandleW(null),
                0);
        }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvStdcall) })]
    private static nint WndProc(nint hwnd, uint msg, nuint wParam, nint lParam)
    {
        if (_taskbarCreatedMessage != 0 && msg == _taskbarCreatedMessage)
            ForwardToReactorTrayWindow(msg);
        return DefWindowProcW(hwnd, msg, wParam, lParam);
    }

    private static void ForwardToReactorTrayWindow(uint msg)
    {
        // 广播与 Reactor 回调窗同在 UI 线程，SendMessage 直达其 WndProc，
        // 由 Reactor 原生的重挂链完成 NIM_ADD 重注册。
        var target = nint.Zero;
        while ((target = FindWindowExW(HwndMessage, target, ReactorTrayWindowClass, null)) != 0)
            SendMessageW(target, msg, UIntPtr.Zero, nint.Zero);
    }

    [LibraryImport("user32.dll", SetLastError = true)]
    private static partial ushort RegisterClassExW(ref WndClassExW lpwcx);

    [LibraryImport("user32.dll", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
    private static partial nint CreateWindowExW(
        uint dwExStyle,
        string lpClassName,
        string lpWindowName,
        uint dwStyle,
        int x,
        int y,
        int nWidth,
        int nHeight,
        nint hWndParent,
        nint hMenu,
        nint hInstance,
        nint lpParam);

    [LibraryImport("user32.dll")]
    private static partial nint DefWindowProcW(nint hWnd, uint msg, nuint wParam, nint lParam);

    [LibraryImport("user32.dll", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
    private static partial nint FindWindowExW(nint hWndParent, nint hWndChildAfter, string? lpszClass, string? lpszWindow);

    [LibraryImport("user32.dll")]
    private static partial nint SendMessageW(nint hWnd, uint msg, nuint wParam, nint lParam);

    [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial nint GetModuleHandleW(string? lpModuleName);

    [LibraryImport("user32.dll", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
    private static partial uint RegisterWindowMessageW(string lpString);
}
