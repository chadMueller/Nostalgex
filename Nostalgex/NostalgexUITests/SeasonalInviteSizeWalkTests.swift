import XCTest

/// The holiday invite above channel 1 (TIS THE SEASON) at each GUIDE TEXT SIZE: it is one guide row tall and sits in
/// the guide's own type, and it still takes focus and opens its question on Select. Demo mode with the invite forced
/// (`-uiTestSeasonalInvite`) and the step set through the launch arguments' defaults domain.
///
/// `NX_SHOT_DIR` in the runner's environment (`TEST_RUNNER_NX_SHOT_DIR`) saves a screenshot per step there.
final class SeasonalInviteSizeWalkTests: XCTestCase {

    func testTheInviteIsOneGuideRowAtEverySize() throws {
        continueAfterFailure = true
        for step in ["small", "normal", "large"] {
            let app = isolatedApp(arguments: ["-uiTestResetCredentials", "-uiTestSeasonalInvite",
                                              "-nostalgex_guide_text_size", step])
            app.launch()
            let demo = app.buttons["demo mode"]
            XCTAssertTrue(demo.waitForExistence(timeout: 30), "connect screen never appeared")
            for _ in 0..<10 where !demo.hasFocus { XCUIRemote.shared.press(.down); Thread.sleep(forTimeInterval: 0.4) }
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(app.buttons["tunerSettingsButton"].waitForExistence(timeout: 30), "tuner never appeared")
            Thread.sleep(forTimeInterval: 4)

            let invite = app.buttons["seasonalInviteRow"]
            XCTAssertTrue(invite.waitForExistence(timeout: 10), "no invite row at \(step)")
            let channelRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Channel '")).firstMatch
            XCTAssertTrue(channelRow.waitForExistence(timeout: 10), "no channel row at \(step)")
            let screen = app.windows.firstMatch.frame
            print("INVITE-SIZE \(step) screen=\(screen) invite=\(invite.frame) row=\(channelRow.frame)")
            save(name: "\(Int(screen.height))-\(step)")

            XCTAssertEqual(invite.frame.height, channelRow.frame.height, accuracy: 1.5,
                           "the invite is \(invite.frame.height) pt tall, a guide row \(channelRow.frame.height), at \(step)")

            if step == "normal" {
                // Focus and Select as before: up from channel 1 lands on the invite, Select asks the question.
                for _ in 0..<3 where !invite.hasFocus { XCUIRemote.shared.press(.up); Thread.sleep(forTimeInterval: 0.6) }
                XCTAssertTrue(invite.hasFocus, "up from the first channel did not reach the invite")
                save(name: "\(Int(screen.height))-\(step)-focused")
                XCUIRemote.shared.press(.select)
                XCTAssertTrue(app.buttons["YES, TURN IT ON"].waitForExistence(timeout: 5), "Select did not open the question")
                XCUIRemote.shared.press(.menu)
                Thread.sleep(forTimeInterval: 1)
            }
            app.terminate()
        }
    }

    private func save(name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["NX_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
