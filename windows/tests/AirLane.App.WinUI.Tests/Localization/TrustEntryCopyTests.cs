using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 信任入口批 resw 文案契约（六语言）：五键（取消信任动作、确认标题与
/// 参数化正文、拒收标题与参数化正文）期望值以字面量内嵌钉死——缺键回退
/// （键名串或 en-US 回退文案）、文案误改、单语言误删均与期望字面量不等
/// 而精确报差；参数化两键的期望串为 {device} 代入设备名后的完整形态。
/// TrustAction 与 TrustDevicePrompt（确认窗勾选文案）同义双源——跨键
/// 文案一致性由双源一致断言守护。
/// </summary>
[TestClass]
[TestCategory("Localization")]
public sealed class TrustEntryCopyTests
{
    private static readonly string[] Locales = ["en-US", "zh-CN", "ja-JP", "ko-KR", "fr-FR", "es-ES"];

    // 五键六语期望字面量：引号细节随语言保真（fr-FR « … » 带空格、
    // es-ES «…» 无空格、zh-CN 弯引号、ja-JP 直角引号、en-US/ko-KR 直
    // 引号，ko-KR 이(가) 助词形态原样）；参数化两键已代入 device=MacBook Pro。
    private static readonly Dictionary<string, Dictionary<string, string>> ExpectedCopy = new()
    {
        ["RemoveTrustAction"] = new()
        {
            ["en-US"] = "Remove trust",
            ["zh-CN"] = "取消信任",
            ["ja-JP"] = "信頼を解除",
            ["ko-KR"] = "신뢰 제거",
            ["fr-FR"] = "Retirer la confiance",
            ["es-ES"] = "Quitar la confianza",
        },
        ["RemoveTrustConfirmTitle"] = new()
        {
            ["en-US"] = "Remove device trust",
            ["zh-CN"] = "取消信任设备",
            ["ja-JP"] = "デバイスの信頼を解除",
            ["ko-KR"] = "기기 신뢰 제거",
            ["fr-FR"] = "Retirer la confiance",
            ["es-ES"] = "Quitar la confianza",
        },
        ["RemoveTrustConfirmBody"] = new()
        {
            ["en-US"] = "After removing trust for \"MacBook Pro\", it will no longer be trusted automatically. Its remembered PIN will be kept and can be managed in Settings under \"Devices with remembered PIN\".",
            ["zh-CN"] = "取消信任“MacBook Pro”后，该设备将不再被自动信任。其 PIN 记忆将保留，可在设置的「已记住 PIN 的设备」中管理。",
            ["ja-JP"] = "「MacBook Pro」の信頼を解除すると、このデバイスは自動的に信頼されなくなります。記憶された PIN は保持され、設定の「PIN を記憶したデバイス」で管理できます。",
            ["ko-KR"] = "\"MacBook Pro\" 신뢰를 제거하면 이 기기는 더 이상 자동으로 신뢰되지 않습니다. 저장된 PIN은 유지되며 설정의 \"PIN이 저장된 기기\"에서 관리할 수 있습니다.",
            ["fr-FR"] = "Après le retrait de la confiance pour « MacBook Pro », il ne sera plus approuvé automatiquement. Son PIN mémorisé sera conservé et pourra être géré dans les paramètres sous « Appareils avec un PIN mémorisé ».",
            ["es-ES"] = "Al quitar la confianza de «MacBook Pro», dejará de considerarse de confianza automáticamente. Su PIN recordado se conservará y podrá gestionarse en la configuración, en «Dispositivos con PIN recordado».",
        },
        ["TrustedOnlyRejectionTitle"] = new()
        {
            ["en-US"] = "Transfer declined",
            ["zh-CN"] = "传输已拒收",
            ["ja-JP"] = "転送を拒否しました",
            ["ko-KR"] = "전송 거부됨",
            ["fr-FR"] = "Transfert refusé",
            ["es-ES"] = "Transferencia rechazada",
        },
        ["TrustedOnlyRejectionMessage"] = new()
        {
            ["en-US"] = "\"MacBook Pro\" is not in the trusted devices list; the transfer was declined. Add it as trusted from its device details page.",
            ["zh-CN"] = "“MacBook Pro”不在信任列表，已拒绝该传输。可在其设备详情页将其加入信任。",
            ["ja-JP"] = "「MacBook Pro」は信頼済みデバイス一覧にないため、この転送を拒否しました。デバイスの詳細ページから信頼に追加できます。",
            ["ko-KR"] = "\"MacBook Pro\"이(가) 신뢰 목록에 없어 이 전송을 거부했습니다. 기기 세부 정보 페이지에서 신뢰로 추가할 수 있습니다.",
            ["fr-FR"] = "« MacBook Pro » ne figure pas dans la liste des appareils approuvés ; le transfert a été refusé. Ajoutez-le aux appareils approuvés depuis sa page de détails.",
            ["es-ES"] = "«MacBook Pro» no está en la lista de dispositivos de confianza; la transferencia fue rechazada. Añádelo como confiable desde su página de detalles.",
        },
    };

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void TrustActionMatchesTheTrustDevicePromptCopy(string locale)
    {
        var intl = Access(locale);
        var action = intl.Message(new("App", "TrustAction"));
        var prompt = intl.Message(new("App", "TrustDevicePrompt"));
        Assert.IsFalse(string.IsNullOrWhiteSpace(action), $"[{locale}] 信任动作键齐备。");
        Assert.AreEqual(prompt, action, $"[{locale}] 与确认窗勾选文案保持同义双源。");
    }

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void RemoveTrustAndRejectionCopyMatchesContractPerLocale(string locale)
    {
        var intl = Access(locale);
        foreach (var (key, perLocale) in ExpectedCopy)
        {
            var actual = key is "RemoveTrustConfirmBody" or "TrustedOnlyRejectionMessage"
                ? intl.Message(new("App", key), ("device", "MacBook Pro"))
                : intl.Message(new("App", key));
            Assert.AreEqual(perLocale[locale], actual, $"[{locale}] App/{key} 文案与期望字面量逐字一致。");
        }
    }

    private static IntlAccessor Access(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());
}
