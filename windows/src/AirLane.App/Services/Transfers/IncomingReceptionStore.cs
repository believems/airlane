namespace AirLane.Services.Transfers;

/// <summary>后台接收浮层的单槽快照（对齐 macOS DropZone 的「正在接收来自 X」→「保存成功！」）。</summary>
sealed record IncomingReceptionState(
    Guid RequestId,
    string SenderAlias,
    int ItemCount,
    long BytesTransferred,
    long TotalBytes,
    bool IsCompleted);

/// <summary>
/// 受信任档后台接收的主窗可见通道：静态镜像 store（参照
/// <see cref="OutgoingTransferListStore"/> 订阅模式）。发布方为
/// <see cref="IncomingTransferCoordinator"/> 的三个后台接收入口，完成态短窗
/// 保留后自动清空。与通知（toast/balloon）并行，二者互不依赖。
/// </summary>
static class IncomingReceptionStore
{
    private static readonly object Gate = new();
    private static IncomingReceptionState? _state;
    private static Guid? _completedRequestId;

    /// <summary>快照变更通知（订阅方重渲染拉取 <see cref="Current"/>）。</summary>
    public static event Action? Changed;

    /// <summary>当前浮层快照；null 即无浮层。</summary>
    public static IncomingReceptionState? Current
    {
        get
        {
            lock (Gate)
                return _state;
        }
    }

    /// <summary>
    /// 进行中的接收进度（同一接收请求各自发布，后到覆盖）。已完成请求的迟到
    /// 进度帧（池线程 post 晚于完成）按代次丢弃，防完成态回退。
    /// </summary>
    public static void PublishProgress(Guid requestId, string senderAlias, int itemCount, long bytesTransferred, long totalBytes)
    {
        lock (Gate)
        {
            if (_completedRequestId == requestId)
                return;
            _state = new IncomingReceptionState(requestId, senderAlias, itemCount, bytesTransferred, totalBytes, IsCompleted: false);
        }

        Changed?.Invoke();
    }

    /// <summary>接收完成：完成态短窗保留（后到的新接收覆盖）后自动清空。</summary>
    public static void PublishCompleted(Guid requestId, string senderAlias, int itemCount)
    {
        IncomingReceptionState published;
        lock (Gate)
        {
            _completedRequestId = requestId;
            _state = published = new IncomingReceptionState(requestId, senderAlias, itemCount, 0, 0, IsCompleted: true);
        }

        Changed?.Invoke();
        _ = Task.Delay(TimeSpan.FromSeconds(4)).ContinueWith(
            _ =>
            {
                void Expire()
                {
                    lock (Gate)
                    {
                        // 短窗内被新的接收覆盖时不清理新状态。
                        if (!ReferenceEquals(_state, published))
                            return;
                        _state = null;
                    }

                    Changed?.Invoke();
                }

                // UI 态收口封送回 UI 线程（池线程不直接 setState）；UI dispatcher
                // 不可用（测试宿主等）时就地执行。
                var dispatcher = Microsoft.UI.Reactor.ReactorApp.UIDispatcher;
                if (dispatcher is null || !dispatcher.TryEnqueue(Expire))
                    Expire();
            },
            TaskScheduler.Default);
    }

    /// <summary>
    /// 清除指定请求的浮层（接收失败/取消时发布方调用；完成态走自动短窗）。
    /// 带所有权校验：只清仍在展示的请求，别的请求正在展示时不动。
    /// </summary>
    public static void Clear(Guid requestId)
    {
        lock (Gate)
        {
            if (_state is null || _state.RequestId != requestId)
                return;
            _state = null;
        }

        Changed?.Invoke();
    }

    /// <summary>测试重置。</summary>
    public static void Reset()
    {
        lock (Gate)
        {
            _state = null;
            _completedRequestId = null;
        }
    }
}
