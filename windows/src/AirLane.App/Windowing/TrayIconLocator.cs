using System.Runtime.InteropServices;

namespace AirLane.Windowing;

/// <summary>
/// 定位常驻托盘图标矩形及其所在显示器：Reactor 把图标注册在进程私有的
/// message-only 窗口上（hWnd+uID 标识，无 GUID）。枚举本进程的 message-only
/// 窗口，用 Shell_NotifyIconGetRect 逐枚确认注册（shell 只对真实注册且可见
/// 的图标返回矩形），再解析图标所在显示器的工作区与有效 DPI。图标收进溢出
/// 区或 shell 调用失败时返回 false，调用方退化为右下角定位。
/// </summary>
internal static partial class TrayIconLocator
{
    // Reactor 的 shell 图标 ID 自 1 单调递增；本应用单枚常驻图标，小探测窗足够。
    private const uint MaxProbeId = 32;
    private const uint MonitorDefaultToNearest = 2;
    private const int MonitorDpiTypeEffective = 0;

    /// <summary>取图标矩形＋所在显示器工作区＋有效 DPI（均为物理像素口径）。</summary>
    public static bool TryGetIconAnchor(out TrayIconRect icon, out MonitorWorkRect work, out double dpi)
    {
        icon = default;
        work = default;
        dpi = 96;
        try
        {
            if (!TryFindIconRect(out icon))
                return false;

            var center = new NativePoint
            {
                X = (icon.Left + icon.Right) / 2,
                Y = (icon.Top + icon.Bottom) / 2,
            };
            var monitor = MonitorFromPoint(center, MonitorDefaultToNearest);
            if (monitor == 0)
                return false;

            var info = new MonitorInfo { cbSize = (uint)Marshal.SizeOf<MonitorInfo>() };
            if (!GetMonitorInfoW(monitor, ref info))
                return false;
            work = new MonitorWorkRect(
                info.rcWork.Left, info.rcWork.Top, info.rcWork.Right, info.rcWork.Bottom);

            if (GetDpiForMonitor(monitor, MonitorDpiTypeEffective, out var dpiX, out _) != 0 || dpiX == 0)
                return false;
            dpi = dpiX;
            return true;
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not resolve the tray icon anchor", exception);
            return false;
        }
    }

    private static bool TryFindIconRect(out TrayIconRect icon)
    {
        icon = default;
        var processId = (uint)Environment.ProcessId;
        var messageOnlyParent = new nint(-3); // HWND_MESSAGE
        for (var hwnd = FindWindowExW(messageOnlyParent, 0, null, null);
             hwnd != 0;
             hwnd = FindWindowExW(messageOnlyParent, hwnd, null, null))
        {
            GetWindowThreadProcessId(hwnd, out var owner);
            if (owner != processId)
                continue;

            for (uint id = 1; id <= MaxProbeId; id++)
            {
                var identifier = new NotifyIconIdentifier
                {
                    cbSize = (uint)Marshal.SizeOf<NotifyIconIdentifier>(),
                    hWnd = hwnd,
                    uID = id,
                    guidItem = Guid.Empty,
                };
                if (Shell_NotifyIconGetRect(in identifier, out var rect) == 0
                    && rect.Right > rect.Left
                    && rect.Bottom > rect.Top)
                {
                    icon = new TrayIconRect(rect.Left, rect.Top, rect.Right, rect.Bottom);
                    return true;
                }
            }
        }

        return false;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NotifyIconIdentifier
    {
        public uint cbSize;
        public nint hWnd;
        public uint uID;
        public Guid guidItem;
    }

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

    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo
    {
        public uint cbSize;
        public NativeRect rcMonitor;
        public NativeRect rcWork;
        public uint dwFlags;
    }

    [LibraryImport("shell32.dll")]
    private static partial int Shell_NotifyIconGetRect(in NotifyIconIdentifier identifier, out NativeRect iconLocation);

    [LibraryImport("user32.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial nint FindWindowExW(nint hWndParent, nint hWndChildAfter, string? lpszClass, string? lpszWindow);

    [LibraryImport("user32.dll")]
    private static partial uint GetWindowThreadProcessId(nint hWnd, out uint processId);

    [LibraryImport("user32.dll")]
    private static partial nint MonitorFromPoint(NativePoint pt, uint dwFlags);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetMonitorInfoW(nint hMonitor, ref MonitorInfo lpmi);

    [LibraryImport("shcore.dll")]
    private static partial int GetDpiForMonitor(nint hmonitor, int dpiType, out uint dpiX, out uint dpiY);
}