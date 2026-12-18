import AppKit
import ApplicationServices
import Foundation

final class DockAccessibilityDragMonitor: @unchecked Sendable {
    private static let dragBeganNotification = "AXDraggingSourceDragBegan"
    private static let dragEndedNotification = "AXDraggingSourceDragEnded"

    enum Event: Sendable {
        case began([URL])
        case ended
    }

    typealias Handler = @MainActor (Event) -> Void

    private let candidateMaxAge: TimeInterval = 5
    private var observer: AXObserver?
    private var dockApplicationElement: AXUIElement?
    private var handler: Handler?
    private var currentFolderURL: URL?
    private var candidateURLs: [URL] = []
    private var candidateDate: Date?

    /// AX 回调执行线程（自建后台 runloop）：observer runloop source 挂
    /// 本线程的 runloop（AX observer 允许挂任意 runloop），回调里
    /// copyAttribute 系同步 XPC 往返迁离主线程——主线程与渲染卡顿叠
    /// 加消除；UI 相关结果经 receive 内 Task { @MainActor } 回主（投递
    /// 机制既有）。runloop 引用经状态队列跨线程读写（后台线程写挂载
    /// 结果、主线程 stop 读并排入清理块）。
    private var callbackRunLoop: CFRunLoop?
    private let callbackStateQueue = DispatchQueue(
        label: "com.airlane.dock-ax.callback-state"
    )
    private var callbackThread: Thread?

    @MainActor
    func start(handler: @escaping Handler) -> Bool {
        guard observer == nil else { return true }
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(
                  withBundleIdentifier: "com.apple.dock"
              ).first else {
            return false
        }

        var observer: AXObserver?
        guard AXObserverCreate(
            dock.processIdentifier,
            dockAccessibilityObserverCallback,
            &observer
        ) == .success,
        let observer else {
            return false
        }

        let applicationElement = AXUIElementCreateApplication(dock.processIdentifier)
        let notifications = [
            kAXSelectedChildrenChangedNotification,
            Self.dragBeganNotification,
            Self.dragEndedNotification,
        ]
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        for notification in notifications {
            guard AXObserverAddNotification(
                observer,
                applicationElement,
                notification as CFString,
                userInfo
            ) == .success else {
                return false
            }
        }

        self.handler = handler
        self.observer = observer
        dockApplicationElement = applicationElement

        // 回调线程起动：source 挂载与 runloop 运行都在本线程内完成。
        // 通知注册先于 source 挂载（主线程轻调用一次），挂载前到达的
        // 通知不派发——监控是持续行为，早期个别事件丢失无影响。
        // nonisolated(unsafe)：AXObserver CF 类型未标 Sendable，所有权
        // 交接线程安全（主线程注册完成后不再触碰，后台线程独占挂载）。
        nonisolated(unsafe) let capturedObserver = observer
        let callbackThread = Thread { [weak self] in
            guard let self else { return }
            let runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(
                runLoop,
                AXObserverGetRunLoopSource(capturedObserver),
                .defaultMode
            )
            self.callbackStateQueue.sync {
                self.callbackRunLoop = runLoop
            }
            // 挂载后自检：stop 在挂载完成前先行（读到 callbackRunLoop
            // 为 nil 的窄窗）会漏排清理块——此处发现 observer 已被置
            // nil 即自摘 source 回清挂载引用并退出，不进 runloop，线程
            // 不常驻。挂载引用的读改都在状态队列内，与主线程 stop 的
            // 写互斥。
            let observerWasStopped = self.callbackStateQueue.sync { () -> Bool in
                self.observer == nil
            }
            if observerWasStopped {
                CFRunLoopRemoveSource(
                    runLoop,
                    AXObserverGetRunLoopSource(capturedObserver),
                    .defaultMode
                )
                self.callbackStateQueue.sync {
                    self.callbackRunLoop = nil
                }
                // 候选状态属回调线程：stop 已先行（不排清理块或清理块
                // 不会执行）时由本线程退出前自清。
                self.clearSelection()
                return
            }
            CFRunLoopRun()
        }
        callbackThread.name = "com.airlane.dock-ax-callback"
        self.callbackThread = callbackThread
        callbackThread.start()
        return true
    }

    @MainActor
    func stop() {
        // 终止判定（读挂载引用）与 observer 清空是同队列先后临界区：与
        // 回调线程的挂载写入、挂载后自检（同队列）互斥——stop 早于线程
        // 挂载完成时读到 nil 走无挂载分支（线程自检随后读到 observer
        // ==nil 自摘 source 退出，不常驻泄漏）；stop 晚于挂载时排清理
        // 块按 runloop 路径停止。
        let observed = callbackStateQueue.sync { () -> (CFRunLoop?, AXObserver?) in
            (callbackRunLoop, observer)
        }
        callbackStateQueue.sync {
            observer = nil
            callbackRunLoop = nil
            callbackThread = nil
        }
        dockApplicationElement = nil
        handler = nil

        guard let runLoop = observed.0 else {
            // 无挂载引用（启动失败或挂载未完成语境）：挂载未完成窗由
            // 线程自检兜底；状态字段此刻仍属主线程（回调未派发过）。
            clearSelection()
            return
        }
        nonisolated(unsafe) let currentObserver = observed.1

        // 清理块排入后台 runloop：状态字段（candidateURLs/
        // currentFolderURL）属回调线程，主线程不直碰。先摘 source 再
        // 清状态（observer 经块捕获存活到摘除完成），随后停 runloop
        // 让线程退出——runloop 停止后已排队未派发的回调不再执行。
        let defaultMode = CFRunLoopMode.defaultMode.rawValue
        CFRunLoopPerformBlock(runLoop, defaultMode) { [weak self] in
            if let currentObserver {
                CFRunLoopRemoveSource(
                    runLoop,
                    AXObserverGetRunLoopSource(currentObserver),
                    .defaultMode
                )
            }
            self?.clearSelection()
        }
        CFRunLoopPerformBlock(runLoop, defaultMode) {
            CFRunLoopStop(runLoop)
        }
        CFRunLoopWakeUp(runLoop)
    }

