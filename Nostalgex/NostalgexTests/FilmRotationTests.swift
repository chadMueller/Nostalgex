import XCTest
@testable import Nostalgex

/// FILM ROTATION and the SAME-DAY RULE (I-158). scripts/film-rotation-golden.json pins the hash, the slices and the
/// orders bit for bit for every platform; the whole days are pinned by the film-rotation cases of
/// scripts/schedule-parity-golden.json (ScheduleParityTests).
final class FilmRotationTests: XCTestCase {

    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private var savedRotation = true
    private var savedSameDay = true

    override func setUp() {
        super.setUp()
        savedRotation = FilmScheduling.filmRotation
        savedSameDay = FilmScheduling.sameDayRule
        FilmScheduling.filmRotation = true
        FilmScheduling.sameDayRule = true
    }

    override func tearDown() {
        FilmScheduling.filmRotation = savedRotation
        FilmScheduling.sameDayRule = savedSameDay
        super.tearDown()
    }

    private func item(_ key: String, minutes: Int, type: MediaType = .movie) -> PlexMediaItem {
        PlexMediaItem(
            id: key, title: key, artist: nil, episodeTitle: nil, seTag: type == .episode ? "S01E01" : nil, summary: "",
            year: 1990, originallyAvailableAt: nil, contentRating: nil, duration: minutes,
            ratingKey: key, partKey: nil, container: "mp4", videoCodec: nil, audioCodec: nil,
            videoProfile: nil, bitrate: nil, genres: [], rating: 0, userRating: 0,
            type: type, thumb: nil, art: nil, viewCount: 0,
            addedAt: 0, studio: nil, tmdbID: nil, imdbID: nil, librarySource: type == .movie ? .movie : .tv,
            exactDurationSeconds: nil)
    }

