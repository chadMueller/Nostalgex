import XCTest
@testable import Nostalgex

/// Display numbers for runtime channels, and the franchises that start switched on.
///
/// Found franchises used to number from 220 and custom collections from 260. A library
/// with 86 franchises under ADD ALL ran the franchise numbers through 305, so two rows
/// showed the same number and interleaved in the guide. Then found franchises and the
/// server's franchise collections shared 300-499 on one id base, collections numbered after
/// the found ones, so the FRANCHISES package moved them. Then each kind got a fixed block:
/// found franchises 300-449, franchise collections 450-499, other collections 500-699.
/// Since 1.0.29 every franchise channel is in the 300s: the stock FRANCHISES package at
/// 300-306, then found franchises and franchise collections in one pool from 310 (311 since 1.0.36) to 399,
/// numbered by name. Other collections own 400-499 and HIGH ROTATION 500 up.
@MainActor
final class FranchiseNumberingTests: XCTestCase {

    private let enabledKey = AppState.enabledFranchisesKey
    private let disabledKey = AppState.disabledFranchisesKey
    private let collectionsKey = "nostalgex_enabled_collections"
    private let bundlesKey = "nostalgex_enabled_bundles"
    private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        let d = UserDefaults.standard
        for key in [enabledKey, disabledKey, collectionsKey, bundlesKey, PreferenceSync.franchiseNumbersKey] {
            if let v = d.object(forKey: key) { saved[key] = v }
            d.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        let d = UserDefaults.standard
        for key in [enabledKey, disabledKey, collectionsKey, bundlesKey, PreferenceSync.franchiseNumbersKey] {
            if let v = saved[key] { d.set(v, forKey: key) } else { d.removeObject(forKey: key) }
        }
        super.tearDown()
    }

    // MARK: - Fixtures

    private func movie(_ id: String, _ title: String, minutes: Int = 240) -> PlexMediaItem {
        PlexMediaItem(
            id: id, title: title, artist: nil, episodeTitle: nil, seTag: nil,
            summary: "", year: 2000, originallyAvailableAt: nil, contentRating: nil,
            // 240 minute films: a trilogy passes the 12 hour gate (FranchiseChannelBuilder.minimumMinutes).
            duration: minutes, ratingKey: id, partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: [], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: id, imdbID: nil, librarySource: .movie
        )
    }

    private func episode(_ id: String, show: String, minutes: Int = 45) -> PlexMediaItem {
        PlexMediaItem(
            id: id, title: show, artist: nil, episodeTitle: "Episode \(id)", seTag: "S01E01",
            summary: "", year: 2020, originallyAvailableAt: nil, contentRating: nil,
            duration: minutes, ratingKey: id, partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: [], rating: 0, userRating: 0, type: .episode, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: id, imdbID: nil, librarySource: .tv
        )
    }

    private func films(_ prefix: String, _ count: Int = 3) -> [PlexMediaItem] {
        (1...count).map { movie("\(prefix)-\($0)", "\(prefix) \($0)") }
    }

    private func franchise(_ i: Int, enabled: Bool = true, films count: Int = 3,
                           coveredBy: Int? = nil) -> FoundFranchise {
        FoundFranchise(id: "tmdb:\(10_000 + i)", name: String(format: "FRANCHISE %03d", i),
                       movies: films("f\(i)", count), tvItems: [], coveredByChannelID: coveredBy,
                       fromDictionary: false, enabled: enabled)
    }

    private func collection(_ id: String, category: CollectionCategory, enabled: Bool = true,
                            films count: Int = 3) -> DiscoveredCollection {
        let items = films(id, count)
        return DiscoveredCollection(id: id, title: id.uppercased(), movieCount: items.count, items: items,
                                    enabled: enabled, matchedChannel: nil, contentOverlap: nil, category: category)
    }

    private func makeState() -> AppState {
        let state = AppState()
        state.bundles = [
            ChannelBundle(id: AppState.franchisesBundleID, name: "FRANCHISES", description: nil,
                          channelIDs: [100, 101, 102, 103, 104, 105, 106], activeMonths: nil, enabled: true)
        ]
        state.enabledBundleIDs = [AppState.franchisesBundleID]
        state.allChannels = []
        state.discoveredCollections = []
        return state
    }

    private func shippedStaticNumbers() throws -> Set<Int> {
        let url = try XCTUnwrap(Bundle(for: AppState.self).url(forResource: "channels", withExtension: "json"))
        let config = try XCTUnwrap(ChannelConfigLoader.loadConfig(from: Data(contentsOf: url)))
        return Set(config.channels.map(\.number))
    }

