import XCTest

/// Walks the "can't reach your server" screen for each backend with the remote and saves a
/// shot of each (NOSTALGEX_SHOTS_DIR, forwarded as TEST_RUNNER_NOSTALGEX_SHOTS_DIR).
/// Plex uses `-uiTestPlexDiscovery`, so no account or code is needed; Jellyfin and Emby type
/// an address nothing answers on (127.0.0.1:9 refuses at once).
final class ConnectHelpWalkTests: SignInTourCase {

    private func waitForHelp(timeout: TimeInterval = 40) -> Bool {
        app.buttons["connectHelpTryAgain"].waitForExistence(timeout: timeout)
    }

    private func plex(_ fixture: String, shotName: String, title: String) {
        launch(["-uiTestPlexDiscovery", fixture])
        XCTAssertTrue(app.buttons["CONNECT TO PLEX"].waitForExistence(timeout: 40))
        sleep(2)
        press(.select, "CONNECT TO PLEX")
        XCTAssertTrue(waitForHelp(), "the help screen should replace the picker")
        XCTAssertTrue(app.staticTexts[title].exists, "title \(title)")
        sleep(1)
        XCTAssertTrue(app.buttons["connectHelpTryAgain"].hasFocus, "TRY AGAIN starts focused")
        shot(shotName)
    }

    func testPlexServerUnreachableRetryAndBack() {
        plex("owned", shotName: "plex-1-cant-reach-your-server", title: "CAN'T REACH YOUR PLEX SERVER")
        // TRY AGAIN looks again with no code, and comes back to the same screen.
        press(.select, "TRY AGAIN")
        XCTAssertFalse(app.staticTexts["GO TO plex.tv/link AND ENTER:"].exists, "no code on a retry")
        XCTAssertTrue(waitForHelp())
        sleep(2)
        XCTAssertTrue(app.buttons["connectHelpTryAgain"].hasFocus)
        // BACK returns to the picker.
        press(.down, "to BACK")
        press(.select, "BACK")
        XCTAssertTrue(app.buttons["CONNECT TO PLEX"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["connectHelpTryAgain"].exists)
        shot("plex-5-after-back")
        writeLog("connect-help-plex")
    }

    func testPlexSharedServer() {
        plex("shared", shotName: "plex-2-shared-server", title: "CAN'T REACH THE SHARED PLEX SERVER")
    }

    func testPlexNoServer() {
        plex("none", shotName: "plex-3-no-server", title: "NO PLEX SERVER ON THIS ACCOUNT")
    }

    func testPlexTVUnreachable() {
        plex("plextv", shotName: "plex-4-plex-tv", title: "CAN'T REACH PLEX.TV")
    }

    private func typedAddress(_ kindButton: String, downs: Int, shotPrefix: String, title: String) {
        launch(["-uiTestDiscovery", "none"])
        XCTAssertTrue(app.buttons["CONNECT TO PLEX"].waitForExistence(timeout: 40))
        sleep(2)
        for _ in 0..<downs { press(.down) }
        press(.select, kindButton)
        let type = app.buttons["\(kindButton.lowercased())TypeAddressButton"]
        XCTAssertTrue(type.waitForExistence(timeout: 30))
        sleep(4)
        moveFocus(to: type, .down)
        press(.select, "TYPE AN ADDRESS")
        sleep(1)
        typeIntoFocusedField("127.0.0.1:9")
        XCTAssertTrue(waitForHelp(timeout: 40), "an address nothing answers on puts up the help screen")
        XCTAssertTrue(app.staticTexts[title].exists, "title \(title)")
        sleep(1)
        XCTAssertTrue(app.buttons["connectHelpTryAgain"].hasFocus)
        shot("\(shotPrefix)-1-cant-reach-your-server")
        // TRY AGAIN checks the same address again.
        press(.select, "TRY AGAIN")
        XCTAssertTrue(waitForHelp())
        // BACK goes to the address, filled in.
        press(.down, "to BACK")
        press(.select, "BACK")
        // The field and its container share the identifier, so take the first.
        let field = app.descendants(matching: .any).matching(identifier: "serverAddressField").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let filledIn = app.descendants(matching: .any)
            .matching(NSPredicate(format: "value CONTAINS '127.0.0.1:9' OR label CONTAINS '127.0.0.1:9'")).firstMatch
        XCTAssertTrue(filledIn.exists, "the tried address stays in the field")
        shot("\(shotPrefix)-2-after-back")
        writeLog("connect-help-\(shotPrefix)")
    }

    func testJellyfinAddressUnreachable() {
        typedAddress("Jellyfin", downs: 1, shotPrefix: "jellyfin", title: "CAN'T REACH YOUR JELLYFIN SERVER")
    }

    func testEmbyAddressUnreachable() {
        typedAddress("Emby", downs: 2, shotPrefix: "emby", title: "CAN'T REACH YOUR EMBY SERVER")
    }
}
