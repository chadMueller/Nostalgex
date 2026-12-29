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

    private func item(_ key: String, minutes: Int, type: MediaType = .movie, title: String? = nil,
                      source: LibrarySource? = nil) -> PlexMediaItem {
        PlexMediaItem(
            id: key, title: title ?? key, artist: nil, episodeTitle: nil, seTag: type == .episode ? "S01E01" : nil, summary: "",
            year: 1990, originallyAvailableAt: nil, contentRating: nil, duration: minutes,
            ratingKey: key, partKey: nil, container: "mp4", videoCodec: nil, audioCodec: nil,
            videoProfile: nil, bitrate: nil, genres: [], rating: 0, userRating: 0,
            type: type, thumb: nil, art: nil, viewCount: 0,
            addedAt: 0, studio: nil, tmdbID: nil, imdbID: nil, librarySource: source ?? (type == .movie ? .movie : .tv),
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
            // [id, minutes] or [id, minutes, title]: a title is what puts the parts of a story in one slice. A file
            // written without titles takes them from the smoke's pools (`goldenPools`, built the same way).
            let titles = Dictionary(goldenPools().first { $0.name == name }?.pool.map { ($0.id, $0.title) } ?? [],
                                    uniquingKeysWith: { a, _ in a })
            let pool = try XCTUnwrap(p["items"] as? [[Any]], name).map { row -> PlexMediaItem in
                let id = String(describing: row[0])
                let title = row.count > 2 ? row[2] as? String : (titles[id] ?? "Film \(id)")
                return item(id, minutes: Self.int(row[1]) ?? 0, title: title)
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

    /// The four pools of scripts/nostalgex-film-rotation-smoke.mjs (`pools()`), built the same way.
    private func goldenPools() -> [(name: String, channelId: Int, pool: [PlexMediaItem])] {
        let film: (String, Int, String?) -> PlexMediaItem = { id, minutes, title in
            self.item(id, minutes: minutes, title: title ?? "Film \(id)")
        }
        let a = (0..<36).map { film(String(5001 + $0), 95 + ($0 * 29) % 56, nil) }
        let b = (0..<12).map { film("x\($0)", 120, nil) }
        let c = (0..<60).map { film("g-\($0 * 7919 % 1000)", 60 + ($0 % 5) * 31, nil) }
        var d = (0..<40).map { film("m\($0)", 90 + ($0 % 6) * 12, nil) }
        let sagas = [("The Long Way", 4), ("Caf\u{e9} \u{dc}ber", 3), ("Dune Runner", 2), ("Night Shift", 4)]
        for (s, saga) in sagas.enumerated() {
            for p in 1...saga.1 {
                d.insert(film("saga\(s)-\(p)", 100 + p * 7, "\(saga.0): Part \(p)"), at: 3 + s * 9 + p)
            }
        }
        return [("thirty-six films, three slices", 40, a), ("twelve equal films, one slice", 41, b),
                ("sixty films, ids out of order", 9, c), ("forty films and four stories in parts", 44, d)]
    }

    /// Writes this app's answers for scripts/film-rotation-golden.json (raw; scripts/film-rotation-fold.mjs lays it out)
    /// when NX_ROTATION_GOLDEN_OUT names a file. Skipped otherwise.
    func testWriteTheFilmRotationVectorsForAFile() throws {
        guard let out = ProcessInfo.processInfo.environment["NX_ROTATION_GOLDEN_OUT"], !out.isEmpty else {
            throw XCTSkip("set TEST_RUNNER_NX_ROTATION_GOLDEN_OUT to write the vectors")
        }
        let texts = ["", "40|5001", "7|abc-123", "62|1", "62|2", "62|3", "201|9f1c2e5a7b3d4c6e8f0a1b2c3d4e5f60", "1|a:100",
                     "44|#the long way part", "44|#caf\u{e9} \u{fc}ber"]
        let hashRows: [[Any]] = texts.map { [$0, FilmRotation.hash($0), FilmRotation.scramble($0)] }
        let pools: [[String: Any]] = goldenPools().map { p in
            let s = FilmRotation.slices(pool: p.pool, channelId: p.channelId)
            var orders: [String: [String]] = [:]
            for day in [20450, 20451, 20452, 20453] {
                orders[String(day)] = FilmRotation.rotate(p.pool, pool: p.pool, channelId: p.channelId, dayNumber: day).map(\.id)
            }
            return [
                "name": p.name, "channelId": p.channelId,
                "items": p.pool.map { [$0.id, $0.duration, $0.title] as [Any] },
                "L": s?.count ?? 1,
                "slices": s.map { s in s.order.map { [$0, s.byID[$0]!] as [Any] } } ?? NSNull(),
                "orders": orders,
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: ["hash": hashRows, "pools": pools], options: [.sortedKeys])
        try data.write(to: URL(fileURLWithPath: out))
    }

    func testAChannelWithAnEpisodeInItIsLeftAsItWas() {
        let pool = (0..<40).map { item("f\($0)", minutes: 120) } + [item("e1", minutes: 22, type: .episode)]
        XCTAssertNil(FilmRotation.slices(pool: pool, channelId: 9))
        XCTAssertEqual(FilmRotation.rotate(pool, pool: pool, channelId: 9, dayNumber: 20450).map(\.id), pool.map(\.id))
    }

    func testAnItemWithNoDurationDoesNotCountAndMusicVideosRotate() {
        let films = (0..<40).map { item("f\($0)", minutes: 120) }
        XCTAssertNotNil(FilmRotation.slices(pool: films + [item("e0", minutes: 0, type: .episode)], channelId: 9),
                        "an episode with no duration does not stop the rotation")
        let clips = (0..<400).map { item("v\($0)", minutes: 4, source: .musicVideo) }
        XCTAssertNil(FilmRotation.slices(pool: clips, channelId: 73), "1600 minutes of clips: one slice, left as it was")
        let moreClips = (0..<2200).map { item("v\($0)", minutes: 4, source: .musicVideo) }
        XCTAssertEqual(FilmRotation.slices(pool: moreClips, channelId: 73)?.count, 6, "8800 minutes of clips: six slices")
    }

    func testAllThePartsOfAStoryShareOneSlice() throws {
        let pools = goldenPools()
        let s = try XCTUnwrap(FilmRotation.slices(pool: pools[3].pool, channelId: pools[3].channelId))
        for (story, parts) in [(0, 4), (1, 3), (2, 2), (3, 4)] {
            let slices = Set((1...parts).map { s.byID["saga\(story)-\($0)"] })
            XCTAssertEqual(slices.count, 1, "saga \(story)")
        }
    }

    /// The story text is hashed, so it is the web engine's to the code unit: JavaScript's white space, its full
    /// lower-casing with the final sigma, its trim(), characters outside the BMP. Answers from the web engine's
    /// `sequelMark` (node, 750fdad9).
    func testTheStoryTextIsTheWebEnginesToTheCodeUnit() {
        let cases: [(String, String?, Int?)] = [
            ("\u{39f}\u{394}\u{3a5}\u{3a3}\u{3a3}\u{395}\u{3a5}\u{3a3} Part 2", "\u{3bf}\u{3b4}\u{3c5}\u{3c3}\u{3c3}\u{3b5}\u{3c5}\u{3c2}", 2),
            ("The\u{a0}Long Way\u{a0}Part\u{a0}3", "the\u{a0}long way", 3),
            ("\u{feff}Night Shift pt.4\u{feff}", "night shift", 4),
            ("\u{85}Odd Part 1", "\u{85}odd", 1),
            ("\u{10400}\u{10401} Saga: PART 12", "\u{10428}\u{10429} saga", 12),
            ("Line\u{a}Break Part 2", nil, nil),
            ("Ends Part 2\u{a}", "ends", 2),
            ("A\u{b}B Part 2", "a\u{b}b", 2),
            ("\u{3a3} Part 1", "\u{3c3}", 1),
            ("\u{391}\u{3a3}-Part 1", "\u{3b1}\u{3c2}", 1),
            ("Odd\u{85}Part 1", nil, nil),
        ]
        for (title, base, ordinal) in cases {
            let mark = SchedulePoolOrdering.sequelMark(item("t", minutes: 90, title: title))
            XCTAssertEqual(mark?.base, base, title.debugDescription)
            XCTAssertEqual(mark?.ordinal, ordinal, title.debugDescription)
        }
    }

    /// A lone "Part 2" (no Part 1 in the pool) is still keyed by its story, not its id.
    func testALoneMarkedFilmIsKeyedByItsStory() throws {
        let films = (0..<40).map { item("f\($0)", minutes: 120) }
        let one = try XCTUnwrap(FilmRotation.slices(pool: films + [item("p1", minutes: 120, title: "Lone Story Part 2")],
                                                    channelId: 44))
        let two = try XCTUnwrap(FilmRotation.slices(pool: films + [item("zz9", minutes: 120, title: "Lone Story Part 2")],
                                                    channelId: 44))
        XCTAssertEqual(one.order.firstIndex(of: "p1"), two.order.firstIndex(of: "zz9"))
        XCTAssertEqual(one.byID["p1"], two.byID["zz9"])
    }

    // MARK: - The day number

    func testTheRotationDayIsGregorianWhateverCalendarTheDeviceUses() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = zone
        let noon = try XCTUnwrap(gregorian.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 12)))
        let want = DailyManifestStore.rotationDayNumber(for: noon, calendar: gregorian)
        for id in [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura] {
            var other = Calendar(identifier: id)
            other.timeZone = zone
            XCTAssertEqual(DailyManifestStore.rotationDayNumber(for: noon, calendar: other), want, "\(id)")
        }
        XCTAssertEqual(want, 20_905)
    }

    /// London's clocks go forward on 2027-03-28: the floored UTC instant of local midnight gives the 28th and 29th one
    /// number, the calendar date gives every date its own.
    func testEveryLondonDateAcrossTheClockChangeHasItsOwnRotationDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let midnight: (Int) -> Date = { d in calendar.date(from: DateComponents(year: 2027, month: 3, day: d))! }
        let nums = (26...30).map { DailyManifestStore.rotationDayNumber(for: midnight($0), calendar: calendar) }
        XCTAssertEqual(nums, Array(nums[0]..<(nums[0] + 5)), "\(nums)")
        XCTAssertEqual(nums[0], 20_903, "2027-03-26 is day 20903 since 1970")
        let noon: (Int) -> Date = { d in calendar.date(from: DateComponents(year: 2027, month: 3, day: d, hour: 12))! }
        XCTAssertEqual(DailyManifestStore.localDayNumber(for: noon(28), calendar: calendar),
                       DailyManifestStore.localDayNumber(for: noon(29), calendar: calendar),
                       "the shuffle's day number, which stays as it was, gives the two dates one number")
        XCTAssertEqual(DailyManifestStore.daysFromCivil(year: 1969, month: 12, day: 31), -1)
        XCTAssertEqual(DailyManifestStore.daysFromCivil(year: 2000, month: 3, day: 1), 11_017)
    }

    /// Across the change, the first film of each London day comes from the slice that date is due.
    func testLondonOpensEachDayWithTheSliceItIsDue() throws {
        let fp = "rotation-london"
        DailyManifestStore.clearAll(credentialFingerprint: fp)
        DailyManifestScheduler.invalidateMemo()
        defer {
            DailyManifestStore.clearAll(credentialFingerprint: fp)
            DailyManifestScheduler.invalidateMemo()
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let p = goldenPools()[0]
        let channel = Channel(id: p.channelId, number: p.channelId, name: "CH", color: .blue, category: nil, rules: nil,
                              timeRestrictions: nil, minItems: 1, itemPool: p.pool, enabled: true)
        let s = try XCTUnwrap(FilmRotation.slices(pool: p.pool, channelId: p.channelId))
        for d in 26...31 {
            let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: d, hour: 12)))
            let day = DailyManifestStore.rotationDayNumber(for: noon, calendar: calendar)
            let blocks = DailyManifestScheduler.blocks(for: channel, at: noon, credentialFingerprint: fp, calendar: calendar)
            let first = try XCTUnwrap(blocks.first?.item.id)
            XCTAssertEqual(FilmRotation.due(slice: try XCTUnwrap(s.byID[first]), day: day, count: s.count), 0, "2027-03-\(d)")
        }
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

    /// The day a viewer updates: today was stored by a build before I-158 (schema 4, the same fingerprint, since both
    /// switches on add nothing to it). Schema 6 does not read it, so today is packed again from what aired yesterday,
    /// and what is on air now changes under a viewer who looked at the guide before the update. Pins that behaviour so
    /// a change to it (keeping today's stored day) is a decision, not an accident.
    func testADayStoredBeforeTheRulesIsPackedAgainOnTheDayOfTheUpdate() throws {
        let fp = "rotation-update-day"
        DailyManifestStore.clearAll(credentialFingerprint: fp)
        DailyManifestScheduler.invalidateMemo()
        defer {
            DailyManifestStore.clearAll(credentialFingerprint: fp)
            DailyManifestScheduler.invalidateMemo()
        }
        let films = (0..<60).map { item("u\($0)", minutes: 90 + ($0 * 13) % 60) }
        let channel = Channel(id: 40, number: 40, name: "CH 40", color: .blue, category: nil, rules: nil,
                              timeRestrictions: nil, minItems: 1, itemPool: films, enabled: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let noon = Date(timeIntervalSince1970: 1_796_662_800)  // 2026-12-07 12:00 in New York
        func onAir(_ blocks: [ManifestBlock]) -> String? {
            blocks.first { $0.startTime <= noon && $0.endTime > noon }?.item.id
        }

        // What a build before the rules aired today, stored as it stored it.
        FilmScheduling.filmRotation = false
        FilmScheduling.sameDayRule = false
        let before = DailyManifestScheduler.blocks(for: channel, at: noon, credentialFingerprint: fp, calendar: calendar)
        FilmScheduling.filmRotation = true
        FilmScheduling.sameDayRule = true
        let dayKey = DailyManifestStore.localDayKey(for: noon, calendar: calendar)
        DailyManifestStore.save(DailyManifestFile(
            schemaVersion: 4, channelId: 40, dayKey: dayKey, credentialFingerprint: fp,
            poolFingerprint: DailyManifestStore.poolFingerprint(items: films),
            blocks: before.map { StoredManifestBlock(ratingKey: $0.item.id, startUnix: Int($0.startTime.timeIntervalSince1970),
                                                     endUnix: Int($0.endTime.timeIntervalSince1970)) }))
        DailyManifestScheduler.invalidateMemo()

        let after = DailyManifestScheduler.blocks(for: channel, at: noon, credentialFingerprint: fp, calendar: calendar)
        XCTAssertNotEqual(after.map(\.item.id), before.map(\.item.id), "today is packed again under the rules")
        print("[rotation-update-day] on air at noon: before \(onAir(before) ?? "-"), after \(onAir(after) ?? "-")")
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

    /// On a rotating channel the window does not reach past tomorrow's slice (the first waiting excepted), and when
    /// nothing in it is free the least overlap airs rather than handing the day to the filler loop.
    func testARotatingChannelsWindowStopsAtTomorrowsSliceAndNeverHandsOver() {
        var occupancy = ScheduleOccupancy()
        occupancy.add(channelID: 2, key: "a", start: 70_000, end: 76_000, gated: false)
        occupancy.add(channelID: 3, key: "b", start: 60_000, end: 61_000, gated: false)
        // a due today, b due tomorrow, c due in two days and free all day.
        let queue = [item("a", minutes: 90), item("b", minutes: 90), item("c", minutes: 90)]
        let due = ["a": 0, "b": 1, "c": 2]
        let ask: (Bool, ((PlexMediaItem) -> Int)?) -> Int? = { mustFit, dueOf in
            DailyManifestScheduler.pickCandidate(queue, at: 43_200, playSeconds: { queue[$0].slotSeconds },
                                                 occupancy: occupancy, channelId: 1, avoidKey: nil, mustFit: mustFit,
                                                 skippingGated: false, dayRange: (0, 86_400), dueOf: dueOf)
        }
        XCTAssertEqual(ask(true, nil), 2, "without the rotation, c is free and goes")
        XCTAssertEqual(ask(true, { due[$0.id]! }), 1, "c is past tomorrow's slice: b, on elsewhere least, goes")
        let first = [item("c", minutes: 90), item("a", minutes: 90)]
        XCTAssertEqual(DailyManifestScheduler.pickCandidate(first, at: 43_200, playSeconds: { first[$0].slotSeconds },
                                                            occupancy: occupancy, channelId: 1, avoidKey: nil, mustFit: true,
                                                            skippingGated: false, dayRange: (0, 86_400),
                                                            dueOf: { due[$0.id]! }), 0, "the first waiting is never skipped")
    }
}
