using LocalSendDotNet;

namespace AirLane.Services.Transfers;

/// <summary>「进行中的传输」列表区行模型（全量出站会话，含排队、后台自动同步）。</summary>
sealed record OutgoingTransferRow(
    Guid TransferId,
    string DeviceAlias,
    string ContentSummary,
    TransferState State,
    long BytesTransferred,
    long TotalBytes,
    /// <summary>排队中（未发起远端会话）：行呈现排队态文案，取消走本地分档。</summary>
    bool IsQueued,
    Action Cancel);

/// <summary>
/// 出站传输列表区的静态镜像 store（参照 FavoriteDeviceStore 订阅模式）：
/// 队列编排层每次会话状态变化发布快照，SendPage 经 UseExternalStore 订阅
/// 渲染。完成终态行短窗驻留（裁决值 5s）后自动收口；终态移除即记墓碑，
/// 会话迟到进度帧不再复活行。收口行只入各完成面（通知/接收方），本卡
/// 不驻留历史。收口语义与 macOS 端一致（完成行不驻留）；实现路径因 UI
/// 架构异——macOS 端终态行依托菜单生命周期自然收口，本端为 5s 固定窗口。
/// </summary>
static class OutgoingTransferListStore
{
    /// <summary>完成终态行短窗（裁决值）：窗口内行驻留呈现，到期自动收口。</summary>
    internal static TimeSpan CompletedRowRetention { get; set; } = TimeSpan.FromSeconds(5);

    private const int RetiredCapacity = 512;
    private static readonly object Gate = new();
    private static IReadOnlyList<OutgoingTransferRow> _rows = [];
    private static readonly HashSet<Guid> _retired = [];
    private static readonly Queue<Guid> _retiredOrder = new();

    /// <summary>快照变更通知（订阅方重渲染拉取 <see cref="Rows"/>）。</summary>
    public static event Action? Changed;

    /// <summary>当前行快照（transferId 升序稳定序，由发布方保证行序语义）。</summary>
    public static IReadOnlyList<OutgoingTransferRow> Rows
    {
        get
        {
            lock (Gate)
                return _rows;
        }
    }

    /// <summary>按会话合并/覆盖一行（不存在即追加）；已收口会话的迟到进度帧丢弃。</summary>
    public static void Upsert(OutgoingTransferRow row)
    {
        lock (Gate)
        {
            if (_retired.Contains(row.TransferId))
                return;
            _rows = _rows.Where(existing => existing.TransferId != row.TransferId).Append(row).ToArray();
        }

        Changed?.Invoke();
    }

    /// <summary>完成终态行：短窗驻留后自动收口（收口即记墓碑）。</summary>
    public static void Complete(OutgoingTransferRow row)
    {
        lock (Gate)
        {
            if (_retired.Contains(row.TransferId))
                return;
            _rows = _rows.Where(existing => existing.TransferId != row.TransferId).Append(row).ToArray();
        }

        Changed?.Invoke();
        _ = Task.Delay(CompletedRowRetention).ContinueWith(
            _ => Remove(row.TransferId), TaskScheduler.Default);
    }

    /// <summary>终态行移除（记墓碑：同会话迟到进度帧不再复活行）。</summary>
    public static void Remove(Guid transferId)
    {
        lock (Gate)
        {
            RetireLocked(transferId);
            if (_rows.All(row => row.TransferId != transferId))
                return;
            _rows = _rows.Where(row => row.TransferId != transferId).ToArray();
        }

        Changed?.Invoke();
    }

    /// <summary>清空（测试重置与页面卸载兜底）。</summary>
    public static void Reset()
    {
        lock (Gate)
        {
            _rows = [];
            _retired.Clear();
            _retiredOrder.Clear();
        }
    }

    private static void RetireLocked(Guid transferId)
    {
        if (_retired.Add(transferId))
            _retiredOrder.Enqueue(transferId);
        while (_retiredOrder.Count > RetiredCapacity)
            _retired.Remove(_retiredOrder.Dequeue());
    }
}
