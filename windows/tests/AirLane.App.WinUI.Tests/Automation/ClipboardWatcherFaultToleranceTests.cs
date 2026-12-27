using AirLane.Services.Automation;
using AirLane.TestSupport;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 剪贴板轮询容错契约（同类 OCE-only 缺陷）：单次探测/启动 seeding 的剪贴板异常
/// （被占用/会话切换等）只留痕并继续轮询，绝不终止主循环——否则一次异常即令自动
/// 同步 watch 永久死亡。故障后恢复探测仍正常投递新内容。
/// </summary>
[TestClass]
public sealed class ClipboardWatcherFaultToleranceTests
{
    [TestMethod]
    public async Task ClipboardPollFaultDoesNotKillTheWatcher()
    {
        // 第 2 次 GetSequenceNumber（首个轮询探测）抛异常；seeding（第 1 次）正常。
        var probe = new ScriptedFaultProbe { FaultOnCall = 2, Text = "hello after fault" };
        await AssertWatcherSurvivesAndDeliversAsync(probe, "hello after fault");
    }

    [TestMethod]
    public async Task ClipboardSeedFaultDoesNotKillTheWatcher()
    {
        // 第 1 次 GetSequenceNumber（启动 seeding）抛异常；轮询内恢复并投递。
        var probe = new ScriptedFaultProbe { FaultOnCall = 1, Text = "recovered after seed fault" };
        await AssertWatcherSurvivesAndDeliversAsync(probe, "recovered after seed fault");
    }

    private static async Task AssertWatcherSurvivesAndDeliversAsync(ScriptedFaultProbe probe, string expected)
    {
        using var directory = new TemporaryDirectory();
        var previousLog = AppDiagnostics.LogDirectoryOverride;
        AppDiagnostics.LogDirectoryOverride = Path.Combine(directory.Path, "logs");
        var watcher = new ClipboardWatcher(probe, TimeSpan.FromMilliseconds(10));
        var delivered = new List<string>();
        watcher.OnNewText = text => { delivered.Add(text); return Task.CompletedTask; };
        using var cancellation = new CancellationTokenSource();
        var polling = watcher.RunAsync(cancellation.Token);
        try
        {
            var deadline = DateTime.UtcNow.AddSeconds(3);
            while (delivered.Count == 0 && DateTime.UtcNow < deadline)
                await Task.Delay(20);

            CollectionAssert.AreEqual(new List<string> { expected }, delivered,
                "剪贴板故障被隔离，watch 存活并在恢复后投递新内容。");
            Assert.IsFalse(polling.IsFaulted, "剪贴板轮询主循环未因单次故障终止。");
        }
        finally
        {
            cancellation.Cancel();
            await polling;
            AppDiagnostics.LogDirectoryOverride = previousLog;
        }
    }

    /// <summary>可编程故障探测桩：第 <see cref="FaultOnCall"/> 次序列号读取抛异常，其余基线 0、其后推进 1 触发投递。</summary>
    private sealed class ScriptedFaultProbe : IClipboardProbe
    {
        private int _calls;

        public int FaultOnCall { get; set; }
        public string? Text { get; set; }

        public uint GetSequenceNumber()
        {
            _calls++;
            if (_calls == FaultOnCall)
                throw new InvalidOperationException("injected clipboard fault");
            return _calls <= 1 ? 0u : 1u;
        }

        public Task<string?> TryGetTextAsync() => Task.FromResult(Text);

        public Task<bool> TrySetTextAsync(string text) => Task.FromResult(true);

        public Task<byte[]?> TryGetImageAsync() => Task.FromResult<byte[]?>(null);

        public Task<bool> TrySetImageAsync(byte[] png) => Task.FromResult(true);
    }
}