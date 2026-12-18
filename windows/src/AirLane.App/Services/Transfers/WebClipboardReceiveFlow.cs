using System.Text;
using AirLane.Services.Platform;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

/// <summary>
/// Web 上传 auto-accept 剪贴板形态的接收完成面（镜像 macOS Web 剪贴板
/// 短路口径）：内存负载不落盘——图片归一 PNG 后经剪贴板网关写回（带序列
/// 号抑制），文本解码后写回；剪贴板专用通知与设备间剪贴板同步单发同源
/// （文本标题=已收到来自来源的剪贴板/正文=折叠预览，图片标题=剪贴板图片/
/// 正文=已接收来自来源的剪贴板图片），无文件动作钮。文本路径与设备间
/// 剪贴板文本共用 <see cref="ClipboardTextReceiveFlow"/>（同标题/预览口径，
/// 图片通知与 <see cref="ClipboardImageReceiveFlow"/> 同标题/正文口径），
/// 分类门控由调用方注入剪贴板同步分类出口。写回与通知以委托注入（测试
/// fake）：通知出口必传（无兜底默认，漏注入=编译失败），写回出口可选
/// （写回不受门控影响）。
/// </summary>
static class WebClipboardReceiveFlow
{
    public static async Task<bool> DeliverAsync(
        ClipboardDelivery delivery,
        string senderAlias,
        Func<IntlAccessor> getIntl,
        Action<string, string, string> notify,
        Func<byte[], Task<bool>>? writeImage = null,
        Func<string, Task>? writeText = null)
    {
        var t = getIntl();
        var write = writeImage ?? Services.Automation.AutoClipboardSync.WriteBackReceivedImageAsync;
        var show = notify;
        try
        {
            if (delivery.IsImage)
            {
                var png = WicImageCodec.TryNormalizeToPng(delivery.Payload);
                if (png is null || !await write(png).ConfigureAwait(false))
                {
                    ShowImageWriteFailed(t, show);
                    return false;
                }

                show(
                    t.Message(new("App", "ClipboardImage")),
                    t.Message(new("App", "NotificationClipboardImageReceived"), ("device", senderAlias)),
                    "clipboard-image-received");
                return true;
            }

            var text = Encoding.UTF8.GetString(delivery.Payload);
            return await ClipboardTextReceiveFlow.DeliverAsync(
                text,
                senderAlias,
                getIntl,
                show,
                writeText).ConfigureAwait(false);
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Could not deliver a web clipboard payload", exception);
            ShowImageWriteFailed(t, show);
            return false;
        }
    }

    private static void ShowImageWriteFailed(
        IntlAccessor t,
        Action<string, string, string> show) =>
        show(
            t.Message(new("App", "ClipboardImage")),
            t.Message(new("App", "ClipboardImageWriteFailed")),
            "clipboard-image-write-failed");
}
