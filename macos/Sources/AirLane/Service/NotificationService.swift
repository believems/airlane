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
        NSApp.activate(ignoringOtherApps: true)
        alert?.window.makeKeyAndOrderFront(nil)
    }

    /// runModal 返回（按钮点击或被通知动作打断）后结算：先到先得。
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
    static let acceptActionIdentifier = "AirLaneAcceptAction"
    static let declineActionIdentifier = "AirLaneDeclineAction"
    static let showInFinderActionIdentifier = "AirLaneShowInFinderAction"
    private static let revealPathsKey = "revealPaths"

    private let isAvailable: Bool
    private var incomingChannel: IncomingTransferDecisionChannel?

    override init() {
        self.isAvailable = Bundle.main.bundleIdentifier != nil
        super.init()
    }

    /// 启动期接线：delegate、category 注册与授权申请。
    /// 动作标题按当前 app 语言注册，语言切换后下次启动生效。
    func activate() {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(notificationCategories())
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                FileLogger.log("⚠️ Notification authorization failed: \(error.localizedDescription)")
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

    /// 场景三：传输失败摘要通知。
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
        case UNNotificationDefaultActionIdentifier:
            if response.notification.request.content.categoryIdentifier
                == Self.incomingCategoryIdentifier
            {
                incomingChannel?.focusAlert()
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

    private func notificationCategories() -> Set<UNNotificationCategory> {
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
        return [incoming, completed]
    }
}
