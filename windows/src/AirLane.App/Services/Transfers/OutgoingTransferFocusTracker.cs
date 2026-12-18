namespace AirLane.Services.Transfers;

/// <summary>
/// 出站焦点行分流（B20 契约）：overlay 焦点行=最后一次前台主动操作（点卡
/// 即发/多选发送/广播确认）触发的会话集合——前台批次的进度/状态推 overlay，
/// 后台会话（自动同步静默触发）不抢焦点；前台会话逐台终态后移出集合，
/// 集合清空即焦点行清空（PinRequired 等待重试期间保持焦点由编排层决定
/// 不标记终态）。列表区承载全量出站会话（两层不重复计数——焦点会话在
/// 列表区同样有行）。
/// </summary>
sealed class OutgoingTransferFocusTracker
{
    private readonly HashSet<Guid> _foregroundTransfers = [];

    /// <summary>当前是否有前台会话持有焦点行。</summary>
    public bool HasFocus
    {
        get
        {
            lock (_foregroundTransfers)
                return _foregroundTransfers.Count > 0;
        }
    }

    /// <summary>前台主动操作触发的（一批）会话：取得焦点行（清空此前的前台集合）。</summary>
    public void MarkForeground(params Guid[] transferIds)
    {
        lock (_foregroundTransfers)
        {
            _foregroundTransfers.Clear();
            foreach (var transferId in transferIds)
                _foregroundTransfers.Add(transferId);
        }
    }

    /// <summary>
    /// 追加前台会话而保留仍在集合中的兄弟（如 PIN 重试接管焦点）：批次兄弟
    /// 未终态时集合不清空——迟到的 PinRequired 台仍按前台分流弹窗，兄弟终
    /// 态也不提前清焦点行。
    /// </summary>
    public void AddForeground(Guid transferId)
    {
        lock (_foregroundTransfers)
            _foregroundTransfers.Add(transferId);
    }

    /// <summary>前台会话终态：移出焦点集合；集合清空即焦点行清空。后台会话终态调用本方法无效果（不在集合内）。</summary>
    public void MarkFinished(Guid transferId)
    {
        lock (_foregroundTransfers)
            _foregroundTransfers.Remove(transferId);
    }

    /// <summary>该会话的进度/状态是否应发布到 overlay 焦点行（后台会话仅进列表区）。</summary>
    public bool ShouldPublishToFocus(Guid transferId)
    {
        lock (_foregroundTransfers)
            return _foregroundTransfers.Contains(transferId);
    }
}
