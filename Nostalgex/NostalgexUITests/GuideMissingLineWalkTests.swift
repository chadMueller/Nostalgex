import XCTest

/// The longest GUIDE READY line (I-162) in the guide's header, on the simulator: "GUIDE READY: 12,345 TITLES, 12 SHOWS,
/// 2 LIBRARIES AND 1 SERVER MISSING" (`-uiTestGuideLoadFixture missing`) does not fit beside SETTINGS, so the header shows
/// it without the title count and MISSING is on screen. The label is the full string even when cut, so the screenshot is
/// kept as an attachment for the eye check.
final class GuideMissingLineWalkTests: XCTestCase {
    private func press(_ b: XCUIRemote.Button, _ settle: TimeInterval = 0.8) {
        XCUIRemote.shared.press(b)
        Thread.sleep(forTimeInterval: settle)
    }

    func testTheLongestMissingLineFitsTheHeader() {
        continueAfterFailure = true
        XCUIRemote.shared.press(.menu)
        let app = isolatedApp(arguments: ["-uiTestResetCredentials", "-uiTestMuteAudio", "-uiTestGuideLoadFixture", "missing"])
        app.launch()
        let demo = app.buttons["demo mode"]
        XCTAssertTrue(demo.waitForExistence(timeout: 30), "connect screen never appeared")
        for _ in 0..<10 where !demo.hasFocus { press(.down, 0.4) }
        press(.select, 4)
        let notice = app.staticTexts["guideHeaderNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "the header line never appeared")
        // Too long for the room beside SETTINGS (2026-12-29 screenshot: cut at "AND 1..."), so the title count goes.
        XCTAssertEqual(notice.label, "GUIDE READY: 12 SHOWS, 2 LIBRARIES AND 1 SERVER MISSING")
        let settings = app.buttons["tunerSettingsButton"]
        if settings.exists {
            XCTAssertLessThan(notice.frame.maxX, settings.frame.minX, "the line runs into SETTINGS")
        }
        Thread.sleep(forTimeInterval: 1.5)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "guide-missing-longest"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