    private func inBlock(_ state: AppState, _ block: DynamicChannelBlock) -> [Channel] {
        state.allChannels.filter { (block.idBase..<(block.idBase + ChannelIDSpace.categoryStride)).contains($0.id) }
            .sorted { $0.number < $1.number }
    }

    private func numbers(_ state: AppState, _ block: DynamicChannelBlock) -> [Int] {
        inBlock(state, block).map(\.number)
    }

    private func numbers(_ state: AppState, _ category: CollectionCategory) -> [Int] {
        numbers(state, category.block)
    }

    // MARK: - Ranges

    func testRangesSitClearOfEveryShippedNumber() throws {
        let staticNumbers = try shippedStaticNumbers()
        for block in DynamicChannelBlock.allCases {
            let inside = staticNumbers.filter { (block.displayNumberBase...block.displayNumberEnd).contains($0) }
            XCTAssertTrue(inside.isEmpty, "channels.json now reaches the \(block) range: \(inside.sorted())")
        }
        // Found franchises and franchise collections share one franchise block.
        for kind in [DynamicChannelBlock.foundFranchises, .collectionFranchises] {
            XCTAssertEqual(kind.displayNumberBase, 311, "CH 310 is the stock ROCKY since 1.0.36")
            XCTAssertEqual(kind.displayNumberEnd, 399)
        }
        XCTAssertEqual(DynamicChannelBlock.otherCollections.displayNumberBase, 400)
        XCTAssertEqual(DynamicChannelBlock.otherCollections.displayNumberEnd, 499)
        XCTAssertEqual(DynamicChannelBlock.allCases.map(\.capacity), [89, 89, 100])
        XCTAssertLessThan(DynamicChannelBlock.foundFranchises.displayNumberEnd,
                          DynamicChannelBlock.otherCollections.displayNumberBase)
    }

    func testEachKindHasItsOwnFixedIDBase() {
        XCTAssertEqual(DynamicChannelBlock.foundFranchises.idBase, 1_000_000, "found franchises keep their ids")
        XCTAssertEqual(DynamicChannelBlock.collectionFranchises.idBase, 1_010_000)
        XCTAssertEqual(DynamicChannelBlock.otherCollections.idBase, 1_020_000, "what the web tuner uses")
        XCTAssertEqual(CollectionCategory.franchises.block, .collectionFranchises)
        XCTAssertEqual(CollectionCategory.custom.block, .otherCollections)
    }

    func testEightySixFranchisesAndTwoFranchiseCollectionsShareCH311Through398() throws {
        let state = makeState()
        state.foundFranchises = (0..<86).map { franchise($0) }
        state.discoveredCollections = [
            collection("saga-a", category: .franchises), collection("saga-b", category: .franchises),
            collection("hanks", category: .custom), collection("nolan", category: .custom),
            collection("off", category: .custom, enabled: false)
        ]

        state.materializeDynamicChannels()

        let found = state.allChannels.filter { state.foundFranchiseChannelIDs.contains($0.id) }.map(\.number)
        XCTAssertEqual(found, Array(311...396))
        XCTAssertEqual(numbers(state, .foundFranchises), Array(311...396))
        // One pool, A to Z: FRANCHISE 000-085, then SAGA-A and SAGA-B.
        XCTAssertEqual(inBlock(state, .collectionFranchises).map(\.name), ["SAGA-A", "SAGA-B"])
        XCTAssertEqual(numbers(state, .collectionFranchises), [397, 398])
        XCTAssertEqual(inBlock(state, .collectionFranchises).map(\.id), [1_010_000, 1_010_001])
        XCTAssertEqual(numbers(state, .otherCollections), [400, 401])

        // No duplicate number anywhere: runtime numbers are unique and none lands on a
        // number channels.json uses.
        let dynamic = state.allChannels.filter { ChannelIDSpace.isDynamic($0.id) }.map(\.number)
        XCTAssertEqual(Set(dynamic).count, dynamic.count)
        XCTAssertTrue(Set(dynamic).isDisjoint(with: try shippedStaticNumbers()))
        XCTAssertEqual(state.dynamicChannelsOverCap, [:])

        // The guide order is by number, so each kind runs as one contiguous block.
        XCTAssertEqual(state.allChannels.map(\.number), state.allChannels.map(\.number).sorted())
    }

    // MARK: - One franchise pool, numbered by name

