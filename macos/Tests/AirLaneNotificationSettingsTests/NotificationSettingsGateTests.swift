import AirLaneRuntimeCore
import Foundation
import Testing
@testable import AirLane

/// 分类通知开关回归：门控矩阵（母闸 && 分类闸）、四分类配置持久化与
/// 旧档兼容、设置窗快照字段接线。门控矩阵是全部通知发送点的唯一判
/// 定入口——母关全关、母开按分类、四分类独立翻转任一失守都会让某个
/// 发送点漏拦或误拦；快照字段接线失守会让子开关行不随快照刷新。
@Suite
final class AirLaneNotificationSettingsTests {

    // MARK: - 门控矩阵

    @Test
    func masterOffSuppressesEveryCategory() {
        let flags = NotificationCategoryFlags()
        for category in NotificationCategory.allCases {
            #expect(
                !NotificationGate.isEnabled(master: false, categoryFlags: flags, category: category),
                "母闸关闭时 \(category) 分类必须全关（子开关取值仅保留不生效）"
            )
        }
    }

    @Test
    func masterOnWithDefaultFlagsAllowsEveryCategory() {
        let flags = NotificationCategoryFlags()
        for category in NotificationCategory.allCases {
            #expect(
                NotificationGate.isEnabled(master: true, categoryFlags: flags, category: category),
                "母闸开启且分类开关默认开时 \(category) 分类须生效"
            )
        }
    }

    @Test
    func eachCategoryFlipsIndependently() {
        for category in NotificationCategory.allCases {
            let flags = NotificationCategoryFlags(
                incomingRequests: category != .incomingRequest,
                transferResults: category != .transferResult,
                clipboardSync: category != .clipboardSync,
                webShare: category != .webShare
            )
            for other in NotificationCategory.allCases {
                #expect(
                    NotificationGate.isEnabled(master: true, categoryFlags: flags, category: other) == (other != category),
                    "只关 \(category) 分类时其余分类不受牵连（\(other) 被误拦/漏拦）"
                )
            }
        }
    }

    @Test
    func categoryFlagsOffSuppressEvenWithMasterOn() {
        let flags = NotificationCategoryFlags(
            incomingRequests: false,
            transferResults: false,
            clipboardSync: false,
            webShare: false
        )
        for category in NotificationCategory.allCases {
            #expect(
                !NotificationGate.isEnabled(master: true, categoryFlags: flags, category: category),
                "母闸开启但分类全关时 \(category) 分类须关闭"
            )
        }
    }

    // MARK: - 配置便捷入口（字段接线）

    @Test
    func configurationDefaultsAllowEveryCategory() {
        let configuration = AirLaneRuntimeConfiguration()
        for category in NotificationCategory.allCases {
            #expect(
                configuration.isNotificationEnabled(category),
                "默认配置下 \(category) 分类须生效（与母开关默认开同构）"
            )
        }
    }

    @Test
    func configurationGateFollowsMasterAndCategory() {
        var configuration = AirLaneRuntimeConfiguration()
        configuration.webShareNotificationsEnabled = false
        #expect(!configuration.isNotificationEnabled(.webShare), "Web 分享分类闸关须拦住 Web 分类")
        #expect(configuration.isNotificationEnabled(.transferResult), "其余分类不受影响")

        configuration.notificationsEnabled = false
        for category in NotificationCategory.allCases {
            #expect(
                !configuration.isNotificationEnabled(category),
                "母闸关闭须全关（\(category) 分类残留在放行即漏拦）"
            )
        }
    }

    // MARK: - 持久化往返与旧档兼容

    @Test
    func categoryFlagsRoundTripThroughStore() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirLaneNotificationSettingsTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("runtime-config.json")
        let store = RuntimeConfigurationStore(fileURL: fileURL)

        var configuration = AirLaneRuntimeConfiguration()
        configuration.incomingRequestNotificationsEnabled = false
        configuration.clipboardSyncNotificationsEnabled = false
        try await store.save(configuration)

        let loaded = try await store.load()
        #expect(loaded.configuration.incomingRequestNotificationsEnabled == false, "接收请求分类闸须往返保留关闭态")
        #expect(loaded.configuration.transferResultNotificationsEnabled == true, "传输结果分类闸须保持默认开")
        #expect(loaded.configuration.clipboardSyncNotificationsEnabled == false, "剪贴板同步分类闸须往返保留关闭态")
        #expect(loaded.configuration.webShareNotificationsEnabled == true, "Web 分享分类闸须保持默认开")

        let persistedJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any]
        #expect(persistedJSON?["incomingRequestNotificationsEnabled"] as? Bool == false, "接收请求分类闸须落盘")
        #expect(persistedJSON?["webShareNotificationsEnabled"] as? Bool == true, "Web 分享分类闸须落盘")
    }

    @Test
    func legacyConfigurationDefaultsCategoriesOn() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirLaneNotificationSettingsTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("runtime-config.json")

        // 旧档只缺四个分类键，其余字段齐全且合法。
        let legacyJSON = """
        {
          "version": 1,
          "manualPeers": [],
          "trustedPeerFingerprints": [],
          "receivePolicy": "full_access",
          "clipboardSyncEnabled": false,
          "clipboardImageSyncEnabled": false,
          "screenshotSyncEnabled": false,
          "launchAtLoginEnabled": false,
          "downloadDestination": "~/Downloads",
          "mediaDestination": "~/Downloads",
          "transportPreference": "https",
          "historyLimitPerDirection": 30,
          "notificationsEnabled": true,
          "operationLogEnabled": true
        }
        """
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(legacyJSON.utf8).write(to: fileURL)

        let store = RuntimeConfigurationStore(fileURL: fileURL)
        let outcome = try await store.load()
        for category in NotificationCategory.allCases {
            #expect(
                outcome.configuration.isNotificationEnabled(category),
                "旧档缺分类键须按默认开解码（\(category) 被误判为关即整档回退）"
            )
        }
        #expect(outcome.warning == nil, "缺分类键的旧档不得被当作损坏文件回退")
    }

    // MARK: - 设置窗快照字段接线

    @Test
    func snapshotEqualityTracksEveryCategoryFlag() {
        let base = makeSettingsSnapshot()

        var incomingRequestOff = base
        incomingRequestOff.incomingRequestNotificationsEnabled = false
        #expect(incomingRequestOff != base, "接收请求分类快照字段须参与等值判定（否则子开关行不随快照刷新）")

        var transferResultOff = base
        transferResultOff.transferResultNotificationsEnabled = false
        #expect(transferResultOff != base, "传输结果分类快照字段须参与等值判定")

        var clipboardSyncOff = base
        clipboardSyncOff.clipboardSyncNotificationsEnabled = false
        #expect(clipboardSyncOff != base, "剪贴板同步分类快照字段须参与等值判定")

        var webShareOff = base
        webShareOff.webShareNotificationsEnabled = false
        #expect(webShareOff != base, "Web 分享分类快照字段须参与等值判定")

        var allOff = base
        allOff.incomingRequestNotificationsEnabled = false
        allOff.transferResultNotificationsEnabled = false
        allOff.clipboardSyncNotificationsEnabled = false
        allOff.webShareNotificationsEnabled = false
        #expect(allOff != base, "四分类快照字段组合关闭须与基准快照不等值")
    }

    // MARK: - 构造辅助

    private func makeSettingsSnapshot() -> AirLaneSettingsSnapshot {
        AirLaneSettingsSnapshot(
            clipboardSyncEnabled: true,
            screenshotSyncEnabled: true,
            launchAtLoginEnabled: true,
            compatibilityModeEnabled: true,
            effectsEnabled: true,
            effectsSource: .smartDefault,
            silentLaunchEnabled: true,
            discoveredDeviceCount: 0,
            rememberedDeviceCount: 0,
            isDiscoveryRefreshing: false,
            discoveryRefreshSummary: "",
            selectedTargetTitle: "",
            selectedTargetSubtitle: "",
            selectedTargetIsBroadcast: false,
            canSendToSelectedTarget: true,
            protocolLabel: "HTTPS Default",
            fingerprintSuffix: "ABCD",
            currentVersion: "1.0",
            nearbyDevices: [],
            healthTitle: "Ready",
            healthDetail: "",
            healthTone: .good,
            preflightSummary: "",
            recentActivities: [],
            activeTransfers: [],
            sentHistory: [],
            receivedHistory: [],
            receivePolicy: "full_access",
            notificationsEnabled: true,
            incomingRequestNotificationsEnabled: true,
            transferResultNotificationsEnabled: true,
            clipboardSyncNotificationsEnabled: true,
            webShareNotificationsEnabled: true,
            operationLogEnabled: true,
            notificationAuthorizationDenied: false,
            pinEnabled: false,
            receiverPinStatus: .notSet,
            downloadDestination: "~/Downloads",
            mediaDestination: "~/Downloads",
            screenshotWatchFolder: "~/Downloads",
            screenshotWatcherStatus: "Off",
            screenshotExcludeNamePatterns: [],
            historyLimitPerDirection: 30,
            manualPeers: [],
            trustedPeers: [],
            rememberedPins: [],
            isPeerPinStorageAvailable: true,
            webShare: AirLaneWebShareSummary(),
            diagnostics: [],
            diagnosticsUpdatedAt: nil,
            logTail: []
        )
    }
}
