import AppKit
import SwiftUI
import Testing
@testable import Orbit

/// These tests replace the shared haptic output, so each one runs without suspending the main actor.
@MainActor
struct RingFeedbackTests {
    private func recording(enabled: Bool = true, _ body: () -> Void) -> [Haptics.Event] {
        var events: [Haptics.Event] = []
        let perform = Haptics.perform
        let defaults = OrbitConfig.defaults
        let domain = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(domain.merging([OrbitConfig.DefaultsKey.hoverFeedback: enabled]) { $1 }, forName: UserDefaults.argumentDomain)
        Haptics.perform = { events.append($0) }
        defer {
            Haptics.perform = perform
            defaults.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
        }
        body()
        return events
    }

    private func ring(_ count: Int) -> OrbitViewModel {
        OrbitViewModel(apps: (0..<count).map {
            AppInfo(TestApplication(id: "editor", name: "Editor", bundleURL: nil, pid: pid_t(100 + $0), acceptsTermination: true))
        })
    }

    /// A place on the screen in the direction of a card, for a ring around the origin.
    private func place(_ slot: Int, of count: Int, distance: CGFloat = 1) -> CGPoint {
        let metrics = RingMetrics(totalCount: count)
        let angle = metrics.anglePerCard * Double(slot) * .pi / 180
        return CGPoint(x: metrics.radius * distance * sin(angle), y: metrics.radius * distance * cos(angle))
    }

    /// Opens a ring with the pointer at the given place. The returned function moves the pointer.
    private func open(_ model: OrbitViewModel, pointer start: CGPoint = .zero) -> (CGPoint) -> Void {
        var pointer = start
        model.pointer.location = { pointer }
        model.resetPresentationState()
        return { pointer = $0; model.pointerMoved(around: .zero) }
    }

    @Test func pointingTapsOncePerCard() {
        let model = ring(3)
        let move = open(model)
        let events = recording {
            move(place(1, of: 3))
            move(place(1, of: 3, distance: 1.1))
            move(place(2, of: 3))
        }
        #expect(events == [.selection, .selection])
        #expect(model.selectedIndex == 2)
        #expect(recording(enabled: false) { move(place(0, of: 3)) }.isEmpty)
        #expect(model.selectedIndex == 0)
    }

    @Test func aDirectionChoosesItsCardAtAnyDistance() {
        for count in 1...OrbitConfig.maxVisibleCards {
            let model = ring(count)
            let move = open(model)
            for distance in [1, 1.5, 4, 20] as [CGFloat] {
                for slot in 0..<count {
                    move(place(slot, of: count, distance: distance))
                    #expect(model.selectedIndex == slot)
                    #expect(model.canCommitOnRelease)
                }
            }
        }
    }

    @Test func theCenterAndTheOpenPartOfTheRingChooseNothing() {
        for count in 1...OrbitConfig.maxVisibleCards {
            let metrics = RingMetrics(totalCount: count)
            let lastAngle = metrics.anglePerCard * Double(count - 1)
            let open = (lastAngle + (360 - lastAngle) / 2) * .pi / 180
            for nowhere in [CGPoint(x: 1, y: 2), CGPoint(x: 300 * sin(open), y: 300 * cos(open))] {
                let model = ring(count)
                let move = self.open(model)
                move(place(0, of: count, distance: 2))
                #expect(model.selectedIndex == 0)
                move(nowhere)
                #expect(model.selectedApp == nil)
                #expect(!model.canCommitOnRelease)
            }
        }
    }

    @Test func returningToTheCenterKeepsThePage() {
        let size = OrbitConfig.maxVisibleCards
        let model = ring(size + 3)
        let move = open(model)
        model.changePage(by: 1)
        move(place(2, of: 3, distance: 2))
        #expect(model.selectedIndex == size + 2)
        move(.zero)
        #expect(model.selectedApp == nil)
        #expect(model.pageIndex == 1)
        model.selectNext()
        #expect(model.selectedIndex == size)
    }

