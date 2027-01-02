using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 发送终态失败原因文案契约（六语言）：SendDeclined / SendDeclinedUntrusted /
/// SendDeclinedReceivingOff / TransferPeerBusy 四键期望值以字面量内嵌钉死
/// （{device} 代入 MacBook Pro 的完整形态）——缺键回退（键名串或 en-US 回退
/// 文案）、文案误改、单语言误删均与期望字面量不等而精确报差；引号形态逐键
/// 照抄来源（SendDeclined 族照合同 §8.1 原文：fr-FR guillemets « … » 带空格
/// ＋直撇号、zh-CN/ja-JP/ko-KR 弯引号、en-US 直引号、es-ES 逐键随原文（Untrusted/
/// Declined 弯引号、ReceivingOff 直引号）；TransferPeerBusy 为既有键照旧：
/// fr-FR 弯撇号与分号前空格）。
/// </summary>
[TestClass]
[TestCategory("Localization")]
public sealed class OutgoingFailureCopyTests
{
    private static readonly string[] Locales = ["en-US", "zh-CN", "ja-JP", "ko-KR", "fr-FR", "es-ES"];

    // 四键六语期望字面量：SendDeclined 族带 {device}（已代入 device=MacBook Pro）；
    // 引号细节随语言保真（fr-FR guillemets « … » 带空格与直撇号、zh-CN/ja/ko 弯引号）。
    private static readonly Dictionary<string, Dictionary<string, string>> ExpectedCopy = new()
    {
        ["SendDeclined"] = new()
        {
            ["en-US"] = "\"MacBook Pro\" declined the transfer.",
            ["zh-CN"] = "对方设备“MacBook Pro”拒绝了本次传输。",
            ["ja-JP"] = "“MacBook Pro”が転送を拒否しました。",
            ["ko-KR"] = "“MacBook Pro”에서 전송을 거부했습니다.",
            ["fr-FR"] = "« MacBook Pro » a refusé le transfert.",
            ["es-ES"] = "“MacBook Pro” rechazó la transferencia.",
        },
        ["SendDeclinedUntrusted"] = new()
        {
            ["en-US"] = "\"MacBook Pro\" only accepts transfers from trusted devices. Ask its owner to add this device to the trusted list, then send again.",
            ["zh-CN"] = "对方设备“MacBook Pro”仅接受受信任设备的传输，请先在对方设备上把本机加入信任列表后再发送。",
            ["ja-JP"] = "“MacBook Pro”は信頼済みデバイスからの転送のみ受け付けます。相手のデバイスでこの端末を信頼済みリストに追加してから、もう一度送信してください。",
            ["ko-KR"] = "“MacBook Pro”은(는) 신뢰할 수 있는 기기의 전송만 허용합니다. 상대 기기에서 이 기기를 신뢰 목록에 추가한 후 다시 보내세요.",
            ["fr-FR"] = "« MacBook Pro » n'accepte les transferts que des appareils de confiance. Demandez à son propriétaire d'ajouter cet appareil à la liste de confiance, puis réessayez.",
            ["es-ES"] = "“MacBook Pro” solo acepta transferencias de dispositivos de confianza. Pide a su propietario que añada este dispositivo a la lista de confianza y vuelve a enviar.",
        },
        ["SendDeclinedReceivingOff"] = new()
        {
            ["en-US"] = "Receiving is turned off on \"MacBook Pro\". Ask its owner to turn on receiving, then send again.",
            ["zh-CN"] = "对方设备“MacBook Pro”已关闭接收，请对方开启接收后再发送。",
            ["ja-JP"] = "“MacBook Pro”は受信がオフになっています。相手に受信をオンにしてもらってから、もう一度送信してください。",
            ["ko-KR"] = "“MacBook Pro”에서 수신이 꺼져 있습니다. 상대에게 수신을 켜 달라고 요청한 후 다시 보내세요.",
            ["fr-FR"] = "La réception est désactivée sur « MacBook Pro ». Demandez à son propriétaire de l'activer, puis réessayez.",
            ["es-ES"] = "La recepción está desactivada en \"MacBook Pro\". Pide a su propietario que la active y vuelve a enviar.",
        },
        ["TransferPeerBusy"] = new()
        {
            ["en-US"] = "The other device is busy; try again later",
            ["zh-CN"] = "对方正忙，请稍后重试",
            ["ja-JP"] = "相手のデバイスは使用中です。しばらくしてから再試行してください",
            ["ko-KR"] = "상대 기기가 사용 중입니다. 나중에 다시 시도하세요",
            ["fr-FR"] = "L’appareil distant est occupé ; réessayez plus tard",
            ["es-ES"] = "El otro dispositivo está ocupado; inténtalo más tarde",
        },
    };

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void OutgoingFailureCopyMatchesContractPerLocale(string locale)
    {
        var intl = Access(locale);
        foreach (var (key, perLocale) in ExpectedCopy)
        {
            Assert.AreEqual(perLocale[locale], intl.Message(new("App", key), ("device", "MacBook Pro")),
                $"[{locale}] App/{key} 文案与期望字面量逐字一致。");
        }
    }

    private static IntlAccessor Access(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());
}
