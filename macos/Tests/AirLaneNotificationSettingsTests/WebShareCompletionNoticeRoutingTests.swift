import AirLaneRuntimeCore
import Foundation
import Testing
@testable import AirLane

/// Web 来源文件完成通知的分流与模板回归（分歧③裁决落地：BOSS
/// 2026-12-13 拍板，Mac ask 档非剪贴板 Web 文件完成通知统一 WebShare
/// 分类，与 auto 短路路及 Windows 端对齐）：ask 档确认管线与
/// auto-accept 短路两路共用 WebShare 分类门控与 Web 模板正文——分流
/// 失守会让 Web 上传完成误落传输结果分类（Web 分类开关对该路径失
/// 效），模板失守会让两路正文不同构。语言偏好读写落在测试进程自身
/// 的 bundle 域（与真实 AirLane 域零接触），语言键逐套件存还原；串
/// 行执行防语言键并发互踩。
@Suite(.serialized)
final class WebShareCompletionNoticeRoutingTests {

    private let savedLanguageRawValue = UserDefaults.standard.string(
        forKey: AirLaneLocalization.preferenceKey
    )

    deinit {
        if let savedLanguageRawValue {
            UserDefaults.standard.set(
                savedLanguageRawValue,
                forKey: AirLaneLocalization.preferenceKey
            )
        } else {
            UserDefaults.standard.removeObject(forKey: AirLaneLocalization.preferenceKey)
        }
    }

    private func useLanguage(_ language: AirLaneLanguage) {
        AirLaneLocalization.setCurrentLanguage(language.rawValue)
    }

    // MARK: - 来源分流（ask 档确认管线的落点判定）

    @Test
    func webPeerAliasRoutesToWebShareCategory() {
        #expect(
            WebShareCompletionNotice.routing(senderAlias: WebShareServer.webPeerAlias) == .webShare,
            "Web 合成对端（alias 恒 webPeerAlias）的文件完成通知须走 Web 分享分类"
        )
    }

    @Test
    func deviceAliasesRouteToTransferResultCategory() {
        let deviceAliases = ["Pixel 8", "Xiang-Li-MBP", "", "web browser", "Web Browser"]
        for alias in deviceAliases {
            #expect(
                WebShareCompletionNotice.routing(senderAlias: alias) == .transferResult,
                "非 Web 合成对端的来源「\(alias)」须走传输结果分类（alias 判定须精确等值）"
            )
        }
    }

    // MARK: - 模板正文（两路同构：count/size 模板，零新增本地化键）

    @Test
    func chineseTemplateFillsCountAndSizeSlots() {
        useLanguage(.simplifiedChinese)
        #expect(
            WebShareCompletionNotice.titleText == "已从网页接收",
            "中文态标题须命中 Web 专属表值（与设备来源接收通知区隔）"
        )
        let body = WebShareCompletionNotice.bodyText(fileCount: 2, totalSize: 2_048)
        #expect(
            body.contains("网页上传 · 2 项"),
            "中文态正文须含多文件计数落位"
        )
        let expectedSize = ByteCountFormatter.string(fromByteCount: 2_048, countStyle: .file)
        #expect(
            body.contains(expectedSize),
            "中文态正文须含 size 落位（.file 口径字节串；size 槽空串替换时本断言失守）"
        )
        #expect(!body.contains("\\(count)"), "count 占位符须完成插值（残留即插值链失守）")
        #expect(!body.contains("\\(size)"), "size 占位符须完成插值（残留即插值链失守）")
    }

    @Test
    func englishTemplateDistinguishesPlurality() {
        useLanguage(.english)
        #expect(
            WebShareCompletionNotice.titleText == "Received from Web browser",
            "英文态标题须为键原文"
        )
        #expect(
            WebShareCompletionNotice.bodyText(fileCount: 1, totalSize: 2_048)
                .contains("Web browser upload · 1 item"),
            "英文单数计数须落位"
        )
        #expect(
            WebShareCompletionNotice.bodyText(fileCount: 2, totalSize: 2_048)
                .contains("2 items"),
            "英文复数计数须与单数区分（单复数不区分即模板恒真失守）"
        )
    }

    // MARK: - count/size 双槽独立插值（件6：两槽均落盘口径，模板不得混槽）

    @Test
    func countAndSizeSlotsInterpolateIndependently() {
        // count 槽与 size 槽各自独立消费输入（落盘项数/落盘字节和）：
        // 一槽变化不得串扰另一槽——混插或共享变量即双槽失守，落盘口
        // 径的 count/size 对称呈现（m3b 决策记录 #14）随之破坏。
        useLanguage(.simplifiedChinese)
        let bodyTwoItems = WebShareCompletionNotice.bodyText(fileCount: 2, totalSize: 2_048)
        let bodyThreeItems = WebShareCompletionNotice.bodyText(fileCount: 3, totalSize: 2_048)
        #expect(
            bodyTwoItems.contains("2 项") && bodyThreeItems.contains("3 项"),
            "count 槽须逐值落位（计数变化仅动 count 槽）"
        )
        let expectedSize = ByteCountFormatter.string(fromByteCount: 2_048, countStyle: .file)
        #expect(
            bodyTwoItems.contains(expectedSize) && bodyThreeItems.contains(expectedSize),
            "count 槽变化不得改变 size 槽落位（串扰即双槽失守）"
        )

        let bodyLargerBytes = WebShareCompletionNotice.bodyText(fileCount: 2, totalSize: 4_096)
        let expectedLargerSize = ByteCountFormatter.string(fromByteCount: 4_096, countStyle: .file)
        #expect(
            bodyLargerBytes.contains(expectedLargerSize) && bodyLargerBytes.contains("2 项"),
            "size 槽须逐值落位且不影响 count 槽（落盘字节和口径独立呈现）"
        )
    }
}
