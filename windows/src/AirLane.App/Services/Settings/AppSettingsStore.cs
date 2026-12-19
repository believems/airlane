using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using System.Text.Json.Serialization;
using AirLane.Services.Secrets;
using LocalSendDotNet;
using Microsoft.Extensions.Logging;

namespace AirLane.Services.Settings;

static class AppSettingsStore
{
    private static readonly string DefaultFilePath = Path.Combine(AppPlatform.DataDirectory, "settings.json");
    private static string? _filePathOverride;
    private static volatile AppSettings? _cached;
    private static readonly Lock Gate = new();
    // 接收 PIN 解密失败留痕（设置页 PIN 行内联状态的强制可见依据；每次
    // 冷 Load 重算，用户重输保存后随新档清除）。
    private static bool _receivePinUnreadable;

    /// <summary>测试用存储文件重定向（TrustedDeviceStore.FilePathOverride 同式）：写入即失效缓存，测试不落真实用户数据。</summary>
    internal static string? FilePathOverride
    {
        get => _filePathOverride;
        set
        {
            _filePathOverride = value;
            lock (Gate)
            {
                _cached = null;
                _receivePinUnreadable = false;
            }
        }
    }

    private static string FilePath => _filePathOverride ?? DefaultFilePath;

    /// <summary>接收 PIN 是否解密失败（按未配置口径 fail-open 防锁死；设置页内联提示不经通知门控）。</summary>
    internal static bool ReceivePinUnreadable
    {
        get
        {
            lock (Gate)
                return _receivePinUnreadable;
        }
    }

    public static event Action? Changed;

    public static AppSettings Load()
    {
        lock (Gate)
            return LoadCore();
    }

    private static AppSettings LoadCore()
    {
        if (_cached is { } cached)
            return cached;

        _receivePinUnreadable = false;
        try
        {
            var stored = File.Exists(FilePath)
                ? JsonSerializer.Deserialize(
                    File.ReadAllText(FilePath),
                    AppSettingsJsonContext.Default.AppSettingsFile)
                : null;
            // 接收 PIN 一次性迁移（与 trusted-devices.json 相互独立、无顺序
            // 要求）：密文形态解密入内存档（盘上密文不动）；非空且无 dpapi:
            // 前缀＝明文旧值置脏，解析后一次重写（幂等：重跑时已带前缀零写
            // 盘；中途崩溃半迁移态由前缀判据收敛）。解密失败按未配置口径
            // （fail-open 防锁死）＋诊断留痕＋内联状态留痕（不含 PIN 值）。
            var pinDirty = false;
            if (stored is not null && !string.IsNullOrWhiteSpace(stored.ReceivePin))
            {
                if (DpapiPinCipher.IsEncrypted(stored.ReceivePin))
                {
                    var plain = DpapiPinCipher.Decrypt(stored.ReceivePin, out var win32Error);
                    if (plain is null)
                    {
                        _receivePinUnreadable = true;
                        stored.ReceivePin = null;
                        // 诊断契约（与受信任设备同口径）：携带解密错误码、永不携带
                        // PIN 值；接收 PIN 为应用级设置，无设备指纹/别名维度。
                        var win32Detail = win32Error is { } code ? $" (Win32 error {code})" : string.Empty;
                        AppDiagnostics.Write(
                            LogLevel.Warning,
                            AppIdentity.Name,
                            $"Could not decrypt the receive PIN{win32Detail}; it is treated as not configured and can be re-entered in Settings");
                    }
                    else
                        stored.ReceivePin = plain;
                }
                else
                    pinDirty = true;
            }

            // 存量端口档值归一（一次性迁移，与 PIN 迁移同构）：旧默认 53317 视为
            // 默认值落盘，归一为新默认并置脏重写盘档（幂等：重跑时档内已是新
            // 默认不再触发；中途崩溃半迁移态由值判据收敛）。「用户显式设回
            // 53317」与「旧默认值落盘」不可区分，按默认处理。归一必须落盘
            // （置脏触发重写）：纯内存归一下短路判定恒满足，盘档永不收敛。
            var portDirty = false;
            if (stored is not null && stored.Port == 53317)
            {
                stored.Port = LocalSendOptions.DefaultPort;
                portDirty = true;
            }

            var loaded = stored?.ToSettings() ?? AppSettings.Default;
            // 解密失败按未配置口径（§3.5 fail-open 防锁死）：启用但空＝协议层
            // 不要求 PIN；盘上垃圾 blob 保持原样（重输保存才覆写），跨启动
            // 状态稳定。
            if (_receivePinUnreadable)
                loaded = loaded with { ReceivePin = string.Empty };
            var detected = loaded;
            if (loaded.PreviewProviders is null || stored?.FilePreviewPathsAreOverrides != true)
            {
                var paths = FilePreviewLauncher.DetectInstalledExecutables(
                    null, null);
                detected = FilePreviewSettings.MigrateDetectedTools(loaded, paths.PowerToysPeek, paths.QuickLook,
                    clearDetectedPaths: stored?.FilePreviewPathsAreOverrides != true);
            }

            _cached = detected;

            if (!pinDirty && !portDirty && detected == loaded && stored?.FilePreviewPathsAreOverrides == true) return detected;
            try
            {
                var wrote = Write(detected);
                if (wrote && pinDirty)
                    AppDiagnostics.LogOperation("Legacy PIN values migrated to DPAPI storage.");
                if (wrote && portDirty)
                    AppDiagnostics.LogOperation("Legacy default port settings migrated to the new default.");
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                AppDiagnostics.Report("Could not persist detected file preview tools", exception);
            }

            return detected;
        }
        catch (Exception exception) when (exception is JsonException or IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not load application settings; defaults will be used", exception);
            return _cached = AppSettings.Default;
        }
    }

