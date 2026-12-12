//
//  OrbitUITests.swift
//  OrbitUITests
//
//  Created by Yuze Pan on 1/7/26.
//

import XCTest

@MainActor
class OrbitUITestCase: XCTestCase {
    private enum SetupError: Error { case requiresDebugBuild, targetAlreadyRunning }
    private let defaultsSuite = "OrbitUITests.\(UUID().uuidString)"
    private(set) var app: XCUIApplication!

    // Launch tests run in multiple languages, so the window title varies.
    var settingsWindow: XCUIElement {
        app.windows.containing(.popUpButton, identifier: "settings.trigger.modifier").element
    }

    override func setUp() async throws {
        continueAfterFailure = false
        #if DEBUG
        let target = XCUIApplication()
        // XCUIApplication.launch() terminates an already running instance.
        guard target.state == .notRunning else { throw SetupError.targetAlreadyRunning }
        app = target
        target.launchEnvironment["ORBIT_UI_TEST_DEFAULTS_SUITE"] = defaultsSuite
        target.launchEnvironment.removeValue(forKey: "ORBIT_UI_TEST_ENABLE_GLOBAL_HOTKEYS")
        target.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        #else
        throw SetupError.requiresDebugBuild
        #endif
    }

    override func tearDown() async throws {
        guard let app else { return }
        app.terminate()
        UserDefaults(suiteName: defaultsSuite)?.removePersistentDomain(forName: defaultsSuite)
    }
}

final class OrbitUITests: OrbitUITestCase {
    func testFreshLaunchUsesDefaultShortcut() {
        app.launch()
        let shortcut = app.staticTexts["settings.trigger.shortcut.value"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        XCTAssertEqual(shortcut.value as? String, "Not set")
    }

    func testLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            app.launch()
        }
    }
}
