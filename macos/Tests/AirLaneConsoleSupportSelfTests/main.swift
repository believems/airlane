import AirLaneConsoleSupport
import AppKit
import CoreGraphics
import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw TestFailure(description: message)
    }
}

func testRelativeActivityTimeLabels() throws {
    let now = Date(timeIntervalSince1970: 1_000)

    try expect(
        AirLaneRelativeTimeFormatter.label(since: now.addingTimeInterval(-4), now: now) == "just now",
        "events under one minute old should read just now"
    )
    try expect(
        AirLaneRelativeTimeFormatter.label(since: now.addingTimeInterval(-42), now: now) == "just now",
        "recent events should not force per-second UI refreshes"
    )
    try expect(
        AirLaneRelativeTimeFormatter.label(since: now.addingTimeInterval(-125), now: now) == "2m ago",
        "events under one hour should show minutes"
    )
    try expect(
        AirLaneRelativeTimeFormatter.label(since: now.addingTimeInterval(-7_200), now: now) == "2h ago",
        "events under one day should show hours"
    )
}

func testNextRelativeActivityRefreshDate() throws {
    let now = Date(timeIntervalSince1970: 1_000)

    try expect(
        AirLaneRelativeTimeFormatter.nextLabelChangeDate(since: now.addingTimeInterval(-4), now: now)
            == now.addingTimeInterval(56),
        "just now should refresh at the one-minute boundary"
    )
    try expect(
        AirLaneRelativeTimeFormatter.nextLabelChangeDate(since: now.addingTimeInterval(-42), now: now)
            == now.addingTimeInterval(18),
        "recent labels should not refresh every second"
    )
    try expect(
        AirLaneRelativeTimeFormatter.nextLabelChangeDate(since: now.addingTimeInterval(-125), now: now)
            == now.addingTimeInterval(55),
        "minute labels should refresh at the next minute boundary"
    )
    try expect(
        AirLaneRelativeTimeFormatter.nextLabelChangeDate(
            for: [
                now.addingTimeInterval(-125),
                now.addingTimeInterval(-7_200),
            ],
            now: now
        ) == now.addingTimeInterval(55),
        "a group of activity timestamps should refresh at the earliest label change"
    )
}

func testConnectionHealthUsesOnlyLiveState() throws {
    try expect(
        AirLaneLiveConnectionHealthPolicy.evaluate(
            networkAvailable: false,
            receiverReady: true,
            activeTransferCount: 0,
            visibleDeviceCount: 1
        ) == .networkUnavailable,
        "an unavailable network should be the current health state"
    )
    try expect(
        AirLaneLiveConnectionHealthPolicy.evaluate(
            networkAvailable: true,
            receiverReady: false,
            activeTransferCount: 0,
            visibleDeviceCount: 1
        ) == .receiverStopped,
        "a stopped receiver should be the current health state"
    )
    try expect(
        AirLaneLiveConnectionHealthPolicy.evaluate(
            networkAvailable: true,
            receiverReady: true,
            activeTransferCount: 2,
            visibleDeviceCount: 0
        ) == .transferring(activeCount: 2),
        "active transfers should be reflected immediately"
    )
    try expect(
        AirLaneLiveConnectionHealthPolicy.evaluate(
            networkAvailable: true,
            receiverReady: true,
            activeTransferCount: 0,
            visibleDeviceCount: 0
        ) == .ready(visibleDeviceCount: 0),
        "past failures must not keep a healthy idle runtime in warning state"
    )
}

func testTransferFileClassificationMatchesAndroidTaxonomy() throws {
    let cases: [(name: String, mimeType: String, fileCount: Int, expected: AirLaneTransferFileKind)] = [
        ("files", "", 2, .multiple),
        ("release.APK", "application/octet-stream", 1, .androidPackage),
        ("photo", " public.heic ", 1, .image),
        ("movie.MKV", "", 1, .video),
        ("song", "audio/flac", 1, .audio),
        ("report.pdf", "", 1, .pdf),
        ("source.tar", "application/octet-stream", 1, .archive),
        ("deck.key", "", 1, .presentation),
        ("table.csv", "text/plain", 1, .spreadsheet),
        ("letter.pages", "", 1, .wordProcessing),
        ("index.xhtml", "", 1, .html),
        ("README.md", "text/plain", 1, .markdown),
        ("payload.bin", "application/problem+json", 1, .structuredData),
        ("main.swift", "text/plain", 1, .code),
        ("notes.log", "application/octet-stream", 1, .text),
        ("book.epub", "application/octet-stream", 1, .document),
        ("payload.bin", "application/octet-stream", 1, .generic),
    ]

    for item in cases {
        let actual = AirLaneTransferFileClassifier.classify(
            name: item.name,
            mimeType: item.mimeType,
            fileCount: item.fileCount
        )
        try expect(actual == item.expected, "\(item.name) should classify as \(item.expected), got \(actual)")
    }
}

func testDeviceRowHitTestingTargetsAndEnablement() throws {
    // Geometry of the 296x30 single-line device row: button rects are the
    // 16x16 control frames — star (268, 7, 16, 16) at the far right, close
    // (247, 7, 16, 16) to its left — in row-local coordinates with a
    // bottom-left origin. A tolerated zone is the button rect expanded by
    // hitTolerance (8) on every side: star x in [260, 292), close x in
    // [239, 271), both y in [-1, 31). The lookup checks the star zone
    // first and the close zone second; the first match wins, so the star
    // — the right-most control, rendered in every state — answers clicks
    // wherever the two zones overlap. CGRect.contains is half-open, so
    // boundary assertions probe at ±0.5.
    let favoriteCenter = CGPoint(x: 276, y: 15)
    let forgetCenter = CGPoint(x: 255, y: 15)
    let bodyPoint = CGPoint(x: 43, y: 15)

    // The two buttons report their own targets whenever they are rendered.
    try expect(
        DeviceRowHitTesting.target(at: favoriteCenter, canForget: true, hasFavorite: true) == .favoriteButton,
        "a click on the star must report the favorite target"
    )
    try expect(
        DeviceRowHitTesting.target(at: forgetCenter, canForget: true, hasFavorite: true) == .forgetButton,
        "a click on the cross must report the forget target"
    )
    try expect(
        DeviceRowHitTesting.target(at: bodyPoint, canForget: true, hasFavorite: true) == .rowBody,
        "a click on the row body must report the body target"
    )
    try expect(
        DeviceRowHitTesting.target(at: bodyPoint, canForget: false, hasFavorite: false) == .rowBody,
        "rows without buttons still report the body target"
    )

    // A button that is not rendered never swallows clicks: the area falls
    // through to the row body.
    try expect(
        DeviceRowHitTesting.target(at: favoriteCenter, canForget: true, hasFavorite: false) == .rowBody,
        "clicks on the star area must fall through when no star is rendered"
    )
    try expect(
        DeviceRowHitTesting.target(at: forgetCenter, canForget: false, hasFavorite: true) == .rowBody,
        "clicks on the cross area must fall through when no cross is rendered"
    )

    // Tolerance zone boundaries: just inside triggers, just outside does not.
    try expect(
        DeviceRowHitTesting.target(at: CGPoint(x: 260.5, y: 15), canForget: false, hasFavorite: true) == .favoriteButton,
        "a point just inside the tolerated star edge must hit the star"
    )
    try expect(
        DeviceRowHitTesting.target(at: CGPoint(x: 259.5, y: 15), canForget: false, hasFavorite: true) == .rowBody,
        "a point just outside the tolerated star edge must miss the star"
    )
    try expect(
        DeviceRowHitTesting.target(at: CGPoint(x: 270.5, y: 15), canForget: true, hasFavorite: false) == .forgetButton,
        "a point just inside the tolerated cross edge must hit the cross"
    )
    try expect(
        DeviceRowHitTesting.target(at: CGPoint(x: 271.5, y: 15), canForget: true, hasFavorite: false) == .rowBody,
        "a point just outside the tolerated cross edge must miss the cross"
    )

    // The two tolerated zones overlap between the buttons (star 260-292,
    // close 239-271); the star — the right-most, always-visible control —
    // wins the shared area.
    let overlapPoint = CGPoint(x: 263.5, y: 15)
    try expect(
        DeviceRowHitTesting.target(at: overlapPoint, canForget: true, hasFavorite: true) == .favoriteButton,
        "the star wins the overlap between the two tolerated zones"
    )

    // Points outside the row never report a target.
    try expect(
        DeviceRowHitTesting.target(at: CGPoint(x: -1, y: 15), canForget: true, hasFavorite: true) == .none,
        "a click left of the row must report no target"
    )
    try expect(
        DeviceRowHitTesting.target(at: CGPoint(x: 296.5, y: 15), canForget: true, hasFavorite: true) == .none,
        "a click right of the row must report no target"
    )

    // The ±8 y tolerance spans the full 30pt row height.
    try expect(
        DeviceRowHitTesting.target(at: CGPoint(x: 276, y: 0.5), canForget: false, hasFavorite: true) == .favoriteButton,
        "the star zone must cover the bottom edge of the row"
    )
    try expect(
        DeviceRowHitTesting.target(at: CGPoint(x: 276, y: 29.5), canForget: false, hasFavorite: true) == .favoriteButton,
        "the star zone must cover the top edge of the row"
    )

    // Enablement matrix: offline blocks only the connect action.
    for offline in [false, true] {
        try expect(
            DeviceRowHitTesting.isActionEnabled(.favoriteButton, stateOffline: offline),
            "the star must stay enabled \(offline ? "offline" : "online")"
        )
        try expect(
            DeviceRowHitTesting.isActionEnabled(.forgetButton, stateOffline: offline),
            "the cross must stay enabled \(offline ? "offline" : "online")"
        )
    }
    try expect(DeviceRowHitTesting.isActionEnabled(.rowBody, stateOffline: false), "an online row body must connect")
    try expect(!DeviceRowHitTesting.isActionEnabled(.rowBody, stateOffline: true), "an offline row body must not connect")
    try expect(!DeviceRowHitTesting.isActionEnabled(.none, stateOffline: false), "no target means no action")
}

