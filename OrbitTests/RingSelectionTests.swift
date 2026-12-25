import AppKit
import Testing
@testable import Orbit

@MainActor
struct RingSelectionTests {
    private func ring(_ count: Int) -> OrbitViewModel {
        let model = OrbitViewModel(apps: (0..<count).map { index in
            AppInfo(id: "editor", name: "Editor \(index)", bundleURL: nil, processIdentifier: pid_t(100 + index))
        })
        model.isFullyExpanded = true
        return model
    }

    @Test func everyKeyboardSelectionIsVisibleInBothDirections() {
        let size = OrbitConfig.maxVisibleCards
        for count in [1, size - 1, size, size + 1, size * 2 + 3] {
            let model = ring(count)
            for step in 0...count {
                model.selectNext()
                let expected = step % count
                #expect(model.selectedApp?.processIdentifier == pid_t(100 + expected))
                #expect(model.visibleApps.indices.contains(expected))
                #expect(model.visibleApps.count <= size)
            }
            for expected in (0..<count).reversed() {
                model.selectPrevious()
                #expect(model.visibleApps.indices.contains(expected))
                #expect(model.selectedApp?.processIdentifier == pid_t(100 + expected))
            }
        }
    }

    @Test func pageNavigationAndNumberKeysUseTheDisplayedSlots() {
        let size = OrbitConfig.maxVisibleCards
        let model = ring(2 * size + 2)
        #expect(model.pageCount == 3)
        model.changePage(by: 1)
        #expect(model.selectedIndex == size)
        model.selectByNumber(3)
        #expect(model.selectedIndex == size + 2)
        model.changePage(by: 1)
        #expect(model.visibleApps.count == 2)
        model.selectByNumber(2)
        #expect(model.selectedIndex == 2 * size + 1)
        model.selectByNumber(3)
        #expect(model.selectedIndex == 2 * size + 1)
        model.changePage(by: 1)
        #expect(model.selectedIndex == 0)
        model.changePage(by: -1)
        #expect(model.selectedIndex == 2 * size)
    }

    @Test func letterCyclingRevealsEveryMatchingProcessAndWraps() {
        let model = ring(OrbitConfig.maxVisibleCards + 2)
        for index in 0...model.appCount {
            let matched = model.selectByLetter("e")
            #expect(matched)
            #expect(model.selectedIndex == index % model.appCount)
            #expect(model.visibleApps.indices.contains(model.selectedIndex))
        }
    }

    @Test func emptyRingCannotSelectOrCommit() {
        let model = ring(0)
        model.selectNext()
        model.selectPrevious()
        model.changePage(by: -1)
        model.selectByNumber(1)
        #expect(model.selectedApp == nil)
        #expect(model.visibleApps.isEmpty)
        #expect(!model.canCommitOnRelease)
    }

    @Test func dragTargetsOneInstanceAndCannotActivateANeighbourOnRelease() {
        let model = ring(2)
        model.selectByIndex(0)
        model.updateCardDragState(pid: 101, state: .dragging(offset: CGSize(width: 0, height: 15)))
        #expect(model.getCardDragState(pid: 100) == .idle)
        #expect(model.getCardDragState(pid: 101).isDragging)
        #expect(!model.canCommitOnRelease)
        model.updateCardDragState(pid: 101, state: .idle)
        #expect(!model.canCommitOnRelease)
        model.selectNext()
        #expect(model.canCommitOnRelease)
    }

    @Test func vortexRespondsToDistanceAndQuitsOnlyTheDroppedProcessOnce() {
        let first = TestApplication(id: "editor", name: "One", bundleURL: nil, pid: 101, acceptsTermination: true)
        let second = TestApplication(id: "editor", name: "Two", bundleURL: nil, pid: 102, acceptsTermination: true)
        let model = OrbitViewModel(apps: [AppInfo(first), AppInfo(second)])
        model.isFullyExpanded = true
        model.cardAnimationProgress = [1, 1]
        model.selectByIndex(1)
        let radius = OrbitConfig.cardSize.orbitRadius
        let center = CGSize(width: 0, height: radius)
        let edge = CGSize(width: 0, height: radius - OrbitConfig.vortexActivationRadius)
        model.updateCardDragState(pid: 101, state: .dragging(offset: .zero))
        #expect(model.vortexProximity == 0)
        model.updateCardDragState(pid: 101, state: .dragging(offset: edge))
        #expect(model.vortexProximity == 0.75)
        model.updateCardDragState(pid: 101, state: .nearVortex(offset: center))
        #expect(model.vortexProximity == 1)
        #expect(first.terminationRequests == 0)
        model.updateCardDragState(pid: 101, state: .releasedInVortex(offset: center))
        model.updateCardDragState(pid: 101, state: .releasedInVortex(offset: center))
        #expect(first.terminationRequests == 1)
        #expect(second.terminationRequests == 0)
        #expect(model.getCardDragState(pid: 101).isDissolving)
        #expect(!model.canCommitOnRelease)
        model.resetPresentationState()
        #expect(!model.isVortexVisible)
    }

