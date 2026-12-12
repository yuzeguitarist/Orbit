import XCTest

final class OrbitSettingsTests: OrbitUITestCase {
    override func setUp() async throws {
        try await super.setUp()
        app.launchEnvironment["ORBIT_UI_TEST_APPLICATION_PATH"] = "/System/Applications/Calculator.app"
        app.launch()
    }

    private func relaunch() {
        app.terminate()
        app.launch()
    }

    private func assertShortcut(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let shortcut = app.staticTexts["settings.trigger.shortcut.value"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(shortcut.value as? String, expected, file: file, line: line)
    }

    func testShortcutRecordingPersistsAndEscapeKeepsThePreviousShortcut() {
        let record = app.buttons["settings.trigger.shortcut.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        record.click()
        app.typeKey("k", modifierFlags: [.control, .option])
        assertShortcut("⌃⌥K")

        relaunch()
        assertShortcut("⌃⌥K")
        record.click()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(record.wait(for: \.label, toEqual: "Record", timeout: 5))
        assertShortcut("⌃⌥K")

        app.buttons["settings.trigger.shortcut.clear"].click()
        assertShortcut("Not set")
        relaunch()
        assertShortcut("Not set")
    }

    func testBareTypingIsRejectedAndFunctionKeyCanBeRecorded() {
        let record = app.buttons["settings.trigger.shortcut.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        record.click()
        app.typeKey("a", modifierFlags: [])
        let invalid = app.staticTexts["Use Command, Option or Control with a key, or an F key."]
        XCTAssertTrue(invalid.waitForExistence(timeout: 5))
        assertShortcut("Not set")
        app.typeKey(.F6, modifierFlags: [])
        assertShortcut("F6")
        XCTAssertTrue(invalid.waitForNonExistence(timeout: 5))
    }

    func testGestureAndWindowFilterPersist() {
        let gesture = app.popUpButtons["settings.trigger.mode"]
        XCTAssertTrue(gesture.waitForExistence(timeout: 5))
        gesture.click()
        app.menuItems["Double-tap and hold"].click()
        let hint = app.staticTexts["Tap once, then press again and hold within 350 ms."]
        XCTAssertTrue(hint.waitForExistence(timeout: 5))

        let filter = app.descendants(matching: .any)["settings.apps.only_windows"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertEqual(filter.value as? NSNumber, 0)
        filter.click()
        XCTAssertEqual(filter.value as? NSNumber, 1)
        relaunch()
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertEqual(filter.value as? NSNumber, 1)
        XCTAssertTrue(hint.exists)
    }

    func testHoverFeedbackAndHiddenMenuIconPersist() {
        let scroll = app.windows["Settings"].scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        scroll.scroll(byDeltaX: 0, deltaY: -scroll.frame.height)
        let feedback = app.descendants(matching: .any)["settings.hover_feedback"]
        let hide = app.descendants(matching: .any)["settings.hide_menu_icon"]
        let hint = app.staticTexts["Reopen Orbit from Applications to access settings."]
        XCTAssertFalse(hint.exists)
        for toggle in [feedback, hide] {
            XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(toggle.value as? NSNumber, 0)
            toggle.click()
            XCTAssertEqual(toggle.value as? NSNumber, 1)
        }
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        relaunch()
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        scroll.scroll(byDeltaX: 0, deltaY: -scroll.frame.height)
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertEqual(feedback.value as? NSNumber, 1)
        XCTAssertEqual(hide.value as? NSNumber, 1)
        XCTAssertTrue(hide.wait(for: \.isHittable, toEqual: true, timeout: 5))
        hide.click()
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
    }

    func testDisabledTriggerDisablesGestureControls() {
        let modifier = app.popUpButtons["settings.trigger.modifier"]
        XCTAssertTrue(modifier.waitForExistence(timeout: 5))
        modifier.click()
        app.menuItems["Disabled"].click()
        XCTAssertEqual(modifier.value as? String, "Disabled")

        let gesture = app.popUpButtons["settings.trigger.mode"]
        XCTAssertTrue(gesture.waitForExistence(timeout: 5))
        XCTAssertTrue(gesture.wait(for: \.isEnabled, toEqual: false, timeout: 5))
        let threshold = app.sliders.firstMatch
        XCTAssertTrue(threshold.exists)
        XCTAssertFalse(threshold.isEnabled)
        XCTAssertTrue(app.buttons["settings.trigger.shortcut.record"].isEnabled)
        relaunch()
        XCTAssertTrue(modifier.waitForExistence(timeout: 5))
        XCTAssertEqual(modifier.value as? String, "Disabled")
        XCTAssertFalse(gesture.isEnabled)
    }

    func testApplicationRulesAddRemoveAndPersist() {
        let exclude = app.buttons["settings.apps.exclude"]
        XCTAssertTrue(exclude.waitForExistence(timeout: 5))
        exclude.click()
        let remove = app.buttons["settings.apps.remove.com.apple.calculator"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Excluded"].exists)
        relaunch()
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Excluded"].exists)

        app.buttons["settings.apps.pin"].click()
        XCTAssertTrue(app.staticTexts["Always included"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Excluded"].exists)
        relaunch()
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Always included"].exists)
        remove.click()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        relaunch()
        XCTAssertTrue(app.staticTexts["No application rules"].waitForExistence(timeout: 5))
        XCTAssertFalse(remove.exists)
    }
}