// MARK: - File log store rotation

/// 自测专用日志仓：自清理临时目录 + 64 字节小阈值（免写 2MB），零接
/// 触真实日志目录与真实遗留文件。
func makeFileLogStoreFixture() throws -> (store: FileLogStore, root: URL) {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("AirLaneConsoleSupportSelfTests-logger-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let store = FileLogStore(
        storageRootURL: root,
        legacyLogURL: root.appendingPathComponent("AirLane.log", isDirectory: false),
        maxCurrentLogBytes: 64
    )
    return (store, root)
}

func archivedLogCount(in directory: URL) -> Int {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return names.filter { $0.hasPrefix(".airlane-") && $0.hasSuffix(".log") }.count
}

func testFileLogStoreRotationPastThreshold() async throws {
    let (store, root) = try makeFileLogStoreFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let logDirectory = await store.storageURL()

    // ① 单行超阈值：append 后轮转——恰 1 份归档、主日志重置为空
    // （定格小值永不轮转的回归）。
    await store.persist(String(repeating: "a", count: 128))
    try expect(
        archivedLogCount(in: logDirectory) == 1,
        "a persist past the threshold must archive exactly once, got \(archivedLogCount(in: logDirectory))"
    )
    let resetSize = await store.currentLogFileSize()
    try expect(
        resetSize == 0,
        "the main log must reset to empty after rotation, got \(String(describing: resetSize))"
    )

    // ② 轮转刚发生后再写一行（远低于阈值）：归档数不增——size 读数若
    // 定格在轮转前的大值会逐行再轮转（爆炸归档），本断言是该机理的
    // 直接回归防线。
    await store.persist("small line")
    try expect(
        archivedLogCount(in: logDirectory) == 1,
        "a small persist right after rotation must not archive again, got \(archivedLogCount(in: logDirectory))"
    )
}

func testFileLogStoreSizeReadReflectsAppends() async throws {
    let (store, root) = try makeFileLogStoreFixture()
    defer { try? FileManager.default.removeItem(at: root) }

    // ③ stat 机理：读→append→再读必变——resourceValues 对同一 URL 值
    // 缓存首读，append 后再读恒返定格值；attributesOfItem 每次走内核
    // stat 必反映增量（"first" 5 字节，再 append "more" 4 字节）。
    await store.persist("first")
    let sizeAfterFirst = await store.currentLogFileSize()
    try expect(
        sizeAfterFirst == 5,
        "the initial size read must report the appended 5 bytes, got \(String(describing: sizeAfterFirst))"
    )
    await store.persist("more")
    let sizeAfterMore = await store.currentLogFileSize()
    try expect(
        sizeAfterMore == 9,
        "the size read after an append must grow to 9 bytes, got \(String(describing: sizeAfterMore))"
    )
}

func testFileLogStoreExpiresStaleArchivesByModificationDate() async throws {
    let (store, root) = try makeFileLogStoreFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let logDirectory = await store.storageURL()

    // ④ 过期清理消费点（14 天保留期），差分哨兵形态：归档名形态文件
    // 创建后先对该 URL 实例 resourceValues 读一次修改时间（实证：同一
    // 实例 re-read 恒返首读定格值），再 setAttributes 改 16 天前，随后
    // bootstrap 断言删除。机理推演：时间戳读取必须「写后读必新」——
    // 现行 fileTimestamp 走 attributesOfItem 内核 stat 恒返新值；若回
    // 归为「复用带 resourceValues 缓存的 URL 实例」形态（与 fileSize
    // 走 URL.resourceValues 首读定格的同类缺陷——实例缓存首读，写后
    // 不刷），读
    // 到的是 setAttributes 前的定格新鲜值，过期归档被当新鲜保留、本断
    // 言必挂。哨兵杀伤边界如实注明：缓存按 URL 实例隔离（新构造/目录
    // 枚举实例首读即真实值），对「每次新实例首读」的 resourceValues
    // 形态不构成杀伤——该形态本就读对值，非回归。
    let staleArchive = logDirectory.appendingPathComponent(
        ".airlane-20200101-000000.log",
        isDirectory: false
    )
    FileManager.default.createFile(atPath: staleArchive.path, contents: nil)
    _ = try staleArchive.resourceValues(forKeys: [.contentModificationDateKey])
    let staleDate = Date().addingTimeInterval(-16 * 24 * 60 * 60)
    try FileManager.default.setAttributes([.modificationDate: staleDate], ofItemAtPath: staleArchive.path)
    await store.bootstrap()
    try expect(
        !FileManager.default.fileExists(atPath: staleArchive.path),
        "an archive older than the retention window must be expired on bootstrap"
    )
}

func testUserActionLogGateControlsPersist() async throws {
    let (store, root) = try makeFileLogStoreFixture()
    defer { try? FileManager.default.removeItem(at: root) }

    // ⑤ 操作日志开关门控：关闭零落盘；开启恰好一行，行内为时间戳前
    // 缀 + 动作名（发布最小字段口径——无文件名/内容/设备名）。
    await UserActionLog.record("staged-off", isEnabled: false, store: store)
    let sizeAfterOff = await store.currentLogFileSize()
    // 零落盘语义：文件尚未创建（nil）或存在但为空（0）。
    try expect(
        (sizeAfterOff ?? 0) == 0,
        "a disabled operation log must not persist anything, got \(String(describing: sizeAfterOff))"
    )

    await UserActionLog.record("staged-on", isEnabled: true, store: store)
    let lines = await store.tail(maxLines: 10)
    try expect(
        lines.count == 1,
        "an enabled operation log must persist exactly one line, got \(lines)"
    )
    if let line = lines.first {
        try expect(
            line.hasSuffix("User action: staged-on"),
            "the persisted line must end with the action name, got \(line)"
        )
        try expect(
            line.contains("] User action: "),
            "the persisted line must carry the timestamp prefix before the action name"
        )
    }
}

// MARK: - Status menu row plan

func makeStatusMenuCandidate(
    id: String,
    actionKey: String,
    subtitle: String = "iPhone 15",
    isOnline: Bool = true
) -> StatusMenuDeviceCandidate {
    StatusMenuDeviceCandidate(id: id, actionKey: actionKey, subtitle: subtitle, isOnline: isOnline)
}

