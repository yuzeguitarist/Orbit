//
//  OrbitViewModel.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import AppKit
import Foundation
import Observation
import SwiftUI

/// Orbit 主视图模型
/// 管理应用列表、选中状态、动画状态等
@MainActor
@Observable
final class OrbitViewModel {
    // MARK: - Observable State

    /// 当前运行的应用列表
    private(set) var apps: [AppInfo] = []

    /// 当前选中的应用索引
    private(set) var selectedIndex: Int = -1 {
        didSet { if selectedIndex >= 0 { pageIndex = selectedIndex / OrbitConfig.maxVisibleCards } }
    }

    /// The page on show, which stays when nothing on it is selected.
    private(set) var pageIndex = 0

    /// UI 是否正在展开动画中
    var isExpanding = false

    /// UI 是否完全展开
    var isFullyExpanded = false

    /// 每个卡片的动画进度（0-1）
    var cardAnimationProgress: [Double] = []

    /// 鼠标锚点位置
    @ObservationIgnored var anchorPosition: CGPoint = .zero

    // MARK: - 拖拽相关属性

    /// 每个卡片的拖拽状态（同一应用可有多个运行实例）
    private(set) var cardDragStates: [pid_t: CardDragState] = [:]

    /// 每个卡片的消散进度（同一应用可有多个运行实例）
    private(set) var cardDissolveProgress: [pid_t: Double] = [:]

    var isVortexVisible: Bool { !cardDragStates.isEmpty }
    @ObservationIgnored private var requiresExplicitSelection = false

    var canCommitOnRelease: Bool {
        let idx = selectedIndex
        return idx >= 0 && idx < apps.count && !requiresExplicitSelection && !isVortexVisible && fileDragState.centerOperations.isEmpty
    }

    /// 文件拖拽状态
    private(set) var fileDragState: FileDragState = .idle

    /// AirDrop 指示器状态
    var airDropIndicatorState: AirDropIndicatorState = .hidden {
        didSet { if airDropIndicatorState != .vortex { trashPromptShown = false } }
    }
    @ObservationIgnored var trashPromptShown = false
    @ObservationIgnored var pointer = RingPointer()

    /// AirDrop 转旋涡的计时器
    @ObservationIgnored private let dropTimer = CenterDropTimer()

    // MARK: - Private Properties

    @ObservationIgnored private var letterMatchCache: [Character: [Int]] = [:] // 首字母匹配缓存
    @ObservationIgnored private var currentLetterIndex: [Character: Int] = [:] // 当前字母循环索引
    @ObservationIgnored private var contextAppId: String?
    @ObservationIgnored private var animationSequenceId = UUID()
    @ObservationIgnored private var dissolveSequenceIds: [pid_t: UUID] = [:]
    @ObservationIgnored private var deferredCollapse: (speed: Double, completion: () -> Void)?

    private var visibleCount: Int {
        min(apps.count, OrbitConfig.maxVisibleCards)
    }

    // MARK: - Computed Properties

    var pageCount: Int {
        (apps.count + OrbitConfig.maxVisibleCards - 1) / OrbitConfig.maxVisibleCards
    }

    /// Keep the global indices so a displayed card always commits the same process.
    var visibleApps: ArraySlice<AppInfo> {
        let allApps = apps
        let start = pageIndex * OrbitConfig.maxVisibleCards
        let end = min(allApps.count, start + OrbitConfig.maxVisibleCards)
        return start < end ? allApps[start..<end] : allApps[0..<0]
    }

    var vortexProximity: CGFloat {
        let drags = cardDragStates
        guard let (pid, state) = drags.first else { return 0 }
        let allApps = apps
        let start = pageIndex * OrbitConfig.maxVisibleCards
        let end = min(allApps.count, start + OrbitConfig.maxVisibleCards)
        var found = -1
        var idx = start
        while idx < end {
            if allApps[idx].processIdentifier == pid {
                found = idx
                break
            }
            idx += 1
        }
        guard found >= 0 else { return 0 }
        let slot = found - start
        let progress = cardAnimationProgress
        let animProgress = slot < progress.count ? progress[slot] : 0
        let layout = ArcLayout(index: slot, totalCount: end - start, selectedIndex: -1,
                               animationProgress: animProgress)
        let origin = layout.cardPosition(relativeTo: .zero)
        let distance = hypot(origin.x + state.offset.width, origin.y + state.offset.height)
        let radius = OrbitConfig.vortexActivationRadius
        if distance <= radius { return 1 - 0.25 * distance / radius }
        return max(0, 0.75 * (layout.radius - distance) / (layout.radius - radius))
    }

