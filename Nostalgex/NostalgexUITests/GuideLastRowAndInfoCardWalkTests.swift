import XCTest

/// Two small things on screen, with the real focus engine (`-uiTestManyChannels`, twenty channels):
/// - the info card over the picture names the channel with two digits, "CH 07", as the guide and TUNING IN do;
/// - back in the guide on the last channel, its row sits clear of the bottom edge, with room under it.
/// Both screenshots are kept as attachments for the eye check.
final class GuideLastRowAndInfoCardWalkTests: XCTestCase {
    private let lastChannel = 20

    private func press(_ b: XCUIRemote.Button, _ settle: TimeInterval = 0.5) {
        XCUIRemote.shared.press(b)
        Thread.sleep(forTimeInterval: settle)
    }

    private func focusedChannel(_ app: XCUIApplication) -> Int? {
        let focused = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard focused.exists, focused.label.hasPrefix("Channel ") else { return nil }
        return Int(focused.label.dropFirst("Channel ".count).prefix { $0.isNumber })
    }

    private func walk(_ app: XCUIApplication, to target: Int) {
        var presses = 0
        while focusedChannel(app) != target, presses < lastChannel + 4 {
            press(.down, 0.4)
            presses += 1
        }
        XCTAssertEqual(focusedChannel(app), target, "never reached channel \(target)")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testInfoCardNumberAndLastRowRoom() {
        continueAfterFailure = true
        XCUIRemote.shared.press(.menu)
        let app = isolatedApp(arguments: ["-uiTestResetCredentials", "-uiTestMuteAudio", "-uiTestManyChannels"])
        app.launch()
        let demo = app.buttons["demo mode"]
        XCTAssertTrue(demo.waitForExistence(timeout: 30), "connect screen never appeared")
        for _ in 0..<10 where !demo.hasFocus { press(.down, 0.4) }
        press(.select, 4)
        XCTAssertTrue(app.buttons["tunerSettingsButton"].waitForExistence(timeout: 30), "demo mode never reached the tuner")
        Thread.sleep(forTimeInterval: 2)

        // Channel 7: tune it, then full screen, where the info card shows.
        walk(app, to: 7)
        press(.select, 2)
        press(.select, 1.5)
        XCTAssertTrue(app.staticTexts["CH 07"].waitForExistence(timeout: 5), "the info card does not say CH 07")
        XCTAssertFalse(app.staticTexts["CH 7"].exists, "the info card still says CH 7")
        keep(app, "info-card-ch07")

        // Back to the guide, down to the last channel, tune it, full screen and back: the guide comes back on it.
        press(.menu, 2.5)
        walk(app, to: lastChannel)
        press(.select, 2)
        press(.select, 1.5)
        press(.menu, 3)
        XCTAssertEqual(focusedChannel(app), lastChannel, "the guide did not come back on the last channel")
        let row = app.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        let window = app.windows.firstMatch
        if row.exists, window.exists {
            // A row's height of room under it: at least half a row clear of the bottom edge.
            XCTAssertLessThan(row.frame.maxY, window.frame.maxY - row.frame.height / 2,
                              "the last row is against the bottom edge: row \(row.frame), window \(window.frame)")
        }
        keep(app, "guide-last-row")
    }
}
