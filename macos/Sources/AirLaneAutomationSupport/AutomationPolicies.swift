import Foundation

public enum ScreenshotNameClassifier {
    private static let prefixes = [
        "screenshot",
        "screen shot",
        "screen capture",
        "截屏",
        "屏幕快照",
        "cleanshot",
    ]

    public static func isLikelyScreenshotFilename(_ filename: String) -> Bool {
        let stem = (filename as NSString).deletingPathExtension.lowercased()
        return prefixes.contains { stem.hasPrefix($0) }
    }
}

/// 截图同步范围过滤（决策 28：通用文件名 glob 规则）。模式列表对完整
/// 文件名（含扩展名）做整名匹配：`*` 匹配任意字符序列（含空序列）、
/// `?` 匹配单个字符；大小写不敏感（对齐 ScreenshotNameClassifier 的
/// 小写化先例，小写品牌模式也能命中混合大小写导出名）。零模式＝全放
/// 行（默认维持全发的向后兼容语义）。
public enum ScreenshotSyncNameFilter {
    /// 首个命中的排除模式（供跳过活动展示命中的规则）；未命中返回
    /// nil。列表顺序即优先级。
    public static func firstExcludedPattern(
        in filename: String,
        patterns: [String]
    ) -> String? {
        let normalizedFilename = Array(filename.lowercased())
        for pattern in patterns {
            if matchesPattern(Array(pattern.lowercased()), normalizedFilename) {
                return pattern
            }
        }
        return nil
    }

    public static func matches(pattern: String, filename: String) -> Bool {
        matchesPattern(Array(pattern.lowercased()), Array(filename.lowercased()))
    }

    /// 经典双指针星号回溯：遇 `*` 记回退点（先试零匹配），失配时文
    /// 件名指针回退重试——避免多 `*` 模式的指数级回溯；`?` 消耗单个
    /// 字符。文件名量级（几十字符）下线性到平方开销可忽略。
    private static func matchesPattern(_ pattern: [Character], _ filename: [Character]) -> Bool {
        var patternIndex = 0
        var filenameIndex = 0
        var starPatternIndex = -1
        var starFilenameIndex = 0
        while filenameIndex < filename.count {
            if patternIndex < pattern.count {
                let token = pattern[patternIndex]
                if token == "*" {
                    starPatternIndex = patternIndex
                    starFilenameIndex = filenameIndex
                    patternIndex += 1
                    continue
                }
                if token == "?" || token == filename[filenameIndex] {
                    patternIndex += 1
                    filenameIndex += 1
                    continue
                }
            }
            if starPatternIndex >= 0 {
                starFilenameIndex += 1
                filenameIndex = starFilenameIndex
                patternIndex = starPatternIndex + 1
            } else {
                return false
            }
        }
        while patternIndex < pattern.count, pattern[patternIndex] == "*" {
            patternIndex += 1
        }
        return patternIndex == pattern.count
    }
}

public struct RecentDeliveryGate: Sendable {
    private var deliveredAt: [String: Date] = [:]
    private let duplicateWindow: TimeInterval
    private let capacity: Int

    public init(duplicateWindow: TimeInterval = 2, capacity: Int = 32) {
        self.duplicateWindow = max(0, duplicateWindow)
        self.capacity = max(1, capacity)
    }

    public var entryCount: Int { deliveredAt.count }

    public mutating func shouldDeliver(_ signature: String, now: Date = Date()) -> Bool {
        prune(now: now)
        if let previous = deliveredAt[signature], now.timeIntervalSince(previous) < duplicateWindow {
            return false
        }
        deliveredAt[signature] = now
        if deliveredAt.count > capacity {
            let newest = deliveredAt.sorted { $0.value > $1.value }.prefix(capacity)
            deliveredAt = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        return true
    }

    private mutating func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-duplicateWindow)
        deliveredAt = deliveredAt.filter { $0.value >= cutoff }
    }
}
