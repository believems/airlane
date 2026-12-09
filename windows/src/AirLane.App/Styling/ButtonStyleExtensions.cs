using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;

namespace AirLane.Styling;

static class ButtonStyleExtensions
{
    public static ButtonElement GhostButton(this ButtonElement button) =>
        button.Resources(static resources => resources
            .Set("ButtonBackground", Theme.Ref("SubtleFillColorTransparentBrush"))
            .Set("ButtonBackgroundPointerOver", Theme.Ref("SubtleFillColorSecondaryBrush"))
            .Set("ButtonBackgroundPressed", Theme.Ref("SubtleFillColorTertiaryBrush"))
            .Set("ButtonBorderBrush", Theme.Ref("SubtleFillColorTransparentBrush"))
            .Set("ButtonBorderBrushPointerOver", Theme.Ref("SubtleFillColorTransparentBrush"))
            .Set("ButtonBorderBrushPressed", Theme.Ref("SubtleFillColorTransparentBrush"))
            .Set("ButtonBorderBrushDisabled", Theme.Ref("SubtleFillColorTransparentBrush")));

    public static ButtonElement CriticalButton(this ButtonElement button, bool highContrast) =>
        highContrast
            ? button.Resources(static resources => resources
                .Set("ButtonBackground", Theme.Ref("SystemColorButtonFaceColorBrush"))
                .Set("ButtonBackgroundPointerOver", Theme.Ref("SystemColorHighlightColorBrush"))
                .Set("ButtonBackgroundPressed", Theme.Ref("SystemColorHighlightColorBrush"))
                .Set("ButtonBackgroundDisabled", Theme.Ref("SystemColorButtonFaceColorBrush"))
                .Set("ButtonForeground", Theme.Ref("SystemColorButtonTextColorBrush"))
                .Set("ButtonForegroundPointerOver", Theme.Ref("SystemColorHighlightTextColorBrush"))
                .Set("ButtonForegroundPressed", Theme.Ref("SystemColorHighlightTextColorBrush"))
                .Set("ButtonForegroundDisabled", Theme.Ref("SystemColorGrayTextColorBrush"))
                .Set("ButtonBorderBrush", Theme.Ref("SystemColorButtonTextColorBrush"))
                .Set("ButtonBorderBrushPointerOver", Theme.Ref("SystemColorHighlightColorBrush"))
                .Set("ButtonBorderBrushPressed", Theme.Ref("SystemColorHighlightColorBrush"))
                .Set("ButtonBorderBrushDisabled", Theme.Ref("SystemColorGrayTextColorBrush")))
            : button.Resources(static resources => resources
                .Set("ButtonBackground", AirLaneThemeResources.CriticalFill)
                .Set("ButtonBackgroundPointerOver", AirLaneThemeResources.CriticalFillPointerOver)
                .Set("ButtonBackgroundPressed", AirLaneThemeResources.CriticalFillPressed)
                .Set("ButtonBackgroundDisabled", Theme.ControlFillDisabled)
                .Set("ButtonForeground", AirLaneThemeResources.CriticalForeground)
                .Set("ButtonForegroundPointerOver", AirLaneThemeResources.CriticalForeground)
                .Set("ButtonForegroundPressed", AirLaneThemeResources.CriticalForeground)
                .Set("ButtonForegroundDisabled", Theme.DisabledText)
                .Set("ButtonBorderBrush", AirLaneThemeResources.CriticalFill)
                .Set("ButtonBorderBrushPointerOver", AirLaneThemeResources.CriticalFillPointerOver)
                .Set("ButtonBorderBrushPressed", AirLaneThemeResources.CriticalFillPressed)
                .Set("ButtonBorderBrushDisabled", Theme.Ref("ControlFillColorTransparentBrush")));
}
