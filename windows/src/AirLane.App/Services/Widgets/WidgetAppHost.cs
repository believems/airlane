using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Serialization;
using LocalSendDotNet;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Widgets;

static class WidgetAppHost
{
    public const string MutexName = AppIntegrationIds.RunningMutex;
    public const string CommandEventName = AppIntegrationIds.WidgetCommandEvent;
    public const string SnapshotFileName = "widget-snapshot.json";
    public const string CommandFileName = "widget-command.json";

    private static readonly Lock Gate = new();
    // 快照写盘专用锁：串行化落盘与节流窗状态（与状态锁 Gate 分离——进度
    // tick 来自 UI 线程与线程池两路，锁外并发 Move 互撞）。
    private static readonly Lock WriteGate = new();
    // 快照写盘节流：进度 tick 高频到达，合并为「首帧立即+窗口内合并+窗口
    // 到期尾随 flush 落最新帧」（闹钟锚定上次写盘+窗长，持续 tick 流下每窗
    // 至多一帧；tick 停止后最后帧于窗尾落盘）。Stop/出站终态强制 flush 不丢末帧。
    private static long _lastSnapshotWriteTimestamp;
    private static bool _snapshotFlushPending;
    private static Timer? _snapshotFlush;
    private static Mutex? _runningMutex;
    private static EventWaitHandle? _commandEvent;
    private static RegisteredWaitHandle? _commandWait;
    private static bool _started;

    /// <summary>快照节流窗（测试收紧）；磁盘写盘计数（测试断言合并次数，仅计实际写盘）。</summary>
    internal static TimeSpan SnapshotFlushWindow { get; set; } = TimeSpan.FromMilliseconds(400);
    internal static int SnapshotDiskWrites { get; private set; }

    /// <summary>测试用快照目录重定向（AppDiagnostics.LogDirectoryOverride 同式）：快照不落真实用户数据。</summary>
    internal static string? SnapshotDirectoryOverride { get; set; }

    /// <summary>测试缝：复位写盘计数与挂起的尾随 flush（挂 WriteGate）。</summary>
    internal static void ResetSnapshotWriteTracking()
    {
        Timer? pending;
        lock (WriteGate)
        {
            // 锁内只摘引用与状态，Dispose 出锁（统一模式：Timer.Dispose 在锁内
            // 可能阻塞等待正在执行的回调，而回调要拿本锁——自锁死）。
            pending = _snapshotFlush;
            _snapshotFlush = null;
            _snapshotFlushPending = false;
            SnapshotDiskWrites = 0;
            // 哨兵 0＝「从未写盘」：首帧经节流判据（0 距上次写盘 > 窗长）立即
            // 落盘，不空等第一个窗。
            _lastSnapshotWriteTimestamp = 0;
        }

        pending?.Dispose();
    }

    private static AppRuntimeState _runtime = AppRuntimeState.Initial;
    private static AppSettings _settings = AppSettings.Default;
    private static OutgoingTransferViewState? _outgoing;
    private static bool _serverDesired = true;

    public static event Action<string>? CommandReceived;

    public static void Start()
    {
        lock (Gate)
        {
            if (_started)
                return;

            _started = true;
            IncomingTransferProgressStore.Changed += WriteSnapshot;
            _runningMutex = new Mutex(initiallyOwned: true, MutexName, out _);
            _commandEvent = new EventWaitHandle(false, EventResetMode.AutoReset, CommandEventName);
            _commandWait = ThreadPool.RegisterWaitForSingleObject(
                _commandEvent,
                static (_, _) => DrainCommand(),
                null,
                -1,
                executeOnlyOnce: false);
        }

        // 首帧是冷启动关键帧：强制立即落盘。
        WriteSnapshot(forceFlush: true);
        DrainCommand();
    }

