import AppKit
import Testing
@testable import Orbit

struct OrbitDismissalTests {
    @Test @MainActor func onlyTheReceiptFromThisCopyMayBePasted() {
        #expect(OrbitPaste.matchesCopy(beforeCopy: 20, receipt: 23, current: 23))
        #expect(!OrbitPaste.matchesCopy(beforeCopy: 20, receipt: 20, current: 20))
        // A different writer changed the pasteboard between Deck's write and its response.
        #expect(!OrbitPaste.matchesCopy(beforeCopy: 20, receipt: 21, current: 22))
    }

    @Test @MainActor func replacingAnAppKitPasteboardInvalidatesThePendingPaste() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let before = board.changeCount
        board.clearContents()
        try #require(board.setString("chosen", forType: .string))
        let receipt = board.changeCount
        let app = TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: 17)
        let paste = OrbitPaste(target: AppInfo(app), changeCount: receipt)
        #expect(OrbitPaste.matchesCopy(beforeCopy: before, receipt: receipt, current: board.changeCount))
        #expect(paste.canDeliver(frontmost: app, currentChangeCount: board.changeCount))

        board.clearContents()
        try #require(board.setString("replacement", forType: .string))
        #expect(!OrbitPaste.matchesCopy(beforeCopy: before, receipt: receipt, current: board.changeCount))
        #expect(!paste.canDeliver(frontmost: app, currentChangeCount: board.changeCount))
    }

    @Test @MainActor func pasteRequiresTheSameRunningInstanceAndUnchangedRevision() {
        let app = TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: 17)
        let other = TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: 17)
        let exited = TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: 17, exited: true)
        let stale = OrbitPaste(target: AppInfo(exited), changeCount: 23)
        #expect(!stale.canDeliver(frontmost: exited, currentChangeCount: 23))
        let paste = OrbitPaste(target: AppInfo(app), changeCount: 23)
        #expect(paste.canDeliver(frontmost: app, currentChangeCount: 23))
        #expect(!paste.canDeliver(frontmost: app, currentChangeCount: 24))
        #expect(!paste.canDeliver(frontmost: other, currentChangeCount: 23))
        #expect(!paste.canDeliver(frontmost: nil, currentChangeCount: 23))
        for pid: Int32 in [18, -1] {
            app.pid = pid
            #expect(!paste.canDeliver(frontmost: app, currentChangeCount: 23))
            #expect(paste.target.processIdentifier == 17)
        }
    }

    @Test @MainActor func aFailedCopyCanBeRetriedWithoutAcceptingItsOldCompletion() throws {
        var state = OrbitDismissalState()
        state.begin()
        let pending = state.beginCommit()
        let original = try #require(pending)
        #expect(!state.canInteract)
        state.failCommit()
        #expect(state.canInteract)
        #expect(state.beginCommit() != nil)
        #expect(!state.acceptsCompletion(for: original))
    }

    @Test @MainActor func repeatedReleaseOrEnterCommitsOnlyOnce() throws {
        var state = OrbitDismissalState()
        state.begin()

        let firstCommitID = state.beginCommit()
        let firstCommit = try #require(firstCommitID)

        #expect(state.beginCommit() == nil)
        #expect(state.acceptsCompletion(for: firstCommit))
    }

    @Test @MainActor func cancelDuringClipboardCopyInvalidatesThePendingPaste() throws {
        var state = OrbitDismissalState()
        state.begin()
        let pendingCopyID = state.beginCommit()
        let pendingCopy = try #require(pendingCopyID)

        let cancellationAnimationID = state.beginDismissal()
        let cancellationAnimation = try #require(cancellationAnimationID)

        #expect(!state.acceptsCompletion(for: pendingCopy))
        #expect(state.acceptsCompletion(for: cancellationAnimation))
        #expect(state.beginCommit() == nil)
    }

    @Test @MainActor func escapeDuringCollapseCanCloseImmediately() throws {
        var state = OrbitDismissalState()
        state.begin()
        let pendingAnimationID = state.beginDismissal()
        let pendingAnimation = try #require(pendingAnimationID)

        state.close()

        #expect(!state.isShowing)
        #expect(!state.acceptsCompletion(for: pendingAnimation))
        #expect(state.beginCommit() == nil)
    }

    @Test @MainActor func oldAnimationCannotCloseANewPresentation() throws {
        var state = OrbitDismissalState()
        state.begin()
        let oldAnimationID = state.beginDismissal()
        let oldAnimation = try #require(oldAnimationID)
        state.close()
        state.begin()

        #expect(!state.acceptsCompletion(for: oldAnimation))
        #expect(state.isShowing)
        #expect(state.beginCommit() != nil)
    }

    @Test @MainActor func cancelThenReleaseNeverStartsACommit() {
        var state = OrbitDismissalState()
        state.begin()
        state.close()

        #expect(state.beginCommit() == nil)
        #expect(state.beginDismissal() == nil)
    }

    @Test @MainActor func aCompletedCommitCanAnimateBeforeClosing() throws {
        var state = OrbitDismissalState()
        state.begin()
        let copyID = state.beginCommit()
        let copy = try #require(copyID)
        #expect(state.acceptsCompletion(for: copy))

        let closeAnimationID = state.beginDismissal()
        let closeAnimation = try #require(closeAnimationID)
        #expect(!state.acceptsCompletion(for: copy))
        #expect(state.acceptsCompletion(for: closeAnimation))

        state.close()
        #expect(!state.acceptsCompletion(for: closeAnimation))
    }
}
