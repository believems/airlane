import Foundation

/// Pure-data snapshot of the state the status menu renders. The app layer
/// fills it from live runtime state; `StatusMenuRowPlan` turns it into the
/// row sequence, so which row appears under which condition stays testable
/// without AppKit.
public struct StatusMenuSnapshot: Equatable, Sendable {
    /// Filled by the app from `ReceivePolicy.menuStatusTextKey`; the plan
    /// pins the copy key and the row order, the tint stays a pure visual
    /// the capsule view derives from the policy directly.
    public var receiveStatusTextKey: String
    public var isRequestingInBackground: Bool
    public var webShareActive: Bool
    public var webShareMode: StatusMenuWebShareMode
    /// Full URL of the web share address row, and the listen failure copy
    /// shown in its place when the listener could not bind.
    public var webShareAddress: String?
    public var webShareListenError: String?
    /// 传输监听终态失败短文案（webShareListenError 同范式）：非 nil 时
    /// 菜单头部呈现失败行（点击打开设置的处置入口）。
    public var transferListenError: String?
    public var favoriteGroupKeys: Set<String>
    public var knownGroupKeys: Set<String>
    /// 多选勾选集合（v3 键口径）：广播键为合法成员；设备行勾选态与
    /// broadcast 行选中态都由集合包含性判定。
    public var selectedGroupKeys: Set<String>
    public var broadcastKey: String
    public var connectingKey: String?
    public var deviceGroups: [StatusMenuDeviceGroup]
    /// Passed in ascending start order; the plan truncates to the row cap.
    public var transfersInProgress: [StatusMenuTransferCard]

    public init(
        receiveStatusTextKey: String,
        isRequestingInBackground: Bool = false,
        webShareActive: Bool = false,
        webShareMode: StatusMenuWebShareMode = .share,
        webShareAddress: String? = nil,
        webShareListenError: String? = nil,
        transferListenError: String? = nil,
        favoriteGroupKeys: Set<String> = [],
        knownGroupKeys: Set<String> = [],
        selectedGroupKeys: Set<String> = [],
        broadcastKey: String = "",
        connectingKey: String? = nil,
        deviceGroups: [StatusMenuDeviceGroup] = [],
        transfersInProgress: [StatusMenuTransferCard] = []
    ) {
        self.receiveStatusTextKey = receiveStatusTextKey
        self.isRequestingInBackground = isRequestingInBackground
        self.webShareActive = webShareActive
        self.webShareMode = webShareMode
        self.webShareAddress = webShareAddress
        self.webShareListenError = webShareListenError
        self.transferListenError = transferListenError
        self.favoriteGroupKeys = favoriteGroupKeys
        self.knownGroupKeys = knownGroupKeys
        self.selectedGroupKeys = selectedGroupKeys
        self.broadcastKey = broadcastKey
        self.connectingKey = connectingKey
        self.deviceGroups = deviceGroups
        self.transfersInProgress = transfersInProgress
    }
}

public enum StatusMenuWebShareMode: Equatable, Sendable {
    case share
    case receive
}

public struct StatusMenuTransferCard: Equatable, Sendable {
    public let id: UUID
    public let isOutgoing: Bool
    public let peerName: String
    /// 排队中（出站队列席位满、执行单元未启动）：行渲染以 `Queued` 键
    /// 呈现、不显百分比与进度，进行中行不受影响。
    public let isQueued: Bool

    public init(id: UUID, isOutgoing: Bool, peerName: String, isQueued: Bool = false) {
        self.id = id
        self.isOutgoing = isOutgoing
        self.peerName = peerName
        self.isQueued = isQueued
    }
}

public struct StatusMenuDeviceGroup: Equatable, Sendable {
    public var key: String
    public var title: String
    /// Presentation subtitle of the group's single row; conflict rows take
    /// the candidate subtitle instead.
    public var subtitle: String
    public var deviceType: String
    /// True when the group holds multiple same-name candidates that expand
    /// to one row per candidate.
    public var isConflict: Bool
    /// Candidate that presents the group when it is the selected target.
    public var primaryID: String
    public var candidates: [StatusMenuDeviceCandidate]