    fileprivate nonisolated func receive(element: AXUIElement, notification: String) {
        if notification == kAXSelectedChildrenChangedNotification {
            captureSelectedDockItem(from: element)
            return
        }

        if notification == Self.dragBeganNotification {
            let urls = freshCandidateURLs()
            Task { @MainActor [weak self] in
                self?.handler?(.began(urls))
            }
            return
        }

        if notification == Self.dragEndedNotification {
            Task { @MainActor [weak self] in
                self?.handler?(.ended)
            }
            clearCandidate(preserveFolder: true)
        }
    }

    private func captureSelectedDockItem(from element: AXUIElement) {
        guard let selectedElements = elementsAttribute(kAXSelectedChildrenAttribute, from: element),
              !selectedElements.isEmpty else {
            return
        }

        for selectedElement in selectedElements {
            let role = stringAttribute(kAXRoleAttribute, from: selectedElement)
            let subrole = stringAttribute(kAXSubroleAttribute, from: selectedElement)

            if role == kAXDockItemRole,
               subrole == kAXFolderDockItemSubrole,
               let folderURL = urlAttribute(kAXURLAttribute, from: selectedElement),
               folderURL.isFileURL,
               FileManager.default.fileExists(atPath: folderURL.path) {
                let standardized = folderURL.standardizedFileURL
                currentFolderURL = standardized
                candidateURLs = [standardized]
                candidateDate = Date()
                continue
            }

            if role == kAXImageRole,
               let fileName = stringAttribute(kAXTitleAttribute, from: selectedElement)
                   ?? stringAttribute(kAXDescriptionAttribute, from: selectedElement),
               let folderURL = containingFolderURL(of: selectedElement) ?? currentFolderURL,
               let fileURL = validatedChild(named: fileName, in: folderURL) {
                currentFolderURL = folderURL
                candidateURLs = [fileURL]
                candidateDate = Date()
                continue
            }

            if role == kAXDockItemRole {
                clearSelection()
            }
        }
    }

    private func validatedChild(named fileName: String, in folderURL: URL) -> URL? {
        guard !fileName.isEmpty,
              fileName != ".",
              fileName != "..",
              !fileName.contains("/") else {
            return nil
        }

        let childURL = folderURL.appendingPathComponent(fileName).standardizedFileURL
        let folderPath = folderURL.path.hasSuffix("/") ? folderURL.path : folderURL.path + "/"
        guard childURL.path.hasPrefix(folderPath),
              FileManager.default.fileExists(atPath: childURL.path) else {
            return nil
        }
        return childURL
    }

    private func containingFolderURL(of element: AXUIElement) -> URL? {
        var currentElement: AXUIElement? = element
        for _ in 0..<6 {
            guard let node = currentElement else { break }
            if stringAttribute(kAXRoleAttribute, from: node) == kAXDockItemRole,
               stringAttribute(kAXSubroleAttribute, from: node) == kAXFolderDockItemSubrole,
               let folderURL = urlAttribute(kAXURLAttribute, from: node),
               folderURL.isFileURL,
               FileManager.default.fileExists(atPath: folderURL.path) {
                return folderURL.standardizedFileURL
            }
            currentElement = elementAttribute(kAXParentAttribute, from: node)
        }
        return nil
    }

    private func freshCandidateURLs() -> [URL] {
        guard let candidateDate,
              Date().timeIntervalSince(candidateDate) <= candidateMaxAge else {
            clearCandidate(preserveFolder: true)
            return []
        }
        let existing = candidateURLs.filter {
            $0.isFileURL && FileManager.default.fileExists(atPath: $0.path)
        }
        if existing.isEmpty {
            clearCandidate(preserveFolder: true)
        }
        return existing
    }

    private func clearSelection() {
        clearCandidate(preserveFolder: false)
    }

    private func clearCandidate(preserveFolder: Bool) {
        if !preserveFolder {
            currentFolderURL = nil
        }
        candidateURLs = []
        candidateDate = nil
    }

    private func copyAttribute(_ attribute: String, from element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            attribute as CFString,
            &value
        ) == .success else {
            return nil
        }
        return value
    }

    private func stringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        copyAttribute(attribute, from: element) as? String
    }

    private func urlAttribute(_ attribute: String, from element: AXUIElement) -> URL? {
        if let url = copyAttribute(attribute, from: element) as? URL {
            return url
        }
        if let rawValue = copyAttribute(attribute, from: element) as? String {
            return URL(string: rawValue)
        }
        return nil
    }

    private func elementsAttribute(_ attribute: String, from element: AXUIElement) -> [AXUIElement]? {
        copyAttribute(attribute, from: element) as? [AXUIElement]
    }

    private func elementAttribute(_ attribute: String, from element: AXUIElement) -> AXUIElement? {
        guard let value = copyAttribute(attribute, from: element),
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(value as AnyObject, to: AXUIElement.self)
    }
}

private func dockAccessibilityObserverCallback(
    observer _: AXObserver,
    element: AXUIElement,
    notification: CFString,
    userInfo: UnsafeMutableRawPointer?
) {
    guard let userInfo else { return }
    let monitor = Unmanaged<DockAccessibilityDragMonitor>
        .fromOpaque(userInfo)
        .takeUnretainedValue()
    monitor.receive(element: element, notification: notification as String)
}
