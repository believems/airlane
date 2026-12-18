using System.Diagnostics;
using System.Text;
using Microsoft.Extensions.Logging;

namespace AirLane.Services.Platform;

static partial class AppDiagnostics
{
    private static readonly Lock Gate = new();
    private static bool _sessionStarted;
    // 操作日志开关（设置页「记录操作日志」）：只门控用户动作面；
    // 网络/传输/自动化诊断日志照常落盘。
    private static volatile bool _operationLogEnabled = true;

    /// <summary>Mac 对齐封顶口径：当前文件 2MB 轮转、归档最多 5 份、全家族总量 8MB。</summary>
    internal static long MaxCurrentLogBytes = 2 * 1024 * 1024;
    internal static int MaxArchivedLogs = 5;
    internal static long MaxTotalLogBytes = 8 * 1024 * 1024;
    /// <summary>测试观察缝：轮转/封顶用目录覆写（生产恒为 null，走真实数据目录）。</summary>
    internal static string? LogDirectoryOverride;

    private static string LogDirectory => LogDirectoryOverride ?? AppPlatform.DataDirectory;

    public static string LogFilePath => Path.Combine(LogDirectory, $"{AppIdentity.Name.ToLowerInvariant()}.log");

    /// <summary>归档命名（与当前文件同目录）：airlane-yyyyMMdd-HHmmss.log，重名加序号。</summary>
    private static string ArchivePath()
    {
        var stamp = DateTimeOffset.Now.ToString("yyyyMMdd-HHmmss");
        var candidate = Path.Combine(
            LogDirectory,
            $"{AppIdentity.Name.ToLowerInvariant()}-{stamp}.log");
        var suffix = 1;
        while (File.Exists(candidate))
        {
            candidate = Path.Combine(
                LogDirectory,
                $"{AppIdentity.Name.ToLowerInvariant()}-{stamp}-{suffix}.log");
            suffix++;
        }
        return candidate;
    }

    public static ILoggerFactory LoggerFactory { get; } =
        Microsoft.Extensions.Logging.LoggerFactory.Create(builder =>
            builder
                .SetMinimumLevel(LogLevel.Information)
                .AddProvider(new DiagnosticsLoggerProvider()));

    public static void Initialize() => EnsureLogFile();

    /// <summary>操作日志开关由启动与设置保存路径同步（避免诊断层反向依赖设置存储）。</summary>
    public static void SetOperationLogEnabled(bool enabled) => _operationLogEnabled = enabled;

    /// <summary>
    /// 测试观察缝：门控放行的操作日志行同步回调（生产恒为 null）。
    /// </summary>
    internal static Action<string>? OperationLogRecorder;

    /// <summary>测试观察缝：诊断日志写入行同步回调（category+message，不含异常正文；生产恒为 null）。</summary>
    internal static Action<string, string>? DiagnosticRecorder;

    /// <summary>
    /// 操作日志（用户动作面）：动作名+时间戳；字段口径不含文件名/内容/设备名。
    /// 关闭开关仅停本面写入，网络/传输/自动化诊断日志（Write/Report）不受影响。
    /// </summary>
    public static void LogOperation(string action)
    {
        if (!_operationLogEnabled)
            return;

        OperationLogRecorder?.Invoke(action);
        Write(LogLevel.Information, "operation", action);
    }

