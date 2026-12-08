import XCTest

/// The guide's package stripe beside the viewer's own collections (CH 400-499). Discord, 2026-12-08: the stripe
/// beside a viewer's four collections at CH 400-403 had no name, where every other package is named.
///
/// Demo mode with the franchise fixture and `-uiTestMyCollections`: four of the viewer's own collections switched on.
/// The stripe's name is drawn, not read by VoiceOver, so this test walks the guide down to CH 403 and keeps shots
/// to look at (attachments, and PNGs in `TEST_RUNNER_STRIPE_SHOTS_DIR` when it is set).
final class GuideStripeMyCollectionsTests: XCTestCase {
    private var app: XCUIApplication!

    private func press(_ b: XCUIRemote.Button, _ settle: TimeInterval = 0.6) {
        XCUIRemote.shared.press(b)
        Thread.sleep(forTimeInterval: settle)
    }

    private func shot(_ name: String) {
        let screenshot = app.screenshot()
        let a = XCTAttachment(screenshot: screenshot)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["STRIPE_SHOTS_DIR"], !dir.isEmpty {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    private func row(_ n: Int) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Channel \(n),")).firstMatch
    }

    func testMyCollectionsStripeOnScreen() {
        continueAfterFailure = false
        XCUIRemote.shared.press(.menu)
        Thread.sleep(forTimeInterval: 3)
        app = isolatedApp(arguments: ["-uiTestResetCredentials", "-uiTestFranchiseFixture", "-uiTestMyCollections"])
        app.launch()
        let demo = app.buttons["demo mode"]
        XCTAssertTrue(demo.waitForExistence(timeout: 30), "connect screen never appeared")
        for _ in 0..<10 where !demo.hasFocus { press(.down, 0.4) }
        press(.select, 4)
        XCTAssertTrue(app.buttons["tunerSettingsButton"].waitForExistence(timeout: 30), "tuner never appeared")
        Thread.sleep(forTimeInterval: 6)   // the fixture installs after demo mode starts
        XCTAssertTrue(row(400).waitForExistence(timeout: 20), "CH 400 is not in the guide")

        // Down until CH 403 has focus: the last row of the guide, with the four collections at the bottom.
        for _ in 0..<80 where !row(403).hasFocus { press(.down, 0.35) }
        XCTAssertTrue(row(403).hasFocus, "never reached CH 403")
        Thread.sleep(forTimeInterval: 1.5)
        shot("my-collections-bottom")

        // Up to CH 400, so the block sits lower down with rows of the package above it on screen.
        for _ in 0..<3 { press(.up, 0.5) }
        Thread.sleep(forTimeInterval: 1.5)
        shot("my-collections-first-row")
    }
}
