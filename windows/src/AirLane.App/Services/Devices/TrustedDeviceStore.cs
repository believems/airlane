using System.Text.Json;
using System.Text.Json.Serialization;
using LocalSendDotNet;

namespace AirLane.Services.Devices;

sealed record TrustedDevice(
    string Fingerprint,
    string Alias,
    LocalSendDeviceType? DeviceType = null)
{
    public DateTimeOffset TrustedAt { get; init; }
}

/// <summary>接收访问控制（trusted_only/ask 档）的信任设备持久化，fingerprint 为键。</summary>
static class TrustedDeviceStore
{
    private static readonly string FilePath = Path.Combine(
        AppPlatform.DataDirectory,
        "trusted-devices.json");

    private static readonly Lock Gate = new();
    private static IReadOnlyDictionary<string, TrustedDevice>? _cached;
    private static int _revision;

    public static event Action? Changed;

    public static int Revision
    {
        get
        {
            lock (Gate)
                return _revision;
        }
    }

    public static IReadOnlyDictionary<string, TrustedDevice> Entries
    {
        get
        {
            lock (Gate)
                return _cached ??= LoadCore();
        }
    }

    public static bool Contains(string fingerprint)
    {
        lock (Gate)
            return (_cached ??= LoadCore()).ContainsKey(Normalize(fingerprint));
    }

    public static void Trust(TrustedDevice device)
    {
        lock (Gate)
        {
            var updated = (_cached ??= LoadCore()).ToDictionary(
                static pair => pair.Key,
                static pair => pair.Value,
                StringComparer.Ordinal);
            updated[Normalize(device.Fingerprint)] = device with
            {
                Fingerprint = Normalize(device.Fingerprint),
                Alias = string.IsNullOrWhiteSpace(device.Alias) ? device.Fingerprint : device.Alias.Trim(),
            };
            SaveCore(updated);
            _cached = updated;
            _revision++;
        }

        Changed?.Invoke();
    }

    /// <summary>移除信任设备；fingerprint 大小写不敏感匹配，未命中返回 false。</summary>
    public static bool Remove(string fingerprint)
    {
        bool removed;
        lock (Gate)
        {
            var updated = (_cached ??= LoadCore()).ToDictionary(
                static pair => pair.Key,
                static pair => pair.Value,
                StringComparer.Ordinal);
            var key = updated.Keys.FirstOrDefault(key => key.Equals(fingerprint, StringComparison.OrdinalIgnoreCase));
            removed = key is not null && updated.Remove(key);
            if (removed)
            {
                SaveCore(updated);
                _cached = updated;
                _revision++;
            }
        }

        if (removed)
            Changed?.Invoke();

        return removed;
    }

    private static string Normalize(string fingerprint) => fingerprint.Trim().ToUpperInvariant();

    private static IReadOnlyDictionary<string, TrustedDevice> LoadCore()
    {
        try
        {
            if (!File.Exists(FilePath))
                return Empty();

            var json = File.ReadAllText(FilePath);
            var entries = JsonSerializer.Deserialize(
                json,
                TrustedDeviceJsonContext.Default.DictionaryStringTrustedDevice);
            return entries is null
                ? Empty()
                : new Dictionary<string, TrustedDevice>(entries, StringComparer.Ordinal);
        }
        catch (Exception exception) when (exception is JsonException or IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not load trusted devices", exception);
            return Empty();
        }
    }

    private static void SaveCore(IReadOnlyDictionary<string, TrustedDevice> entries)
    {
        var json = JsonSerializer.Serialize(
            entries,
            TrustedDeviceJsonContext.Default.IReadOnlyDictionaryStringTrustedDevice);
        AtomicFile.WriteAllText(FilePath, json);
    }

    private static IReadOnlyDictionary<string, TrustedDevice> Empty() =>
        new Dictionary<string, TrustedDevice>(StringComparer.Ordinal);
}

[JsonSourceGenerationOptions(WriteIndented = true)]
[JsonSerializable(typeof(Dictionary<string, TrustedDevice>))]
[JsonSerializable(typeof(IReadOnlyDictionary<string, TrustedDevice>))]
internal sealed partial class TrustedDeviceJsonContext : JsonSerializerContext;
