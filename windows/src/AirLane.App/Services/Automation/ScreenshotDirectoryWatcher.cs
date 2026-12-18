using Microsoft.Extensions.Logging;

namespace AirLane.Services.Automation;

/// <summary>
/// 截图目录监听（对齐 macOS ScreenshotWatcher：事件源+防抖扫描+种子+文件稳定性验证）。
/// Windows 截图工具（Snipping Tool / PrtScn）默认自动保存到「图片\Screenshots」，
/// 目录本身即截图语义，无需 macOS 的 Spotlight 截图标记判定。
/// </summary>
sealed class ScreenshotDirectoryWatcher : IDisposable
{
    private static readonly string[] ImageExtensions = [".png", ".jpg", ".jpeg", ".bmp"];

    private readonly TimeSpan _debounceDelay;
    private readonly TimeSpan _stabilityDelay;
    private FileSystemWatcher? _watcher;
    private CancellationTokenSource? _debounceSource;
    private CancellationTokenSource? _lifecycle;
    private readonly Dictionary<string, DateTimeOffset> _seenPaths = [];
    private DateTimeOffset _startedAt;

    /// <summary>探测到稳定落盘的新截图时触发（路径绝对化）。</summary>
    public Func<string, Task>? OnScreenshot { get; set; }

    public ScreenshotDirectoryWatcher(TimeSpan? debounceDelay = null, TimeSpan? stabilityDelay = null)
    {
        _debounceDelay = debounceDelay ?? TimeSpan.FromMilliseconds(200);
        _stabilityDelay = stabilityDelay ?? TimeSpan.FromMilliseconds(300);
    }

    /// <summary>系统截图目录（图片\Screenshots）；目录不存在返回 null（监听不启动，仅记日志）。</summary>
    public static string? DefaultScreenshotsDirectory()
    {
        var pictures = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
        if (string.IsNullOrWhiteSpace(pictures))
            return null;

        var directory = Path.Combine(pictures, "Screenshots");
        return Directory.Exists(directory) ? directory : null;
    }

    /// <summary>开始监听（目录必须存在）；返回是否成功启动。</summary>
    public bool Start(string directory)
    {
        Stop();
        if (!Directory.Exists(directory))
        {
            AppDiagnostics.Write(
                LogLevel.Warning,
                "screenshot-sync",
                $"The screenshot directory is unavailable: {directory}");
            return false;
        }

        var fullPath = Path.GetFullPath(directory);
        _startedAt = DateTimeOffset.UtcNow;
        _lifecycle = new CancellationTokenSource();
        SeedExistingFiles(fullPath);

        var watcher = new FileSystemWatcher(fullPath)
        {
            IncludeSubdirectories = false,
            InternalBufferSize = 64 * 1024,
            NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size,
        };
        watcher.Created += (_, _) => ScheduleScan(fullPath);
        watcher.Changed += (_, _) => ScheduleScan(fullPath);
        watcher.Renamed += (_, _) => ScheduleScan(fullPath);
        watcher.Error += (_, eventArgs) => AppDiagnostics.Report(
            "The screenshot watcher lost directory events", eventArgs.GetException());
        watcher.EnableRaisingEvents = true;
        _watcher = watcher;
        return true;
    }

    public void Stop()
    {
        _watcher?.Dispose();
        _watcher = null;
        _debounceSource?.Cancel();
        _debounceSource?.Dispose();
        _debounceSource = null;
        _lifecycle?.Cancel();
        _lifecycle?.Dispose();
        _lifecycle = null;
        _seenPaths.Clear();
    }

    public void Dispose() => Stop();

    /// <summary>扫描并触发新截图（测试直接驱动；正常由 watcher 事件防抖驱动）。</summary>
    public async Task ScanOnceAsync(string directory)
    {
        var fullPath = Path.GetFullPath(directory);
        var candidates = ImageFiles(fullPath)
            .Where(path => !_seenPaths.ContainsKey(path))
            .Where(path => FileDate(path) >= _startedAt.AddSeconds(-1))
            .OrderBy(FileDate)
            .ToArray();

        foreach (var candidate in candidates)
        {
            _seenPaths[candidate] = FileDate(candidate);
            await VerifyStableFileAsync(candidate).ConfigureAwait(false);
        }

        PruneSeenPaths();
    }

    private void ScheduleScan(string directory)
    {
        // 防抖（对齐 macOS 0.18s 合并）：截图工具分多事件写文件，只留最后一次扫描。
        var source = _debounceSource;
        source?.Cancel();
        source = new CancellationTokenSource();
        _debounceSource = source;
        var token = source.Token;
        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(_debounceDelay, token).ConfigureAwait(false);
                await ScanOnceAsync(directory).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not scan the screenshot directory", exception);
            }
        }, CancellationToken.None);
    }

    private async Task VerifyStableFileAsync(string path)
    {
        // 稳定性验证（对齐 macOS 0.3s 双读）：截图写盘是渐进过程，大小稳定才发送。
        var firstSize = FileSize(path);
        if (firstSize <= 0)
            return;

        try
        {
            await Task.Delay(_stabilityDelay, _lifecycle?.Token ?? CancellationToken.None).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            return;
        }

        var secondSize = FileSize(path);
        if (firstSize != secondSize || secondSize <= 0 || !File.Exists(path))
            return;

        if (OnScreenshot is { } handler)
            await handler(path).ConfigureAwait(false);
    }

    private void SeedExistingFiles(string directory)
    {
        foreach (var path in ImageFiles(directory))
            _seenPaths[path] = FileDate(path);
        PruneSeenPaths();
    }

    private static IReadOnlyList<string> ImageFiles(string directory)
    {
        try
        {
            return Directory.EnumerateFiles(directory)
                .Where(path => ImageExtensions.Contains(
                    Path.GetExtension(path), StringComparer.OrdinalIgnoreCase))
                .Select(Path.GetFullPath)
                .ToArray();
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not enumerate the screenshot directory", exception);
            return [];
        }
    }

    private static DateTimeOffset FileDate(string path)
    {
        try
        {
            return File.GetLastWriteTimeUtc(path);
        }
        catch (IOException)
        {
            return DateTimeOffset.MinValue;
        }
    }

    private static long FileSize(string path)
    {
        try
        {
            return new FileInfo(path).Length;
        }
        catch (IOException)
        {
            return -1;
        }
    }

    /// <summary>seen 集修剪（对齐 macOS：24 小时窗口、512 容量），防止长期运行膨胀。</summary>
    private void PruneSeenPaths()
    {
        var cutoff = DateTimeOffset.UtcNow.AddHours(-24);
        var stale = _seenPaths.Where(pair => pair.Value < cutoff).Select(static pair => pair.Key).ToArray();
        foreach (var key in stale)
            _seenPaths.Remove(key);

        if (_seenPaths.Count > 512)
        {
            var toRemove = _seenPaths
                .OrderBy(static pair => pair.Value)
                .Take(_seenPaths.Count - 512)
                .Select(static pair => pair.Key)
                .ToArray();
            foreach (var key in toRemove)
                _seenPaths.Remove(key);
        }
    }
}
