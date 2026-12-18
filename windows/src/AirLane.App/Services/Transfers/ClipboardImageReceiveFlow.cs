using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

/// <summary>
/// 剪贴板图片接收写回编排（Allow 档后台接收与 ask 档 overlay 接受共用）：
/// 读落盘文件 → 非 PNG 负载通用解码归一（gif/bmp 勿把原字节写进 PNG 槽位）
/// → 经 <see cref="Services.Automation.AutoClipboardSyncGateway"/> 写回剪贴板
/// （带序列号抑制）→ 图片专用完成通知；写回失败通知 ClipboardImageWriteFailed。
/// 写回与通知以委托注入（测试 fake）：通知出口必传（无兜底默认，漏注入=编译
/// 失败，杜绝未门控的真实通知出口被默认启用），写回出口可选（写回本身不受
/// 门控影响）。
/// </summary>
static class ClipboardImageReceiveFlow
{
    /// <summary>写回并通知；返回是否写板成功。</summary>
    public static async Task<bool> WriteBackAsync(
        string? savedPath,
        string senderAlias,
        Func<IntlAccessor> getIntl,
        Action<string, string, string> notify,
        Func<byte[], Task<bool>>? writeBack = null)
    {
        var t = getIntl();
        var write = writeBack ?? Services.Automation.AutoClipboardSync.WriteBackReceivedImageAsync;
        var show = notify;

        try
        {
            if (savedPath is null || !File.Exists(savedPath))
            {
                ShowWriteFailed(t, show);
                return false;
            }

            var payload = await File.ReadAllBytesAsync(savedPath).ConfigureAwait(false);
            var png = Services.Platform.WicImageCodec.TryNormalizeToPng(payload);
            if (png is null)
            {
                ShowWriteFailed(t, show);
                return false;
            }

            if (!await write(png).ConfigureAwait(false))
            {
                ShowWriteFailed(t, show);
                return false;
            }

            show(
                t.Message(new("App", "ClipboardImage")),
                t.Message(new("App", "NotificationClipboardImageReceived"), ("device", senderAlias)),
                "clipboard-image-received");
            return true;
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Could not write a received clipboard image back to the clipboard", exception);
            ShowWriteFailed(t, show);
            return false;
        }
    }

    private static void ShowWriteFailed(
        IntlAccessor t,
        Action<string, string, string> show) =>
        show(
            t.Message(new("App", "ClipboardImage")),
            t.Message(new("App", "ClipboardImageWriteFailed")),
            "clipboard-image-write-failed");
}
