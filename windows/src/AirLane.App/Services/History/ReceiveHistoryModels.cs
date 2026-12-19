namespace AirLane.Services.History;

sealed record ReceiveHistoryEntry(
    Guid Id,
    string FileName,
    string Path,
    long Size,
    string SenderAlias,
    DateTimeOffset ReceivedAt) : IHistoryEntry
{
    public bool JumpListRemoved { get; init; }

    /// <summary>文本接收的正文预览；null 表示普通文件条目（行为不变）。</summary>
    public string? PreviewText { get; init; }

    /// <summary>是否文本条目：不落盘、无路径，行内展示预览（对齐 macOS 历史的 previewText）。</summary>
    public bool IsText => PreviewText is not null;

    /// <summary>历史行主标题：文本条目用单行化预览，文件条目用文件名。</summary>
    public string DisplayTitle => IsText ? PreviewLine : FileName;

    // 预览压缩成单行并截断：历史行只负责辨认，不承载全文。
    private string PreviewLine => HistoryPreviewLine.Normalize(PreviewText!, 200);

    /// <summary>历史行的类型图标：文本条目固定文本消息形态，文件条目按路径识别。</summary>
    public AirLane.Utilities.FileTypeGlyphKind GlyphKind =>
        IsText ? AirLane.Utilities.FileTypeGlyphKind.TextMessage : AirLane.Utilities.FileTypeGlyphs.KindForPath(Path);

    // IHistoryEntry 的方向字段映射（接收=发送方别名/接收时刻）；同名成员
    // （Id/Path/Size/DisplayTitle/GlyphKind）由记录成员隐式实现。
    string IHistoryEntry.PeerOrSenderAlias => SenderAlias;

    string? IHistoryEntry.Preview => PreviewText;

    DateTimeOffset IHistoryEntry.Time => ReceivedAt;
}

/// <summary>历史文本预览的行内展示形态（预览压缩 + 定长截断）。</summary>
static class HistoryPreviewLine
{
    public static string Normalize(string text, int maxLength)
    {
        var singleLine = Whitespace.Replace(text.Trim(), " ");
        if (singleLine.Length <= maxLength)
            return singleLine;
        // 不在高代理项处截断（代理对切断会出乱码）。
        var cut = char.IsHighSurrogate(singleLine[maxLength - 1]) ? maxLength - 1 : maxLength;
        return singleLine[..cut];
    }

    private static readonly System.Text.RegularExpressions.Regex Whitespace =
        new("\\s+", System.Text.RegularExpressions.RegexOptions.Compiled);
}
