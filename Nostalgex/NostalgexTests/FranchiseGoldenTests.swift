import XCTest
@testable import Nostalgex

/// Shared golden vectors for franchise grouping.
///
/// `scripts/franchise-golden.json` is read by this test AND by the web tuner's node
/// test (`npm run test:franchises`, scripts/nostalgex-franchise-smoke.mjs). Both
/// engines must produce the expected groupings exactly, so the Apple TV app and the
/// browser build the same franchise channels from the same library. The dictionary
/// comes from the bundled `franchises.json`, which also proves the build phase copied
/// it into the app.
final class FranchiseGoldenTests: XCTestCase {

    // MARK: - Golden file shape

    private struct Golden: Decodable {
        let cases: [Case]
        let titleKeys: [TitleKey]
        let filmMatches: [FilmMatch]
        let mergeKeys: [MergeKey]
        let collectionFolds: [Fold]
        let inheritedSwitches: [Switch]
        let defaultsMigration: [Freeze]
        let stickyNumbers: [Sticky]
        let numberMapMerges: [MapMerge]
        let numberMapStrings: [MapStrings]
        let gateVectors: [Gate]
        let stockOnAir: [OnAir]
    }

    private struct OnAir: Decodable {
        struct PoolItem: Decodable {
            let type: String
            let duration: Int?
        }
        let about: String
        let pool: [PoolItem]
        let expected: Bool
    }

    private struct Gate: Decodable {
        let about: String
        let films: Int
        let shows: Int
        let minutes: Int
        let curated: Bool
        let kept: Bool
        let expected: Bool
    }

    private struct Freeze: Decodable {
        let about: String
        let enabled: [String]
        let disabled: [String]
        let expected: [String]
    }

    private struct StickyEntry: Decodable {
        let key: String
        let name: String
        let films: Int
        let inherits: [String]?
    }

    private struct StickyResult: Decodable {
        let numbers: [String: Int]
        let map: [String: Int]
        let skipped: Int
    }

    private struct Sticky: Decodable {
        let name: String
        let base: Int
        let capacity: Int
        let entries: [StickyEntry]
        let map: [String: Int]
        let expected: StickyResult
    }

    private struct MapMerge: Decodable {
        let about: String
        let incoming: [String: Int]
        let local: [String: Int]
        let expected: [String: Int]
    }

    private struct MapStrings: Decodable {
        let about: String
        let map: [String: Int]
        let strings: [String]
    }

    private struct Switch: Decodable {
        let about: String
        let id: String
        let enabled: [String]
        let disabled: [String]
        let on: Bool
    }

    private struct MergeKey: Decodable {
        let name: String
        let key: String
    }

    private struct Enrichment: Decodable {
        let franchiseID: Int?
        let franchiseName: String?
    }

    private struct Item: Decodable {
        let id: String
        let title: String
        let episodeTitle: String?
        let enrichment: Enrichment?
        /// Minutes; none means the server gave no runtime (0 here, the builder's fallback applies).
        let duration: Int?
    }

    private struct Placement: Decodable, Equatable {
        let type: String
        let channelID: Int?
    }

    private struct Expected: Decodable, Equatable {
        let name: String
        let stableID: String
        let placement: Placement
        let movies: [String]
        let tvItems: [String]
        let mergedFranchiseIDs: [Int]
        let fromDictionary: Bool
    }

    private struct Case: Decodable {
        let name: String
        let definitions: [FranchiseDefinition]?
        let minimumFilms: Int?
        let kept: [String]?
        let keepAll: Bool?
        let availableStockChannelIDs: [Int]
        let movies: [Item]
        let tvItems: [Item]
        let expected: [Expected]
    }

    private struct TitleKey: Decodable {
        let title: String
        let key: String
    }

    private struct FilmMatch: Decodable {
        let title: String
        let franchise: String?
    }

    private struct Fold: Decodable {
        let about: String
        let availableStockChannelIDs: [Int]
        let items: [Item]
        let stockChannelID: Int?
    }

    // MARK: - Fixtures

    /// Repo root, found from this source file: NostalgexTests -> Nostalgex -> root.
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func loadGolden() throws -> Golden {
        let url = Self.repoRoot.appendingPathComponent("scripts/franchise-golden.json")
        return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
    }

    private func movie(_ item: Item) -> PlexMediaItem {
        PlexMediaItem(
            id: item.id, title: item.title, artist: nil, episodeTitle: nil, seTag: nil,
            summary: "", year: 2000, originallyAvailableAt: nil, contentRating: nil,
            duration: item.duration ?? 0, ratingKey: item.id, partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: [], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: item.id, imdbID: nil, librarySource: .movie
        )
    }