    public static void Stop()
    {
        lock (Gate)
        {
            if (!_started)
                return;

            _started = false;
            IncomingTransferProgressStore.Changed -= WriteSnapshot;
            _outgoing = null;
            _serverDesired = false;
            _runtime = AppRuntimeState.Initial with { NodeState = LocalSendNodeState.Stopped };
        }

        // 终态帧强制落盘：节流窗内的挂起 tick 随本次写盘收敛，不丢终帧。
        WriteSnapshot(forceFlush: true);

        lock (Gate)
        {
            _commandWait?.Unregister(null);
            _commandWait = null;
            _commandEvent?.Dispose();
            _commandEvent = null;
            _runningMutex?.Dispose();
            _runningMutex = null;
        }
    }

    public static void Update(
        AppRuntimeState runtime,
        AppSettings settings,
        OutgoingTransferViewState? outgoing,
        bool serverDesired)
    {
        lock (Gate)
        {
            _runtime = runtime;
            _settings = settings;
            _outgoing = outgoing;
            _serverDesired = serverDesired;
        }

        // 出站终态帧强制立即落盘（终态即清快照传输行，等节流窗会让宿主停留在
        // 进行中画面）；进度 tick 走节流合并。
        WriteSnapshot(outgoing is OutgoingTransferViewState.Finished);
    }

    private static void DrainCommand()
    {
        var path = Path.Combine(AppPlatform.DataDirectory, CommandFileName);
        string? verb = null;
        try
        {
            if (File.Exists(path))
            {
                var json = File.ReadAllText(path);
                try
                {
                    File.Delete(path);
                }
                catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
                {
                    AppDiagnostics.Report("Could not delete a consumed widget command", exception);
                }

                var command = JsonSerializer.Deserialize(json, WidgetHostJsonContext.Default.WidgetCommandFile);
                verb = command?.Verb?.Trim();
            }
        }
        catch (Exception exception) when (exception is JsonException or IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not read the widget command", exception);
        }

        if (string.IsNullOrWhiteSpace(verb))
            return;

        Dispatch(() => CommandReceived?.Invoke(verb));
    }

    private static void Dispatch(Action action)
    {
        var dispatcher = ReactorApp.UIDispatcher;
        if (dispatcher is null || dispatcher.HasThreadAccess)
        {
            action();
            return;
        }

        dispatcher.TryEnqueue(DispatcherQueuePriority.Normal, () => action());
    }

    private static void WriteSnapshot() => WriteSnapshot(forceFlush: false);

    private static void WriteSnapshot(bool forceFlush)
    {
        if (!forceFlush)
        {
            lock (WriteGate)
            {
                var sinceLastWrite = Stopwatch.GetElapsedTime(_lastSnapshotWriteTimestamp);
                if (sinceLastWrite < SnapshotFlushWindow)
                {
                    // 窗内 tick 合并：挂起尾随 flush，写盘时才取状态（合并天然落最新帧）。
                    _snapshotFlushPending = true;
                    _snapshotFlush ??= new Timer(
                        static _ => FlushPendingSnapshot(),
                        null,
                        SnapshotFlushWindow - sinceLastWrite,
                        Timeout.InfiniteTimeSpan);
                    return;
                }
            }
        }
        else
        {
            // 强制帧自带最新状态：收敛挂起的尾随 flush，避免计时器随后补写同一状态。
            CancelPendingSnapshotFlush();
        }

        WriteSnapshotToDisk();
    }

    private static void FlushPendingSnapshot()
    {
        Timer? pending;
        bool flush;
        lock (WriteGate)
        {
            // 锁内摘引用（该 Timer 即本次回调自身）与挂起判定，Dispose 出锁
            // （统一模式，理由见 ResetSnapshotWriteTracking）。
            pending = _snapshotFlush;
            _snapshotFlush = null;
            flush = _snapshotFlushPending;
            _snapshotFlushPending = false;
        }

        pending?.Dispose();
        if (flush)
            WriteSnapshotToDisk();
    }

    private static void CancelPendingSnapshotFlush()
    {
        Timer? pending;
        lock (WriteGate)
        {
            // 锁内摘引用与状态，Dispose 出锁（统一模式）。
            pending = _snapshotFlush;
            _snapshotFlush = null;
            _snapshotFlushPending = false;
        }

        pending?.Dispose();
    }

