import Cocoa

// MARK: - 共享锚定几何

/// 悬浮面板锚定几何（dropZone 大窗与 HUD 胶囊共用单源）：状态栏按钮
/// 下方锚定、屏幕判定与边缘钳制。两形态同锚同钳——落放切换时在同一
/// 锚点交叠不跳位。
@MainActor
enum FloatingPanelAnchoring {
    static let screenEdgePadding: CGFloat = 8
    static let statusItemGap: CGFloat = 10

    static func clampWindowOrigin(_ origin: NSPoint, panelSize: NSSize, to visibleFrame: NSRect) -> NSPoint {
        let minX = visibleFrame.minX + screenEdgePadding
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - screenEdgePadding)
        let minY = visibleFrame.minY + screenEdgePadding
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - screenEdgePadding)
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    static func screenContaining(_ point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    static func isReasonableAnchorFrame(_ frame: NSRect, within screenFrame: NSRect) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        guard frame.intersects(screenFrame.insetBy(dx: -80, dy: -80)) else { return false }
        let topBandHeight = max(96.0, NSStatusBar.system.thickness * 3)
        return frame.maxY >= screenFrame.maxY - topBandHeight
    }

    static func syntheticAnchorFrame(around point: NSPoint) -> NSRect {
        NSRect(x: point.x - 11, y: point.y - 11, width: 22, height: 22)
    }

    /// 状态栏按钮下方锚点解析：按钮框有效优先，其次偏好锚点合成框、
    /// 状态窗框、兜底合成框；结果经可见区钳制。
    static func resolveTargetOrigin(
        panelSize: NSSize,
        preferredAnchorPoint: NSPoint?,
        statusItem: NSStatusItem,
        owner: String
    ) -> NSPoint? {
        if let button = statusItem.button, let window = button.window {
            let frameInWindow = button.convert(button.bounds, to: nil)
            let buttonFrame = window.convertToScreen(frameInWindow)
            let statusWindowFrame = window.frame
            let anchorPoint = NSPoint(x: buttonFrame.midX, y: buttonFrame.midY)
            let statusWindowMidPoint = NSPoint(x: statusWindowFrame.midX, y: statusWindowFrame.midY)
            let screen = preferredAnchorPoint.flatMap(screenContaining)
                ?? screenContaining(anchorPoint)
                ?? screenContaining(statusWindowMidPoint)
                ?? window.screen
                ?? NSScreen.main
            let screenFrame = screen?.frame ?? .zero
            let visibleFrame = screen?.visibleFrame ?? screenFrame
            let anchorFrame: NSRect
            if isReasonableAnchorFrame(buttonFrame, within: screenFrame) {
                anchorFrame = buttonFrame
            } else if let preferredAnchorPoint,
                      screenContaining(preferredAnchorPoint) === screen {
                anchorFrame = syntheticAnchorFrame(around: preferredAnchorPoint)
                FileLogger.log("📐 \(owner) using preferredAnchorPoint because status item frame looks invalid: buttonFrame=\(buttonFrame.debugDescription), preferredAnchorPoint=\(preferredAnchorPoint)")
            } else if isReasonableAnchorFrame(statusWindowFrame, within: screenFrame) {
                anchorFrame = statusWindowFrame
                FileLogger.log("📐 \(owner) using status item window frame because converted buttonFrame looks invalid: buttonFrame=\(buttonFrame.debugDescription), windowFrame=\(statusWindowFrame.debugDescription)")
            } else {
                let fallbackPoint = preferredAnchorPoint ?? NSPoint(x: visibleFrame.midX, y: screenFrame.maxY - (NSStatusBar.system.thickness / 2))
                anchorFrame = syntheticAnchorFrame(around: fallbackPoint)
                FileLogger.log("📐 \(owner) falling back to synthetic drag anchor because both buttonFrame and windowFrame look invalid: buttonFrame=\(buttonFrame.debugDescription), windowFrame=\(statusWindowFrame.debugDescription), preferredAnchorPoint=\(String(describing: preferredAnchorPoint)), visibleFrame=\(visibleFrame.debugDescription)")
            }
            let desiredOrigin = NSPoint(
                x: anchorFrame.midX - (panelSize.width / 2),
                y: anchorFrame.minY - panelSize.height - statusItemGap
            )
            let clampedOrigin = clampWindowOrigin(desiredOrigin, panelSize: panelSize, to: visibleFrame)
            if abs(desiredOrigin.x - clampedOrigin.x) > 0.5 || abs(desiredOrigin.y - clampedOrigin.y) > 0.5 {
                FileLogger.log("📐 \(owner) clamped origin from (\(desiredOrigin.x), \(desiredOrigin.y)) to (\(clampedOrigin.x), \(clampedOrigin.y)); anchorFrame=\(anchorFrame.debugDescription), visibleFrame=\(visibleFrame.debugDescription)")
            }
            return clampedOrigin
        }

        if let preferredAnchorPoint {
            let screen = screenContaining(preferredAnchorPoint) ?? NSScreen.main
            let visibleFrame = screen?.visibleFrame ?? screen?.frame ?? .zero
            let desiredOrigin = NSPoint(
                x: preferredAnchorPoint.x - (panelSize.width / 2),
                y: visibleFrame.maxY - panelSize.height - screenEdgePadding
            )
            let clampedOrigin = clampWindowOrigin(desiredOrigin, panelSize: panelSize, to: visibleFrame)
            FileLogger.log("📐 \(owner) using preferredAnchorPoint fallback: point=\(preferredAnchorPoint), origin=\(clampedOrigin)")
            return clampedOrigin
        }

        FileLogger.log("⚠️ \(owner): No status item frame found. Using fallback.")
        if let screen = NSScreen.main {
            let visibleFrame = screen.visibleFrame
            let fallback = NSRect(x: visibleFrame.maxX - 40, y: visibleFrame.maxY - 10, width: 22, height: 22)
            let desiredOrigin = NSPoint(
                x: fallback.midX - (panelSize.width / 2),
                y: fallback.minY - panelSize.height - statusItemGap
            )
            return clampWindowOrigin(desiredOrigin, panelSize: panelSize, to: visibleFrame)
        }

        FileLogger.log("❌ \(owner): Could not determine target frame.")
        return nil
    }
}

