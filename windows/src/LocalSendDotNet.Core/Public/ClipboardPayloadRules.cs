namespace LocalSendDotNet;

/// <summary>
/// 剪贴板负载判定规则（纯函数，与 macOS ClipboardPayloadRules 同口径）：
/// 负载级三元组判定（文件名+MIME+大小），Web 上传接收短路与完成面分派
/// 共用，保证两端判据不漂移。
/// </summary>
public static class ClipboardPayloadRules
{
    /// <summary>剪贴板图片大小上限（64MB）：接收判定与发送侧预检共用，双端同值。</summary>
    public const long ClipboardImageByteLimit = 67108864;

    /// <summary>剪贴板文本大小上限（1MB）。</summary>
    private const long ClipboardTextByteLimit = 1_000_000;

    /// <summary>兼容 MIME 集：分号前、trim、lowercased 后比较（png/jpeg/gif/bmp 四类）。</summary>
    private static readonly string[] ImageMimeTypes = ["image/png", "image/jpeg", "image/gif", "image/bmp"];

    /// <summary>clipboard-image.* 形态扩展集（不含 jpeg）。</summary>
    private static readonly string[] ClipboardImageExtensions = ["png", "jpg", "bmp", "gif"];

    /// <summary>clipboard_ 前缀形态扩展集（官方 clipboard_&lt;日期&gt;_&lt;时间&gt; 的宽化兼容，不校验日期结构）。</summary>
    private static readonly string[] OfficialClipboardExtensions = ["png", "jpg", "jpeg", "gif", "bmp"];

    /// <summary>
    /// 剪贴板图片负载判定：大小（开下闭上）、MIME、文件名四形态全部满足才
    /// 命中。文件名与 MIME 判定大小写不敏感；文件名只对末段名做形态判定。
    /// </summary>
    public static bool IsClipboardImagePayload(string fileName, string mimeType, long byteSize) =>
        byteSize > 0
        && byteSize <= ClipboardImageByteLimit
        && IsImageMimeType(mimeType)
        && IsClipboardImageFileName(fileName);

    /// <summary>
    /// 剪贴板文本负载判定：text/plain、大小（开下闭上）、文件名两形态
    /// （clipboard.txt 或 10-13 位纯数字名 .txt）。
    /// </summary>
    public static bool IsClipboardTextPayload(string fileName, string mimeType, long byteSize) =>
        byteSize > 0
        && byteSize <= ClipboardTextByteLimit
        && IsTextPlainMimeType(mimeType)
        && IsClipboardTextFileName(fileName);

    /// <summary>负载级形态归并：命中图片或文本任一判据并给出形态。</summary>
    internal static bool TryMatch(string fileName, string mimeType, long byteSize, out bool isImage)
    {
        if (IsClipboardImagePayload(fileName, mimeType, byteSize))
        {
            isImage = true;
            return true;
        }

        if (IsClipboardTextPayload(fileName, mimeType, byteSize))
        {
            isImage = false;
            return true;
        }

        isImage = false;
        return false;
    }

    private static bool IsImageMimeType(string mimeType)
    {
        var normalized = mimeType.AsSpan();
        var separator = normalized.IndexOf(';');
        if (separator >= 0)
            normalized = normalized[..separator];
        normalized = normalized.Trim();
        foreach (var candidate in ImageMimeTypes)
        {
            if (normalized.Equals(candidate, StringComparison.OrdinalIgnoreCase))
                return true;
        }

        return false;
    }

    private static bool IsTextPlainMimeType(string mimeType)
    {
        var normalized = mimeType.AsSpan();
        var separator = normalized.IndexOf(';');
        if (separator >= 0)
            normalized = normalized[..separator];
        return normalized.Trim().Equals("text/plain", StringComparison.OrdinalIgnoreCase);
    }

    private static bool IsClipboardImageFileName(string rawFileName)
    {
        var name = LastComponent(rawFileName).ToLowerInvariant();

        // ① clipboard.png 整名（双端自动同步统一形态）。
        if (name == "clipboard.png")
            return true;

        // ② clipboard-image.<png|jpg|bmp|gif>（Windows 手动发送既有形态，不含 jpeg）。
        if (name.StartsWith("clipboard-image.", StringComparison.Ordinal))
        {
            var extension = name["clipboard-image.".Length..];
            return ClipboardImageExtensions.Contains(extension);
        }

        // ③ mac_clipboard_<非空纯数字>.png（macOS 旧版互通形态）。
        if (name.StartsWith("mac_clipboard_") && name.EndsWith(".png"))
        {
            var stem = name["mac_clipboard_".Length..^".png".Length];
            return stem.Length > 0 && stem.All(char.IsAsciiDigit);
        }

        // ④ clipboard_ 前缀 + png|jpg|jpeg|gif|bmp 扩展（官方宽化兼容形态）。
        if (name.StartsWith("clipboard_", StringComparison.Ordinal))
        {
            var extension = Path.GetExtension(name);
            return extension.Length > 1
                && OfficialClipboardExtensions.Contains(extension[1..]);
        }

        return false;
    }

    private static bool IsClipboardTextFileName(string rawFileName)
    {
        var name = LastComponent(rawFileName).ToLowerInvariant();
        if (name == "clipboard.txt")
            return true;
        if (!name.EndsWith(".txt"))
            return false;

        var stem = name[..^4];
        return stem.Length is >= 10 and <= 13 && stem.All(char.IsAsciiDigit);
    }

    private static string LastComponent(string fileName)
    {
        var name = fileName.AsSpan();
        var separator = name.LastIndexOfAny('\\', '/');
        if (separator >= 0)
            name = name[(separator + 1)..];
        return name.Trim().ToString();
    }
}
