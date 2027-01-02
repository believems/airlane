import AppKit
import Foundation
import UserNotifications

/// 接收到达裁决的先到先得通道：通知快捷动作与确认弹窗共享同一决策，
/// 谁先到谁生效，另一入口的结果被忽略。
@MainActor
final class IncomingTransferDecisionChannel {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var decision: Bool?
    private weak var alert: NSAlert?
    private var notificationIdentifier: String?

    /// 挂起等待裁决；由 settle（runModal 返回后）结算恰好一次。
    func awaitDecision(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    /// 关联裁决弹窗与已投递通知，供通知动作终止模态与收尾撤除。
    func attach(alert: NSAlert, notificationIdentifier: String?) {
        self.alert = alert
        self.notificationIdentifier = notificationIdentifier
    }

    /// 通知快捷动作（Accept/Decline）：记录决策并程序化终止模态弹窗，
    /// runModal 随即返回，settle 读到已记录的决策。
    func notificationAction(_ accept: Bool) {
        guard continuation != nil, decision == nil else { return }
        decision = accept
        alert?.window.close()
    }

    /// 点击通知正文：聚焦确认弹窗（不裁决）。
    func focusAlert() {
        guard continuation != nil else { return }
        // 聚焦已有弹窗：activateAppBeforeModalPanel 仅条件化激活应用，聚焦前置由 makeKeyAndOrderFront 完成。
        activateAppBeforeModalPanel()
        alert?.window.makeKeyAndOrderFront(nil)
    }

    /// runModal 返回（按钮点击或被通知动作打断）后结算：先到先得。
    @discardableResult
    func settle(modalAccepted: Bool) -> Bool {
        let resolved = decision ?? modalAccepted
        continuation?.resume(returning: resolved)
        continuation = nil
        if let notificationIdentifier, Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().removeDeliveredNotifications(
                withIdentifiers: [notificationIdentifier]
            )
        }
        return resolved
    }
}

/// 系统通知三场景：接收到达（Accept/Decline 快捷裁决）、传输完成
/// （Show in Finder：收=接收目标文件、发=源文件）、传输失败摘要。
/// 无 bundle 身份的进程（SelfTests 直跑等无头语境）静默禁用，
/// 不触达通知框架。
@MainActor
final class NotificationService: NSObject, @preconcurrency UNUserNotificationCenterDelegate {
    static let incomingCategoryIdentifier = "AirLaneIncomingTransfer"
    static let transferCompletedCategoryIdentifier = "AirLaneTransferCompleted"
    static let policyDeclineUntrustedCategoryIdentifier = "AirLanePolicyDeclineUntrusted"
    static let policyDeclineUntrustedNoFingerprintCategoryIdentifier = "AirLanePolicyDeclineUntrustedNoFingerprint"
    static let policyDeclineReceivingOffCategoryIdentifier = "AirLanePolicyDeclineReceivingOff"
    static let acceptActionIdentifier = "AirLaneAcceptAction"
    static let declineActionIdentifier = "AirLaneDeclineAction"
    static let showInFinderActionIdentifier = "AirLaneShowInFinderAction"
    static let policyTrustActionIdentifier = "AirLanePolicyTrustAction"
    static let policyTurnOnReceivingActionIdentifier = "AirLanePolicyTurnOnReceivingAction"
    static let policyOpenSettingsActionIdentifier = "AirLanePolicyOpenSettingsAction"
    private static let revealPathsKey = "revealPaths"
    private static let policyFingerprintKey = "fingerprint"

    private let isAvailable: Bool
    private var incomingChannel: IncomingTransferDecisionChannel?
    /// 策略拒绝通知的处置动作接线（装配层注入）：信任该设备（携带发送
    /// 方指纹）/ 开启接收 / 打开设置。
    var onPolicyTrust: (@Sendable (String) -> Void)?
    var onPolicyTurnOnReceiving: (@Sendable () -> Void)?
    var onPolicyOpenSettings: (@Sendable () -> Void)?
    /// category 注册串行队列：setNotificationCategories 迁后台执行
    /// （主线程同步 XPC 是启动秒内 Security 告警最强嫌疑）；串行 FIFO
    /// 保证快速连续重注册（语言切换）按派发顺序落地——最新一轮恒为
    /// 最终生效值。
    private let categoryRegistrationQueue = DispatchQueue(
        label: "com.airlane.notification.category-registration",
        qos: .userInitiated
    )

    override init() {
        self.isAvailable = Bundle.main.bundleIdentifier != nil
        super.init()
    }

