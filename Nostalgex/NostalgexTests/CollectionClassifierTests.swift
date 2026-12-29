import XCTest
@testable import Nostalgex

final class CollectionClassifierTests: XCTestCase {

    private func item(_ title: String) -> PlexMediaItem {
        PlexMediaItem(
            id: title, title: title, artist: nil, episodeTitle: nil, seTag: nil,
            summary: "", year: 2000, originallyAvailableAt: nil, contentRating: nil,
            duration: 90, ratingKey: title, partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: [], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: nil, imdbID: nil, librarySource: .movie
        )
    }

    // Generated list/overlay collections must land in Custom, never Franchises/Actors.
    func testGeneratedListCollectionsAreCustom() {
        let names = [
            "Anilist Popular", "IMDb Popular", "TMDb Popular", "Plex Popular",
            "MyAnimeList Favorited", "MyAnimeList Top Rated", "Anilist Top Rated",
            "Trakt Trending", "Letterboxd Top 250", "Recently Added"
        ]
        for name in names {
            XCTAssertEqual(CollectionClassifier.classify(title: name, items: []), .custom,
                           "\(name) should be Custom")
        }
    }

    // NOTABLE STARS is gone: actor and director collections are OTHER COLLECTIONS now.
    func testPersonNamesAreCustom() {
        XCTAssertEqual(CollectionClassifier.classify(title: "Tom Hanks", items: []), .custom)
        XCTAssertEqual(CollectionClassifier.classify(title: "Christopher Nolan", items: []), .custom)
    }

    // Known + repeating-name franchises still classify as Franchises (guard didn't over-catch).
    func testFranchisesStillDetected() {
        XCTAssertEqual(CollectionClassifier.classify(title: "James Bond Collection", items: []), .franchises)
        let topGun = [item("Top Gun"), item("Top Gun: Maverick"), item("Top Gun II")]
        XCTAssertEqual(CollectionClassifier.classify(title: "Top Gun Collection", items: topGun), .franchises)
    }

    // A franchise whose name reads like a person ("John Wick", "Hunger Games") and whose
    // films don't all repeat a word used to land in the old NOTABLE STARS category. Seen on
    // a real library, where the third John Wick film is titled just "Parabellum".
    func testFranchiseNamedLikeAPersonIsAFranchise() {
        let wick = [item("John Wick"), item("John Wick: Chapter 2"), item("Parabellum")]
        XCTAssertEqual(CollectionClassifier.classify(title: "John Wick", items: wick), .franchises)
        let hunger = [item("The Hunger Games"), item("Catching Fire"), item("The Hunger Games: Mockingjay - Part 1")]
        XCTAssertEqual(CollectionClassifier.classify(title: "Hunger Games", items: hunger), .franchises)
    }

    // A person's name rarely appears in their films' titles, and once is not enough, so a
    // person collection never reads as a franchise. It lands in OTHER COLLECTIONS.
    func testPersonCollectionsAreNotFranchises() {
        let hanks = [item("Big"), item("Cast Away"), item("Forrest Gump")]
        XCTAssertEqual(CollectionClassifier.classify(title: "Tom Hanks", items: hanks), .custom)
        let jackson = [item("Michael Jackson's This Is It"), item("Thriller"), item("Moonwalker")]
        XCTAssertEqual(CollectionClassifier.classify(title: "Michael Jackson Collection", items: jackson), .custom)
    }

    // MARK: - Enriched franchiseID truth (Phase 1)

    private func enrichment(franchiseID: Int?) -> MediaEnrichment {
        MediaEnrichment(
            tmdbID: UUID().uuidString, imdbID: nil, mediaType: "movie",
            keywords: [], networks: [], productionCompanies: [], tmdbGenres: [],
            imdbRating: nil, imdbVotes: nil, rottenTomatoesScore: nil, metacriticScore: nil,
            awards: nil, franchiseID: franchiseID, franchiseName: nil, fetchedAt: Date()
        )
    }

