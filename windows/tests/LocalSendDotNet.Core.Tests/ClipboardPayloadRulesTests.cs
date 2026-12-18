namespace LocalSendDotNet.Core.Tests;

/// <summary>
/// 剪贴板负载判定规则边界（与 macOS ClipboardPayloadRules 同口径）：图片
/// 四形态+MIME+大小、文本两形态+text/plain+大小，大小写与路径分量不敏感面。
/// </summary>
[TestClass]
public sealed class ClipboardPayloadRulesTests
{
    [TestMethod]
    [DataRow("clipboard.png", "image/png", 1L, true)]
    [DataRow("clipboard.PNG", "Image/PNG", 1L, true)]
    [DataRow("folder/clipboard.png", "image/png", 1L, true)]
    [DataRow("clipboard-image.jpg", "image/jpeg", 1L, true)]
    [DataRow("clipboard-image.bmp", "image/bmp", 1L, true)]
    [DataRow("clipboard-image.gif", "image/gif", 1L, true)]
    [DataRow("clipboard-image.jpeg", "image/jpeg", 1L, false)]
    [DataRow("mac_clipboard_12345.png", "image/png", 1L, true)]
    [DataRow("mac_clipboard_123.png", "image/png", 1L, true)]
    [DataRow("mac_clipboard_.png", "image/png", 1L, false)]
    [DataRow("mac_clipboard_abc.png", "image/png", 1L, false)]
    [DataRow("clipboard_2023_1010.png", "image/png", 1L, true)]
    [DataRow("clipboard_2023_1010.jpeg", "image/jpeg", 1L, true)]
    [DataRow("clipboard_2023.wav", "audio/wav", 1L, false)]
    [DataRow("clipboard.png", "text/plain", 1L, false)]
    [DataRow("clipboard.png", "image/png; charset=binary", 1L, true)]
    [DataRow("clipboard.png", "image/png", 0L, false)]
    [DataRow("clipboard.png", "image/png", 67108864L, true)]
    [DataRow("clipboard.png", "image/png", 67108865L, false)]
    [DataRow("photo.png", "image/png", 1L, false)]
    public void ImagePayloadJudgmentMatchesTheMacRuleSet(string fileName, string mimeType, long size, bool expected) =>
        Assert.AreEqual(expected, ClipboardPayloadRules.IsClipboardImagePayload(fileName, mimeType, size), $"{fileName} {mimeType} {size}");

    [TestMethod]
    [DataRow("clipboard.txt", "text/plain", 1L, true)]
    [DataRow("clipboard.TXT", "Text/Plain", 1L, true)]
    [DataRow("folder\\clipboard.txt", "text/plain", 1L, true)]
    [DataRow("1234567890.txt", "text/plain", 1L, true)]
    [DataRow("1234567890123.txt", "text/plain", 1L, true)]
    [DataRow("123456789.txt", "text/plain", 1L, false)]
    [DataRow("12345678901234.txt", "text/plain", 1L, false)]
    [DataRow("1234567890a.txt", "text/plain", 1L, false)]
    [DataRow("clipboard.txt", "image/png", 1L, false)]
    [DataRow("clipboard.txt", "text/plain; charset=utf-8", 1L, true)]
    [DataRow("clipboard.txt", "text/plain", 0L, false)]
    [DataRow("clipboard.txt", "text/plain", 1_000_000L, true)]
    [DataRow("clipboard.txt", "text/plain", 1_000_001L, false)]
    [DataRow("notes.txt", "text/plain", 1L, false)]
    public void TextPayloadJudgmentMatchesTheMacRuleSet(string fileName, string mimeType, long size, bool expected) =>
        Assert.AreEqual(expected, ClipboardPayloadRules.IsClipboardTextPayload(fileName, mimeType, size), $"{fileName} {mimeType} {size}");
}
