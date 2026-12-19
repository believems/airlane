using System.Net;
using System.Net.Sockets;
using LocalSendDotNet;

namespace AirLane.Models;

/// <summary>入站传输的门卫档位，接收行为的唯一维度（对齐 macOS ReceivePolicy）。</summary>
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
    // 通知四分类子开关（母闸 NotificationsEnabled 关=全关，子值保留待恢复）：
    // 接收请求/传输结果（完成+失败）/剪贴板同步（设备间）/Web 分享（Web 上传
    // 完成+Web 剪贴板形态）。默认全开与单闸时代行为一致（存量用户零变化）。
    public bool NotificationsIncomingEnabled { get; init; } = true;
    public bool NotificationsTransfersEnabled { get; init; } = true;
    public bool NotificationsClipboardSyncEnabled { get; init; } = true;
    public bool NotificationsWebShareEnabled { get; init; } = true;
    public bool ClipboardSyncEnabled { get; init; }
    public IReadOnlyList<string> ClipboardSyncTargetFingerprints { get; init; } = [];
    /// <summary>Web 分享访问口令（null=未配置：启用 Web 分享时自动生成落盘；显式关闭口令清空——明文字段，分享页明文展示）。</summary>
    public string? WebSharePin { get; init; }
    public bool ClipboardImageSyncEnabled { get; init; }
    public bool ScreenshotSyncEnabled { get; init; }
    public string? ScreenshotSyncTargetFingerprint { get; init; }
    /// <summary>操作日志开关（默认开）：关闭仅停用户动作面日志，诊断日志照常。</summary>
    public bool OperationLogEnabled { get; init; } = true;

    public static readonly AppSettings Default = new(
        Alias: string.IsNullOrWhiteSpace(Environment.UserName) ? Environment.MachineName : Environment.UserName,
        // 对齐 macOS ReceivePolicy 默认 full_access；老存档的显式档位由解析层保留。
        ReceiveAccess: ReceiveAccessMode.FullAccess,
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
