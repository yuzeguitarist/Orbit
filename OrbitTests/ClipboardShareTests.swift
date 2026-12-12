import AppKit
import Testing
@testable import Orbit

// A custom in-process service. No AirDrop panel or pasteboard is opened.
private final class ShareStub: NSSharingService {
    var supported = true
    var items: [Any] = []

    init() {
        super.init(title: "Fixture", image: NSImage(size: .init(width: 1, height: 1)), alternateImage: nil) {}
    }

    override func canPerform(withItems items: [Any]?) -> Bool { supported }
    override func perform(withItems items: [Any]) { self.items = items }
}

@MainActor
final class ClipboardShareTests {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let share: ClipboardShareService

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        share = ClipboardShareService(temporaryDirectory: directory)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func payload(_ type: OrbitClipboardItemType, file: URL? = nil) -> OrbitClipboardPayload {
        OrbitClipboardPayload(uniqueId: "fixture", itemType: type, pasteboardType: "public.swift-source",
                              text: "fixture", urlString: nil, filePaths: file.map { [$0.path] }, imageData: nil)
    }

    @Test func unavailableOrUnsupportedLeavesNoFiles() throws {
        let unsupported = ShareStub()
        unsupported.supported = false
        var results: [Bool] = []
        share.share(payload: payload(.text), using: nil) { results.append($0) }
        share.share(payload: payload(.code), using: unsupported) { results.append($0) }
        #expect(results == [false, false])
        #expect(unsupported.items.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func overlappingRequestsAndLateCallbacksCannotLoseOrDeleteFiles() async throws {
        let first = ShareStub()
        let second = ShareStub()
        var overlap: [Bool] = []
        let started = await withCheckedContinuation { result in
            share.share(payload: payload(.text), using: first) { result.resume(returning: $0) }
            share.share(payload: payload(.code), using: second) { overlap.append($0) }
        }
        #expect(started)
        #expect(overlap == [false])
        #expect(second.items.isEmpty)
        let text = try #require(first.items.first as? URL)
        #expect(try String(contentsOf: text, encoding: .utf8) == "fixture")
        first.delegate?.sharingService?(first, didShareItems: first.items)
        #expect(!FileManager.default.fileExists(atPath: text.path))

        await withCheckedContinuation { result in
            share.share(payload: payload(.code), using: second) { success in
                #expect(success)
                result.resume()
            }
        }
        let code = try #require(second.items.first as? URL)
        #expect(code.pathExtension == "swift")
        share.sharingService(first, didShareItems: first.items)
        share.sharingService(first, didFailToShareItems: first.items, error: CocoaError(.fileWriteUnknown))
        #expect(try String(contentsOf: code, encoding: .utf8) == "fixture")
        second.delegate?.sharingService?(second, didFailToShareItems: [], error: CocoaError(.userCancelled))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test(arguments: [true, false])
    func quittingCleansPendingAndPresentedShares(beforePresentation: Bool) async throws {
        let stub = ShareStub()
        let started = await withCheckedContinuation { result in
            share.share(payload: payload(.text), using: stub) { result.resume(returning: $0) }
            if beforePresentation { share.finishActiveShare() }
        }
        #expect(started == !beforePresentation)
        #expect(stub.items.isEmpty == beforePresentation)
        share.finishActiveShare()
        #expect(stub.delegate == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func failureCleansOnlyGeneratedFiles() async throws {
        let original = directory.appending(path: "original.txt")
        try "original".write(to: original, atomically: true, encoding: .utf8)
        for type in [OrbitClipboardItemType.richText, .file, .image] {
            let stub = ShareStub()
            let started = await withCheckedContinuation { result in
                share.share(payload: payload(type, file: original), using: stub) { result.resume(returning: $0) }
            }
            #expect(started)
            let url = try #require(stub.items.first as? URL)
            #expect((url == original) == (type != .richText))
            stub.delegate?.sharingService?(stub, didFailToShareItems: stub.items, error: CocoaError(.fileWriteUnknown))
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["original.txt"])
        }
    }
}