func makeStatusMenuGroup(
    key: String,
    title: String = "Phone",
    subtitle: String = "iPhone 15",
    deviceType: String = "mobile",
    primaryID: String,
    candidates: [StatusMenuDeviceCandidate]
) -> StatusMenuDeviceGroup {
    StatusMenuDeviceGroup(
        key: key,
        title: title,
        subtitle: subtitle,
        deviceType: deviceType,
        primaryID: primaryID,
        candidates: candidates
    )
}

func makeStatusMenuSnapshot(
    receiveStatusTextKey: String = "Auto accept",
    isRequestingInBackground: Bool = false,
    webShareActive: Bool = false,
    webShareMode: StatusMenuWebShareMode = .share,
    webShareAddress: String? = nil,
    webShareListenError: String? = nil,
    favoriteGroupKeys: Set<String> = [],
    knownGroupKeys: Set<String> = [],
    selectedGroupKeys: Set<String> = [],
    broadcastKey: String = "broadcast",
    connectingKey: String? = nil,
    deviceGroups: [StatusMenuDeviceGroup] = [],
    transfersInProgress: [StatusMenuTransferCard] = []
) -> StatusMenuSnapshot {
    StatusMenuSnapshot(
        receiveStatusTextKey: receiveStatusTextKey,
        isRequestingInBackground: isRequestingInBackground,
        webShareActive: webShareActive,
        webShareMode: webShareMode,
        webShareAddress: webShareAddress,
        webShareListenError: webShareListenError,
        favoriteGroupKeys: favoriteGroupKeys,
        knownGroupKeys: knownGroupKeys,
        selectedGroupKeys: selectedGroupKeys,
        broadcastKey: broadcastKey,
        connectingKey: connectingKey,
        deviceGroups: deviceGroups,
        transfersInProgress: transfersInProgress
    )
}

func statusMenuDeviceRows(_ rows: [StatusMenuRow]) -> [StatusMenuDeviceRowModel] {
    rows.compactMap { row in
        guard case .deviceRow(let model) = row else { return nil }
        return model
    }
}

func isStatusMenuDeviceRow(_ row: StatusMenuRow) -> Bool {
    guard case .deviceRow = row else { return false }
    return true
}

func isStatusMenuSearchingRow(_ row: StatusMenuRow) -> Bool {
    guard case .searchingDevices = row else { return false }
    return true
}

func isStatusMenuBroadcastRow(_ row: StatusMenuRow) -> Bool {
    guard case .broadcastRow = row else { return false }
    return true
}

func isStatusMenuWebShareAddressRow(_ row: StatusMenuRow) -> Bool {
    guard case .webShareAddress = row else { return false }
    return true
}

func statusMenuSectionHeaderCount(_ rows: [StatusMenuRow]) throws -> Int {
    for row in rows {
        if case .sectionHeader(_, let count) = row { return count }
    }
    throw TestFailure(description: "row plan is missing the Devices section header")
}

func statusMenuTransferCard(
    _ rows: [StatusMenuRow]
) throws -> (rows: [StatusMenuTransferCard], overflowCount: Int) {
    for row in rows {
        if case .transferProgressCard(let shown, let overflow) = row {
            return (shown, overflow)
        }
    }
    throw TestFailure(description: "row plan is missing the transfer progress card")
}

func testEmptySnapshotShowsSearchingAndBroadcast() throws {
    let snapshot = makeStatusMenuSnapshot()
    let rows = StatusMenuRowPlan.rows(for: snapshot)
    let expected: [StatusMenuRow] = [
        .brandHeader(receiveStatusTextKey: snapshot.receiveStatusTextKey),
        .separator,
        .action(.sendClipboard),
        .action(.sendFiles),
        .action(.webShareFiles),
        .action(.webReceive),
        .separator,
        .sectionHeader(textKey: "Devices", count: 0),
        .searchingDevices(cardLayout: [.cardTop]),
        .broadcastRow(isCurrentTarget: false, cardLayout: [.cardBottom]),
        .separator,
        .action(.openSettings),
        .action(.refreshDevices),
        .action(.quit),
        .separator,
        .footer,
    ]
    try expect(
        rows == expected,
        "an empty snapshot must produce exactly the searching + broadcast card, got \(rows)"
    )
}

func testRequestingIndicatorAndTransferCardOrder() throws {
    let card = StatusMenuTransferCard(id: UUID(), isOutgoing: true, peerName: "Pixel 8")
    let snapshot = makeStatusMenuSnapshot(isRequestingInBackground: true, transfersInProgress: [card])
    let rows = StatusMenuRowPlan.rows(for: snapshot)
    try expect(rows[0] == .brandHeader(receiveStatusTextKey: snapshot.receiveStatusTextKey), "the brand header must open the menu")
    try expect(rows[1] == .separator, "a separator must follow the brand header")
    guard case .transferProgressCard(let shown, let overflow) = rows[2] else {
        throw TestFailure(description: "the transfer card must sit directly under the header separator")
    }
    try expect(shown == [card], "the in-flight transfer must pass through to the card row")
    try expect(overflow == 0, "a single transfer must not report overflow")
    try expect(rows[3] == .requestIndicator, "the waiting row must sit under the transfer card")
    try expect(rows[4] == .separator, "the action area must be separated from the head block")
    try expect(rows[5] == .action(.sendClipboard), "the action area must open with the clipboard action")
}

func testTransferRowsCapAtThreeWithOverflow() throws {
    func makeTransfers(_ count: Int) -> [StatusMenuTransferCard] {
        (0..<count).map { StatusMenuTransferCard(id: UUID(), isOutgoing: $0 % 2 == 0, peerName: "peer-\($0)") }
    }
    let fourTransfers = makeTransfers(4)
    let four = try statusMenuTransferCard(
        StatusMenuRowPlan.rows(for: makeStatusMenuSnapshot(transfersInProgress: fourTransfers))
    )
    try expect(four.rows.count == 3, "four parallel transfers must render at most three rows")
    try expect(four.rows == Array(fourTransfers.prefix(3)), "the rendered transfers keep the passed order")
    try expect(four.overflowCount == 1, "four transfers must report one overflow")
    let fiveTransfers = makeTransfers(5)
    let five = try statusMenuTransferCard(
        StatusMenuRowPlan.rows(for: makeStatusMenuSnapshot(transfersInProgress: fiveTransfers))
    )
    try expect(five.rows.count == 3, "five parallel transfers still render three rows")
    try expect(five.overflowCount == 2, "five transfers must report two overflow")
}

func testWebShareActiveReplacesWebReceiveRow() throws {
    for mode in [StatusMenuWebShareMode.share, .receive] {
        let rows = StatusMenuRowPlan.rows(for: makeStatusMenuSnapshot(webShareActive: true, webShareMode: mode))
        try expect(rows.contains(.webShareStatus(mode: mode)), "an active web share must show its status row for mode \(mode)")
        try expect(rows.contains(.stopWebShareAction), "an active web share must offer the stop row")
        try expect(!rows.contains(.action(.webReceive)), "the web receive action must be replaced while sharing is active")
    }
    let inactive = StatusMenuRowPlan.rows(for: makeStatusMenuSnapshot())
    try expect(inactive.contains(.action(.webReceive)), "an inactive web share must keep the web receive action")
    try expect(!inactive.contains(.stopWebShareAction), "no stop row without an active web share")
    try expect(
        !inactive.contains(.webShareStatus(mode: .share)) && !inactive.contains(.webShareStatus(mode: .receive)),
        "no status row without an active web share"
    )
}