    private func episode(_ item: Item) -> PlexMediaItem {
        PlexMediaItem(
            id: item.id, title: item.title, artist: nil, episodeTitle: item.episodeTitle ?? "Pilot",
            seTag: "S01E01", summary: "", year: 2020, originallyAvailableAt: nil, contentRating: nil,
            duration: item.duration ?? 0, ratingKey: item.id, partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: [], rating: 0, userRating: 0, type: .episode, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: item.id, imdbID: nil, librarySource: .tv
        )
    }

    /// id -> enrichment, only for items the golden file marks as enriched.
    private func lookup(_ items: [Item]) -> (PlexMediaItem) -> MediaEnrichment? {
        var map: [String: MediaEnrichment] = [:]
        for item in items {
            guard let e = item.enrichment else { continue }
            map[item.id] = MediaEnrichment(
                tmdbID: item.id, imdbID: nil, mediaType: "movie",
                keywords: [], networks: [], productionCompanies: [], tmdbGenres: [],
                imdbRating: nil, imdbVotes: nil, rottenTomatoesScore: nil, metacriticScore: nil,
                awards: nil, franchiseID: e.franchiseID, franchiseName: e.franchiseName, fetchedAt: Date()
            )
        }
        return { map[$0.id] }
    }

    private func project(_ g: FranchiseChannelBuilder.FranchiseGrouping) -> Expected {
        let placement: Placement
        switch g.placement {
        case let .stock(channelID): placement = Placement(type: "stock", channelID: channelID)
        case .dynamic: placement = Placement(type: "dynamic", channelID: nil)
        }
        return Expected(
            name: g.name, stableID: g.stableID, placement: placement,
            movies: g.movies.map(\.id), tvItems: g.tvItems.map(\.id),
            mergedFranchiseIDs: g.mergedFranchiseIDs, fromDictionary: g.fromDictionary
        )
    }

    private func signature(_ d: FranchiseDefinition) -> String {
        "\(d.canonicalName)|\(String(describing: d.stockChannelID))|\(d.tmdbCollectionIDs)|\(d.nameMatchTokens)"
            + "|\(d.tvShowTitles)|\(d.filmTitles)|\(d.studioRuled)|\(d.defaultOn)"
    }

    // MARK: - The dictionary comes from franchises.json

    func testBundledDictionaryIsTheRepoFile() throws {
        let repoFile = try FranchiseDictionary.decode(
            Data(contentsOf: Self.repoRoot.appendingPathComponent("franchises.json")))
        XCTAssertEqual(FranchiseDictionary.all.count, 36)
        XCTAssertEqual(FranchiseDictionary.all.map(signature), repoFile.map(signature),
                       "the app bundle carries a stale franchises.json; check the Sync channel config build phase")
    }

    func testMissingFileFallsBackToEmptyDictionary() {
        // The test bundle has no franchises.json: the loader logs and returns nothing.
        XCTAssertTrue(FranchiseDictionary.loadBundled(bundle: Bundle(for: FranchiseGoldenTests.self)).isEmpty)
    }

