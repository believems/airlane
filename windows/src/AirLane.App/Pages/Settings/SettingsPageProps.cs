using LocalSendDotNet;

namespace AirLane.Pages.Settings;

sealed record SettingsPageProps(
    AppSettings Settings,
    AppRuntimeState Runtime,
    Action<Func<AppSettings, AppSettings>> UpdateSettings,
    Action<Func<AppSettings, AppSettings>> ApplyAndRestartServer,
    Action StopServer,
    LocalSendNode? Node);
