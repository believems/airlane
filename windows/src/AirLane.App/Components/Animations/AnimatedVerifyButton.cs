using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Animations;

sealed record AnimatedVerifyButtonProps(
    int SuccessVersion,
    string AutomationName,
    Action OnClick,
    string? SuccessAnnouncement = null,
    bool IsEnabled = true,
    bool Succeeded = true,
    string? AutomationId = null);

sealed class AnimatedVerifyButton : Component<AnimatedVerifyButtonProps>
{
    public override Element Render()
    {
        var reduceMotion = UseReducedMotion();
        var announce = this.UseAnnounce();
        var previousVersion = UseRef(Props.SuccessVersion);
        var outgoing = UseRef<FrameworkElement?>(null);
        var incoming = UseRef<FrameworkElement?>(null);
        UseEffect(() =>
        {
            var incremented = Props.SuccessVersion > previousVersion.Current;
            previousVersion.Current = Props.SuccessVersion;
            if (incremented && outgoing.Current is { } outElement && incoming.Current is { } inElement)
                AnimatedFeedback.PlayCrossfade(outElement, inElement, !reduceMotion);
            if (incremented && !string.IsNullOrWhiteSpace(Props.SuccessAnnouncement))
                announce.Announce(Props.SuccessAnnouncement);
        }, Props.SuccessVersion, Props.SuccessAnnouncement);

        // 与 AnimatedCopyButton 同一时序与缓动：源图标缩小淡出、成功/失败
        // 图标弹出淡入、停留后回源图标。
        var verifyIcon = FeedbackIcon(AppIcons.Verify, outgoing);
        var successIcon = FeedbackIcon(Props.Succeeded ? AppIcons.Success : AppIcons.Error, incoming)
            .Opacity(0);

        return Button(
                Grid(columns: [GridSize.Auto], rows: [GridSize.Auto],
                        verifyIcon, successIcon, announce.Region)
                    .Size(24, 24)
                    .HAlign(HorizontalAlignment.Center)
                    .VAlign(VerticalAlignment.Center),
                Props.OnClick)
            .SubtleButton()
            .MinWidth(0)
            .MinHeight(0)
            .Size(40, 40)
            .Padding(0, 0)
            .HorizontalContentAlignment(HorizontalAlignment.Center)
            .VerticalContentAlignment(VerticalAlignment.Center)
            .AutomationName(Props.AutomationName)
            .AutomationId(Props.AutomationId ?? "")
            .ToolTip(Props.AutomationName)
            .IsEnabled(Props.IsEnabled);
    }

    private static Element FeedbackIcon(string glyph, Ref<FrameworkElement?> mounted) =>
        Border(Icon(FontIcon(glyph, fontSize: 20))
                .AccessibilityHidden())
            .Size(24, 24)
            .HAlign(HorizontalAlignment.Center)
            .VAlign(VerticalAlignment.Center)
            .OnMount(element => mounted.Current = element);
}