    private func collectionChannels(_ state: AppState) -> [String: [Int]] {
        Dictionary(uniqueKeysWithValues: (inBlock(state, .collectionFranchises) + inBlock(state, .otherCollections))
            .map { ($0.name, [$0.id, $0.number]) })
    }

    func testFranchiseCollectionsAndFoundFranchisesInterleaveByName() {
        let state = makeState()
        state.enabledBundleIDs.formUnion([CollectionCategory.franchises.bundleID, CollectionCategory.custom.bundleID])
        state.discoveredCollections = [
            collection("alien saga", category: .franchises), collection("mad max", category: .franchises),
            collection("hanks", category: .custom)
        ]
        // Nothing found: the collections start the block.
        state.foundFranchises = []
        state.materializeDynamicChannels()
        let baseline = collectionChannels(state)
        XCTAssertEqual(baseline["ALIEN SAGA"], [1_010_000, 311])
        XCTAssertEqual(baseline["MAD MAX"], [1_010_001, 312])
        XCTAssertEqual(baseline["HANKS"], [1_020_000, 400])

        // 64 found (FRANCHISE 000-063) sort between ALIEN SAGA and MAD MAX, but numbers are static
        // (FranchiseNumbering): the collections keep theirs and the new ones take the next free ones.
        state.foundFranchises = (0..<64).map { franchise($0) }
        state.materializeDynamicChannels()
        XCTAssertEqual(collectionChannels(state)["ALIEN SAGA"], [1_010_000, 311])
        XCTAssertEqual(collectionChannels(state)["MAD MAX"], [1_010_001, 312])
        XCTAssertEqual(numbers(state, .foundFranchises), Array(313...376))
        XCTAssertEqual(collectionChannels(state)["HANKS"], [1_020_000, 400], "other collections never move")

        // One found franchise switched off through the real toggle: a gap, nothing moves.
        state.toggleFranchise(state.foundFranchises[10])
        XCTAssertEqual(collectionChannels(state)["MAD MAX"], [1_010_001, 312])
        XCTAssertEqual(numbers(state, .foundFranchises), Array(313...376).filter { $0 != 323 })
        XCTAssertEqual(collectionChannels(state)["HANKS"], [1_020_000, 400])

        // A full block still leaves the other collections alone.
        state.foundFranchises = (0..<170).map { franchise($0) }
        state.materializeDynamicChannels()
        XCTAssertEqual(collectionChannels(state)["HANKS"], [1_020_000, 400])
    }

    /// Found franchises belong to the stock FRANCHISES package, so with it off they hold
    /// no channel. The franchise collections keep their numbers (static since 1.0.36).
    func testWithTheFranchisesPackageOffCollectionsKeepTheirNumbers() {
        let state = makeState()
        state.enabledBundleIDs.formUnion([CollectionCategory.franchises.bundleID])
        state.discoveredCollections = [
            collection("alien saga", category: .franchises), collection("mad max", category: .franchises)
        ]
        state.foundFranchises = (0..<3).map { franchise($0) }
        state.materializeDynamicChannels()
        XCTAssertEqual(numbers(state, .collectionFranchises), [311, 315])

        state.enabledBundleIDs.remove(AppState.franchisesBundleID)
        state.rebuildLineupAfterBundleChange(newlyEnabled: [], byViewer: false)
        XCTAssertEqual(numbers(state, .collectionFranchises), [311, 315])
        XCTAssertEqual(numbers(state, .foundFranchises), [])
        XCTAssertEqual(state.foundFranchiseChannelIDs, [])
    }

    func testFoundFranchisesKeepTheirIDs() {
        let state = makeState()
        state.foundFranchises = (0..<3).map { franchise($0) }
        state.materializeDynamicChannels()
        XCTAssertEqual(inBlock(state, .foundFranchises).map(\.id), [1_000_000, 1_000_001, 1_000_002])
    }

    // MARK: - Full blocks

