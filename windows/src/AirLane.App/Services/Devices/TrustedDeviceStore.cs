using System.Text.Json;
using System.Text.Json.Serialization;
using AirLane.Services.Secrets;
using Microsoft.Extensions.Logging;
using LocalSendDotNet;

namespace AirLane.Services.Devices;

sealed record TrustedDevice(
    string Fingerprint,
    string Alias,
    LocalSendDeviceType? DeviceType = null,
    /// <summary>设备级接收 PIN（发送到该设备时自动携带）；null/空白＝未配置。落盘为 DPAPI 密封形态（内存缓存为明文服务查询）。</summary>
    string? Pin = null)
{
    public DateTimeOffset TrustedAt { get; init; }

    /// <summary>
    /// 信任标记：false＝PIN-only 记忆记录（只记对端 PIN，不构成接收信任）。
    /// init 默认 true ⇒ 存量 json 缺字段反序列化保持受信任（迁移零重写盘档）；
    /// 新建 PIN-only 记录显式 false。
    /// </summary>
    public bool IsTrusted { get; init; } = true;
}

/// <summary>
/// 信任设备持久化（fingerprint 为键）：信任关系与设备级接收 PIN 同文件
/// 存储——PIN 是秘密，落盘经 DPAPI 密封（<see cref="DpapiPinCipher"/>）；
/// 信任指纹/别名保持明文（公钥摘要可审计，非秘密，设计稿 §2.1 划分）。
/// 记录分两形态（<see cref="TrustedDevice.IsTrusted"/>）：受信任设备
/// （标记 true，接收信任＋可选 PIN 记忆）与 PIN-only 记忆记录（标记 false，
/// 只记对端 PIN，不构成任何接收信任；对端重信任后升格）。旧明文档在首次
/// Load 单遍迁移（幂等）；密封失败＝上报＋内存明文缓存照常服务 GetPin＋
/// 本次不写盘（明文形态永不落盘硬边界）＋下次写盘重试。
/// 降级留档：旧版二进制读新档会把密封值当明文 PIN 携带→对端 401→
/// PeerPinNotice 引导重输后旧版以明文重存自愈（不设兼容层，如实声明）。
/// </summary>
static class TrustedDeviceStore
{
    private static readonly string DefaultFilePath = Path.Combine(
        AppPlatform.DataDirectory,
        "trusted-devices.json");
    private static string? _filePathOverride;
    private static readonly Lock Gate = new();
    private static IReadOnlyDictionary<string, TrustedDevice>? _cached;
    private static int _revision;
    // PIN 编辑的落盘防抖：击键级写盘合并为一次尾随 flush（默认 500ms）。
    private static CancellationTokenSource? _pinFlush;
    // 解密失败条目的指纹（设置页行内提示「该设备需重输」的强制可见依据；
    // 每次冷 Load 重算，重输后随 SetPin 清除）。
    private static readonly HashSet<string> PinUnreadable = new(StringComparer.Ordinal);

    /// <summary>测试用存储文件重定向（ReceiveHistoryStore.FilePathOverride 同式）：写入即失效条目缓存，测试条目不落真实用户数据。</summary>
    internal static string? FilePathOverride
    {
        get => _filePathOverride;
        set
        {
            _filePathOverride = value;
            lock (Gate)
            {
                _cached = null;
                PinUnreadable.Clear();
            }
        }
    }

    private static string FilePath => _filePathOverride ?? DefaultFilePath;

    /// <summary>PIN 编辑防抖窗（测试收紧）；磁盘 flush 计数（测试断言合并次数，仅计实际写盘）。</summary>
    internal static TimeSpan PinFlushDelay { get; set; } = TimeSpan.FromMilliseconds(500);
    internal static int PinDiskFlushes { get; private set; }

    static TrustedDeviceStore() =>
        // 进程退出兜底：防抖窗内的 PIN 编辑硬退出不丢（与 BalloonTipService 的
        // 图标销毁同挂法）。
        AppDomain.CurrentDomain.ProcessExit += (_, _) => FlushPendingPinEdits();