    @Test func aDraggedFilePointsAtCardsLikeTheBarePointer() {
        let model = ring(3)
        let move = open(model)
        let files = [URL(filePath: "/nonexistent/orbit-test-file")]
        model.handleFileDragEntered(urls: files)
        move(place(2, of: 3))
        #expect(model.selectedIndex == 2)
        #expect(model.pointedApp?.processIdentifier == 102)
        #expect(model.canCommitOnRelease)
        move(.zero)
        model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move])
        #expect(model.pointedApp == nil)
        #expect(!model.canCommitOnRelease)
        model.handleFileDragExited()
        move(place(1, of: 3))
        #expect(model.selectedIndex == 1)
        // A card chosen with the keyboard is not under the file.
        move(.zero)
        model.selectByIndex(0)
        #expect(model.pointedApp == nil)
    }

    @Test func aDroppedFileOpensOnlyInTheHighlightedAppUnderIt() throws {
        let folder = URL.temporaryDirectory.appending(path: "OrbitTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundles = (0..<3).map { folder.appending(path: "\($0).app", directoryHint: .isDirectory) }
        for bundle in bundles {
            let contents = bundle.appending(path: "Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundlePackageType": "APPL"], format: .xml, options: 0)
                .write(to: contents.appending(path: "Info.plist"))
        }
        let openFiles = AppInfo.openFiles
        defer { AppInfo.openFiles = openFiles }
        var opened: [URL] = []
        AppInfo.openFiles = { opened.append($1) }

        let files = [URL(filePath: "/nonexistent/orbit-test-file")]
        func drop(allowed: NSDragOperation = .copy, after prepare: (OrbitViewModel, (CGPoint) -> Void) -> Void) -> Bool {
            let model = OrbitViewModel(apps: bundles.enumerated().map {
                AppInfo(TestApplication(id: "orbit.tests.\($0)", name: "Editor", bundleURL: $1, pid: .max - pid_t($0)))
            })
            let move = open(model)
            model.isFullyExpanded = true
            prepare(model, move)
            model.handleFileDragEntered(urls: files)
            let accepted = model.handleFileDragPerformed(urls: files, isOverCenter: false, allowed: allowed)
            #expect(model.fileDragState == .idle)
            // The drop used up the gesture, so releasing the trigger does not switch apps too.
            if accepted { #expect(!model.canCommitOnRelease) }
            return accepted
        }

        #expect(drop { _, move in move(place(1, of: 3)) })
        #expect(opened == [bundles[1]])
        // Nothing under the file.
        #expect(!drop { _, _ in })
        // The keyboard highlighted another card.
        #expect(!drop { model, move in move(place(1, of: 3)); model.selectByIndex(2) })
        // The pointer has selected nothing since a card was dragged.
        #expect(!drop { model, move in
            move(place(1, of: 3))
            model.updateCardDragState(pid: .max - 1, state: .dragging(offset: CGSize(width: 0, height: 20)))
            model.updateCardDragState(pid: .max - 1, state: .idle)
            move(place(2, of: 3))
        })
        // The source offers no operation that leaves the file in place.
        #expect(!drop(allowed: .move) { _, move in move(place(1, of: 3)) })
        #expect(opened == [bundles[1]])
    }

    @Test func draggingTapsAtTheRimAndOnTheAcceptedDrop() {
        let model = ring(2)
        model.isFullyExpanded = true
        let center = CGSize(width: 0, height: OrbitConfig.cardSize.orbitRadius)
        let events = recording {
            model.updateCardDragState(pid: 100, state: .dragging(offset: CGSize(width: 0, height: 20)))
            model.updateCardDragState(pid: 100, state: .nearVortex(offset: center))
            model.updateCardDragState(pid: 100, state: .nearVortex(offset: CGSize(width: 5, height: center.height)))
            model.updateCardDragState(pid: 100, state: .releasedInVortex(offset: center))
        }
        #expect(events == [.threshold, .drop])
        model.resetPresentationState()
    }

    @Test func holdingFilesOverTheCentreTapsOnlyWhenAirDropAppears() {
        let model = ring(1)
        model.isFullyExpanded = true
        let events = recording {
            model.handleFileDragEntered(urls: [URL(filePath: "/nonexistent/orbit-test-file")])
            for _ in 0..<5 { model.handleFileDragUpdated(isOverCenter: true, allowed: [.copy, .move]) }
            // The same action is still offered after the source narrows what it allows.
            model.handleFileDragUpdated(isOverCenter: true, allowed: .copy)
            model.handleFileDragUpdated(isOverCenter: false, allowed: .copy)
            model.handleFileDragUpdated(isOverCenter: true, allowed: .copy)
        }
        #expect(events == [.threshold, .threshold])
        model.handleFileDragExited()
    }

    @Test func aCardThePointerAlreadyFacesIsSelectedOnceThePointerTravels() {
        for (distance, expected) in [(CGFloat(3), -1), (RingPointer.minimumTravel, 1)] {
            let model = ring(3)
            let start = place(1, of: 3, distance: 3)
            let move = open(model, pointer: start)
            move(start)
            #expect(model.selectedIndex == -1)
            move(CGPoint(x: start.x + distance, y: start.y))
            #expect(model.selectedIndex == expected)
            #expect(model.canCommitOnRelease == (expected == 1))
        }
    }

    @Test func eachOpeningCountsPointerTravelAfresh() {
        let model = ring(3)
        let move = open(model)
        move(place(1, of: 3))
        // For example, while the clipboard ring was open.
        model.resetPresentationState()
        model.selectByIndex(0)
        move(place(1, of: 3))
        #expect(model.selectedIndex == 0)
    }

    @Test func aKeyboardSelectionOutranksAnEarlierPointerMove() {
        let model = ring(3)
        let move = open(model)
        move(place(1, of: 3))
        model.selectByIndex(2)
        move(place(1, of: 3, distance: 1.05))
        #expect(model.selectedIndex == 2)
    }

    @Test func scrollingTurnsTheRingByWholeCards() {
        var dial = ScrollDial()
        func turn(_ x: CGFloat = 0, _ y: CGFloat = 0, precise: Bool = true, natural: Bool = true, starts: Bool = false, momentum: Bool = false) -> Int {
            dial.steps(deltaX: x, deltaY: y, isPrecise: precise, isNatural: natural, isGestureStart: starts, isMomentum: momentum)
        }
        let step = ScrollDial.travelPerStep
        #expect(turn(0, step * 0.6, starts: true) == 0)
        #expect(turn(0, step * 0.6) == 1)
        #expect(turn(0, -step * 1.2) == -1)
        #expect(turn(step * 2.5, 1, starts: true) == 2)
        #expect(turn(0, step * 9, momentum: true) == 0)
        // Travel left over from the last gesture does not count towards the next one.
        #expect(turn(0, step * 0.7, starts: true) == 0)
        // The same finger movement reports the opposite delta when natural scrolling is off.
        #expect(turn(0, -step, natural: false, starts: true) == 1)
        #expect(turn(0, 0.1, precise: false) == 1)
        #expect(turn(0, -4, precise: false) == -1)
        #expect(turn(precise: false) == 0)
    }
}