    public static void Save(AppSettings settings)
    {
        lock (Gate)
        {
            // Explicit apply saves before restarting; the subsequent render must not
            // write the same snapshot again. Do not publish a failed disk write.
            if (_cached == settings)
                return;
            var wrote = Write(settings);
            var previous = _cached;
            _cached = settings;
            if (wrote)
            {
                // 接收 PIN 变更留痕（操作日志动作名，无值）；保存成功即旧
                // blob 被覆写，解密失败留痕随之失效。
                if (previous is not null && !string.Equals(previous.ReceivePin, settings.ReceivePin, StringComparison.Ordinal))
                    AppDiagnostics.LogOperation(string.IsNullOrWhiteSpace(settings.ReceivePin)
                        ? "Receiver PIN cleared."
                        : "Receiver PIN set.");
                _receivePinUnreadable = false;
            }
        }

        Changed?.Invoke();
    }

    /// <summary>
    /// 单一写盘出口（设置保存与迁移重写共用）：接收 PIN 经 DPAPI 密封落盘
    /// （明文形态永不落盘硬边界）。密封失败＝上报（不含值）＋本次不写盘
    /// ＋内存档照常（返回 false，调用方按需留痕）＋下次写盘重试。降级留档：
    /// 旧版二进制读新档把密封值当比对值→接收闸锁死，需进设置页重输（破坏
    /// 性如实声明，不设兼容层）。
    /// </summary>
    private static bool Write(AppSettings settings)
    {
        var file = AppSettingsFile.FromSettings(settings);
        // 空码免密封：空串即「未设置」落盘语义（下次读取按缺省口径），不产
        // 无意义空密文 blob。
        if (file.ReceivePin is { Length: > 0 } pin)
        {
            var sealedPin = DpapiPinCipher.Encrypt(pin);
            if (sealedPin is null)
            {
                AppDiagnostics.Write(
                    LogLevel.Warning,
                    AppIdentity.Name,
                    "Could not encrypt the receive PIN for storage; the plaintext value was not written and will be retried on the next save");
                return false;
            }

            file.ReceivePin = sealedPin;
        }

        var json = JsonSerializer.Serialize(file, AppSettingsJsonContext.Default.AppSettingsFile);
        AtomicFile.WriteAllText(FilePath, json);
        return true;
    }
}

