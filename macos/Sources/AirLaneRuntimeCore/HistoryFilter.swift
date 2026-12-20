import Foundation

/// 传输历史时间范围（本地日历日粒度，对齐 Windows HistoryTimeRange）。
public enum HistoryTimeRange: String, CaseIterable, Hashable, Sendable {
    case all
    case today
    case lastSevenDays
    case lastThirtyDays
    case custom
}

/// 传输历史排序方向（对齐 Windows HistorySortOrder 六向）。
public enum HistorySortOrder: String, CaseIterable, Hashable, Sendable {
    case newest
    case oldest
    case nameAscending
    case nameDescending
    case sizeAscending
    case sizeDescending
}

/// 历史检索错误形态。NSRegularExpression 无匹配超时能力，Windows 侧的
/// RegexMatchTimeoutException 中止路径在本引擎不存在（本地单用户界面、
/// 用户自拟 pattern、条目量级数百，暴露面有限），故不带 timeout 档。
public enum HistorySearchError: Equatable, Sendable {
    case none
    case invalidPattern
}

/// 历史检索结果：过滤+排序后的条目与检索错误（非法 pattern 时条目为空）。
public struct HistoryFilterResult<Entry: TransferHistorySearchEntry>: Sendable {
    public let entries: [Entry]
    public let error: HistorySearchError

    public init(entries: [Entry], error: HistorySearchError = .none) {
        self.entries = entries
        self.error = error
    }
}

/// 历史条目的检索投影：会话记录（TransferRecord，存储侧）与设置窗摘要
/// （AirLaneTransferSummary，呈现侧）各自适配同一投影，使三开关矩阵
/// 单实现两端复用。匹配面＝文件名/对端别名/路径/预览；标题与大小仅作
/// 排序键（会话标题「N items」是合成文案，不参与匹配）。
public protocol TransferHistorySearchEntry: Sendable {
    /// 稳定次序键：排序主键并列时的决胜序（对齐 Windows ThenBy(Id)）。
    var historySearchID: String { get }
    var historySearchDirection: TransferDirection { get }
    var historySearchTitle: String { get }
    var historySearchFileNames: [String] { get }
    var historySearchPeerAlias: String { get }
    var historySearchFilePaths: [String] { get }
    var historySearchPreview: String? { get }
    var historySearchTime: Date { get }
    var historySearchSize: Int64 { get }
}

/// 传输历史检索过滤器：三开关（区分大小写/全字/正则）+方向+时间范围+
/// 排序，纯函数在解码后的内存条目上执行。语义对齐 Windows HistoryFilter
/// ——SQL LIKE 无词界与正则能力，检索在 SQLite 解码后一次到位，库表
/// 零迁移。
public struct HistoryFilter: Equatable, Sendable {
    public var searchText: String
    public var matchCase: Bool
    public var wholeWord: Bool
    public var useRegex: Bool
    public var direction: TransferDirection?
    public var timeRange: HistoryTimeRange
    public var customFrom: Date?
    public var customTo: Date?
    public var sortOrder: HistorySortOrder

    public init(
        searchText: String = "",
        matchCase: Bool = false,
        wholeWord: Bool = false,
        useRegex: Bool = false,
        direction: TransferDirection? = nil,
        timeRange: HistoryTimeRange = .all,
        customFrom: Date? = nil,
        customTo: Date? = nil,
        sortOrder: HistorySortOrder = .newest
    ) {
        self.searchText = searchText
        self.matchCase = matchCase
        self.wholeWord = wholeWord
        self.useRegex = useRegex
        self.direction = direction
        self.timeRange = timeRange
        self.customFrom = customFrom
        self.customTo = customTo
        self.sortOrder = sortOrder
    }

    public static let inactive = HistoryFilter()

