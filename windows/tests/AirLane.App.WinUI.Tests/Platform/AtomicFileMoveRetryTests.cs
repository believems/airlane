using AirLane.Services.Platform;
using AirLane.TestSupport;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// AtomicFile 原子替换的共享冲突契约：外部读端以不含 FILE_SHARE_DELETE 的
/// 共享短暂持有目标时经短退避重试收敛成功；持续持有则重试耗尽后以明确
/// IO/访问类型失败（已发布内容不被污染）；目标带 ReadOnly 属性时 Move 前
/// 清除后成功。测试经临时目录落盘，不触碰真实用户数据。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class AtomicFileMoveRetryTests
{
    private TemporaryDirectory? _directory;
    private List<string> _diagnostics = [];

    [TestInitialize]
    public void SetUp()
    {
        _directory = new TemporaryDirectory();
        AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
        _diagnostics = [];
        AppDiagnostics.DiagnosticRecorder = (_, message) => _diagnostics.Add(message);
    }

    [TestCleanup]
    public void TearDown()
    {
        AppDiagnostics.DiagnosticRecorder = null;
        AppDiagnostics.LogDirectoryOverride = null;
        if (_directory is not null)
        {
            // 只读残留文件会阻断递归删除：清理前统一恢复普通属性。
            foreach (var file in Directory.EnumerateFiles(_directory.Path, "*", SearchOption.AllDirectories))
            {
                try { File.SetAttributes(file, FileAttributes.Normal); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }

            _directory.Dispose();
        }
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task MoveRetriesWhileAnExternalReaderBrieflyHoldsTheTarget()
    {
        var target = Path.Combine(_directory!.Path, "widget-snapshot.json");
        File.WriteAllText(target, "old");

        // 外部读端（Widget 宿主进程）以不含 FILE_SHARE_DELETE 的共享持有目标：
        // MoveFileEx 的原子替换被拒绝。
        var stream = new FileStream(target, FileMode.Open, FileAccess.Read, FileShare.Read);
        var writer = Task.Run(() => AtomicFile.WriteAllText(target, "new"));

        // 模拟宿主读完一帧后释放（落在重试退避窗内）。
        await Task.Delay(70);
        await stream.DisposeAsync();

        await writer;
        Assert.AreEqual("new", File.ReadAllText(target), "读端释放后重试应完成原子替换。");
        Assert.IsTrue(
            _diagnostics.Count(static message => message.Contains("retry", StringComparison.Ordinal)) >= 1,
            "共享冲突的每次重试应各留一条诊断（含 Win32 错误码）。");
    }

    [TestMethod]
    [Timeout(30_000)]
    public async Task MoveFailsWithAnExplicitTypeAfterRetriesWhenTheTargetStaysHeld()
    {
        var target = Path.Combine(_directory!.Path, "widget-snapshot.json");
        File.WriteAllText(target, "old");

        using var stream = new FileStream(target, FileMode.Open, FileAccess.Read, FileShare.Read);
        Exception? failure = null;
        await Task.Run(() =>
        {
            try { AtomicFile.WriteAllText(target, "new"); }
            catch (Exception exception) { failure = exception; }
        });

        Assert.IsNotNull(failure, "持续持锁下应明确失败而非静默吞掉。");
        Assert.IsTrue(
            failure is IOException or UnauthorizedAccessException,
            $"失败须为 IO/访问类型（实际 {failure.GetType().Name}）。");
        Assert.AreEqual("old", File.ReadAllText(target), "替换失败不得污染已发布内容。");
        Assert.IsTrue(
            _diagnostics.Count(static message => message.Contains("retry", StringComparison.Ordinal)) >= 3,
            "三次重试应各留一条诊断。");
    }

    [TestMethod]
    [Timeout(30_000)]
    public void ReadOnlyTargetAttributeIsClearedBeforeTheMove()
    {
        var target = Path.Combine(_directory!.Path, "widget-snapshot.json");
        File.WriteAllText(target, "old");
        File.SetAttributes(target, FileAttributes.ReadOnly);

        AtomicFile.WriteAllText(target, "new");

        Assert.AreEqual("new", File.ReadAllText(target), "Move 前清除只读属性后替换应成功。");
    }

    /// <summary>清只读走属性掩码：只摘 ReadOnly 位，其余属性位（Hidden/System/Archive）保留，不整卡置 Normal。直测 ClearReadOnly（Move 替换后目标属性继承自临时文件，端到端无法观测位级差异）。</summary>
    [TestMethod]
    [Timeout(30_000)]
    public void ClearingReadOnlyPreservesTheOtherAttributeBits()
    {
        var target = Path.Combine(_directory!.Path, "widget-snapshot.json");
        File.WriteAllText(target, "old");
        File.SetAttributes(target, FileAttributes.ReadOnly | FileAttributes.Hidden | FileAttributes.System | FileAttributes.Archive);

        AtomicFile.ClearReadOnly(target);

        var attributes = File.GetAttributes(target);
        Assert.IsTrue((attributes & FileAttributes.ReadOnly) == 0, "ReadOnly 位被摘除。");
        Assert.IsTrue((attributes & FileAttributes.Hidden) != 0, "Hidden 位保留（不整卡置 Normal）。");
        Assert.IsTrue((attributes & FileAttributes.System) != 0, "System 位保留。");
        Assert.IsTrue((attributes & FileAttributes.Archive) != 0, "Archive 位保留。");
        Assert.AreEqual("old", File.ReadAllText(target), "清只读本身不触碰内容。");
    }
}