    private func golden() throws -> [String: Any] {
        let url = Self.repoRoot.appendingPathComponent("scripts/film-rotation-golden.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private static func int(_ any: Any?) -> Int? { (any as? NSNumber)?.intValue }

    // MARK: - The golden file

    func testTheHashAndScrambleAreTheWebEnginesBitForBit() throws {
        let rows = try XCTUnwrap(try golden()["hash"] as? [[Any]])
        XCTAssertGreaterThanOrEqual(rows.count, 5)
        for row in rows {
            let text = try XCTUnwrap(row[0] as? String)
            XCTAssertEqual(FilmRotation.hash(text), Self.int(row[1]), "hash(\"\(text)\")")
            XCTAssertEqual(FilmRotation.scramble(text), Self.int(row[2]), "scramble(\"\(text)\")")
        }
    }

    func testTheSlicesAndOrdersAreTheWebEnginesBitForBit() throws {
        let pools = try XCTUnwrap(try golden()["pools"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(pools.count, 3)
        for p in pools {
            let name = p["name"] as? String ?? "?"
            let channelId = try XCTUnwrap(Self.int(p["channelId"]), name)
            let pool = try XCTUnwrap(p["items"] as? [[Any]], name).map {
                item(String(describing: $0[0]), minutes: Self.int($0[1]) ?? 0)
            }
            let expectedL = try XCTUnwrap(Self.int(p["L"]), name)
            let slices = FilmRotation.slices(pool: pool, channelId: channelId)
            if expectedL <= 1 {
                XCTAssertNil(slices, "\(name): one slice is left as it was")
            } else {
                XCTAssertEqual(slices?.count, expectedL, name)
                let want = try XCTUnwrap(p["slices"] as? [String: Any], name).mapValues { Self.int($0) ?? -1 }
                XCTAssertEqual(slices?.byID, want, "\(name): slices")
            }
            // The pool's own order stands in for the daily shuffle, so only the rotation shows.
            let orders = try XCTUnwrap(p["orders"] as? [String: [String]], name)
            for (day, want) in orders {
                let got = FilmRotation.rotate(pool, pool: pool, channelId: channelId, dayNumber: try XCTUnwrap(Int(day)))
                XCTAssertEqual(got.map(\.id), want, "\(name): day \(day)")
            }
        }
    }

    // MARK: - Where it applies

    func testAChannelWithAnEpisodeInItIsLeftAsItWas() {
        let pool = (0..<40).map { item("f\($0)", minutes: 120) } + [item("e1", minutes: 22, type: .episode)]
        XCTAssertNil(FilmRotation.slices(pool: pool, channelId: 9))
        XCTAssertEqual(FilmRotation.rotate(pool, pool: pool, channelId: 9, dayNumber: 20450).map(\.id), pool.map(\.id))
    }

    func testTheSwitchOffLeavesTheOrderAsItWas() {
        let pool = (0..<40).map { item("f\($0)", minutes: 120) }
        XCTAssertNotNil(FilmRotation.slices(pool: pool, channelId: 9), "40 two-hour films are three slices")
        FilmScheduling.filmRotation = false
        XCTAssertEqual(FilmRotation.rotate(pool, pool: pool, channelId: 9, dayNumber: 20450).map(\.id), pool.map(\.id))
    }

    func testEveryFilmIsDueOnceInEachRunOfLDays() throws {
        let pool = (0..<60).map { item("f\($0)", minutes: 90 + ($0 * 7) % 50) }
        let s = try XCTUnwrap(FilmRotation.slices(pool: pool, channelId: 12))
        for film in pool {
            let dueToday = (20450..<(20450 + s.count)).filter { day in
                let slice = s.byID[film.id]!
                return ((slice - day) % s.count + s.count) % s.count == 0
            }
            XCTAssertEqual(dueToday.count, 1, film.id)
        }
    }

    // MARK: - The switches and a stored day

    func testBothSwitchesOnAddNothingToADaysFingerprintAndEachOffAddsItsOwn() {
        XCTAssertEqual(FilmScheduling.fingerprintSuffix, "")
        FilmScheduling.sameDayRule = false
        XCTAssertEqual(FilmScheduling.fingerprintSuffix, "|sd=off")
        FilmScheduling.filmRotation = false
        XCTAssertEqual(FilmScheduling.fingerprintSuffix, "|rot=off|sd=off")
        let pool = [item("a", minutes: 90), item("b", minutes: 100)]
        let off = DailyManifestStore.uncachedPoolFingerprint(items: pool)
        FilmScheduling.filmRotation = true
        FilmScheduling.sameDayRule = true
        XCTAssertNotEqual(DailyManifestStore.uncachedPoolFingerprint(items: pool), off)
    }

    // MARK: - The same-day rule

    func testAFilmAnotherChannelHasOnTodayWaitsForOneThatIsFreeAllDay() {
        var occupancy = ScheduleOccupancy()
        // Channel 2 has film "a" on in the evening; channel 1 packs at noon.
        occupancy.add(channelID: 2, key: "a", start: 70_000, end: 76_000, gated: false)
        let queue = [item("a", minutes: 90), item("b", minutes: 90)]
        let noon = 43_200
        let pick: ((start: Int, end: Int)?) -> Int? = { range in
            DailyManifestScheduler.pickCandidate(queue, at: noon, playSeconds: { queue[$0].slotSeconds },
                                                 occupancy: occupancy, channelId: 1, avoidKey: nil, mustFit: true,
                                                 skippingGated: false, dayRange: range)
        }
        XCTAssertEqual(pick(nil), 0, "without the rule, a is free at noon")
        XCTAssertEqual(pick((0, 86_400)), 1, "with it, a is on elsewhere today, so b goes")
    }

    func testAnEpisodeNeverWaitsForTheSameDayRule() {
        var occupancy = ScheduleOccupancy()
        occupancy.add(channelID: 2, key: "e", start: 70_000, end: 71_320, gated: false)
        let queue = [item("e", minutes: 22, type: .episode), item("b", minutes: 90)]
        let got = DailyManifestScheduler.pickCandidate(queue, at: 43_200, playSeconds: { queue[$0].slotSeconds },
                                                       occupancy: occupancy, channelId: 1, avoidKey: nil, mustFit: true,
                                                       skippingGated: false, dayRange: (0, 86_400))
        XCTAssertEqual(got, 0)
    }

    /// An episode on elsewhere in this very slot overlaps more than a film that is only on elsewhere later today: a slot's
    /// seconds weigh 1,000,000 for every candidate (the parity golden's clocks-go-back case caught a port that weighed
    /// films only).
    func testAnEpisodeOnElsewhereInTheSlotLosesToAFilmOnlyOnElsewhereToday() {
        var occupancy = ScheduleOccupancy()
        occupancy.add(channelID: 2, key: "e", start: 43_300, end: 44_500, gated: false)
        occupancy.add(channelID: 3, key: "f", start: 70_000, end: 76_000, gated: false)
        let queue = [item("e", minutes: 22, type: .episode), item("f", minutes: 90)]
        let got = DailyManifestScheduler.pickCandidate(queue, at: 43_200, playSeconds: { queue[$0].slotSeconds },
                                                       occupancy: occupancy, channelId: 1, avoidKey: nil, mustFit: false,
                                                       skippingGated: false, dayRange: (0, 86_400))
        XCTAssertEqual(got, 1)
    }

    func testWhenEveryFilmIsOnElsewhereTodayTheLeastOnTheDayGoesUnlessItMustFit() {
        var occupancy = ScheduleOccupancy()
        occupancy.add(channelID: 2, key: "a", start: 70_000, end: 76_000, gated: false)
        occupancy.add(channelID: 3, key: "b", start: 60_000, end: 61_000, gated: false)
        let queue = [item("a", minutes: 90), item("b", minutes: 90)]
        let ask: (Bool) -> Int? = { mustFit in
            DailyManifestScheduler.pickCandidate(queue, at: 43_200, playSeconds: { queue[$0].slotSeconds },
                                                 occupancy: occupancy, channelId: 1, avoidKey: nil, mustFit: mustFit,
                                                 skippingGated: false, dayRange: (0, 86_400))
        }
        XCTAssertNil(ask(true), "nothing free all day: the primary pass hands over to the loop")
        XCTAssertEqual(ask(false), 1, "b is on elsewhere for less of the day")
    }
}
