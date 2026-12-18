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

        try testPasteboardImageWriteRoundTrip()
        print("AirLaneAutomationSupportSelfTests passed")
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