func testWebShareAddressRowBetweenStatusAndStop() throws {
    let rows = StatusMenuRowPlan.rows(
        for: makeStatusMenuSnapshot(webShareActive: true, webShareAddress: "http://192.168.1.4:53319")
    )
    guard let statusIndex = rows.firstIndex(of: .webShareStatus(mode: .share)),
          let stopIndex = rows.firstIndex(of: .stopWebShareAction) else {
        throw TestFailure(description: "an active web share must show the status and stop rows")
    }
    try expect(stopIndex == statusIndex + 2, "the address row must be the only row between status and stop")
    try expect(
        rows[statusIndex + 1] == .webShareAddress(address: "http://192.168.1.4:53319", listenError: nil),
        "the address row must carry the full URL verbatim"
    )

    let inactive = StatusMenuRowPlan.rows(
        for: makeStatusMenuSnapshot(webShareAddress: "http://192.168.1.4:53319")
    )
    try expect(
        !inactive.contains(where: isStatusMenuWebShareAddressRow),
        "address data must not surface a row while web share is inactive"
    )

    let failing = StatusMenuRowPlan.rows(
        for: makeStatusMenuSnapshot(
            webShareActive: true,
            webShareAddress: "http://192.168.1.4:53319",
            webShareListenError: "端口被占用"
        )
    )
    try expect(
        failing.contains(.webShareAddress(address: "http://192.168.1.4:53319", listenError: "端口被占用")),
        "a listen error must ride along with the address"
    )
}

func testDeviceCardOrderingAndGroupSeparators() throws {
    let snapshot = makeStatusMenuSnapshot(
        favoriteGroupKeys: ["fav-1"],
        knownGroupKeys: ["known-1", "known-2"],
        deviceGroups: [
            makeStatusMenuGroup(key: "other-1", primaryID: "dev-4", candidates: [makeStatusMenuCandidate(id: "dev-4", actionKey: "act-4")]),
            makeStatusMenuGroup(key: "known-1", primaryID: "dev-2", candidates: [makeStatusMenuCandidate(id: "dev-2", actionKey: "act-2")]),
            makeStatusMenuGroup(key: "fav-1", primaryID: "dev-1", candidates: [makeStatusMenuCandidate(id: "dev-1", actionKey: "act-1")]),
            makeStatusMenuGroup(key: "known-2", primaryID: "dev-3", candidates: [makeStatusMenuCandidate(id: "dev-3", actionKey: "act-3", subtitle: "iPhone 14")]),
        ]
    )
    let rows = StatusMenuRowPlan.rows(for: snapshot)
    let deviceRows = statusMenuDeviceRows(rows)
    try expect(
        deviceRows.map(\.groupKey) == ["fav-1", "known-1", "known-2", "other-1"],
        "device rows must run favorite, known, then other regardless of input order"
    )
    try expect(deviceRows[0].cardLayout.contains(.cardTop), "the favorite row must open the card")
    try expect(!deviceRows[0].cardLayout.contains(.startsGroup), "the card-opening row must not carry a group separator")
    try expect(deviceRows[1].cardLayout.contains(.startsGroup), "the first known row must carry the section separator")
    try expect(!deviceRows[1].cardLayout.contains(.cardTop), "only the card-opening row carries cardTop")
    try expect(!deviceRows[2].cardLayout.contains(.startsGroup), "rows within the known section must not be separated")
    try expect(deviceRows[3].cardLayout.contains(.startsGroup), "the first other row must carry the section separator")
    try expect(!deviceRows[3].cardLayout.contains(.cardBottom), "the last device row must not close the card")
    let headerCount = try statusMenuSectionHeaderCount(rows)
    try expect(headerCount == 4, "the header count must equal the device row count")
    guard let broadcastIndex = rows.firstIndex(where: isStatusMenuBroadcastRow) else {
        throw TestFailure(description: "the broadcast row must always be present")
    }
    try expect(
        rows[broadcastIndex] == .broadcastRow(isCurrentTarget: false, cardLayout: [.cardBottom]),
        "the broadcast row must close the card and reflect the selection state"
    )
    try expect(
        isStatusMenuDeviceRow(rows[broadcastIndex - 1]),
        "the broadcast row must directly follow the last device row with no separator between"
    )
}

func testMultiCandidateGroupExpansion() throws {
    let snapshot = makeStatusMenuSnapshot(
        selectedGroupKeys: ["grp-conf"],
        deviceGroups: [
            makeStatusMenuGroup(
                key: "grp-conf",
                subtitle: "2 devices",
                primaryID: "dev-a",
                candidates: [
                    makeStatusMenuCandidate(id: "dev-a", actionKey: "act-a", subtitle: "iPhone 15"),
                    makeStatusMenuCandidate(id: "dev-b", actionKey: "act-b", subtitle: "iPhone 14"),
                ]
            )
        ]
    )
    let rows = StatusMenuRowPlan.rows(for: snapshot)
    let deviceRows = statusMenuDeviceRows(rows)
    try expect(deviceRows.count == 2, "a multi-candidate group must expand to one row per candidate")
    try expect(deviceRows.allSatisfy { $0.title == "Phone" }, "expanded rows keep the group title")
    try expect(deviceRows[0].subtitle == "iPhone 15", "the first expanded row takes its candidate subtitle")
    try expect(deviceRows[1].subtitle == "iPhone 14", "the second expanded row takes its candidate subtitle")
    try expect(deviceRows.allSatisfy { $0.forgetKey == "grp-conf" }, "every expanded row forgets through the group key")
    try expect(deviceRows[0].actionKey == "act-a", "the primary candidate acts through its own key")
    try expect(deviceRows[1].actionKey == "act-b", "the sibling candidate acts through its own key")
    try expect(deviceRows[0].state == .current, "the primary candidate marks the selected group")
    try expect(deviceRows[1].state == .idle, "the sibling candidate stays idle")
    let conflictHeaderCount = try statusMenuSectionHeaderCount(rows)
    try expect(conflictHeaderCount == 2, "the header count counts expanded rows")

    // 单候选组不分行（多候选判据按候选数，不依赖额外状态位）。
    let singleSnapshot = makeStatusMenuSnapshot(
        deviceGroups: [
            makeStatusMenuGroup(
                key: "grp-single",
                primaryID: "dev-a",
                candidates: [makeStatusMenuCandidate(id: "dev-a", actionKey: "act-a")]
            )
        ]
    )
    let singleRows = statusMenuDeviceRows(StatusMenuRowPlan.rows(for: singleSnapshot))
    try expect(singleRows.count == 1, "a single-candidate group renders exactly one row")
}

func testSearchingRowAppearsOnlyWhenCardIsEmpty() throws {
    let withFavorite = StatusMenuRowPlan.rows(
        for: makeStatusMenuSnapshot(
            favoriteGroupKeys: ["fav-1"],
            deviceGroups: [
                makeStatusMenuGroup(key: "fav-1", primaryID: "dev-1", candidates: [makeStatusMenuCandidate(id: "dev-1", actionKey: "act-1")])
            ]
        )
    )
    try expect(!withFavorite.contains(where: isStatusMenuSearchingRow), "any device row suppresses the searching row")
    try expect(withFavorite.contains(where: isStatusMenuDeviceRow), "the favorite device row must render")
    try expect(
        statusMenuDeviceRows(withFavorite)[0].cardLayout.contains(.cardTop),
        "a lone device row opens the card"
    )

    let emptyRows = StatusMenuRowPlan.rows(for: makeStatusMenuSnapshot())
    try expect(emptyRows.contains(where: isStatusMenuSearchingRow), "an empty device card shows the searching row")
    guard let searchingIndex = emptyRows.firstIndex(where: isStatusMenuSearchingRow) else {
        throw TestFailure(description: "the searching row must be present")
    }
    guard case .searchingDevices(let searchLayout) = emptyRows[searchingIndex] else {
        throw TestFailure(description: "the searching row must expose its card layout")
    }
    try expect(searchLayout.contains(.cardTop), "the searching row opens the card")
    guard let broadcastIndex = emptyRows.firstIndex(where: isStatusMenuBroadcastRow) else {
        throw TestFailure(description: "the broadcast row must stay present in the empty state")
    }
    guard case .broadcastRow(_, let broadcastLayout) = emptyRows[broadcastIndex] else {
        throw TestFailure(description: "the broadcast row must expose its card layout")
    }
    try expect(broadcastLayout.contains(.cardBottom), "the broadcast row always closes the card")
    try expect(
        broadcastIndex == searchingIndex + 1,
        "no separator between the searching row and the broadcast row"
    )
}

