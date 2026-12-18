using Microsoft.UI.Reactor.Navigation;

namespace AirLane.Models;

enum AppRoute
{
    Receive,
    History,
    Send,
    Settings,
    NetworkInterfaces,
    WebShare,
    WebReceive,
    DeviceDetails,
}

static class AppNavigation
{
    /// <summary>
    /// 导航过渡统一挂载判据（hook 上下文外）：系统 ClientAreaAnimation
    /// 关闭＝导航瞬时切换。reduce-motion 是 Reactor hook 值，由带
    /// render 上下文的挂点（AppShell 等）经
    /// SystemAnimationPolicy.ShouldSuppressMotion 并入。
    /// </summary>
    public static bool SuppressTransitions => !SystemAnimationPolicy.ClientAreaAnimationEnabled;

    /// <summary>
    /// DrillIn 过渡（hook 上下文外消费点：深链协调/激活回调）：仅系统
    /// ClientAreaAnimation 判据（reduce-motion hook 值在此取不到）。
    /// </summary>
    public static NavigateOptions DrillIn => DrillInFor(reduceMotion: false);

    /// <summary>
    /// DrillIn 过渡（render 上下文消费点统一入口）：reduce-motion hook
    /// 值经 SystemAnimationPolicy.ShouldSuppressMotion 与系统
    /// ClientAreaAnimation 判据并轨，任一抑制＝导航瞬时切换。
    /// </summary>
    public static NavigateOptions DrillInFor(bool reduceMotion) => new()
    {
        Transition = SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion)
            ? NavigationTransition.None
            : NavigationTransition.DrillIn(),
    };

    public static bool IsDetail(AppRoute route) => route is
        AppRoute.History or AppRoute.NetworkInterfaces or AppRoute.WebShare or AppRoute.WebReceive
        or AppRoute.DeviceDetails;
}
