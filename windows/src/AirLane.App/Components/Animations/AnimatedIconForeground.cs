using System.Runtime.CompilerServices;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace AirLane.Components.Animations;

// LottieGen sources share this WinUI interface; no reflection, generated-code
// changes or per-icon adapters are needed to update their theme property.
static class AnimatedIconForeground
{
    public static void Apply(FrameworkElement element, IAnimatedVisualSource2 source,
        Control? owner = null, bool isChecked = false, bool critical = false)
    {
        var theme = owner?.ActualTheme ?? element.ActualTheme;
        if (theme == ElementTheme.Default && element.XamlRoot?.Content is FrameworkElement root)
            theme = root.ActualTheme;
        var isDark = theme == ElementTheme.Dark;

        if (owner is ToggleButton toggle)
        {
            // The animation overlays the button instead of living in its
            // ContentPresenter. Resolve the same state resource on the native
            // button, where WinUI honors local themes and resource overrides.
            // Both state resources are applied per state and re-resolved on
            // theme flips so unchecking cannot retain the accent foreground.
            ApplyToggleForeground(toggle, isChecked, isDark);
            if (!ThemeFollows.TryGetValue(toggle, out _))
            {
                var follow = new ThemeFollow();
                ThemeFollows.Add(toggle, follow);
                toggle.ActualThemeChanged += follow.OnThemeChanged;
                toggle.Unloaded += follow.OnUnloaded;
            }
        }

        Color color;
        if (critical && ThemeRef.Resolve("SystemFillColorCriticalBrush", isDark) is SolidColorBrush criticalBrush)
            color = criticalBrush.Color;
        else if (owner?.Foreground is SolidColorBrush foreground && (!isChecked || owner is ToggleButton))
            color = foreground.Color;
        else if (isChecked)
            // Before the button is mounted, fall back to the semantic accent
            // text brush. Loaded reapplies the element-scoped native resolution.
            color = ThemeRef.Resolve("TextOnAccentFillColorPrimaryBrush", isDark) is SolidColorBrush selected
                ? selected.Color : isDark ? Microsoft.UI.Colors.Black : Microsoft.UI.Colors.White;
        else
            // Match regular WinUI text instead of assuming every theme uses
            // pure black/white. Keep a fallback for pre-mount resource lookup.
            color = ThemeRef.Resolve("TextFillColorPrimaryBrush", isDark) is SolidColorBrush primary
                ? primary.Color : isDark ? Microsoft.UI.Colors.White : Microsoft.UI.Colors.Black;

        source.SetColorProperty("Foreground", color);
    }

    // Theme-follow registrations for toggle buttons: weak keys let a collected
    // button drop its registration, and Unloaded unhooks so nothing outlives
    // the control. A cached page re-registers through its next Apply.
    private static readonly ConditionalWeakTable<ToggleButton, ThemeFollow> ThemeFollows = new();

    private static void ApplyToggleForeground(ToggleButton toggle, bool isChecked, bool isDark)
    {
        // A failed resolution keeps the existing foreground, so the color chain
        // in Apply falls back to its semantic text brushes.
        if (ThemeRef.Resolve(isChecked ? "ToggleButtonForegroundChecked" : "ToggleButtonForeground", isDark)
            is SolidColorBrush stateBrush)
            toggle.Foreground = stateBrush;
    }

    private sealed class ThemeFollow
    {
        public void OnThemeChanged(FrameworkElement sender, object args)
        {
            if (sender is ToggleButton toggle)
                ApplyToggleForeground(toggle, toggle.IsChecked is true, sender.ActualTheme == ElementTheme.Dark);
        }

        public void OnUnloaded(object sender, RoutedEventArgs args)
        {
            if (sender is not ToggleButton toggle)
                return;

            toggle.ActualThemeChanged -= OnThemeChanged;
            toggle.Unloaded -= OnUnloaded;
            ThemeFollows.Remove(toggle);
        }
    }
}
