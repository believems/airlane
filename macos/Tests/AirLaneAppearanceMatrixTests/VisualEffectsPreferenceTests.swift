import AppKit
import Foundation
import Testing
@testable import AirLane

/// 界面模糊特效偏好门面回归（AirLaneAppearanceModePreferenceTests 同
/// 构）：三态解析矩阵（参数注入智能默认覆盖 4 变体）、编译期 slice 默
/// 值、UserDefaults 往返与清值回落、键族一致性（airlane.ui.*.v1 族）。
/// 生效值解析是全 App 特效链路的单源——解析矩阵任何偏差都会让设置行
/// 呈现、环境根注入与窗级 blur 判定三面拆叉。偏好读写落测试进程自身
/// 的 bundle 域（与真实 AirLane 域零接触）；特效键以套件级初值快照
/// 存/还原，串行执行防键并发互踩。
@MainActor
@Suite(.serialized)
final class AirLaneVisualEffectsPreferenceTests {

    /// 套件进入前的特效键初值快照（NSNumber?：Bool 存储形态的 Sendable
    /// 快照）：全部用例 deinit 统一还原到该值——套件结束保证特效键回
    /// 到套件前状态。nonisolated：deinit 是非隔离上下文，快照须非隔离
    /// 方可在 deinit 中读取还原。
    private nonisolated static let suiteEntryEffectsObject: NSNumber? = UserDefaults.standard.object(
        forKey: AirLaneVisualEffectsPreference.preferenceKey
    ) as? NSNumber

    init() {
        _ = Self.suiteEntryEffectsObject
    }

    deinit {
        let entryObject = Self.suiteEntryEffectsObject
        if let entryObject {
            UserDefaults.standard.set(entryObject, forKey: AirLaneVisualEffectsPreference.preferenceKey)
        } else {
            UserDefaults.standard.removeObject(forKey: AirLaneVisualEffectsPreference.preferenceKey)
        }
    }

    // MARK: - 生效值解析矩阵（参数注入 4 变体）

