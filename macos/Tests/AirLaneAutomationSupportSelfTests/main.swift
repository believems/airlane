import AirLaneAutomationSupport
import AppKit
import Foundation

enum AutomationTestFailure: Error {
    case assertion(String)
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw AutomationTestFailure.assertion(message) }
}

@main
struct AirLaneAutomationSupportSelfTests {
    static func main() throws {
        try expect(ScreenshotNameClassifier.isLikelyScreenshotFilename("Screenshot 2026-07-15.png"), "English screenshot names should match")
        try expect(ScreenshotNameClassifier.isLikelyScreenshotFilename("屏幕快照 2026-07-15.png"), "Chinese screenshot names should match")
        try expect(ScreenshotNameClassifier.isLikelyScreenshotFilename("CleanShot 2026-07-15.png"), "CleanShot names should match")
        try expect(!ScreenshotNameClassifier.isLikelyScreenshotFilename("holiday-photo.png"), "Ordinary images must not match")

        let start = Date(timeIntervalSince1970: 100)
        var gate = RecentDeliveryGate(duplicateWindow: 2, capacity: 3)
        try expect(gate.shouldDeliver("text:a", now: start), "First delivery should pass")
        try expect(!gate.shouldDeliver("text:a", now: start.addingTimeInterval(1)), "Duplicate delivery should be suppressed")
        try expect(gate.shouldDeliver("text:a", now: start.addingTimeInterval(3)), "Expired duplicate should pass")
        _ = gate.shouldDeliver("text:b", now: start.addingTimeInterval(3))
        _ = gate.shouldDeliver("text:c", now: start.addingTimeInterval(3))
        _ = gate.shouldDeliver("text:d", now: start.addingTimeInterval(3))
        try expect(gate.entryCount == 3, "Delivery deduplication cache should remain bounded")

        try testScreenshotSyncNameFilterGlobMatrix()

        try testPasteboardImageWriteRoundTrip()
        print("AirLaneAutomationSupportSelfTests passed")
    }

