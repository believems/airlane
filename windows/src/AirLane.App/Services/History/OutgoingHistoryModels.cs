namespace AirLane.Services.History;

/// <summary>
/// 发送历史文件条目（协议名+源路径）：共享重发的持久化输入（源路径重读
/// 重建 SendItem）；流式项（文件对话框选入）的源路径由选择层按位补位；
/// 无源路径的项（文本/选择层亦无路径的流内容）SourcePath 为 null——可
/// 辨认不可重发。
/// </summary>
sealed record OutgoingHistoryFile(string FileName, string? SourcePath);

/// <summary>
/// 发送历史条目（会话级，对齐 Mac 每目标一记录语义）：对端（别名+指纹）、
/// 文件集（含源路径）、失败短码、终态时间。取消终态不入史（用户主动中止
/// 无回看价值）；文本会话文件集空、正文在 PreviewText。上限口径与接收侧
/// 500 固定对齐（接收=文件级、发送=会话级，粒度差如实注明，统一项后续）。
/// </summary>
sealed record OutgoingHistoryEntry(
    Guid Id,
    string PeerAlias,
    string PeerFingerprint,
    IReadOnlyList<OutgoingHistoryFile> Files,
    long TotalBytes,
    DateTimeOffset SentAt) : IHistoryEntry
{
    /// <summary>失败短码（null=成功）：pin / pin-rejected / rate-limited / peer-busy / declined 族（-untrusted / -receiving-off）/ failed。</summary>
    public string? FailureCode { get; init; }

    /// <summary>失败消息正文（Failed 终态的本地化原因，发送行失败线展示用）。</summary>
    public string? FailureMessage { get; init; }

    /// <summary>文本会话的正文预览；非文本会话为 null。</summary>
    public string? PreviewText { get; init; }

    public bool Succeeded => FailureCode is null;

    /// <summary>是否纯文本会话（单文本项、无文件集）：标题走预览形态。</summary>
    public bool IsText => PreviewText is not null;

    string IHistoryEntry.PeerOrSenderAlias => PeerAlias;

    string IHistoryEntry.Path => Files is [var first, ..] ? first.SourcePath ?? string.Empty : string.Empty;

    string? IHistoryEntry.Preview => PreviewText;

    long IHistoryEntry.Size => TotalBytes;

    DateTimeOffset IHistoryEntry.Time => SentAt;

    /// <summary>
    /// 过滤用主标题（行展示另有会话级形态）：文本会话用单行化预览，文件
    /// 会话用首个文件名（多文件会话行展示为「N 个项目」，搜索仍命中首名）。
    /// </summary>
    public string DisplayTitle => IsText
        ? HistoryPreviewLine.Normalize(PreviewText!, 200)
        : Files is [var first, ..] ? first.FileName : string.Empty;

    /// <summary>发送行的类型图标：文本会话固定文本消息形态；文件会话单文件按源名识别、多文件取通用文档形态。</summary>
    public FileTypeGlyphKind GlyphKind => IsText
        ? FileTypeGlyphKind.TextMessage
        : Files switch
        {
            [{ FileName: var only }, ..] => FileTypeGlyphs.KindForPath(only),
            _ => FileTypeGlyphKind.Document,
        };
}