func testConnectingAndOfflineRowStates() throws {
    let connecting = statusMenuDeviceRows(
        StatusMenuRowPlan.rows(
            for: makeStatusMenuSnapshot(
                favoriteGroupKeys: ["g-off"],
                knownGroupKeys: ["g-conn"],
                connectingKey: "act-conn",
                deviceGroups: [
                    makeStatusMenuGroup(key: "g-conn", primaryID: "dev-conn", candidates: [makeStatusMenuCandidate(id: "dev-conn", actionKey: "act-conn")]),
                    makeStatusMenuGroup(key: "g-off", primaryID: "dev-off", candidates: [makeStatusMenuCandidate(id: "dev-off", actionKey: "act-off", isOnline: false)]),
                ]
            )
        )
    )
    try expect(
        connecting.first { $0.actionKey == "act-conn" }?.state == .connecting,
        "the connecting key marks that row as connecting"
    )
    let offline = connecting.first { $0.actionKey == "act-off" }
    try expect(offline?.state == .offline, "an offline candidate reports offline")
    try expect(offline?.isFavorite == true, "offline rows still carry the favorite flag")
    try expect(offline?.canForget == false, "an unselected favorite that is not known cannot be forgotten")

    let offlinePriority = statusMenuDeviceRows(
        StatusMenuRowPlan.rows(
            for: makeStatusMenuSnapshot(
                favoriteGroupKeys: ["g-off"],
                selectedGroupKeys: ["g-off"],
                connectingKey: "act-off",
                deviceGroups: [
                    makeStatusMenuGroup(key: "g-off", primaryID: "dev-off", candidates: [makeStatusMenuCandidate(id: "dev-off", actionKey: "act-off", isOnline: false)])
                ]
            )
        )
    )
    try expect(offlinePriority[0].state == .offline, "offline outranks both connecting and current")
    try expect(offlinePriority[0].canForget == true, "a selected favorite row can be forgotten even offline")
    try expect(offlinePriority[0].isFavorite == true, "the favorite flag survives offline")
}

func testCanForgetMatrix() throws {
    let rows = statusMenuDeviceRows(
        StatusMenuRowPlan.rows(
            for: makeStatusMenuSnapshot(
                favoriteGroupKeys: ["fav-1"],
                knownGroupKeys: ["known-1"],
                selectedGroupKeys: ["known-2"],
                deviceGroups: [
                    makeStatusMenuGroup(key: "fav-1", primaryID: "d1", candidates: [makeStatusMenuCandidate(id: "d1", actionKey: "a1")]),
                    makeStatusMenuGroup(key: "known-1", primaryID: "d2", candidates: [makeStatusMenuCandidate(id: "d2", actionKey: "a2")]),
                    makeStatusMenuGroup(key: "known-2", primaryID: "d3", candidates: [makeStatusMenuCandidate(id: "d3", actionKey: "a3")]),
                    makeStatusMenuGroup(key: "other-1", primaryID: "d4", candidates: [makeStatusMenuCandidate(id: "d4", actionKey: "a4")]),
                ]
            )
        )
    )
    let canForgetByKey = Dictionary(uniqueKeysWithValues: rows.map { ($0.groupKey, $0.canForget) })
    try expect(canForgetByKey["fav-1"] == false, "an unselected favorite that is not known cannot be forgotten")
    try expect(canForgetByKey["known-1"] == true, "a known group can be forgotten")
    try expect(canForgetByKey["known-2"] == true, "the selected group can be forgotten")
    try expect(canForgetByKey["other-1"] == false, "an unknown group cannot be forgotten")
    try expect(
        rows.first { $0.groupKey == "fav-1" }?.isFavorite == true,
        "the favorite row carries the favorite flag"
    )
}

func testMultiSelectionCheckmarksCoexist() throws {
    let rows = statusMenuDeviceRows(
        StatusMenuRowPlan.rows(
            for: makeStatusMenuSnapshot(
                selectedGroupKeys: ["g-a", "g-b"],
                deviceGroups: [
                    makeStatusMenuGroup(key: "g-a", primaryID: "d-a", candidates: [makeStatusMenuCandidate(id: "d-a", actionKey: "act-a")]),
                    makeStatusMenuGroup(key: "g-b", primaryID: "d-b", candidates: [makeStatusMenuCandidate(id: "d-b", actionKey: "act-b")]),
                    makeStatusMenuGroup(key: "g-c", primaryID: "d-c", candidates: [makeStatusMenuCandidate(id: "d-c", actionKey: "act-c")]),
                ]
            )
        )
    )
    try expect(
        rows.first { $0.groupKey == "g-a" }?.state == .current,
        "a selected group row must show the checkmark state"
    )
    try expect(
        rows.first { $0.groupKey == "g-b" }?.state == .current,
        "a second selected group row must keep its checkmark (multi-check coexists)"
    )
    try expect(
        rows.first { $0.groupKey == "g-c" }?.state == .idle,
        "an unselected group row must stay idle"
    )

    // 选中的未知组进 known 段（不落 other 段），未选中的保持 other 段——
    // 集合口径下每个选中键独立参与分段。
    let orderedKeys = rows.map(\.groupKey)
    try expect(
        orderedKeys == ["g-a", "g-b", "g-c"],
        "selected groups join the known section ahead of unselected others"
    )
    try expect(
        rows.first { $0.groupKey == "g-a" }?.cardLayout.contains(.cardTop) ?? false,
        "the first selected known row still opens the card"
    )
    try expect(
        rows.last?.cardLayout.contains(.startsGroup) ?? false,
        "the unselected other section still starts with a group separator"
    )
}

func testBroadcastRowSelectedFromSelectionSet() throws {
    func broadcastIsCurrent(_ keys: Set<String>) throws -> Bool {
        let rows = StatusMenuRowPlan.rows(
            for: makeStatusMenuSnapshot(selectedGroupKeys: keys)
        )
        for row in rows where isStatusMenuBroadcastRow(row) {
            guard case .broadcastRow(let isCurrentTarget, _) = row else { continue }
            return isCurrentTarget
        }
        throw TestFailure(description: "the broadcast row must be present for keys \(keys)")
    }
    let broadcastAlone = try broadcastIsCurrent(["broadcast"])
    try expect(
        broadcastAlone,
        "a set holding the broadcast key must check the broadcast row"
    )
    let broadcastMixed = try broadcastIsCurrent(["broadcast", "g-a"])
    try expect(
        broadcastMixed,
        "a set holding broadcast alongside devices must still check the broadcast row"
    )
    let deviceOnly = try broadcastIsCurrent(["g-a"])
    try expect(
        !deviceOnly,
        "a device-only set must leave the broadcast row unchecked"
    )
    let emptySelection = try broadcastIsCurrent([])
    try expect(
        !emptySelection,
        "an empty set must leave the broadcast row unchecked"
    )
}

func testEmptySelectionHasNoCheckmarks() throws {
    let rows = statusMenuDeviceRows(
        StatusMenuRowPlan.rows(
            for: makeStatusMenuSnapshot(
                deviceGroups: [
                    makeStatusMenuGroup(key: "g-a", primaryID: "d-a", candidates: [makeStatusMenuCandidate(id: "d-a", actionKey: "act-a")])
                ]
            )
        )
    )
    try expect(
        rows.allSatisfy { $0.state != .current },
        "an empty selection must not mark any device row current"
    )
}

func testQueuedTransferRowsCarryState() throws {
    let queuedCard = StatusMenuTransferCard(id: UUID(), isOutgoing: true, peerName: "Pixel 8", isQueued: true)
    let activeCard = StatusMenuTransferCard(id: UUID(), isOutgoing: false, peerName: "iPhone 15", isQueued: false)
    let (rows, overflow) = try statusMenuTransferCard(
        StatusMenuRowPlan.rows(
            for: makeStatusMenuSnapshot(transfersInProgress: [queuedCard, activeCard])
        )
    )
    try expect(
        rows == [queuedCard, activeCard],
        "queued rows must pass through to the card with id/direction/peer/queued state intact"
    )
    try expect(overflow == 0, "two transfers fit the card without overflow")
    try expect(
        rows.first?.isQueued == true,
        "the queued card must report its queued state"
    )
}

