namespace AirLane.Services.History;

/// <summary>
/// 历史条目通用面（接收文件级/发送会话级两实现）：搜索过滤的统一输入——
/// 字段语义按方向命名（PeerOrSenderAlias 接收=发送方、发送=目标对端），
/// 过滤/排序/类型判定共用；命令面按方向分派（页层各自挂命令）。
/// </summary>
interface IHistoryEntry
{
    Guid Id { get; }

    /// <summary>历史行主标题（接收=文件名或文本预览；发送=会话摘要或文本预览）。</summary>
    string DisplayTitle { get; }

    /// <summary>对端名（接收=发送方别名；发送=目标设备别名）。</summary>
    string PeerOrSenderAlias { get; }

    /// <summary>代表性路径（接收=落盘路径；发送=首个源路径，文本会话为空）。</summary>
    string Path { get; }

    /// <summary>文本条目正文预览；无预览的条目为 null。</summary>
    string? Preview { get; }

    /// <summary>条目大小（接收=文件字节数；发送=会话总字节数）。</summary>
    long Size { get; }

    /// <summary>历史行类型图标。</summary>
    FileTypeGlyphKind GlyphKind { get; }

    /// <summary>条目时间（接收=接收时刻；发送=终态时刻）。</summary>
    DateTimeOffset Time { get; }
}
