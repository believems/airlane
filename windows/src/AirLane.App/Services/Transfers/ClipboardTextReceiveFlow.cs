using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

/// <summary>
/// 设备间剪贴板文本接收写回编排（Allow 档后台接收与 ask 档 overlay 接受共用）：
/// 经 <see cref="Services.Automation.AutoClipboardSync"/> 写回剪贴板（带序列号
/// 抑制）＋剪贴板专用完成通知——对齐 macOS postClipboardTextReceived 单发口径
/// （标题=已收到来自来源的剪贴板、正文=折叠预览），归剪贴板同步分类且抑制
/// 通用 receive-complete。写回与通知以委托注入（测试 fake）：通知出口必传
/// （无兜底默认，漏注入=编译失败，杜绝未门控的真实通知出口被默认启用），
/// 写回出口可选（写回本身不受门控影响）。
/// </summary>
static class ClipboardTextReceiveFlow
{
    /// <summary>文本通知正文预览：折叠空白，取前 80 字符，超长补省略号（macOS clipboardPreviewText 口径，Web 剪贴板文本同源共用）。</summary>
    internal const int PreviewLimit = 80;

    /// <summary>写回并通知。</summary>
    public static async Task<bool> DeliverAsync(
        string text,
        string senderAlias,
        Func<IntlAccessor> getIntl,
        Action<string, string, string> notify,
        Func<string, Task>? writeBack = null)
    {
        var t = getIntl();
        var write = writeBack ?? Services.Automation.AutoClipboardSync.WriteBackReceivedTextAsync;

        try
        {
            await write(text).ConfigureAwait(false);
            notify(
                t.Message(new("App", "NotificationClipboardReceived"), ("device", senderAlias)),
                PreviewText(text),
                "clipboard-received");
            return true;
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Could not write a received clipboard text back to the clipboard", exception);
            return false;
        }
    }

    /// <summary>折叠空白后截断到 80 字符，超长补省略号。</summary>
    internal static string PreviewText(string text)
    {
        var collapsed = string.Join(
            " ",
            text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        return collapsed.Length <= PreviewLimit ? collapsed : collapsed[..PreviewLimit] + "…";
    }
}