func testTransferCardOverflowCountsQueuedRows() throws {
    let cards = [
        StatusMenuTransferCard(id: UUID(), isOutgoing: true, peerName: "peer-1", isQueued: true),
        StatusMenuTransferCard(id: UUID(), isOutgoing: true, peerName: "peer-2", isQueued: false),
        StatusMenuTransferCard(id: UUID(), isOutgoing: false, peerName: "peer-3", isQueued: true),
        StatusMenuTransferCard(id: UUID(), isOutgoing: false, peerName: "peer-4", isQueued: false),
    ]
    let (rows, overflow) = try statusMenuTransferCard(
        StatusMenuRowPlan.rows(for: makeStatusMenuSnapshot(transfersInProgress: cards))
    )
    try expect(rows.count == 3, "queued rows count toward the row cap")
    try expect(overflow == 1, "queued rows count toward the overflow aggregate at the card tail")
    try expect(
        rows.contains { $0.isQueued },
        "the rendered set keeps the queued state visible"
    )
}

func testSendTargetSummaryPresentation() throws {
    let groups = [
        makeStatusMenuGroup(key: "g-a", title: "Alice's iPhone", primaryID: "d-a", candidates: [makeStatusMenuCandidate(id: "d-a", actionKey: "act-a")]),
        makeStatusMenuGroup(key: "g-b", title: "Bob's iPad", primaryID: "d-b", candidates: [makeStatusMenuCandidate(id: "d-b", actionKey: "act-b")]),
    ]

    // 空集合：无摘要（发送动作行不显示副标题）。
    try expect(
        StatusMenuRowPlan.sendTargetSummary(
            selectedGroupKeys: [],
            broadcastKey: "broadcast",
            onlineGroups: groups
        ) == .hidden,
        "an empty selection must hide the send target summary"
    )

    // 单台：直接呈现该组标题（不走插值键）。
    try expect(
        StatusMenuRowPlan.sendTargetSummary(
            selectedGroupKeys: ["g-a"],
            broadcastKey: "broadcast",
            onlineGroups: groups
        ) == .singleDevice("Alice's iPhone"),
        "a sole selected device must present the device title"
    )

    // 多台：N 台设备（N=选中且在线的组数）。
    try expect(
        StatusMenuRowPlan.sendTargetSummary(
            selectedGroupKeys: ["g-a", "g-b"],
            broadcastKey: "broadcast",
            onlineGroups: groups
        ) == .deviceCount(2),
        "multiple selected devices must present the device count"
    )

    // 集合含 broadcast：N=在线组数（全选口径）。
    try expect(
        StatusMenuRowPlan.sendTargetSummary(
            selectedGroupKeys: ["broadcast"],
            broadcastKey: "broadcast",
            onlineGroups: groups
        ) == .deviceCount(2),
        "a broadcast selection must count every online group"
    )

    // 选中键全部不在线：无可发目标，隐藏摘要。
    try expect(
        StatusMenuRowPlan.sendTargetSummary(
            selectedGroupKeys: ["g-a"],
            broadcastKey: "broadcast",
            onlineGroups: []
        ) == .hidden,
        "a selection with no online targets must hide the summary"
    )
}

