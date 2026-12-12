//
//  OrbitUITestsLaunchTests.swift
//  OrbitUITests
//
//  Created by Yuze Pan on 1/7/26.
//

import XCTest

final class OrbitUITestsLaunchTests: OrbitUITestCase {
    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    func testLaunch() {
        app.launch()
        let settings = app.windows["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.buttons["settings.trigger.shortcut.record"].isHittable)

        let attachment = XCTAttachment(screenshot: settings.screenshot())
        attachment.name = "Settings at launch"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
