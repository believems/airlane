using AirLane.Models;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 批次失败首因/明细行与发送终态呈现（消费侧契约）：短码（pin / pin-rejected /
/// rate-limited / peer-busy / declined 族（-untrusted / -receiving-off）/
/// cancelled / failed）本地化为标签——declined 族三键带 {device} 占位（对端
/// 别名代入）；消息正文（执行异常、gate 超时等组装时已本地化的文本）原样
/// 透传，null 不呈现。被拒终态按原因三文案区分（未指明走通用拒绝），失败态
/// 三字段口径（deviceAlias / 0 / requestedBytes）与 IsError 不变。
/// </summary>
[TestClass]
public sealed class TransferPresentationTests
{
    private static IntlAccessor Intl(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());

    [TestMethod]
    public void BatchFirstFailureTextMapsShortCodesToLocalLabelsAndPassesMessagesThrough()
    {
        var t = Intl("zh-CN");

        Assert.IsNull(TransferPresentation.BatchFirstFailureText(t, null), "全成批次无失败首因。");
        Assert.AreEqual("目标要求 PIN", TransferPresentation.BatchFirstFailureText(t, "pin"), "pin 短码本地化。");
        Assert.AreEqual("部分设备因 PIN 保护拒绝接收", TransferPresentation.BatchFirstFailureText(t, "pin-rejected"),
            "pin-rejected 短码用被拒文案（区别于 pin 的要求文案；引导文案由调用方追加）。");
        Assert.AreEqual("请求过于频繁，请稍后重试", TransferPresentation.BatchFirstFailureText(t, "rate-limited"), "限流短码本地化。");
        Assert.AreEqual("对方正忙，请稍后重试", TransferPresentation.BatchFirstFailureText(t, "peer-busy"),
            "对端正忙短码用专用文案。");
        Assert.AreEqual("对方设备“客厅 Mac”拒绝了本次传输。",
            TransferPresentation.BatchFirstFailureText(t, "declined", "客厅 Mac"),
            "对端拒绝短码用通用拒绝文案（{device} 代入）。");
        Assert.AreEqual("对方设备“客厅 Mac”仅接受受信任设备的传输，请先在对方设备上把本机加入信任列表后再发送。",
            TransferPresentation.BatchFirstFailureText(t, "declined-untrusted", "客厅 Mac"),
            "未受信任短码用引导先被信任文案。");
        Assert.AreEqual("对方设备“客厅 Mac”已关闭接收，请对方开启接收后再发送。",
            TransferPresentation.BatchFirstFailureText(t, "declined-receiving-off", "客厅 Mac"),
            "对方关接收短码用引导开启文案。");
        Assert.AreEqual("传输已取消", TransferPresentation.BatchFirstFailureText(t, "cancelled"), "取消短码本地化。");
        Assert.AreEqual("传输失败", TransferPresentation.BatchFirstFailureText(t, "failed"), "兜底短码本地化。");
        Assert.AreEqual("等待输入 PIN 超时",
            TransferPresentation.BatchFirstFailureText(t, "等待输入 PIN 超时"),
            "消息正文（组装时已本地化）原样透传。");
    }

    [TestMethod]
    public void BatchFirstFailureTextResolvesShortCodesInEverySupportedLocale()
    {
        foreach (var locale in new[] { "en-US", "es-ES", "fr-FR", "ja-JP", "ko-KR", "zh-CN" })
        {
            var t = Intl(locale);
            foreach (var code in new[]
                     {
                         "pin", "pin-rejected", "rate-limited", "peer-busy",
                         "declined", "declined-untrusted", "declined-receiving-off",
                         "cancelled", "failed",
                     })
            {
                var text = TransferPresentation.BatchFirstFailureText(t, code, "Mac");
                Assert.IsFalse(string.IsNullOrWhiteSpace(text), $"{locale}/{code} 必须解析出非空文本。");
                Assert.AreEqual(text, TransferPresentation.BatchFirstFailureText(t, code, "Mac"), $"{locale}/{code} 解析稳定。");
            }
        }
    }

