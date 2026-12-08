import XCTest
@testable import Nostalgex

/// The "can't reach your server" screen. Plex sign-ins that found no reachable server were
/// the top connect failure (Nov 23 to Dec 6 2026); one red line became a few steps and
/// TRY AGAIN. Same shape for every backend, steps that differ only where the fix does.
@MainActor
final class ConnectHelpTests: XCTestCase {

    private var everyCase: [ConnectHelp] {
        [
            ConnectHelp(.plexServerUnreachable(found: 1)),
            ConnectHelp(.plexServerUnreachable(found: 3)),
            ConnectHelp(.plexSharedUnreachable(found: 1)),
            ConnectHelp(.plexSharedUnreachable(found: 2)),
            ConnectHelp(.plexNoServer),
            ConnectHelp(.plexTVUnreachable),
            ConnectHelp(.serverUnreachable(.jellyfin, reason: "Nothing answered.", address: "192.168.1.10:8096")),
            ConnectHelp(.serverUnreachable(.emby, reason: "Nothing answered.", address: "http://192.0.2.10:8096")),
        ]
    }

    /// An empty discovery is one of three problems, each with a different fix.
    func testEmptyPlexDiscoveryNamesTheRightProblem() {
        XCTAssertEqual(ConnectHelp.plexProblem(totalServers: 0, ownedServers: 0), .plexNoServer)
        XCTAssertEqual(ConnectHelp.plexProblem(totalServers: 2, ownedServers: 0), .plexSharedUnreachable(found: 2))
        XCTAssertEqual(ConnectHelp.plexProblem(totalServers: 1, ownedServers: 1), .plexServerUnreachable(found: 1))
        XCTAssertEqual(ConnectHelp.plexProblem(totalServers: 3, ownedServers: 1), .plexServerUnreachable(found: 3))
    }

    /// Same screen for every backend: a capitalised title, a lead, two to four steps, and a
    /// footer that names the button.
    func testEveryCaseHasTheSameShape() {
        for help in everyCase {
            XCTAssertEqual(help.title, help.title.uppercased(), help.title)
            XCTAssertFalse(help.lead.isEmpty, help.title)
            XCTAssertTrue((2...4).contains(help.steps.count), "\(help.title): \(help.steps.count) steps")
            XCTAssertTrue(help.footer.contains(ConnectHelp.Copy.tryAgain), help.footer)
        }
    }

    /// Plex's fix is Remote Access and plex.direct; never Jellyfin's port.
    func testPlexStepsSayWhereRemoteAccessIs() {
        let steps = ConnectHelp(.plexServerUnreachable(found: 1)).steps.joined(separator: " ")
        XCTAssertTrue(steps.contains("Settings, then Remote Access"))
        XCTAssertTrue(steps.contains("plex.direct"))
        XCTAssertTrue(steps.contains("same network"))
        XCTAssertFalse(steps.contains("8096"))
        // Only the owner can turn on Remote Access, so a shared server's steps ask them.
        XCTAssertTrue(ConnectHelp(.plexSharedUnreachable(found: 1)).steps.joined().contains("Ask"))
        // TRY AGAIN keeps the sign-in.
        XCTAssertTrue(ConnectHelp.Copy.plexFooter.contains("new code"))
    }

    /// Jellyfin and Emby: the address, the port, http or https. They name their own server,
    /// never Plex, and keep the specific reason and the address that was tried.
    func testJellyfinAndEmbyStepsAreAboutTheAddress() {
        for kind in [MediaBackendKind.jellyfin, .emby] {
            let help = ConnectHelp(.serverUnreachable(kind, reason: "Timed out.", address: "10.0.0.5:8096"))
            let text = ([help.title, help.lead, help.footer] + help.steps).joined(separator: " ")
            XCTAssertTrue(help.title.contains(kind.displayName.uppercased()))
            XCTAssertTrue(text.contains("8096"))
            XCTAssertTrue(text.contains("http://"))
            XCTAssertTrue(text.contains("same network"))
            XCTAssertFalse(text.contains("Plex"), text)
            XCTAssertEqual(help.lead, "Timed out.")
            XCTAssertEqual(help.address, "10.0.0.5:8096")
        }
        XCTAssertNil(ConnectHelp(.plexServerUnreachable(found: 1)).address)
    }

    /// Plain words: no em dash, no touch words, no future promises.
    func testCopyIsPlain() {
        for line in ConnectHelp.Copy.all {
            XCTAssertFalse(line.contains("\u{2014}"), "em dash in: \(line)")
            let words = line.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" })
            XCTAssertFalse(words.contains("tap"), line)
            for promise in ["soon", "forever", "always", "guarantee"] {
                XCTAssertFalse(words.contains(Substring(promise)), "\(promise) in: \(line)")
            }
        }
    }

    /// TRY AGAIN needs the held token; BACK drops both.
    func testRetryNeedsAHeldSignInAndBackDropsIt() {
        let state = AppState()
        state.retryPlexDiscovery()
        XCTAssertFalse(state.isAuthInProgress, "no held sign-in, nothing to retry")

        state.plexConnectHelp = ConnectHelp(.plexServerUnreachable(found: 1))
        state.pendingPlexDiscoveryToken = "held"
        state.dismissPlexConnectHelp()
        XCTAssertNil(state.plexConnectHelp)
        XCTAssertNil(state.pendingPlexDiscoveryToken)
    }
}