    @Test func releasingNearTheRimPreservesTheVortexRadiusAtTheFirstFrame() {
        let target = TestApplication(id: "editor", name: "One", bundleURL: nil, pid: 101, acceptsTermination: true)
        let model = OrbitViewModel(apps: [AppInfo(target)])
        model.isFullyExpanded = true
        model.cardAnimationProgress = [1]
        let offset = CGSize(width: OrbitConfig.vortexActivationRadius - 1, height: OrbitConfig.cardSize.orbitRadius)
        model.updateCardDragState(pid: 101, state: .nearVortex(offset: offset))
        let held = model.vortexProximity
        #expect(held > 0.75 && held < 0.8)
        model.updateCardDragState(pid: 101, state: .releasedInVortex(offset: offset))
        #expect(model.getCardDragState(pid: 101).isDissolving)
        #expect(model.vortexProximity == held)
        model.resetPresentationState()
    }

    @Test func quittingBeforeExpansionFinishesKeepsTheRemainingSlotsVisible() async throws {
        let count = OrbitConfig.maxVisibleCards
        let apps = (0..<count).map { index in
            AppInfo(TestApplication(id: "editor", name: "Editor", bundleURL: nil,
                                    pid: pid_t(100 + index), acceptsTermination: true))
        }
        let model = OrbitViewModel(apps: apps)
        // At half speed all slots can be visible before the final spring settles.
        model.isExpanding = true
        model.cardAnimationProgress = Array(repeating: 1, count: count)
        model.selectByIndex(1)
        let center = CGSize(width: 0, height: OrbitConfig.cardSize.orbitRadius)
        model.updateCardDragState(pid: 100, state: .nearVortex(offset: center))
        model.updateCardDragState(pid: 100, state: .releasedInVortex(offset: center))
        let deadline = ContinuousClock.now + .seconds(3)
        while model.appCount == count && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.appCount == count - 1)
        #expect(model.selectedApp?.processIdentifier == 101)
        #expect(model.cardAnimationProgress == Array(repeating: 1, count: count - 1))
    }

    @Test func collapseWaitsForTheDroppedAppWithoutRepeatingQuit() async throws {
        let target = TestApplication(id: "editor", name: "One", bundleURL: nil, pid: 101, acceptsTermination: true)
        let other = TestApplication(id: "editor", name: "Two", bundleURL: nil, pid: 102, acceptsTermination: true)
        let model = OrbitViewModel(apps: [AppInfo(target), AppInfo(other)])
        model.isFullyExpanded = true
        model.cardAnimationProgress = [1, 1]
        model.updateCardDragState(pid: 101, state: .nearVortex(offset: .zero))
        model.updateCardDragState(pid: 101, state: .releasedInVortex(offset: .zero))
        var countAtClose: Int?
        model.startCollapseAnimation(speed: 10) { countAtClose = model.appCount }
        #expect(model.isFullyExpanded)
        model.updateCardDragState(pid: 101, state: .releasedInVortex(offset: .zero))
        model.updateCardDragState(pid: 102, state: .nearVortex(offset: .zero))
        model.updateCardDragState(pid: 102, state: .releasedInVortex(offset: .zero))
        #expect(!model.canCommitOnRelease)
        let deadline = ContinuousClock.now + .seconds(3)
        while countAtClose == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(countAtClose == 1)
        #expect(model.apps.first?.processIdentifier == 102)
        #expect(target.terminationRequests == 1)
        #expect(other.terminationRequests == 0)
    }

    @Test func cancelledDissolveCannotCollapseAReopenedRing() async throws {
        let model = OrbitViewModel(apps: [101, 102].map {
            AppInfo(TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: $0, acceptsTermination: true))
        })
        model.isFullyExpanded = true
        model.updateCardDragState(pid: 101, state: .nearVortex(offset: .zero))
        model.updateCardDragState(pid: 101, state: .releasedInVortex(offset: .zero))
        var closed = false
        model.startCollapseAnimation(speed: 10) { closed = true }
        model.resetPresentationState()
        model.isFullyExpanded = true
        model.updateCardDragState(pid: 102, state: .nearVortex(offset: .zero))
        model.updateCardDragState(pid: 102, state: .releasedInVortex(offset: .zero))
        let deadline = ContinuousClock.now + .seconds(3)
        while model.appCount == 2 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!closed)
        #expect(model.isFullyExpanded)
        #expect(model.apps.map(\.processIdentifier) == [101])
    }

    @Test func collapseDiscardsUnconfirmedDropsAndStopsNewDrags() {
        let app = TestApplication(id: "editor", name: "One", bundleURL: nil, pid: 101, acceptsTermination: true)
        let model = OrbitViewModel(apps: [AppInfo(app)])
        model.isFullyExpanded = true
        let center = CGSize(width: 0, height: OrbitConfig.cardSize.orbitRadius)
        model.updateCardDragState(pid: 101, state: .nearVortex(offset: center))
        model.startCollapseAnimation {}
        #expect(!model.isVortexVisible)
        model.updateCardDragState(pid: 101, state: .releasedInVortex(offset: center))
        model.updateCardDragState(pid: 101, state: .dragging(offset: center))
        #expect(app.terminationRequests == 0)
        #expect(!model.isVortexVisible)
        model.startExpandAnimation()
        model.updateCardDragState(pid: 101, state: .dragging(offset: center))
        #expect(model.getCardDragState(pid: 101).isDragging)
    }

    @Test func trashAcceptsTheLinkItselfEvenWhenItsTargetIsMissing() throws {
        let link = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: link.appendingPathExtension("missing"))
        defer { try? FileManager.default.removeItem(at: link) }
        #expect(FileDragDropService.shared.isValidFile(link))
    }

    @Test func aFileDropCannotReportSuccessWhenNoFileWasMoved() throws {
        let model = ring(1)
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "missing")
        try #require(!FileManager.default.fileExists(atPath: path.path))
        model.handleFileDragEntered(urls: [path])
        model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move])
        model.airDropIndicatorState = .vortex
        model.trashPromptShown = true
        let accepted = model.handleFileDragPerformed(urls: [path], isOverCenter: true, allowed: [.copy, .move])
        #expect(!accepted)
        #expect(model.fileDragState == .idle)
        #expect(model.airDropIndicatorState == .hidden)
    }

    @Test func refusedQuitKeepsTheCardAndDoesNotTriggerAnActivation() {
        let model = ring(1)
        model.selectByIndex(0)
        let center = CGSize(width: 0, height: OrbitConfig.cardSize.orbitRadius)
        model.updateCardDragState(pid: 100, state: .nearVortex(offset: center))
        model.updateCardDragState(pid: 100, state: .releasedInVortex(offset: center))
        #expect(model.appCount == 1)
        #expect(!model.isVortexVisible)
        #expect(!model.canCommitOnRelease)
    }

    @Test func staleFileDropOutsideCenterOrWithDifferentItemsIsCancelled() {
        let model = ring(1)
        let files = [URL(fileURLWithPath: "/nonexistent/orbit-test-file")]
        for overCenter in [false, true] {
            model.handleFileDragEntered(urls: files)
            model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move])
            #expect(model.airDropIndicatorState == .airdrop)
            let accepted = model.handleFileDragPerformed(urls: overCenter ? [URL(fileURLWithPath: "/nonexistent/another-orbit-test-file")] : files, isOverCenter: overCenter, allowed: [.copy, .move])
            #expect(!accepted)
            #expect(model.fileDragState == .idle)
            #expect(model.airDropIndicatorState == .hidden)
        }
    }

    @Test func leavingCenterCancelsThePendingTrashAction() async throws {
        let model = ring(1)
        let files = [URL(fileURLWithPath: "/nonexistent/orbit-test-file")]
        model.handleFileDragEntered(urls: files)
        model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move])
        model.handleFileDragUpdated(isOverCenter: false, allowed: [.copy, .move])
        try await Task.sleep(for: .seconds(OrbitConfig.airDropToVortexDelay + 0.55))
        #expect(model.fileDragState == FileDragState(urls: files))
        #expect(model.airDropIndicatorState == .hidden)
    }

    @Test func hittingEnterOnlyRequestsACommit() {
        let model = ring(2)
        model.selectByIndex(1)
        let action = model.handleKeyPress(36, characters: "\r", charactersIgnoringModifiers: "\r", modifierFlags: [])
        #expect(action == .activateAndDismiss)
        #expect(model.selectedIndex == 1)
    }
}

