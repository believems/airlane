using AirLane.Services.Transfers;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 批次失败首因呈现（OutgoingBatchOutcome.FirstError 的消费侧契约）：短码
/// （pin / pin-rejected / rate-limited / failed）本地化为标签（pin-rejected 用
/// 被拒文案与 pin 区分，被拒引导由调用方按短码追加），消息正文（执行异常、gate
/// 超时等组装时已本地化的文本）原样透传，null 不呈现。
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
            foreach (var code in new[] { "pin", "pin-rejected", "rate-limited", "failed" })
            {
                var text = TransferPresentation.BatchFirstFailureText(t, code);
                Assert.IsFalse(string.IsNullOrWhiteSpace(text), $"{locale}/{code} 必须解析出非空文本。");
                Assert.AreEqual(text, TransferPresentation.BatchFirstFailureText(t, code), $"{locale}/{code} 解析稳定。");
            }
        }
    }
}