    [TestMethod]
    public void DeclineShortCodeMapsEveryReasonToItsSingleSourceCode()
    {
        Assert.AreEqual("declined", TransferPresentation.DeclineShortCode(TransferDeclineReason.Unspecified));
        Assert.AreEqual("declined-untrusted", TransferPresentation.DeclineShortCode(TransferDeclineReason.Untrusted));
        Assert.AreEqual("declined-receiving-off", TransferPresentation.DeclineShortCode(TransferDeclineReason.ReceivingOff));
    }

    /// <summary>
    /// 发送终态文案按原因区分（ResultState 消费侧契约）：被拒三原因各用引导
    /// 文案（未指明＝通用拒绝）、对端正忙 / 要求 PIN 各用专用文案（非通用失败
    /// 文案），失败态三字段口径（deviceAlias / 0 / requestedBytes）与 IsError
    /// 不变。
    /// </summary>
    [TestMethod]
    public void ResultStateDistinguishesDeclineReasonsPeerBusyAndPinRequiredFailureTexts()
    {
        var t = Intl("zh-CN");

        var declined = TransferPresentation.ResultState(
            t, new OutgoingTransferResult.Declined(Guid.NewGuid(), TransferDeclineReason.Unspecified), "客厅 Mac", 42);
        Assert.AreEqual(TransferState.Failed, declined.State, "被拒终态是失败态。");
        Assert.IsTrue(declined.IsError, "被拒终态按错误呈现。");
        Assert.AreEqual("对方设备“客厅 Mac”拒绝了本次传输。", declined.Message, "未指明原因用通用拒绝文案。");
        Assert.AreEqual(("客厅 Mac", 0L, 42L),
            (declined.DeviceName, declined.BytesTransferred, declined.TotalBytes),
            "被拒终态字段口径不变。");

        var untrusted = TransferPresentation.ResultState(
            t, new OutgoingTransferResult.Declined(Guid.NewGuid(), TransferDeclineReason.Untrusted), "客厅 Mac", 42);
        Assert.AreEqual("对方设备“客厅 Mac”仅接受受信任设备的传输，请先在对方设备上把本机加入信任列表后再发送。",
            untrusted.Message, "未受信任原因用引导先被信任文案。");

        var receivingOff = TransferPresentation.ResultState(
            t, new OutgoingTransferResult.Declined(Guid.NewGuid(), TransferDeclineReason.ReceivingOff), "客厅 Mac", 42);
        Assert.AreEqual("对方设备“客厅 Mac”已关闭接收，请对方开启接收后再发送。",
            receivingOff.Message, "对方关接收原因用引导开启文案。");

        var busy = TransferPresentation.ResultState(
            t, new OutgoingTransferResult.PeerBusy(Guid.NewGuid()), "客厅 Mac", 42);
        Assert.AreEqual(TransferState.Failed, busy.State, "对端正忙终态是失败态。");
        Assert.IsTrue(busy.IsError, "对端正忙终态按错误呈现。");
        Assert.AreEqual("对方正忙，请稍后重试", busy.Message, "对端正忙终态用专用文案。");
        Assert.AreEqual(("客厅 Mac", 0L, 42L),
            (busy.DeviceName, busy.BytesTransferred, busy.TotalBytes),
            "对端正忙终态字段口径不变。");

        var pin = TransferPresentation.ResultState(
            t, new OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: false), "客厅 Mac", 42);
        Assert.AreEqual(TransferState.Failed, pin.State, "要求 PIN 终态是失败态。");
        Assert.IsTrue(pin.IsError, "要求 PIN 终态按错误呈现。");
        Assert.AreEqual("接收设备要求输入 PIN", pin.Message, "要求 PIN 终态用 PIN 要求文案。");
        Assert.AreEqual(("客厅 Mac", 0L, 42L),
            (pin.DeviceName, pin.BytesTransferred, pin.TotalBytes),
            "要求 PIN 终态字段口径不变。");

        var failed = TransferPresentation.ResultState(
            t,
            new OutgoingTransferResult.Failed(
                Guid.NewGuid(), [], new TransferFailureInfo("failed", "网络中断", null)),
            "客厅 Mac", 42);
        Assert.AreEqual("网络中断", failed.Message, "通用失败终态维持消息正文直出。");
    }
}