    /// <summary>清空诊断日志（含归档）并补写当前会话头，保持文件可继续追加。</summary>
    public static void ClearLogs()
    {
        lock (Gate)
        {
            try
            {
                Directory.CreateDirectory(LogDirectory);
                foreach (var archive in ListArchivedLogs())
                {
                    try { File.Delete(archive); }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
                File.WriteAllText(
                    LogFilePath,
                    $"{DateTimeOffset.Now:O} [Information] [{AppIdentity.Name}] Session started{Environment.NewLine}");
                _sessionStarted = true;
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                Debug.WriteLine($"[{AppIdentity.Name}] Could not clear the application log: {exception.Message}");
            }
        }
    }

    /// <summary>导出全文（对齐 Mac 口径）：归档按时间序在前，当前文件在后。</summary>
    public static string ReadLog()
    {
        lock (Gate)
        {
            try
            {
                var builder = new StringBuilder();
                foreach (var archive in ListArchivedLogs())
                {
                    builder.Append($"===== {Path.GetFileName(archive)} ====={Environment.NewLine}");
                    builder.Append(File.ReadAllText(archive));
                    builder.AppendLine();
                }
                if (File.Exists(LogFilePath))
                {
                    builder.Append($"===== {Path.GetFileName(LogFilePath)} ====={Environment.NewLine}");
                    builder.Append(File.ReadAllText(LogFilePath));
                }
                return builder.ToString();
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                return $"[Warning] [{AppIdentity.Name}] Could not read the application log: {exception.Message}";
            }
        }
    }

    public static void EnsureLogFile()
    {
        lock (Gate)
        {
            if (_sessionStarted)
                return;

            try
            {
                Directory.CreateDirectory(LogDirectory);
                File.AppendAllText(
                    LogFilePath,
                    $"{Environment.NewLine}{DateTimeOffset.Now:O} [Information] [{AppIdentity.Name}] Session started{Environment.NewLine}");
                _sessionStarted = true;
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                Debug.WriteLine($"[{AppIdentity.Name}] Could not initialize the application log: {exception.Message}");
            }
        }
    }

    public static void Report(string operation, Exception exception) =>
        Write(LogLevel.Warning, AppIdentity.Name, operation, exception);

    public static void Write(
        LogLevel level,
        string category,
        string message,
        Exception? exception = null)
    {
        var summary = $"[{level}] [{category}] {message}";
        Trace.WriteLine(exception is null ? summary : $"{summary} {exception}");
        DiagnosticRecorder?.Invoke(category, message);

        lock (Gate)
        {
            try
            {
                Directory.CreateDirectory(LogDirectory);
                RotateCurrentLogIfNeeded();
                File.AppendAllText(
                    LogFilePath,
                    $"{DateTimeOffset.Now:O} {summary}" +
                    (exception is null
                        ? Environment.NewLine
                        : $"{Environment.NewLine}{exception}{Environment.NewLine}"));
                PruneArchivedLogs();
            }
            catch (Exception logException) when (logException is IOException or UnauthorizedAccessException)
            {
                Debug.WriteLine($"[{AppIdentity.Name}] Could not write the application log: {logException.Message}");
            }
        }
    }

    /// <summary>超过 2MB 轮转：当前文件改名为时间戳归档，新开当前文件。</summary>
    private static void RotateCurrentLogIfNeeded()
    {
        try
        {
            if (!File.Exists(LogFilePath) || new FileInfo(LogFilePath).Length <= MaxCurrentLogBytes)
                return;

            var archive = ArchivePath();
            File.Move(LogFilePath, archive);
        }
        catch (IOException)
        {
            // 轮转失败不阻断当次写入：继续向现有文件追加，下次写入再试。
        }
        catch (UnauthorizedAccessException)
        {
        }
    }

    /// <summary>封顶收敛：归档最多 5 份（超删最旧），家族总量不超 8MB（再删最旧）。</summary>
    private static void PruneArchivedLogs()
    {
        try
        {
            var archives = ListArchivedLogs();
            while (archives.Count > MaxArchivedLogs)
            {
                File.Delete(archives[0]);
                archives.RemoveAt(0);
            }

            long total = File.Exists(LogFilePath) ? new FileInfo(LogFilePath).Length : 0;
            total += archives.Sum(static path => new FileInfo(path).Length);
            while (total > MaxTotalLogBytes && archives.Count > 0)
            {
                total -= new FileInfo(archives[0]).Length;
                File.Delete(archives[0]);
                archives.RemoveAt(0);
            }
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
    }

    /// <summary>归档清单（仅本应用日志家族，修改时间升序）。</summary>
    private static List<string> ListArchivedLogs()
    {
        var prefix = $"{AppIdentity.Name.ToLowerInvariant()}-";
        try
        {
            return Directory.Exists(LogDirectory)
                ? Directory.EnumerateFiles(LogDirectory, prefix + "*.log")
                    .OrderBy(static path => File.GetLastWriteTimeUtc(path))
                    .ToList()
                : [];
        }
        catch (IOException)
        {
            return [];
        }
        catch (UnauthorizedAccessException)
        {
            return [];
        }
    }

    private sealed partial class DiagnosticsLoggerProvider : ILoggerProvider
    {
        public ILogger CreateLogger(string categoryName) => new DiagnosticsLogger(categoryName);

        public void Dispose()
        {
        }
    }

    private sealed class DiagnosticsLogger(string categoryName) : ILogger
    {
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => logLevel >= LogLevel.Information;

        public void Log<TState>(
            LogLevel logLevel,
            EventId eventId,
            TState state,
            Exception? exception,
            Func<TState, Exception?, string> formatter)
        {
            if (IsEnabled(logLevel))
                Write(logLevel, categoryName, formatter(state, exception), exception);
        }
    }
}
