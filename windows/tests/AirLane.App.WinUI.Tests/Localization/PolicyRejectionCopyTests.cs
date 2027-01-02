using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 策略拒收提示与处置动作钮文案契约（六语言）：ReceivingOffRejectionTitle /
/// ReceivingOffRejectionMessage / EnableReceivingAction / OpenSettingsAction
/// 四新键期望值以字面量内嵌钉死（参数化键代入 device=MacBook Pro 的完整形态）
/// ——缺键回退、文案误改、单语言误删均与期望字面量不等而精确报差；引号形态
/// 照合同 §8.2 原文（en/es 直引号、zh/ja/ko 弯引号、fr-FR guillemets « … »
/// 带空格）。「信任该设备」钮复用既有 TrustAction（TrustEntryCopyTests 已钉死，
/// 此处不重复）。
/// </summary>
[TestClass]
[TestCategory("Localization")]
public sealed class PolicyRejectionCopyTests
{
    private static readonly string[] Locales = ["en-US", "zh-CN", "ja-JP", "ko-KR", "fr-FR", "es-ES"];

    private static readonly Dictionary<string, Dictionary<string, string>> ExpectedCopy = new()
    {
        ["ReceivingOffRejectionTitle"] = new()
        {
            ["en-US"] = "Transfer blocked",
            ["zh-CN"] = "已拦截传输",
            ["ja-JP"] = "転送をブロックしました",
            ["ko-KR"] = "전송 차단됨",
            ["fr-FR"] = "Transfert bloqué",
            ["es-ES"] = "Transferencia bloqueada",
        },
        ["ReceivingOffRejectionMessage"] = new()
        {
            ["en-US"] = "\"MacBook Pro\" tried to send you files, but receiving is off on this device. Turn on receiving in Settings to accept transfers.",
            ["zh-CN"] = "“MacBook Pro”尝试向你发送文件，但本机已关闭接收。请在设置中开启接收后再试。",
            ["ja-JP"] = "“MacBook Pro”からファイルが送信されましたが、このデバイスは受信がオフです。設定で受信をオンにすると受け取れます。",
            ["ko-KR"] = "“MacBook Pro”에서 파일을 보내려 했지만 이 기기는 수신이 꺼져 있습니다. 설정에서 수신을 켜면 받을 수 있습니다.",
            ["fr-FR"] = "« MacBook Pro » a tenté de vous envoyer des fichiers, mais la réception est désactivée sur cet appareil. Activez-la dans les paramètres pour recevoir des transferts.",
            ["es-ES"] = "\"MacBook Pro\" intentó enviarte archivos, pero la recepción está desactivada en este dispositivo. Actívala en Configuración para recibir transferencias.",
        },
        ["EnableReceivingAction"] = new()
        {
            ["en-US"] = "Turn on receiving",
            ["zh-CN"] = "开启接收",
            ["ja-JP"] = "受信をオンにする",
            ["ko-KR"] = "수신 켜기",
            ["fr-FR"] = "Activer la réception",
            ["es-ES"] = "Activar la recepción",
        },
        ["OpenSettingsAction"] = new()
        {
            ["en-US"] = "Open settings",
            ["zh-CN"] = "打开设置",
            ["ja-JP"] = "設定を開く",
            ["ko-KR"] = "설정 열기",
            ["fr-FR"] = "Ouvrir les paramètres",
            ["es-ES"] = "Abrir configuración",
        },
    };

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void PolicyRejectionCopyMatchesContractPerLocale(string locale)
    {
        var intl = Access(locale);
        foreach (var (key, perLocale) in ExpectedCopy)
        {
            var actual = key == "ReceivingOffRejectionMessage"
                ? intl.Message(new("App", key), ("device", "MacBook Pro"))
                : intl.Message(new("App", key));
            Assert.AreEqual(perLocale[locale], actual, $"[{locale}] App/{key} 文案与期望字面量逐字一致。");
        }
    }

    private static IntlAccessor Access(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());
}