    func testFranchiseBlockIsCappedAt399AndKeepsTheBiggestOfBothKinds() {
        let state = makeState()
        state.enabledBundleIDs.insert(CollectionCategory.franchises.bundleID)
        // 93 found (five with 3 films) and two franchise collections (5 and 3 films): 95 on,
        // six too many for 89 places. The six 3-film ones wait, whatever their kind.
        state.foundFranchises = (0..<93).map { franchise($0, films: $0 < 5 ? 3 : 4) }
        state.discoveredCollections = [
            collection("saga-a", category: .franchises, films: 5),
            collection("saga-b", category: .franchises, films: 3),
            collection("hanks", category: .custom)
        ]

        state.materializeDynamicChannels()

        let found = inBlock(state, .foundFranchises)
        XCTAssertEqual(found.count, 88)
        XCTAssertEqual(found.first?.number, 311)
        XCTAssertEqual(found.last?.number, 398)
        XCTAssertEqual(found.map(\.name), found.map(\.name).sorted(), "A to Z")
        XCTAssertFalse(found.contains { $0.name == "FRANCHISE 000" || $0.name == "FRANCHISE 004" },
                       "the 3-film ones are the ones left out")
        XCTAssertEqual(inBlock(state, .collectionFranchises).map(\.name), ["SAGA-A"])
        XCTAssertEqual(numbers(state, .collectionFranchises), [399])
        XCTAssertEqual(state.dynamicChannelsOverCap[.foundFranchises], 5, "counted in the found list")
        XCTAssertEqual(state.dynamicChannelsOverCap[.collectionFranchises], 1, "and in the collections list")
        XCTAssertEqual(numbers(state, .otherCollections), [400], "other collections keep their numbers")

        // Switching some off frees the block and the counters clear.
        for i in 5..<11 { state.foundFranchises[i].enabled = false }
        state.materializeDynamicChannels()
        XCTAssertEqual(state.dynamicChannelsOverCap, [:])
        let all = state.allChannels.filter { $0.number >= 311 && $0.number <= 399 }
        XCTAssertEqual(all.map(\.number), Array(311...399))
    }

    func testFranchiseCollectionsAloneFillTheBlockAndKeepTheBiggest() {
        let state = makeState()
        state.enabledBundleIDs.insert(CollectionCategory.franchises.bundleID)
        // 92 on; three have 3 films, the rest 5. Ties on films go by name, then id.
        state.discoveredCollections = (0..<92).map { i in
            collection(String(format: "saga-%02d", i), category: .franchises, films: [7, 20, 41].contains(i) ? 3 : 5)
        }

        state.materializeDynamicChannels()

        let kept = inBlock(state, .collectionFranchises)
        XCTAssertEqual(kept.count, 89)
        XCTAssertEqual(kept.map(\.number), Array(311...399))
        XCTAssertEqual(kept.map(\.id), Array(1_010_000...1_010_088))
        XCTAssertFalse(kept.contains { ["SAGA-07", "SAGA-20", "SAGA-41"].contains($0.name) })
        XCTAssertEqual(kept.map(\.name), kept.map(\.name).sorted())
        XCTAssertEqual(state.dynamicChannelsOverCap[.collectionFranchises], 3)
        XCTAssertNil(state.dynamicChannelsOverCap[.foundFranchises])
        XCTAssertEqual(numbers(state, .otherCollections), [], "nothing spills into 400")
    }

    func testOverflowOrderIsFilmsThenNameThenStableID() {
        struct Entry { let id: String; let name: String; let films: Int }
        let entries = [
            Entry(id: "b", name: "SAME", films: 4), Entry(id: "a", name: "SAME", films: 4),
            Entry(id: "z", name: "ZED", films: 9), Entry(id: "c", name: "ALPHA", films: 4),
            Entry(id: "d", name: "SMALL", films: 2)
        ]
        let result = DynamicChannelBlock.keptInDisplayOrder(entries, capacity: 3,
            name: \.name, stableID: \.id, films: \.films)
        // Kept: ZED (9 films), then the 4-film ties by name: ALPHA, SAME(a). SAME(b) and SMALL wait.
        XCTAssertEqual(result.kept.map(\.id), ["c", "a", "z"], "numbered A to Z, id breaking the name tie")
        XCTAssertEqual(result.skipped, 2)

        // Under capacity nothing is dropped and the order is A to Z.
        let all = DynamicChannelBlock.keptInDisplayOrder(entries, capacity: 10,
            name: \.name, stableID: \.id, films: \.films)
        XCTAssertEqual(all.kept.map(\.id), ["c", "a", "b", "d", "z"])
        XCTAssertEqual(all.skipped, 0)
        // Input order never matters.
        let reversed = DynamicChannelBlock.keptInDisplayOrder(Array(entries.reversed()), capacity: 3,
            name: \.name, stableID: \.id, films: \.films)
        XCTAssertEqual(reversed.kept.map(\.id), ["c", "a", "z"])
    }

