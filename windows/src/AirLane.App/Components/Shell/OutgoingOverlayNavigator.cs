using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Navigation;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Components.Devices.DeviceVisuals;

namespace AirLane.Components.Shell;

sealed record OutgoingOverlayNavigatorProps(
    Element MainContent,
    OutgoingTransferViewState? Transfer,
    Action Close,
    bool IsPresented);

sealed class OutgoingOverlayNavigator : Component<OutgoingOverlayNavigatorProps>
{
    private enum Scene { Main, Transfer }

    public override Element Render()
    {
        var navigation = UseNavigation(Scene.Main);
        var lastTransfer = UseRef<OutgoingTransferViewState?>();
        if (Props.Transfer is { } transfer)
            lastTransfer.Current = transfer;
        // 全动画挂点统一判据：suppress（reduce-motion 或系统
        // ClientAreaAnimation 关）＝导航瞬时切换（None，不挂合成过渡）。
        var suppressMotion = SystemAnimationPolicy.ShouldSuppressMotion(UseReducedMotion());

        UseEffect(() =>
        {
            if (Props.Transfer is { } current && navigation.CurrentRoute == Scene.Main)
            {
                navigation.Navigate(Scene.Transfer, new NavigateOptions
                {
                    Transition = suppressMotion ? NavigationTransition.None : NavigationTransition.Fade(),
                    ConnectedAnimationKey = DeviceDetailsAnimationKey(current.Receiver.Fingerprint),
                });
            }
            else if (Props.Transfer is null && navigation.CurrentRoute == Scene.Transfer)
                navigation.GoBack();
        }, Props.Transfer is null, Props.Transfer?.Receiver.Fingerprint);

        return NavigationHost(navigation, scene => scene switch
        {
            Scene.Main => Props.MainContent,
            // Retain the final snapshot until GoBack has captured the outgoing card.
            Scene.Transfer when lastTransfer.Current is { } current =>
                Component<OutgoingTransferOverlay, OutgoingTransferOverlayProps>(new(
                    current, Props.Close, Props.IsPresented)).WithKey(current.Receiver.Fingerprint),
            Scene.Transfer => Empty(),
            _ => throw new ArgumentOutOfRangeException(nameof(scene)),
        }) with
        {
            Transition = NavigationTransition.None,
            CacheMode = NavigationCacheMode.Enabled,
            CacheSize = 1,
        };
    }
}