@MainActor
struct ClipboardPresentationTests {
    private func item(_ type: String, title: String, subtitle: String? = nil, preview: String? = nil, url: String? = nil) -> OrbitClipboardSummary {
        OrbitClipboardSummary(uniqueId: "a", itemType: type, pasteboardType: "public.text", title: title, subtitle: subtitle,
                              previewText: preview, previewImageData: nil, timestamp: 0, appName: "Sample", appPath: "/Sample.app",
                              filePaths: nil, urlString: url, isTemporary: false)
    }

    @Test func snippetsDropBlankSpaceAndMarkWhatWasCut() {
        #expect(item("text", title: "", preview: "\n\n  Hello \t world\n").snippet == "Hello world")
        #expect(item("text", title: "x", preview: "  \n\t ").snippet == "")
        #expect(item("text", title: String(repeating: "x", count: 240)).snippet == String(repeating: "x", count: 240))
        #expect(item("text", title: String(repeating: "x", count: 10_000)).snippet == String(repeating: "x", count: 240) + "…")
        // Deck ends a shortened preview with a line of dots, which is not part of the copied text.
        #expect(item("text", title: "", preview: "First words\n...").snippet == "First words…")
        #expect(item("text", title: "", preview: "To be continued...").snippet == "To be continued...")
    }