    public static event Action? Changed;

    public static int Revision
    {
        get
        {
            lock (Gate)
                return _revision;
        }
    }

    /// <summary>全记录（含 PIN-only 形态）；信任列表消费方按 <see cref="TrustedDevice.IsTrusted"/> 过滤。</summary>
    public static IReadOnlyDictionary<string, TrustedDevice> Entries
    {
        get
        {
            lock (Gate)
                return _cached ??= LoadCore();
        }
    }

    /// <summary>信任谓词：只认 <see cref="TrustedDevice.IsTrusted"/>（记录存在但标记为 false 的 PIN-only 记录不算信任）。</summary>
    public static bool Contains(string fingerprint)
    {
        lock (Gate)
            return (_cached ??= LoadCore()).TryGetValue(Normalize(fingerprint), out var device) && device.IsTrusted;
    }

    /// <summary>设备级 PIN 查询：按指纹归一查询，不受信任标记约束（PIN-only 记录照常可读）；未配置/解密失败按未配置口径返回 null（空白视同未配置）。</summary>
    public static string? GetPin(string fingerprint)
    {
        lock (Gate)
            return (_cached ??= LoadCore()).TryGetValue(Normalize(fingerprint), out var device)
                ? device.Pin
                : null;
    }

    /// <summary>该设备的 PIN 是否解密失败（设置页行内提示依据；重输后清除）。</summary>
    public static bool IsPinUnreadable(string fingerprint)
    {
        lock (Gate)
            return PinUnreadable.Contains(Normalize(fingerprint));
    }

    /// <summary>
    /// 设备级 PIN 写入（记忆作废/成功落库/CLI 写面共用）。缓存与修订号即时
    /// 生效（查询零延迟），落盘走防抖尾随 flush——击键级原子写盘是纯写放大，
    /// 合并为一次；Trust/Remove 的同步写盘总带最新缓存并取消挂起防抖（改信任
    /// 动作即收敛挂起的 PIN 编辑）。值实际变化时触发 <see cref="Changed"/>
    /// （锁外触发，订阅者重入不死锁）：记忆管理面的数据源含 PIN 有无，需随
    /// 写入即时刷新；无变化（同值重写/未配置指纹清空）静默。记录存在则更新
    /// PIN 并保留信任标记；未信任指纹新建 PIN-only 记忆记录（IsTrusted=false，
    /// 别名无来源回退指纹）——PIN 记忆与接收信任解耦，写 PIN 不构成任何信任
    /// 翻转；清空未信任记录的 PIN 与 <see cref="RemovePin"/> 同口径整条删
    /// （置后无信息的记录不留空壳）。
    /// </summary>
    public static void SetPin(string fingerprint, string? pin)
    {
        bool changed;
        lock (Gate)
        {
            var key = Normalize(fingerprint);
            var trimmed = string.IsNullOrWhiteSpace(pin) ? null : pin.Trim();
            var updated = (_cached ??= LoadCore()).ToDictionary(
                static pair => pair.Key,
                static pair => pair.Value,
                StringComparer.Ordinal);
            if (updated.TryGetValue(key, out var device))
            {
                if (string.Equals(device.Pin, trimmed, StringComparison.Ordinal))
                    return;

                // 清空档与 RemovePin 同口径：置后未信任的记录无信息，整条删
                // （不落 {IsTrusted=false, Pin=null} 空壳）。
                if (trimmed is null && !device.IsTrusted)
                    updated.Remove(key);
                else
                    updated[key] = device with { Pin = trimmed };
                changed = true;
            }
            else
            {
                if (trimmed is null)
                    return;

                updated[key] = new TrustedDevice(key, key) { IsTrusted = false, Pin = trimmed };
                changed = true;
            }

            _cached = updated;
            _revision++;
            // 重输即恢复：解密失败的留痕随本次写入清除。
            PinUnreadable.Remove(key);
            SchedulePinFlush();
        }

        if (changed)
            Changed?.Invoke();
    }

