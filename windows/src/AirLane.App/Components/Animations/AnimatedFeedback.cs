using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;

namespace AirLane.Components.Animations;

/// <summary>
/// 原位反馈交叉淡入播放器（复制/校验按钮共用）：源图标淡出、成功图标
/// 淡入、停留约 0.9s 后各自回基态（终态键值与基态一致，动画结束回落
/// 无跳变）。组合层 Opacity 关键帧逐条 StartAnimation 直驱——Reactor
/// 0.1.0-preview.18 的 .Keyframes() 挂接动画在 Windows 10/11 实机未被
/// 组合线程拾取（ilspycmd 反编译装配＋进程内探针＋抓帧三重确认），故
/// 不走声明式路径；Reactor 升级后需复测可否回归声明式。CenterPoint
/// 疑似会杀同 visual 的其余关键帧动画（规避：见 AnimatedDeleteButton 的
/// 显式启停）。reduced-motion 档收敛为 150ms 交叉淡（WCAG 2.3.3）。
/// </summary>
static class AnimatedFeedback
{
    private const int CrossfadeDurationMs = 1433;
    private const int ReducedMotionFadeMs = 150;

    public static void PlayCrossfade(FrameworkElement outgoing, FrameworkElement incoming, bool playing)
    {
        StartOutgoing(ElementCompositionPreview.GetElementVisual(outgoing), playing);
        StartIncoming(ElementCompositionPreview.GetElementVisual(incoming), playing);
    }

    private static void StartOutgoing(Visual visual, bool playing)
    {
        var opacity = visual.Compositor.CreateScalarKeyFrameAnimation();
        opacity.Duration = TimeSpan.FromMilliseconds(playing ? CrossfadeDurationMs : ReducedMotionFadeMs);
        if (playing)
        {
            var shrink = CubicBezier(visual.Compositor, 0.13f, 0f, 0f, 1f);
            var restore = CubicBezier(visual.Compositor, 0f, 0f, 0.58f, 1f);
            opacity.InsertKeyFrame(0.000f, 1f);
            opacity.InsertKeyFrame(0.093f, 0f, shrink);
            opacity.InsertKeyFrame(0.814f, 0f);
            opacity.InsertKeyFrame(0.837f, 0f);
            opacity.InsertKeyFrame(0.907f, 0f);
            opacity.InsertKeyFrame(1.000f, 1f, restore);
        }
        else
        {
            opacity.InsertKeyFrame(0f, 1f);
            opacity.InsertKeyFrame(1f, 0f);
        }

        visual.StartAnimation("Opacity", opacity);
    }

    private static void StartIncoming(Visual visual, bool playing)
    {
        var opacity = visual.Compositor.CreateScalarKeyFrameAnimation();
        opacity.Duration = TimeSpan.FromMilliseconds(playing ? CrossfadeDurationMs : ReducedMotionFadeMs);
        if (playing)
        {
            var pop = CubicBezier(visual.Compositor, 0.39f, 0f, 0.63f, 1f);
            var settle = CubicBezier(visual.Compositor, 0.55f, 0f, 0.02f, 1f);
            var fadeOut = CubicBezier(visual.Compositor, 0.42f, 0f, 1f, 1f);
            opacity.InsertKeyFrame(0.000f, 0f);
            opacity.InsertKeyFrame(0.093f, 0f);
            opacity.InsertKeyFrame(0.186f, 1f, pop);
            opacity.InsertKeyFrame(0.232f, 1f, settle);
            opacity.InsertKeyFrame(0.814f, 1f);
            opacity.InsertKeyFrame(0.907f, 0f, fadeOut);
            opacity.InsertKeyFrame(1.000f, 0f);
        }
        else
        {
            opacity.InsertKeyFrame(0f, 0f);
            opacity.InsertKeyFrame(1f, 1f);
        }

        visual.StartAnimation("Opacity", opacity);
    }

    private static CompositionEasingFunction CubicBezier(
        Compositor compositor, float x1, float y1, float x2, float y2) =>
        compositor.CreateCubicBezierEasingFunction(new System.Numerics.Vector2(x1, y1), new System.Numerics.Vector2(x2, y2));
}
