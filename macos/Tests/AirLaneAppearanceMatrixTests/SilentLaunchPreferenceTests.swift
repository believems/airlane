import AppKit
import Foundation
import Testing
@testable import AirLane

/// 静默启动偏好门面回归（特效门面同构）：无值默认开、显式关生效、
/// 清值回落开；键族一致性；announce DTO 的 port 字段回写（备选端口生
/// 效后对端按宣告端口直连——port 字段编码语义钉死）；传输监听备选候
/// 选序（与子网探测序对齐 + 随机高位一次取值 + 去重）。偏好读写落测
/// 试进程自身的 bundle 域；静默键以套件级初值快照存/还原，串行执行
/// 防键并发互踩。
@MainActor
@Suite(.serialized)
final class AirLaneSilentLaunchPreferenceTests {

    /// 套件进入前的静默键初值快照（NSNumber?：Bool 存储形态的
    /// Sendable 快照），deinit 统一还原。nonisolated：deinit 是非隔离
    /// 上下文。
    private nonisolated static let suiteEntrySilentObject: NSNumber? = UserDefaults.standard.object(
        forKey: AirLaneSilentLaunchPreference.preferenceKey
    ) as? NSNumber

    init() {
        _ = Self.suiteEntrySilentObject
    }

    deinit {
        let entryObject = Self.suiteEntrySilentObject
        if let entryObject {
            UserDefaults.standard.set(entryObject, forKey: AirLaneSilentLaunchPreference.preferenceKey)
        } else {
            UserDefaults.standard.removeObject(forKey: AirLaneSilentLaunchPreference.preferenceKey)
        }
    }

    // MARK: - 存储三态矩阵（默认开）

    @Test
    func unsetStorageDefaultsToSilent() {
        UserDefaults.standard.removeObject(forKey: AirLaneSilentLaunchPreference.preferenceKey)
        #expect(
            AirLaneSilentLaunchPreference.effectiveValue == true,
            "无值须默认开：冷启动纯菜单栏形态是定档现状，不得因显式关的存在漂移"
        )
    }

    @Test
    func explicitTrueStaysSilent() {
        AirLaneSilentLaunchPreference.setUserValue(true)
        #expect(
            AirLaneSilentLaunchPreference.effectiveValue == true,
            "显式开须生效开（无值与显式开同态，存在性仅区分显式关）"
        )
        #expect(AirLaneSilentLaunchPreference.hasUserValue == true)
    }

    @Test
    func explicitFalseShowsWindowOnLaunch() {
        AirLaneSilentLaunchPreference.setUserValue(false)
        #expect(
            AirLaneSilentLaunchPreference.effectiveValue == false,
            "显式关须生效关：启动序列尾部直显设置窗的唯一触发判据"
        )
    }

    @Test
    func clearingValueFallsBackToSilent() {
        AirLaneSilentLaunchPreference.setUserValue(false)
        AirLaneSilentLaunchPreference.resetToSmartDefault()
        #expect(
            AirLaneSilentLaunchPreference.hasUserValue == false,
            "清值须移除存储键"
        )
        #expect(
            AirLaneSilentLaunchPreference.effectiveValue == true,
            "清值后须回落默认开"
        )
    }

    @Test
    func resolveMatrixWithInjectedDefault() {
        #expect(
            AirLaneSilentLaunchPreference.resolveEffectiveValue(storedObject: nil, smartDefault: true),
            "无值取注入默认 true"
        )
        #expect(
            !AirLaneSilentLaunchPreference.resolveEffectiveValue(storedObject: false as NSNumber, smartDefault: true),
            "显式关覆盖注入默认 true"
        )
        #expect(
            AirLaneSilentLaunchPreference.resolveEffectiveValue(storedObject: true as NSNumber, smartDefault: false),
            "显式开覆盖注入默认 false"
        )
        #expect(
            AirLaneSilentLaunchPreference.resolveEffectiveValue(storedObject: "neon" as NSString, smartDefault: true),
            "非 Bool 形态回落注入默认"
        )
    }

    @Test
    func preferenceKeySharesAirLaneUIFamilyNamespace() {
        #expect(
            AirLaneSilentLaunchPreference.preferenceKey == "airlane.ui.silent-launch.v1",
            "静默启动键须在 airlane.ui.*.v1 族内（appearance/effects 同族）"
        )
    }

    @Test
    func snapshotEqualityTracksSilentLaunchField() {
        let base = makeSnapshot(silentLaunchEnabled: true)
        #expect(
            base == makeSnapshot(silentLaunchEnabled: true),
            "silentLaunchEnabled 等值的两份快照须判等：等值不重发刷新的合并机制依赖 Equatable 精确"
        )
        #expect(
            base != makeSnapshot(silentLaunchEnabled: false),
            "silentLaunchEnabled 差异须判不等：漏判会让开关切换不驱动设置行刷新"
        )
    }

    private func makeSnapshot(silentLaunchEnabled: Bool) -> AirLaneSettingsSnapshot {
        AirLaneSettingsSnapshot(
            clipboardSyncEnabled: false,
            screenshotSyncEnabled: false,
            launchAtLoginEnabled: false,
            compatibilityModeEnabled: false,
            effectsEnabled: false,
            effectsSource: .smartDefault,
            silentLaunchEnabled: silentLaunchEnabled,
            discoveredDeviceCount: 0,
            rememberedDeviceCount: 0,
            isDiscoveryRefreshing: false,
            discoveryRefreshSummary: "",
            selectedTargetTitle: "",
            selectedTargetSubtitle: "",
            selectedTargetIsBroadcast: false,
            canSendToSelectedTarget: false,
            protocolLabel: "",
            fingerprintSuffix: "",
            currentVersion: "",
            nearbyDevices: [],
            healthTitle: "",
            healthDetail: "",
            healthTone: .good,
            preflightSummary: "",
            recentActivities: [],
            activeTransfers: [],
            sentHistory: [],
            receivedHistory: [],
            receivePolicy: "",
            notificationsEnabled: false,
            incomingRequestNotificationsEnabled: false,
            transferResultNotificationsEnabled: false,
            clipboardSyncNotificationsEnabled: false,
            webShareNotificationsEnabled: false,
            operationLogEnabled: false,
            notificationAuthorizationDenied: false,
            pinEnabled: false,
            receiverPinStatus: .notSet,
            downloadDestination: "",
            mediaDestination: "",
            screenshotWatchFolder: "",
            screenshotWatcherStatus: "",
            screenshotExcludeNamePatterns: [],
            historyLimitPerDirection: 0,
            manualPeers: [],
            trustedPeers: [],
            rememberedPins: [],
            isPeerPinStorageAvailable: true,
            webShare: AirLaneWebShareSummary(),
            transferListenError: nil,
            diagnostics: [],
            diagnosticsUpdatedAt: nil,
            logTail: []
        )
    }
}