// MARK: - 胶囊底材质

/// HUD 胶囊底形态判定（纯函数，矩阵回归输入）：特效关态纯色退化
///（AirLaneVisualEffectsPreference 生效值为闸）；开态毛玻璃按外观深浅
/// 取材——深色 hudWindow、浅色 menu（设置窗材质先例口径）。
enum TransferHUDCapsuleBackdropKind: Equatable {
    case flat
    case vibrancy(material: NSVisualEffectView.Material)

    static func resolve(effectsEnabled: Bool, isDark: Bool) -> TransferHUDCapsuleBackdropKind {
        guard effectsEnabled else { return .flat }
        return .vibrancy(material: isDark ? .hudWindow : .menu)
    }
}

/// 毛玻璃胶囊底：材质随窗口有效外观即时切换（深色 HUD 深玻璃、浅色
/// menu 近白毛玻璃——AirLaneSettingsMaterialView 同口径）。
@MainActor
final class TransferHUDVibrancyBackdrop: NSVisualEffectView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyMaterial(for: effectiveAppearance)
    }

    func applyMaterial(for appearance: NSAppearance) {
        material = appearance.matchesDarkAppearance ? .hudWindow : .menu
    }
}

/// 特效关态的纯色胶囊底：绘制动态窗底色（浅深随系统外观自动重渲），
/// 零模糊合成。
@MainActor
final class TransferHUDFlatBackdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

// MARK: - 内容视图

private enum TransferHUDMetrics {
    static let windowSize = NSSize(width: 280, height: 72)
    static let capsuleCornerRadius: CGFloat = 24
    static let capsuleHorizontalPadding: CGFloat = 14
    static let capsuleTopPadding: CGFloat = 13
    static let capsuleBottomPadding: CGFloat = 10
    static let iconSize: CGFloat = 20
    static let iconSymbolPointSize: CGFloat = 15
    static let elementGap: CGFloat = 8
    static let progressBarWidth: CGFloat = 60
    static let progressBarHeight: CGFloat = 5
}

/// HUD 内容视图：胶囊盒子（毛玻璃/纯色互斥同位双底）+ 一行进度元素
/// （方向图标+百分比+细进度条+状态短文）+ 底部提示行。全胶囊热区：
/// hitTest 恒返回本视图——子视图（图标/进度条/文案）不吞事件，点击由
/// mouseDown 统一转发窗口路由（避 hit-test 盲区）。
@MainActor
final class TransferHUDContentView: NSView {
    let capsuleBox = NSView()
    let vibrancyBackdrop = TransferHUDVibrancyBackdrop()
    let flatBackdrop = TransferHUDFlatBackdrop()
    let iconView = NSImageView()
    let percentLabel = NSTextField(labelWithString: "")
    let progressBar = RoundedProgressView()
    let statusLabel = NSTextField(labelWithString: "")
    let hintLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true