func testStatusItemSilhouetteTemplateImage() throws {
    // 几何保真：1024 口径回到定稿 SVG 源坐标（y 向下翻转 y 向上、组平
    // 移 translate(0 -20) 并入）；两翼共用鼻尖、各为三角。
    let full = StatusItemSilhouette.wingPolygons(inCanvasSide: 1024)
    try expect(full.top.count == 3 && full.bottom.count == 3, "each wing must stay a triangle")
    let expectedTop = [CGPoint(x: 872, y: 892), CGPoint(x: 128, y: 460), CGPoint(x: 441, y: 344)]
    let expectedBottom = [CGPoint(x: 872, y: 892), CGPoint(x: 463, y: 328), CGPoint(x: 596, y: 156)]
    for (actual, expected) in zip(full.top, expectedTop) {
        try expect(
            abs(actual.x - expected.x) < 0.001 && abs(actual.y - expected.y) < 0.001,
            "top wing vertex (\(actual.x), \(actual.y)) must match the SVG source (\(expected.x), \(expected.y))"
        )
    }
    for (actual, expected) in zip(full.bottom, expectedBottom) {
        try expect(
            abs(actual.x - expected.x) < 0.001 && abs(actual.y - expected.y) < 0.001,
            "bottom wing vertex (\(actual.x), \(actual.y)) must match the SVG source (\(expected.x), \(expected.y))"
        )
    }

    // 18pt 口径：全部顶点落画布内，机身跨幅占满画布大部（等比 1024→18）。
    let small = StatusItemSilhouette.wingPolygons()
    let allPoints = small.top + small.bottom
    for point in allPoints {
        try expect(
            point.x >= 0 && point.x <= 18 && point.y >= 0 && point.y <= 18,
            "scaled vertex (\(point.x), \(point.y)) must stay inside the 18pt canvas"
        )
    }
    let xSpan = allPoints.map(\.x).max()! - allPoints.map(\.x).min()!
    let ySpan = allPoints.map(\.y).max()! - allPoints.map(\.y).min()!
    try expect(xSpan >= 12 && ySpan >= 12, "the plane body must span the canvas, got \(xSpan)x\(ySpan)")

    // 模板图：18pt 画布、模板标志（系统明暗着色入口）、@2x 36px 位图、
    // 机翼顶点像素落位（rep 首行为顶：鼻尖右上、左翼尖左侧、尾尖下方）。
    let image = StatusItemSilhouette.templateImage()
    try expect(image.size.width == 18 && image.size.height == 18, "canvas must stay 18pt")
    try expect(image.isTemplate, "the silhouette must be a template image for system tinting")
    guard let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first else {
        throw TestFailure(description: "the silhouette must carry a baked bitmap rep")
    }
    try expect(
        rep.pixelsWide == 36 && rep.pixelsHigh == 36,
        "bitmap must bake at 2x (36px), got \(rep.pixelsWide)x\(rep.pixelsHigh)"
    )

    var opaqueCount = 0
    var noseRegionHit = false
    var leftTipRegionHit = false
    var tailRegionHit = false
    for x in 0..<36 {
        for y in 0..<36 {
            guard (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 else { continue }
            opaqueCount += 1
            if (22...32).contains(x), (2...14).contains(y) { noseRegionHit = true }
            if (1...11).contains(x), (15...26).contains(y) { leftTipRegionHit = true }
            if (16...26).contains(x), (24...34).contains(y) { tailRegionHit = true }
        }
    }
    try expect(
        opaqueCount > 150 && opaqueCount < 400,
        "the plane body must render a visible mass, got \(opaqueCount) opaque pixels"
    )
    try expect(noseRegionHit, "wing pixels missing around the nose (top-right region)")
    try expect(leftTipRegionHit, "wing pixels missing around the left tip region")
    try expect(tailRegionHit, "wing pixels missing around the tail region (bottom)")
}

func testDeviceRowTitleWidthClampingAndMetrics() throws {
    // 夹逼口径：ceil 上取整、118 上限、1 下限。
    try expect(
        DeviceRowTitleWidth.frameWidth(forMeasuredWidth: 0) == 1,
        "zero measurements must clamp to the 1pt floor"
    )
    try expect(
        DeviceRowTitleWidth.frameWidth(forMeasuredWidth: -5) == 1,
        "negative measurements must clamp to the 1pt floor"
    )
    try expect(
        DeviceRowTitleWidth.frameWidth(forMeasuredWidth: 39.5) == 40,
        "fractional measurements must round up to whole points"
    )
    try expect(
        DeviceRowTitleWidth.frameWidth(forMeasuredWidth: 117.3)
            == DeviceRowTitleWidth.maximumWidth,
        "measurements just under the cap must round up to it"
    )
    try expect(
        DeviceRowTitleWidth.frameWidth(forMeasuredWidth: 500)
            == DeviceRowTitleWidth.maximumWidth,
        "over-long titles must clamp to the maximum width"
    )

    // 渲染口径探针（与 DeviceMenuItemView 同口径：NSTextField(labelWithString:)
    // + 13pt medium 系统字体 + cell.cellSize(forBounds: ∞)）。NSTextFieldCell
    // 绘制含 4pt 水平内边距（实证：cellSize 宽 = 字面度量宽 + 4，即
    // DeviceRowTitleWidth.cellHorizontalPadding）：帧宽必须盖住含内边距的
    // cellSize 整宽，否则有效文本宽 = 帧宽 − 4 不足字面度量宽，短名被
    // byTruncatingTail 截断（“Admin”→“Ad…”）。字体度量随系统版本浮动，
    // 按量级与内边距关系断言。NSTextField/NSCell 属 MainActor 隔离 API、
    // NSFont 非 Sendable——字面与渲染两种度量在主执行器闭包内完成后取
    // 回数值（自测由 top-level 主线程序驱动，认领必然成立）；cell 不可
    // 用时按字面度量 + 内边距折算（与视图回退路径同口径）。
    func titleWidths(of title: String) -> (literal: CGFloat, rendered: CGFloat) {
        MainActor.assumeIsolated {
            let titleFont = NSFont.systemFont(ofSize: 13, weight: .medium)
            let literalWidth = (title as NSString).size(withAttributes: [.font: titleFont]).width
            let label = NSTextField(labelWithString: title)
            label.font = titleFont
            guard let cell = label.cell else {
                return (literalWidth, literalWidth + DeviceRowTitleWidth.cellHorizontalPadding)
            }
            let renderedWidth = cell.cellSize(
                forBounds: NSRect(
                    x: 0,
                    y: 0,
                    width: CGFloat.greatestFiniteMagnitude,
                    height: CGFloat.greatestFiniteMagnitude
                )
            ).width
            return (literalWidth, renderedWidth)
        }
    }

    let adminWidths = titleWidths(of: "Admin")
    let adminRendered = adminWidths.rendered
    try expect(
        adminRendered > 35 && adminRendered < 55,
        "\"Admin\" should measure around 43pt (literal text + 4pt cell padding) at 13pt medium, got \(adminRendered)"
    )
    try expect(
        abs(adminRendered - (adminWidths.literal + DeviceRowTitleWidth.cellHorizontalPadding)) <= 1,
        "the cell-measured width must equal the literal text width plus the 4pt NSTextFieldCell horizontal padding"
    )
    let adminFrame = DeviceRowTitleWidth.frameWidth(forMeasuredWidth: adminRendered)
    try expect(
        adminFrame == ceil(adminRendered),
        "the Admin title must keep its rounded-up cell-measured width (44 on current metrics)"
    )
    try expect(
        adminFrame >= adminRendered,
        "the frame width must cover the full cell-measured width so short names never truncate"
    )
    try expect(
        adminFrame < DeviceRowTitleWidth.maximumWidth,
        "\"Admin\" must stay far below the truncation cap"
    )

    let longTitle = "Admin MacBook Pro Studio Display Xtra Long Device Name"
    let longRendered = titleWidths(of: longTitle).rendered
    try expect(
        longRendered > DeviceRowTitleWidth.maximumWidth,
        "the over-long title must actually measure past the cap"
    )
    try expect(
        DeviceRowTitleWidth.frameWidth(forMeasuredWidth: longRendered)
            == DeviceRowTitleWidth.maximumWidth,
        "over-long titles must clamp to the maximum width and truncate"
    )

    // 空标题：字面度量宽为零，渲染口径只剩单元格内边距本身；1pt 下限
    // 托底由上方纯函数夹逼用例覆盖。
    let emptyWidths = titleWidths(of: "")
    try expect(
        emptyWidths.literal == 0,
        "the empty title must measure zero literally"
    )
    try expect(
        abs(emptyWidths.rendered - DeviceRowTitleWidth.cellHorizontalPadding) <= 1,
        "the empty title's rendered width must be just the cell padding"
    )
}

func testDeviceRowSubmenuActionPlan() throws {
    // 行模型全矩阵（isFavorite × canForget 四组合）：断言语义 kind——
    // 文案由 app 渲染层查本地化表产出行，不进自测。
    // 首项恒为切换选择；收藏项随 isFavorite 翻转（未收藏 → favorite、
    // 已收藏 → unfavorite，二者互斥）；移除设备恒在场（用户显式动作，
    // 在线/离线、可忘记与否均不设限）；canForget 为 false 时项集合不
    // 含忘记设备；项集合总数随组合正确（无忘记项 3 项、有忘记项 4 项）。
    let unfavoredForgettable = DeviceRowSubmenuAction.plan(isFavorite: false, canForget: true)
    try expect(
        unfavoredForgettable == [.toggleSelection, .favorite, .removeDevice, .forgetDevice],
        "an unfavored forgettable row plans toggle-selection, favorite, remove-device, then forget-device"
    )
    let unfavoredProtected = DeviceRowSubmenuAction.plan(isFavorite: false, canForget: false)
    try expect(
        unfavoredProtected == [.toggleSelection, .favorite, .removeDevice],
        "an unfavored row that cannot be forgotten drops the forget-device action only"
    )
    let favoredForgettable = DeviceRowSubmenuAction.plan(isFavorite: true, canForget: true)
    try expect(
        favoredForgettable == [.toggleSelection, .unfavorite, .removeDevice, .forgetDevice],
        "a favored forgettable row plans toggle-selection, unfavorite, remove-device, then forget-device"
    )
    let favoredProtected = DeviceRowSubmenuAction.plan(isFavorite: true, canForget: false)
    try expect(
        favoredProtected == [.toggleSelection, .unfavorite, .removeDevice],
        "a favored row that cannot be forgotten drops the forget-device action only"
    )

    // 首项与项数对四组合逐一遍历断言（防任一组合漂移）。
    for isFavorite in [false, true] {
        for canForget in [false, true] {
            let plan = DeviceRowSubmenuAction.plan(isFavorite: isFavorite, canForget: canForget)
            try expect(
                plan.first == .toggleSelection,
                "the first submenu action is always toggle-selection"
            )
            try expect(
                plan.count == (canForget ? 4 : 3),
                "the submenu holds 3 actions without forget-device and 4 with it"
            )
            try expect(
                plan.contains(isFavorite ? .unfavorite : .favorite),
                "the favorite action must flip with isFavorite"
            )
            try expect(
                !plan.contains(isFavorite ? .favorite : .unfavorite),
                "the flipped-out favorite action must be absent"
            )
            try expect(
                plan.contains(.removeDevice),
                "remove-device must be available on every row regardless of state"
            )
            try expect(
                plan.contains(.forgetDevice) == canForget,
                "forget-device presence must match canForget exactly"
            )
        }
    }
}


func testEntranceMotionGateMatrix() throws {
    // 入场动效调度判据（SettingsEntranceMotionGate 单源）四象限：任一
    // 命中（reduceMotion 开或特效关）即不调度入场动画——blur 零产生、
    // 入场宿主 task 早退不投递 settle 通知。
    try expect(
        SettingsEntranceMotionGate.isEntranceAnimationEnabled(
            reduceMotion: false, effectsEnabled: true
        ),
        "reduceMotion off with effects on must schedule the entrance animation"
    )
    try expect(
        !SettingsEntranceMotionGate.isEntranceAnimationEnabled(
            reduceMotion: true, effectsEnabled: true
        ),
        "system reduce-motion must disable the entrance animation even with effects on"
    )
    try expect(
        !SettingsEntranceMotionGate.isEntranceAnimationEnabled(
            reduceMotion: false, effectsEnabled: false
        ),
        "effects disabled must disable the entrance animation even with reduce-motion off"
    )
    try expect(
        !SettingsEntranceMotionGate.isEntranceAnimationEnabled(
            reduceMotion: true, effectsEnabled: false
        ),
        "both gates closed must keep the entrance animation off"
    )
}

func testEntranceRasterizationLifecycleMatrix() throws {
    // 栅格化生命周期 v3 时序（SettingsEntranceRasterizationPolicy 单源）：
    // 开窗首帧静态树栅格（show→true，治 live 首渲卡死；关态即终态）；
    // 开态约 0.3 秒后转 live 动画期（animationLive→false）；换页进
    // live 提交串（change→false，深浅与开关同路——true×换页提交串的
    // 全窗重栅风暴直通形态已回退）；恢复收敛一次栅格化：settle 事件
    // （开态动画终）或静态静默届满（quiesced，关态换页唯一恢复路径）。
    // effectsEnabled 不差异化目标值（开关只影响控制器调度层的事件可
    // 达性）——两态无差别钉死防回归。
    for effectsEnabled in [false, true] {
        try expect(
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .windowWillShow, effectsEnabled: effectsEnabled
            ),
            "showing the window must rasterize the static first frame (both effect states)"
        )
        try expect(
            !SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .entranceAnimationLive, effectsEnabled: effectsEnabled
            ),
            "the live animation phase must commit frames without rasterization"
        )
        try expect(
            !SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .pageWillChange, effectsEnabled: effectsEnabled
            ),
            "changing the page must run the live commit streak (true across a page-change streak is the re-raster storm)"
        )
        try expect(
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .entranceDidSettle, effectsEnabled: effectsEnabled
            ),
            "the settle notification must restore rasterization"
        )
        try expect(
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: .entranceQuiesced, effectsEnabled: effectsEnabled
            ),
            "the static-settle timer must restore rasterization (the only recovery path with effects off)"
        )
    }

    // 判别键注入象限：debugForceRasterization 开启时无视事件与特效恒
    // true（复测三形态交叉定位的 A 形态）。
    for event in [SettingsEntranceRasterizationPolicy.Event.windowWillShow,
                  .entranceAnimationLive, .pageWillChange, .entranceDidSettle,
                  .entranceQuiesced] {
        for effectsEnabled in [false, true] {
            try expect(
                SettingsEntranceRasterizationPolicy.targetRasterization(
                    for: event, effectsEnabled: effectsEnabled, debugForceRasterization: true
                ),
                "the debug force key must override every quadrant to true"
            )
        }
    }

    // 生命周期序列矩阵（观测桩口径：按事件序记录栅格化目标值序列）。
    // ON（特效开）开窗：首帧栅格 → live 动画期 → settle 恢复。
    let onOpen: [SettingsEntranceRasterizationPolicy.Event] = [
        .windowWillShow, .entranceAnimationLive, .entranceDidSettle,
    ]
    // ON 开窗极早 settle 竞争：settle 先到即取消 live 转换定时，目标值
    // 序列只含 show→settle（恒 true）。
    let onOpenSettleFirst: [SettingsEntranceRasterizationPolicy.Event] = [
        .windowWillShow, .entranceDidSettle,
    ]
    // ON 换页：live 串 → settle 兜底恢复。
    let onPageChange: [SettingsEntranceRasterizationPolicy.Event] = [
        .windowWillShow, .entranceAnimationLive, .entranceDidSettle,
        .pageWillChange, .entranceDidSettle,
    ]
    // OFF（特效关）开窗：首帧栅格即终态（无转换无 settle）。
    let offOpen: [SettingsEntranceRasterizationPolicy.Event] = [
        .windowWillShow,
    ]
    // OFF 换页：live 串 → 静默恢复定时。
    let offPageChange: [SettingsEntranceRasterizationPolicy.Event] = [
        .windowWillShow, .pageWillChange, .entranceQuiesced,
    ]
    // OFF 连续换页：换页重置在途静默恢复定时，最终一笔恢复。
    let offRapidPageChanges: [SettingsEntranceRasterizationPolicy.Event] = [
        .pageWillChange, .pageWillChange, .entranceQuiesced,
    ]

    let sequences: [(events: [SettingsEntranceRasterizationPolicy.Event], effectsOn: Bool, expected: [Bool])] = [
        (onOpen, true, [true, false, true]),
        (onOpenSettleFirst, true, [true, true]),
        (onPageChange, true, [true, false, true, false, true]),
        (offOpen, false, [true]),
        (offPageChange, false, [true, false, true]),
        (offRapidPageChanges, false, [false, false, true]),
    ]
    for sequence in sequences {
        let observed = sequence.events.map {
            SettingsEntranceRasterizationPolicy.targetRasterization(
                for: $0, effectsEnabled: sequence.effectsOn
            )
        }
        try expect(
            observed == sequence.expected,
            "rasterization sequence must be \(sequence.expected) for events \(sequence.events) effectsOn=\(sequence.effectsOn) (got \(observed))"
        )
    }
}