    func testDecoderFillsDefaults() throws {
        let defs = try FranchiseDictionary.decode(Data(#"{"version":1,"franchises":[{"canonicalName":"X","note":"ignored"}]}"#.utf8))
        XCTAssertEqual(defs.count, 1)
        XCTAssertEqual(signature(defs[0]), "X|nil|[]|[]|[]|[]|false|false")
    }

    // MARK: - Golden vectors (same file the node test reads)

    func testGoldenCases() throws {
        let golden = try loadGolden()
        XCTAssertGreaterThanOrEqual(golden.cases.count, 25)
        for c in golden.cases {
            let groupings = FranchiseChannelBuilder.build(
                movies: c.movies.map(movie),
                tvItems: c.tvItems.map(episode),
                enrichmentFor: lookup(c.movies),
                availableStockChannelIDs: Set(c.availableStockChannelIDs),
                definitions: c.definitions ?? FranchiseDictionary.all,
                minimumFilms: c.minimumFilms ?? 3,
                kept: Set(c.kept ?? []),
                keepAll: c.keepAll ?? false
            )
            XCTAssertEqual(groupings.map(project), c.expected, "golden case \(c.name)")
        }
    }

    func testGoldenTitleKeys() throws {
        for v in try loadGolden().titleKeys {
            XCTAssertEqual(FranchiseChannelBuilder.explicitTitleKey(v.title), v.key, "title key \(v.title)")
        }
    }

    func testGoldenFilmMatches() throws {
        for v in try loadGolden().filmMatches {
            XCTAssertEqual(FranchiseChannelBuilder.dictionaryMatch(forFilmTitle: v.title)?.canonicalName,
                           v.franchise, "film match \(v.title)")
        }
    }

    func testGoldenMergeKeys() throws {
        let keys = try loadGolden().mergeKeys
        XCTAssertFalse(keys.isEmpty)
        for v in keys {
            XCTAssertEqual(FranchiseChannelBuilder.franchiseMergeKey(v.name), v.key, "merge key \(v.name)")
        }
    }

    /// A curated entry that took over a found collection keeps the viewer's switch (SHREK was tmdb:2150).
    func testGoldenInheritedSwitches() throws {
        let switches = try loadGolden().inheritedSwitches
        XCTAssertFalse(switches.isEmpty)
        for v in switches {
            XCTAssertEqual(FranchiseDictionary.isOn(v.id, enabledIDs: Set(v.enabled), disabledIDs: Set(v.disabled)),
                           v.on, "inherited switch: \(v.about)")
        }
    }

    /// 1.0.36 turned the defaults off; an install from before writes down what it saw, once.
    func testGoldenDefaultsMigration() throws {
        XCTAssertTrue(FranchiseDictionary.defaultOnIDs.isEmpty, "franchises are off by default since 1.0.36")
        for v in try loadGolden().defaultsMigration {
            XCTAssertEqual(FranchiseDictionary.freezingFormerDefaults(enabled: Set(v.enabled), disabled: Set(v.disabled)),
                           Set(v.expected), "defaults migration: \(v.about)")
        }
    }

    /// Static franchise numbers: add, remove, merge, migrate, full block (FranchiseNumbering).
    func testGoldenStockOnAir() throws {
        for v in try loadGolden().stockOnAir {
            let pool = v.pool.enumerated().map { i, p in
                let item = Item(id: "p\(i)", title: "Pool \(i)", episodeTitle: nil, enrichment: nil, duration: p.duration)
                return p.type == "episode" ? episode(item) : movie(item)
            }
            XCTAssertEqual(FranchiseChannelBuilder.stockChannelOnAir(pool: pool), v.expected, "stock on air: \(v.about)")
        }
    }

    func testGoldenGateVectors() throws {
        XCTAssertEqual(FranchiseChannelBuilder.minimumMinutes, 720)
        XCTAssertEqual(FranchiseChannelBuilder.fallbackFilmMinutes, 100)
        XCTAssertEqual(FranchiseChannelBuilder.fallbackEpisodeMinutes, 22)
        for v in try loadGolden().gateVectors {
            XCTAssertEqual(FranchiseChannelBuilder.dynamicQualifies(
                films: v.films, shows: v.shows, minutes: v.minutes, curated: v.curated, kept: v.kept),
                           v.expected, "gate: \(v.about)")
        }
    }

    func testGoldenStickyNumbers() throws {
        let golden = try loadGolden()
        XCTAssertGreaterThanOrEqual(golden.stickyNumbers.count, 8)
        for c in golden.stickyNumbers {
            let r = FranchiseNumbering.assign(
                c.entries.map { FranchiseNumbering.Entry(key: $0.key, name: $0.name, films: $0.films, inherits: $0.inherits ?? []) },
                map: c.map, base: c.base, capacity: c.capacity)
            XCTAssertEqual(r.numbers, c.expected.numbers, "sticky numbers \(c.name)")
            XCTAssertEqual(r.map, c.expected.map, "sticky map \(c.name)")
            XCTAssertEqual(r.skipped, c.expected.skipped, "sticky skipped \(c.name)")
        }
        for v in golden.numberMapMerges {
            XCTAssertEqual(FranchiseNumbering.merge(incoming: v.incoming, local: v.local), v.expected, v.about)
        }
        for v in golden.numberMapStrings {
            XCTAssertEqual(FranchiseNumbering.encode(v.map), v.strings, v.about)
            XCTAssertEqual(FranchiseNumbering.decode(v.strings), v.map, v.about)
        }
    }

    /// The shows rule, the gate the web port's curatedQualifies shares.
    func testCuratedShowsRule() {
        let cases: [(films: Int, shows: Int, builds: Bool)] = [
            (0, 2, true), (5, 1, true), (1, 1, true), (0, 1, false), (2, 0, false), (3, 0, false),
        ]
        for c in cases {
            XCTAssertEqual(FranchiseChannelBuilder.curatedQualifies(films: c.films, shows: c.shows), c.builds,
                           "\(c.films) films, \(c.shows) shows")
        }
    }

    func testGoldenCollectionFolds() throws {
        for v in try loadGolden().collectionFolds {
            let got = FranchiseChannelBuilder.stockChannel(
                forCollectionItems: v.items.map(movie),
                enrichmentFor: lookup(v.items),
                availableStockChannelIDs: Set(v.availableStockChannelIDs))
            XCTAssertEqual(got, v.stockChannelID, "collection fold: \(v.about)")
        }
    }
}
