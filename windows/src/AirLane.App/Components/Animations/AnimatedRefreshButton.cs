using System.Numerics;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Animations;

sealed record AnimatedRefreshButtonProps(
    string AutomationName,
    Action OnClick,
    string? ToolTip = null,
    bool IsEnabled = true,
    int DurationMilliseconds = 500);

sealed class AnimatedRefreshButton : Component<AnimatedRefreshButtonProps>
{
    public override Element Render()
    {
        var (turns, setTurns) = UseState(0);
        var reduceMotion = UseReducedMotion();

        return Button(
                Icon(FontIcon(AppIcons.Sync)).AccessibilityHidden()
                    // 全动画挂点统一判据：suppress（reduce-motion 或系统
                    // ClientAreaAnimation 关）不挂隐式 transition（null＝
                    // 不挂，时长语义见 AnimationDuration）。
                    .RotationTransition(SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion)
                        ? null
                        : AnimationDuration.ClampMinimum(TimeSpan.FromMilliseconds(Props.DurationMilliseconds)))
                    .Rotation(turns * 360f)
                    .OnSizeChanged(CenterRotation),
                () =>
                {
                    // 点击自增判据与 transition 挂载并轨（suppress＝不
                    // 累计旋转状态，瞬时 360 整数倍无视觉语义）。
                    if (!SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion))
                        setTurns(turns + 1);
                    Props.OnClick();
                })
            .AutomationName(Props.AutomationName)
            .ToolTip(Props.ToolTip ?? Props.AutomationName)
            .Size(44, 40)
            .Padding(0, 0)
            .IsEnabled(Props.IsEnabled);
    }

    private static void CenterRotation(object sender, SizeChangedEventArgs args)
    {
        if (sender is not UIElement element
            || args.NewSize.Width <= 0
            || args.NewSize.Height <= 0)
            return;

        element.CenterPoint = new Vector3(
            (float)(args.NewSize.Width / 2),
            (float)(args.NewSize.Height / 2),
            0);
    }
}