    /// 有效搜索词：非正则模式裁剪首尾空白（空白对正则有语义，原样保留）。
    public var query: String {
        useRegex ? searchText : searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 仅开关无搜索词不构成过滤条件；方向/时间/排序偏离默认即激活。
    public var isActive: Bool {
        !query.isEmpty || direction != nil || timeRange != .all || sortOrder != .newest
    }

    public var isSearchValid: Bool {
        guard !query.isEmpty else { return true }
        do {
            _ = try searchExpression()
            return true
        } catch {
            return false
        }
    }

    public var isDateRangeValid: Bool {
        guard timeRange == .custom, let customFrom, let customTo else { return true }
        let calendar = Calendar.current
        return calendar.startOfDay(for: customFrom) <= calendar.startOfDay(for: customTo)
    }

    public var isValid: Bool {
        isDateRangeValid && isSearchValid
    }

    /// 过滤+排序（纯函数）：检索无匹配目标时按方向/时间继续过滤；非法
    /// pattern 直接返回空集与 invalidPattern。`today` 与 `calendar` 由
    /// 调用方注入（默认当前时刻/当前日历），时间比较取本地日历日粒度。
    public func applied<Entry: TransferHistorySearchEntry>(
        to entries: [Entry],
        today: Date,
        calendar: Calendar = .current
    ) -> HistoryFilterResult<Entry> {
        let expression: NSRegularExpression?
        do {
            expression = try searchExpression()
        } catch {
            return HistoryFilterResult(entries: [], error: .invalidPattern)
        }

        let todayStart = calendar.startOfDay(for: today)
        let matching = entries.filter { entry in
            matchesDirection(entry)
                && matchesTime(entry, todayStart: todayStart, calendar: calendar)
                && (query.isEmpty || matchesSearchFields(entry, expression: expression))
        }

        return HistoryFilterResult(entries: sorted(matching))
    }

    /// 匹配引擎：正则（含全字包裹）走 NSRegularExpression，纯文本走大小写
    /// 可选的子串查找。返回 nil 表示无需引擎（空搜索词或纯文本模式）。
    private func searchExpression() throws -> NSRegularExpression? {
        guard !query.isEmpty, useRegex || wholeWord else { return nil }

        let pattern = useRegex
            ? query
            : NSRegularExpression.escapedPattern(for: query)
        let boundedPattern = wholeWord ? "(?<!\\w)(?:\(pattern))(?!\\w)" : pattern
        var options: NSRegularExpression.Options = []
        if !matchCase {
            options.insert(.caseInsensitive)
        }
        return try NSRegularExpression(pattern: boundedPattern, options: options)
    }

    private func matchesSearchFields<Entry: TransferHistorySearchEntry>(
        _ entry: Entry,
        expression: NSRegularExpression?
    ) -> Bool {
        let fields = entry.historySearchFileNames
            + [entry.historySearchPeerAlias]
            + entry.historySearchFilePaths
            + [entry.historySearchPreview ?? ""]
        if let expression {
            return fields.contains { field in
                let range = NSRange(field.startIndex..<field.endIndex, in: field)
                return expression.firstMatch(in: field, options: [], range: range) != nil
            }
        }
        return fields.contains { field in
            field.range(of: query, options: matchCase ? [] : .caseInsensitive, locale: nil) != nil
        }
    }

    private func matchesDirection<Entry: TransferHistorySearchEntry>(_ entry: Entry) -> Bool {
        direction == nil || entry.historySearchDirection == direction
    }

    private func matchesTime<Entry: TransferHistorySearchEntry>(
        _ entry: Entry,
        todayStart: Date,
        calendar: Calendar
    ) -> Bool {
        let day = calendar.startOfDay(for: entry.historySearchTime)
        switch timeRange {
        case .all:
            return true
        case .today:
            return day == todayStart
        case .lastSevenDays:
            let windowStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
            return day >= windowStart && day <= todayStart
        case .lastThirtyDays:
            let windowStart = calendar.date(byAdding: .day, value: -29, to: todayStart) ?? todayStart
            return day >= windowStart && day <= todayStart
        case .custom:
            if let customFrom, day < calendar.startOfDay(for: customFrom) { return false }
            if let customTo, day > calendar.startOfDay(for: customTo) { return false }
            return true
        }
    }

    private func sorted<Entry: TransferHistorySearchEntry>(_ entries: [Entry]) -> [Entry] {
        entries.sorted { lhs, rhs in
            switch sortOrder {
            case .newest, .oldest:
                if lhs.historySearchTime != rhs.historySearchTime {
                    return sortOrder == .newest
                        ? lhs.historySearchTime > rhs.historySearchTime
                        : lhs.historySearchTime < rhs.historySearchTime
                }
            case .nameAscending, .nameDescending:
                let order = lhs.historySearchTitle.localizedCaseInsensitiveCompare(rhs.historySearchTitle)
                if order != .orderedSame {
                    return sortOrder == .nameAscending
                        ? order == .orderedAscending
                        : order == .orderedDescending
                }
            case .sizeAscending, .sizeDescending:
                if lhs.historySearchSize != rhs.historySearchSize {
                    return sortOrder == .sizeAscending
                        ? lhs.historySearchSize < rhs.historySearchSize
                        : lhs.historySearchSize > rhs.historySearchSize
                }
            }
            return lhs.historySearchID < rhs.historySearchID
        }
    }
}

extension TransferRecord: TransferHistorySearchEntry {
    public var historySearchID: String { id.uuidString }
    public var historySearchDirection: TransferDirection { direction }
    public var historySearchTitle: String {
        files.count == 1 ? files[0].name : "\(files.count) items"
    }
    public var historySearchFileNames: [String] { files.map(\.name) }
    public var historySearchPeerAlias: String { peer.alias }
    public var historySearchFilePaths: [String] {
        files.compactMap { $0.sourcePath ?? $0.savedPath }
    }
    public var historySearchPreview: String? { previewText }
    public var historySearchTime: Date { startedAt }
    public var historySearchSize: Int64 { totalBytes }
}