/// 传输监听备选候选序与 announce DTO port 回写回归：候选序钉死
/// 53318→53319→53317（与子网探测序一致，对端探测路径最短）+ 随机高位
/// 一次取值（去重防撞前三候选）；MulticastDto 的 port 字段编码语义
/// 钉死（协议宣告值，对端直连依据）。
@Suite
final class AirLaneTransferListenPortAnnouncementTests {

    @Test
    func candidateListenPortsMatchProbeOrderPlusRandomHighPort() {
        let ports = HTTPTransferServer.candidateListenPorts(randomHighPort: 54000)
        #expect(
            Array(ports.prefix(3)) == [53318, 53319, 53317],
            "候选前三须与子网探测序一致（53318→53319→53317）：对端探测与本地备选同序可保探测路径最短"
        )
        #expect(
            ports.last == 54000,
            "注入随机位须保留在末位（一次随机重试，不做扫描）"
        )
        #expect(
            ports.count == 4,
            "候选总数为四个（三个固定 + 一个随机高位）"
        )
    }

    @Test
    func candidateListenPortsDeduplicateRandomCollision() {
        let ports = HTTPTransferServer.candidateListenPorts(randomHighPort: 53317)
        #expect(
            ports.count == 3,
            "随机位撞固定候选时去重（不重复重试同端口）"
        )
    }

    @Test
    func candidateListenPortsPreferDeclaredPortFirst() {
        // 首选位=构造声明端口（测试专用高位端口直达，候选链只在首选
        // 位失败后走固定序）；声明端口撞固定候选时去重保序。
        let preferred = HTTPTransferServer.candidateListenPorts(
            randomHighPort: 54000,
            preferredPort: 55123
        )
        #expect(
            preferred.first == 55123,
            "构造声明端口须为首选位（实际监听端口与构造声明一致）"
        )
        #expect(
            Array(preferred.dropFirst().prefix(3)) == [53318, 53319, 53317],
            "首选位之后固定序保持探测对偶序不变"
        )

        let deduplicated = HTTPTransferServer.candidateListenPorts(
            randomHighPort: 54000,
            preferredPort: 53319
        )
        #expect(
            deduplicated.first == 53319,
            "声明端口撞固定候选时去重（首选位不重复）"
        )
        #expect(
            deduplicated == [53319, 53318, 53317, 54000],
            "去重后候选序须保持（声明位先行 + 固定序 + 随机高位末位）"
        )
    }

    @Test
    func randomHighPortStaysInDynamicRange() {
        for _ in 0..<64 {
            let highPort = HTTPTransferServer.candidateListenPorts().last!
            #expect(
                (49152...65535).contains(highPort),
                "随机高位须落在 IANA 动态段 49152-65535"
            )
        }
    }

    @Test
    func allListenPortsUnavailableStateIsStableTerminalMarker() {
        // 全耗尽终态串单源钉死：main 侧 banner 二形分类（端口占用 vs
        // 其他失败）按 listenerState 对本常量判定——值形态漂移会让非
        // 端口错误终态被误分类成端口占用、指引文案错档。
        #expect(
            HTTPTransferServer.allListenPortsUnavailableState
                == "failed: all listen port candidates unavailable",
            "全耗尽终态串须与 main 侧判定常量同值（单源）"
        )
        #expect(
            HTTPTransferServer.allListenPortsUnavailableState.hasPrefix("failed:"),
            "终态串须落在 failed 前缀族内（main 侧终态判定入口）"
        )
    }

    @Test
    func multicastDtoEncodesAnnouncedPort() throws {
        let dto = MulticastDto(
            alias: "Mac",
            version: "2.2",
            deviceModel: "macOS",
            deviceType: "desktop",
            fingerprint: "AA:BB",
            macAddress: nil,
            port: 53319,
            protocolType: .https,
            download: true,
            announcement: true,
            announce: true
        )
        let data = try JSONEncoder().encode(dto)
        let decoded = try JSONDecoder().decode(MulticastDto.self, from: data)
        #expect(
            decoded.port == 53319,
            "announce DTO 的 port 字段须按实际监听端口编码往返（备选生效后对端直连依据）"
        )

        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(
            object?["port"] as? Int == 53319,
            "port 字段名在 JSON 层不得漂移（协议 wire 格式）"
        )
        #expect(
            object?["protocol"] as? String == "https",
            "protocol 字段名在 JSON 层不得漂移（protocolType 的 CodingKeys 映射）"
        )
    }
}
