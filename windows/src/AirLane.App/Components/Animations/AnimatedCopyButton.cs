using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Animations;

sealed record AnimatedCopyButtonProps(
    int SuccessVersion,
    string AutomationName,
    Action OnClick,
    string? SuccessAnnouncement = null,
    string? ToolTip = null,
    bool IsEnabled = true);

sealed class AnimatedCopyButton : Component<AnimatedCopyButtonProps>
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

        return Button(
                Grid(
                    columns: [GridSize.Auto],
                    rows: [GridSize.Auto],
                    Border(Icon(AppIcons.Copy).AccessibilityHidden())
                        .OnMount(element => outgoing.Current = element),
                    Border(Icon(AppIcons.Success).AccessibilityHidden())
                        .Opacity(0)
                        .OnMount(element => incoming.Current = element),
                    announce.Region),
                Props.OnClick)
            .SubtleButton()
            .MinWidth(40)
            .MinHeight(40)
            .AutomationName(Props.AutomationName)
            .ToolTip(Props.ToolTip ?? Props.AutomationName)
            .IsEnabled(Props.IsEnabled);
    }
}