    private static void SchedulePinFlush()
    {
        if (_pinFlush is not null)
            _pinFlush.Cancel();

        var source = new CancellationTokenSource();
        _pinFlush = source;
        _ = FlushPinEditsAsync(source);
    }

    private static async Task FlushPinEditsAsync(CancellationTokenSource owner)
    {
        try
        {
            await Task.Delay(PinFlushDelay, owner.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // 被更新的编辑重排：新 flush 携带最新缓存。
            return;
        }

        try
        {
            lock (Gate)
            {
                if (!ReferenceEquals(_pinFlush, owner))
                    return;
                _pinFlush = null;
                if (_cached is { } entries && SaveCore(entries))
                {
                    PinDiskFlushes++;
                    AppDiagnostics.LogOperation("Trusted device PIN updated.");
                }
            }
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not persist the device PIN edit", exception);
        }
    }

    private static void FlushPendingPinEdits()
    {
        lock (Gate)
        {
            if (_pinFlush is null)
                return;
            _pinFlush.Cancel();
            _pinFlush = null;
            if (_cached is { } entries && SaveCore(entries))
            {
                PinDiskFlushes++;
                AppDiagnostics.LogOperation("Trusted device PIN updated.");
            }
        }
    }

    public static void Trust(TrustedDevice device)
    {
        lock (Gate)
        {
            var updated = (_cached ??= LoadCore()).ToDictionary(
                static pair => pair.Key,
                static pair => pair.Value,
                StringComparer.Ordinal);
            var key = Normalize(device.Fingerprint);
            updated.TryGetValue(key, out var existing);
            updated[key] = device with
            {
                Fingerprint = key,
                Alias = string.IsNullOrWhiteSpace(device.Alias) ? device.Fingerprint : device.Alias.Trim(),
                // 信任动作显式置标记（既有 PIN-only 记录升格：调用方未携带
                // PIN 时合并保留既有记忆，Remove 降级后重信任不丢 PIN）。
                IsTrusted = true,
                Pin = string.IsNullOrWhiteSpace(device.Pin) ? existing?.Pin : device.Pin,
            };
            // 同步写盘前取消挂起的 PIN 防抖：本次写盘已携带最新缓存（含挂起
            // 的 PIN 编辑），不取消会让防抖计时器随后对同一缓存再补一次写盘
            // （同内容纯写放大，且虚增 flush 计数）。
            CancelPendingPinFlush();
            SaveCore(updated);
            _cached = updated;
            _revision++;
        }

        Changed?.Invoke();
    }

    /// <summary>
    /// 清除信任：仅置 <see cref="TrustedDevice.IsTrusted"/>=false、保留记忆 PIN
    /// （对端重连后 PIN 记忆不丢）；置后无 PIN 且未信任的记录无信息，整条删。
    /// 指纹经 <see cref="Normalize"/> 归一直查（与 SetPin/Trust/GetPin/Contains
    /// 统一 O(1) 口径），命中返回 true（含整条删形态）。
    /// </summary>
    public static bool Remove(string fingerprint)
    {
        bool matched;
        lock (Gate)
        {
            var updated = (_cached ??= LoadCore()).ToDictionary(
                static pair => pair.Key,
                static pair => pair.Value,
                StringComparer.Ordinal);
            var key = Normalize(fingerprint);
            if (!updated.TryGetValue(key, out var device))
            {
                matched = false;
            }
            else
            {
                matched = true;
                var demoted = device with { IsTrusted = false };
                if (demoted.Pin is null)
                    updated.Remove(key);
                else
                    updated[key] = demoted;
                // 同步写盘前取消挂起的 PIN 防抖（理由同 Trust）。
                CancelPendingPinFlush();
                SaveCore(updated);
                _cached = updated;
                _revision++;
            }
        }

        if (matched)
            Changed?.Invoke();

        return matched;
    }

    /// <summary>
    /// 清除设备级 PIN（管理面）：置 Pin=null、保留信任标记；置后未信任的记录
    /// 无信息，整条删。同步写盘（管理面低频动作，无防抖合并需求，取消挂起的
    /// 防抖编辑随本次写盘收敛）。指纹经 <see cref="Normalize"/> 归一直查（与
    /// Remove/Trust/GetPin/Contains 统一 O(1) 口径）。实际清除触发
    /// <see cref="Changed"/>（锁外触发，与 <see cref="SetPin"/> 同口径：记忆
    /// 管理面数据源含 PIN 有无）；未命中/无记忆可清静默。
    /// </summary>
    public static void RemovePin(string fingerprint)
    {
        bool changed;
        lock (Gate)
        {
            var updated = (_cached ??= LoadCore()).ToDictionary(
                static pair => pair.Key,
                static pair => pair.Value,
                StringComparer.Ordinal);
            var key = Normalize(fingerprint);
            if (!updated.TryGetValue(key, out var device))
                return;

            if (device.Pin is null)
                return;

            var cleared = device with { Pin = null };
            if (cleared.IsTrusted)
                updated[key] = cleared;
            else
                updated.Remove(key);
            PinUnreadable.Remove(key);
            CancelPendingPinFlush();
            SaveCore(updated);
            _cached = updated;
            _revision++;
            changed = true;
        }

        if (changed)
            Changed?.Invoke();
    }

    /// <summary>取消挂起的 PIN 防抖 flush（挂 Gate 调用）：同步写盘路径收敛挂起编辑的配套动作。</summary>
    private static void CancelPendingPinFlush()
    {
        if (_pinFlush is null)
            return;
        _pinFlush.Cancel();
        _pinFlush = null;
    }

    // null 指纹归一为空键：读路径（Contains/GetPin/IsPinUnreadable）查空键必miss
    // ⇒ 未信任/无 PIN（fail-closed），不再因 null.Trim() 抛 NRE 终止入向裁决。
    private static string Normalize(string? fingerprint) => fingerprint?.Trim().ToUpperInvariant() ?? string.Empty;

    /// <summary>
    /// 冷读与一次性迁移：全部 Pin 解密入内存缓存（盘上密文形态不动）；缓存键
    /// 经 <see cref="Normalize"/> 归一（手编小写/空白键的盘档边缘态收敛，与
    /// Contains/GetPin 查键同口径，含脏重写时落盘键同步归一；多条手编键归一
    /// 后碰撞时后遍历条目胜出——缓存字典索引器赋值即覆盖）；非空且
    /// 无 dpapi: 前缀＝明文旧值置脏，存在脏标记立即重写一次（全部 Pin 以密封
    /// 形态写出，其余字段不动）——幂等：重跑时全部已带前缀、零写盘；中途
    /// 崩溃的半迁移态由前缀判据自然收敛（已密封条目保持、剩余明文下次再迁）。
    /// 解密失败：该条目按未配置（Pin=null）＋诊断留痕＋行内提示依据（不含
    /// PIN 值）；与 settings.json 的迁移相互独立、无顺序要求。
    /// </summary>
    private static IReadOnlyDictionary<string, TrustedDevice> LoadCore()
    {
        PinUnreadable.Clear();
        try
        {
            if (!File.Exists(FilePath))
                return Empty();

            var json = File.ReadAllText(FilePath);
            var entries = JsonSerializer.Deserialize(
                json,
                TrustedDeviceJsonContext.Default.DictionaryStringTrustedDevice);
            if (entries is null)
                return Empty();

            var migrated = new Dictionary<string, TrustedDevice>(entries.Count, StringComparer.Ordinal);
            var dirty = false;
            foreach (var pair in entries)
            {
                var device = pair.Value;
                var pin = device.Pin;
                if (string.IsNullOrWhiteSpace(pin))
                {
                    // 空串/空白档规范化为 null：缓存内 PIN 只有 null 或非空白两种
                    // 形态（与 SetPin 的内存形态同口径）——GetPin 空白视同未配置、
                    // SetPin 清空与空串档等价静默、Remove/RemovePin 的整条删判定
                    // 不被空串档骗过。未信任且无 PIN 的记录无信息，不入缓存。
                    // 盘上密文形态不动，不为此置脏写盘。
                    if (device.IsTrusted)
                        migrated[Normalize(pair.Key)] = device with { Pin = null };
                    continue;
                }

                if (DpapiPinCipher.IsEncrypted(pin))
                {
                    var plain = DpapiPinCipher.Decrypt(pin, out var win32Error);
                    if (plain is null)
                    {
                        PinUnreadable.Add(Normalize(pair.Key));
                        // 诊断契约：携带设备别名+指纹与解密错误码、永不携带 PIN 值
                        // （定位到「哪台设备的密封失败、何因」，重输入口在设置页行内）。
                        var win32Detail = win32Error is { } code ? $" (Win32 error {code})" : string.Empty;
                        AppDiagnostics.Write(
                            LogLevel.Warning,
                            AppIdentity.Name,
                            $"Could not decrypt the PIN of trusted device {device.Alias} ({pair.Key}){win32Detail}; it is treated as not configured and can be re-entered in Settings");
                        migrated[Normalize(pair.Key)] = device with { Pin = null };
                    }
                    else
                        migrated[Normalize(pair.Key)] = device with { Pin = plain };
                    continue;
                }

                // 明文旧值：缓存值即明文，置脏待一次重写。
                dirty = true;
                migrated[Normalize(pair.Key)] = device;
            }

            if (dirty && SaveCore(migrated))
                AppDiagnostics.LogOperation("Legacy PIN values migrated to DPAPI storage.");
            return migrated;
        }
        catch (Exception exception) when (exception is JsonException or IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not load trusted devices", exception);
            return Empty();
        }
    }

    /// <summary>
    /// 单一密封出口（SetPin 防抖 flush／Trust／Remove／迁移重写全部经此，
    /// 避免多路径各自加密的漂移）：序列化前全部 Pin 经 DPAPI 密封；任一条目
    /// 密封失败＝上报（不含值）＋本次不写盘＋内存明文缓存照常服务（返回
    /// false，防抖 flush 计数不计）＋下次写盘路径重试。
    /// </summary>
    private static bool SaveCore(IReadOnlyDictionary<string, TrustedDevice> entries)
    {
        Dictionary<string, TrustedDevice>? sealedEntries = null;
        foreach (var pair in entries)
        {
            var pin = pair.Value.Pin;
            if (pin is null)
                continue;

            var sealedPin = DpapiPinCipher.Encrypt(pin);
            if (sealedPin is null)
            {
                AppDiagnostics.Write(
                    LogLevel.Warning,
                    AppIdentity.Name,
                    "Could not encrypt a trusted device PIN for storage; the plaintext value was not written and will be retried on the next save");
                return false;
            }

            // 首个含 PIN 条目出现时才整表快照改写密封值（全表无 PIN 零拷贝直写）。
            sealedEntries ??= new Dictionary<string, TrustedDevice>(entries, StringComparer.Ordinal);
            sealedEntries[pair.Key] = pair.Value with { Pin = sealedPin };
        }

        var json = JsonSerializer.Serialize(
            sealedEntries ?? entries,
            TrustedDeviceJsonContext.Default.IReadOnlyDictionaryStringTrustedDevice);
        AtomicFile.WriteAllText(FilePath, json);
        return true;
    }

    private static IReadOnlyDictionary<string, TrustedDevice> Empty() =>
        new Dictionary<string, TrustedDevice>(StringComparer.Ordinal);
}

[JsonSourceGenerationOptions(WriteIndented = true)]
[JsonSerializable(typeof(Dictionary<string, TrustedDevice>))]
[JsonSerializable(typeof(IReadOnlyDictionary<string, TrustedDevice>))]
internal sealed partial class TrustedDeviceJsonContext : JsonSerializerContext;