    private static void WriteSnapshotToDisk()
    {
        AppRuntimeState runtime;
        AppSettings settings;
        OutgoingTransferViewState? outgoing;
        IncomingTransferProgress? incoming;
        bool serverDesired;
        lock (Gate)
        {
            runtime = _runtime;
            settings = _settings;
            outgoing = _outgoing;
            incoming = _started ? IncomingTransferProgressStore.Current : null;
            serverDesired = _serverDesired;
        }

        var t = AppIntl.For(settings);
        var transfer = incoming is null
            ? OfferTransfer(runtime, t) ?? OutgoingTransfer(outgoing)
            : ToFile(incoming);
        var snapshot = new WidgetSnapshotFile
        {
            Schema = 2,
            ServerRunning = runtime.NodeState == LocalSendNodeState.Running,
            ServerBusy = runtime.NodeState is LocalSendNodeState.Starting or LocalSendNodeState.Stopping,
            ServerDesired = serverDesired,
            Alias = settings.ResolvedAlias,
            Language = AppLocale.Resolve(settings.LanguageIndex),
            Chrome = Chrome(t),
            Devices = runtime.NodeState == LocalSendNodeState.Running
                ?
                [
                    .. runtime.Devices.Select(static device => new WidgetDeviceFile
                    {
                        Alias = device.Alias,
                        Type = device.DeviceType.ToString().ToLowerInvariant(),
                    })
                ]
                : [],
            Transfer = transfer,
        };

        // 读端共享契约（外部 Widget 宿主进程，不在本仓）：读快照须以
        // FileShare.ReadWrite|FileShare.Delete 打开，否则与 MoveFileEx 的原子
        // 替换互撞；本侧短退避重试只是兜底，不承诺对独占读安全。
        lock (WriteGate)
        {
            try
            {
                AtomicFile.WriteAllText(
                    Path.Combine(SnapshotDirectoryOverride ?? AppPlatform.DataDirectory, SnapshotFileName),
                    JsonSerializer.Serialize(snapshot, WidgetHostJsonContext.Default.WidgetSnapshotFile));
                SnapshotDiskWrites++;
            }
            catch (Exception exception) when (exception is JsonException or IOException or UnauthorizedAccessException)
            {
                AppDiagnostics.Report("Could not write the widget snapshot", exception);
            }
            finally
            {
                // 写盘成败都推进节流基准：失败风暴不放大为逐 tick 重试落盘。
                _lastSnapshotWriteTimestamp = Stopwatch.GetTimestamp();
            }
        }
    }

    private static WidgetTransferFile ToFile(IncomingTransferProgress incoming) => new()
    {
        Incoming = true,
        Title = incoming.Title,
        Peer = incoming.Peer,
        Status = incoming.Status,
        BytesTransferred = incoming.BytesTransferred,
        TotalBytes = incoming.TotalBytes,
        Indeterminate = incoming.Indeterminate,
    };

    private static WidgetTransferFile? OfferTransfer(AppRuntimeState runtime, IntlAccessor t)
    {
        var request = runtime.IncomingTransfers.FirstOrDefault();
        if (request is null)
            return null;

        var title = request.Items.Count == 1
            ? request.Items[0].FileName
            : t.Message(new("App", "ContentItems"), ("count", request.Items.Count));
        return new WidgetTransferFile
        {
            Incoming = true,
            Title = title,
            Peer = request.Sender.Alias,
            Status = t.Message(new("App", "TrayWaitingReceive")),
            TotalBytes = request.Items.Sum(static item => item.Size),
            Indeterminate = true,
        };
    }

