using Microsoft.UI.Reactor;

namespace AirLane.Windowing;

static class AppWindows
{
    public static ReactorWindow OpenMain(bool startHidden)
    {
        var window = ReactorApp.OpenWindow(
            MainSpec(startHidden),
            () => new AppShell());
        if (startHidden)
            window.Hide();
        return window;
    }

    public static WindowSpec MainSpec(bool startHidden) => new()
    {
        Title = AppPlatform.DisplayName,
        Width = AppLayout.WindowWidth,
        Height = AppLayout.WindowHeight,
        MinWidth = AppLayout.WindowMinWidth,
        MinHeight = AppLayout.WindowMinHeight,
        Icon = AppPlatform.AppWindowIcon,
        // Keep the custom ShellTitleBar active when tray actions update the window spec.
        ExtendsContentIntoTitleBar = true,
        ShowInTaskbar = !startHidden,
        // 托盘启动跳过内容挂载后的自动激活：OpenWindow→Hide 的间隙里
        // 窗口会闪现一帧未合成的空白透明窗口，不激活即不经过该可见帧。
        ActivateOnOpen = !startHidden,
    };
}
