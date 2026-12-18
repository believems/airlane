using System.Security.Cryptography;
using AirLane.Services.Platform;
using AirLane.Services.Secrets;
using AirLane.Services.Settings;
using AirLane.TestSupport;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 接收 PIN 的 DPAPI 密封存储契约（settings.json 面，与 trusted-devices.json
/// 相互独立）：旧明文档一次性迁移（幂等零写盘）、已密封值解密入内存档、
/// 解密失败 fail-open（空码＝ResolvedReceivePin null 防锁死＋行内状态留痕＋
/// 诊断留痕）、保存出口统一密封＋变更留痕。测试经 FilePathOverride 落临时
/// 文件（AppSettingsStore 新增缝，TrustedDeviceStore 同式），DPAPI 为测试
/// 进程同用户真调用。共享静态 store 互斥，类内串行。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class AppSettingsStorePinDpapiTests
{
    private TemporaryDirectory? _directory;
    private string? _path;

    [TestInitialize]
    public void RedirectStore()
    {
        _directory = new TemporaryDirectory();
        _path = Path.Combine(_directory.Path, "settings.json");
        AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
        AppSettingsStore.FilePathOverride = _path;
    }

    [TestCleanup]
    public void RestoreStore()
    {
        AppSettingsStore.FilePathOverride = null;
        AppDiagnostics.DiagnosticRecorder = null;
        AppDiagnostics.OperationLogRecorder = null;
        AppDiagnostics.LogDirectoryOverride = null;
        _directory?.Dispose();
    }

    /// <summary>旧明文档：Load 解密入内存档＋一次重写密封；冷 Load 复跑零写盘（幂等）。</summary>
    [TestMethod]
    public void LegacyReceivePinMigratesOnceAndIdempotently()
    {
        var operations = new List<string>();
        AppDiagnostics.OperationLogRecorder = operations.Add;
        WriteSettings("{\"ReceivePin\": \"9999\", \"FilePreviewPathsAreOverrides\": true}");

        var settings = AppSettingsStore.Load();
        Assert.AreEqual("9999", settings.ReceivePin, "明文旧值解密（此处即原值）入内存档。");

        var storedPin = ReadStoredPin();
        Assert.IsTrue(DpapiPinCipher.IsEncrypted(storedPin), "迁移重写后落盘值为密封形态。");
        Assert.AreEqual("9999", DpapiPinCipher.Decrypt(storedPin));
        Assert.AreEqual("Legacy PIN values migrated to DPAPI storage.", Assert.ContainsSingle(operations), "迁移完成一次留痕。");

        // 冷 Load 复跑（重设 override 失效缓存）：已带前缀、零写盘。
        var hash = FileHash(_path!);
        AppSettingsStore.FilePathOverride = _path;
        Assert.AreEqual("9999", AppSettingsStore.Load().ReceivePin);
        Assert.AreEqual(hash, FileHash(_path!), "幂等：重跑零写盘（内容哈希不变）。");
    }

    /// <summary>已密封值：Load 解密入内存档，盘上密文形态不动（预览状态齐备时不因 PIN 重写）。</summary>
    [TestMethod]
    public void SealedReceivePinLoadsAsPlaintext()
    {
        var sealedPin = DpapiPinCipher.Encrypt("4321");
        Assert.IsNotNull(sealedPin);
        WriteSettings($"{{\"ReceivePin\": \"{sealedPin}\", \"FilePreviewPathsAreOverrides\": true, \"FilePreviewProviders\": []}}");

        var settings = AppSettingsStore.Load();

        Assert.AreEqual("4321", settings.ReceivePin);
        Assert.AreEqual(sealedPin, ReadStoredPin(), "盘上密文形态不动（无谓重写）。");
    }

    /// <summary>解密失败 fail-open：按未配置口径（空码，ResolvedReceivePin null＝协议层不要求 PIN 防锁死）＋行内状态留痕＋诊断留痕（不含值）。</summary>
    [TestMethod]
    public void UnreadableSealedReceivePinFailsOpenWithTheInlineState()
    {
        var diagnostics = new List<string>();
        AppDiagnostics.DiagnosticRecorder = (_, message) => diagnostics.Add(message);
        // 预览状态齐备（providers 显式为空）：Load 不触发预览重写，垃圾 blob
        // （合法 base64 的非 DPAPI 密文——走真 CryptUnprotectData 失败形态，
        // 诊断携带 Win32 错误码）保持原样（跨启动状态稳定，重输保存才覆写）。
        WriteSettings(
            "{\"ReceivePin\": \"dpapi:v1:" + Convert.ToBase64String([1, 2, 3, 4])
                + "\", \"FilePreviewPathsAreOverrides\": true, \"FilePreviewProviders\": []}");

        var settings = AppSettingsStore.Load();

        Assert.AreEqual(string.Empty, settings.ReceivePin, "解密失败按未配置口径（空码）。");
        Assert.IsNull((settings with { ReceivePinEnabled = true }).ResolvedReceivePin,
            "启用但空＝协议层不要求 PIN（fail-open 防锁死）。");
        Assert.IsTrue(AppSettingsStore.ReceivePinUnreadable, "设置页 PIN 行内联状态依据置位（强制可见底线）。");
        Assert.IsTrue(diagnostics.Any(message => message.Contains("decrypt")), "诊断留痕（不含 PIN 值）。");
        Assert.IsTrue(diagnostics.Any(message => message.Contains("Win32 error")), "DPAPI 解密失败携带 Win32 错误码（与受信任设备同口径）。");

        // 重输保存后留痕清除、新值密封落盘。
        AppSettingsStore.Save(settings with { ReceivePin = "8888" });
        Assert.IsFalse(AppSettingsStore.ReceivePinUnreadable, "保存成功即旧 blob 被覆写。");
        Assert.AreEqual("8888", DpapiPinCipher.Decrypt(ReadStoredPin()));
    }

    /// <summary>保存出口统一密封：ReceivePin 变更落盘为密封值并留操作日志动作（无值）。</summary>
    [TestMethod]
    public void SaveSealsThePinAndLogsTheChange()
    {
        var operations = new List<string>();
        AppDiagnostics.OperationLogRecorder = operations.Add;
        WriteSettings("{\"ReceivePin\": \"9999\", \"FilePreviewPathsAreOverrides\": true}");
        var settings = AppSettingsStore.Load();

        AppSettingsStore.Save(settings with { ReceivePin = "4321" });

        Assert.AreEqual("4321", DpapiPinCipher.Decrypt(ReadStoredPin()), "保存落盘为密封形态。");
        Assert.AreEqual("Receiver PIN set.", operations[^1], "接收 PIN 变更留痕（动作名，无值）。");

        AppSettingsStore.Save(AppSettingsStore.Load() with { ReceivePin = string.Empty });
        Assert.AreEqual("Receiver PIN cleared.", operations[^1], "清空留痕。");
    }

    private void WriteSettings(string json) => File.WriteAllText(_path!, json);

    private string ReadStoredPin()
    {
        using var document = System.Text.Json.JsonDocument.Parse(File.ReadAllText(_path!));
        return document.RootElement.GetProperty("ReceivePin").GetString()!;
    }

    private static string FileHash(string path) =>
        Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(path)));
}
