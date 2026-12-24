import CoreGraphics
import Foundation
import Testing
import os.lock
@testable import Orbit

// Only sessions constructed by these tests use this protocol. No real Deck data or clipboard access.
private final class DeckStub: URLProtocol, @unchecked Sendable {
    enum Reply {
        case http(Int, String, version: String? = nil)
        case offline
        case redirect
        case pending
    }

    struct State {
        var replies: [Reply]
        var requests: [URLRequest] = []
        var cancelled = false
    }

    static let state = OSAllocatedUnfairLock(initialState: State(replies: []))
    static var requests: [URLRequest] { state.withLock { $0.requests } }
    private var pending = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var recorded = request
        // URLSession can present the encoded JSON as a stream instead of httpBody.
        if let stream = recorded.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            let count = stream.read(&buffer, maxLength: buffer.count)
            recorded.httpBody = Data(buffer.prefix(max(0, count)))
        }
        let reply = Self.state.withLock { [recorded] state in
            state.requests.append(recorded)
            return state.replies.isEmpty ? .http(500, "Unexpected request") : state.replies.removeFirst()
        }
        switch reply {
        case .http(let code, let body, let version):
            let headers = version.map { ["orbit-bridge-version": $0] }
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .redirect:
            let target = URL(string: "http://127.0.0.1:53129/orbit/unexpected")!
            let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: nil,
                                           headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .offline:
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
        case .pending:
            pending = true
        }
    }

    override func stopLoading() {
        if pending { Self.state.withLock { $0.cancelled = true } }
    }
}