    public init(
        key: String,
        title: String,
        subtitle: String,
        deviceType: String,
        isConflict: Bool,
        primaryID: String,
        candidates: [StatusMenuDeviceCandidate]
    ) {
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.deviceType = deviceType
        self.isConflict = isConflict
        self.primaryID = primaryID
        self.candidates = candidates
    }
}

public struct StatusMenuDeviceCandidate: Equatable, Sendable {
    public var id: String
    public var actionKey: String
    public var subtitle: String
    public var isOnline: Bool

    public init(id: String, actionKey: String, subtitle: String, isOnline: Bool) {
        self.id = id
        self.actionKey = actionKey
        self.subtitle = subtitle
        self.isOnline = isOnline
    }
}

public enum StatusMenuDeviceRowState: Equatable, Sendable {
    case idle
    case connecting
    case current
    case offline
}

/// Card-edge and group-separator duties of a device card row: which row
/// draws the card top, which closes the card, and which opens a group so a
/// thin separator line is drawn above it.
public struct StatusMenuCardLayout: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let cardTop = StatusMenuCardLayout(rawValue: 1 << 0)
    public static let cardBottom = StatusMenuCardLayout(rawValue: 1 << 1)
    public static let startsGroup = StatusMenuCardLayout(rawValue: 1 << 2)
}

public struct StatusMenuDeviceRowModel: Equatable, Sendable {
    public var actionKey: String
    public var groupKey: String
    public var forgetKey: String
    public var title: String
    public var subtitle: String
    public var deviceType: String
    public var isFavorite: Bool
    public var canForget: Bool
    public var state: StatusMenuDeviceRowState
    public var cardLayout: StatusMenuCardLayout

    public init(
        actionKey: String,
        groupKey: String,
        forgetKey: String,
        title: String,
        subtitle: String,
        deviceType: String,
        isFavorite: Bool,
        canForget: Bool,
        state: StatusMenuDeviceRowState,
        cardLayout: StatusMenuCardLayout
    ) {
        self.actionKey = actionKey
        self.groupKey = groupKey
        self.forgetKey = forgetKey
        self.title = title
        self.subtitle = subtitle
        self.deviceType = deviceType
        self.isFavorite = isFavorite
        self.canForget = canForget
        self.state = state
        self.cardLayout = cardLayout
    }
}

/// Menu actions that survive as NSMenuItem selectors in the app layer; the
/// icon and key-equivalent mapping lives there too.
public enum StatusMenuAction: Equatable, Sendable {
    case sendClipboard
    case sendFiles
    case webShareFiles
    case webReceive
    case openSettings
    case refreshDevices
    case quit
}

/// One rendered row of the status menu, in top-to-bottom plan order.
public enum StatusMenuRow: Equatable, Sendable {
    case brandHeader(receiveStatusTextKey: String)
    case requestIndicator
    /// 传输监听终态失败行（菜单头部）：短文案副题 + 点击打开设置的
    /// 处置入口（webShareAddress 行的持续状态同范式）。
    case transferListenFailure(String)
    case transferProgressCard(rows: [StatusMenuTransferCard], overflowCount: Int)
    case action(StatusMenuAction)
    case webShareStatus(mode: StatusMenuWebShareMode)
    case webShareAddress(address: String?, listenError: String?)
    case stopWebShareAction
    case sectionHeader(textKey: String, count: Int)
    case deviceRow(StatusMenuDeviceRowModel)
    case searchingDevices(cardLayout: StatusMenuCardLayout)
    case broadcastRow(isCurrentTarget: Bool, cardLayout: StatusMenuCardLayout)
    case footer
    case separator
}

public enum StatusMenuRowPlan {
    /// Maximum transfer rows rendered in the progress card; anything beyond
    /// folds into the overflow count so a burst of parallel transfers can
    /// never push the menu off screen.
    private static let transferRowLimit = 3

