import XCTest
@testable import Nostalgex

/// The country rule (`ChannelRules.countries`, docs/COUNTRY-RULE.md) and the channels.json `addOns` guard.
///
/// `scripts/country-golden.json` is read here AND by the web engine's node test
/// (`npm run test:country-rule`), and by the Roku and Android ports: the same table, the same name lookups and the
/// same verdicts in every engine.
final class CountryRuleTests: XCTestCase {

    private struct Golden: Decodable {
        let table: String
        let names: [String: String?]
        let cases: [Case]
    }

    private struct Case: Decodable {
        let name: String
        let type: String
        let server: [String]
        let tmdbOrigin: [String]
        let rule: [String]
        let expect: Bool
    }

    private struct RequirementsGolden: Decodable {
        let channels: [String: [String]]
    }

    /// Repo root, found from this source file: NostalgexTests -> Nostalgex -> root.
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func golden() throws -> Golden {
        try JSONDecoder().decode(Golden.self, from: Data(contentsOf: Self.repoRoot.appendingPathComponent("scripts/country-golden.json")))
    }

    private func bundled(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: AppState.self).url(forResource: name, withExtension: "json"),
                                "\(name).json is not in the app bundle")
        return try Data(contentsOf: url)
    }

    private func item(type: String, server: [String]) -> PlexMediaItem {
        let isEpisode = type == "episode"
        return PlexMediaItem(
            id: "golden", title: "T", artist: nil, episodeTitle: nil, seTag: nil, summary: "", year: 2000,
            originallyAvailableAt: nil, contentRating: nil, duration: 30, ratingKey: "golden", partKey: nil,
            container: nil, videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil, genres: ["Drama"],
            rating: 0, userRating: 0, type: isEpisode ? .episode : .movie, thumb: nil, art: nil, viewCount: 0,
            addedAt: 0, studio: nil, tmdbID: "1", imdbID: nil, librarySource: isEpisode ? .tv : .movie,
            countries: server.isEmpty ? nil : server
        )
    }

    private func enrichment(type: String, origin: [String]) -> MediaEnrichment {
        MediaEnrichment(
            tmdbID: "1", imdbID: nil, mediaType: type == "episode" ? "tv" : "movie", keywords: [], networks: [],
            productionCompanies: [], tmdbGenres: [], imdbRating: nil, imdbVotes: nil, rottenTomatoesScore: nil,
            metacriticScore: nil, awards: nil, originCountries: origin, fetchedAt: Date()
        )
    }

    private func cache(_ item: PlexMediaItem, _ enrichment: MediaEnrichment?) -> AppState.FilterCache {
        AppState.FilterCache(
            item: item, titleLower: item.title.lowercased(), episodeTitleLower: "",
            genresLowerSet: Set(item.genres.map { $0.lowercased() }), enrichment: enrichment, itemStudioLower: ""
        )
    }

    // MARK: - The shared golden file

    func testTheTableIsTheGoldenTable() throws {
        XCTAssertEqual(CountryRule.table, try golden().table)
    }

    func testEveryGoldenNameReadsAsTheSameCode() throws {
        let names = try golden().names
        XCTAssertEqual(names.count, 25)
        for (raw, code) in names {
            XCTAssertEqual(CountryRule.code(for: raw), code, "name \(raw.debugDescription)")
        }
    }

    func testEveryGoldenCaseGivesTheSameVerdict() throws {
        let cases = try golden().cases
        XCTAssertEqual(cases.count, 22)
        for c in cases {
            XCTAssertEqual(
                CountryRule.matches(isEpisode: c.type == "episode", serverCountries: c.server,
                                    originCountries: c.tmdbOrigin, want: CountryRule.wanted(c.rule)),
                c.expect, c.name)
        }
    }

    /// The same verdicts through the channel filter: a channel whose only other rule is the type.
    @MainActor
    func testEveryGoldenCaseGivesTheSameVerdictThroughTheFilter() throws {
        for c in try golden().cases {
            var rules = ChannelRules()
            rules.type = c.type == "episode" ? .episode : .movie
            rules.countries = c.rule
            let pool = AppState.filterItems(
                [cache(item(type: c.type, server: c.server), enrichment(type: c.type, origin: c.tmdbOrigin))],
                rules: rules, memberships: ChannelMemberships.empty, exclusiveRules: [])
            XCTAssertEqual(!pool.isEmpty, c.expect, c.name)
        }
    }

    // MARK: - A gate in front of every way in

    /// An editorial override and a manifest claim both put a title on a channel whatever its other rules say. The
    /// country rule still keeps a US show off.
    @MainActor
    func testTheGateStandsInFrontOfEditorialOverridesAndTheManifest() throws {
        var rules = ChannelRules()
        rules.type = .episode
        rules.countries = ["GB"]
        rules.editorialOverrides = ["T"]
        let us = cache(item(type: "episode", server: ["United States of America"]), nil)
        let uk = cache(item(type: "episode", server: ["United Kingdom"]), nil)
        XCTAssertTrue(AppState.filterItems([us], rules: rules, memberships: .empty, exclusiveRules: []).isEmpty)
        XCTAssertEqual(AppState.filterItems([uk], rules: rules, memberships: .empty, exclusiveRules: []).count, 1)

        let manifest = try JSONDecoder().decode(ChannelMemberships.self, from: Data(#"""
        {"version":1,"generated":"","items":{"tv:1":{"channels":[9001]}}}
        """#.utf8))
        var claimed = ChannelRules()
        claimed.type = .episode
        claimed.countries = ["GB"]
        claimed.manifestOnly = true
        XCTAssertTrue(AppState.filterItems([us], rules: claimed, forChannelID: 9001, memberships: manifest, exclusiveRules: []).isEmpty,
                      "a manifest claim does not open the gate")
        XCTAssertEqual(AppState.filterItems([uk], rules: claimed, forChannelID: 9001, memberships: manifest, exclusiveRules: []).count, 1,
                       "the claim still works for a title from a listed country")
    }

    // MARK: - channels.json addOns

    /// The bundled file carries THE TELLY as an add-on this build reads: eight channels, CH 140 to 147, each with a
    /// country rule, and its package.
    func testTheBundledFileMergesTheTellyAddOn() throws {
        let config = try XCTUnwrap(ChannelConfigLoader.loadConfig(from: bundled("channels")))
        let telly = config.channels.filter { (426...433).contains($0.id) }
        XCTAssertEqual(telly.map(\.number), Array(140...147))
        XCTAssertTrue(telly.allSatisfy { !($0.rules?.countries ?? []).isEmpty })
        let bundle = try XCTUnwrap(config.bundles.first { $0.id == "telly" })
        XCTAssertEqual(bundle.name, "THE TELLY")
        XCTAssertEqual(bundle.channelIDs, Array(426...433))
        XCTAssertEqual(Set(config.channels.map(\.id)).count, config.channels.count, "no channel id twice")
    }

    /// A build that does not implement a key an add-on requires leaves the add-on out, which is what the released
    /// apps do by never reading the list.
    func testAnAddOnNeedingAnUnknownKeyIsLeftOut() throws {
        let data = try bundled("channels")
        let with = try XCTUnwrap(ChannelConfigLoader.loadConfig(from: data))
        let without = try XCTUnwrap(ChannelConfigLoader.loadConfig(from: data, supported: []))
        XCTAssertEqual(with.channels.count - without.channels.count, 8)
        XCTAssertFalse(without.channels.contains { (426...433).contains($0.id) })
        XCTAssertFalse(without.bundles.contains { $0.id == "telly" })
    }

    /// The golden file's add-on cases: an add-on is merged only when its `requires` is a non-empty list of keys
    /// the engine implements.
    func testEveryGoldenAddOnCaseIsMergedTheSameWay() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.repoRoot
            .appendingPathComponent("scripts/country-golden.json"))) as? [String: Any])
        let cases = try XCTUnwrap(root["addOns"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 6)
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let addOn = try XCTUnwrap(c["addOn"] as? [String: Any])
            let supported = Set(c["supported"] as? [String] ?? [])
            let doc: [String: Any] = [
                "version": 1, "bundles": [["id": "a", "name": "A", "channelIDs": [1]]], "exclusiveRules": [],
                "channels": [["id": 1, "number": 1, "name": "ONE", "colorHex": "#FFFFFF"]], "addOns": [addOn],
            ]
            let config = try XCTUnwrap(ChannelConfigLoader.loadConfig(
                from: JSONSerialization.data(withJSONObject: doc), supported: supported), name)
            let id = try XCTUnwrap((addOn["channels"] as? [[String: Any]])?.first?["id"] as? Int)
            XCTAssertEqual(config.channels.contains { $0.id == id }, c["merged"] as? Bool, name)
        }
    }

    /// An add-on this build cannot decode is left out; the rest of the file still loads.
    func testABrokenAddOnNeverCostsTheFile() throws {
        let json = #"""
        {"version": 99, "bundles": [{"id": "a", "name": "A", "channelIDs": [1]}], "exclusiveRules": [],
         "channels": [{"id": 1, "number": 1, "name": "ONE", "colorHex": "#FFFFFF"}],
         "addOns": [
           {"id": "broken", "requires": ["countries"], "channels": [{"id": "not a number"}]},
           {"id": "future", "requires": ["countries", "somethingNew"], "channels": [{"id": 3, "number": 3, "name": "THREE", "colorHex": "#000000"}]},
           {"id": "ok", "requires": ["countries"], "channels": [{"id": 2, "number": 2, "name": "TWO", "colorHex": "#000000", "rules": {"countries": ["GB"]}}],
            "bundles": [{"id": "b", "name": "B", "channelIDs": [2]}]}
         ]}
        """#
        let config = try XCTUnwrap(ChannelConfigLoader.loadConfig(from: Data(json.utf8)))
        XCTAssertEqual(config.channels.map(\.id), [1, 2])
        XCTAssertEqual(config.bundles.map(\.id), ["a", "b"])
        XCTAssertEqual(config.channels.last?.rules?.countries, ["GB"])

        let notAList = ##"{"version": 99, "channels": [{"id": 1, "number": 1, "name": "ONE", "colorHex": "#FFFFFF"}], "addOns": 5}"##
        XCTAssertEqual(ChannelConfigLoader.loadConfig(from: Data(notAList.utf8))?.channels.map(\.id), [1])
    }

    // MARK: - Plain words

    /// The add-on channels' requirement lines match the web engine's golden file, "From:" line included.
    func testTheTellyRequirementsMatchTheWebEngine() throws {
        let golden = try JSONDecoder().decode(RequirementsGolden.self, from: Data(contentsOf: Self.repoRoot
            .appendingPathComponent("scripts/channel-requirements-golden.json")))
        let config = try XCTUnwrap(ChannelConfigLoader.loadConfig(from: bundled("channels")))
        for ch in config.channels where (426...433).contains(ch.id) {
            XCTAssertEqual(ch.rules?.plainLanguageRequirements, golden.channels[String(ch.id)], ch.name)
        }
        var rules = ChannelRules()
        rules.countries = ["GB", "ie", "XX"]
        XCTAssertEqual(rules.plainLanguageRequirements, ["From: United Kingdom, Ireland, XX"])
    }

    // MARK: - Getting the country onto an item

    func testTMDBOriginCountries() {
        XCTAssertEqual(TMDBService.originCountries(from: ["origin_country": ["gb"]]), ["GB"])
        XCTAssertEqual(TMDBService.originCountries(from: ["origin_country": ["US"], "production_countries": [["iso_3166_1": "GB"]]]), ["US"])
        XCTAssertEqual(TMDBService.originCountries(from: ["production_countries": [["iso_3166_1": "GB"], ["iso_3166_1": "gb"], ["iso_3166_1": "IE"]]]), ["GB", "IE"])
        XCTAssertEqual(TMDBService.originCountries(from: [:]), [])
    }

    func testAnEnrichmentRowWithoutTheColumnIsUnknownNotEmpty() throws {
        let decoder = JSONDecoder()
        let without = try decoder.decode(MediaEnrichment.self, from: Data(#"{"tmdb_id":"1","media_type":"tv"}"#.utf8))
        XCTAssertNil(without.originCountries)
        let with = try decoder.decode(MediaEnrichment.self, from: Data(#"{"tmdb_id":"1","media_type":"tv","origin_countries":["au"]}"#.utf8))
        XCTAssertEqual(with.originCountries, ["AU"])
        let none = try decoder.decode(MediaEnrichment.self, from: Data(#"{"tmdb_id":"1","media_type":"tv","origin_countries":[]}"#.utf8))
        XCTAssertEqual(none.originCountries, [])
    }

    /// A kept row is read again for its origin only while asked, and the row read again keeps its OMDb fields.
    func testAKeptRowWithoutOriginIsReadAgainAndKeepsOMDb() {
        let work = [OMDBWorkItem(tmdbID: "1", imdbID: nil, mediaType: "movie", genres: []),
                    OMDBWorkItem(tmdbID: "2", imdbID: nil, mediaType: "movie", genres: []),
                    OMDBWorkItem(tmdbID: "3", imdbID: nil, mediaType: "movie", genres: [])]
        let kept = MediaEnrichment(
            tmdbID: "1", imdbID: "tt0000001", mediaType: "movie", keywords: ["cached"], networks: [],
            productionCompanies: [], tmdbGenres: [], imdbRating: 8.1, imdbVotes: 5000, rottenTomatoesScore: 90,
            metacriticScore: 70, awards: "Won 1 Oscar", fetchedAt: Date())
        let cached: [String: MediaEnrichment] = [
            "movie:1": kept,
            "movie:2": enrichment(type: "movie", origin: ["GB"]),
        ]
        XCTAssertEqual(EnrichmentService.needingOrigin(work: work, cached: cached).map(\.tmdbID), ["1"])

        let fresh = MediaEnrichment(
            tmdbID: "1", imdbID: nil, mediaType: "movie", keywords: [], networks: [], productionCompanies: [],
            tmdbGenres: [], imdbRating: nil, imdbVotes: nil, rottenTomatoesScore: nil, metacriticScore: nil, awards: nil,
            originCountries: ["GB"], fetchedAt: Date())
        let merged = fresh.keepingOMDb(from: kept)
        XCTAssertEqual(merged.originCountries, ["GB"])
        XCTAssertEqual(merged.imdbID, "tt0000001")
        XCTAssertEqual(merged.imdbRating, 8.1)
        XCTAssertEqual(merged.rottenTomatoesScore, 90)
        XCTAssertEqual(merged.awards, "Won 1 Oscar")
    }

    func testJellyfinAndEmbyAreAskedForProductionLocations() {
        XCTAssertTrue(JellyfinAPIService.scanFields.hasSuffix(",ProductionLocations"),
                      "appended at the end, as the web tuner does (docs/COUNTRY-RULE.md, section 4)")
        XCTAssertTrue(LibrarySnapshotStore.scanNeedsRefresh(backend: .jellyfin, savedVersion: 3))
        XCTAssertTrue(LibrarySnapshotStore.scanNeedsRefresh(backend: .emby, savedVersion: 3))
        XCTAssertFalse(LibrarySnapshotStore.scanNeedsRefresh(backend: .plex, savedVersion: 3))
    }

    /// Plex lists a title's production countries as `Country` tags; an episode is given its show's.
    func testPlexCountryTagsAreRead() throws {
        let raw = try JSONDecoder().decode(PlexRawItem.self, from: Data(#"""
        {"ratingKey":"1","title":"Fawlty Towers","Country":[{"tag":"United Kingdom"},{"tag":""}]}
        """#.utf8))
        XCTAssertEqual(PlexAPIService.countryNames(raw.Country), ["United Kingdom"])
        XCTAssertNil(PlexAPIService.countryNames(nil))
        XCTAssertNil(PlexAPIService.countryNames([]))
    }

    func testAnItemKeepsItsCountriesThroughTheSnapshot() throws {
        let original = item(type: "movie", server: ["United Kingdom", "France"])
        let decoded = try JSONDecoder().decode(PlexMediaItem.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded.countries, ["United Kingdom", "France"])
        XCTAssertEqual(original.withPartKey("p2").countries, ["United Kingdom", "France"])
    }
}

/// A country package switched on after the library's enrichment pass reads the rows with no origin countries again
/// (docs/COUNTRY-RULE.md, section 5): that pass reads them only while such a channel is already on, and THE TELLY is
/// off by default. The web tuner's `refetchOriginsForGuide` is the same (scripts/country-origin-refetch-smoke.mjs).
@MainActor
final class CountryOriginRefetchTests: XCTestCase {
    private var savedBundles: Any?

    override func setUp() {
        savedBundles = UserDefaults.standard.object(forKey: PreferenceSync.enabledBundlesKey)
    }

    override func tearDown() {
        if let savedBundles {
            UserDefaults.standard.set(savedBundles, forKey: PreferenceSync.enabledBundlesKey)
        } else {
            UserDefaults.standard.removeObject(forKey: PreferenceSync.enabledBundlesKey)
        }
    }

    func testSwitchingOnACountryPackageReadsMissingOriginsAgain() async {
        let suite = UserDefaults(suiteName: "CountryOriginRefetchTests.\(UUID().uuidString)")!
        let sync = PreferenceSync(cloud: InMemoryKeyValueStore(), defaults: suite,
                                  observeNotifications: false, keys: PreferenceSync.syncedKeys)
        let state = AppState(preferenceSync: sync)
        let film = PlexMediaItem(
            id: "peep", title: "Peep Show", artist: nil, episodeTitle: nil, seTag: nil,
            summary: "", year: 2003, originallyAvailableAt: nil, contentRating: nil,
            duration: 30, ratingKey: "peep", partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: ["Comedy"], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: "815", imdbID: nil, librarySource: .movie)
        state.allItems = [film]
        var plain = ChannelRules(); plain.titleContains = ["Peep"]
        var british = ChannelRules(); british.titleContains = ["Peep"]; british.countries = ["GB", "IE", "AU", "NZ"]
        state.channelConfigChannels = [
            Channel(id: 1, number: 1, name: "COMEDY", color: .blue, category: nil, rules: plain,
                    timeRestrictions: nil, minItems: 1, itemPool: []),
            Channel(id: 2, number: 2, name: "MORE COMEDY", color: .blue, category: nil, rules: plain,
                    timeRestrictions: nil, minItems: 1, itemPool: []),
            Channel(id: 426, number: 140, name: "BRITCOM", color: .blue, category: nil, rules: british,
                    timeRestrictions: nil, minItems: 1, itemPool: []),
        ]
        let base = ChannelBundle(id: "nostalgex", name: "NOSTALGEX", description: "", channelIDs: [1], activeMonths: nil, enabled: true)
        let more = ChannelBundle(id: "more", name: "MORE", description: "", channelIDs: [2], activeMonths: nil, enabled: false)
        let telly = ChannelBundle(id: "the-telly", name: "THE TELLY", description: "", channelIDs: [426], activeMonths: nil, enabled: false)
        state.bundles = [base, more, telly]
        state.enabledBundleIDs = ["nostalgex"]
        state.allChannels = []
        // The pass already ran with THE TELLY off: the shared row has no origin countries.
        state.enrichmentService.seedCache([MediaEnrichment(
            tmdbID: "815", imdbID: nil, mediaType: "movie", keywords: [], networks: [], productionCompanies: [],
            tmdbGenres: [], imdbRating: nil, imdbVotes: nil, rottenTomatoesScore: nil, metacriticScore: nil,
            awards: nil, fetchedAt: Date())])
        var asked: [[String]] = []
        state.originRefetchHook = { items in asked.append(items.map(\.id)) }

        state.toggleBundle(more)
        await state.enrichmentRefillTask?.value
        XCTAssertTrue(asked.isEmpty, "a package with no country channel reads nothing again")

        state.toggleBundle(telly)
        await state.enrichmentRefillTask?.value
        XCTAssertEqual(asked, [["peep"]], "switching THE TELLY on reads the library's rows with no origin again")
    }
}
