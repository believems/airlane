using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Shell;

sealed record TransientInfoBarMessage(
    Guid Id,
    string Title,
    string Message,
    InfoBarSeverity Severity,
    long ExpiresAtTick,
    bool HasEntered = false)
{
    public const int LifetimeMilliseconds = 4_000;
}

sealed record TransientInfoBarStackProps(
    IReadOnlyList<TransientInfoBarMessage> Messages,
    Action<Guid> MarkEntered,
    Action<Guid> Remove);

/// <summary>
/// Hosts independently timed InfoBars. New messages enter from above while persistent
/// messages use Reactor's compositor-backed layout animation to make room.
/// </summary>
sealed class TransientInfoBarStack : Component<TransientInfoBarStackProps>
{
    private static readonly TimeSpan RepositionDuration = TimeSpan.FromMilliseconds(240);

    public override Element Render()
    {
        var reduceMotion = UseReducedMotion();
        // 布局动画抑制判据（SystemAnimationPolicy.ShouldSuppressMotion 统一
        // 口径——双保险之一）：reduce-motion 或系统 ClientAreaAnimation
        // 关闭（SPI_GETCLIENTAREAANIMATION——与 UISettings.AnimationsEnabled
        // 是两个可分叉的开关：动画偏好开而 ClientAreaAnimation 关的机器
        // reduce-motion 分支不生效，布局动画照挂＝「系统动画关闭」环境仍
        // 炸的缺口）。抑制＝不挂布局动画，腾位瞬时完成。
        var suppressLayoutAnimation = SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion);

        return VStack(8,
            [
                .. Props.Messages.Select(message =>
                    {
                        var item = Component<TransientInfoBarItem, TransientInfoBarItemProps>(new(
                                message,
                                Props.MarkEntered,
                                Props.Remove))
                            .WithKey(message.Id.ToString("N"));
                        // 双保险之二：挂载路径的时长一律经
                        // AnimationDuration.ClampMinimum 归一——合成
                        // KeyFrameAnimation.Duration 须 >= 1ms，
                        // TimeSpan.Zero 在挂载期抛 ArgumentException →
                        // Reactor 错误恢复重挂整树，刚入列表的拖拽项被清
                        // （实测根因：KeyFrameAnimation.set_Duration 抛
                        // "An invalid Duration" 全栈实证）。
                        return suppressLayoutAnimation
                            ? item
                            : item.LayoutAnimation(AnimationDuration.ClampMinimum(RepositionDuration));
                    })
            ])
            .Margin(left: 24, top: 72, right: 24, bottom: 0)
            .MaxWidth(720)
            .HAlign(HorizontalAlignment.Center)
            .VAlign(VerticalAlignment.Top)
            .IsHitTestVisible();
    }
}

sealed record TransientInfoBarItemProps(
    TransientInfoBarMessage Message,
    Action<Guid> MarkEntered,
    Action<Guid> Remove);

sealed class TransientInfoBarItem : Component<TransientInfoBarItemProps>
{
    private static readonly TimeSpan EnterDuration = TimeSpan.FromMilliseconds(260);
    private static readonly TimeSpan ExitDuration = TimeSpan.FromMilliseconds(180);

    public override Element Render()
    {
        var reduceMotion = UseReducedMotion();
        var suppressMotion = SystemAnimationPolicy.ShouldSuppressMotion(reduceMotion);
        var (isDismissing, setDismissing) = UseState(false);
        var message = Props.Message;

        UseEffect(() =>
        {
            var cancellation = new CancellationTokenSource();
            _ = RunLifetimeAsync(cancellation.Token);
            return () =>
            {
                cancellation.Cancel();
                cancellation.Dispose();
            };

            async Task RunLifetimeAsync(CancellationToken cancellationToken)
            {
                try
                {
                    if (!message.HasEntered)
                    {
                        // Let WinUI commit the initial off-screen visual before starting the entrance.
                        await Task.Yield();
                        cancellationToken.ThrowIfCancellationRequested();
                        Props.MarkEntered(message.Id);
                    }

                    var remaining = Math.Max(0, message.ExpiresAtTick - Environment.TickCount64);
                    await Task.Delay(TimeSpan.FromMilliseconds(remaining), cancellationToken);
                    setDismissing(true);

                    if (!suppressMotion)
                        await Task.Delay(ExitDuration, cancellationToken);
                    Props.Remove(message.Id);
                }
                catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
                {
                    // The message was closed manually or the stack was unmounted.
                }
            }
        }, message.Id);

        return (InfoBar(message.Title, message.Message) with
            {
                IsOpen = true,
                IsClosable = true,
                OnClosed = () => Props.Remove(message.Id),
            })
            .Severity(message.Severity)
            .Translation(0, message.HasEntered ? 0 : -72, 0)
            // XAML 隐式 transition（Vector3/ScalarTransition）与合成
            // KeyFrameAnimation 的 Zero 非法性不同：前者接受零值。但
            // 「瞬时」档统一用 AnimationDuration.Instant（1ms，视觉等价）
            // ——同口径消同型隐患，由 TransientInfoBarStackTests 回归覆盖
            // （挂载＋进入＋退出全不炸 render）。
            .TranslationTransition(new()
            {
                Duration = suppressMotion ? AnimationDuration.Instant : EnterDuration,
            })
            .Opacity(isDismissing || !message.HasEntered ? 0 : 1)
            .OpacityTransition(suppressMotion ? AnimationDuration.Instant :
                isDismissing ? ExitDuration : EnterDuration);
    }
}