    /// 截图同步排除规则的 glob 模式样例表（设计稿 §2.4 钉死集）：
    /// 整名匹配（含扩展名）、`*` 任意序列、`?` 恰一字符、大小写不敏
    /// 感、零模式全放行、多模式取首个命中。
    private static func testScreenshotSyncNameFilterGlobMatrix() throws {
        // 前缀类：macOS 默认英文截图名。
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "Screenshot*", filename: "Screenshot 2026-12-19 at 10.00.00.png"),
            "macOS default screenshot name should match the Screenshot* prefix pattern"
        )
        // 前缀类：中文默认截图名。
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "屏幕快照*", filename: "屏幕快照 2026-12-19 上午10.00.00.png"),
            "Chinese default screenshot name should match the 屏幕快照* prefix pattern"
        )
        // 品牌类（包含匹配）。
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "*CleanShot*", filename: "CleanShot 2026-12-19.png"),
            "CleanShot export name should match the *CleanShot* brand pattern"
        )
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "*Snipaste*", filename: "Snipaste-2026-12-19-10-00-00.png"),
            "Snipaste export name should match the *Snipaste* brand pattern"
        )
        // 全排除＝事实关停。
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "*", filename: "Screenshot 2026-12-19.png"),
            "the lone * pattern should exclude every filename"
        )
        // 单字符通配示例：`?` 各消耗恰一个字符。
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "Scr??nshot*", filename: "Screenshot 2026-12-19.png"),
            "Scr??nshot* should match via single-character wildcards"
        )
        // 中文包含类。
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "*私人文档*", filename: "2026-12-19 私人文档 v2.png"),
            "the Chinese containment pattern should match anywhere in the filename"
        )
        // 大小写不敏感：小写品牌模式命中混合大小写导出名。
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "*cleanshot*", filename: "CleanShot 2026-12-19.png"),
            "matching is case-insensitive so lowercase brand patterns still hit"
        )
        // 整名语义：模式不含扩展名亦可命中（`*` 吞掉日期与扩展名）。
        try expect(
            ScreenshotSyncNameFilter.matches(pattern: "Screenshot 2026-12-19*", filename: "Screenshot 2026-12-19 at 10.00.00.png"),
            "patterns match the full filename including the extension"
        )

        // 不命中样例。
        try expect(
            !ScreenshotSyncNameFilter.matches(pattern: "Screenshot*", filename: "holiday-photo.png"),
            "ordinary image names must not match the screenshot prefix pattern"
        )
        try expect(
            !ScreenshotSyncNameFilter.matches(pattern: "*CleanShot*", filename: "holiday-photo.png"),
            "ordinary image names must not match brand patterns"
        )
        try expect(
            !ScreenshotSyncNameFilter.matches(pattern: "Scr??nshot*", filename: "Scrnshot 1.png"),
            "each ? must consume exactly one character"
        )
        try expect(
            !ScreenshotSyncNameFilter.matches(pattern: "*.jpg", filename: "Screenshot 1.png"),
            "extension participates in the full-name match"
        )
        try expect(
            !ScreenshotSyncNameFilter.matches(pattern: "屏幕快照*", filename: "IMG_4096.png"),
            "camera import names must not match the Chinese screenshot pattern"
        )

        // 零模式＝全放行（默认维持全发）。
        try expect(
            ScreenshotSyncNameFilter.firstExcludedPattern(in: "Screenshot 1.png", patterns: []) == nil,
            "an empty pattern list must exclude nothing"
        )
        // 多模式取列表中首个命中（供跳过活动展示命中的规则）。
        try expect(
            ScreenshotSyncNameFilter.firstExcludedPattern(in: "CleanShot 1.png", patterns: ["Screenshot*", "*CleanShot*"]) == "*CleanShot*",
            "the first matching pattern in list order wins"
        )
        try expect(
            ScreenshotSyncNameFilter.firstExcludedPattern(in: "Screenshot 1.png", patterns: ["Screenshot*", "*CleanShot*"]) == "Screenshot*",
            "the first matching pattern in list order wins (prefix case)"
        )
    }

    /// 图片写回回环原语 case（「仅本机自测」）：环境变量
    /// `AIRLANE_SELFTEST_PASTEBOARD=1` 门控，未设置时打印跳过原因并 PASS
    /// （CI/沙箱跳过口径）。注意：本机实跑会覆写系统剪贴板。
    ///
    /// 验证 NSPasteboard 原语回环契约——写 `setData(png, .png)` 后
    /// changeCount 递增（写回会触发监听，抑制防线依赖该行为）、读回
    /// bytes 相等（写回保真）、同数据二次写后 `RecentDeliveryGate`
    /// 同签名命中（抑制+去重双机制的原语级验证）。
    private static func testPasteboardImageWriteRoundTrip() throws {
        guard ProcessInfo.processInfo.environment["AIRLANE_SELFTEST_PASTEBOARD"] == "1" else {
            print("[SKIPPED] testPasteboardImageWriteRoundTrip: set AIRLANE_SELFTEST_PASTEBOARD=1 to enable (overwrites the real clipboard)")
            return
        }

        let pasteboard = NSPasteboard.general
        let sample = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01, 0x02, 0x03])

        let before = pasteboard.changeCount
        pasteboard.clearContents()
        pasteboard.setData(sample, forType: .png)
        let after = pasteboard.changeCount
        try expect(after > before, "setData must bump the pasteboard changeCount so write-back suppression can track it")

        let readBack = pasteboard.data(forType: .png)
        try expect(readBack == sample, "pasteboard PNG round trip must return identical bytes")

        var deliveryGate = RecentDeliveryGate(duplicateWindow: 2, capacity: 32)
        let signature = "image:\(sample.hashValue):\(sample.count)"
        try expect(deliveryGate.shouldDeliver(signature), "first write signature must pass the delivery gate")
        try expect(!deliveryGate.shouldDeliver(signature), "same-bytes rewrite signature must be suppressed by the delivery gate")
    }
}
