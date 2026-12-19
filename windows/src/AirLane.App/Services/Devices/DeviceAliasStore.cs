using System.Text.Json;
using System.Text.Json.Serialization;

namespace AirLane.Services.Devices;

/// <summary>
/// 设备别名表（指纹→本地别名，纯显示层不协议化）：与收藏名并存不合并
/// （收藏名优先），生效面=详情页显示名链+设备卡显示名链。JSON 字典形态
/// 对齐 <see cref="FavoriteDeviceStore"/>（原子写+惰性装载+重定向）。
/// </summary>
static class DeviceAliasStore
{
    private static readonly string FilePath = Path.Combine(
        AppPlatform.DataDirectory,
        "device-aliases.json");

    private static readonly Lock Gate = new();
    private static IReadOnlyDictionary<string, string>? _cached;
    private static int _revision;
    private static string? _filePathOverride;

    /// <summary>测试用存储文件重定向（FavoriteDeviceStore 形态）：写入即失效缓存。</summary>
    internal static string? FilePathOverride
    {
        get => _filePathOverride;
        set
        {
            lock (Gate)
            {
                _filePathOverride = value;
                _cached = null;
                _revision++;
            }
        }
    }

    private static string ResolvedPath => FilePathOverride ?? FilePath;

    public static event Action? Changed;

    /// <summary>呈现代数（消费方重渲染键用，FavoriteDeviceStore.Revision 同式）。</summary>
    public static int Revision
    {
        get
        {
            lock (Gate)
                return _revision;
        }
    }

    public static IReadOnlyDictionary<string, string> Entries
    {
        get
        {
            lock (Gate)
                return _cached ??= LoadCore();
        }
    }

    /// <summary>指纹→本地别名查询（null=未设别名）。</summary>
    public static string? TryGet(string fingerprint)
    {
        lock (Gate)
            return (_cached ??= LoadCore()).TryGetValue(fingerprint, out var alias) ? alias : null;
    }

    /// <summary>
    /// 显示名链（详情页/设备卡共用单源纯函数）：收藏名（优先）→本地别名→
    /// 对端 alias 回落。收藏名与别名按非空白判定（空串=未设）。
    /// </summary>
    public static string DisplayName(string? favoriteName, string? alias, string fallbackAlias) =>
        !string.IsNullOrWhiteSpace(favoriteName)
            ? favoriteName
            : !string.IsNullOrWhiteSpace(alias)
                ? alias
                : fallbackAlias;

    public static void Upsert(string fingerprint, string alias)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(fingerprint);
        ArgumentException.ThrowIfNullOrWhiteSpace(alias);
        lock (Gate)
        {
            var updated = (_cached ??= LoadCore()).ToDictionary(
                static pair => pair.Key,
                static pair => pair.Value,
                StringComparer.Ordinal);
            updated[fingerprint] = alias.Trim();
            SaveCore(updated);
            _cached = updated;
            _revision++;
        }

        Changed?.Invoke();
    }

    public static void Remove(string fingerprint)
    {
        bool removed;
        lock (Gate)
        {
            var updated = (_cached ??= LoadCore()).ToDictionary(
                static pair => pair.Key,
                static pair => pair.Value,
                StringComparer.Ordinal);
            removed = updated.Remove(fingerprint);
            if (removed)
            {
                SaveCore(updated);
                _cached = updated;
                _revision++;
            }
        }

        if (removed)
            Changed?.Invoke();
    }

    private static IReadOnlyDictionary<string, string> LoadCore()
    {
        try
        {
            if (!File.Exists(ResolvedPath))
                return Empty();

            var json = File.ReadAllText(ResolvedPath);
            var entries = JsonSerializer.Deserialize(
                json,
                DeviceAliasJsonContext.Default.DictionaryStringString);
            return entries is null
                ? Empty()
                : new Dictionary<string, string>(
                    entries.Where(static pair => !string.IsNullOrWhiteSpace(pair.Key) && !string.IsNullOrWhiteSpace(pair.Value)),
                    StringComparer.Ordinal);
        }
        catch (Exception exception) when (exception is JsonException or IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not load device aliases", exception);
            return Empty();
        }
    }

    private static void SaveCore(IReadOnlyDictionary<string, string> entries)
    {
        var json = JsonSerializer.Serialize(
            entries,
            DeviceAliasJsonContext.Default.IReadOnlyDictionaryStringString);
        AtomicFile.WriteAllText(ResolvedPath, json);
    }

    private static IReadOnlyDictionary<string, string> Empty() =>
        new Dictionary<string, string>(StringComparer.Ordinal);
}

[JsonSourceGenerationOptions(WriteIndented = true)]
[JsonSerializable(typeof(Dictionary<string, string>))]
[JsonSerializable(typeof(IReadOnlyDictionary<string, string>))]
internal sealed partial class DeviceAliasJsonContext : JsonSerializerContext;
