import XCTest
@testable import Nostalgex

/// Sign-in's reachability check: `/identity` goes out without the token, and the token only goes to
/// `/library/sections` once the address has answered as the server plex.tv listed, or with no readable id
/// (lenient, as the web tuner and Roku are). Runs the REAL `testReachable` against a loopback server.
final class PlexIdentityCheckTests: XCTestCase {

    private static let token = "test-token-not-real"
    private static let listedID = "abc123listed"

    /// A Plex stand-in whose `/identity` answers `identityBody`, and whose `/library/sections` answers an empty list.
    private func server(identityBody: Any) async throws -> LoopbackJSONServer {
        // Carried as Data, which is Sendable, into the server's route.
        let json = try JSONSerialization.data(withJSONObject: identityBody)
        let server = try LoopbackJSONServer { path, _ in
            switch path {
            case "/identity": return LoopbackReply(delayMs: 0, body: (try? JSONSerialization.jsonObject(with: json)) ?? [:])
            case "/library/sections": return LoopbackReply(delayMs: 0, body: ["MediaContainer": ["size": 0, "Directory": []]])
            default: return nil
            }
        }
        try await server.start()
        return server
    }

    private func reach(_ server: LoopbackJSONServer) async -> Bool {
        await PlexAPIService.testReachable(uri: server.url, token: Self.token, patient: false, expectedMachineID: Self.listedID)
    }

    func testTheIdentityRequestCarriesNoToken() async throws {
        let server = try await server(identityBody: ["MediaContainer": ["machineIdentifier": Self.listedID]])
        defer { server.stop() }
        let ok = await reach(server)
        XCTAssertTrue(ok)
        let identity = server.requestHeaders.filter { $0.path == "/identity" }
        XCTAssertEqual(identity.count, 1)
        XCTAssertNil(identity.first?.headers["x-plex-token"], "the token went to /identity: \(identity)")
        XCTAssertNil(server.requests.first { $0.path == "/identity" }?.query["X-Plex-Token"])
    }

    func testADifferentServerGetsNoSecondCall() async throws {
        let server = try await server(identityBody: ["MediaContainer": ["machineIdentifier": "zzz999other"]])
        defer { server.stop() }
        let ok = await reach(server)
        XCTAssertFalse(ok, "an address that answers as another server is not reachable for this one")
        XCTAssertEqual(server.requests.map(\.path), ["/identity"], "the token must not be sent to another server")
        XCTAssertFalse(server.requestHeaders.contains { $0.headers["x-plex-token"] != nil })
    }

    func testAMatchingServerGetsTheSecondCallWithTheToken() async throws {
        // Case is not part of the id: an upper-case answer is the same server.
        let server = try await server(identityBody: ["MediaContainer": ["machineIdentifier": Self.listedID.uppercased()]])
        defer { server.stop() }
        let ok = await reach(server)
        XCTAssertTrue(ok)
        XCTAssertEqual(server.requests.map(\.path), ["/identity", "/library/sections"])
        let sections = server.requestHeaders.first { $0.path == "/library/sections" }
        XCTAssertEqual(sections?.headers["x-plex-token"], Self.token)
    }

    func testAnUnreadableIdentityAnswerStaysLenient() async throws {
        let bodies: [Any] = [
            ["MediaContainer": ["friendlyName": "No id here"]],
            ["MediaContainer": ["machineIdentifier": ""]],
            ["somethingElse": 1],
        ]
        for body in bodies {
            let server = try await server(identityBody: body)
            defer { server.stop() }
            let ok = await reach(server)
            XCTAssertTrue(ok, "an identity with no readable id must not block sign-in: \(body)")
            XCTAssertEqual(server.requests.map(\.path), ["/identity", "/library/sections"], "\(body)")
            XCTAssertNil(server.requestHeaders.first { $0.path == "/identity" }?.headers["x-plex-token"])
        }
        XCTAssertTrue(PlexAPIService.identityMatches(answered: "x", expected: nil))
        XCTAssertFalse(PlexAPIService.identityMatches(answered: "x", expected: "y"))
    }
}