    @Test
    func userValueTrueOverridesInjectedDefault() {
        #expect(
            AirLaneVisualEffectsPreference.resolveEffectiveValue(
                storedObject: true as NSNumber,
                smartDefault: false
            ) == true,
            "用户值 true 必须覆盖注入默认 false：显式开启不得被架构默认吞掉"
        )
    }

    @Test
    func userValueFalseOverridesInjectedDefault() {
        #expect(
            AirLaneVisualEffectsPreference.resolveEffectiveValue(
                storedObject: false as NSNumber,
                smartDefault: true
            ) == false,
            "用户值 false 必须覆盖注入默认 true：显式关闭优先于任何智能默认"
        )
    }

    @Test
    func missingValueFallsBackToInjectedDefaultTrue() {
        #expect(
            AirLaneVisualEffectsPreference.resolveEffectiveValue(
                storedObject: nil,
                smartDefault: true
            ) == true,
            "无值须取注入默认 true：无值语义即智能默认"
        )
    }

    @Test
    func clearingValueFallsBackToInjectedDefaultFalse() {
        // 清值回落：reset 后存储对象为 nil，解析回落注入默认 false。
        #expect(
            AirLaneVisualEffectsPreference.resolveEffectiveValue(
                storedObject: nil,
                smartDefault: false
            ) == false,
            "清值后须回落注入默认 false：恢复智能默认即回到架构默认档"
        )
    }

    @Test
    func nonBoolStoredValueFallsBackToInjectedDefault() {
        #expect(
            AirLaneVisualEffectsPreference.resolveEffectiveValue(
                storedObject: "neon" as NSString,
                smartDefault: true
            ) == true,
            "非 Bool 存储形态须回落注入默认：外部改动偏好域不得让特效链进入未定义态"
        )
    }

    // MARK: - 编译期智能默认

    @Test
    func currentSliceSmartDefaultMatchesArchitecture() {
        #if arch(arm64)
        #expect(
            AirLaneVisualEffectsPreference.smartDefaultEnabled == true,
            "arm64 slice 智能默认须为开：Intel 卡顿缓解只落在 x86_64 默认档"
        )
        #else
        #expect(
            AirLaneVisualEffectsPreference.smartDefaultEnabled == false,
            "x86_64 slice 智能默认须为关：Intel 核显合成放大必须默认绕开"
        )
        #endif
    }

    // MARK: - 持久化往返

    @Test
    func effectiveValueReadsUserValue() {
        AirLaneVisualEffectsPreference.setUserValue(false)
        #expect(
            AirLaneVisualEffectsPreference.effectiveValue == false,
            "写入用户关后生效值须为关（与编译期默认取值无关）"
        )
        #expect(
            AirLaneVisualEffectsPreference.hasUserValue == true,
            "写入用户值后存在性须为真：object(forKey:) 判别不得把显式关误读为未设置"
        )
    }

    @Test
    func resetToSmartDefaultClearsUserValue() {
        AirLaneVisualEffectsPreference.setUserValue(false)
        AirLaneVisualEffectsPreference.resetToSmartDefault()
        #expect(
            AirLaneVisualEffectsPreference.hasUserValue == false,
            "恢复智能默认须移除存储键：残留用户值会让回退失效"
        )
        #expect(
            AirLaneVisualEffectsPreference.effectiveValue
                == AirLaneVisualEffectsPreference.smartDefaultEnabled,
            "清值后生效值须回落编译期智能默认"
        )
        #expect(
            AirLaneVisualEffectsPreference.effectiveSource == .smartDefault,
            "清值后生效来源须回到 smartDefault"
        )
    }

    @Test
    func unsetStorageTakesSmartDefault() {
        UserDefaults.standard.removeObject(forKey: AirLaneVisualEffectsPreference.preferenceKey)
        #expect(
            AirLaneVisualEffectsPreference.effectiveValue
                == AirLaneVisualEffectsPreference.smartDefaultEnabled,
            "无值态生效值须取编译期智能默认"
        )
        #expect(
            AirLaneVisualEffectsPreference.effectiveSource == .smartDefault,
            "无值态生效来源须为 smartDefault"
        )
    }

    // MARK: - 键族一致性

    @Test
    func preferenceKeysShareAirLaneUIFamilyNamespace() {
        let familyKeys = [
            AirLaneLocalization.preferenceKey,
            AirLaneAppearance.preferenceKey,
            AirLaneVisualEffectsPreference.preferenceKey,
        ]
        for key in familyKeys {
            #expect(
                key.hasPrefix("airlane.ui.") && key.hasSuffix(".v1"),
                "UI 偏好键须在 airlane.ui.*.v1 族内（实际 \(key)）：族外键会破坏偏好域聚合管理"
            )
        }
        #expect(
            Set(familyKeys).count == familyKeys.count,
            "族内键不得互相冲突"
        )
    }

    // MARK: - 快照新字段等值传递

    @Test
    func snapshotEqualityTracksEffectsFields() {
        let base = makeSnapshot(effectsEnabled: true, effectsSource: .smartDefault)
        let identical = makeSnapshot(effectsEnabled: true, effectsSource: .smartDefault)
        #expect(
            base == identical,
            "特效字段等值的两份快照须判等：等值不重发刷新的合并机制依赖 Equatable 精确"
        )

        let toggled = makeSnapshot(effectsEnabled: false, effectsSource: .smartDefault)
        #expect(
            base != toggled,
            "effectsEnabled 差异须判不等：漏判会让开关切换不驱动重渲"
        )

        let userSourced = makeSnapshot(effectsEnabled: true, effectsSource: .userValue)
        #expect(
            base != userSourced,
            "effectsSource 差异须判不等：漏判会让「恢复智能默认」入口的显隐不更新"
        )
    }

    private func makeSnapshot(
        effectsEnabled: Bool,
        effectsSource: AirLaneVisualEffectsSource
    ) -> AirLaneSettingsSnapshot {
        AirLaneSettingsSnapshot(
            clipboardSyncEnabled: false,
            screenshotSyncEnabled: false,
            launchAtLoginEnabled: false,
            compatibilityModeEnabled: false,
            effectsEnabled: effectsEnabled,
            effectsSource: effectsSource,
            silentLaunchEnabled: true,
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
            diagnostics: [],
            diagnosticsUpdatedAt: nil,
            logTail: []
        )
    }
}