        capsuleBox.wantsLayer = true
        capsuleBox.layer?.cornerRadius = TransferHUDMetrics.capsuleCornerRadius
        capsuleBox.layer?.masksToBounds = true
        capsuleBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capsuleBox)

        vibrancyBackdrop.state = .active
        vibrancyBackdrop.blendingMode = .behindWindow
        vibrancyBackdrop.translatesAutoresizingMaskIntoConstraints = false
        capsuleBox.addSubview(vibrancyBackdrop)

        flatBackdrop.translatesAutoresizingMaskIntoConstraints = false
        capsuleBox.addSubview(flatBackdrop)

        iconView.symbolConfiguration = .init(
            pointSize: TransferHUDMetrics.iconSymbolPointSize,
            weight: .semibold
        )
        iconView.contentTintColor = .labelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        capsuleBox.addSubview(iconView)

        percentLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        percentLabel.textColor = .secondaryLabelColor
        percentLabel.translatesAutoresizingMaskIntoConstraints = false
        capsuleBox.addSubview(percentLabel)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        capsuleBox.addSubview(progressBar)

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .labelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 1
        statusLabel.cell?.truncatesLastVisibleLine = true
        statusLabel.cell?.wraps = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        capsuleBox.addSubview(statusLabel)

        hintLabel.font = .systemFont(ofSize: 10, weight: .regular)
        hintLabel.textColor = .tertiaryLabelColor
        hintLabel.maximumNumberOfLines = 1
        hintLabel.cell?.wraps = false
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        capsuleBox.addSubview(hintLabel)

        NSLayoutConstraint.activate([
            capsuleBox.topAnchor.constraint(equalTo: topAnchor),
            capsuleBox.bottomAnchor.constraint(equalTo: bottomAnchor),
            capsuleBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            capsuleBox.trailingAnchor.constraint(equalTo: trailingAnchor),

            vibrancyBackdrop.topAnchor.constraint(equalTo: capsuleBox.topAnchor),
            vibrancyBackdrop.bottomAnchor.constraint(equalTo: capsuleBox.bottomAnchor),
            vibrancyBackdrop.leadingAnchor.constraint(equalTo: capsuleBox.leadingAnchor),
            vibrancyBackdrop.trailingAnchor.constraint(equalTo: capsuleBox.trailingAnchor),

            flatBackdrop.topAnchor.constraint(equalTo: capsuleBox.topAnchor),
            flatBackdrop.bottomAnchor.constraint(equalTo: capsuleBox.bottomAnchor),
            flatBackdrop.leadingAnchor.constraint(equalTo: capsuleBox.leadingAnchor),
            flatBackdrop.trailingAnchor.constraint(equalTo: capsuleBox.trailingAnchor),

            iconView.topAnchor.constraint(equalTo: capsuleBox.topAnchor, constant: TransferHUDMetrics.capsuleTopPadding),
            iconView.leadingAnchor.constraint(equalTo: capsuleBox.leadingAnchor, constant: TransferHUDMetrics.capsuleHorizontalPadding),
            iconView.widthAnchor.constraint(equalToConstant: TransferHUDMetrics.iconSize),
            iconView.heightAnchor.constraint(equalToConstant: TransferHUDMetrics.iconSize),

            percentLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: TransferHUDMetrics.elementGap),
            percentLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            progressBar.leadingAnchor.constraint(equalTo: percentLabel.trailingAnchor, constant: TransferHUDMetrics.elementGap),
            progressBar.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            progressBar.widthAnchor.constraint(equalToConstant: TransferHUDMetrics.progressBarWidth),
            progressBar.heightAnchor.constraint(equalToConstant: TransferHUDMetrics.progressBarHeight),

            statusLabel.leadingAnchor.constraint(equalTo: progressBar.trailingAnchor, constant: TransferHUDMetrics.elementGap),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: capsuleBox.trailingAnchor, constant: -TransferHUDMetrics.capsuleHorizontalPadding),
            statusLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            hintLabel.centerXAnchor.constraint(equalTo: capsuleBox.centerXAnchor),
            hintLabel.bottomAnchor.constraint(equalTo: capsuleBox.bottomAnchor, constant: -TransferHUDMetrics.capsuleBottomPadding),
            hintLabel.topAnchor.constraint(greaterThanOrEqualTo: iconView.bottomAnchor, constant: 4)
        ])
    }

    /// 胶囊底形态落位：特效开→毛玻璃、关→纯色（互斥同位切换，元素层
    /// 不动）。呈现时与构造时各评估一次。
    func updateCapsuleBackdrop(effectsEnabled: Bool) {
        vibrancyBackdrop.isHidden = !effectsEnabled
        flatBackdrop.isHidden = effectsEnabled
    }

    // 全胶囊热区：子视图一律不接事件，命中恒归本视图。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        (window as? TransferHUDWindow)?.handleCapsuleClick()
    }
}

