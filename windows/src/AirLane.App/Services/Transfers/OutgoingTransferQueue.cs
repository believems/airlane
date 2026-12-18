namespace AirLane.Services.Transfers;

/// <summary>出站会话并发上限（K=3，对齐 macOS outboundSessionLimit；常量不做配置面）。</summary>
static class OutgoingSessionLimits
{
    public const int SessionLimit = 3;
}

/// <summary>队列执行单元凭据：提交时签发，供注册取消句柄与发起分档取消。</summary>
readonly record struct OutgoingQueueTicket(Guid Id)
{
    public static OutgoingQueueTicket New() => new(Guid.NewGuid());
}

/// <summary>分档取消结果：排队项本地移除（远端会话不存在，不发远端 cancel）；进行中项尽力转发给已注册的取消句柄；未知/已结束无从取消。</summary>
enum OutgoingCancelOutcome
{
    RemovedFromQueue,
    ForwardedCancel,
    Unknown,
}

/// <summary>
/// 出站传输会话队列调度器（对齐 macOS OutboundTransferQueue 同语义）：
/// 执行单元粒度为一次完整出站会话（多选 N 台即 N 个执行单元）；席位（K=3）
/// 满后新提交 FIFO 入队，任一单元结束即出队下一个——失败隔离：单元自身的
/// 错误不阻塞队列推进。执行器以闭包注入（测试注入假执行器，生产包装
/// LocalSendNode.SendAsync——sealed 不可 fake 继承，不走 fake node 路线）。
/// </summary>
sealed class OutgoingTransferQueue(int sessionLimit = OutgoingSessionLimits.SessionLimit)
{
    /// <summary>
    /// 进程级共享队列实例：发送页（单发/多选/广播）与剪贴板自动同步共用，
    /// K 为全局约束（对齐 macOS FileSender 与编排器共用同一队列的口径）。
    /// 测试不使用本实例（直接 new 注入假执行器）。
    /// </summary>
    public static readonly OutgoingTransferQueue Shared = new();

    private readonly Lock _gate = new();
    private readonly Queue<(OutgoingQueueTicket Ticket, Func<OutgoingQueueTicket, Task> Work)> _queuedUnits = new();
    private readonly HashSet<Guid> _inFlight = [];
    private readonly Dictionary<Guid, Func<Task>> _cancelHandlers = [];
    // 取消先于句柄注册的窄竞态：inFlight 且无句柄时记入，注册即补执行。
    private readonly HashSet<Guid> _pendingCancellations = [];

    /// <summary>
    /// 提交一个执行单元：有空位立即启动，否则入队等待。work 收到自己的
    /// ticket（启动即可注册取消句柄，无「返回值赋值前闭包先行」竞态）；
    /// work 的异常在单元内消化，不传播到队列。
    /// </summary>
    public OutgoingQueueTicket Submit(Func<OutgoingQueueTicket, Task> work)
    {
        ArgumentOutOfRangeException.ThrowIfLessThan(sessionLimit, 1);
        var ticket = OutgoingQueueTicket.New();
        lock (_gate)
        {
            if (_inFlight.Count < sessionLimit)
                Launch(ticket, work);
            else
                _queuedUnits.Enqueue((ticket, work));
        }

        return ticket;
    }

    /// <summary>为进行中单元注册取消句柄（排队或已结束的凭据注册被忽略）。句柄指向本地中断与远端 POST /cancel 的既有取消路径；注册前已请求取消的单元立即补执行句柄。</summary>
    public void RegisterCancelHandler(OutgoingQueueTicket ticket, Func<Task> handler)
    {
        Func<Task>? overdue = null;
        lock (_gate)
        {
            if (!_inFlight.Contains(ticket.Id))
                return;

            _cancelHandlers[ticket.Id] = handler;
            if (_pendingCancellations.Remove(ticket.Id))
                overdue = handler;
        }

        if (overdue is not null)
            _ = Task.Run(overdue);
    }

    /// <summary>
    /// 分档取消：queued → 从队列移除（不调 work、不调句柄，远端会话不存在）；
    /// inFlight → 尽力转发给已注册的取消句柄（未注册句柄记入待补，注册即执行）；
    /// 未知/已结束 → Unknown。
    /// </summary>
    public OutgoingCancelOutcome Cancel(OutgoingQueueTicket ticket)
    {
        Func<Task>? handler = null;
        lock (_gate)
        {
            if (RemoveQueued(ticket))
                return OutgoingCancelOutcome.RemovedFromQueue;
            if (!_inFlight.Contains(ticket.Id))
                return OutgoingCancelOutcome.Unknown;
            if (_cancelHandlers.TryGetValue(ticket.Id, out var registered))
            {
                _cancelHandlers.Remove(ticket.Id);
                handler = registered;
            }
            else
            {
                // 进行中但句柄未注册（执行器尚在启动）：记入待补，不空转。
                _pendingCancellations.Add(ticket.Id);
            }
        }

        if (handler is not null)
            _ = Task.Run(handler);
        return OutgoingCancelOutcome.ForwardedCancel;
    }

    /// <summary>队列是否已无任何进行中或排队单元（busy 判定的数据源）。</summary>
    public bool IsIdle
    {
        get
        {
            lock (_gate)
                return _inFlight.Count == 0 && _queuedUnits.Count == 0;
        }
    }

    private bool RemoveQueued(OutgoingQueueTicket ticket)
    {
        if (_queuedUnits.Count == 0 || !_queuedUnits.Any(unit => unit.Ticket == ticket))
            return false;

        var remaining = _queuedUnits.Where(unit => unit.Ticket != ticket).ToArray();
        _queuedUnits.Clear();
        foreach (var unit in remaining)
            _queuedUnits.Enqueue(unit);
        return true;
    }

    private void Launch(OutgoingQueueTicket ticket, Func<OutgoingQueueTicket, Task> work)
    {
        _inFlight.Add(ticket.Id);
        _ = Task.Run(async () =>
        {
            try
            {
                await work(ticket).ConfigureAwait(false);
            }
            catch
            {
                // 失败隔离：单元内的错误由编排层消化为失败终态，队列照常推进。
            }
            finally
            {
                Finish(ticket);
            }
        });
    }

    private void Finish(OutgoingQueueTicket ticket)
    {
        lock (_gate)
        {
            _inFlight.Remove(ticket.Id);
            _cancelHandlers.Remove(ticket.Id);
            _pendingCancellations.Remove(ticket.Id);
            while (_inFlight.Count < sessionLimit && _queuedUnits.Count > 0)
            {
                var next = _queuedUnits.Dequeue();
                Launch(next.Ticket, next.Work);
            }
        }
    }
}
