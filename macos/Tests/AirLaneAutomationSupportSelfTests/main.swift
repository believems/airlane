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

        try testAutoSyncBackoffGate()

        try testPasteboardImageWriteRoundTrip()
        print("AirLaneAutomationSupportSelfTests passed")
    }

    /// 自动同步目标级退避闸（无人值守链路连续失败暂停）：阈值前放行、
    /// 达阈值暂停、键间独立、成功与手动触发两种解除路径、阈值 1 的
    /// 立即暂停形态。
    private static func testAutoSyncBackoffGate() throws {
        // 默认阈值 3：两次失败仍放行，第三次失败即暂停。
        var gate = AutoSyncBackoffGate()
        try expect(!gate.isSuppressed("device-a"), "Fresh target should be attempted")
        gate.recordFailure("device-a")
        gate.recordFailure("device-a")
        try expect(!gate.isSuppressed("device-a"), "Two consecutive failures should stay below the default limit")
        gate.recordFailure("device-a")
        try expect(gate.isSuppressed("device-a"), "Third consecutive failure should suppress auto sync for the target")

        // 键间独立：暂停目标不影响其他目标。
        try expect(!gate.isSuppressed("device-b"), "Suppression should be scoped per target key")

        // 成功复位：任一成功清零连续失败计数。
        gate.recordSuccess("device-a")
        try expect(!gate.isSuppressed("device-a"), "A success should lift the suppression")

        // 失败计数可再积累：复位后重新计满才暂停。
        gate.recordFailure("device-a")
        try expect(!gate.isSuppressed("device-a"), "Failure counting should restart after a success")

        // 手动触发解除：达到暂停后显式 reset 恢复自动同步尝试。
        gate.recordFailure("device-a")
        gate.recordFailure("device-a")
        try expect(gate.isSuppressed("device-a"), "Counter should accumulate again after reset")
        gate.reset("device-a")
        try expect(!gate.isSuppressed("device-a"), "Manual send should lift the suppression")

        // 取消按失败计与失败同语义（无专门 API——同一计数通道）。
        gate.reset("device-a")
        gate.recordFailure("device-a")
        gate.recordFailure("device-a")
        gate.recordFailure("device-a")
        try expect(gate.isSuppressed("device-a"), "Cancellations recorded as failures should reach the limit too")

        // 阈值 1：首次失败即暂停（紧收敛形态）。
        var strictGate = AutoSyncBackoffGate(consecutiveFailureLimit: 1)
        try expect(!strictGate.isSuppressed("device-a"), "Strict gate should allow the first attempt")
        strictGate.recordFailure("device-a")
        try expect(strictGate.isSuppressed("device-a"), "Strict gate should suppress after a single failure")
        strictGate.recordSuccess("device-a")
        try expect(!strictGate.isSuppressed("device-a"), "Strict gate should lift after a success")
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
