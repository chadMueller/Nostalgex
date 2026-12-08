import XCTest
@testable import Nostalgex

/// Live franchises (2026-12-08): the franchise dictionary is built from nostalgex.app's franchises.json only when the
/// download passes; a bad, empty or older file never replaces the last good copy and never empties the franchises.
final class FranchiseConfigStoreTests: XCTestCase {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private var dir: URL!
    private var cache: URL { dir.appendingPathComponent("franchises-live.json") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("FranchiseConfigStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
        FranchiseDictionary.install(FranchiseDictionary.bundled)
    }

    private func shipped() throws -> Data {
        try Data(contentsOf: Self.repoRoot.appendingPathComponent("franchises.json"))
    }

    private func shipped(_ change: (inout [String: Any]) -> Void) throws -> Data {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: shipped()) as? [String: Any])
        change(&json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    private var bundledVersion: Int { (try? FranchiseConfigStore.version(of: shipped())) ?? 0 }

    /// The shipped file plus one entry, under a newer content version: what a live update looks like.
    private func withNewEntry(_ name: String, version: Int) throws -> Data {
        try shipped { json in
            var list = json["franchises"] as? [[String: Any]] ?? []
            list.append(["canonicalName": name, "tvShowTitles": ["Show A", "Show B"]])
            json["franchises"] = list
            json["version"] = version
        }
    }

    private func episode(_ id: String, _ show: String) -> PlexMediaItem {
        PlexMediaItem(
            id: id, title: show, artist: nil, episodeTitle: "Pilot",
            seTag: "S01E01", summary: "", year: 2020, originallyAvailableAt: nil, contentRating: nil,
            duration: 45, ratingKey: id, partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: [], rating: 0, userRating: 0, type: .episode, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: id, imdbID: nil, librarySource: .tv
        )
    }

    func testTheShippedFileIsAccepted() throws {
        XCTAssertEqual(bundledVersion, 2)
        XCTAssertEqual(FranchiseConfigStore.verdict(for: try shipped(), bundledVersion: bundledVersion), .accepted(version: 2))
    }

    func testABadDownloadNeverReplacesTheKeptCopy() throws {
        let good = try withNewEntry("LIVE ONE", version: bundledVersion + 1)
        XCTAssertEqual(FranchiseConfigStore.store(downloaded: good, bundledVersion: bundledVersion, to: cache), .accepted(version: 3))

        let bad: [(Data, FranchiseConfigStore.Verdict)] = [
            (Data("<html>502 Bad Gateway</html>".utf8), .invalid),
            (Data(), .invalid),
            (Data(#"{"version": 9, "franchises": [{"stockChannelID": 1}]}"#.utf8), .invalid),
            (Data(#"{"franchises": [{"canonicalName": "NO VERSION"}]}"#.utf8), .invalid),
            (try shipped { $0["franchises"] = []; $0["version"] = 9 }, .noFranchises),
            (try shipped { $0["version"] = 1 }, .olderThanBundled(live: 1, bundled: 2)),
            (try shipped { $0["formatVersion"] = 2; $0["version"] = 9 }, .unsupportedFormat(2)),
        ]
        for (data, verdict) in bad {
            XCTAssertEqual(FranchiseConfigStore.store(downloaded: data, bundledVersion: bundledVersion, to: cache), verdict)
            XCTAssertEqual(try Data(contentsOf: cache), good, "a rejected download must not replace the kept copy")
        }
    }

    func testActiveIsTheKeptCopyWhenItPassesElseTheBundledOne() throws {
        let bundled = try shipped()
        let live = try withNewEntry("LIVE ONE", version: 3)

        let fromLive = FranchiseConfigStore.active(bundled: bundled, cached: live)
        XCTAssertEqual(fromLive.source, "live")
        XCTAssertEqual(fromLive.version, 3)
        XCTAssertEqual(fromLive.definitions.last?.canonicalName, "LIVE ONE")

        // A kept copy that no longer passes (an app update carried a newer bundled file) falls back.
        let stale = try shipped { $0["version"] = 1 }
        for cached in [stale, Data("garbage".utf8), nil] as [Data?] {
            let a = FranchiseConfigStore.active(bundled: bundled, cached: cached)
            XCTAssertEqual(a.source, "bundled")
            XCTAssertEqual(a.version, 2)
            XCTAssertEqual(a.definitions.count, 36, "the franchises are never emptied")
        }
    }

    func testInstallingALiveCopyFeedsTheBuilderAndAppliesOnlyWhenNewer() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "FranchiseConfigStoreTests-\(UUID().uuidString)"))
        let live = FranchiseConfigStore.active(bundled: try shipped(), cached: try withNewEntry("LIVE ONE", version: 3))

        // Before: the builder does not know LIVE ONE, so two of its shows build nothing.
        // Nine 45 minute episodes of each: 13.5 hours, over the 12 hour gate.
        let shows = (1...9).flatMap { [episode("a\($0)", "Show A"), episode("b\($0)", "Show B")] }
        XCTAssertTrue(FranchiseChannelBuilder.build(movies: [], tvItems: shows, enrichmentFor: { _ in nil }).isEmpty)

        // The safe point sees a newer kept copy than the one the guide was built from...
        let applied = FranchiseConfigStore.appliedVersion(defaults: defaults, bundledVersion: 2)
        XCTAssertEqual(LiveChannelRules.decide(appliedVersion: applied, keptVersion: live.version,
                                               moment: .init(onGuide: true)), .applyNow)
        XCTAssertEqual(LiveChannelRules.decide(appliedVersion: applied, keptVersion: live.version,
                                               moment: .init(isFullScreen: true)), .waitForGuide)

        // ...installs it, and the next build has the new franchise, numbered like any found one (dynamic, off).
        FranchiseConfigStore.installActive(live, defaults: defaults)
        let built = FranchiseChannelBuilder.build(movies: [], tvItems: shows, enrichmentFor: { _ in nil })
        XCTAssertEqual(built.map(\.stableID), ["dict:LIVE ONE"])
        XCTAssertEqual(built.first?.placement, .dynamic)
        XCTAssertFalse(FranchiseDictionary.isOn("dict:LIVE ONE", enabledIDs: [], disabledIDs: []))

        // Recorded, so the same copy is not applied twice.
        XCTAssertEqual(FranchiseConfigStore.appliedVersion(defaults: defaults, bundledVersion: 2), 3)
        XCTAssertEqual(LiveChannelRules.decide(appliedVersion: 3, keptVersion: 3, moment: .init(onGuide: true)), .nothing)
    }

    func testEveryNewEntryShipsSwitchedOff() throws {
        // A switched-off franchise takes no channel number, so a live file adding one cannot renumber anything.
        let defs = try FranchiseDictionary.decode(try shipped())
        XCTAssertEqual(defs.filter(\.defaultOn).map(\.canonicalName), [], "every franchise is off by default since 1.0.36")
    }
}
