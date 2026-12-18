namespace AirLane.Windowing;

/// <summary>托盘图标矩形（物理像素，Shell_NotifyIconGetRect 返回口径）。</summary>
internal readonly record struct TrayIconRect(int Left, int Top, int Right, int Bottom);

/// <summary>显示器工作区（物理像素，GetMonitorInfo 返回口径；不含任务栏）。</summary>
internal readonly record struct MonitorWorkRect(int Left, int Top, int Right, int Bottom);

/// <summary>
/// 托盘浮层定位纯函数：锚托盘图标矩形上方（浮层右缘对齐图标右缘，浮层底缘
/// 与图标顶缘留间隙），工作区边缘夹取；图标矩形不可得时退化为工作区右下角。
/// 物理像素与 DIP 按目标显示器 DPI 换算。
/// </summary>
internal static class TrayFlyoutPlacement
{
    /// <summary>锚图标上方并夹取在工作区内（物理像素）。</summary>
    public static (int X, int Y) AnchorAboveIcon(
        TrayIconRect icon,
        MonitorWorkRect work,
        double dpi,
        double flyoutWidthDip,
        double flyoutHeightDip,
        double gapDip)
    {
        var scale = Scale(dpi);
        var width = (int)Math.Round(flyoutWidthDip * scale);
        var height = (int)Math.Round(flyoutHeightDip * scale);
        var gap = (int)Math.Round(gapDip * scale);
        var x = Math.Clamp(icon.Right - width, work.Left, Math.Max(work.Left, work.Right - width));
        var y = Math.Clamp(icon.Top - height - gap, work.Top, Math.Max(work.Top, work.Bottom - height));
        return (x, y);
    }

    /// <summary>工作区右下角（DIP；图标矩形不可得时的退化定位）。</summary>
    public static (double X, double Y) BottomRightOfWorkArea(
        double workX,
        double workY,
        double workWidth,
        double workHeight,
        double flyoutWidthDip,
        double flyoutHeightDip,
        double gapDip) =>
        (workX + workWidth - flyoutWidthDip - gapDip,
         workY + workHeight - flyoutHeightDip - gapDip);

    /// <summary>物理像素 → DIP（按目标显示器 DPI）。</summary>
    public static (double X, double Y) PhysicalToDip(int x, int y, double dpi)
    {
        var scale = Scale(dpi);
        return (x / scale, y / scale);
    }

    private static double Scale(double dpi) => dpi > 0 ? dpi / 96d : 1d;
}