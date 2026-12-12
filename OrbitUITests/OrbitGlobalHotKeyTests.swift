import AppKit
import Carbon
import XCTest

/// Opt in with TEST_RUNNER_ORBIT_RUN_GLOBAL_HOTKEY_TESTS=1 and
/// -only-testing:OrbitUITests/OrbitGlobalHotKeyTests on an isolated Mac.
/// Requires a trusted Debug build and permission for the runner to post events.
/// Xcode strips TEST_RUNNER_ when forwarding the variable to the test process.
final class OrbitGlobalHotKeyTests: OrbitUITestCase {
    private var originalFrontmostApp: NSRunningApplication?
    private var startedCalculator: NSRunningApplication?
    private var source: CGEventSource?
    private var held: [(code: Int, flag: CGEventFlags)] = []

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["ORBIT_RUN_GLOBAL_HOTKEY_TESTS"] == "1" else {
            throw XCTSkip("Global keyboard tests require explicit opt-in on an isolated Mac.")
        }
        try await super.setUp()
        XCTAssertTrue(CGPreflightPostEventAccess(), "The test runner must already have event-posting access.")
        source = try XCTUnwrap(CGEventSource(stateID: .privateState))
        originalFrontmostApp = NSWorkspace.shared.frontmostApplication

        app.launchEnvironment["ORBIT_UI_TEST_ENABLE_GLOBAL_HOTKEYS"] = "1"
        app.launch()
        XCTAssertTrue(
            app.staticTexts["Accessibility permission granted"].waitForExistence(timeout: 5),
            "This signed Debug build of Orbit must already have Accessibility permission."
        )
    }

    override func tearDown() async throws {
        try await super.tearDown()
        try releaseModifiers()
        startedCalculator?.terminate()
        if let originalFrontmostApp, !originalFrontmostApp.isTerminated {
            originalFrontmostApp.activate(options: [])
        }
    }

    func testFunctionKeyEscapeClickAndEnterFromAnotherApplication() throws {
        recordShortcut(.F6, display: "F6")
        prepareFinderAfterCalculator()

        try tap(kVK_F6)
        assertRingOpen()
        try tap(kVK_Escape)
        assertRingClosed()
        assertFrontmost("com.apple.finder")

        try tap(kVK_F6)
        assertRingOpen()
        try tap(kVK_RightArrow)
        assertSelection("com.apple.calculator")
        let calculatorCard = ring.buttons["orbit.app.com.apple.calculator"]
        XCTAssertTrue(calculatorCard.wait(for: \.isHittable, toEqual: true, timeout: 5))
        calculatorCard.click()
        assertRingClosed()
        assertFrontmost("com.apple.calculator")

        activateFinder()
        try tap(kVK_F6)
        assertRingOpen()
        try tap(kVK_RightArrow)
        assertSelection("com.apple.calculator")
        try tap(kVK_Return)
        assertRingClosed()
        assertFrontmost("com.apple.calculator")
    }

    func testCmdTabAlternatesTheTwoMostRecentApplications() throws {
        prepareFinderAfterCalculator()
        for target in ["com.apple.calculator", "com.apple.finder"] {
            try hold(kVK_Command, .maskCommand)
            try tap(kVK_Tab)
            assertRingOpen()
            assertSelection(target)
            try releaseModifiers()
            assertRingClosed()
            assertFrontmost(target)
        }
    }

    func testEscapeWhileCommandIsHeldCannotCommitOnRelease() throws {
        prepareFinderAfterCalculator()
        try hold(kVK_Command, .maskCommand)
        try tap(kVK_Tab)
        assertRingOpen()
        try tap(kVK_Tab)
        XCTAssertTrue(ring.exists)
        try tap(kVK_Escape)
        assertRingClosed()
        try releaseModifiers()
        assertFrontmost("com.apple.finder")
        XCTAssertFalse(ring.exists)
    }

    func testCustomCombinationCommitsOnlyWhenItsModifierIsReleased() throws {
        app.popUpButtons["settings.trigger.modifier"].click()
        app.menuItems["Disabled"].click()
        recordShortcut(XCUIKeyboardKey(rawValue: "k"), modifiers: [.control, .option], display: "⌃⌥K")
        prepareFinderAfterCalculator()
        try hold(kVK_Control, .maskControl)
        try hold(kVK_Option, .maskAlternate)
        try tap(kVK_ANSI_K)
        assertRingOpen()
        try tap(kVK_RightArrow)
        assertSelection("com.apple.calculator")
        try releaseModifiers()
        assertRingClosed()
        assertFrontmost("com.apple.calculator")
    }

    func testHoldingOptionShowsTheRingAndReleasingWithoutSelectionStaysInFinder() throws {
        prepareFinderAfterCalculator()
        try hold(kVK_Option, .maskAlternate)
        assertRingOpen()
        try releaseModifiers()
        assertRingClosed()
        assertFrontmost("com.apple.finder")
    }

    func testDoubleTapAndHoldRequiresASecondPress() throws {
        app.popUpButtons["settings.trigger.mode"].click()
        app.menuItems["Double-tap and hold"].click()
        prepareFinderAfterCalculator()
        try hold(kVK_Option, .maskAlternate)
        XCTAssertFalse(ring.waitForExistence(timeout: 0.6))
        try releaseModifiers()

        try hold(kVK_Option, .maskAlternate)
        try releaseModifiers()
        try hold(kVK_Option, .maskAlternate)
        assertRingOpen()
        try releaseModifiers()
        assertRingClosed()
        assertFrontmost("com.apple.finder")
    }

    // Posting physical key transitions keeps modifier release under test control
    // and avoids an XCTest idle wait between the two presses of a double tap.
    private func event(_ code: Int, down: Bool) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down))
        event.flags = held.reduce(CGEventFlags()) { $0.union($1.flag) }
        return event
    }

    private func tap(_ code: Int) throws {
        let down = try event(code, down: true)
        let up = try event(code, down: false)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func hold(_ code: Int, _ flag: CGEventFlags) throws {
        held.append((code, flag))
        let press = try event(code, down: true)
        press.type = .flagsChanged
        press.post(tap: .cghidEventTap)
    }

    private func releaseModifiers() throws {
        while let modifier = held.popLast() {
            let release = try event(modifier.code, down: false)
            release.type = .flagsChanged
            release.post(tap: .cghidEventTap)
        }
    }

    private func recordShortcut(_ key: XCUIKeyboardKey, modifiers: XCUIElement.KeyModifierFlags = [], display: String) {
        app.buttons["settings.trigger.shortcut.record"].click()
        app.windows["Settings"].typeKey(key, modifierFlags: modifiers)
        XCTAssertEqual(app.staticTexts["settings.trigger.shortcut.value"].value as? String, display)
    }

    private func prepareFinderAfterCalculator() {
        let calculatorID = "com.apple.calculator"
        let alreadyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: calculatorID).isEmpty
        XCUIApplication(bundleIdentifier: calculatorID).activate()
        assertFrontmost(calculatorID)
        if !alreadyRunning {
            startedCalculator = NSRunningApplication.runningApplications(withBundleIdentifier: calculatorID).first
        }
        activateFinder()
    }

    private func activateFinder() {
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        assertFrontmost("com.apple.finder")
    }

    private func assertFrontmost(_ bundleID: String, file: StaticString = #filePath, line: UInt = #line) {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 5), .completed, "Expected \(bundleID) frontmost.", file: file, line: line)
    }

    private var ring: XCUIElement { app.descendants(matching: .any)["orbit.ring"] }

    private func assertSelection(_ bundleID: String, file: StaticString = #filePath, line: UInt = #line) {
        let card = ring.buttons["orbit.app.\(bundleID)"]
        XCTAssertTrue(card.wait(for: \.isSelected, toEqual: true, timeout: 5), file: file, line: line)
        let name = ring.staticTexts["orbit.selectedAppName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertFalse(card.label.isEmpty, file: file, line: line)
        XCTAssertEqual(name.value as? String, card.label, file: file, line: line)
    }

    private func assertRingOpen(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ring.waitForExistence(timeout: 5), file: file, line: line)
    }

    private func assertRingClosed(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ring.waitForNonExistence(timeout: 5), file: file, line: line)
    }
}