@MainActor
struct RingTransitionTests {
    private func isolatedCoordinator() -> OrbitRingCoordinator {
        let client = OrbitBridgeClient(session: URLSession(configuration: .ephemeral),
                                       tokenFileURL: URL.temporaryDirectory.appending(path: UUID().uuidString))
        return OrbitRingCoordinator(clipboardViewModel: ClipboardRingViewModel(bridgeClient: client))
    }

    private func settle(_ coordinator: OrbitRingCoordinator) async throws {
        for _ in 0..<300 where coordinator.isTransitioning {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!coordinator.isTransitioning)
    }

    @Test(arguments: [1, 2, 3, 4])
    func repeatedShiftKeepsTheLastRequestedRing(count: Int) async throws {
        let coordinator = isolatedCoordinator()
        for _ in 0..<count { coordinator.toggleMode() }
        try await settle(coordinator)
        #expect(coordinator.mode == (count.isMultiple(of: 2) ? .apps : .clipboard))
        for _ in 0..<count { coordinator.toggleMode() }
        try await settle(coordinator)
        #expect(coordinator.mode == .apps)
        #expect(coordinator.clipboardViewModel.loadState == .idle)
        coordinator.resetAfterDismiss()
    }

    @Test func dismissDuringTransitionCancelsThePendingSwitch() async throws {
        let coordinator = isolatedCoordinator()
        coordinator.toggleMode()
        #expect(coordinator.isTransitioning)
        coordinator.resetAfterDismiss()
        #expect(!coordinator.isTransitioning)
        try await Task.sleep(for: .seconds(0.4 / OrbitConfig.ringAnimationSpeed))
        #expect(coordinator.mode == .apps)
        #expect(coordinator.clipboardViewModel.loadState == .idle)
    }