    private static WidgetChromeFile Chrome(IntlAccessor t) => new()
    {
        AppStatusOpen = t.Message(new("App", "WidgetAppOpen")),
        AppStatusClosed = t.Message(new("App", "WidgetAppClosedStatus")),
        ServerLabel = t.Message(new("App", "TrayReceiveService")),
        ServerOn = t.Message(new("App", "WidgetServerOn")),
        ServerOff = t.Message(new("App", "WidgetServerOff")),
        HintAppClosed = t.Message(new("App", "WidgetHintAppClosed")),
        HintServerOn = t.Message(new("App", "WidgetHintServerOn")),
        HintServerOff = t.Message(new("App", "WidgetHintServerOff")),
        EmptyNoDevices = t.Message(new("App", "TrayNoDevices")),
        EmptyReceivingOff = t.Message(new("App", "WidgetReceivingOff")),
        EmptyAppClosed = t.Message(new("App", "WidgetAppClosed")),
        HistoryEmpty = t.Message(new("App", "HistoryEmpty")),
        NearbyTab = t.Message(new("App", "TrayNearbyTab")),
        HistoryTab = t.Message(new("App", "TrayHistoryTab")),
        NearbyCount = t.Message(new("App", "WidgetNearbyCount")),
        HistoryCount = t.Message(new("App", "WidgetHistoryCount")),
        FromPeer = t.Message(new("App", "TrayFromPeer")),
        ToPeer = t.Message(new("App", "TrayToPeer")),
    };

    private static WidgetTransferFile? OutgoingTransfer(OutgoingTransferViewState? outgoing)
    {
        if (outgoing is not OutgoingTransferViewState.Pending(var transfer))
            return null;

        return new WidgetTransferFile
        {
            Incoming = false,
            Title = transfer.ContentSummary,
            Peer = transfer.Receiver.Alias,
            Status = transfer.Status,
            BytesTransferred = transfer.BytesTransferred,
            TotalBytes = transfer.TotalBytes,
            Indeterminate = transfer.TotalBytes <= 0
                            || transfer.State is TransferState.Preparing or TransferState.WaitingForAcceptance,
        };
    }

}

sealed class WidgetSnapshotFile
{
    public int Schema { get; set; } = 1;
    public bool ServerRunning { get; set; }
    public bool ServerBusy { get; set; }
    public bool ServerDesired { get; set; }
    public string? Alias { get; set; }
    public string? Language { get; set; }
    public List<WidgetDeviceFile>? Devices { get; set; }
    public WidgetTransferFile? Transfer { get; set; }
    public WidgetChromeFile? Chrome { get; set; }
}

sealed class WidgetChromeFile
{
    public string? AppStatusOpen { get; set; }
    public string? AppStatusClosed { get; set; }
    public string? ServerLabel { get; set; }
    public string? ServerOn { get; set; }
    public string? ServerOff { get; set; }
    public string? HintAppClosed { get; set; }
    public string? HintServerOn { get; set; }
    public string? HintServerOff { get; set; }
    public string? EmptyNoDevices { get; set; }
    public string? EmptyReceivingOff { get; set; }
    public string? EmptyAppClosed { get; set; }
    public string? HistoryEmpty { get; set; }
    public string? NearbyTab { get; set; }
    public string? HistoryTab { get; set; }
    public string? NearbyCount { get; set; }
    public string? HistoryCount { get; set; }
    public string? FromPeer { get; set; }
    public string? ToPeer { get; set; }
}

sealed class WidgetDeviceFile
{
    public string? Alias { get; set; }
    public string? Type { get; set; }
}

sealed class WidgetTransferFile
{
    public bool Incoming { get; set; }
    public string? Title { get; set; }
    public string? Peer { get; set; }
    public string? Status { get; set; }
    public long BytesTransferred { get; set; }
    public long TotalBytes { get; set; }
    public bool Indeterminate { get; set; }
}

sealed class WidgetCommandFile
{
    public string? Verb { get; set; }
}

[JsonSourceGenerationOptions(WriteIndented = true, PropertyNameCaseInsensitive = true)]
[JsonSerializable(typeof(WidgetSnapshotFile))]
[JsonSerializable(typeof(WidgetChromeFile))]
[JsonSerializable(typeof(WidgetCommandFile))]
internal sealed partial class WidgetHostJsonContext : JsonSerializerContext;