    /// 当前选中的应用
    var selectedApp: AppInfo? {
        guard selectedIndex >= 0 && selectedIndex < apps.count else { return nil }
        return apps[selectedIndex]
    }

    /// The app a file would be dropped on: the selected one, while the pointer is what selects it.
    var pointedApp: AppInfo? {
        guard !requiresExplicitSelection, pointer.slot == selectedIndex - visibleApps.startIndex else { return nil }
        return selectedApp
    }

    /// 应用数量
    var appCount: Int {
        apps.count
    }

    // MARK: - Initialization

    init(apps: [AppInfo] = []) {
        self.apps = apps
        buildLetterCache()
    }

    // MARK: - Public Methods

    func setContextAppId(_ id: String?) {
        contextAppId = id
    }

    func resetPresentationState() {
        contextAppId = nil
        resetAnimationState()
    }

    /// 刷新应用列表
    func refreshApps(excludingProcessIdentifier: pid_t? = nil) {
        apps = AppListService.shared.getRunningApps(excludingProcessIdentifier: excludingProcessIdentifier)
        selectedIndex = -1
        pageIndex = 0
        resetAnimationState()
        buildLetterCache()
    }

    /// 设置锚点位置（鼠标位置）
    func setAnchorPosition(_ position: CGPoint) {
        anchorPosition = position
    }

    /// 开始展开动画 - 扇形旋转展开效果
    func startExpandAnimation() {
        let animationSequenceId = UUID()
        self.animationSequenceId = animationSequenceId
        isExpanding = true
        isFullyExpanded = false
        pointer.reset()
        let count = visibleCount
        let speed = OrbitConfig.ringAnimationSpeed
        let clampedSpeed = max(speed, 0.1)
        let response = 0.35 / clampedSpeed
        let delayStep = OrbitConfig.cardStaggerDelay / clampedSpeed
        cardAnimationProgress = Array(repeating: 0, count: count)

        // 依次展开每个卡片，像扇子一样旋转展开
        for i in 0 ..< count {
            let delay = Double(i) * delayStep
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                guard self.animationSequenceId == animationSequenceId else { return }
                guard i < self.cardAnimationProgress.count else { return }
                withAnimation(.spring(response: response, dampingFraction: 0.75)) {
                    self.cardAnimationProgress[i] = 1.0
                }
            }
        }