sealed class AppSettingsFile
{
    public string? Alias { get; set; }
    // Kept only to migrate settings written before AutoSave removal; the ignore
    // condition stops writing the null placeholders after the write path is gone.
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? AutoSave { get; set; }
    public string? ReceiveAccess { get; set; }
    public int? ThemeIndex { get; set; }
    public int? LanguageIndex { get; set; }
    public string? Language { get; set; }
    public bool? UseTopNavigationWhenNarrow { get; set; }
    public bool? MinimizeToTray { get; set; }
    public bool? TrayClickOpensFlyout { get; set; }
    public bool? StartWithWindows { get; set; }
    public bool? ShowFavoriteDevicesInWindowsShare { get; set; }
    public bool? NotificationsEnabled { get; set; }
    public bool? NotificationsIncomingEnabled { get; set; }
    public bool? NotificationsTransfersEnabled { get; set; }
    public bool? NotificationsClipboardSyncEnabled { get; set; }
    public bool? NotificationsWebShareEnabled { get; set; }
    public bool? ReceiveInBackground { get; set; }
    public string? NotificationDefaultAction { get; set; }
    public bool? KeepItemsForMultipleReceivers { get; set; }
    public bool? VerifyChecksumsOnSend { get; set; }
    public bool? ExpandDragDropToEntireApp { get; set; }
    public bool? FilePreviewEnabled { get; set; }
    public string? FilePreviewProvider { get; set; }
    public string[]? FilePreviewProviders { get; set; }

    public bool? FilePreviewPathsAreOverrides { get; set; }

    // Kept only to migrate settings written before preview providers were introduced.
    public bool? PowerToysPeekPreviewEnabled { get; set; }
    public string? PowerToysPeekExecutablePath { get; set; }
    public string? QuickLookExecutablePath { get; set; }
    public bool? SaveReceiveHistory { get; set; }
    public bool? AutoReturnAfterReceive { get; set; }
    public bool? ShowReceiveBadge { get; set; }
    public bool? VerifyChecksumsOnReceive { get; set; }
    public bool? ReceivePinEnabled { get; set; }
    public string? ReceivePin { get; set; }
    // Kept only to migrate settings written before AutoSave removal; the ignore
    // condition stops writing the null placeholders after the write path is gone.
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public bool? FavoritesOnly { get; set; }
    public string? DownloadDirectory { get; set; }
    public string? DeviceType { get; set; }
    public string? DeviceModel { get; set; }
    public int? Port { get; set; }
    public int? DiscoveryTimeoutMs { get; set; }
    public bool? EnableHttps { get; set; }
    public string? MulticastGroup { get; set; }
    public string[]? NetworkWhitelist { get; set; }
    public string[]? NetworkBlacklist { get; set; }
    public bool? ShowExplorerContextMenu { get; set; }
    public bool? ShowInSendToMenu { get; set; }
    public bool? ShowJumpList { get; set; }
    public bool? ShowFavoriteDevicesInExplorerMenu { get; set; }
    public bool? ClipboardSyncEnabled { get; set; }
    public string[]? ClipboardSyncTargetFingerprints { get; set; }
    // Web 分享访问口令（明文字段：分享页明文展示，无 DPAPI 语义——对端浏览器
    // 需可输入，本地存储面同收藏名）。null=未配置。
    public string? WebSharePin { get; set; }
    public bool? ClipboardImageSyncEnabled { get; set; }
    public bool? ScreenshotSyncEnabled { get; set; }
    public string? ScreenshotSyncTargetFingerprint { get; set; }
    public bool? OperationLogEnabled { get; set; }