    func testCollectionRangeIsCappedAt499() {
        let state = makeState()
        state.enabledBundleIDs.insert(CollectionCategory.custom.bundleID)
        state.discoveredCollections = (0..<103).map { collection(String(format: "set-%03d", $0), category: .custom) }

        state.materializeDynamicChannels()

        let custom = numbers(state, .custom)
        XCTAssertEqual(custom.count, 100)
        XCTAssertEqual(custom.first, 400)
        XCTAssertEqual(custom.last, 499)
        XCTAssertEqual(state.dynamicChannelsOverCap[.otherCollections], 3)
        // Unchanged rule, the one the web tuner mirrors: the first 100 A to Z.
        XCTAssertEqual(inBlock(state, .otherCollections).last?.name, "SET-099")
    }

    // MARK: - Saved choices survive the renumber

    func testSavedChoicesAreKeyedByIDSoTheyComeBackOnTheNewNumbers() {
        // What an older build left behind: ids, never numbers.
        UserDefaults.standard.set(["tmdb:10001", "tmdb:10003"], forKey: enabledKey)
        UserDefaults.standard.set(["hanks"], forKey: collectionsKey)

        let state = makeState()
        XCTAssertEqual(state.enabledFranchiseIDs, ["tmdb:10001", "tmdb:10003"])
        // A runtime row restored from an old snapshot still carries its old number.
        state.allChannels = [Channel(id: CollectionCategory.franchises.idBase, number: 221, name: "FRANCHISE 001",
                                     color: .blue, category: CollectionCategory.franchises.rawValue,
                                     rules: nil, timeRestrictions: nil, minItems: 3)]
        // Rebuilt lists resolve enabled state from the saved ids, the way the scan does.
        state.foundFranchises = (0..<4).map { i in
            franchise(i, enabled: FranchiseDictionary.isOn("tmdb:\(10_000 + i)",
                                                           enabledIDs: state.enabledFranchiseIDs,
                                                           disabledIDs: state.disabledFranchiseIDs))
        }
        state.discoveredCollections = [
            collection("hanks", category: .custom, enabled: state.enabledCollectionKeys.contains("hanks")),
            collection("nolan", category: .custom, enabled: state.enabledCollectionKeys.contains("nolan"))
        ]

        state.materializeDynamicChannels()

        let dynamic = state.allChannels.filter { ChannelIDSpace.isDynamic($0.id) }
        XCTAssertEqual(dynamic.map(\.name), ["FRANCHISE 001", "FRANCHISE 003", "HANKS"])
        XCTAssertEqual(dynamic.map(\.number), [311, 312, 400])
        XCTAssertFalse(state.allChannels.contains { $0.number == 221 }, "the stale row is gone")

        // The snapshot row path agrees.
        let row = StoredFoundFranchise.from(franchise(3))
        XCTAssertTrue(row.resolve(itemLookup: [:], enabledIDs: state.enabledFranchiseIDs).enabled)
    }

    // MARK: - A collection that changes group (2026-12-28)

    /// The MY COLLECTIONS rule moves mixed and holiday collections out of FRANCHISES. A viewer's switch is saved by
    /// collection id, never by group or number, so one switched on as a franchise collection stays on under MY
    /// COLLECTIONS (its number moves from the CH 311 block to CH 400) and one never switched on stays off.
    func testASwitchedOnCollectionThatMovesToMYCOLLECTIONSStaysOnAndOneNeverSwitchedOnStaysOff() {
        UserDefaults.standard.set(["decade"], forKey: collectionsKey)

        let before = makeState()
        before.discoveredCollections = [
            collection("decade", category: .franchises, enabled: before.enabledCollectionKeys.contains("decade")),
            collection("holiday", category: .franchises, enabled: before.enabledCollectionKeys.contains("holiday"))
        ]
        before.materializeDynamicChannels()
        XCTAssertEqual(inBlock(before, .collectionFranchises).map(\.name), ["DECADE"])
        XCTAssertEqual(numbers(before, .collectionFranchises), [311])

        // The next launch: the scan files both under MY COLLECTIONS and resolves each switch from the saved ids.
        let after = makeState()
        after.discoveredCollections = [
            collection("decade", category: .custom, enabled: after.enabledCollectionKeys.contains("decade")),
            collection("holiday", category: .custom, enabled: after.enabledCollectionKeys.contains("holiday"))
        ]
        after.materializeDynamicChannels()
        after.applyBundleFilter()

        XCTAssertEqual(after.enabledCollectionKeys, ["decade"], "nothing rewrote the saved switches")
        XCTAssertEqual(after.discoveredCollections.map(\.enabled), [true, false])
        XCTAssertTrue(inBlock(after, .collectionFranchises).isEmpty)
        XCTAssertEqual(inBlock(after, .otherCollections).map(\.name), ["DECADE"])
        XCTAssertEqual(numbers(after, .otherCollections), [400])
        XCTAssertTrue(after.channels.contains { $0.number == 400 && $0.name == "DECADE" }, "it airs in the guide")
        XCTAssertFalse(after.channels.contains { $0.name == "HOLIDAY" }, "a new MY COLLECTIONS row starts off")
    }

