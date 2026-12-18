using System.Text.Json;
using AirLane.Services.Settings;
using AirLane.Services.Platform;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 操作日志回归：开关门控、轮转/归档/总量封顶（Mac 口径 2MB/5/8MB
/// 的机制回归，阈值缩样加速）、设置持久化与清理覆盖归档。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class OperationLogTests
{
    private string? _directory;
    private long _maxCurrent;
    private int _maxArchives;
    private long _maxTotal;

    [TestInitialize]
    public void SetUp()
    {
        _directory = Path.Combine(Path.GetTempPath(), $"airlane-oplog-{Guid.NewGuid():N}");
        Directory.CreateDirectory(_directory);
        _maxCurrent = AppDiagnostics.MaxCurrentLogBytes;
        _maxArchives = AppDiagnostics.MaxArchivedLogs;
        _maxTotal = AppDiagnostics.MaxTotalLogBytes;
        AppDiagnostics.LogDirectoryOverride = _directory;
        AppDiagnostics.MaxCurrentLogBytes = 200;
        AppDiagnostics.MaxArchivedLogs = 5;
        AppDiagnostics.MaxTotalLogBytes = 8 * 1024 * 1024;
        AppDiagnostics.SetOperationLogEnabled(true);
    }

    [TestCleanup]
    public void TearDown()
    {
        AppDiagnostics.LogDirectoryOverride = null;
        AppDiagnostics.MaxCurrentLogBytes = _maxCurrent;
        AppDiagnostics.MaxArchivedLogs = _maxArchives;
        AppDiagnostics.MaxTotalLogBytes = _maxTotal;
        AppDiagnostics.OperationLogRecorder = null;
        AppDiagnostics.SetOperationLogEnabled(true);
        if (_directory is not null)
            Directory.Delete(_directory, recursive: true);
    }

    [TestMethod]
    public void OperationLogGateStopsUserActionsButKeepsDiagnostics()
    {
        var recorded = new List<string>();
        AppDiagnostics.OperationLogRecorder = recorded.Add;

        AppDiagnostics.SetOperationLogEnabled(false);
        AppDiagnostics.LogOperation("Outgoing transfer started (1 items, 42 B)");
        Assert.IsEmpty(recorded, "关闭开关后用户动作面不得再落操作日志。");
        var logAfterOff = File.Exists(AppDiagnostics.LogFilePath)
            ? File.ReadAllText(AppDiagnostics.LogFilePath)
            : string.Empty;
        Assert.IsFalse(logAfterOff.Contains("operation", StringComparison.Ordinal));

        AppDiagnostics.Write(
            Microsoft.Extensions.Logging.LogLevel.Warning,
            "clipboard-sync",
            "Clipboard content did not complete: Failed.");
        var logAfterDiagnostic = File.ReadAllText(AppDiagnostics.LogFilePath);
        Assert.Contains("clipboard-sync", logAfterDiagnostic, StringComparison.Ordinal,
            "关闭开关不影响网络/传输/自动化诊断日志。");

        AppDiagnostics.SetOperationLogEnabled(true);
        AppDiagnostics.LogOperation("Tray menu: exit");
        Assert.ContainsSingle(recorded);
        Assert.AreEqual("Tray menu: exit", recorded[0]);
        Assert.Contains("[operation] Tray menu: exit", File.ReadAllText(AppDiagnostics.LogFilePath),
            StringComparison.Ordinal);
    }

    [TestMethod]
    public void CurrentLogRotatesIntoTimestampedArchive()
    {
        // 200B 阈值下：前两行进第一份文件，第三行触发一次轮转。
        AppendLines(3, "rotation-body-");

        var archives = Directory.EnumerateFiles(_directory!, "airlane-*.log").ToArray();
        Assert.ContainsSingle(archives);
        Assert.Contains("rotation-body-0", File.ReadAllText(archives[0]), StringComparison.Ordinal);
        Assert.IsTrue(File.Exists(AppDiagnostics.LogFilePath), "轮转后当前文件重建可继续追加。");
        var current = File.ReadAllText(AppDiagnostics.LogFilePath);
        Assert.IsFalse(current.Contains("rotation-body-0", StringComparison.Ordinal), "轮转走的旧内容不得留在当前文件。");
        Assert.Contains("rotation-body-2", current, StringComparison.Ordinal, "轮转后的新内容落入当前文件。");
    }

    [TestMethod]
    public void ArchiveCountIsCappedAtTheConfiguredLimit()
    {
        AppDiagnostics.MaxArchivedLogs = 2;
        AppendLines(30, "cap-body-");

        var archives = Directory.EnumerateFiles(_directory!, "airlane-*.log")
            .OrderBy(path => path)
            .ToArray();
        Assert.IsTrue(archives.Length <= 2, $"归档数封顶失效：{archives.Length} 份。");
        var oldest = File.ReadAllText(archives.OrderBy(path => File.GetLastWriteTimeUtc(path)).First());
        Assert.IsFalse(oldest.Contains("cap-body-0", StringComparison.Ordinal), "超限应删最旧归档。");
    }

    [TestMethod]
    public void TotalFamilyBytesStayUnderTheCap()
    {
        // 2 份归档（每份略超 200B 阈值）+ 逐次写入把总量顶过 500B 封顶。
        AppDiagnostics.MaxArchivedLogs = 5;
        AppDiagnostics.MaxTotalLogBytes = 500;
        AppendLines(30, "total-body-");

        long total = Directory.EnumerateFiles(_directory!, "*.log")
            .Sum(path => new FileInfo(path).Length);
        Assert.IsTrue(total <= 500 + 400, $"日志家族总量越限：{total} 字节。");
    }

    [TestMethod]
    public void ClearingLogsRemovesArchivesAndResetsTheCurrentFile()
    {
        AppendLines(10, "clear-body-");
        Assert.IsNotEmpty(Directory.EnumerateFiles(_directory!, "airlane-*.log"));

        AppDiagnostics.ClearLogs();

        Assert.IsEmpty(Directory.EnumerateFiles(_directory!, "airlane-*.log"), "清理日志须连归档一并移除。");
        var current = File.ReadAllText(AppDiagnostics.LogFilePath);
        Assert.Contains("Session started", current, StringComparison.Ordinal);
        Assert.IsFalse(current.Contains("clear-body-", StringComparison.Ordinal));
    }

    [TestMethod]
    public void ReadLogConcatenatesArchivesBeforeTheCurrentFile()
    {
        AppendLines(10, "export-body-");

        var full = AppDiagnostics.ReadLog();
        Assert.Contains("export-body-0", full, StringComparison.Ordinal, "导出全文须含归档内容。");
        var currentMarker = full.LastIndexOf("===== airlane.log =====", StringComparison.Ordinal);
        Assert.IsTrue(currentMarker > full.IndexOf("=====", StringComparison.Ordinal),
            "当前文件段须排在归档段之后（对齐 Mac 导出口径）。");
    }

    [TestMethod]
    public void OperationLogSettingSurvivesPersistenceRoundTripAndDefaultsOn()
    {
        Assert.IsTrue(AppSettings.Default.OperationLogEnabled, "默认开启。");

        var disabled = RoundTrip(AppSettings.Default with { OperationLogEnabled = false });
        Assert.IsFalse(disabled.OperationLogEnabled);

        var restored = RoundTrip(disabled with { OperationLogEnabled = true });
        Assert.IsTrue(restored.OperationLogEnabled);
    }

    private static void AppendLines(int count, string prefix)
    {
        for (var index = 0; index < count; index++)
            AppDiagnostics.Write(
                Microsoft.Extensions.Logging.LogLevel.Information,
                "test",
                $"{prefix}{index} {new string('x', 40)}");
    }

    private static AppSettings RoundTrip(AppSettings settings)
    {
        var json = JsonSerializer.Serialize(AppSettingsFile.FromSettings(settings), AppSettingsJsonContext.Default.AppSettingsFile);
        return JsonSerializer.Deserialize(json, AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
    }
}