    public static AppSettingsFile FromSettings(AppSettings settings) => new()
    {
        Alias = settings.Alias,
        ReceiveAccess = ReceiveAccessStorage.ToValue(settings.ReceiveAccess),
        ThemeIndex = settings.ThemeIndex,
        LanguageIndex = settings.LanguageIndex,
        Language = AppLanguages.ToStoredCulture(settings.LanguageIndex),
        UseTopNavigationWhenNarrow = settings.UseTopNavigationWhenNarrow,
        MinimizeToTray = settings.MinimizeToTray,
        TrayClickOpensFlyout = settings.TrayClickOpensFlyout,
        StartWithWindows = settings.StartWithWindows,
        ShowFavoriteDevicesInWindowsShare = settings.ShowFavoriteDevicesInWindowsShare,
        NotificationsEnabled = settings.NotificationsEnabled,
        NotificationsIncomingEnabled = settings.NotificationsIncomingEnabled,
        NotificationsTransfersEnabled = settings.NotificationsTransfersEnabled,
        NotificationsClipboardSyncEnabled = settings.NotificationsClipboardSyncEnabled,
        NotificationsWebShareEnabled = settings.NotificationsWebShareEnabled,
        ReceiveInBackground = settings.ReceiveInBackground,
        NotificationDefaultAction = settings.NotificationDefaultAction.ToString(),
        KeepItemsForMultipleReceivers = settings.KeepItemsForMultipleReceivers,
        VerifyChecksumsOnSend = settings.VerifyChecksumsOnSend,
        ExpandDragDropToEntireApp = settings.ExpandDragDropToEntireApp,
        FilePreviewEnabled = settings.FilePreviewEnabled,
        FilePreviewProvider = settings.PreviewProvider.ToString(),
        FilePreviewProviders = settings.PreviewProviders?.Select(provider => provider.ToString()).ToArray(),
        FilePreviewPathsAreOverrides = true,
        PowerToysPeekExecutablePath = settings.PowerToysPeekExecutablePath,
        QuickLookExecutablePath = settings.QuickLookExecutablePath,
        SaveReceiveHistory = settings.SaveReceiveHistory,
        AutoReturnAfterReceive = settings.AutoReturnAfterReceive,
        ShowReceiveBadge = settings.ShowReceiveBadge,
        VerifyChecksumsOnReceive = settings.VerifyChecksumsOnReceive,
        ReceivePinEnabled = settings.ReceivePinEnabled,
        ReceivePin = settings.ReceivePin,
        DownloadDirectory = settings.DownloadDirectory,
        DeviceType = settings.DeviceType.ToString(),
        DeviceModel = settings.DeviceModel,
        Port = settings.Port,
        DiscoveryTimeoutMs = settings.DiscoveryTimeoutMs,
        EnableHttps = settings.EnableHttps,
        MulticastGroup = settings.MulticastGroup,
        NetworkWhitelist = Copy(settings.NetworkWhitelist),
        NetworkBlacklist = Copy(settings.NetworkBlacklist),
        ShowExplorerContextMenu = settings.ShowExplorerContextMenu,
        ShowInSendToMenu = settings.ShowInSendToMenu,
        ShowJumpList = settings.ShowJumpList,
        ShowFavoriteDevicesInExplorerMenu = settings.ShowFavoriteDevicesInExplorerMenu,
        ClipboardSyncEnabled = settings.ClipboardSyncEnabled,
        ClipboardSyncTargetFingerprints = [.. settings.ClipboardSyncTargetFingerprints],
        WebSharePin = settings.WebSharePin,
        ClipboardImageSyncEnabled = settings.ClipboardImageSyncEnabled,
        ScreenshotSyncEnabled = settings.ScreenshotSyncEnabled,
        ScreenshotSyncTargetFingerprint = settings.ScreenshotSyncTargetFingerprint,
        OperationLogEnabled = settings.OperationLogEnabled,
    };

    // 旧 AutoSave 档位：仅存量 settings.json 迁移解析用（字段与公共枚举已删除）。
    private enum AutoSaveMode
    {
        Off,
        Favorites,
        On,
    }

