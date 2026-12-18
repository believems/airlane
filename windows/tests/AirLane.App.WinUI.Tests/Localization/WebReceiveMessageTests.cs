using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

[TestClass]
[TestCategory("Localization")]
public sealed class WebReceiveMessageTests
{
    // Web 上传完成通知（auto-accept 直收与确认管线统一口径）六语键与
    // 复数格式一起过 IntlAccessor：防键漏译和 ICU 语法回归（「网页上传 ·
    // N 项 · 大小」Mac 模板，保存位置经通知动作呈现、正文不携带路径）。
    [TestMethod]
    [DataRow("en-US", 1, 1536L, "Web browser upload · 1 item · 1.5 KB")]
    [DataRow("en-US", 2, 3072L, "Web browser upload · 2 items · 3 KB")]
    [DataRow("zh-CN", 1, 1536L, "网页上传 · 1 项 · 1.5 KB")]
    [DataRow("zh-CN", 2, 3072L, "网页上传 · 2 项 · 3 KB")]
    [DataRow("ja-JP", 1, 1536L, "Web ブラウザからのアップロード · 1 件 · 1.5 KB")]
    [DataRow("ja-JP", 2, 3072L, "Web ブラウザからのアップロード · 2 件 · 3 KB")]
    [DataRow("ko-KR", 1, 1536L, "웹 브라우저 업로드 · 1개 · 1.5 KB")]
    [DataRow("ko-KR", 2, 3072L, "웹 브라우저 업로드 · 2개 · 3 KB")]
    [DataRow("fr-FR", 1, 1536L, "Téléversement depuis le navigateur Web · 1 élément · 1.5 KB")]
    [DataRow("fr-FR", 2, 3072L, "Téléversement depuis le navigateur Web · 2 éléments · 3 KB")]
    [DataRow("es-ES", 1, 1536L, "Subida desde el navegador web · 1 elemento · 1.5 KB")]
    [DataRow("es-ES", 2, 3072L, "Subida desde el navegador web · 2 elementos · 3 KB")]
    public void WebReceiveCompletionMessagesFormatAcrossShippedLocales(
        string locale, int count, long totalBytes, string expectedBody)
    {
        var intl = new IntlAccessor(locale, global::AirLane.AppShell.Resources, new MessageCache());
        Assert.AreEqual(
            locale switch
            {
                "zh-CN" => "已从网页接收",
                "ja-JP" => "Web ブラウザから受信",
                "ko-KR" => "웹 브라우저에서 받음",
                "fr-FR" => "Reçu du navigateur Web",
                "es-ES" => "Recibido del navegador web",
                _ => "Received from Web browser",
            },
            intl.Message(new("App", "WebReceiveCompleteTitle")));
        Assert.AreEqual(
            expectedBody,
            Services.Transfers.IncomingTransferCoordinator.WebReceiveMessage(intl, count, totalBytes));
    }

    // 完成通知三参按来源分派：Web 上传（确认管线与 auto-accept 直收共用）
    // 走 Web 专属标题/kind，其余走标准接收完成口径。
    [TestMethod]
    public void CompletionNotificationDispatchesTitleAndKindBySenderOrigin()
    {
        var intl = new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache());
        var web = Services.Transfers.IncomingTransferCoordinator.CompletedNotification(
            intl, fromWeb: true, "Web browser", 2, 3072L);
        Assert.AreEqual(intl.Message(new("App", "WebReceiveCompleteTitle")), web.Title);
        Assert.AreEqual("Web browser upload · 2 items · 3 KB", web.Body);
        Assert.AreEqual("web-receive-complete", web.Kind);
        var standard = Services.Transfers.IncomingTransferCoordinator.CompletedNotification(
            intl, fromWeb: false, "Mac", 2, 3072L);
        Assert.AreEqual(intl.Message(new("App", "NotificationReceiveCompleteTitle")), standard.Title);
        Assert.AreEqual("receive-complete", standard.Kind);
    }

}