    /// The single source of the status menu row order:
    /// brand header, transfer card, waiting row, action area, device card,
    /// bottom actions, footer. The separator after the brand header doubles
    /// as the one before the action area when the head block is empty.
    public static func rows(for snapshot: StatusMenuSnapshot) -> [StatusMenuRow] {
        var rows: [StatusMenuRow] = [
            .brandHeader(receiveStatusTextKey: snapshot.receiveStatusTextKey),
            .separator,
        ]

        let headHasContent = !snapshot.transfersInProgress.isEmpty
            || snapshot.isRequestingInBackground
            || snapshot.transferListenError != nil
        if let listenError = snapshot.transferListenError {
            rows.append(.transferListenFailure(listenError))
        }
        if !snapshot.transfersInProgress.isEmpty {
            rows.append(.transferProgressCard(
                rows: Array(snapshot.transfersInProgress.prefix(transferRowLimit)),
                overflowCount: max(0, snapshot.transfersInProgress.count - transferRowLimit)
            ))
        }
        if snapshot.isRequestingInBackground {
            rows.append(.requestIndicator)
        }
        if headHasContent {
            rows.append(.separator)
        }

        rows.append(.action(.sendClipboard))
        rows.append(.action(.sendFiles))
        rows.append(.action(.webShareFiles))
        if snapshot.webShareActive {
            rows.append(.webShareStatus(mode: snapshot.webShareMode))
            rows.append(.webShareAddress(address: snapshot.webShareAddress, listenError: snapshot.webShareListenError))
            rows.append(.stopWebShareAction)
        } else {
            rows.append(.action(.webReceive))
        }

        rows.append(.separator)

        let deviceRows = deviceCardRows(for: snapshot)
        rows.append(.sectionHeader(textKey: "Devices", count: deviceRows.count))
        if deviceRows.isEmpty {
            rows.append(.searchingDevices(cardLayout: [.cardTop]))
        } else {
            for row in deviceRows {
                rows.append(.deviceRow(row))
            }
        }
        rows.append(.broadcastRow(
            isCurrentTarget: snapshot.selectedGroupKeys.contains(snapshot.broadcastKey),
            cardLayout: [.cardBottom]
        ))

        rows.append(.separator)
        rows.append(.action(.openSettings))
        rows.append(.action(.refreshDevices))
        rows.append(.action(.quit))
        rows.append(.separator)
        rows.append(.footer)
        return rows
    }

    /// Device card rows: favorite groups first, then known, then other. The
    /// favorite, known, and other sections share one card — the first row
    /// of the card draws its top edge, the first row of every later section
    /// draws the thin group separator, and the broadcast row always closes
    /// the card. An empty card yields the searching row instead.
    private static func deviceCardRows(for snapshot: StatusMenuSnapshot) -> [StatusMenuDeviceRowModel] {
        let favorite = snapshot.deviceGroups.filter { snapshot.favoriteGroupKeys.contains($0.key) }
        let known = snapshot.deviceGroups.filter {
            !snapshot.favoriteGroupKeys.contains($0.key)
                && (snapshot.knownGroupKeys.contains($0.key) || snapshot.selectedGroupKeys.contains($0.key))
        }
        let other = snapshot.deviceGroups.filter {
            !snapshot.favoriteGroupKeys.contains($0.key)
                && !snapshot.knownGroupKeys.contains($0.key)
                && !snapshot.selectedGroupKeys.contains($0.key)
        }

        var cardRows: [StatusMenuDeviceRowModel] = []
        for section in [favorite, known, other] {
            var sectionRows = section.flatMap { rows(for: $0, in: snapshot) }
            guard !sectionRows.isEmpty else { continue }
            if cardRows.isEmpty {
                sectionRows[0].cardLayout.insert(.cardTop)
            } else {
                sectionRows[0].cardLayout.insert(.startsGroup)
            }
            cardRows.append(contentsOf: sectionRows)
        }
        return cardRows
    }

