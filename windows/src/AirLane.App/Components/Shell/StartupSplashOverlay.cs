using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Shell;

sealed record StartupSplashOverlayProps(
    Action BeginDismissal,
    Action CompleteDismissal);

sealed class StartupSplashOverlay : Component<StartupSplashOverlayProps>
{
    internal static readonly TimeSpan FadeDuration = TimeSpan.FromMilliseconds(280);

    public override Element Render()
    {
        var reduceMotion = UseReducedMotion();
        // 全动画挂点统一判据：系统 ClientAreaAnimation 关闭与 reduce-motion
        // 同口径（不播 Lottie、淡出走瞬时档）。
        var suppressMotion = SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion);
        var (opacity, setOpacity) = UseState(1.0);
        var alive = UseRef(true);
        var completionStarted = UseRef(false);

        UseEffect(() => () => { alive.Current = false; });

        return Border(
                (AnimatedVisualPlayer() with { AutoPlay = false })
                // SplashLogo's 768x384 canvas includes horizontal entrance
                // space; keep the artwork at its original 256/384 scale.
                .Size(512, 256)
                .HAlign(HorizontalAlignment.Center)
                .VAlign(VerticalAlignment.Center)
                .AutomationName(AppPlatform.DisplayName)
                .OnMountAdd(element =>
                {
                    if (element is AnimatedVisualPlayer player)
                        _ = PlayThenFadeAsync(player);
                }))
            .Opacity(opacity)
            .OpacityTransition(suppressMotion ? AnimationDuration.Instant : FadeDuration)
            .IsHitTestVisible(opacity > 0);

        async Task PlayThenFadeAsync(AnimatedVisualPlayer player)
        {
            try
            {
                if (!suppressMotion)
                {
                    player.Source = new SplashLogo();
                    await player.PlayAsync(fromProgress: 0, toProgress: 1, looped: false);
                }
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not play the startup animation", exception);
            }

            if (!alive.Current || completionStarted.Current)
                return;

            completionStarted.Current = true;
            Props.BeginDismissal();
            setOpacity(0);
            if (suppressMotion)
            {
                Props.CompleteDismissal();
                return;
            }

            await Task.Delay(FadeDuration);

            if (alive.Current)
                Props.CompleteDismissal();
        }
    }
}