/// settled 入场滤镜剔除回归（CALayer 构造验证）：识别判据（gaussianBlur
/// 描述 + inputRadius ∈ (0, 0.01]）与数组剔除的边界——Intel 核显逐帧
/// churn 的根因是 settled 滤镜永挂树，剔除后须零挂树且不碰进行中动画
/// 与非入场滤镜。
@MainActor
@Suite
final class AirLaneSettledEntranceFilterSweepTests {

    /// 描述与 inputRadius 形态复刻 CAFilter gaussianBlur 的可判别替身：
    /// KVC inputRadius 读取路径与真实滤镜一致。
    private final class StubBlurFilter: NSObject {
        @objc let inputRadius: NSNumber

        init(_ radius: Double) {
            self.inputRadius = NSNumber(value: radius)
        }

        override var description: String {
            "gaussianBlur"
        }
    }

    private final class StubOtherFilter: NSObject {
        override var description: String {
            "colorMatrix"
        }
    }

    @Test
    func removesSettledFiltersOnly() {
        let settled = StubBlurFilter(0.001)
        let animating = StubBlurFilter(6.0)
        let other = StubOtherFilter()

        let sweep = AirLaneSettingsEntranceFilterSweep.removingSettledEntranceFilters(
            from: [settled, animating, other]
        )

        #expect(sweep.removedCount == 1, "只有 settled 滤镜被剔除")
        let remaining = sweep.remaining ?? []
        #expect(
            remaining.contains { ($0 as AnyObject) === animating },
            "进行中动画滤镜（半径 > 0.01）必须保留"
        )
        #expect(
            remaining.contains { ($0 as AnyObject) === other },
            "非入场滤镜必须保留"
        )
        #expect(
            !remaining.contains { ($0 as AnyObject) === settled },
            "settled 滤镜必须从数组消失"
        )
    }

    @Test
    func radiusBoundaryIsHalfOpenUpperBound() {
        // 判据 (0, 0.01]：上界含 0.01（入场终值下限 0.001 到 0.01 全算
        // settled），半径 0（旧形态中和值）与 > 0.01 不剔。
        #expect(
            AirLaneSettingsEntranceFilterSweep.removingSettledEntranceFilters(
                from: [StubBlurFilter(0.01)]
            ).removedCount == 1,
            "半径恰 0.01 属 settled（判据含上界）"
        )
        #expect(
            AirLaneSettingsEntranceFilterSweep.removingSettledEntranceFilters(
                from: [StubBlurFilter(0)]
            ).removedCount == 0,
            "半径 0 的对象已等效透明，不属于剔除目标（防误碰外部置零滤镜）"
        )
        #expect(
            AirLaneSettingsEntranceFilterSweep.removingSettledEntranceFilters(
                from: [StubBlurFilter(0.011)]
            ).removedCount == 0,
            "半径 0.011 视为进行中动画，不剔"
        )
    }

    @Test
    func sweepsLayerHierarchyInPlace() {
        let root = CALayer()
        let child = CALayer()
        root.addSublayer(child)

        let settledRoot = StubBlurFilter(0.001)
        let settledChild = StubBlurFilter(0.001)
        let kept = StubOtherFilter()
        root.filters = [settledRoot, kept]
        child.filters = [settledChild]

        let removedCount = AirLaneSettingsEntranceFilterSweep
            .sweepLayerHierarchyRemovingSettledEntranceFilters(root)

        #expect(removedCount == 2, "全树两层各剔一个 settled 滤镜")
        #expect(
            (root.filters ?? []).count == 1,
            "根层保留非入场滤镜"
        )
        #expect(
            (child.filters ?? []).isEmpty,
            "子层 settled 滤镜全摘（空数组或 nil）"
        )
    }

    @Test
    func emptyAndMissingFilterArraysAreNoOps() {
        let layer = CALayer()
        #expect(
            AirLaneSettingsEntranceFilterSweep.sweepLayerHierarchyRemovingSettledEntranceFilters(layer) == 0,
            "无 filters 的层零剔除"
        )
        #expect(
            AirLaneSettingsEntranceFilterSweep.removingSettledEntranceFilters(from: []).removedCount == 0,
            "空数组零剔除"
        )
    }
}
