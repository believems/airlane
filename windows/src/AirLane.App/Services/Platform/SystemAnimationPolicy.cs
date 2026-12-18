using System.Runtime.InteropServices;

namespace AirLane.Services.Platform;

/// <summary>
/// 系统级动画开关判据层（单测锚点）：UISettings.AnimationsEnabled
/// （UseReducedMotion 的口径）与 SPI_GETCLIENTAREAANIMATION（「在窗口中
/// 动画控件和元素」——经典性能对话框可独立于动画偏好关闭）是两个开关，
/// 可分叉：动画偏好开而 ClientAreaAnimation 关的机器，reduce-motion 分支
/// 不生效、布局动画照挂。本判据把 ClientAreaAnimation 关闭按 reduce-motion
/// 同口径处理（不挂布局动画）——零时长重挂根修的双保险之一（另一保险：
/// 动画时长钳 >= 1ms，见 Components/Animations/AnimationDuration）。
/// 直读不缓存：SystemParametersInfo 是廉价 user32 调用，逐次实读即逐次
/// 新（UacPolicy 缓存是因为注册表读取＋策略须重启翻转，此处不同）。
/// </summary>
internal static partial class SystemAnimationPolicy
{
    private const uint SpiGetClientAreaAnimation = 0x1042;

    /// <summary>
    /// 系统 ClientAreaAnimation 开关（读取失败按开启处理——抑制挂动画是
    /// 额外保险，失败面回落正常动画路径即回落时长钳保险）。
    /// </summary>
    internal static bool ClientAreaAnimationEnabled => ReadClientAreaAnimationEnabled();

    /// <summary>
    /// 全仓动画/transition 挂点的统一挂载判据：reduce-motion（hook 值，
    /// render 期由各组件读取）或系统 ClientAreaAnimation 关闭任一成立＝
    /// 不挂合成动画（合成 KeyFrameAnimation/enter-exit 导航过渡/Lottie
    /// 播放）；XAML 隐式 transition 按 AnimationDuration.Instant 瞬时档
    /// 挂（1ms，视觉等价零且对两层 API 均合法）。挂载判据与时长钳
    /// （AnimationDuration.ClampMinimum）构成零时长根修的双保险。
    /// </summary>
    internal static bool ShouldSuppressMotion(bool reduceMotion) => reduceMotion || !ClientAreaAnimationEnabled;

    private static bool ReadClientAreaAnimationEnabled()
    {
        try
        {
            var enabled = 0;
            if (!SystemParametersInfo(SpiGetClientAreaAnimation, 0, ref enabled, 0))
                return true;

            return enabled != 0;
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not read the client area animation policy value", exception);
            return true;
        }
    }

    [LibraryImport("user32.dll", EntryPoint = "SystemParametersInfoW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SystemParametersInfo(uint uiAction, uint uiParam, ref int pvParam, uint fWinIni);
}