    // MARK: - Default-on franchises

    private func enrichment(_ fid: Int, _ name: String) -> MediaEnrichment {
        MediaEnrichment(
            tmdbID: UUID().uuidString, imdbID: nil, mediaType: "movie",
            keywords: [], networks: [], productionCompanies: [], tmdbGenres: [],
            imdbRating: nil, imdbVotes: nil, rottenTomatoesScore: nil, metacriticScore: nil,
            awards: nil, franchiseID: fid, franchiseName: name, fetchedAt: Date()
        )
    }

    private var trek: [PlexMediaItem] {
        [movie("st1", "Star Trek: The Motion Picture"), movie("st2", "Star Trek II: The Wrath of Khan"),
         movie("st3", "Star Trek III: The Search for Spock")]
    }
    private var fast: [PlexMediaItem] {
        [movie("ff1", "The Fast and the Furious"), movie("ff2", "2 Fast 2 Furious"), movie("ff3", "Fast Five")]
    }
    private var wick: [PlexMediaItem] {
        [movie("w1", "John Wick"), movie("w2", "John Wick: Chapter 2"),
         movie("w3", "John Wick: Chapter 3 - Parabellum")]
    }

    private var lookup: (PlexMediaItem) -> MediaEnrichment? {
        var map: [String: MediaEnrichment] = [:]
        for m in trek { map[m.id] = enrichment(151, "Star Trek: The Original Series Collection") }
        for m in fast { map[m.id] = enrichment(9485, "The Fast and the Furious Collection") }
        for m in wick { map[m.id] = enrichment(404609, "John Wick Collection") }
        return { map[$0.id] }
    }

    private func onNames(_ state: AppState) -> [String] {
        state.listedFoundFranchises.filter(\.enabled).map(\.name).sorted()
    }

    /// Chad, 2026-12-08: "12 hours is good". A new franchise channel needs 12 hours of films and episodes; a
    /// channel the viewer already has keeps its number and stays, however short.
    func testTheTwelveHourRuleOnlyStopsNewChannels() {
        // Two 6 hour trilogies. On an install from before 1.0.36 both were listed and DIE HARD was on.
        let short = (1...3).map { movie("dh\($0)", "Die Hard \($0)", minutes: 120) }
            + (1...3).map { movie("al\($0)", "Alien \($0)", minutes: 120) }
        let lookup: (PlexMediaItem) -> MediaEnrichment? = { [self] item in
            item.id.hasPrefix("dh") ? enrichment(1570, "Die Hard Collection") : enrichment(8091, "Alien Collection")
        }
        let state = makeState()
        state.enabledFranchiseIDs = ["tmdb:1570"]
        state.allItems = short
        state.franchiseNumbersAwaitFreeze = true

        // A build before the franchises are known (a collection scan landing first) freezes nothing.
        state.materializeDynamicChannels()
        XCTAssertTrue(state.franchiseNumbersAwaitFreeze)
        XCTAssertEqual(state.franchiseNumberMap, [:])

        // The first real pass keeps the old gate (3+ films), so the lineup is today's, and freezes its numbers.
        state.rebuildFoundFranchises(enrichmentFor: lookup)
        XCTAssertEqual(state.foundFranchises.map(\.name), ["ALIEN", "DIE HARD"])
        state.materializeDynamicChannels()
        XCTAssertFalse(state.franchiseNumbersAwaitFreeze)
        XCTAssertEqual(state.franchiseNumberMap, ["f:tmdb:1570": 311])

        // From then on the 12 hour rule applies: DIE HARD, which the viewer has, stays on CH 311; ALIEN, never
        // switched on, is not offered.
        state.rebuildFoundFranchises(enrichmentFor: lookup)
        state.materializeDynamicChannels()
        XCTAssertEqual(state.foundFranchises.map(\.name), ["DIE HARD"])
        XCTAssertEqual(numbers(state, .foundFranchises), [311])

        // A new install never had either: nothing under 12 hours is offered.
        let fresh = makeState()
        fresh.allItems = short
        fresh.rebuildFoundFranchises(enrichmentFor: lookup)
        XCTAssertEqual(fresh.foundFranchises.map(\.name), [])
    }