    // When 2+ items share a TMDB franchiseID, it is a franchise regardless of the name,
    // and regardless of what the string heuristics would have guessed. "Movie Night"
    // would otherwise be Custom.
    func testSharedFranchiseIDForcesFranchise() {
        // Distinct one-word titles so the string heuristics find no repeating name or
        // person name: without enrichment this is Custom, and the franchiseID is the
        // only thing that reveals it is a franchise.
        let films = [item("Alpha"), item("Bravo"), item("Charlie")]
        let fids: [String: Int] = ["Alpha": 777, "Bravo": 777, "Charlie": 777]
        let look: (PlexMediaItem) -> MediaEnrichment? = { [weak self] in self?.enrichment(franchiseID: fids[$0.id]) }
        XCTAssertEqual(CollectionClassifier.classify(title: "Movie Night", items: films, enrichmentFor: look), .franchises)
        // Without the enrichment lookup, the string heuristics run and it stays Custom.
        XCTAssertEqual(CollectionClassifier.classify(title: "Movie Night", items: films), .custom)
    }

    // A generated list ("IMDb Popular") stays Custom even if two of its films happen to
    // share a collection — the generated-list guard runs before the franchiseID signal.
    func testGeneratedListBeatsFranchiseID() {
        let films = [item("Batman Begins"), item("The Dark Knight")]
        let fids: [String: Int] = ["Batman Begins": 263, "The Dark Knight": 263]
        let look: (PlexMediaItem) -> MediaEnrichment? = { [weak self] in self?.enrichment(franchiseID: fids[$0.id]) }
        XCTAssertEqual(CollectionClassifier.classify(title: "IMDb Popular", items: films, enrichmentFor: look), .custom)
    }

    // A single enriched film is not a franchise (a collection of one is not a series).
    func testSingleFranchiseIDItemIsNotEnoughForFranchise() {
        let films = [item("Solo Outing"), item("Different Movie")]
        let fids: [String: Int] = ["Solo Outing": 500] // only one has a franchiseID
        let look: (PlexMediaItem) -> MediaEnrichment? = { [weak self] in self?.enrichment(franchiseID: fids[$0.id]) }
        // Falls through to heuristics -> no franchise signal -> Custom.
        XCTAssertEqual(CollectionClassifier.classify(title: "Random Set", items: films, enrichmentFor: look), .custom)
    }

    // MARK: - MY COLLECTIONS is everything that isn't a franchise (Chad, 2026-12-28)

    private func classify(_ title: String, _ films: [PlexMediaItem], _ fids: [String: Int]) -> CollectionCategory {
        CollectionClassifier.classify(title: title, items: films,
                                      enrichmentFor: { [weak self] in self?.enrichment(franchiseID: fids[$0.id]) })
    }

    /// Unrelated one-word films, no word shared, so only the rule under test can decide.
    private static let fillerTitles = ["Amber", "Basalt", "Cobalt", "Dune", "Ember", "Fjord", "Granite",
                                       "Harbor", "Indigo", "Juniper", "Kestrel", "Lagoon"]
    private func filler(_ count: Int) -> [PlexMediaItem] {
        Self.fillerTitles.prefix(count).map { item($0) }
    }

    // Two films of one series are a franchise only when they are most (60 percent) of the
    // collection. Whole numbers: count * 5 >= total * 3.
    func testTheShareIsTwoAndSixtyPercent() {
        XCTAssertFalse(CollectionClassifier.isMost(1, of: 1))
        XCTAssertTrue(CollectionClassifier.isMost(2, of: 2))
        XCTAssertTrue(CollectionClassifier.isMost(2, of: 3))
        XCTAssertFalse(CollectionClassifier.isMost(2, of: 4))
        XCTAssertTrue(CollectionClassifier.isMost(3, of: 5))
        XCTAssertFalse(CollectionClassifier.isMost(59, of: 100))
        XCTAssertTrue(CollectionClassifier.isMost(60, of: 100))
        XCTAssertFalse(CollectionClassifier.isMost(0, of: 0))
    }

    // A big mixed list ("4K", a decade, a studio) holding two films of one series is the
    // viewer's own set. It used to read as a franchise.
    func testMixedListsWithTwoFilmsOfASeriesAreMine() {
        let pair = [item("Starfall"), item("Starfall Returns")]
        let fids = ["Starfall": 70_001, "Starfall Returns": 70_001]
        XCTAssertEqual(classify("4K Picks", pair + filler(10), fids), .custom)
        XCTAssertEqual(classify("1990s", pair + filler(8), fids), .custom)
        XCTAssertEqual(classify("Harbor Lights Pictures", pair + filler(4), fids), .custom)
    }

