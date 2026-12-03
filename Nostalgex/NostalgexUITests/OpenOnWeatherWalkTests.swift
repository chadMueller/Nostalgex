import XCTest

/// OPEN ON WEATHER's simulator walk (N-100), in a demo guide with CH 299 (`-uiTestWeatherInDemo`) and the
/// launch memory switched on for demo (`-uiTestLaunchMemoryInDemo`, which also shows the row). Off by default,
/// switched on in Settings, LOCAL WEATHER; a relaunch opens on CH 299; with no place the row says so and a
/// relaunch opens as usual. One isolated root for the whole test, so the switch is kept across relaunches.
/// Screenshots are kept as attachments.
final class OpenOnWeatherWalkTests: XCTestCase {
    private var app: XCUIApplication!
    private let toronto = "Toronto|CA|ON|43.65|-79.38|America/Toronto"

    private func press(_ b: XCUIRemote.Button, _ settle: TimeInterval = 0.8) {
        XCUIRemote.shared.press(b)
        Thread.sleep(forTimeInterval: settle)
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private var focused: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
    }

    private func focusedLabel() -> String { focused.exists ? focused.label : "<nothing>" }
    private func focusedValue() -> String { (focused.value as? String) ?? "" }

    private var weatherPicture: XCUIElement { app.descendants(matching: .any)["weatherChannel"] }

    private func launch(reset: Bool, place: String?) {
        var args = ["-uiTestWeatherInDemo", "-uiTestLaunchMemoryInDemo", "-weatherBase", "https://www.nostalgex.app"]
        if reset { args.insert("-uiTestResetCredentials", at: 0) }
        if let place { args += ["-uiTestWeatherPlace", place] }
        app = isolatedApp(arguments: args)
        app.launch()
        let demo = app.buttons["demo mode"]
        let tuner = app.buttons["tunerSettingsButton"]
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, !demo.exists, !tuner.exists { Thread.sleep(forTimeInterval: 0.5) }
        if demo.exists {
            for _ in 0..<10 where !demo.hasFocus { press(.down, 0.4) }
            press(.select, 4)
        }
        XCTAssertTrue(tuner.waitForExistence(timeout: 30), "tuner never appeared")
        Thread.sleep(forTimeInterval: 3)
    }

    /// Settings, CHANNELS & BUNDLES, LOCAL WEATHER, then down from LOCATION to OPEN ON WEATHER.
    private func openTheRow() {
        for _ in 0..<14 where !focusedLabel().contains("SETTINGS") { press(.up, 0.5) }
        press(.select, 3)
        for _ in 0..<4 where !focusedLabel().contains("CHANNELS") { press(.down, 0.8) }
        press(.select, 2)
        for _ in 0..<8 where !focusedLabel().contains("LOCAL WEATHER") { press(.down, 0.6) }
        press(.select, 2)
        XCTAssertTrue(focusedLabel().contains("LOCATION"), "the page did not open on LOCATION: \(focusedLabel())")
        press(.down, 1)
        XCTAssertTrue(focusedLabel().contains("OPEN ON WEATHER"), "no OPEN ON WEATHER under LOCATION: \(focusedLabel())")
    }

    func testOpenOnWeather() {
        continueAfterFailure = true
        XCUIRemote.shared.press(.menu)

        // 1. Off by default: the launch opens on the demo's own first channel, not CH 299.
        launch(reset: true, place: toronto)
        XCTAssertFalse(weatherPicture.exists, "a default launch opened on CH 299")
        shot("1-default-launch")
        openTheRow()
        XCTAssertEqual(focusedValue(), "OFF", "off by default")
        shot("2-row-off")
        press(.select, 1)
        XCTAssertEqual(focusedValue(), "ON")
        shot("3-row-on")

        // 2. Relaunch: CH 299.
        app.terminate()
        launch(reset: false, place: toronto)
        XCTAssertTrue(weatherPicture.waitForExistence(timeout: 10), "the relaunch did not open on CH 299")
        shot("4-relaunch-on-weather")

        // 3. No place: the row says so, and a relaunch opens as usual. The switch itself is kept.
        app.terminate()
        launch(reset: false, place: nil)
        XCTAssertFalse(weatherPicture.exists, "with no place the launch still opened on CH 299")
        shot("5-relaunch-no-place")
        openTheRow()
        XCTAssertEqual(focusedValue(), "NO LOCATION")
        shot("6-row-no-location")
    }
}