    /// Rows of a single group: a conflict group expands to one row per
    /// candidate (each acting through its own key, forgetting through the
    /// group key), any other group renders one row for its primary
    /// candidate.
    private static func rows(for group: StatusMenuDeviceGroup, in snapshot: StatusMenuSnapshot) -> [StatusMenuDeviceRowModel] {
        guard !group.candidates.isEmpty else { return [] }

        let isFavorite = snapshot.favoriteGroupKeys.contains(group.key)
        // Matches the setupMenu() filtering the app shipped: a favorite can
        // be forgotten once it is known or selected, a known group always
        // qualifies through the same predicate, and an undiscovered group
        // fails it. Selection is set-based: any selected member of the
        // collection makes the group forgettable.
        let canForget = snapshot.knownGroupKeys.contains(group.key) || snapshot.selectedGroupKeys.contains(group.key)

        if group.isConflict {
            return group.candidates.map { candidate in
                rowModel(
                    actionKey: candidate.actionKey,
                    title: group.title,
                    subtitle: candidate.subtitle,
                    isOnline: candidate.isOnline,
                    group: group,
                    isFavorite: isFavorite,
                    canForget: canForget,
                    isPresentationRow: candidate.id == group.primaryID,
                    snapshot: snapshot
                )
            }
        }

        guard let primary = group.candidates.first(where: { $0.id == group.primaryID }) ?? group.candidates.first else {
            return []
        }
        return [
            rowModel(
                actionKey: primary.actionKey,
                title: group.title,
                subtitle: group.subtitle,
                isOnline: primary.isOnline,
                group: group,
                isFavorite: isFavorite,
                canForget: canForget,
                isPresentationRow: true,
                snapshot: snapshot
            )
        ]
    }

    private static func rowModel(
        actionKey: String,
        title: String,
        subtitle: String,
        isOnline: Bool,
        group: StatusMenuDeviceGroup,
        isFavorite: Bool,
        canForget: Bool,
        isPresentationRow: Bool,
        snapshot: StatusMenuSnapshot
    ) -> StatusMenuDeviceRowModel {
        // Offline outranks everything — its buttons stay hot so an
        // unreachable device can still be forgotten. Connecting outranks
        // current so a freshly clicked row shows the spinner even while the
        // previous target is still selected. Current is set-based: every
        // selected group's presentation row (non-conflict row or the
        // conflict group's primary candidate) carries the checkmark, so
        // multiple checkmarks coexist.
        let state: StatusMenuDeviceRowState
        if !isOnline {
            state = .offline
        } else if snapshot.connectingKey == actionKey {
            state = .connecting
        } else if snapshot.selectedGroupKeys.contains(group.key) && isPresentationRow {
            state = .current
        } else {
            state = .idle
        }
        return StatusMenuDeviceRowModel(
            actionKey: actionKey,
            groupKey: group.key,
            forgetKey: group.key,
            title: title,
            subtitle: subtitle,
            deviceType: group.deviceType,
            isFavorite: isFavorite,
            canForget: canForget,
            state: state,
            cardLayout: []
        )
    }

    // MARK: - Send target summary

    /// 发送动作行目标摘要口径：决定「发送剪贴板 / 发送文件…」
    /// 动作行副标题呈现哪种形态——单台直呈设备名（不走插值键），集合含
    /// broadcast 或多台呈现 N 台设备（N：broadcast=在线组数、多台=选中且
    /// 在线的组数），空集合或选中键全部离线时隐藏摘要。文案与 `\(n)`
    /// 插值替换由 app 层落地，本枚举只承载口径决策。
    public enum SendTargetSummary: Equatable, Sendable {
        case hidden
        case singleDevice(String)
        case deviceCount(Int)
    }

    public static func sendTargetSummary(
        selectedGroupKeys: Set<String>,
        broadcastKey: String,
        onlineGroups: [StatusMenuDeviceGroup]
    ) -> SendTargetSummary {
        if selectedGroupKeys.contains(broadcastKey) {
            return .deviceCount(onlineGroups.count)
        }
        let selectedOnline = onlineGroups.filter { selectedGroupKeys.contains($0.key) }
        guard let sole = selectedOnline.singleElement() else {
            if selectedOnline.isEmpty {
                return .hidden
            }
            return .deviceCount(selectedOnline.count)
        }
        return .singleDevice(sole.title)
    }
}

private extension Collection {
    /// 单元素集合取元素，其余返回 nil（0 或 ≥2）。
    func singleElement() -> Element? {
        guard count == 1 else { return nil }
        return first
    }
}
