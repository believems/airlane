namespace AirLane.Pages.Send;

/// <summary>
/// 发送页多选集合会话态（勾选=加入群发集合）：仅存在于发送页会话内，
/// 不入设置持久化（发送页是即时操作面）；与待发内容（SelectedSendItem）
/// 完全隔离——勾选集合不触碰内容选择，点卡即发也不消费勾选集合
/// （单台快捷路径与群发路径各自独立，互不串扰）。
/// </summary>
sealed class SendTargetsSelection
{
    private readonly Lock _gate = new();
    // List 保插入序（HashSet 枚举序不保证——删除重加会复用槽位），HashSet 保 O(1) 查重。
    private readonly List<string> _orderedFingerprints = [];
    private readonly HashSet<string> _selectedFingerprints = new(StringComparer.OrdinalIgnoreCase);

    public event Action? Changed;

    /// <summary>当前选中指纹集合（保持勾选先后序）。</summary>
    public IReadOnlyList<string> SelectedFingerprints
    {
        get
        {
            lock (_gate)
                return _orderedFingerprints.ToArray();
        }
    }

    public int Count
    {
        get
        {
            lock (_gate)
                return _orderedFingerprints.Count;
        }
    }

    /// <summary>勾选/取消勾选（幂等：重复勾选或勾选已移除设备返回原态）。</summary>
    public bool Toggle(string fingerprint)
    {
        bool nowSelected;
        lock (_gate)
        {
            if (_selectedFingerprints.Remove(fingerprint))
            {
                RemoveOrdered(fingerprint);
                nowSelected = false;
            }
            else
            {
                _selectedFingerprints.Add(fingerprint);
                _orderedFingerprints.Add(fingerprint);
                nowSelected = true;
            }
        }

        Changed?.Invoke();
        return nowSelected;
    }

    public bool IsSelected(string fingerprint)
    {
        lock (_gate)
            return _selectedFingerprints.Contains(fingerprint);
    }

    public void Remove(string fingerprint)
    {
        bool removed;
        lock (_gate)
        {
            removed = _selectedFingerprints.Remove(fingerprint);
            if (removed)
                RemoveOrdered(fingerprint);
        }

        if (removed)
            Changed?.Invoke();
    }

    /// <summary>有序容器按忽略大小写口径同步移除（与 HashSet 的比对口径一致）。</summary>
    private void RemoveOrdered(string fingerprint)
    {
        var index = _orderedFingerprints.FindIndex(
            stored => stored.Equals(fingerprint, StringComparison.OrdinalIgnoreCase));
        if (index >= 0)
            _orderedFingerprints.RemoveAt(index);
    }

    public void Clear()
    {
        lock (_gate)
        {
            _selectedFingerprints.Clear();
            _orderedFingerprints.Clear();
        }

        Changed?.Invoke();
    }
}