    func testNoFranchiseIsOnByDefault() {
        // Chad, 2026-12-08: "franchises shouldnt be on by default". STAR TREK and FAST & FURIOUS were.
        XCTAssertTrue(FranchiseDictionary.defaultOnIDs.isEmpty)
    }

    func testANewInstallStartsWithEveryFranchiseOff() {
        let state = makeState()
        state.allItems = trek + fast + wick
        state.rebuildFoundFranchises(enrichmentFor: lookup)
        state.materializeDynamicChannels()
        state.applyBundleFilter()

        XCTAssertEqual(onNames(state), [])
        XCTAssertFalse(state.channels.contains { $0.name == "STAR TREK" || $0.name == "FAST & FURIOUS" })
        XCTAssertNil(UserDefaults.standard.stringArray(forKey: enabledKey))
    }

    /// An install from before 1.0.36 keeps what it saw: the former defaults are written down as on, unless the viewer
    /// had switched one off. Once; a new install (no stored lineup) only sets the flag.
    func testAnInstallFromBeforeKeepsTheFormerDefaultsOnce() throws {
        let suiteName = "FranchiseNumberingTests-\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }
        suite.set(["nostalgex"], forKey: PreferenceSync.enabledBundlesKey)

        let state = makeState()
        state.enabledFranchiseIDs = []
        state.disabledFranchiseIDs = ["dict:STAR TREK"]
        state.migrateFranchiseDefaultsIfNeeded(defaults: suite)
        XCTAssertEqual(state.enabledFranchiseIDs, ["dict:FAST & FURIOUS", "dict:JASON BOURNE"])
        XCTAssertTrue(suite.bool(forKey: AppState.franchiseDefaultsFrozenKey))

        state.allItems = trek + fast + wick
        state.rebuildFoundFranchises(enrichmentFor: lookup)
        XCTAssertEqual(onNames(state), ["FAST & FURIOUS"])

        // Once: switching FAST & FURIOUS off afterwards is not undone by a later launch.
        state.enabledFranchiseIDs = []
        state.migrateFranchiseDefaultsIfNeeded(defaults: suite)
        XCTAssertEqual(state.enabledFranchiseIDs, [])

        // A new install: nothing stored, nothing written.
        let freshName = "FranchiseNumberingTests-\(UUID().uuidString)"
        let fresh = try XCTUnwrap(UserDefaults(suiteName: freshName))
        defer { fresh.removePersistentDomain(forName: freshName) }
        let newState = makeState()
        newState.enabledFranchiseIDs = []
        newState.disabledFranchiseIDs = []
        newState.migrateFranchiseDefaultsIfNeeded(defaults: fresh)
        XCTAssertEqual(newState.enabledFranchiseIDs, [])
        XCTAssertTrue(fresh.bool(forKey: AppState.franchiseDefaultsFrozenKey))
    }

    /// Bot review on #363: the first build after the update keeps every franchise on the gate it was built under, and
    /// freezes the numbers of what it built. Up to 1.0.35 a franchise with no stock channel needed 3 films. A small
    /// curated one (one Star Trek film and four episodes of one show, 5 hours) never had a channel then, and is under
    /// the 12 hours a new channel needs now. The former-defaults freeze writes STAR TREK down as on, so the first build
    /// must not give it a channel, or its number would keep it for good.
    func testTheFirstBuildAfterTheUpdateNeverKeepsASmallFranchiseThatHadNoChannel() throws {
        let suiteName = "FranchiseNumberingTests-\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }
        suite.set(["nostalgex"], forKey: PreferenceSync.enabledBundlesKey)   // an install from before 1.0.36

        let small = [movie("st1", "Star Trek: The Motion Picture", minutes: 130)]
            + (1...4).map { episode("pic\($0)", show: "Star Trek: Picard") }
        let smallLookup: (PlexMediaItem) -> MediaEnrichment? = { [self] item in
            item.id == "st1" ? enrichment(151, "Star Trek: The Original Series Collection") : nil
        }
        let state = makeState()
        state.enabledFranchiseIDs = []
        state.disabledFranchiseIDs = []
        state.migrateFranchiseDefaultsIfNeeded(defaults: suite)
        XCTAssertTrue(state.enabledFranchiseIDs.contains("dict:STAR TREK"), "the freeze writes the former default down")
        state.allItems = small
        state.franchiseNumbersAwaitFreeze = true

        state.rebuildFoundFranchises(enrichmentFor: smallLookup)
        state.materializeDynamicChannels()
        XCTAssertFalse(state.franchiseNumbersAwaitFreeze, "the numbers froze")
        XCTAssertNil(state.franchiseNumberMap["f:dict:STAR TREK"], "no number: it never had a channel")
        XCTAssertEqual(numbers(state, .foundFranchises), [])

        // And from then on the 12 hour rule keeps it off.
        state.rebuildFoundFranchises(enrichmentFor: smallLookup)
        state.materializeDynamicChannels()
        XCTAssertEqual(numbers(state, .foundFranchises), [])

        // The control: three Star Trek films had a channel on 1.0.35, so the first build keeps it, however short.
        let had = makeState()
        had.enabledFranchiseIDs = ["dict:STAR TREK"]
        had.allItems = trek.map { movie($0.id, $0.title, minutes: 110) }
        had.franchiseNumbersAwaitFreeze = true
        had.rebuildFoundFranchises(enrichmentFor: lookup)
        had.materializeDynamicChannels()
        XCTAssertEqual(had.franchiseNumberMap["f:dict:STAR TREK"], 311)
        had.rebuildFoundFranchises(enrichmentFor: lookup)
        had.materializeDynamicChannels()
        XCTAssertEqual(numbers(had, .foundFranchises), [311], "kept on the old gate")
    }

