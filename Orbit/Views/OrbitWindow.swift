//
//  OrbitWindow.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import AppKit
import SwiftUI

/// 自定义透明面板
class OrbitPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)

        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.isMovableByWindowBackground = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.hidesOnDeactivate = false
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = false
    }
}

/// 文件拖拽容器视图 - 包装 SwiftUI 内容并处理文件拖拽
class DragDropContainerView: NSView {
    /// 文件拖拽代理
    weak var fileDragDelegate: FileDragDelegate?

    /// 窗口中心位置（用于判断是否在中心区域）
    var viewCenter: CGPoint {
        CGPoint(x: bounds.width / 2, y: bounds.height / 2)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // 注册接受文件拖拽
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let urls = FileDragDropService.shared.extractFileURLs(from: sender),
              fileDragDelegate?.fileDragEntered(urls: urls) == true else { return [] }
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let overCenter = isLocationOverCenter(convert(sender.draggingLocation, from: nil))
        let mask = sender.draggingSourceOperationMask
        let operation = fileDragDelegate?.fileDragUpdated(
            isOverCenter: overCenter, allowed: Self.allowedOperations(mask, modifiers: NSEvent.modifierFlags)
        ) ?? []
        // 系统只接受 mask 中的操作。分享、移到废纸篓还是用应用打开，由当时的提示和选中的卡片决定，与返回值无关。
        return mask.contains(operation) ? operation : mask
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        fileDragDelegate?.fileDragExited()
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        fileDragDelegate?.fileDragExited()
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let urls = FileDragDropService.shared.extractFileURLs(from: sender) else {
            fileDragDelegate?.fileDragExited()
            return false
        }
        let overCenter = isLocationOverCenter(convert(sender.draggingLocation, from: nil))
        return fileDragDelegate?.fileDragPerformed(
            urls: urls, isOverCenter: overCenter,
            allowed: Self.allowedOperations(sender.draggingSourceOperationMask, modifiers: NSEvent.modifierFlags)
        ) ?? false
    }

    /// 按住修饰键时，系统会把 mask 缩成一种操作，例如 ⌥ 只剩拷贝，这不代表来源的权限。圆环通常要按住修饰键才能保持打开。
    static func allowedOperations(_ mask: NSDragOperation, modifiers: NSEvent.ModifierFlags) -> NSDragOperation {
        mask.isEmpty || modifiers.isDisjoint(with: [.option, .command, .control]) ? mask : [.copy, .move]
    }

    private func isLocationOverCenter(_ location: CGPoint) -> Bool {
        let dx = location.x - viewCenter.x
        let dy = location.y - viewCenter.y
        let distance = sqrt(dx * dx + dy * dy)
        return distance < OrbitConfig.centerDropRadius
    }
}

/// 文件拖拽代理协议
protocol FileDragDelegate: AnyObject {
    func fileDragEntered(urls: [URL]) -> Bool
    func fileDragUpdated(isOverCenter: Bool, allowed: NSDragOperation) -> NSDragOperation
    func fileDragExited()
    func fileDragPerformed(urls: [URL], isOverCenter: Bool, allowed: NSDragOperation) -> Bool
}

/// 取消或重新展示后，旧的提交与动画回调不能继续操作圆环。
struct OrbitDismissalState {
    private(set) var presentationID = UUID()
    private(set) var isShowing = false
    private(set) var isDismissing = false
    private var isCommitPending = false
    var canInteract: Bool { isShowing && !isDismissing && !isCommitPending }

    mutating func begin() {
        presentationID = UUID()
        isShowing = true
        isDismissing = false
        isCommitPending = false
    }

    mutating func beginCommit() -> UUID? {
        guard canInteract else { return nil }
        isCommitPending = true
        return presentationID
    }

    mutating func failCommit() {
        presentationID = UUID()
        isCommitPending = false
    }

    func acceptsCompletion(for id: UUID) -> Bool {
        isShowing && presentationID == id
    }

    mutating func beginDismissal() -> UUID? {
        guard isShowing, !isDismissing else { return nil }
        presentationID = UUID()
        isCommitPending = false
        isDismissing = true
        return presentationID
    }

    mutating func close() {
        presentationID = UUID()
        isShowing = false
        isDismissing = false
        isCommitPending = false
    }
}

