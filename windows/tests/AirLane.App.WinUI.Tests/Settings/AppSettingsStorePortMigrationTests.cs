using System.Security.Cryptography;
using AirLane.Services.Settings;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 存量端口档值归一迁移（与 PIN DPAPI 迁移同构）：旧默认 53317 落盘值归一
/// 为新默认＋portDirty 触发盘档实际重写（非内存态收敛）＋幂等零写盘；显式
/// 口不迁移；无档走新默认。测试经 FilePathOverride 落临时文件，共享静态
/// store 互斥，类内串行。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class AppSettingsStorePortMigrationTests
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
        AppDiagnostics.LogDirectoryOverride = null;
        AppDiagnostics.OperationLogRecorder = null;
        _directory?.Dispose();
    }

    /// <summary>旧默认 53317 档：Load 归一新默认＋盘档实际重写＋一次留痕；冷 Load 复跑幂等零写盘。</summary>
    [TestMethod]
    public void LegacyDefaultPortMigratesOnceAndRewritesTheDiskFile()
    {
        var operations = new List<string>();
        AppDiagnostics.OperationLogRecorder = operations.Add;
        WriteSettings("{\"Port\": 53317, \"FilePreviewPathsAreOverrides\": true, \"FilePreviewProviders\": []}");

        var settings = AppSettingsStore.Load();
        Assert.AreEqual(LocalSendOptions.DefaultPort, settings.Port, "旧默认落盘值归一为新默认（内存档）。");
        Assert.AreEqual(LocalSendOptions.DefaultPort, ReadStoredPort(), "盘档实际重写（portDirty 触发，非内存态收敛）。");
        Assert.AreEqual("Legacy default port settings migrated to the new default.", Assert.ContainsSingle(operations), "迁移完成一次留痕。");

        // 冷 Load 复跑（重设 override 失效缓存）：档内已是新默认，零写盘。
        var hash = FileHash(_path!);
        AppSettingsStore.FilePathOverride = _path;
        Assert.AreEqual(LocalSendOptions.DefaultPort, AppSettingsStore.Load().Port);
        Assert.AreEqual(hash, FileHash(_path!), "幂等：重跑零写盘（内容哈希不变）。");
    }

    /// <summary>显式口档：不迁移、零写盘（预览状态齐备短路）。</summary>
    [TestMethod]
    public void ExplicitPortIsNotMigrated()
    {
        WriteSettings("{\"Port\": 6000, \"FilePreviewPathsAreOverrides\": true, \"FilePreviewProviders\": []}");
        var hash = FileHash(_path!);

        var settings = AppSettingsStore.Load();

        Assert.AreEqual(6000, settings.Port, "显式改口尊重用户意图，不归一。");
        Assert.AreEqual(hash, FileHash(_path!), "显式档零写盘。");
    }

    /// <summary>无档：走新默认（AppSettings.Default 恒随 Core 常量）。</summary>
    [TestMethod]
    public void MissingFileYieldsTheNewDefault()
    {
        var settings = AppSettingsStore.Load();

        Assert.AreEqual(LocalSendOptions.DefaultPort, settings.Port, "无档默认口即新默认。");
        Assert.AreEqual(LocalSendOptions.DefaultPort, ReadStoredPort(), "首次 Load 落盘默认档（现状语义）。");
    }

    private void WriteSettings(string json) => File.WriteAllText(_path!, json);

    private int ReadStoredPort()
    {
        using var document = System.Text.Json.JsonDocument.Parse(File.ReadAllText(_path!));
        return document.RootElement.GetProperty("Port").GetInt32();
    }

    private static string FileHash(string path) =>
        Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(path)));
}
