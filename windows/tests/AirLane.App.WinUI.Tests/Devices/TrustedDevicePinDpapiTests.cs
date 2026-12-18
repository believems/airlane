using System.Security.Cryptography;
using System.Text.Json;
using AirLane.Services.Devices;
using AirLane.Services.Platform;
using AirLane.Services.Secrets;
using AirLane.TestSupport;
using LocalSendDotNet;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 设备级 PIN 的 DPAPI 密封存储契约：旧明文档一次性迁移（幂等零写盘）、
/// 半迁移态由前缀判据收敛、解密失败 fail-open（null＋行内提示依据＋诊断
/// 留痕，重输即恢复）、密封失败禁明文落盘（内存缓存照常服务＋下次写盘
/// 重试＋失败不计数）。测试经 FilePathOverride 落临时文件，DPAPI 为测试
/// 进程同用户真调用。共享静态 store 互斥，类内串行。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class TrustedDevicePinDpapiTests
{
    private TemporaryDirectory? _directory;
    private string? _path;

    [TestInitialize]
    public void RedirectStore()
    {
        _directory = new TemporaryDirectory();
        _path = Path.Combine(_directory.Path, "trusted-devices.json");
        AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
        TrustedDeviceStore.FilePathOverride = _path;
    }

    [TestCleanup]
    public void RestoreStore()
    {
        TrustedDeviceStore.FilePathOverride = null;
        AppDiagnostics.DiagnosticRecorder = null;
        AppDiagnostics.OperationLogRecorder = null;
        AppDiagnostics.LogDirectoryOverride = null;
        _directory?.Dispose();
    }

    /// <summary>旧明文档：Load 解密入缓存＋一次重写全部密封；冷 Load 复跑零写盘（幂等）。</summary>
    [TestMethod]
    public void LegacyPlaintextPinsMigrateOnceAndIdempotently()
    {
        var operations = new List<string>();
        AppDiagnostics.OperationLogRecorder = operations.Add;
        WriteFixture(new Dictionary<string, TrustedDevice>
        {
            ["FPA"] = new("FPA", "Peer A") { Pin = "legacy-secret" },
            ["FPB"] = new("FPB", "Peer B"),
        });

        Assert.AreEqual("legacy-secret", TrustedDeviceStore.GetPin("FPA"), "明文旧值经缓存直接可读。");
        Assert.IsNull(TrustedDeviceStore.GetPin("FPB"), "无 PIN 条目不受迁移影响。");

        var stored = ReadFixture();
        var sealedPin = stored["FPA"].Pin;
        Assert.IsTrue(DpapiPinCipher.IsEncrypted(sealedPin), "迁移重写后落盘值为密封形态。");
        Assert.AreEqual("legacy-secret", DpapiPinCipher.Decrypt(sealedPin));
        Assert.IsNull(stored["FPB"].Pin, "无 PIN 条目保持 null。");
        Assert.AreEqual("Legacy PIN values migrated to DPAPI storage.", Assert.ContainsSingle(operations), "迁移完成一次留痕。");

        // 冷 Load 复跑（重设 override 失效缓存）：全部已带前缀、零写盘。
        var hash = FileHash(_path!);
        TrustedDeviceStore.FilePathOverride = _path;
        Assert.AreEqual("legacy-secret", TrustedDeviceStore.GetPin("FPA"));
        Assert.AreEqual(hash, FileHash(_path!), "幂等：重跑零写盘（内容哈希不变）。");
    }

    /// <summary>中途崩溃的半迁移态（部分条目已密封、部分明文）：前缀判据逐条收敛，一次写盘补齐。</summary>
    [TestMethod]
    public void HalfMigratedFilesConvergeByThePrefixPredicate()
    {
        WriteFixture(new Dictionary<string, TrustedDevice>
        {
            ["FPA"] = new("FPA", "Peer A") { Pin = "legacy-secret" },
            ["FPB"] = new("FPB", "Peer B") { Pin = DpapiPinCipher.Encrypt("sealed-secret") },
        });

        Assert.AreEqual("legacy-secret", TrustedDeviceStore.GetPin("FPA"), "明文条目照常入缓存。");
        Assert.AreEqual("sealed-secret", TrustedDeviceStore.GetPin("FPB"), "已密封条目解密入缓存。");

        var stored = ReadFixture();
        Assert.IsTrue(DpapiPinCipher.IsEncrypted(stored["FPA"].Pin), "明文条目补齐密封。");
        Assert.AreEqual("sealed-secret", DpapiPinCipher.Decrypt(stored["FPB"].Pin), "已密封条目重写后仍解回原值。");
    }

    /// <summary>解密失败 fail-open：条目按未配置（null）＋行内提示依据＋诊断留痕（不含值）；重输即恢复。</summary>
    [TestMethod]
    public void UnreadableSealedPinsFailOpenAndMarkTheDeviceForReentry()
    {
        var diagnostics = new List<string>();
        AppDiagnostics.DiagnosticRecorder = (_, message) => diagnostics.Add(message);
        WriteFixture(new Dictionary<string, TrustedDevice>
        {
            ["FPA"] = new("FPA", "Peer A") { Pin = "dpapi:v1:!!!" },
            ["FPB"] = new("FPB", "Peer B") { Pin = "dpapi:v1:" + Convert.ToBase64String([1, 2, 3, 4]) },
        });

        Assert.IsNull(TrustedDeviceStore.GetPin("FPA"), "垃圾 base64 按未配置口径。");
        Assert.IsNull(TrustedDeviceStore.GetPin("FPB"), "DPAPI 解密失败按未配置口径。");
        Assert.IsTrue(TrustedDeviceStore.IsPinUnreadable("FPA"), "行内提示依据置位（前缀后垃圾）。");
        Assert.IsTrue(TrustedDeviceStore.IsPinUnreadable("FPB"), "行内提示依据置位（DPAPI 失败）。");
        Assert.IsTrue(diagnostics.Any(message => message.Contains("decrypt")), "诊断留痕含解密失败（不含 PIN 值）。");
        // 诊断字段契约：设备别名+指纹拼入消息（定位到台）；错误码仅 DPAPI
        // 失败携带（垃圾 base64 无本机调用即无码）。
        Assert.IsTrue(diagnostics.Any(message => message.Contains("Peer A") && message.Contains("FPA")), "留痕携带别名与指纹（垃圾 base64 条目）。");
        Assert.IsTrue(diagnostics.Any(message => message.Contains("Peer B") && message.Contains("FPB")), "留痕携带别名与指纹（DPAPI 失败条目）。");
        Assert.IsTrue(diagnostics.Any(message => message.Contains("Win32 error")), "DPAPI 失败携带 Win32 错误码。");

        // 重输即恢复：SetPin 清留痕，值立即可读。
        TrustedDeviceStore.SetPin("FPA", "9999");
        Assert.IsFalse(TrustedDeviceStore.IsPinUnreadable("FPA"));
        Assert.AreEqual("9999", TrustedDeviceStore.GetPin("FPA"));
    }

    /// <summary>密封失败禁明文落盘：含 PIN 的写盘整体不落（保持写盘前形态）、内存明文缓存照常服务 GetPin、失败 flush 不计数；下次写盘路径携带最新缓存重试。</summary>
    [TestMethod]
    [Timeout(10_000)]
    public async Task EncryptionFailureKeepsPlaintextOffDiskAndRetriesOnTheNextSave()
    {
        var previousDelay = TrustedDeviceStore.PinFlushDelay;
        TrustedDeviceStore.PinFlushDelay = TimeSpan.FromMilliseconds(50);
        DpapiPinCipher.ProtectOverride = static _ => null;
        try
        {
            TrustedDeviceStore.Trust(new("FPA", "Peer A"));
            Assert.IsNull(ReadFixture()["FPA"].Pin, "前置：写盘前 FPA 无 PIN（无 PIN 的信任写盘不受密封影响）。");

            var baseline = TrustedDeviceStore.PinDiskFlushes;
            TrustedDeviceStore.SetPin("FPA", "secret");
            await Task.Delay(250);
            Assert.AreEqual(baseline, TrustedDeviceStore.PinDiskFlushes, "失败的防抖 flush 不计数。");
            Assert.IsNull(ReadFixture()["FPA"].Pin, "密封失败的 flush 不写盘——磁盘保持写盘前的无 PIN 形态，明文永不落盘。");
            Assert.AreEqual("secret", TrustedDeviceStore.GetPin("FPA"), "内存明文缓存照常服务查询。");

            // 下次写盘路径重试：恢复 DPAPI 后的同步写盘携带最新缓存落密封值。
            DpapiPinCipher.ProtectOverride = null;
            TrustedDeviceStore.Trust(new("FPB", "Peer B"));
            var stored = ReadFixture();
            var sealedPin = stored["FPA"].Pin;
            Assert.IsTrue(DpapiPinCipher.IsEncrypted(sealedPin), "重试落盘为密封形态。");
            Assert.AreEqual("secret", DpapiPinCipher.Decrypt(sealedPin));
        }
        finally
        {
            DpapiPinCipher.ProtectOverride = null;
            TrustedDeviceStore.PinFlushDelay = previousDelay;
        }
    }

    /// <summary>改信任动作的同步写盘取消挂起的 PIN 防抖：不补写同内容、不虚增 flush 计数。</summary>
    [TestMethod]
    [Timeout(10_000)]
    public async Task TrustCollapsesThePendingPinEditFlush()
    {
        var previousDelay = TrustedDeviceStore.PinFlushDelay;
        TrustedDeviceStore.PinFlushDelay = TimeSpan.FromMilliseconds(200);
        try
        {
            var fingerprint = $"TEST-{Guid.NewGuid():N}";
            TrustedDeviceStore.Trust(new(fingerprint, "Peer A"));
            var baseline = TrustedDeviceStore.PinDiskFlushes;

            TrustedDeviceStore.SetPin(fingerprint, "1234");
            // 另一台的改信任动作同步写盘（携带含挂起 PIN 编辑的最新缓存）并取消防抖。
            TrustedDeviceStore.Trust(new($"TEST-{Guid.NewGuid():N}", "Peer B"));
            await Task.Delay(600);

            Assert.AreEqual(baseline, TrustedDeviceStore.PinDiskFlushes, "挂起的防抖被同步写盘收敛，无后续补写。");
            Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "内存终值不受收敛影响。");
            var stored = ReadFixture();
            Assert.AreEqual("1234", DpapiPinCipher.Decrypt(stored[fingerprint.ToUpperInvariant()].Pin),
                "同步写盘携带的 PIN 编辑已密封落盘。");
        }
        finally
        {
            TrustedDeviceStore.PinFlushDelay = previousDelay;
        }
    }

    /// <summary>盘档空串 PIN 归一为未配置：GetPin/Entries 按 null 口径服务（受信任记录留档）、SetPin 清空与空串档等价静默（不虚发 Changed）、PIN-only 空串档（未信任+无 PIN）不入缓存（无信息记录）。</summary>
    [TestMethod]
    public void BlankStoredPinsLoadAsUnconfiguredAndStayEquivalentToNull()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var trustedFingerprint = $"TEST-{Guid.NewGuid():N}";
        WriteFixture(new Dictionary<string, TrustedDevice>
        {
            // 受信任记录的空串 PIN：归一 null，信任记录保留。
            [trustedFingerprint.ToUpperInvariant()] = new(trustedFingerprint.ToUpperInvariant(), "Trusted blank") { Pin = "" },
            // PIN-only 记录的空串 PIN：归一后未信任+无 PIN=无信息，不入缓存。
            [fingerprint.ToUpperInvariant()] = new(fingerprint.ToUpperInvariant(), "Legacy blank") { IsTrusted = false, Pin = "" },
        });

        Assert.IsNull(TrustedDeviceStore.GetPin(trustedFingerprint), "受信任记录的空串 PIN 视同未配置（与 null 等价，非空串回显）。");
        Assert.IsNull(TrustedDeviceStore.Entries[trustedFingerprint.ToUpperInvariant()].Pin, "内存缓存的 PIN 为 null 形态。");
        Assert.IsTrue(TrustedDeviceStore.Entries.ContainsKey(trustedFingerprint.ToUpperInvariant()), "受信任记录留档（信任不被空串 PIN 连带清除）。");
        Assert.IsFalse(TrustedDeviceStore.Entries.ContainsKey(fingerprint.ToUpperInvariant()),
            "PIN-only 空串档（未信任+无 PIN）无信息不入缓存。");

        var changes = 0;
        void OnChanged() => changes++;
        TrustedDeviceStore.Changed += OnChanged;
        try
        {
            TrustedDeviceStore.SetPin(trustedFingerprint, null);
            Assert.AreEqual(0, changes, "空串/null 等价：对空串档清空无实际变化，不虚发 Changed。");
        }
        finally
        {
            TrustedDeviceStore.Changed -= OnChanged;
        }
    }

    /// <summary>手编小写/空白键的盘档收敛：LoadCore 入缓存键经归一（Trim＋大写，与 API 查键同口径），Contains/GetPin 命中，迁移重写以归一键落盘。</summary>
    [TestMethod]
    public void HandEditedNonNormalizedKeysLoadUnderTheNormalizedForm()
    {
        var lowercase = $"test-{Guid.NewGuid():N}";
        var padded = $"  TEST-{Guid.NewGuid():N}  ";
        WriteFixture(new Dictionary<string, TrustedDevice>
        {
            [lowercase] = new(lowercase, "Lowercase key peer") { Pin = "1234" },
            [padded] = new(padded, "Padded key peer") { Pin = "4321" },
        });

        Assert.IsTrue(TrustedDeviceStore.Contains(lowercase), "小写键盘档经归一入缓存，Contains 命中。");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(lowercase), "小写键盘档的 PIN 经归一查询可读。");
        Assert.IsTrue(TrustedDeviceStore.Contains(padded.Trim()), "空白键盘档经归一入缓存，Contains 命中。");
        Assert.AreEqual("4321", TrustedDeviceStore.GetPin(padded.Trim()), "空白键盘档的 PIN 经归一查询可读。");
        Assert.AreEqual(2, TrustedDeviceStore.Entries.Count, "两条手编记录全数入缓存（键归一不丢单）。");

        // 明文旧值触发迁移重写：落盘键同为归一形态（盘档边缘态一次收敛）。
        var stored = ReadFixture();
        Assert.IsFalse(stored.ContainsKey(lowercase), "原小写键归一后消失，落盘仅归一键形态（不并存双键）。");
        Assert.IsTrue(DpapiPinCipher.IsEncrypted(stored[lowercase.ToUpperInvariant()].Pin), "小写键条目以归一键密封落盘。");
        Assert.IsTrue(stored.ContainsKey(padded.Trim().ToUpperInvariant()), "空白键条目以归一键落盘。");
    }

    private void WriteFixture(Dictionary<string, TrustedDevice> fixture) =>
        File.WriteAllText(
            _path!,
            JsonSerializer.Serialize(fixture, TrustedDeviceJsonContext.Default.DictionaryStringTrustedDevice));

    private Dictionary<string, TrustedDevice> ReadFixture() =>
        JsonSerializer.Deserialize(
            File.ReadAllText(_path!),
            TrustedDeviceJsonContext.Default.DictionaryStringTrustedDevice)!;

    private static string FileHash(string path) =>
        Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(path)));
}