let tests: [(String, () async throws -> Void)] = [
    ("relativeActivityTimeLabels", testRelativeActivityTimeLabels),
    ("nextRelativeActivityRefreshDate", testNextRelativeActivityRefreshDate),
    ("connectionHealthUsesOnlyLiveState", testConnectionHealthUsesOnlyLiveState),
    ("transferFileClassificationMatchesAndroidTaxonomy", testTransferFileClassificationMatchesAndroidTaxonomy),
    ("deviceRowHitTestingTargetsAndEnablement", testDeviceRowHitTestingTargetsAndEnablement),
    ("fileLogStoreRotationPastThreshold", testFileLogStoreRotationPastThreshold),
    ("fileLogStoreSizeReadReflectsAppends", testFileLogStoreSizeReadReflectsAppends),
    ("fileLogStoreExpiresStaleArchivesByModificationDate", testFileLogStoreExpiresStaleArchivesByModificationDate),
    ("userActionLogGateControlsPersist", testUserActionLogGateControlsPersist),
    ("statusMenuEmptySnapshotShowsSearchingAndBroadcast", testEmptySnapshotShowsSearchingAndBroadcast),
    ("statusMenuRequestingIndicatorAndTransferCardOrder", testRequestingIndicatorAndTransferCardOrder),
    ("statusMenuTransferRowsCapAtThreeWithOverflow", testTransferRowsCapAtThreeWithOverflow),
    ("statusMenuWebShareActiveReplacesWebReceiveRow", testWebShareActiveReplacesWebReceiveRow),
    ("statusMenuWebShareAddressRowBetweenStatusAndStop", testWebShareAddressRowBetweenStatusAndStop),
    ("statusMenuDeviceCardOrderingAndGroupSeparators", testDeviceCardOrderingAndGroupSeparators),
    ("statusMenuMultiCandidateGroupExpansion", testMultiCandidateGroupExpansion),
    ("statusMenuSearchingRowAppearsOnlyWhenCardIsEmpty", testSearchingRowAppearsOnlyWhenCardIsEmpty),
    ("statusMenuConnectingAndOfflineRowStates", testConnectingAndOfflineRowStates),
    ("statusMenuCanForgetMatrix", testCanForgetMatrix),
    ("statusMenuMultiSelectionCheckmarksCoexist", testMultiSelectionCheckmarksCoexist),
    ("statusMenuBroadcastRowSelectedFromSelectionSet", testBroadcastRowSelectedFromSelectionSet),
    ("statusMenuEmptySelectionHasNoCheckmarks", testEmptySelectionHasNoCheckmarks),
    ("statusMenuSendTargetSummaryPresentation", testSendTargetSummaryPresentation),
    ("statusMenuQueuedTransferRowsCarryState", testQueuedTransferRowsCarryState),
    ("statusMenuTransferCardOverflowCountsQueuedRows", testTransferCardOverflowCountsQueuedRows),
    ("deviceRowTitleWidthClampingAndMetrics", testDeviceRowTitleWidthClampingAndMetrics),
    ("deviceRowSubmenuActionPlan", testDeviceRowSubmenuActionPlan),
    ("statusItemSilhouetteTemplateImage", testStatusItemSilhouetteTemplateImage),
    ("entranceMotionGateMatrix", testEntranceMotionGateMatrix),
    ("entranceRasterizationLifecycleMatrix", testEntranceRasterizationLifecycleMatrix),
]

do {
    for (name, test) in tests {
        do {
            try await test()
        } catch {
            throw TestFailure(description: "\(name): \(error)")
        }
    }
    print("AirLaneConsoleSupportSelfTests passed")
} catch {
    fputs("AirLaneConsoleSupportSelfTests failed: \(error)\n", stderr)
    exit(1)
}
