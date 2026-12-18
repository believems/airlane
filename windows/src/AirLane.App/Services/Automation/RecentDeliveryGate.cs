namespace AirLane.Services.Automation;

/// <summary>
/// 剪贴板内容的近窗口去重门（对齐 macOS RecentDeliveryGate：2 秒窗口、32 容量）。
/// 接收端用它吸收「对端写回相同文本」的重复变化，用户复制刚收到的文本再发
/// 也不会在对端产生第二次落板。
/// </summary>
sealed class RecentDeliveryGate(TimeSpan duplicateWindow, int capacity)
{
    private readonly Queue<(string Signature, DateTimeOffset SeenAt)> _recent = new();

    public bool ShouldDeliver(string signature)
    {
        var now = DateTimeOffset.UtcNow;
        while (_recent.Count > 0 && now - _recent.Peek().SeenAt >= duplicateWindow)
            _recent.Dequeue();

        if (_recent.Any(entry => entry.Signature == signature))
            return false;

        _recent.Enqueue((signature, now));
        if (_recent.Count > capacity)
            _recent.Dequeue();
        return true;
    }
}