    @Test func copyOnlyDragNeverOffersAMoveAndReleaseRechecksTheSource() async throws {
        let model = OrbitViewModel()
        let files = [URL.temporaryDirectory.appending(path: UUID().uuidString)]
        model.handleFileDragEntered(urls: files)
        let share = model.handleFileDragUpdated(isOverCenter: true, allowed: .copy)
        #expect(share == .copy)
        try await Task.sleep(for: .seconds(OrbitConfig.airDropToVortexDelay + 0.55))
        #expect(model.airDropIndicatorState == .airdrop)
        // A modifier may narrow the source's advertised operations before the final drop.
        model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move])
        model.airDropIndicatorState = .vortex
        #expect(model.fileDropOperation(allowed: .move).isEmpty)
        model.trashPromptShown = true
        #expect(model.fileDropOperation(allowed: .move) == .move)
        #expect(model.fileDropOperation(allowed: .copy).isEmpty)
        let accepted = model.handleFileDragPerformed(urls: files, isOverCenter: true, allowed: .copy)
        #expect(!accepted)
        #expect(model.fileDragState == .idle)
    }

    /// The system narrows a drag's operations to the one a held modifier stands for, and Orbit's triggers are modifiers.
    @Test(arguments: [(NSEvent.ModifierFlags.option, NSDragOperation.copy), (.command, .generic), (.control, .link)])
    func holdingTheTriggerStillAllowsSharingAndTrash(modifier: NSEvent.ModifierFlags, mask: NSDragOperation) {
        #expect(DragDropContainerView.allowedOperations(mask, modifiers: modifier) == [.copy, .move])
        #expect(DragDropContainerView.allowedOperations(mask, modifiers: []) == mask)
        #expect(DragDropContainerView.allowedOperations([], modifiers: modifier).isEmpty)
    }

    @Test func changingDragPermissionsUpdatesTheOfferedAction() {
        let model = OrbitViewModel()
        let files = [URL.temporaryDirectory.appending(path: UUID().uuidString)]
        model.handleFileDragEntered(urls: files)
        model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move])
        model.airDropIndicatorState = .vortex
        let nowCopyOnly = model.handleFileDragUpdated(isOverCenter: true, allowed: .copy)
        #expect(nowCopyOnly == .copy)
        #expect(model.airDropIndicatorState == .airdrop)
        let unsupported = model.handleFileDragUpdated(isOverCenter: true, allowed: .delete)
        #expect(unsupported.isEmpty)
        #expect(model.airDropIndicatorState == .hidden)
        model.handleFileDragExited()
    }

    @Test func waitingInTheCenterArmsTrashDuringMouseTrackingAndLeavingDisarmsIt() {
        // A standalone xctest host may not have installed AppKit's event-tracking mode yet.
        let mode = RunLoop.Mode.eventTracking
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(rawValue: mode.rawValue as CFString))
        let model = OrbitViewModel()
        let files = [URL(fileURLWithPath: "/nonexistent/orbit-test-file")]
        model.handleFileDragEntered(urls: files)
        model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move])
        #expect(model.airDropIndicatorState == .airdrop)
        let deadline = Date().addingTimeInterval(4)
        while model.airDropIndicatorState != .vortex && Date() < deadline {
            guard RunLoop.main.run(mode: mode, before: Date().addingTimeInterval(0.05)) else { break }
        }
        #expect(model.fileDragState.urls == files)
        #expect(model.airDropIndicatorState == .vortex)
        model.trashPromptShown = true
        let move = model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move, .delete])
        #expect(move == .move)
        model.handleFileDragUpdated(isOverCenter: false, allowed: [.copy, .move])
        #expect(model.fileDragState == FileDragState(urls: files))
        #expect(model.airDropIndicatorState == .hidden)
        model.handleFileDragExited()
    }
}