// MARK: - HUD 窗口

/// 传输进度紧凑 HUD 胶囊：接收与发送纯进度的呈现载体（音量 HUD 式
/// 非激活胶囊），不常驻、可点收起、可发现（底部提示行）。实现
/// FloatingBatchProgressSurface——出站批次 presenter 经协议驱动本载体
///（拖放与菜单同管道）；接收会话经本类专属接口驱动（宽限/终态自隐
/// 独立于发送批次件，每会话一个）。预览期呈现抑制防与 dropZone 大窗
/// 同锚重叠（M4）。
@MainActor
final class TransferHUDWindow: NSPanel, FloatingBatchProgressSurface {
    let hudView = TransferHUDContentView()

    // MARK: 呈现语义状态（协议成员）

    private(set) var transferDirection: DropZoneTransferDirection = .idle
    private(set) var isShowingSuccess = false
    private(set) var isShowingError = false
    var isPerformingDrop = false
    private var statusTextKey = ""

    // MARK: 点击收起分口径回调（HUD 自隐后宿主侧效应）

    /// 接收口径：宿主做菜单刷新（进度行兜底）。不置
    /// isRequestingInBackground——该位驱动发送请求等待行，接收置位会
    /// 出错行。
    var onReceivingTransferClick: (() -> Void)?
    /// 发送口径：宿主维持 onClickDuringTransfer 语义的侧效应（活动指示
    /// 刷新+菜单刷新）。
    var onSendingTransferClick: (() -> Void)?

    // MARK: 预览期呈现抑制（M4）

    /// 呈现抑制判定：返回 true 时 show 转为待呈现（防与 dropZone 大窗
    /// 同锚重叠），预览收尾由宿主调 presentDeferredPresentationIfNeeded
    /// 兑现。
    var presentationSuppressionCheck: (() -> Bool)?
    private var deferredStatusItem: NSStatusItem?

    // MARK: 接收会话计时（独立路径）

    private let incomingGraceInterval: TimeInterval
    private let incomingSuccessDismissInterval: TimeInterval
    private let incomingFailureDismissInterval: TimeInterval
    private var incomingGraceTask: Task<Void, Never>?
    private var incomingDismissTask: Task<Void, Never>?

