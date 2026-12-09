import XCTest
@testable import Nostalgex

/// A franchise found only by its TMDB collection (JAMES BOND, ROCKY, X-MEN) needs the enrichment rows. When those
/// rows land after the franchise pass (a refill that never re-saved the snapshot, a scan whose cache check failed),
/// the franchises catch up from them, and sticky numbers mean nothing already on moves.
@MainActor
final class FranchiseEnrichmentCatchUpTests: XCTestCase {

    private func movie(_ id: String, _ title: String) -> PlexMediaItem {
        PlexMediaItem(
            id: id, title: title, artist: nil, episodeTitle: nil, seTag: nil,
            summary: "", year: 2000, originallyAvailableAt: nil, contentRating: nil,
            // 240 minute films: three of them pass the 12 hour gate.
            duration: 240, ratingKey: id, partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: [], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: id, imdbID: nil, librarySource: .movie
        )
    }

    private func rows(_ items: [PlexMediaItem], _ collection: Int, _ name: String) -> [MediaEnrichment] {
        items.map {
            MediaEnrichment(
                tmdbID: $0.tmdbID ?? $0.id, imdbID: nil, mediaType: "movie",
                keywords: [], networks: [], productionCompanies: [], tmdbGenres: [],
                imdbRating: nil, imdbVotes: nil, rottenTomatoesScore: nil, metacriticScore: nil,
                awards: nil, franchiseID: collection, franchiseName: name, fetchedAt: Date()
            )
        }
    }

    private var fast: [PlexMediaItem] {
        [movie("9001", "The Fast and the Furious"), movie("9002", "2 Fast 2 Furious"), movie("9003", "Fast Five")]
    }
    private var wick: [PlexMediaItem] {
        [movie("9011", "John Wick"), movie("9012", "John Wick: Chapter 2"), movie("9013", "John Wick: Chapter 3 - Parabellum")]
    }
    /// No title here names the franchise: only collection 645 puts these together.
    private var bond: [PlexMediaItem] {
        [movie("9021", "Dr. No"), movie("9022", "Goldfinger"), movie("9023", "Thunderball")]
    }

    private func numbers(_ state: AppState) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: state.channels.filter { $0.rules == nil }.map { ($0.name, $0.number) })
    }

    func testEnrichmentArrivesAfterLaunchFranchiseAppearsWithItsNumber() async {
        let scope = HarnessScope.begin("franchise-enrichment-catch-up")
        defer { scope.end() }

        let state = AppState()
        state.bundles = [
            ChannelBundle(id: AppState.franchisesBundleID, name: "FRANCHISES", description: nil,
                          channelIDs: [100, 101, 102, 103, 104, 105, 106], activeMonths: nil, enabled: true)
        ]
        state.enabledBundleIDs = [AppState.franchisesBundleID]
        state.allChannels = []
        state.discoveredCollections = []
        state.allItems = fast + wick + bond
        state.enabledFranchiseIDs = ["dict:FAST & FURIOUS", "dict:JOHN WICK", "dict:JAMES BOND"]
        state.disabledFranchiseIDs = []

        // Launch: the rows for JAMES BOND are not there yet.
        state.enrichmentService.seedCache(rows(fast, 9485, "The Fast and the Furious Collection")
                                          + rows(wick, 404609, "John Wick Collection"))
        state.rebuildFoundFranchises()
        state.materializeDynamicChannels()
        state.applyBundleFilter()
        XCTAssertEqual(numbers(state), ["FAST & FURIOUS": 311, "JOHN WICK": 312])
        XCTAssertEqual(state.foundFranchisesEnrichmentRows, 6)
        XCTAssertFalse(state.franchisesBehindEnrichment)
        XCTAssertNil(state.catchUpFranchisesWithEnrichmentIfNeeded(), "nothing new, no pass")

        // The rows arrive.
        state.enrichmentService.seedCache(rows(bond, 645, "James Bond Collection"))
        XCTAssertTrue(state.franchisesBehindEnrichment)
        let task = state.catchUpFranchisesWithEnrichmentIfNeeded()
        XCTAssertNotNil(task)
        await task?.value

        // JAMES BOND sorts before JOHN WICK, but numbers are sticky: it takes the next free one and nothing moves.
        XCTAssertEqual(numbers(state), ["FAST & FURIOUS": 311, "JOHN WICK": 312, "JAMES BOND": 313])
        XCTAssertEqual(state.franchiseNumberMap["f:dict:JAMES BOND"], 313)
        XCTAssertEqual(state.foundFranchisesEnrichmentRows, 9)
        XCTAssertFalse(state.franchisesBehindEnrichment)
        XCTAssertNil(state.catchUpFranchisesWithEnrichmentIfNeeded(), "caught up: no second pass")
    }

    /// The count is saved with the found franchises, so a cold launch knows whether its disk cache is ahead of
    /// them. A snapshot from before 1.0.36 has none: unknown, so the first launch catches up once.
    func testTheSnapshotKeepsTheEnrichmentTheFranchisesWereBuiltWith() throws {
        let scope = HarnessScope.begin("franchise-enrichment-snapshot")
        defer { scope.end() }
        let identity = "emby|http://catch-up.test|u1"

        func save(_ rows: Int?) throws {
            try LibrarySnapshotStore.save(
                identity: identity, serverName: "Catch Up", librarySignature: nil, lastLoadAtUnix: 1,
                allItems: fast, channelConfigChannels: [], allChannels: [], bundles: [], enabledBundleIDs: [],
                exclusiveRules: [], discoveredCollections: [], franchiseEnrichmentRows: rows)
        }
        try save(6)
        XCTAssertEqual(try LibrarySnapshotStore.loadSnapshot(identity: identity)?.snapshot.foundFranchiseEnrichmentRows, 6)
        try save(nil)
        XCTAssertNil(try LibrarySnapshotStore.loadSnapshot(identity: identity)?.snapshot.foundFranchiseEnrichmentRows)
    }
}