/// Turns scroll events into whole steps around the ring.
struct ScrollDial {
    static let travelPerStep: CGFloat = 30
    private var travel: CGFloat = 0

    /// - Returns: Positive when the fingers move down or right, whatever the scroll direction setting is.
    mutating func steps(deltaX: CGFloat, deltaY: CGFloat, isPrecise: Bool, isNatural: Bool,
                        isGestureStart: Bool, isMomentum: Bool) -> Int {
        if isGestureStart { travel = 0 }
        // Coasting after the fingers lift would run past the chosen card.
        guard !isMomentum else { return 0 }
        let delta = (abs(deltaX) > abs(deltaY) ? deltaX : deltaY) * (isNatural ? 1 : -1)
        // A wheel reports whole notches.
        guard isPrecise else { return delta == 0 ? 0 : (delta > 0 ? 1 : -1) }
        travel += delta
        let steps = (travel / Self.travelPerStep).rounded(.towardZero)
        travel -= steps * Self.travelPerStep
        return Int(steps)
    }
}

/// A paste belongs to a specific running instance and a single clipboard revision.
struct OrbitPaste {
    let target: AppInfo
    let changeCount: Int

    static func matchesCopy(beforeCopy: Int, receipt: Int, current: Int) -> Bool {
        receipt != beforeCopy && receipt == current
    }

    func canDeliver(frontmost: NSRunningApplication?, currentChangeCount: Int) -> Bool {
        target.matches(frontmost) && changeCount == currentChangeCount
    }
}

/// Orbit 弹窗控制器
final class OrbitWindowController: NSObject, FileDragDelegate, NSWindowDelegate {
    static let shared = OrbitWindowController()

    enum Confirmation {
        case release
        case explicit
        case copyOnly
    }