    init(
        incomingGraceInterval: TimeInterval = 8,
        incomingSuccessDismissInterval: TimeInterval = 1.2,
        incomingFailureDismissInterval: TimeInterval = 3
    ) {
        self.incomingGraceInterval = incomingGraceInterval
        self.incomingSuccessDismissInterval = incomingSuccessDismissInterval
        self.incomingFailureDismissInterval = incomingFailureDismissInterval
        super.init(
            contentRect: NSRect(origin: NSPoint(x: -9999, y: -9999), size: TransferHUDMetrics.windowSize),
            styleMask: [.borderless, .nonactivatingPanel, .hudWindow],
            backing: .buffered,
            defer: false
        )
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .transient]
        alphaValue = 0
        ignoresMouseEvents = true
        contentView = hudView
        applyIdleVisuals()
        updateCapsuleBackdrop()
    }

    /// 胶囊底当前生效形态（自测断言面）：flat/vibrancy 互斥同位。
    var activeCapsuleBackdropKind: TransferHUDCapsuleBackdropKind {
        hudView.vibrancyBackdrop.isHidden
            ? .flat
            : .vibrancy(material: hudView.vibrancyBackdrop.material)
    }

    // MARK: FloatingBatchProgressSurface

    func setTransferDirection(_ direction: DropZoneTransferDirection) {
        transferDirection = direction
        guard !isShowingSuccess, !isShowingError else { return }
        applyStatusText()
        iconViewApply(symbolName: direction.symbolName, tint: .labelColor)
    }

    func setStatusText(_ key: String) {
        statusTextKey = key
        applyStatusText()
    }

    func setProgress(_ value: Double, direction: DropZoneTransferDirection) {
        // 终态呈现期内进度不覆写；方向路由：载体承载另一方向会话时丢弃。
        guard !isShowingSuccess, isPerformingDrop else { return }
        guard direction == transferDirection else { return }
        let clamped = max(0, min(1, value))
        hudView.progressBar.progress = clamped
        hudView.percentLabel.stringValue = "\(Int(clamped * 100))%"
    }

    func showSuccess(text: String) {
        guard !isShowingSuccess else {
            isPerformingDrop = false
            return
        }
        cancelIncomingTimers()
        isShowingSuccess = true
        isPerformingDrop = false
        applyTerminalStatusText(key: text, tint: .systemGreen)
        iconViewApply(symbolName: "checkmark.circle.fill", tint: .systemGreen)
        applyHintText()
    }

    func showError(message: String) {
        cancelIncomingTimers()
        isShowingError = true
        isShowingSuccess = false
        isPerformingDrop = false
        applyTerminalStatusText(key: message, tint: .systemRed)
        iconViewApply(symbolName: "exclamationmark.triangle.fill", tint: .systemRed)
        applyHintText()
    }

    func resetFromSuccess() {
        cancelIncomingTimers()
        isShowingSuccess = false
        isShowingError = false
        isPerformingDrop = false
        transferDirection = .idle
        statusTextKey = ""
        applyIdleVisuals()
    }

    func show(under statusItem: NSStatusItem) {
        if let presentationSuppressionCheck, presentationSuppressionCheck() {
            deferredStatusItem = statusItem
            return
        }
        deferredStatusItem = nil
        updateCapsuleBackdrop()
        ignoresMouseEvents = false
        if let targetOrigin = FloatingPanelAnchoring.resolveTargetOrigin(
            panelSize: frame.size,
            preferredAnchorPoint: nil,
            statusItem: statusItem,
            owner: "TransferHUDWindow"
        ) {
            if !isVisible || abs(frame.origin.x - targetOrigin.x) > 1 || abs(frame.origin.y - targetOrigin.y) > 1 {
                setFrameOrigin(targetOrigin)
            }
        }
        if !isVisible {
            orderFront(nil) // 非激活面板，不夺焦点
        }
        alphaValue = 1
    }

    /// 即时退场：呈现/收起语义与窗口可见性同步判定（alpha 模型直置、
    /// orderOut 直落）——收起、复显与终态相位判定不依赖动画完成回调，
    /// 零完成竞态面。退场同时作废待呈现位（宽限收起/后台化/终态自隐
    /// 的会话不被预览收尾复活）。传输进行相位位保留（收起不清位——
    /// 终态/新会话负责复位）；非进行相位退场时复位陈旧终态。
    func hide() {
        deferredStatusItem = nil
        alphaValue = 0
        ignoresMouseEvents = true
        orderOut(nil)
        if !isPerformingDrop {
            resetFromSuccess()
        }
    }

    // MARK: 接收会话接口（grace 独立路径）

    /// 接收会话开始：复位陈旧终态、切接收方向、落状态行、进度归零、
    /// 传输进行位置位并呈现，启动接收侧宽限计时。计时起点=本调用；
    /// 每会话一个（新会话取消旧计时）；收起/grace 按会话——本会话被
    /// 收起后进度只更新状态不 re-show，新会话照常弹出。
    func showIncomingTransferStarted(statusText: String, under statusItem: NSStatusItem) {
        resetFromSuccess()
        setTransferDirection(.receiving)
        setStatusText(statusText)
        isPerformingDrop = true
        setProgress(0, direction: .receiving)
        show(under: statusItem)
        startIncomingGrace()
    }

    /// 接收会话终态：终态恒 re-show（与收起态无关）；宽限取消；成功
    /// ✓ 1.2 秒/失败 3 秒自隐（错误钉扎守卫：自隐时点仍在错误态才隐，
    /// 新终态窗替换不误隐）。
    func showIncomingCompletion(success: Bool, message: String, under statusItem: NSStatusItem) {
        cancelIncomingGrace()
        if success {
            showSuccess(text: message)
        } else {
            showError(message: message)
        }
        show(under: statusItem)
        let interval = success ? incomingSuccessDismissInterval : incomingFailureDismissInterval
        startIncomingTerminalDismiss(after: interval, errorPinned: !success)
    }

    /// 兑现预览期被抑制的呈现（M4 flush）：抑制解除后由预览收尾点调
    /// 用；仍抑制时保持待呈现。
    func presentDeferredPresentationIfNeeded() {
        guard let deferredStatusItem else { return }
        show(under: deferredStatusItem)
    }

    // MARK: 点击路由（全胶囊热区）

    /// 胶囊点击路由：终态自隐期点击=立即收起（待发自隐一并收口）；
    /// 传输进行中点击=收起（HUD 自隐、传输继续）+ 分口径回调（接收/
    /// 发送的宿主侧效应）。
    func handleCapsuleClick() {
        if isShowingSuccess || isShowingError {
            cancelIncomingTerminalDismiss()
            hide()
            return
        }
        guard isPerformingDrop else {
            hide()
            return
        }
        cancelIncomingGrace() // 收起即收口本会话宽限
        hide()
        switch transferDirection {
        case .receiving:
            onReceivingTransferClick?()
        case .sending, .idle:
            onSendingTransferClick?()
        }
    }

    // MARK: 接收计时器

    private func startIncomingGrace() {
        cancelIncomingGrace()
        let nanoseconds = Self.nanoseconds(from: incomingGraceInterval)
        incomingGraceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.incomingGraceExpired()
        }
    }

    /// 宽限到期：接收会话仍未终态即自动收起（传输继续，菜单进度行
    /// 兜底）。相位守卫：终态已到/载体被新会话接管（方向或相位漂移）
    /// 时空转退出。
    @MainActor
    private func incomingGraceExpired() {
        guard transferDirection == .receiving, isPerformingDrop,
              !isShowingSuccess, !isShowingError else { return }
        hide()
    }

    private func startIncomingTerminalDismiss(after interval: TimeInterval, errorPinned: Bool) {
        cancelIncomingTerminalDismiss()
        let nanoseconds = Self.nanoseconds(from: interval)
        incomingDismissTask = Task { [weak self, errorPinned] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.hideIncomingTerminalIfPinned(errorPinned: errorPinned)
        }
    }

    @MainActor
    private func hideIncomingTerminalIfPinned(errorPinned: Bool) {
        if errorPinned, !isShowingError { return }
        hide()
    }

    private func cancelIncomingGrace() {
        incomingGraceTask?.cancel()
        incomingGraceTask = nil
    }

    private func cancelIncomingTerminalDismiss() {
        incomingDismissTask?.cancel()
        incomingDismissTask = nil
    }

    private func cancelIncomingTimers() {
        cancelIncomingGrace()
        cancelIncomingTerminalDismiss()
    }

    // MARK: 视觉落位

    private func applyIdleVisuals() {
        iconViewApply(symbolName: DropZoneTransferDirection.idle.symbolName, tint: .labelColor)
        hudView.statusLabel.textColor = .labelColor
        hudView.statusLabel.stringValue = ""
        hudView.percentLabel.stringValue = "0%"
        hudView.progressBar.progress = 0
        applyHintText()
    }

    private func applyStatusText() {
        hudView.statusLabel.textColor = .labelColor
        hudView.statusLabel.stringValue =
            transferDirection.statusPrefix + AirLaneLocalization.localized(statusTextKey)
    }

    private func applyTerminalStatusText(key: String, tint: NSColor) {
        hudView.statusLabel.textColor = tint
        hudView.statusLabel.stringValue =
            transferDirection.statusPrefix + AirLaneLocalization.localized(key)
    }

    private func iconViewApply(symbolName: String, tint: NSColor) {
        hudView.iconView.image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: "Transfer"
        )
        hudView.iconView.contentTintColor = tint
    }

    /// 底部提示行：进行中「点击收起 · 传输继续」（传输未断——可发现性
    /// 口径）；终态自隐期切换「点击关闭」（传输已结束，「传输继续」
    /// 失实）。
    private func applyHintText() {
        let key = (isShowingSuccess || isShowingError)
            ? "Click to close"
            : "Click to dismiss · Transfer continues"
        hudView.hintLabel.stringValue = AirLaneLocalization.localized(key)
    }

    private func updateCapsuleBackdrop() {
        hudView.updateCapsuleBackdrop(
            effectsEnabled: AirLaneVisualEffectsPreference.effectiveValue
        )
    }

    private static func nanoseconds(from interval: TimeInterval) -> UInt64 {
        UInt64(max(interval, 0) * 1_000_000_000)
    }
}