    // The collection's own name in two titles of a big list is not enough either.
    func testTheNameInTwoTitlesOfABigListIsNotAFranchise() {
        let films = [item("Midnight Drive"), item("Midnight Drive Again")] + filler(6)
        XCTAssertEqual(CollectionClassifier.classify(title: "Midnight Drive", items: films), .custom)
        XCTAssertEqual(CollectionClassifier.classify(title: "Midnight Drive", items: Array(films.prefix(3))), .franchises)
    }

    // Real franchises stay: a 3-film one, one with an odd extra film, one with a spin-off
    // or two, and a small one where one film has no enrichment yet.
    func testRealFranchisesStayFranchises() {
        let three = [item("Alpha"), item("Bravo"), item("Charlie")]
        XCTAssertEqual(classify("Moon Harbor", three, ["Alpha": 80_002, "Bravo": 80_002, "Charlie": 80_002]), .franchises)
        let patrol = (1...4).map { item("Night Patrol \($0)") } + [item("Desert Run")]
        let patrolIDs = Dictionary(uniqueKeysWithValues: (1...4).map { ("Night Patrol \($0)", 80_001) })
        XCTAssertEqual(classify("Night Patrol Collection", patrol, patrolIDs), .franchises)
        let saga = (1...6).map { item("Wizard Year \($0)") } + [item("Beasts One"), item("Beasts Two")]
        var sagaIDs = Dictionary(uniqueKeysWithValues: (1...6).map { ("Wizard Year \($0)", 80_003) })
        sagaIDs["Beasts One"] = 80_004; sagaIDs["Beasts Two"] = 80_004
        XCTAssertEqual(classify("Wizard Years", saga, sagaIDs), .franchises)
        let small = [item("Delta"), item("Echo"), item("Foxtrot")]
        XCTAssertEqual(classify("Signal Corps", small, ["Delta": 80_005, "Echo": 80_005]), .franchises)
    }

    // A holiday list shares the holiday's word in most titles, which reads like a
    // franchise, but it is the viewer's own. Only names made of holiday and filler words.
    func testHolidayListsAreMine() {
        let films = [item("A Christmas Story"), item("Christmas Vacation"), item("The Christmas Chronicles"),
                     item("Elf"), item("Christmas With the Kranks"), item("Home Alone")]
        XCTAssertEqual(CollectionClassifier.classify(title: "Christmas", items: films), .custom)
        XCTAssertEqual(CollectionClassifier.classify(title: "Christmas Movies", items: films), .custom)
        XCTAssertEqual(CollectionClassifier.classify(title: "Holiday Classics 2024", items: films), .custom)
        XCTAssertTrue(CollectionClassifier.isHolidayList("halloween"))
        XCTAssertTrue(CollectionClassifier.isHolidayList("new year eve"))
        XCTAssertTrue(CollectionClassifier.isHolidayList("valentine day movies"))
        XCTAssertFalse(CollectionClassifier.isHolidayList("a christmas story"))
        XCTAssertFalse(CollectionClassifier.isHolidayList("the santa clause"))
        XCTAssertFalse(CollectionClassifier.isHolidayList("movies"))
    }

    // A franchise named for a holiday stays one when its enriched films say so, and a
    // franchise whose titles carry a holiday word is untouched by the holiday rule.
    func testFranchisesNamedForAHolidayStay() {
        let slasher = [item("Halloween"), item("Halloween II"), item("Halloween Kills")]
        let ids = ["Halloween": 91_361, "Halloween II": 91_361, "Halloween Kills": 91_361]
        XCTAssertEqual(classify("Halloween Collection", slasher, ids), .franchises)
        let clause = [item("The Santa Clause"), item("The Santa Clause 2"), item("The Santa Clause 3")]
        XCTAssertEqual(CollectionClassifier.classify(title: "The Santa Clause", items: clause), .franchises)
    }

    // A Marvel collection spans many small TMDB collections, so no one id is a majority;
    // the name keeps it a franchise.
    func testAMarvelCollectionIsAFranchise() {
        let films = [item("Iron Man"), item("Thor"), item("Captain America: The First Avenger"), item("Black Widow")]
        let ids = ["Iron Man": 131_292, "Thor": 131_296, "Captain America: The First Avenger": 131_295]
        XCTAssertEqual(classify("Marvel", films, ids), .franchises)
    }
}