    /// Moving with a file, or with anything else that is being dragged, points at a card just the same.
    private static let pointerEvents: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]

    private var panel: OrbitPanel?
    private let ringCoordinator = OrbitRingCoordinator()
    private var localEventMonitor: Any?
    private var pointerMonitor: Any?
    private var toggleObserver: Any?
    private var cycleObserver: Any?
    private var dismissalState = OrbitDismissalState()
    private var previousFrontmostApp: AppInfo?
    private var scrollDial = ScrollDial()

    private override init() {
        super.init()
    }

    func show(at mousePosition: CGPoint, trigger: String?) {
        if dismissalState.isShowing {
            // A new trigger supersedes a pending clipboard request or closing animation.
            closePanel(reopening: true)
        }
        dismissalState.begin()
        previousFrontmostApp = currentContext()
        let anchorPosition = anchorPosition(for: mousePosition)
        ringCoordinator.prepareForShow(
            at: anchorPosition,
            contextAppId: previousFrontmostApp?.id,
            excludingProcessIdentifier: previousFrontmostApp?.processIdentifier,
            autoSelectFirstApp: trigger == "cmdTab"
        )
        if trigger == "cmdShiftTab" { ringCoordinator.appViewModel.selectPrevious() }

        createPanel(anchorPosition: anchorPosition)
        setupEventMonitors()
    }

    func confirm(_ source: Confirmation) {
        guard dismissalState.canInteract else { return }
        guard !ringCoordinator.isTransitioning else {
            dismissImmediately()
            return
        }
        let apps = ringCoordinator.appViewModel
        let clipboard = ringCoordinator.clipboardViewModel
        if source == .release {
            // The last movement may still be waiting behind the key that was released.
            followPointer()
            let canCommit = ringCoordinator.mode == .apps ? apps.canCommitOnRelease : clipboard.canCommitOnRelease
            guard canCommit else {
                startCloseAnimation()
                return
            }
        }
        guard let id = dismissalState.beginCommit() else { return }
        if ringCoordinator.mode == .apps {
            let activated = apps.activateSelectedApp()
            if !activated && source == .release {
                startCloseAnimation()
            } else {
                closePanel()
            }
            return
        }

        let beforeCopy = NSPasteboard.general.changeCount
        clipboard.copySelectedItem { [weak self] receipt in
            guard let self, self.dismissalState.acceptsCompletion(for: id) else { return }
            guard let receipt else {
                self.dismissalState.failCommit()
                return
            }
            guard OrbitPaste.matchesCopy(beforeCopy: beforeCopy, receipt: receipt, current: NSPasteboard.general.changeCount) else {
                self.ringCoordinator.clipboardViewModel.loadState = .failed(NSLocalizedString("clipboard.deck.changed", comment: ""))
                self.dismissalState.failCommit()
                return
            }
            let paste = source == .copyOnly ? nil : self.previousFrontmostApp.map { OrbitPaste(target: $0, changeCount: receipt) }
            if source == .release {
                self.startCloseAnimation(paste: paste)
            } else {
                self.closePanel(paste: paste)
            }
        }
    }

    func dismissImmediately() {
        guard dismissalState.isShowing else { return }
        closePanel()
    }

    private func startCloseAnimation(paste: OrbitPaste? = nil) {
        guard let id = dismissalState.beginDismissal() else { return }
        let finish = { [weak self] in
            guard let self, self.dismissalState.acceptsCompletion(for: id) else { return }
            self.closePanel(paste: paste)
        }
        let speed = OrbitConfig.dismissCollapseSpeed
        switch ringCoordinator.mode {
        case .apps:
            ringCoordinator.appViewModel.startCollapseAnimation(speed: speed, completion: finish)
        case .clipboard:
            ringCoordinator.clipboardViewModel.startCollapseAnimation(speed: speed, completion: finish)
        }
    }

    @MainActor
    private func createPanel(anchorPosition: CGPoint) {
        let screen = screenForPoint(anchorPosition)

        // 窗口大小根据应用数量动态调整
        let appCount = min(ringCoordinator.appViewModel.appCount, OrbitConfig.maxVisibleCards)
        let maxCount = max(appCount, ClipboardRingViewModel.maxVisibleCards)
        let size = ArcLayout.windowSize(forAppCount: max(maxCount, 6)) // 至少保证一定大小
        let windowSize = CGSize(width: size, height: size)

        let windowOrigin = NSPoint(
            x: anchorPosition.x - windowSize.width / 2,
            y: anchorPosition.y - windowSize.height / 2
        )
        let screenFrame = screen.visibleFrame
        let clampedOrigin = NSPoint(
            x: windowSize.width >= screenFrame.width
                ? screenFrame.minX
                : min(max(windowOrigin.x, screenFrame.minX), screenFrame.maxX - windowSize.width),
            y: windowSize.height >= screenFrame.height
                ? screenFrame.minY
                : min(max(windowOrigin.y, screenFrame.minY), screenFrame.maxY - windowSize.height)
        )

        let panel = OrbitPanel(
            contentRect: NSRect(origin: clampedOrigin, size: windowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Orbit"
        panel.setAccessibilityIdentifier("orbit.ring")

        // 创建拖拽容器视图
        let containerView = DragDropContainerView(frame: NSRect(origin: .zero, size: windowSize))
        containerView.fileDragDelegate = self
        containerView.autoresizingMask = [.width, .height]

        // 创建 SwiftUI 托管视图
        let hostingView = NSHostingView(
            rootView: OrbitRingContainerView(
                coordinator: ringCoordinator,
                onCommit: { [weak self] in
                    self?.confirm(.explicit)
                },
                onCancel: { [weak self] in
                    self?.dismissImmediately()
                }
            )
        )
        hostingView.frame = containerView.bounds
        hostingView.autoresizingMask = [.width, .height]

        // 将托管视图添加到容器中
        containerView.addSubview(hostingView)

        // 设置容器为窗口内容视图
        panel.contentView = containerView

        self.panel = panel
        panel.delegate = self
        panel.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let lostPanel = notification.object as? OrbitPanel, lostPanel === panel else { return }
        dismissImmediately()
    }

    private func anchorPosition(for mousePosition: CGPoint) -> CGPoint {
        guard OrbitConfig.lockRingToScreenCenter else { return mousePosition }
        let screen = screenForPoint(mousePosition)
        let screenFrame = screen.visibleFrame
        return CGPoint(x: screenFrame.midX, y: screenFrame.midY)
    }

    private func screenForPoint(_ point: CGPoint) -> NSScreen {
        NSScreen.screens.first { screen in
            screen.frame.contains(point)
        } ?? NSScreen.main ?? NSScreen.screens.first!
    }

    private func currentContext() -> AppInfo? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost != .current else { return nil }
        return AppInfo(frontmost)
    }

    private func closePanel(paste: OrbitPaste? = nil, reopening: Bool = false) {
        dismissalState.close()
        previousFrontmostApp = nil
        removeEventMonitors()
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        ringCoordinator.resetAfterDismiss()
        if !reopening { HotKeyService.shared.notifyOrbitDismissed() }

        // Let the nonactivating panel give up key focus before sending the paste to its owner.
        guard let paste else { return }
        let closedID = dismissalState.presentationID
        DispatchQueue.main.async { [weak self] in
            guard self?.dismissalState.presentationID == closedID, AXIsProcessTrusted(),
                  paste.canDeliver(frontmost: NSWorkspace.shared.frontmostApplication,
                                   currentChangeCount: NSPasteboard.general.changeCount) else { return }
            let source = CGEventSource(stateID: .privateState)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else { return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(paste.target.processIdentifier)
            up.postToPid(paste.target.processIdentifier)
        }
    }

    // MARK: - FileDragDelegate

    func fileDragEntered(urls: [URL]) -> Bool {
        guard dismissalState.canInteract, ringCoordinator.mode == .apps, !ringCoordinator.isTransitioning,
              !ringCoordinator.appViewModel.isVortexVisible else { return false }
        ringCoordinator.appViewModel.handleFileDragEntered(urls: urls)
        return true
    }

    func fileDragUpdated(isOverCenter: Bool, allowed: NSDragOperation) -> NSDragOperation {
        followPointer()
        return ringCoordinator.appViewModel.handleFileDragUpdated(isOverCenter: isOverCenter, allowed: allowed)
    }

    func fileDragExited() {
        ringCoordinator.appViewModel.handleFileDragExited()
    }

    func fileDragPerformed(urls: [URL], isOverCenter: Bool, allowed: NSDragOperation) -> Bool {
        guard dismissalState.canInteract, ringCoordinator.mode == .apps, !ringCoordinator.isTransitioning else { return false }
        followPointer()
        let accepted = ringCoordinator.appViewModel.handleFileDragPerformed(urls: urls, isOverCenter: isOverCenter, allowed: allowed)
        // The app that opens the files takes over.
        if accepted, !isOverCenter { startCloseAnimation() }
        return accepted
    }

    private func setupEventMonitors() {
        if toggleObserver == nil {
            toggleObserver = NotificationCenter.default.addObserver(
                forName: NSNotification.Name("OrbitToggleMode"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.dismissalState.canInteract else { return }
                    guard !self.ringCoordinator.appViewModel.isVortexVisible,
                          !self.ringCoordinator.appViewModel.fileDragState.hasFiles,
                          self.ringCoordinator.clipboardViewModel.canSwitchRing else { return }
                    self.ringCoordinator.toggleMode()
                }
            }
        }

        if cycleObserver == nil {
            cycleObserver = NotificationCenter.default.addObserver(
                forName: NSNotification.Name("OrbitCycleSelection"),
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let direction = notification.userInfo?["direction"] as? String
                MainActor.assumeIsolated {
                    self?.cycleSelection(backwards: direction == "previous")
                }
            }
        }

        if localEventMonitor == nil {
            localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.pointerEvents.union([.keyDown, .scrollWheel])) { [weak self] event in
                if Self.pointerEvents.contains(.init(type: event.type)) {
                    self?.followPointer()
                    return event
                }
                guard let self, event.window == self.panel else { return event }
                if event.type == .scrollWheel {
                    self.handleScroll(event)
                } else {
                    self.handleKeyEvent(event)
                }
                return nil
            }
        }

        // Beyond the panel the pointer is over other apps.
        if pointerMonitor == nil {
            pointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: Self.pointerEvents) { [weak self] _ in
                self?.followPointer()
            }
        }
    }

    private func followPointer() {
        guard dismissalState.canInteract, !ringCoordinator.isTransitioning,
              let frame = panel?.frame else { return }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        switch ringCoordinator.mode {
        case .apps: ringCoordinator.appViewModel.pointerMoved(around: center)
        case .clipboard: ringCoordinator.clipboardViewModel.pointerMoved(around: center)
        }
    }

    private func cycleSelection(backwards: Bool) {
        guard dismissalState.canInteract, !ringCoordinator.isTransitioning else { return }
        switch ringCoordinator.mode {
        case .apps:
            let apps = ringCoordinator.appViewModel
            backwards ? apps.selectPrevious() : apps.selectNext()
        case .clipboard:
            let clipboard = ringCoordinator.clipboardViewModel
            backwards ? clipboard.selectPrevious() : clipboard.selectNext()
        }
    }

    private var ringSelection: Int {
        ringCoordinator.mode == .apps ? ringCoordinator.appViewModel.selectedIndex : ringCoordinator.clipboardViewModel.selectedIndex
    }

    /// Two fingers turn the ring like a dial, with one tap of the trackpad per card.
    private func handleScroll(_ event: NSEvent) {
        let steps = scrollDial.steps(
            deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
            isPrecise: event.hasPreciseScrollingDeltas, isNatural: event.isDirectionInvertedFromDevice,
            isGestureStart: event.phase == .began, isMomentum: !event.momentumPhase.isEmpty
        )
        for _ in 0..<abs(steps) {
            let previous = ringSelection
            cycleSelection(backwards: steps < 0)
            if ringSelection != previous { Haptics.play(.selection) }
        }
    }

    private func handleKeyEvent(_ event: NSEvent) {
        if event.keyCode == 53 {
            dismissImmediately()
            return
        }
        guard dismissalState.canInteract, !ringCoordinator.isTransitioning else { return }
        if ringCoordinator.mode == .apps {
            let result = ringCoordinator.appViewModel.handleKeyPress(
                event.keyCode,
                characters: event.characters,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifierFlags: event.modifierFlags
            )
            if result == .activateAndDismiss { confirm(.explicit) }
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            if !event.isARepeat, !ringCoordinator.clipboardViewModel.recover() { confirm(.explicit) }
            return
        }

        if event.keyCode == 51 || event.keyCode == 117 { // Delete / Forward Delete
            if !event.isARepeat { ringCoordinator.clipboardViewModel.deleteSelectedItem() }
            return
        }

        if event.charactersIgnoringModifiers?.lowercased() == "c" {
            if !event.isARepeat { confirm(.copyOnly) }
            return
        }

        _ = ringCoordinator.clipboardViewModel.handleKeyPress(
            event.keyCode,
            characters: event.characters,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifierFlags: event.modifierFlags
        )
    }

    private func removeEventMonitors() {
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
        if let monitor = pointerMonitor {
            NSEvent.removeMonitor(monitor)
            pointerMonitor = nil
        }
        if let observer = toggleObserver {
            NotificationCenter.default.removeObserver(observer)
            toggleObserver = nil
        }
        if let observer = cycleObserver {
            NotificationCenter.default.removeObserver(observer)
            cycleObserver = nil
        }
    }
}