@Suite(.serialized) @MainActor
struct OrbitBridgeTests {
    private static let first = """
    {"uniqueId":"a","itemType":"text","pasteboardType":"public.utf8-plain-text","title":"A",
     "timestamp":1800000000,"appName":"Sample","appPath":"/Sample.app","isTemporary":false}
    """
    private static let second = """
    {"uniqueId":"b","itemType":"image","pasteboardType":"public.png","title":"B","previewImageData":"YWJj",
     "timestamp":1799999999,"appName":"Sample","appPath":"/Sample.app","isTemporary":true}
    """
    private static let recent = DeckStub.Reply.http(200, "[\(first),\(second)]", version: "2")
    private static let success = DeckStub.Reply.http(200, #"{"success":true}"#)
    private static let copied = DeckStub.Reply.http(200, #"{"success":true,"changeCount":42}"#)

    private func withBridge(
        _ replies: [DeckStub.Reply],
        check: (OrbitBridgeClient, URL) async throws -> Void
    ) async throws {
        DeckStub.state.withLock { $0 = .init(replies: replies) }
        let token = URL.temporaryDirectory.appending(path: "orbit-bridge-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: token) }
        try "fixture\n".write(to: token, atomically: true, encoding: .utf8)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DeckStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        try await check(OrbitBridgeClient(session: session, tokenFileURL: token), token)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }

    @Test func requestsMatchDeckAndReadTheCurrentPairing() async throws {
        let payload = #"{"uniqueId":"a+b&c","itemType":"text","pasteboardType":"public.text","text":"Hello"}"#
        try await withBridge([.http(200, "ok"), Self.recent, .http(200, payload), Self.copied, Self.success]) { bridge, token in
            #expect(try await bridge.health() == "ok")
            try "next".write(to: token, atomically: true, encoding: .utf8)
            let items = try await bridge.fetchRecentItems(limit: 9)
            #expect(items.map(\.uniqueId) == ["a", "b"])
            #expect(items.last?.previewImageData == Data("abc".utf8))
            #expect(try await bridge.fetchItemPayload("a+b&c").text == "Hello")
            #expect(try await bridge.copyItem("a") == 42)
            try await bridge.deleteItems(["a", "b"])

            let requests = DeckStub.requests
            try #require(requests.count == 5)
            #expect(requests.map(\.httpMethod) == ["GET", "GET", "GET", "POST", "POST"])
            #expect(requests.map { $0.url?.path } == ["/orbit/health", "/orbit/recent", "/orbit/item", "/orbit/copy", "/orbit/delete"])
            #expect(requests.allSatisfy { $0.url?.scheme == "http" && $0.url?.host == "127.0.0.1" && $0.url?.port == 53129 })
            #expect(requests.map { $0.value(forHTTPHeaderField: "X-Orbit-Token") } == ["fixture", "next", "next", "next", "next"])
            #expect(requests[1].url?.query == "limit=9")
            let url = try #require(requests[2].url)
            #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "uniqueId", value: "a+b&c")])
            #expect(requests.suffix(2).allSatisfy { $0.value(forHTTPHeaderField: "Content-Type") == "application/json" })
            let copy = try #require(requests[3].httpBody)
            let delete = try #require(requests[4].httpBody)
            #expect(try JSONDecoder().decode([String: String].self, from: copy) == ["uniqueId": "a"])
            #expect(try JSONDecoder().decode([String: [String]].self, from: delete) == ["uniqueIds": ["a", "b"]])
        }
    }

    @Test func onlyRecentRetriesWhenDeckIsStarting() async throws {
        try await withBridge([.offline, Self.recent, .offline, .offline, .offline]) { bridge, _ in
            let items = try await bridge.fetchRecentItems(limit: 9)
            #expect(items.count == 2)
            await #expect(throws: OrbitBridgeError.unavailable) { try await bridge.fetchRecentItems(limit: 9) }
            await #expect(throws: OrbitBridgeError.unavailable) { try await bridge.copyItem("a") }
            #expect(DeckStub.requests.map { $0.url?.path } == Array(repeating: "/orbit/recent", count: 4) + ["/orbit/copy"])
        }
    }

    @Test func redirectsAreNotPartOfTheDeckProtocol() async throws {
        try await withBridge([.redirect, Self.copied]) { bridge, _ in
            await #expect(throws: OrbitBridgeError.httpError(302)) { try await bridge.copyItem("a") }
            #expect(DeckStub.requests.map { $0.url?.path } == ["/orbit/copy"])
        }
    }

    @Test func missingPairingDoesNotSendAnEmptyToken() async throws {
        try await withBridge([]) { bridge, token in
            try "  ".write(to: token, atomically: true, encoding: .utf8)
            await #expect(throws: OrbitBridgeError.unavailable) { try await bridge.copyItem("a") }
            try FileManager.default.removeItem(at: token)
            await #expect(throws: OrbitBridgeError.unavailable) { try await bridge.fetchRecentItems(limit: 9) }
            #expect(DeckStub.requests.isEmpty)
        }
    }

    @Test func authenticationDenialDoesNotReopenThePrompt() async throws {
        try await withBridge([.http(401, "Authentication required"), .http(403, "Expired")]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.loadItemsForRing()
            try await waitUntil { model.loadState != .loading }
            #expect(model.loadState == .failed(OrbitBridgeError.unauthorized.localizedDescription, recovery: .retry))
            #expect(!model.canCommitOnRelease)
            await #expect(throws: OrbitBridgeError.unauthorized) { try await bridge.deleteItems(["a"]) }
            #expect(DeckStub.requests.map { $0.url?.path } == ["/orbit/recent", "/orbit/delete"])
        }
    }

    @Test(arguments: [nil, "1", "3"] as [String?])
    func incompatibleDeckCannotArmCopyOrDelete(version: String?) async throws {
        let incompatible = DeckStub.Reply.http(200, "[\(Self.first)]", version: version)
        try await withBridge([Self.recent, incompatible]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            #expect(model.canCommitOnRelease)
            model.loadItemsForRing()
            try await waitUntil { model.loadState != .loading }
            #expect(model.loadState == .failed(OrbitBridgeError.incompatibleVersion.localizedDescription, recovery: .updateDeck))
            #expect(model.items.isEmpty)
            #expect(!model.canCommitOnRelease)
            model.selectByNumber(1)
            var results: [Int?] = []
            model.copySelectedItem { results.append($0) }
            model.deleteSelectedItem()
            #expect(results == [nil])
            #expect(model.selectedItem == nil)
            #expect(DeckStub.requests.map(\.httpMethod) == ["GET", "GET"])
        }
    }

    @Test func rejectsInvalidAcknowledgementsAndMismatchedItems() async throws {
        let wrongItem = #"{"uniqueId":"b","itemType":"text","pasteboardType":"public.text"}"#
        let replies: [DeckStub.Reply] = [
            .http(200, #"{"success":false}"#), .http(200, "{}"), .http(200, ""), .http(200, wrongItem),
            .http(200, "[\(Self.first),\(Self.first)]", version: "2"), Self.recent,
        ]
        try await withBridge(replies) { bridge, _ in
            await #expect(throws: OrbitBridgeError.actionFailed) { try await bridge.copyItem("a") }
            await #expect(throws: OrbitBridgeError.invalidResponse) { try await bridge.deleteItems(["a"]) }
            await #expect(throws: OrbitBridgeError.invalidResponse) { try await bridge.copyItem("a") }
            await #expect(throws: OrbitBridgeError.invalidResponse) { try await bridge.fetchItemPayload("a") }
            await #expect(throws: OrbitBridgeError.invalidResponse) { try await bridge.fetchRecentItems(limit: 9) }
            await #expect(throws: OrbitBridgeError.invalidResponse) { try await bridge.fetchRecentItems(limit: 1) }
            #expect(DeckStub.requests.count == replies.count)
        }
    }

    @Test func unknownTypesDoNotBreakTheListOrBecomeTextPayloads() async throws {
        let unknown = Self.first.replacingOccurrences(of: #""text""#, with: #""future""#)
        try await withBridge([.http(200, "[\(unknown),\(Self.second)]", version: "2"), .http(200, unknown)]) { bridge, _ in
            let items = try await bridge.fetchRecentItems(limit: 9)
            #expect(items.map(\.uniqueId) == ["a", "b"])
            #expect(items.first?.itemTypeValue == nil)
            #expect(items.last?.itemTypeValue == .image)
            await #expect(throws: OrbitBridgeError.invalidResponse) { try await bridge.fetchItemPayload("a") }
        }
    }

    @Test func copyingRequiresDecksOwnClipboardRevision() async throws {
        let invalid = ["true", #""42""#, "0.5", "-1", "9223372036854775808"]
        let replies: [DeckStub.Reply] = invalid.map { .http(200, "{\"success\":true,\"changeCount\":\($0)}") }
        try await withBridge(replies + [.http(200, #"{"success":true,"changeCount":null}"#), Self.success]) { bridge, _ in
            for _ in invalid {
                await #expect(throws: OrbitBridgeError.invalidResponse) { try await bridge.copyItem("a") }
            }
            await #expect(throws: OrbitBridgeError.unconfirmedCopy) { try await bridge.copyItem("a") }
            await #expect(throws: OrbitBridgeError.unconfirmedCopy) { try await bridge.copyItem("a") }
            #expect(DeckStub.requests.count == replies.count + 2)
        }
    }

    @Test func copyingKeepsTheChosenEntryUntilDeckConfirms() async throws {
        try await withBridge([Self.recent, .http(500, #"{"success":false}"#), Self.success, Self.copied]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            model.activatePresentation()
            model.selectByIndex(1)
            var results: [Int?] = []
            model.copySelectedItem { results.append($0) }
            model.selectPrevious()
            model.hoverByIndex(0)
            #expect(model.selectedItem?.uniqueId == "b")
            try await waitUntil { !results.isEmpty }
            #expect(results == [nil])
            #expect(model.loadState == .failed(OrbitBridgeError.actionFailed.localizedDescription))
            #expect(!model.canCommitOnRelease)
            model.selectByIndex(1)
            model.copySelectedItem { results.append($0) }
            try await waitUntil { results.count == 2 }
            #expect(results == [nil, nil])
            #expect(model.loadState == .failed(OrbitBridgeError.unconfirmedCopy.localizedDescription))
            #expect(!model.canCommitOnRelease)
            model.selectByIndex(1)
            model.copySelectedItem { results.append($0) }
            try await waitUntil { results.count == 3 }
            #expect(results == [nil, nil, 42])
            #expect(!model.canCommitOnRelease)
            #expect(DeckStub.requests.map { $0.url?.path } == ["/orbit/recent", "/orbit/copy", "/orbit/copy", "/orbit/copy"])
            for request in DeckStub.requests.dropFirst() {
                let body = try #require(request.httpBody)
                #expect(try JSONDecoder().decode([String: String].self, from: body) == ["uniqueId": "b"])
            }
        }
    }

    @Test func reloadClearsOldSelectionAndDismissalCancelsPendingRequests() async throws {
        try await withBridge([Self.recent, .pending, Self.recent, .pending]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            #expect(model.canCommitOnRelease)
            model.loadItemsForRing()
            #expect(model.items.isEmpty)
            #expect(model.selectedItem == nil)
            #expect(!model.canCommitOnRelease)
            try await waitUntil { DeckStub.requests.count == 2 }
            model.resetState()
            try await waitUntil { DeckStub.state.withLock { $0.cancelled } }
            #expect(model.loadState == .idle)

            DeckStub.state.withLock { $0.cancelled = false }
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            model.activatePresentation()
            var revision: Int?
            model.copySelectedItem { revision = $0 }
            model.copySelectedItem { duplicate in #expect(duplicate == nil) }
            try await waitUntil { DeckStub.requests.count == 4 }
            model.resetState()
            try await waitUntil { DeckStub.state.withLock { $0.cancelled } }
            #expect(revision == nil)
            #expect(model.loadState == .idle)
        }
    }

    @Test func deletingNeedsAcknowledgementAndCannotPasteTheNextItemByAccident() async throws {
        try await withBridge([Self.recent, .http(403, "Expired"), Self.success, Self.success]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            model.activatePresentation()
            model.deleteSelectedItem()
            model.deleteSelectedItem()
            try await waitUntil { model.loadState == .failed(OrbitBridgeError.unauthorized.localizedDescription) }
            #expect(DeckStub.requests.count == 2)
            #expect(model.items.count == 2)
            #expect(model.getCardDragState(itemId: "a") == .idle)
            #expect(!model.canCommitOnRelease)

            model.updateCardDragState(itemId: "a", state: .nearVortex(offset: .zero))
            #expect(model.loadState == .loaded)
            model.airDropIndicatorState = .vortex
            model.deletePromptShown = true
            model.updateCardDragState(itemId: "a", state: .releasedInVortex(offset: .zero))
            try await waitUntil { model.items.count == 1 }
            #expect(model.airDropIndicatorState == .hidden)
            #expect(model.selectedItem?.uniqueId == "b")
            model.hoverByIndex(0)
            #expect(!model.canCommitOnRelease)
            model.selectNext()
            #expect(model.canCommitOnRelease)
            model.deleteSelectedItem()
            try await waitUntil { model.items.isEmpty }
            #expect(model.loadState == .empty)
            #expect(!model.canCommitOnRelease)
        }
    }

    @Test func confirmedClipboardDissolveFinishesBeforeCollapsing() async throws {
        try await withBridge([Self.recent, Self.success]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.isFullyExpanded }
            model.updateCardDragState(itemId: "a", state: .nearVortex(offset: .zero))
            model.airDropIndicatorState = .vortex
            model.deletePromptShown = true
            model.updateCardDragState(itemId: "a", state: .releasedInVortex(offset: .zero))
            try await waitUntil { model.getCardDissolveProgress(itemId: "a") == 1 }
            #expect(model.isDeletingDrop && model.dropProgress == 1)
            model.updateCardDragState(itemId: "b", state: .nearVortex(offset: .zero))
            #expect(model.getCardDragState(itemId: "b") == .idle)
            #expect(model.isDeletingDrop && model.dropProgress == 1)
            #expect(!model.canSwitchRing)
            model.selectByNumber(2)
            #expect(model.selectedItem?.uniqueId == "a")
            model.deleteSelectedItem()
            #expect(model.getCardDragState(itemId: "b") == .idle)
            var countAtClose: Int?
            model.startCollapseAnimation(speed: 10) { countAtClose = model.items.count }
            #expect(model.isFullyExpanded)
            #expect(model.airDropIndicatorState == .vortex)
            model.selectByIndex(1)
            #expect(model.selectedItem?.uniqueId == "a")
            model.deleteSelectedItem()
            #expect(!model.canCommitOnRelease)
            try await waitUntil { countAtClose != nil }
            #expect(countAtClose == 1)
            #expect(model.airDropIndicatorState == .hidden)
            #expect(!model.isDeletingDrop && model.dropProgress == 0)
            #expect(model.canSwitchRing)
            #expect(DeckStub.requests.count == 2)
        }
    }

    @Test func releasingTheShortcutAfterDroppingForAirDropStillPresentsThatItem() async throws {
        let payload = #"{"uniqueId":"a","itemType":"text","pasteboardType":"public.text","text":"Hello"}"#
        try await withBridge([Self.recent, .http(200, payload)]) { bridge, _ in
            var shared: [String] = []
            let model = ClipboardRingViewModel(bridgeClient: bridge) { payload, finish in
                shared.append(payload.uniqueId)
                finish(true)
            }
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            model.updateCardDragState(itemId: "a", state: .nearVortex(offset: .zero))
            model.updateCardDragState(itemId: "a", state: .releasedInVortex(offset: .zero))
            model.deactivatePresentation()
            model.resetState()
            try await waitUntil { shared == ["a"] }
        }
    }

    @Test func aPendingDragDeletionBlocksActionsOnAnUnrelatedSelection() async throws {
        try await withBridge([Self.recent, .pending]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            model.updateCardDragState(itemId: "b", state: .nearVortex(offset: .zero))
            model.airDropIndicatorState = .vortex
            model.deletePromptShown = true
            model.updateCardDragState(itemId: "b", state: .releasedInVortex(offset: .zero))
            try await waitUntil { DeckStub.requests.count == 2 }
            #expect(model.selectedItem?.uniqueId == "a")
            model.deleteSelectedItem()
            #expect(model.getCardDragState(itemId: "a") == .idle)
            #expect(model.canSwitchRing)
            model.resetState()
        }
    }

    @Test func pendingDeleteDoesNotDelayCollapseOrSendAnotherWrite() async throws {
        try await withBridge([Self.recent, .pending]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            model.deleteSelectedItem()
            try await waitUntil { DeckStub.requests.count == 2 }
            #expect(model.canSwitchRing)
            var closed = false
            model.startCollapseAnimation(speed: 10) { closed = true }
            try await waitUntil { closed }
            #expect(model.cardDissolveProgress.isEmpty)
            #expect(DeckStub.requests.count == 2)
            model.resetState()
        }
    }

    @Test func releaseBeforeDeletePromptAppearsDoesNotDelete() async throws {
        try await withBridge([Self.recent]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            model.updateCardDragState(itemId: "a", state: .nearVortex(offset: .zero))
            model.airDropIndicatorState = .vortex
            model.updateCardDragState(itemId: "a", state: .releasedInVortex(offset: .zero))
            #expect(model.getCardDragState(itemId: "a") == .idle)
            #expect(model.airDropIndicatorState == .hidden)
            #expect(!model.canCommitOnRelease)
        }
    }

    @Test func droppingDuringTransitionDoesNotDeleteOrArmPaste() async throws {
        try await withBridge([Self.recent]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            model.updateCardDragState(itemId: "a", state: .nearVortex(offset: .zero))
            model.airDropIndicatorState = .morphingToVortex
            model.updateCardDragState(itemId: "a", state: .releasedInVortex(offset: .zero))
            #expect(model.airDropIndicatorState == .hidden)
            #expect(model.getCardDragState(itemId: "a") == .idle)
            model.hoverByIndex(1)
            #expect(!model.canCommitOnRelease)
            model.selectByNumber(1)
            #expect(model.canCommitOnRelease)
            model.updateCardDragState(itemId: "a", state: .nearVortex(offset: .zero))
            model.deactivatePresentation()
            #expect(model.airDropIndicatorState == .hidden)
            #expect(!model.canCommitOnRelease)
            #expect(DeckStub.requests.count == 1)
        }
    }

    @Test func aStoppedDeckIsRetriedOnlyWhileItIsLaunching() async throws {
        try await withBridge([.offline, .offline, .offline, .offline, Self.recent]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge, deckStatus: { .notRunning })
            model.activatePresentation()
            #expect(!model.recover())
            model.loadItemsForRing()
            try await waitUntil { model.loadState != .loading }
            let message = try #require(DeckRecovery.openDeck.message)
            #expect(model.loadState == .failed(message, recovery: .openDeck))
            #expect(DeckStub.requests.count == 2)
            // The same call that recover() makes after opening Deck.
            model.loadItemsForRing(launchTimeout: .seconds(3))
            try await waitUntil { model.loadState == .loaded }
            #expect(model.items.count == 2)
            #expect(DeckStub.requests.count == 5)
            model.resetState()
        }
    }

    @Test func retryingAFailedReadLoadsTheRing() async throws {
        try await withBridge([.http(401, "Authentication required"), Self.recent]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.activatePresentation()
            model.loadItemsForRing()
            try await waitUntil { model.loadState != .loading }
            #expect(model.recover())
            try await waitUntil { model.loadState == .loaded }
            #expect(!model.recover())
            #expect(DeckStub.requests.count == 2)
            model.resetState()
        }
    }

    @Test func unreadablePreviewsAreLeftOutAndReleasedWithTheItems() async throws {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let valid = Self.second.replacingOccurrences(of: "YWJj", with: png).replacingOccurrences(of: #""b""#, with: #""c""#)
        try await withBridge([.http(200, "[\(Self.second),\(valid)]", version: "2")]) { bridge, _ in
            let model = ClipboardRingViewModel(bridgeClient: bridge)
            model.loadItemsForRing()
            try await waitUntil { model.loadState == .loaded }
            #expect(Set(model.thumbnails.keys) == ["c"])
            model.resetState()
            #expect(model.thumbnails.isEmpty)
        }
    }
}
