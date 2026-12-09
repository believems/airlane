using System.Net;
using System.Net.Sockets;
using LocalSendDotNet;

namespace AirLane.Models;

enum AutoSaveMode
{
    Off,
    Favorites,
    On,
}

/// <summary>入站传输的门卫档位，与 AutoSave（放行后的存盘行为）是并存的两维度。</summary>
enum ReceiveAccessMode
{
    Off,
    TrustedOnly,
    Ask,
    FullAccess,
}

/// <summary>接收访问档位的 snake_case 存储与 CLI 取值（对齐 macOS ReceivePolicy 原始值）。</summary>
static class ReceiveAccessStorage
{
    public static string ToValue(ReceiveAccessMode mode) => mode switch
    {
        ReceiveAccessMode.Off => "off",
        ReceiveAccessMode.TrustedOnly => "trusted_only",
        ReceiveAccessMode.Ask => "ask",
        ReceiveAccessMode.FullAccess => "full_access",
        _ => throw new InvalidOperationException($"Unknown receive access mode: {mode}"),
    };

    public static ReceiveAccessMode? Parse(string? value) => value?.Trim().ToLowerInvariant() switch
    {
        "off" => ReceiveAccessMode.Off,
        "trusted_only" => ReceiveAccessMode.TrustedOnly,
        "ask" => ReceiveAccessMode.Ask,
        "full_access" => ReceiveAccessMode.FullAccess,
        _ => null,
    };
}

enum NotificationDefaultAction
{
    OpenFile,
    ShowInFolder,
}

sealed record AppSettings(
    string Alias,
    AutoSaveMode AutoSave,
    ReceiveAccessMode ReceiveAccess,
    int ThemeIndex,
    int LanguageIndex,
    bool MinimizeToTray,
    bool TrayClickOpensFlyout,
    bool StartWithWindows,
    bool ShowFavoriteDevicesInWindowsShare,
    bool NotificationsEnabled,
    NotificationDefaultAction NotificationDefaultAction,
    bool KeepItemsForMultipleReceivers,
    bool VerifyChecksumsOnSend,
    bool ExpandDragDropToEntireApp,
    bool FilePreviewEnabled,
    FilePreviewProvider PreviewProvider,
    string PowerToysPeekExecutablePath,
    string QuickLookExecutablePath,
    bool SaveReceiveHistory,
    bool VerifyChecksumsOnReceive,
    bool ReceivePinEnabled,
    string ReceivePin,
    bool FavoritesOnly,
    string DownloadDirectory,
    LocalSendDeviceType DeviceType,
    string DeviceModel,
    int Port,
    int DiscoveryTimeoutMs,
    bool EnableHttps,
    string MulticastGroup,
    IReadOnlyList<string>? NetworkWhitelist,
    IReadOnlyList<string>? NetworkBlacklist,
    bool ShowExplorerContextMenu)
{
    // Null marks legacy settings that still need automatic tool discovery.
    // An explicit empty list means the user removed every tool.
    public IReadOnlyList<FilePreviewProvider>? PreviewProviders { get; init; }
    public bool ShowInSendToMenu { get; init; }
    public bool ShowJumpList { get; init; } = true;
    public bool ShowFavoriteDevicesInExplorerMenu { get; init; }
    public bool AutoReturnAfterReceive { get; init; }
    public bool ShowReceiveBadge { get; init; } = true;
    public bool UseTopNavigationWhenNarrow { get; init; }
    public bool ReceiveInBackground { get; init; } = true;

    public static readonly AppSettings Default = new(
        Alias: string.IsNullOrWhiteSpace(Environment.UserName) ? Environment.MachineName : Environment.UserName,
        AutoSave: AutoSaveMode.Off,
        // Ask keeps the historical confirm-every-request behavior for existing installs.
        ReceiveAccess: ReceiveAccessMode.Ask,
        ThemeIndex: 0,
        LanguageIndex: 0,
        MinimizeToTray: true,
        TrayClickOpensFlyout: true,
        StartWithWindows: false,
        ShowFavoriteDevicesInWindowsShare: false,
        NotificationsEnabled: true,
        NotificationDefaultAction: NotificationDefaultAction.OpenFile,
        KeepItemsForMultipleReceivers: false,
        VerifyChecksumsOnSend: true,
        ExpandDragDropToEntireApp: true,
        FilePreviewEnabled: false,
        PreviewProvider: FilePreviewProvider.PowerToysPeek,
        PowerToysPeekExecutablePath: "",
        QuickLookExecutablePath: "",
        SaveReceiveHistory: true,
        VerifyChecksumsOnReceive: true,
        ReceivePinEnabled: false,
        ReceivePin: "1234",
        FavoritesOnly: false,
        DownloadDirectory: AppPlatform.DefaultDownloadDirectory,
        DeviceType: LocalSendDeviceType.Desktop,
        DeviceModel: "",
        Port: LocalSendOptions.DefaultPort,
        DiscoveryTimeoutMs: 500,
        EnableHttps: true,
        MulticastGroup: LocalSendOptions.DefaultMulticastAddress.ToString(),
        NetworkWhitelist: null,
        NetworkBlacklist: null,
        ShowExplorerContextMenu: true);

    public string ResolvedAlias =>
        string.IsNullOrWhiteSpace(Alias) ? Default.Alias : Alias.Trim();

    public string ResolvedDeviceModel =>
        string.IsNullOrWhiteSpace(DeviceModel) ? Environment.MachineName : DeviceModel.Trim();

    public string? ResolvedReceivePin =>
        ReceivePinEnabled && !string.IsNullOrWhiteSpace(ReceivePin) ? ReceivePin.Trim() : null;

    public IPAddress ResolvedMulticastAddress =>
        IPAddress.TryParse(MulticastGroup, out var address)
        && address.AddressFamily == AddressFamily.InterNetwork
            ? address
            : LocalSendOptions.DefaultMulticastAddress;
}