    public AppSettings ToSettings()
    {
        var defaults = AppSettings.Default;
        // 旧 AutoSave 存量迁移（保守口径）：On 档位不动；Off+FullAccess→Ask 保逐次确认；
        // Favorites→Ask 为信任≈收藏的近似映射（未信任的收藏设备从自动收变确认）。
        // On+FavoritesOnly=true 旧形态先修正为 Favorites；迁移只改内存档位，旧键随
        // 下一次写盘（用户保存设置或文件预览检测触发）自然丢弃，期间反复重读幂等。
        var receiveAccess = ReceiveAccessStorage.Parse(ReceiveAccess) ?? defaults.ReceiveAccess;
        if (Enum.TryParse<AutoSaveMode>(AutoSave, ignoreCase: true, out var legacyAutoSave))
        {
            if (legacyAutoSave == AutoSaveMode.On && FavoritesOnly == true)
                legacyAutoSave = AutoSaveMode.Favorites;
            if ((legacyAutoSave == AutoSaveMode.Off && receiveAccess == ReceiveAccessMode.FullAccess)
                || legacyAutoSave == AutoSaveMode.Favorites)
                receiveAccess = ReceiveAccessMode.Ask;
        }

        return defaults with
        {
            Alias = string.IsNullOrWhiteSpace(Alias) ? defaults.Alias : Alias.Trim(),
            ReceiveAccess = receiveAccess,
            ThemeIndex = ThemeIndex is >= 0 and <= 2 ? ThemeIndex.Value : defaults.ThemeIndex,
            LanguageIndex = LanguageIndex is { } language && AppLanguages.IsValidIndex(language)
                ? language
                : defaults.LanguageIndex,
            UseTopNavigationWhenNarrow = UseTopNavigationWhenNarrow ?? defaults.UseTopNavigationWhenNarrow,
            MinimizeToTray = MinimizeToTray ?? defaults.MinimizeToTray,
            TrayClickOpensFlyout = TrayClickOpensFlyout ?? defaults.TrayClickOpensFlyout,
            StartWithWindows = StartWithWindows ?? defaults.StartWithWindows,
            ShowFavoriteDevicesInWindowsShare = ShowFavoriteDevicesInWindowsShare
                                                ?? defaults.ShowFavoriteDevicesInWindowsShare,
            NotificationsEnabled = NotificationsEnabled ?? defaults.NotificationsEnabled,
            NotificationsIncomingEnabled = NotificationsIncomingEnabled ?? defaults.NotificationsIncomingEnabled,
            NotificationsTransfersEnabled = NotificationsTransfersEnabled ?? defaults.NotificationsTransfersEnabled,
            NotificationsClipboardSyncEnabled = NotificationsClipboardSyncEnabled ?? defaults.NotificationsClipboardSyncEnabled,
            NotificationsWebShareEnabled = NotificationsWebShareEnabled ?? defaults.NotificationsWebShareEnabled,
            ReceiveInBackground = ReceiveInBackground ?? defaults.ReceiveInBackground,
            NotificationDefaultAction = Enum.TryParse<NotificationDefaultAction>(
                NotificationDefaultAction,
                ignoreCase: true,
                out var notificationDefaultAction)
                ? notificationDefaultAction
                : defaults.NotificationDefaultAction,
            KeepItemsForMultipleReceivers = KeepItemsForMultipleReceivers ?? defaults.KeepItemsForMultipleReceivers,
            VerifyChecksumsOnSend = VerifyChecksumsOnSend ?? defaults.VerifyChecksumsOnSend,
            ExpandDragDropToEntireApp = ExpandDragDropToEntireApp ?? defaults.ExpandDragDropToEntireApp,
            FilePreviewEnabled = FilePreviewEnabled
                                 ?? PowerToysPeekPreviewEnabled
                                 ?? defaults.FilePreviewEnabled,
            PreviewProvider = Enum.TryParse<FilePreviewProvider>(
                FilePreviewProvider,
                ignoreCase: true,
                out var previewProvider)
                ? previewProvider
                : defaults.PreviewProvider,
            PreviewProviders = FilePreviewSettings.ParseProviders(FilePreviewProviders),
            PowerToysPeekExecutablePath = string.IsNullOrWhiteSpace(PowerToysPeekExecutablePath)
                ? defaults.PowerToysPeekExecutablePath
                : PowerToysPeekExecutablePath.Trim().Trim('"'),
            QuickLookExecutablePath = string.IsNullOrWhiteSpace(QuickLookExecutablePath)
                ? defaults.QuickLookExecutablePath
                : QuickLookExecutablePath.Trim().Trim('"'),
            SaveReceiveHistory = SaveReceiveHistory ?? defaults.SaveReceiveHistory,
            AutoReturnAfterReceive = AutoReturnAfterReceive ?? defaults.AutoReturnAfterReceive,
            ShowReceiveBadge = ShowReceiveBadge ?? defaults.ShowReceiveBadge,
            VerifyChecksumsOnReceive = VerifyChecksumsOnReceive ?? defaults.VerifyChecksumsOnReceive,
            ReceivePinEnabled = ReceivePinEnabled ?? defaults.ReceivePinEnabled,
            ReceivePin = string.IsNullOrWhiteSpace(ReceivePin) ? defaults.ReceivePin : ReceivePin.Trim(),
            DownloadDirectory = string.IsNullOrWhiteSpace(DownloadDirectory)
                ? defaults.DownloadDirectory
                : DownloadDirectory,
            DeviceType = Enum.TryParse<LocalSendDeviceType>(DeviceType, ignoreCase: true, out var deviceType)
                ? deviceType
                : defaults.DeviceType,
            DeviceModel = DeviceModel ?? defaults.DeviceModel,
            Port = Port is >= 1 and <= ushort.MaxValue ? Port.Value : defaults.Port,
            DiscoveryTimeoutMs = DiscoveryTimeoutMs is > 0 ? DiscoveryTimeoutMs.Value : defaults.DiscoveryTimeoutMs,
            EnableHttps = EnableHttps ?? defaults.EnableHttps,
            MulticastGroup = IsMulticastGroup(MulticastGroup) ? MulticastGroup! : defaults.MulticastGroup,
            NetworkWhitelist = Copy(NetworkWhitelist),
            NetworkBlacklist = NetworkWhitelist is null ? Copy(NetworkBlacklist) : null,
            ShowExplorerContextMenu = ShowExplorerContextMenu ?? defaults.ShowExplorerContextMenu,
            ShowInSendToMenu = ShowInSendToMenu ?? defaults.ShowInSendToMenu,
            ShowJumpList = ShowJumpList ?? defaults.ShowJumpList,
            ShowFavoriteDevicesInExplorerMenu = ShowFavoriteDevicesInExplorerMenu
                                                ?? defaults.ShowFavoriteDevicesInExplorerMenu,
            ClipboardSyncEnabled = ClipboardSyncEnabled ?? defaults.ClipboardSyncEnabled,
            ClipboardSyncTargetFingerprints = NormalizeFingerprints(ClipboardSyncTargetFingerprints),
            WebSharePin = string.IsNullOrWhiteSpace(WebSharePin) ? null : WebSharePin.Trim(),
            ClipboardImageSyncEnabled = ClipboardImageSyncEnabled ?? defaults.ClipboardImageSyncEnabled,
            ScreenshotSyncEnabled = ScreenshotSyncEnabled ?? defaults.ScreenshotSyncEnabled,
            ScreenshotSyncTargetFingerprint = string.IsNullOrWhiteSpace(ScreenshotSyncTargetFingerprint)
                ? null
                : ScreenshotSyncTargetFingerprint.Trim().ToUpperInvariant(),
            OperationLogEnabled = OperationLogEnabled ?? defaults.OperationLogEnabled,
        };
    }

    private static string[]? Copy(IReadOnlyList<string>? values) =>
        values is null ? null : [.. values];

    /// <summary>剪贴板同步目标指纹清洗：去空白、去重、大小写规整（fingerprint 比对口径 Ordinal）。</summary>
    private static string[] NormalizeFingerprints(string[]? values) =>
        values?
            .Where(static value => !string.IsNullOrWhiteSpace(value))
            .Select(static value => value.Trim().ToUpperInvariant())
            .Distinct(StringComparer.Ordinal)
            .ToArray()
        ?? [];


    private static bool IsMulticastGroup(string? value) =>
        !string.IsNullOrWhiteSpace(value)
        && IPAddress.TryParse(value, out var address)
        && address.AddressFamily == AddressFamily.InterNetwork;
}

[JsonSourceGenerationOptions(WriteIndented = true, PropertyNameCaseInsensitive = true)]
[JsonSerializable(typeof(AppSettingsFile))]
[JsonSerializable(typeof(string[]))]
internal sealed partial class AppSettingsJsonContext : JsonSerializerContext;
