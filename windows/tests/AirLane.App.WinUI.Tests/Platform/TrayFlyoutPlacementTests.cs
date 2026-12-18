using AirLane.Windowing;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 托盘浮层定位纯函数锚：浮层锚托盘图标矩形上方（右缘对齐图标右缘、底缘与
/// 图标顶缘留间隙），工作区边缘夹取；物理像素按目标显示器 DPI 换算；图标
/// 矩形不可得时退化为工作区右下角（既有口径）。原生图标矩形探测（Shell_
/// NotifyIconGetRect）依赖真实 shell，不在无头测试面覆盖。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class TrayFlyoutPlacementTests
{
    private const double Width = 360;
    private const double Height = 520;
    private const double Gap = 12;

    [TestMethod]
    public void AnchorSitsAboveIconWithRightEdgesAligned()
    {
        // 典型底部任务栏：图标在工作区下缘之外，浮层落在图标正上方。
        var work = new MonitorWorkRect(0, 0, 1920, 1040);
        var icon = new TrayIconRect(1850, 1044, 1890, 1076);
        var (x, y) = TrayFlyoutPlacement.AnchorAboveIcon(icon, work, 96, Width, Height, Gap);
        Assert.AreEqual(1890 - 360, x, "浮层右缘对齐图标右缘。");
        Assert.AreEqual(1044 - 520 - 12, y, "浮层底缘与图标顶缘留 12px 间隙。");
    }

    [TestMethod]
    public void AnchorClampsToWorkAreaLeftWhenIconNearLeftEdge()
    {
        // 左侧任务栏：图标靠左，右对齐会把浮层推出工作区左缘→夹取到左缘。
        var work = new MonitorWorkRect(40, 0, 1920, 1080);
        var icon = new TrayIconRect(4, 500, 36, 540);
        var (x, y) = TrayFlyoutPlacement.AnchorAboveIcon(icon, work, 96, Width, Height, Gap);
        Assert.AreEqual(40, x, "左缘夹取到工作区左缘。");
        Assert.AreEqual(0, y, "上方空间不足时夹取到工作区上缘。");
    }

    [TestMethod]
    public void AnchorClampsToWorkAreaTopForTopTaskbar()
    {
        var work = new MonitorWorkRect(0, 40, 1920, 1080);
        var icon = new TrayIconRect(1850, 4, 1890, 36);
        var (x, y) = TrayFlyoutPlacement.AnchorAboveIcon(icon, work, 96, Width, Height, Gap);
        Assert.AreEqual(1890 - 360, x);
        Assert.AreEqual(40, y, "顶部任务栏：上方无空间，夹取到工作区上缘。");
    }

    [TestMethod]
    public void AnchorClampsWhenWorkAreaNarrowerThanFlyout()
    {
        var work = new MonitorWorkRect(0, 0, 300, 1040);
        var icon = new TrayIconRect(250, 1044, 290, 1076);
        var (x, _) = TrayFlyoutPlacement.AnchorAboveIcon(icon, work, 96, Width, Height, Gap);
        Assert.AreEqual(0, x, "工作区比浮层窄时夹取到左缘，不产生负坐标。");
    }

    [TestMethod]
    public void AnchorScalesFlyoutAndGapWithMonitorDpi()
    {
        // 150% DPI：浮层物理尺寸与间隙按 1.5 倍换算。
        var work = new MonitorWorkRect(0, 0, 2880, 1560);
        var icon = new TrayIconRect(2775, 1566, 2835, 1614);
        var (x, y) = TrayFlyoutPlacement.AnchorAboveIcon(icon, work, 144, Width, Height, Gap);
        Assert.AreEqual(2835 - 540, x, "右缘对齐（物理像素）。");
        Assert.AreEqual(1566 - 780 - 18, y, "高度与间隙按 DPI 放大。");
    }

    [TestMethod]
    public void BottomRightFallbackMatchesLegacyWorkAreaFormula()
    {
        var (x, y) = TrayFlyoutPlacement.BottomRightOfWorkArea(0, 0, 1920, 1040, Width, Height, Gap);
        Assert.AreEqual(1920 - 360 - 12, x);
        Assert.AreEqual(1040 - 520 - 12, y);
    }

    [TestMethod]
    public void PhysicalToDipDividesByMonitorScale()
    {
        var (x, y) = TrayFlyoutPlacement.PhysicalToDip(1530, 512, 144);
        Assert.AreEqual(1020, x, 0.001);
        Assert.AreEqual(512 / 1.5, y, 0.001);
    }
}