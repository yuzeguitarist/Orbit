//
//  ClipboardRingViewModel.swift
//  Orbit
//
//  Created by Yuze Pan on 1/10/26.
//

import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class ClipboardRingViewModel: ObservableObject {
    static let maxVisibleCards = 9

    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case empty
        case failed(String)
    }

    @Published private(set) var items: [OrbitClipboardSummary] = []
    @Published var selectedIndex: Int = -1
    @Published var isExpanding = false
    @Published var isFullyExpanded = false
    @Published var cardAnimationProgress: [Double] = []
    @Published private(set) var cardDragStates: [String: CardDragState] = [:]
    @Published private(set) var cardDissolveProgress: [String: Double] = [:]
    @Published var airDropIndicatorState: AirDropIndicatorState = .hidden
    @Published var loadState: LoadState = .idle

    private var isPresentationActive = false
    private var pendingStartAnimation = false
    private var loadRequestId = UUID()
    private var shareRequestId = UUID()
    private var loadTask: Task<Void, Never>?
    private var copyTask: Task<Void, Never>?
    private var requiresExplicitSelection = false
    private var animationSequenceId = UUID()
    private var dissolveSequenceIds: [String: UUID] = [:]
    private var deferredCollapse: (speed: Double, completion: () -> Void)?
    private let dropTimer = CenterDropTimer()
    private var activeDropId: String?
    var deletePromptShown = false

    private let bridgeClient: OrbitBridgeClient
    private let presentShare: (OrbitClipboardPayload, @escaping (Bool) -> Void) -> Void

    init(bridgeClient: OrbitBridgeClient = .shared,
         presentShare: @escaping (OrbitClipboardPayload, @escaping (Bool) -> Void) -> Void = {
             ClipboardShareService.shared.share(payload: $0, completion: $1)
         }) {
        self.bridgeClient = bridgeClient
        self.presentShare = presentShare
    }

    private var visibleCount: Int {
        min(items.count, Self.maxVisibleCards)
    }

    var selectedItem: OrbitClipboardSummary? {
        guard selectedIndex >= 0 && selectedIndex < items.count else { return nil }
        return items[selectedIndex]
    }

    var canCommitOnRelease: Bool {
        loadState == .loaded && !requiresExplicitSelection && actionableSelection != nil
    }

    var canSwitchRing: Bool {
        dissolveSequenceIds.isEmpty && !cardDragStates.values.contains(where: \.isDragging)
    }

    private var canSelectItem: Bool {
        isPresentationActive && copyTask == nil && cardDragStates.isEmpty
    }

    private var actionableSelection: OrbitClipboardSummary? {
        canSelectItem ? selectedItem : nil
    }

    func loadItemsForRing() {
        invalidatePendingShare()
        clearItems()
        loadState = .loading
        loadTask = Task { [weak self, bridgeClient] in
            do {
                let items = try await bridgeClient.fetchRecentItems(limit: Self.maxVisibleCards)
                guard let self, !Task.isCancelled else { return }
                self.items = items
                guard !items.isEmpty else {
                    self.loadState = .empty
                    return
                }
                self.selectedIndex = 0
                self.loadState = .loaded
                if self.isPresentationActive {
                    self.startExpandAnimation()
                } else {
                    self.pendingStartAnimation = true
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.loadState = .failed(error.localizedDescription)
            }
        }
    }

    func resetState() {
        isPresentationActive = false
        clearItems()
    }

    private func clearItems() {
        cancelPendingRequests()
        loadRequestId = UUID()
        items = []
        selectedIndex = -1
        loadState = .idle
        requiresExplicitSelection = false
        pendingStartAnimation = false
        resetAnimationState()
    }

    private func cancelPendingRequests() {
        loadTask?.cancel()
        loadTask = nil
        copyTask?.cancel()
        copyTask = nil
    }

    func activatePresentation() {
        isPresentationActive = true
        if pendingStartAnimation {
            pendingStartAnimation = false
            startExpandAnimation()
        }
    }

    func deactivatePresentation() {
        isPresentationActive = false
        cancelPendingRequests()
        if let activeDropId, dissolveSequenceIds[activeDropId] == nil { resetDropIndicator() }
    }

    func startExpandAnimation() {
        let animationSequenceId = UUID()
        self.animationSequenceId = animationSequenceId
        isExpanding = true
        isFullyExpanded = false
        let count = visibleCount
        let speed = OrbitConfig.ringAnimationSpeed
        let clampedSpeed = max(speed, 0.1)
        let response = 0.35 / clampedSpeed
        let delayStep = OrbitConfig.cardStaggerDelay / clampedSpeed
        cardAnimationProgress = Array(repeating: 0, count: count)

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

        let totalDuration = 0.4 / clampedSpeed + Double(count) * delayStep
        DispatchQueue.main.asyncAfter(deadline: .now() + totalDuration) { [weak self] in
            guard let self else { return }
            guard self.animationSequenceId == animationSequenceId else { return }
            self.isExpanding = false
            self.isFullyExpanded = true
        }
    }

    func startCollapseAnimation(speed: Double = 1.0, completion: @escaping () -> Void) {
        deactivatePresentation()
        // A pending Deck request also marks the card as dissolving. Only wait for a running animation.
        if !dissolveSequenceIds.isEmpty {
            deferredCollapse = (speed, completion)
            return
        }
        let animationSequenceId = UUID()
        self.animationSequenceId = animationSequenceId
        isFullyExpanded = false
        let count = visibleCount
        let clampedSpeed = max(speed * OrbitConfig.ringAnimationSpeed, 0.1)
        let response = 0.3 / clampedSpeed
        let delayStep = 0.02 / clampedSpeed

        for i in (0 ..< count).reversed() {
            let delay = Double(count - 1 - i) * delayStep
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                guard self.animationSequenceId == animationSequenceId else { return }
                guard i < self.cardAnimationProgress.count else { return }
                withAnimation(.spring(response: response, dampingFraction: 0.85)) {
                    self.cardAnimationProgress[i] = 0
                }
            }
        }

        let totalDuration = 0.35 / clampedSpeed + Double(count) * delayStep
        DispatchQueue.main.asyncAfter(deadline: .now() + totalDuration) { [weak self] in
            guard let self else { return }
            guard self.animationSequenceId == animationSequenceId else { return }
            completion()
        }
    }

    enum KeyPressResult {
        case unhandled
        case handled
    }

    func handleKeyPress(
        _ keyCode: UInt16,
        characters: String?,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> KeyPressResult {
        if keyCode == 48 { // Tab
            if modifierFlags.contains(.shift) {
                selectPrevious()
            } else {
                selectNext()
            }
            return .handled
        }

        switch keyCode {
        case 123, 126: // Left / Up
            selectPrevious()
            return .handled
        case 124, 125: // Right / Down
            selectNext()
            return .handled
        default:
            break
        }

        let primaryChar = characters?.first
        let fallbackChar = charactersIgnoringModifiers?.first
        let char: Character? = {
            if let fallback = fallbackChar, fallback.wholeNumberValue != nil {
                return fallback
            }
            if let primary = primaryChar, primary.wholeNumberValue != nil {
                return primary
            }
            return fallbackChar ?? primaryChar
        }()
        guard let char else { return .unhandled }

        if let number = char.wholeNumberValue, number >= 1 && number <= 9 {
            selectByNumber(number)
            return .handled
        }

        return .unhandled
    }

    func selectNext() {
        guard !items.isEmpty else { return }
        selectByIndex((selectedIndex + 1) % items.count)
    }

    func selectPrevious() {
        guard !items.isEmpty else { return }
        selectByIndex((max(selectedIndex, 0) - 1 + items.count) % items.count)
    }

    func selectByNumber(_ number: Int) {
        guard number > 0 && number <= visibleCount else { return }
        selectByIndex(number - 1)
    }

    @discardableResult
    func selectByIndex(_ index: Int) -> Bool {
        guard canSelectItem, items.indices.contains(index) else { return false }
        requiresExplicitSelection = false
        loadState = .loaded
        selectedIndex = index
        return true
    }

    func hoverByIndex(_ index: Int) {
        guard canSelectItem, !requiresExplicitSelection, items.indices.contains(index) else { return }
        selectedIndex = index
    }

    func copySelectedItem(completion: @escaping @MainActor (Int?) -> Void) {
        guard let item = actionableSelection else {
            completion(nil)
            return
        }

        requiresExplicitSelection = true
        loadState = .loaded
        copyTask = Task { [weak self, bridgeClient] in
            do {
                let changeCount = try await bridgeClient.copyItem(item.uniqueId)
                guard let self, !Task.isCancelled else { return }
                self.copyTask = nil
                completion(changeCount)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.copyTask = nil
                self.loadState = .failed(error.localizedDescription)
                completion(nil)
            }
        }
    }

    func deleteSelectedItem() {
        guard let item = actionableSelection else { return }
        deleteItem(item.uniqueId, offset: .zero)
    }

    // MARK: - Drag handling

    func getCardAnimationProgress(index: Int) -> Double {
        index < cardAnimationProgress.count ? cardAnimationProgress[index] : 0
    }

    func getCardDragState(itemId: String) -> CardDragState {
        cardDragStates[itemId] ?? .idle
    }

    func getCardDissolveProgress(itemId: String) -> Double {
        cardDissolveProgress[itemId] ?? 0
    }

    var dropProgress: Double {
        activeDropId.flatMap { cardDissolveProgress[$0] } ?? 0
    }

    var isDeletingDrop: Bool {
        activeDropId.flatMap { cardDragStates[$0] }?.isDissolving == true
    }

    func updateCardDragState(itemId: String, state: CardDragState) {
        let currentState = cardDragStates[itemId] ?? .idle
        guard isPresentationActive, cardDragStates.isEmpty || currentState.isDragging, copyTask == nil,
              !currentState.isEquivalentForRendering(to: state),
              items.contains(where: { $0.uniqueId == itemId }) else { return }
        requiresExplicitSelection = true
        if state.isDragging, case .failed = loadState { loadState = .loaded }

        var transaction = Transaction()
        transaction.disablesAnimations = state.isDragging || currentState.isDragging
        withTransaction(transaction) {
            cardDragStates[itemId] = state == .idle ? nil : state
        }

        switch state {
        case .idle, .dragging:
            if activeDropId == itemId {
                resetDropIndicator()
            }
        case .nearVortex:
            handleCardNearCenter(itemId: itemId)
        case .releasedInVortex(let offset):
            handleCardReleasedInCenter(itemId: itemId, finalOffset: offset)
        case .dissolving:
            break
        }
    }

    private func handleCardNearCenter(itemId: String) {
        if activeDropId == itemId, airDropIndicatorState != .hidden {
            return
        }

        activeDropId = itemId
        airDropIndicatorState = .airdrop
        dropTimer.start { [weak self] state in
            self?.airDropIndicatorState = state
        }
    }

    private func handleCardReleasedInCenter(itemId: String, finalOffset: CGSize) {
        guard activeDropId == itemId else {
            cardDragStates[itemId] = nil
            return
        }

        dropTimer.cancel()
        switch airDropIndicatorState {
        case .vortex:
            guard deletePromptShown else {
                resetDropIndicator()
                cardDragStates[itemId] = nil
                return
            }
            deleteItem(itemId, offset: finalOffset)
            return
        case .airdrop:
            shareItem(itemId)
        case .hidden, .morphingToVortex:
            break
        }
        resetDropIndicator()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            cardDragStates[itemId] = nil
        }
    }

    // A completed drop survives shortcut release. Supersede it on the next
    // presentation or drop so a stale response cannot open a sharing sheet.
    func invalidatePendingShare() {
        shareRequestId = UUID()
    }

    private func shareItem(_ itemId: String) {
        let requestId = loadRequestId
        let shareId = UUID()
        shareRequestId = shareId
        loadState = .loaded
        Task { [weak self, bridgeClient] in
            do {
                let payload = try await bridgeClient.fetchItemPayload(itemId)
                guard let self, self.shareRequestId == shareId else { return }
                self.presentShare(payload) { [weak self] success in
                    guard !success, let self, self.shareRequestId == shareId,
                          self.loadRequestId == requestId, self.isPresentationActive else { return }
                    self.loadState = .failed(NSLocalizedString("clipboard.airdrop.unavailable", comment: ""))
                }
            } catch {
                guard let self, self.shareRequestId == shareId, self.loadRequestId == requestId,
                      self.isPresentationActive else { return }
                self.loadState = .failed(error.localizedDescription)
            }
        }
    }

    private func deleteItem(_ itemId: String, offset: CGSize) {
        let requestId = loadRequestId
        requiresExplicitSelection = true
        loadState = .loaded
        cardDragStates[itemId] = .dissolving(offset: offset)
        Task { [weak self, bridgeClient] in
            do {
                try await bridgeClient.deleteItems([itemId])
                guard let self, self.loadRequestId == requestId, self.isPresentationActive else { return }
                self.startDissolveAnimation(for: itemId) { [weak self] in
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) {
                        self?.removeItem(withId: itemId)
                    }
                }
            } catch {
                guard let self, self.loadRequestId == requestId, self.isPresentationActive else { return }
                if self.activeDropId == itemId { self.resetDropIndicator() }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    self.cardDragStates[itemId] = nil
                }
                self.loadState = .failed(error.localizedDescription)
            }
        }
    }

    private func resetDropIndicator() {
        activeDropId = nil
        deletePromptShown = false
        dropTimer.cancel()
        airDropIndicatorState = .hidden
    }

    private func startDissolveAnimation(for itemId: String, completion: @escaping () -> Void) {
        cardDissolveProgress[itemId] = 0
        let dissolveSequenceId = UUID()
        dissolveSequenceIds[itemId] = dissolveSequenceId

        let duration = OrbitConfig.dissolveDuration
        withAnimation(.linear(duration: duration)) {
            cardDissolveProgress[itemId] = 1
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self else { return }
            guard self.dissolveSequenceIds[itemId] == dissolveSequenceId else { return }
            completion()
            if self.dissolveSequenceIds.isEmpty, let collapse = self.deferredCollapse {
                self.deferredCollapse = nil
                self.startCollapseAnimation(speed: collapse.speed, completion: collapse.completion)
            }
        }
    }

    private func removeItem(withId itemId: String) {
        guard let index = items.firstIndex(where: { $0.uniqueId == itemId }) else { return }

        cardDragStates.removeValue(forKey: itemId)
        cardDissolveProgress.removeValue(forKey: itemId)
        dissolveSequenceIds.removeValue(forKey: itemId)
        if index < cardAnimationProgress.count {
            cardAnimationProgress.remove(at: index)
        }

        if activeDropId == itemId {
            resetDropIndicator()
        }

        items.remove(at: index)
        if items.isEmpty { loadState = .empty }

        if selectedIndex == index {
            selectedIndex = items.isEmpty ? -1 : min(index, items.count - 1)
        } else if selectedIndex > index {
            selectedIndex -= 1
        }

        syncVisibleCardAnimationProgress()
    }

    private func syncVisibleCardAnimationProgress() {
        let count = visibleCount
        guard cardAnimationProgress.count != count else { return }
        let value = isFullyExpanded ? 1.0 : 0.0
        cardAnimationProgress = Array(repeating: value, count: count)
    }

    private func resetAnimationState() {
        animationSequenceId = UUID()
        cardAnimationProgress = Array(repeating: 0, count: visibleCount)
        isExpanding = false
        isFullyExpanded = false
        cardDragStates.removeAll()
        cardDissolveProgress.removeAll()
        dissolveSequenceIds.removeAll()
        deferredCollapse = nil
        resetDropIndicator()
    }
}