/// 主视图
struct OrbitMainView: View {
    @ObservedObject var hotKeyService = HotKeyService.shared
    @State private var hasPermission = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "circle.hexagongrid.circle")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)

            Text("Orbit")
                .font(.largeTitle)
                .fontWeight(.bold)

            if hasPermission {
                VStack(spacing: 8) {
                    Label(
                        OrbitConfig.triggerHelpText(
                            longPressKey: "main.help.trigger",
                            shortcutKey: "main.help.trigger.custom",
                            disabledKey: "main.help.trigger.disabled"
                        ),
                        systemImage: "keyboard"
                    )
                        .foregroundColor(.secondary)

                    Text("main.help.hint")
                        .font(.caption)
                        .foregroundColor(.gray)
                }
            } else {
                VStack(spacing: 12) {
                    Text("main.permission.required")
                        .font(.headline)
                        .foregroundColor(.orange)

                    Text("main.permission.details")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Button("main.permission.open_settings") {
                        openAccessibilitySettings()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("main.permission.check") {
                        checkPermission()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(40)
        .frame(minWidth: 300, minHeight: 250)
        .onAppear {
            checkPermission()
        }
    }

    private func checkPermission() {
        hasPermission = HotKeyService.checkAccessibilityPermission()
        if hasPermission {
            hotKeyService.startListening()
        }
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