        // 动画完成后标记为完全展开
        let totalDuration = 0.4 / clampedSpeed + Double(count) * delayStep
        DispatchQueue.main.asyncAfter(deadline: .now() + totalDuration) { [weak self] in
            guard let self else { return }
            guard self.animationSequenceId == animationSequenceId else { return }
            self.isExpanding = false
            self.isFullyExpanded = true
        }
    }

    /// 开始收起动画 - 扇形收拢效果
    func startCollapseAnimation(speed: Double = 1.0, completion: @escaping () -> Void) {
        // Keep the drop's coordinate space fixed until its animation finishes.
        if !dissolveSequenceIds.isEmpty {
            deferredCollapse = (speed, completion)
            return
        }
        let animationSequenceId = UUID()
        self.animationSequenceId = animationSequenceId
        isExpanding = false
        isFullyExpanded = false
        // Discard unconfirmed gestures before a late mouse-up can request a quit.
        cardDragStates.removeAll()
        if fileDragState.hasFiles { handleFileDragExited() }
        let count = visibleCount
        let clampedSpeed = max(speed * OrbitConfig.ringAnimationSpeed, 0.1)
        let response = 0.3 / clampedSpeed
        let delayStep = 0.02 / clampedSpeed

        // 从最后一张卡片开始收起，逆向扇形收拢
        for i in (0 ..< count).reversed() {
            let delay = Double(count - 1 - i) * delayStep // 稍快的收起节奏
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                guard self.animationSequenceId == animationSequenceId else { return }
                guard i < self.cardAnimationProgress.count else { return }
                withAnimation(.spring(response: response, dampingFraction: 0.85)) {
                    self.cardAnimationProgress[i] = 0
                }
            }
        }

        // 收起完成回调
        let totalDuration = 0.35 / clampedSpeed + Double(count) * delayStep
        DispatchQueue.main.asyncAfter(deadline: .now() + totalDuration) { [weak self] in
            guard let self else { return }
            guard self.animationSequenceId == animationSequenceId else { return }
            completion()
        }
    }

    // MARK: - Selection Methods

    func changePage(by step: Int) {
        guard pageCount > 1, !isVortexVisible else { return }
        let page = (pageIndex + step + pageCount) % pageCount
        selectByIndex(page * OrbitConfig.maxVisibleCards)
    }

    /// 选择下一个（顺时针）
    func selectNext() {
        guard !apps.isEmpty else { return }
        selectByIndex(selectedIndex < 0 ? visibleApps.startIndex : (selectedIndex + 1) % apps.count)
    }

    /// 选择上一个（逆时针）
    func selectPrevious() {
        guard !apps.isEmpty else { return }
        selectByIndex((max(selectedIndex, visibleApps.startIndex) - 1 + apps.count) % apps.count)
    }

    /// 通过数字选择（1-9）
    func selectByNumber(_ number: Int) {
        guard (1...9).contains(number) else { return }
        selectByIndex(visibleApps.startIndex + number - 1)
    }

    /// 通过索引直接选择
    func selectByIndex(_ index: Int) {
        guard apps.indices.contains(index), !isVortexVisible else { return }
        requiresExplicitSelection = false
        selectedIndex = index
    }

    /// Follows the pointer, which may also point at no card.
    func hoverByIndex(_ index: Int?) {
        let index = index ?? -1
        guard selectedIndex != index else { return }
        selectedIndex = index
        if index >= 0 { Haptics.play(.selection) }
    }

    /// - Parameter center: The center of the ring on the screen.
    func pointerMoved(around center: CGPoint) {
        guard !isVortexVisible, !requiresExplicitSelection,
              pointer.update(around: center, in: RingMetrics(totalCount: visibleApps.count)) else { return }
        hoverByIndex(pointer.slot.map { visibleApps.startIndex + $0 })
    }

    /// 通过首字母选择
    /// - Returns: 是否匹配到应用
    func selectByLetter(_ letter: Character) -> Bool {
        let upperLetter: Character
        if let ascii = letter.asciiValue {
            upperLetter = (ascii >= 0x61 && ascii <= 0x7A) ? Character(UnicodeScalar(ascii &- 32)) : letter
        } else {
            upperLetter = letter.uppercased().first ?? letter
        }

        guard let matchingIndices = letterMatchCache[upperLetter], !matchingIndices.isEmpty else {
            return false // 无匹配
        }

        if OrbitConfig.enableLetterCycling {
            // 循环选择
            let currentCycleIndex = currentLetterIndex[upperLetter] ?? 0
            selectByIndex(matchingIndices[currentCycleIndex])
            currentLetterIndex[upperLetter] = (currentCycleIndex + 1) % matchingIndices.count
        } else {
            // 直接选择第一个匹配
            selectByIndex(matchingIndices[0])
        }
        return true
    }

    /// 激活当前选中的应用
    @discardableResult
    func activateSelectedApp() -> Bool {
        guard !isVortexVisible, let app = selectedApp else { return false }
        return AppListService.shared.activate(app, from: contextAppId)
    }

    // MARK: - Keyboard Handling

    enum KeyPressResult {
        case unhandled
        case handled
        case activateAndDismiss
    }

    /// 处理键盘输入
    /// - Returns: 处理结果
    func handleKeyPress(
        _ keyCode: UInt16,
        characters: String?,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> KeyPressResult {
        // Esc - 关闭
        if keyCode == 53 {
            return .unhandled // 让外层处理关闭
        }

        // Enter - 确认
        if keyCode == 36 || keyCode == 76 {
            return .activateAndDismiss
        }

        // Tab - 切换
        if keyCode == 48 {
            if modifierFlags.contains(.shift) {
                selectPrevious()
            } else {
                selectNext()
            }
            return .handled
        }

        // 方向键
        switch keyCode {
        case 123: // 左箭头
            selectPrevious()
            return .handled
        case 124: // 右箭头
            selectNext()
            return .handled
        case 125: // 下箭头
            selectNext()
            return .handled
        case 126: // 上箭头
            selectPrevious()
            return .handled
        default:
            break
        }

        // 检查字符（优先使用忽略修饰键的字符，解决 Option/Control 下字符不稳定的问题）
        let primaryChar = characters?.first
        let fallbackChar = charactersIgnoringModifiers?.first
        let char: Character? = {
            if let fallback = fallbackChar, (fallback.isLetter || fallback.wholeNumberValue != nil) {
                return fallback
            }
            if let primary = primaryChar, (primary.isLetter || primary.wholeNumberValue != nil) {
                return primary
            }
            return fallbackChar ?? primaryChar
        }()
        guard let char = char else { return .unhandled }

        // 数字 1-9
        if let number = char.wholeNumberValue, number >= 1 && number <= 9 {
            selectByNumber(number)
            return .handled
        }

        // 字母快速跳转
        if char.isLetter {
            return selectByLetter(char) ? .handled : .unhandled
        }

        return .unhandled
    }

    // MARK: - 卡片动画 / 拖拽对外接口（供 View 调用）

    func getCardAnimationProgress(index: Int) -> Double {
        let progress = cardAnimationProgress
        return index < progress.count ? progress[index] : 0
    }

    func getCardDragState(pid: pid_t) -> CardDragState {
        cardDragStates[pid] ?? .idle
    }

    func getCardDissolveProgress(pid: pid_t) -> Double {
        cardDissolveProgress[pid] ?? 0
    }

    func updateCardDragState(pid: pid_t, state: CardDragState) {
        let drags = cardDragStates
        let current = drags[pid] ?? .idle
        guard isExpanding || isFullyExpanded, fileDragState == .idle,
              drags.isEmpty || current.isDragging,
              !current.isEquivalentForRendering(to: state) else { return }
        let allApps = apps
        let start = pageIndex * OrbitConfig.maxVisibleCards
        let end = min(allApps.count, start + OrbitConfig.maxVisibleCards)
        var foundIndex = -1
        var idx = start
        while idx < end {
            if allApps[idx].processIdentifier == pid {
                foundIndex = idx
                break
            }
            idx += 1
        }
        guard foundIndex >= 0 else { return }
        let app = allApps[foundIndex]
        requiresExplicitSelection = true
        let nextValue: CardDragState? = state == .idle ? nil : state
        if state.isDragging || current.isDragging {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                cardDragStates[pid] = nextValue
            }
        } else {
            cardDragStates[pid] = nextValue
        }
        if case .nearVortex = state {
            if case .nearVortex = current {} else { Haptics.play(.threshold) }
        }

        if state.isReleasedInVortex {
            // A confirmed drop owns the quit request, even if the modifier is released during animation.
            guard current.isDragging, app.terminate() else {
                cardDragStates[pid] = nil
                return
            }
            Haptics.play(.drop)
            cardDragStates[pid] = .dissolving(offset: state.offset)
            startDissolveAnimation(for: pid) { [weak self] in
                withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) {
                    self?.removeApp(pid: pid)
                }
            }
        }
    }

    // MARK: - Private Methods

    private func buildLetterCache() {
        letterMatchCache.removeAll()
        currentLetterIndex.removeAll()

        for (index, app) in apps.enumerated() {
            if let letter = app.firstLetter {
                if letterMatchCache[letter] == nil {
                    letterMatchCache[letter] = []
                }
                letterMatchCache[letter]?.append(index)
            }
        }
    }

    private func resetAnimationState() {
        animationSequenceId = UUID()
        cardAnimationProgress = Array(repeating: 0, count: visibleCount)
        isExpanding = false
        isFullyExpanded = false
        // 重置拖拽状态
        cardDragStates.removeAll()
        cardDissolveProgress.removeAll()
        dissolveSequenceIds.removeAll()
        deferredCollapse = nil
        requiresExplicitSelection = false
        pointer.reset()
        fileDragState = .idle
        airDropIndicatorState = .hidden
        dropTimer.cancel()
    }

    // MARK: - 卡片拖拽处理

    /// 启动消散动画
    private func startDissolveAnimation(for pid: pid_t, completion: @escaping () -> Void) {
        cardDissolveProgress[pid] = 0
        let dissolveSequenceId = UUID()
        dissolveSequenceIds[pid] = dissolveSequenceId

        let duration = OrbitConfig.dissolveDuration
        withAnimation(.linear(duration: duration)) {
            cardDissolveProgress[pid] = 1
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self else { return }
            guard self.dissolveSequenceIds[pid] == dissolveSequenceId else { return }
            completion()
            if let collapse = self.deferredCollapse {
                self.deferredCollapse = nil
                self.startCollapseAnimation(speed: collapse.speed, completion: collapse.completion)
            }
        }
    }

    /// 从列表移除应用
    private func removeApp(pid: pid_t) {
        guard let index = apps.firstIndex(where: { $0.processIdentifier == pid }) else { return }

        // 清理该卡片的状态
        cardDragStates.removeValue(forKey: pid)
        cardDissolveProgress.removeValue(forKey: pid)
        dissolveSequenceIds.removeValue(forKey: pid)

        // 移除应用
        apps.remove(at: index)

        // 更新选中索引
        if selectedIndex == index {
            selectedIndex = apps.isEmpty ? -1 : min(index, apps.count - 1)
        } else if selectedIndex > index {
            selectedIndex -= 1
        }
        pageIndex = min(pageIndex, max(pageCount - 1, 0))

        // 重建字母缓存
        buildLetterCache()

        // 进度按页内卡位记录。消散可能先于展开完成，保留其余卡位的进度。
        if cardAnimationProgress.count > visibleCount {
            cardAnimationProgress.removeLast()
        }
    }

    // MARK: - 文件拖拽处理

    /// 文件拖拽进入窗口
    func handleFileDragEntered(urls: [URL]) {
        dropTimer.cancel()
        airDropIndicatorState = .hidden
        fileDragState = FileDragState(urls: urls)

        // 如果扇子还没展开，触发展开
        if !isFullyExpanded && !isExpanding {
            startExpandAnimation()
        }
    }

    /// 文件拖拽位置更新
    @discardableResult
    func handleFileDragUpdated(isOverCenter: Bool, allowed: NSDragOperation) -> NSDragOperation {
        guard fileDragState.hasFiles else { return [] }
        let operations: NSDragOperation = isOverCenter ? allowed.intersection([.copy, .move]) : []
        if fileDragState.centerOperations != operations {
            // A modifier can change the drag source's permissions without moving the pointer.
            dropTimer.cancel()
            fileDragState.centerOperations = operations
            let previous = airDropIndicatorState
            airDropIndicatorState = operations.contains(.copy) ? .airdrop : .hidden
            if airDropIndicatorState == .airdrop, previous != .airdrop { Haptics.play(.threshold) }
            if operations.contains(.move) {
                dropTimer.start { [weak self] state in
                    self?.airDropIndicatorState = state
                    if state == .vortex { Haptics.play(.threshold) }
                }
            }
        }
        return fileDropOperation(allowed: allowed)
    }

    func fileDropOperation(allowed: NSDragOperation) -> NSDragOperation {
        let available = fileDragState.centerOperations.intersection(allowed)
        switch airDropIndicatorState {
        case .airdrop: return available.intersection(.copy)
        // Orbit performs the move. Never ask the source to delete its original.
        case .vortex: return trashPromptShown ? available.intersection(.move) : []
        case .hidden, .morphingToVortex: return []
        }
    }

    /// 文件拖拽离开窗口
    func handleFileDragExited() {
        dropTimer.cancel()
        fileDragState = .idle
        airDropIndicatorState = .hidden
    }

    /// 文件拖拽释放
    func handleFileDragPerformed(urls: [URL], isOverCenter: Bool, allowed: NSDragOperation) -> Bool {
        defer { handleFileDragExited() }
        guard !urls.isEmpty, fileDragState.urls == urls else { return false }
        let accepted = if isOverCenter {
            switch fileDropOperation(allowed: allowed) {
            case .copy: FileDragDropService.shared.shareViaAirDrop(urls: urls)
            case .move: FileDragDropService.shared.moveToTrash(urls: urls)
            default: false
            }
        } else {
            // Opening leaves the files where they are.
            !allowed.isDisjoint(with: [.copy, .link, .generic]) && pointedApp?.open(urls) == true
        }
        // Releasing the trigger after a drop must not switch apps as well.
        if accepted { requiresExplicitSelection = true }
        return accepted
    }
}