    /// Static numbers through the real lineup: switching one off leaves a gap and moves nothing; on again, it gets
    /// its number back; the map is what a relaunch would read.
    func testFranchiseNumbersStayPutWhenOneIsSwitched() {
        let state = makeState()
        state.allItems = trek + fast + wick
        state.rebuildFoundFranchises(enrichmentFor: lookup)
        state.setAllFoundFranchises(enabled: true)
        func numbers() -> [String: Int] {
            Dictionary(uniqueKeysWithValues: state.channels.filter { $0.rules == nil }.map { ($0.name, $0.number) })
        }
        XCTAssertEqual(numbers(), ["FAST & FURIOUS": 311, "JOHN WICK": 312, "STAR TREK": 313])

        state.toggleFranchise(state.listedFoundFranchises.first { $0.name == "JOHN WICK" }!)
        XCTAssertEqual(numbers(), ["FAST & FURIOUS": 311, "STAR TREK": 313], "312 is a gap, STAR TREK does not move")

        state.toggleFranchise(state.listedFoundFranchises.first { $0.name == "JOHN WICK" }!)
        XCTAssertEqual(numbers(), ["FAST & FURIOUS": 311, "JOHN WICK": 312, "STAR TREK": 313])
        XCTAssertEqual(FranchiseNumbering.decode(UserDefaults.standard.stringArray(forKey: PreferenceSync.franchiseNumbersKey) ?? []),
                       state.franchiseNumberMap)
        XCTAssertEqual(state.franchiseNumberMap["f:dict:STAR TREK"], 313)
    }

    func testAddAllAndRemoveAllStillWorkWithDefaults() {
        let state = makeState()
        state.allItems = trek + fast + wick
        state.rebuildFoundFranchises(enrichmentFor: lookup)

        state.setAllFoundFranchises(enabled: false)
        XCTAssertEqual(onNames(state), [])
        XCTAssertTrue(state.channels.filter { $0.rules == nil }.isEmpty)

        let relaunched = makeState()
        relaunched.allItems = trek + fast + wick
        relaunched.rebuildFoundFranchises(enrichmentFor: lookup)
        XCTAssertEqual(onNames(relaunched), [], "REMOVE ALL stays off across a relaunch")

        relaunched.setAllFoundFranchises(enabled: true)
        XCTAssertEqual(onNames(relaunched), ["FAST & FURIOUS", "JOHN WICK", "STAR TREK"])
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: disabledKey), [])
        XCTAssertEqual(relaunched.channels.filter { $0.rules == nil }.map(\.number), [311, 312, 313])
    }

    func testNoChannelWhenTheLibraryHasNoneOfThem() {
        let state = makeState()
        state.allItems = wick + [trek[0], fast[0]]   // one film each: under the three-film gate
        state.rebuildFoundFranchises(enrichmentFor: lookup)
        state.materializeDynamicChannels()
        state.applyBundleFilter()

        XCTAssertEqual(state.listedFoundFranchises.map(\.name), ["JOHN WICK"])
        XCTAssertFalse(state.channels.contains { $0.name == "STAR TREK" || $0.name == "FAST & FURIOUS" })
    }
}