    @Test func codeKeepsItsNestingButNotItsMargin() {
        let nested = "\n\n        if a {\n            b()\n\n                c()\n        }\n..."
        #expect(item("code", title: "", preview: nested).codeLines == ["if a {", "  b()", "    c()", "}"])
        #expect(item("code", title: "", preview: "\tx\n\t\ty").codeLines == ["x", "  y"])
        let deep = (0..<8).map { String(repeating: " ", count: $0 * 2) + "x" }.joined(separator: "\n")
        #expect(item("code", title: "", preview: deep).codeLines.last == "      x")
        #expect(item("code", title: "", preview: " \n\t").codeLines.isEmpty)
    }

    @Test func colorsUseDecksHexFormats() {
        #expect(item("color", title: "#F80").color == item("color", title: "#ff8800").color)
        #expect(item("color", title: "#FF880080").color == Color(.sRGB, red: 1, green: 136.0 / 255, blue: 0, opacity: 128.0 / 255))
        #expect(item("color", title: "Brand", subtitle: "#00FF00").color == Color(.sRGB, red: 0, green: 1, blue: 0, opacity: 1))
        for invalid in ["", "#12", "#12345", "#GGGGGG", "+12345", "color"] {
            #expect(item("color", title: invalid).color == nil)
        }
        #expect(item("text", title: "#FF8800").color == nil)
    }

    @Test func linksShowTheirHost() throws {
        #expect(try #require(item("url", title: "x", url: "https://www.example.com/a/b").link).shortHost == "example.com")
        #expect(try #require(item("url", title: "mailto:me@example.com").link).shortHost == "mailto:me@example.com")
        #expect(item("text", title: "https://example.com").link == nil)
        let data = "data:text/plain," + String(repeating: "a", count: 5_000)
        #expect(try #require(item("url", title: data).link).shortHost.count == 80)
    }

    @Test func voiceOverHearsWhatThePreviewShows() {
        let age = item("text", title: "").age
        for link in ["https://www.example.com/a/b", "https://user:secret@example.com/a/b?token=secret#secret"] {
            #expect(item("url", title: "x", url: link).spokenDescription == "example.com/a/b, Sample, \(age)")
        }
        #expect(item("url", title: "x", url: "https://example.com/").spokenDescription == "example.com, Sample, \(age)")
        #expect(item("color", title: "Brand", subtitle: "#00FF00").spokenDescription == "Brand, #00FF00, Sample, \(age)")
        #expect(item("image", title: "1600 × 1000", subtitle: "1600 × 1000").spokenDescription == "1600 × 1000, Sample, \(age)")
        #expect(item("text", title: "   ", subtitle: "3 characters").spokenDescription.contains("3 characters"))
        #expect(item("text", title: "", preview: "Hello\nworld").spokenDescription == "Hello world, Sample, \(age)")
    }

    @Test func theOfferedStepMatchesTheStateOfDeck() {
        let unavailable = OrbitBridgeError.unavailable
        #expect(DeckRecovery(error: unavailable, status: .notInstalled) == .getDeck)
        #expect(DeckRecovery(error: unavailable, status: .notRunning) == .openDeck)
        #expect(DeckRecovery(error: unavailable, status: .running) == .retry)
        #expect(DeckRecovery(error: OrbitBridgeError.incompatibleVersion, status: .running) == .updateDeck)
        #expect(DeckRecovery(error: OrbitBridgeError.unauthorized, status: .running) == .retry)
        #expect(DeckRecovery(error: URLError(.timedOut), status: .running) == .retry)
        for (version, isOutdated) in [("1.4.7", true), ("1.4.8", false), ("1.4.10", false), ("2.0", false), (nil, false)] {
            #expect(DeckApp.isOutdated(version: version) == isOutdated)
        }
    }
}