    /// 启动期接线：delegate、category 注册与授权申请。
    func activate() {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        refreshCategories()
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                FileLogger.log("⚠️ Notification authorization failed: \(error.localizedDescription)")
            }
        }
    }

    /// 按当前 app 语言重注册 category，使新通知的动作标题即时跟随
    /// 语言切换（语言变更点调用）。通知中心已展示的旧通知标题
    /// 不追改——系统通知一经投递即不可变更。
    /// 注册迁后台（串行队列）：setNotificationCategories 的主线程同步
    /// XPC 是启动秒内 Security 告警最强嫌疑（启动路径 activate → 本方
    /// 法）；后台化后主线程零阻塞，语言切换调用点同样受益。categories
    /// 值快照捕获（无共享态）。
    func refreshCategories() {
        guard isAvailable else { return }
        // nonisolated(unsafe)：UNNotificationCategory CF 桥类型未标
        // Sendable；值快照跨线程交接线程安全（构造后不再可变，主线程
        // 无后续触碰）。
        nonisolated(unsafe) let categories = notificationCategories()
        categoryRegistrationQueue.async {
            UNUserNotificationCenter.current().setNotificationCategories(categories)
        }
    }

    /// 系统授权现状（getNotificationSettings）：denied 时调用方据此在
    /// 设置页与诊断摘要里如实展示，而不是让开关看起来「开着但什么都不
    /// 发生」。返回 nil 表示本进程无通知能力（无 bundle 身份的无头语境）。
    /// 回调形态供启动、激活、获焦、开关切换等 fire-and-forget 刷新路径使用。
    func authorizationStatus(_ completion: @escaping @Sendable (UNAuthorizationStatus?) -> Void) {
        guard isAvailable else {
            completion(nil)
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            completion(settings.authorizationStatus)
        }
    }

    /// 同一查询的 async 形态：诊断刷新链 await 返回后再组装摘要与结果
    /// 弹框，弹框读到的授权行必是本次查询的落地值，不依赖回调竞态时序。
    /// getNotificationSettings 无原生 async 重载，走 withCheckedContinuation
    /// 桥接（恰一次 resume）。
    func authorizationStatus() async -> UNAuthorizationStatus? {
        guard isAvailable else { return nil }
        return await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    /// 场景一：接收到达通知（含快捷裁决动作）。投递成功返回通知 id。
    func postIncomingTransferRequest(
        title: String,
        body: String,
        channel: IncomingTransferDecisionChannel
    ) -> String? {
        guard isAvailable else { return nil }
        incomingChannel = channel
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = Self.incomingCategoryIdentifier
        content.sound = .default
        let identifier = "incoming-\(UUID().uuidString)"
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                FileLogger.log("⚠️ Incoming notification post failed: \(error.localizedDescription)")
            }
        }
        return identifier
    }

    /// 场景二：传输完成通知（含 Show in Finder 动作）。
    func postTransferCompleted(title: String, body: String, revealURLs: [URL]) {
        guard isAvailable, !revealURLs.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = Self.transferCompletedCategoryIdentifier
        content.sound = .default
        content.userInfo = [Self.revealPathsKey: revealURLs.map(\.path)]
        let request = UNNotificationRequest(
            identifier: "transfer-completed-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                FileLogger.log("⚠️ Completed notification post failed: \(error.localizedDescription)")
            }
        }
    }

    /// 场景三（剪贴板文本到达）：无动作的普通通知——正文即文本预览，
    /// 无落盘文件可揭示，不带 Show in Finder。
    func postClipboardTextReceived(title: String, body: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "clipboard-received-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                FileLogger.log("⚠️ Clipboard notification post failed: \(error.localizedDescription)")
            }
        }
    }

    /// 场景四：传输失败摘要通知。
    func postTransferFailed(title: String, body: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "transfer-failed-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                FileLogger.log("⚠️ Failed notification post failed: \(error.localizedDescription)")
            }
        }
    }

    /// 场景五：接收策略拦截通知（含处置动作）。category 由调用方按原
    /// 因与发送方指纹有无选择——空指纹走 NoFingerprint 变体，其动作集
    /// 不含「信任该设备」（空串不得写进信任集）；userInfo 携带发送方
    /// 指纹供处置动作消费。
    func postPolicyDecline(
        title: String,
        body: String,
        categoryIdentifier: String,
        fingerprint: String
    ) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = categoryIdentifier
        content.sound = .default
        content.userInfo = [Self.policyFingerprintKey: fingerprint]
        let request = UNNotificationRequest(
            identifier: "policy-decline-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                FileLogger.log("⚠️ Policy decline notification post failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        handleNotificationResponse(response)
        completionHandler()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    // MARK: - Private

    private func handleNotificationResponse(_ response: UNNotificationResponse) {
        switch response.actionIdentifier {
        case Self.acceptActionIdentifier:
            incomingChannel?.notificationAction(true)
        case Self.declineActionIdentifier:
            incomingChannel?.notificationAction(false)
        case Self.showInFinderActionIdentifier:
            revealInFinder(response.notification.request.content.userInfo)
        case Self.policyTrustActionIdentifier:
            // 空指纹防御：该动作只出现在非空指纹 category 上，缺参或空
            // 串一律不触发信任写路径。
            if let fingerprint = response.notification.request.content.userInfo[Self.policyFingerprintKey] as? String,
               !fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                onPolicyTrust?(fingerprint)
            }
        case Self.policyTurnOnReceivingActionIdentifier:
            onPolicyTurnOnReceiving?()
        case Self.policyOpenSettingsActionIdentifier:
            onPolicyOpenSettings?()
        case UNNotificationDefaultActionIdentifier:
            // 点击横幅正文分派：incoming＝聚焦确认弹窗；transferCompleted
            // ＝Finder 揭示——与点「Show in Finder」按钮同一路径（系统通
            // 知惯例，复用 revealInFinder 的 revealPaths userInfo 与
            // fileExists guard）；剪贴板文本与失败通知无 category，维持无
            // 动作（无落盘文件可揭示/无明确动作语义，不强造）。
            if response.notification.request.content.categoryIdentifier
                == Self.incomingCategoryIdentifier
            {
                incomingChannel?.focusAlert()
            } else if response.notification.request.content.categoryIdentifier
                == Self.transferCompletedCategoryIdentifier
            {
                revealInFinder(response.notification.request.content.userInfo)
            }
        default:
            break
        }
    }

    private func revealInFinder(_ userInfo: [AnyHashable: Any]) {
        guard let paths = userInfo[Self.revealPathsKey] as? [String] else { return }
        let urls = paths.map(URL.init(fileURLWithPath:)).filter {
            FileManager.default.fileExists(atPath: $0.path)
        }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// 当前语言下的通知 category 构造（incoming 裁决动作 + completed
    /// 的 Finder 动作 + 策略拒绝三 category 的处置动作）。internal 供
    /// 自测断言语言切换后的标题输出。
    func notificationCategories() -> Set<UNNotificationCategory> {
        let incoming = UNNotificationCategory(
            identifier: Self.incomingCategoryIdentifier,
            actions: [
                UNNotificationAction(
                    identifier: Self.acceptActionIdentifier,
                    title: AirLaneLocalization.localized("Accept")
                ),
                UNNotificationAction(
                    identifier: Self.declineActionIdentifier,
                    title: AirLaneLocalization.localized("Decline")
                ),
            ],
            intentIdentifiers: []
        )
        let completed = UNNotificationCategory(
            identifier: Self.transferCompletedCategoryIdentifier,
            actions: [
                UNNotificationAction(
                    identifier: Self.showInFinderActionIdentifier,
                    title: AirLaneLocalization.localized("Show in Finder")
                ),
            ],
            intentIdentifiers: []
        )
        let policyTrustActions = [
            UNNotificationAction(
                identifier: Self.policyTrustActionIdentifier,
                title: AirLaneLocalization.localized("Trust This Device")
            ),
            UNNotificationAction(
                identifier: Self.policyOpenSettingsActionIdentifier,
                title: AirLaneLocalization.localized("Open Settings")
            ),
        ]
        let policyDeclineUntrusted = UNNotificationCategory(
            identifier: Self.policyDeclineUntrustedCategoryIdentifier,
            actions: policyTrustActions,
            intentIdentifiers: []
        )
        // 空指纹变体：仅「打开设置」——空串指纹不得经通知动作写进信
        // 任集，故不注册「信任该设备」。
        let policyDeclineUntrustedNoFingerprint = UNNotificationCategory(
            identifier: Self.policyDeclineUntrustedNoFingerprintCategoryIdentifier,
            actions: [
                UNNotificationAction(
                    identifier: Self.policyOpenSettingsActionIdentifier,
                    title: AirLaneLocalization.localized("Open Settings")
                ),
            ],
            intentIdentifiers: []
        )
        let policyDeclineReceivingOff = UNNotificationCategory(
            identifier: Self.policyDeclineReceivingOffCategoryIdentifier,
            actions: [
                UNNotificationAction(
                    identifier: Self.policyTurnOnReceivingActionIdentifier,
                    title: AirLaneLocalization.localized("Turn On Receiving")
                ),
                UNNotificationAction(
                    identifier: Self.policyOpenSettingsActionIdentifier,
                    title: AirLaneLocalization.localized("Open Settings")
                ),
            ],
            intentIdentifiers: []
        )
        return [
            incoming,
            completed,
            policyDeclineUntrusted,
            policyDeclineUntrustedNoFingerprint,
            policyDeclineReceivingOff,
        ]
    }
}
