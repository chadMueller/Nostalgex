import XCTest
@testable import Nostalgex

/// I-162 (#393): a show whose episodes fail to load during a scan is not a show with no episodes. Through the real scan
/// code of Plex (its one-request-per-show path), Jellyfin and Emby against a loopback server, and through the app:
///
/// - a failed show is asked once more after the others and goes back in its place;
/// - one that fails again is a gap: the scan says so (`scanGaps`), a refresh keeps its saved episodes, the header says
///   what the guide has nothing of, and the read is read again at most once an hour;
/// - after 3 failed reads and a day it is no longer kept, counted as missing, and the read counts as whole.
@MainActor
final class ScanGapTests: XCTestCase {
    nonisolated private static let showCount = 12
    nonisolated private static let episodesPerShow = 4
    nonisolated private static let serverID = "gap-srv"
    private var scope: HarnessScope!

    override func setUp() async throws {
        try await super.setUp()
        scope = HarnessScope.begin("scan-gaps")
        LibraryScanProgressStore.clearAll()
        LibrarySnapshotStore.clear()
        LibraryChoiceMark.save(nil)
        ShowSecondPass.pause = .zero
    }

    override func tearDown() async throws {
        ShowSecondPass.pause = .seconds(2)
        LibraryScanProgressStore.waitForPendingWrites()
        LibrarySnapshotStore.waitForPendingSaves()
        LibraryScanProgressStore.clearAll()
        LibrarySnapshotStore.clear()
        LibraryChoiceMark.save(nil)
        scope.end()
        try await super.tearDown()
    }

    // MARK: The fake server

    /// What the server does, changed by the test between reads.
    private final class Mode: @unchecked Sendable {
        private let lock = NSLock()
        /// Show index -> how many more of its episode requests fail (Int.max: always).
        private var failing: [Int: Int] = [:]
        private var removed: Set<Int> = []
        private var short: Set<Int> = []
        private var asked: [Int: Int] = [:]
        private var episodeDelayMs = 0
        /// Show index -> when its episode requests were answered, in order.
        private(set) var answeredOrder: [Int] = []

        func set(failing: [Int: Int] = [:], removed: Set<Int> = [], episodeDelayMs: Int = 0, short: Set<Int> = []) {
            lock.lock(); self.failing = failing; self.removed = removed; self.episodeDelayMs = episodeDelayMs; self.short = short
            lock.unlock()
        }
        /// A show whose episode list says 4 and sends 2, then an empty page.
        func isShort(_ i: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return short.contains(i) }
        func isRemoved(_ i: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return removed.contains(i) }
        var delayMs: Int { lock.lock(); defer { lock.unlock() }; return episodeDelayMs }
        /// Counts the request; true when it is to fail.
        func episodesFail(_ i: Int) -> Bool {
            lock.lock(); defer { lock.unlock() }
            asked[i, default: 0] += 1
            answeredOrder.append(i)
            guard let left = failing[i], left > 0 else { return false }
            if left != Int.max { failing[i] = left - 1 }
            return true
        }
        func askedCount(_ i: Int) -> Int { lock.lock(); defer { lock.unlock() }; return asked[i] ?? 0 }
        var totalAsked: Int { lock.lock(); defer { lock.unlock() }; return asked.values.reduce(0, +) }
        func resetCounts() { lock.lock(); asked = [:]; answeredOrder = []; lock.unlock() }
    }

    private enum Backend: String, CaseIterable { case plex, jellyfin, emby }

    nonisolated private static func showKey(_ i: Int) -> String { "show\(i)" }

    nonisolated private static func plexRoute(_ path: String, _ q: [String: String], mode: Mode,
                                  shortSweep: Bool = false) -> LoopbackReply? {
        let shows = (0 ..< showCount).filter { !mode.isRemoved($0) }
        func episodes(_ i: Int) -> [[String: Any]] {
            (0 ..< episodesPerShow).map { e in
                ["ratingKey": "\(showKey(i))e\(e)", "title": "Episode \(e + 1)", "type": "episode",
                 "grandparentRatingKey": showKey(i), "grandparentTitle": "Show \(i)",
                 "parentIndex": 1, "index": e + 1, "duration": 22 * 60_000,
                 "Media": [["container": "mp4", "videoCodec": "h264", "audioCodec": "aac", "Part": [["key": "/p/\(i)/\(e).mp4"]]]]]
            }
        }
        if path == "/library/sections" {
            return LoopbackReply(delayMs: 0, body: ["MediaContainer": ["Directory": [
                ["key": "1", "title": "TV", "type": "show"], ["key": "2", "title": "Movies", "type": "movie"]]]])
        }
        if path == "/library/sections/2/all" {
            let movies: [[String: Any]] = (0 ..< 150).map { StopWaitingHarnessTests.movie("2", $0) }
            return LoopbackReply(delayMs: 0, body: ["MediaContainer": ["totalSize": movies.count, "Metadata": movies]])
        }
        if path == "/library/sections/1/all" {
            if q["type"] == "4" {
                guard shortSweep else {
                    // A server that does not honour type=4: the app reads one show at a time.
                    return LoopbackReply(delayMs: 0, body: ["MediaContainer": ["totalSize": 0, "Metadata": [Any]()]])
                }
                // The sweep says 48 and stops after the first 20: a page list that ends short, no failed request.
                let all = shows.flatMap { episodes($0) }
                let start = Int(q["X-Plex-Container-Start"] ?? "0") ?? 0
                let page = start == 0 ? Array(all.prefix(20)) : []
                return LoopbackReply(delayMs: 0, body: ["MediaContainer": ["totalSize": all.count, "Metadata": page]])
            }
            let rows: [[String: Any]] = shows.map {
                ["ratingKey": showKey($0), "title": "Show \($0)", "type": "show", "year": 1990 + $0,
                 "Genre": [["tag": "Comedy"]]]
            }
            return LoopbackReply(delayMs: 0, body: ["MediaContainer": ["totalSize": rows.count, "Metadata": rows]])
        }
        if path.hasPrefix("/library/metadata/show"), path.hasSuffix("/allLeaves") {
            let key = path.dropFirst("/library/metadata/".count).dropLast("/allLeaves".count)
            guard let i = Int(key.dropFirst(4)) else { return nil }
            if mode.episodesFail(i) { return nil }
            return LoopbackReply(delayMs: mode.delayMs, body: ["MediaContainer": ["Metadata": episodes(i)]])
        }
        return nil
    }

    nonisolated private static func mediaBrowserRoute(_ path: String, _ q: [String: String], mode: Mode) -> LoopbackReply? {
        if path.hasSuffix("/UserViews") || path.hasSuffix("/Views") {
            return LoopbackReply(delayMs: 0, body: ["Items": [["Id": "tv", "Name": "TV", "CollectionType": "tvshows"]],
                                                    "TotalRecordCount": 1])
        }
        guard path.hasSuffix("/Items") else { return nil }
        let parent = q["ParentId"] ?? ""
        if parent == "tv", q["IncludeItemTypes"] == "Series" {
            let all: [[String: Any]] = (0 ..< showCount).filter { !mode.isRemoved($0) }
                .map { ["Id": showKey($0), "Name": "Show \($0)", "Type": "Series"] }
            return LoopbackReply(delayMs: 0, body: ["Items": all, "TotalRecordCount": all.count])
        }
        if parent.hasPrefix("show"), let i = Int(parent.dropFirst(4)), q["IncludeItemTypes"] == "Episode" {
            let start = Int(q["StartIndex"] ?? "0") ?? 0
            // Counted once per read of the show (its first page).
            if start == 0, mode.episodesFail(i) { return nil }
            let eps: [[String: Any]] = (0 ..< episodesPerShow).map { e in
                ["Id": "\(showKey(i))e\(e)", "Name": "Episode \(e + 1)", "SeriesName": "Show \(i)", "Type": "Episode",
                 "ParentIndexNumber": 1, "IndexNumber": e + 1, "RunTimeTicks": Int64(22 * 60) * 10_000_000]
            }
            if mode.isShort(i) {
                // Says 4, sends 2, then an empty page: a list that ends short without failing.
                let page = start == 0 ? Array(eps.prefix(2)) : []
                return LoopbackReply(delayMs: mode.delayMs, body: ["Items": page, "TotalRecordCount": eps.count])
            }
            return LoopbackReply(delayMs: mode.delayMs, body: ["Items": eps, "TotalRecordCount": eps.count])
        }
        return nil
    }

    private func server(_ backend: Backend, mode: Mode) throws -> LoopbackJSONServer {
        try LoopbackJSONServer { path, q in
            backend == .plex ? Self.plexRoute(path, q, mode: mode) : Self.mediaBrowserRoute(path, q, mode: mode)
        }
    }

    private func service(_ backend: Backend, _ server: LoopbackJSONServer) -> any MediaBackend {
        switch backend {
        case .plex: return PlexAPIService(serverURL: server.url, token: "t", serverID: Self.serverID)
        case .jellyfin: return JellyfinAPIService(serverURL: server.url, accessToken: "t", userId: "u", serverID: Self.serverID)
        case .emby: return EmbyAPIService(serverURL: server.url, accessToken: "t", userId: "u", serverID: Self.serverID)
        }
    }

    private func episodeShows(_ items: [PlexMediaItem]) -> [String] {
        var seen: [String] = []
        for i in items where i.type == .episode { if let k = i.showKey, seen.last != k { seen.append(k) } }
        return seen
    }

    // MARK: Through each backend's scan

    /// Was the probe: one show's request fails once. It is asked again after the others and its episodes go back in its
    /// place, so the library comes out exactly as a read with no failure.
    func testAShowThatFailsOnceIsAskedAgainAndGoesBackInItsPlace() async throws {
        for backend in Backend.allCases {
            let mode = Mode()
            let s = try server(backend, mode: mode)
            try await s.start()
            defer { s.stop() }
            let control = try await service(backend, s).loadLibrary(excludedSectionKeys: [], progress: nil)

            mode.set(failing: [7: 1])
            mode.resetCounts()
            let api = service(backend, s)
            let items = try await api.loadLibrary(excludedSectionKeys: [], progress: nil)
            XCTAssertEqual(items.map(\.id), control.map(\.id), "\(backend): the same library, in the same order")
            XCTAssertEqual(mode.askedCount(7), 2, "\(backend): asked once more")
            XCTAssertEqual(mode.askedCount(6), 1, "\(backend): the others once")
            XCTAssertTrue(api.scanGaps.isEmpty, "\(backend): no gap")
        }
    }

    /// A show that fails both times is a gap, named by server id and show key; the rest of the library is read.
    func testAShowThatFailsTwiceIsAGap() async throws {
        for backend in Backend.allCases {
            let mode = Mode()
            mode.set(failing: [7: Int.max])
            let s = try server(backend, mode: mode)
            try await s.start()
            defer { s.stop() }
            let api = service(backend, s)
            let items = try await api.loadLibrary(excludedSectionKeys: [], progress: nil)
            XCTAssertEqual(episodeShows(items).count, Self.showCount - 1, "\(backend)")
            XCTAssertFalse(episodeShows(items).contains(Self.showKey(7)), "\(backend)")
            XCTAssertEqual(mode.askedCount(7), 2, "\(backend): the first try and the second, no more")
            XCTAssertEqual(api.scanGaps.shows, [.init(serverID: Self.serverID, showKey: Self.showKey(7), title: "Show 7")],
                           "\(backend)")
            XCTAssertTrue(api.scanGaps.libraries.isEmpty, "\(backend)")
        }
    }

    /// The second pass stops after four failures in a row: the server is still down, so the rest are not asked again.
    func testTheSecondPassStopsAfterFourFailuresInARow() async throws {
        for backend in Backend.allCases {
            let mode = Mode()
            let down = Dictionary(uniqueKeysWithValues: (2 ..< 12).map { ($0, Int.max) })
            mode.set(failing: down)
            let s = try server(backend, mode: mode)
            try await s.start()
            defer { s.stop() }
            let api = service(backend, s)
            _ = try await api.loadLibrary(excludedSectionKeys: [], progress: nil)
            let secondTries = (2 ..< 12).map { mode.askedCount($0) - 1 }.reduce(0, +)
            XCTAssertEqual(secondTries, 4, "\(backend): four asked again, then it stopped")
            XCTAssertEqual(api.scanGaps.shows.count, 10, "\(backend): every show that did not load is a gap")
        }
    }

    /// The Plex bulk sweep (the normal path) never loses a show on its own when a page fails: the library fails, and is a
    /// library gap. A sweep that stops short of the server's total without failing is a library gap too.
    func testPlexBulkSweepShortOrFailedIsALibraryGap() async throws {
        let mode = Mode()
        let s = try LoopbackJSONServer { path, q in Self.plexRoute(path, q, mode: mode, shortSweep: true) }
        try await s.start()
        defer { s.stop() }
        let api = PlexAPIService(serverURL: s.url, token: "t", serverID: Self.serverID)
        let items = try await api.loadLibrary(excludedSectionKeys: [], progress: nil)
        XCTAssertEqual(items.filter { $0.type == .episode }.count, 20, "the 20 that came are used")
        XCTAssertEqual(api.scanGaps.libraries.map(\.key), ["1"], "the TV library came back short: a gap")
        XCTAssertTrue(api.scanGaps.shows.isEmpty)
    }

    // MARK: Keeping what the guide had

    private func episode(_ show: Int, _ e: Int, server: String = ScanGapTests.serverID) -> PlexMediaItem {
        var item = PlexMediaItem(
            id: "\(server):\(Self.showKey(show))e\(e)", title: "Show \(show)", artist: nil, episodeTitle: nil, seTag: "S01E0\(e + 1)",
            summary: "", year: 1990, originallyAvailableAt: nil, contentRating: nil, duration: 22,
            ratingKey: "\(Self.showKey(show))e\(e)", partKey: nil, container: "mp4", videoCodec: nil, audioCodec: nil,
            videoProfile: nil, bitrate: nil, genres: [], rating: 0, userRating: 0, type: .episode, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: nil, imdbID: nil, librarySource: .tv, serverID: server,
            exactDurationSeconds: nil)
        item.showKey = Self.showKey(show)
        return item
    }

    private func library(_ shows: [Int], server: String = ScanGapTests.serverID) -> [PlexMediaItem] {
        shows.flatMap { s in (0 ..< 3).map { episode(s, $0, server: server) } }
    }

    func testARefreshThatLosesAShowKeepsItsEpisodesInPlace() {
        let saved = library(Array(0 ..< 6))
        let read = library([0, 1, 2, 4, 5])
        let gap = ScanGaps(shows: [.init(serverID: Self.serverID, showKey: Self.showKey(3), title: "Show 3")])
        let merged = ScanCarry.merge(saved: saved, read: read, gaps: gap)
        XCTAssertEqual(merged.items.map(\.id), saved.map(\.id), "kept, where it was")
        XCTAssertTrue(merged.missing.isEmpty, "a show whose saved episodes were kept is not missing")
    }

    func testAShowDeletedFromTheServerGoesAndOnlyTheFailedOneIsKept() {
        let saved = library(Array(0 ..< 6))
        // Show 1 is gone from the server's list (so not asked for, not a gap); show 3 failed.
        let read = library([0, 2, 4, 5])
        let gap = ScanGaps(shows: [.init(serverID: Self.serverID, showKey: Self.showKey(3), title: "Show 3")])
        let merged = ScanCarry.merge(saved: saved, read: read, gaps: gap)
        XCTAssertEqual(episodeShows(merged.items), [0, 2, 3, 4, 5].map(Self.showKey))
        // A show that failed and was never saved (a first load) is missing.
        let fresh = ScanCarry.merge(saved: [], read: read, gaps: gap)
        XCTAssertEqual(fresh.missing.missing, ScanMissing(shows: 1))
    }

    /// Keyed by the server's id, not its address: the same show key on another server is not kept.
    func testTheKeepIsByServerIdAndShowKey() {
        let saved = library([3], server: "other-srv") + library([0, 1])
        let read = library([0, 1])
        let gap = ScanGaps(shows: [.init(serverID: Self.serverID, showKey: Self.showKey(3), title: "Show 3")])
        let merged = ScanCarry.merge(saved: saved, read: read, gaps: gap)
        XCTAssertEqual(merged.items.map(\.id), read.map(\.id))
        XCTAssertEqual(merged.missing.missing, ScanMissing(shows: 1))
    }

    // MARK: How long a gap is kept

    func testTheLedgerKeepsAGapForThreeReadsAndADay() {
        let show = ScanGaps.Show(serverID: Self.serverID, showKey: "s", title: "S")
        let gaps = ScanGaps(shows: [show])
        let t0 = 1_800_000_000
        var ledger = ScanGapLedger()
        // Three reads within minutes: kept.
        for k in 0 ..< 3 {
            let c = ledger.counting(gaps, now: t0 + k * 600)
            XCTAssertEqual(c.carried.shows, [show], "read \(k + 1)")
            ledger = c.ledger
        }
        // A day on, the fourth: no longer kept.
        let late = ledger.counting(gaps, now: t0 + 86_400)
        XCTAssertEqual(late.capped.shows, [show])
        XCTAssertTrue(late.carried.isEmpty)
        // It loads: the count clears at once.
        let back = late.ledger.counting(ScanGaps(), now: t0 + 90_000)
        XCTAssertTrue(back.ledger.entries.isEmpty)
        // Two reads a day apart are not enough on their own.
        let two = ScanGapLedger().counting(gaps, now: t0).ledger.counting(gaps, now: t0 + 2 * 86_400)
        XCTAssertEqual(two.carried.shows, [show])
    }

    func testAReadWithGapsIsReadAgainAtMostOnceAnHour() {
        var ledger = ScanGapLedger()
        XCTAssertTrue(ledger.mayReadAgain(now: 1000))
        ledger.lastPartialReadAt = 1000
        XCTAssertFalse(ledger.mayReadAgain(now: 1000 + 3599))
        XCTAssertTrue(ledger.mayReadAgain(now: 1000 + 3600))
        XCTAssertTrue(ledger.mayReadAgain(now: 500), "a clock that went back does not hold the read off")
    }

    func testTheMissingLines() {
        XCTAssertEqual(LoadNotice.incompleteLine(36, missing: ScanMissing(shows: 2)), "GUIDE READY: 36 TITLES, 2 SHOWS MISSING")
        XCTAssertEqual(LoadNotice.incompleteLine(36, missing: ScanMissing(shows: 1)), "GUIDE READY: 36 TITLES, 1 SHOW MISSING")
        XCTAssertEqual(LoadNotice.incompleteLine(36, missing: ScanMissing(libraries: 1)), "GUIDE READY: 36 TITLES, 1 LIBRARY MISSING")
        XCTAssertEqual(LoadNotice.incompleteLine(4210, missing: ScanMissing(shows: 12, libraries: 1)),
                       "GUIDE READY: 4,210 TITLES, 12 SHOWS AND 1 LIBRARY MISSING")
        XCTAssertEqual(LoadNotice.incompleteLine(36, missing: ScanMissing(servers: 1)), "GUIDE READY: 36 TITLES, 1 SERVER MISSING")
        XCTAssertEqual(LoadNotice.incompleteLineWithoutTitles(missing: ScanMissing(shows: 12, libraries: 2, servers: 1)),
                       "GUIDE READY: 12 SHOWS, 2 LIBRARIES AND 1 SERVER MISSING")
        XCTAssertEqual(LoadNotice.incompleteLineWithoutTitles(missing: ScanMissing(servers: 1)), "GUIDE READY: 1 SERVER MISSING")
        XCTAssertNil(LoadNotice.incompleteLineWithoutTitles(missing: .none))
        XCTAssertEqual(LoadNotice.incompleteLine(36, missing: ScanMissing(shows: 2, libraries: 1, servers: 1)),
                       "GUIDE READY: 36 TITLES, 2 SHOWS, 1 LIBRARY AND 1 SERVER MISSING")
        XCTAssertEqual(LoadNotice.incompleteLine(36, missing: .none), LoadNotice.readyLine(36))
    }

    // MARK: Through the app (Plex, one request per show)

    private final class Memory: Nostalgex.CredentialStoring, @unchecked Sendable {
        var values: [String: String] = [:]
        @discardableResult func save(key: String, value: String) -> Bool { values[key] = value; return true }
        func load(key: String) -> String? { values[key] }
        func delete(key: String) { values[key] = nil }
    }

    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    private func signedInState(on server: LoopbackJSONServer, clock: Clock) -> AppState {
        let state = AppState(credentialStore: Memory())
        state.libraryClock = { clock.now }
        state.completePlexSignIn(token: "acct", servers: [
            AppState.ServerRef(machineIdentifier: Self.serverID, name: "Gap", baseURL: server.url, owned: true, token: "t")
        ])
        return state
    }

    private func showEpisodeIDs(_ state: AppState, _ show: Int) -> [String] {
        state.allItems.filter { $0.showKey == Self.showKey(show) }.map(\.id)
    }

    /// A refresh that loses a show keeps its saved episodes, says nothing is missing, and is read again; a show deleted
    /// from the server goes.
    func testAppARefreshThatLosesAShowKeepsItAndADeletedShowGoes() async throws {
        let mode = Mode()
        let s = try server(.plex, mode: mode)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        XCTAssertFalse(state.channels.isEmpty, "a guide on screen, so the next load is a refresh")
        let before = state.allItems.map(\.id)
        let show7 = showEpisodeIDs(state, 7)
        XCTAssertEqual(show7.count, Self.episodesPerShow)

        clock.now += 7 * 3600
        mode.set(failing: [7: Int.max], removed: [3])
        await state.loadLibrary(background: true)
        XCTAssertEqual(showEpisodeIDs(state, 7), show7, "the failed show's saved episodes are kept")
        XCTAssertTrue(showEpisodeIDs(state, 3).isEmpty, "the deleted show goes")
        XCTAssertEqual(state.allItems.map(\.id), before.filter { !$0.contains("show3e") }, "everything else where it was")
        XCTAssertEqual(state.guideReadyMissing, .none, "kept, so not missing")
        XCTAssertTrue(state.isLibraryStale, "a read with gaps is not whole")
        XCTAssertNil(state.librarySignature)
        XCTAssertEqual(state.scanGapLedger.lastPartialReadAt, Int(clock.now.timeIntervalSince1970))
    }

    /// A show that always fails, refresh after refresh, on a fake clock: read again at most once an hour (the requests are
    /// counted), kept for three reads and a day, then no longer kept, counted as missing, and the read is whole.
    func testAppAShowThatAlwaysFailsAcrossRefreshes() async throws {
        let mode = Mode()
        let s = try server(.plex, mode: mode)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        let show7 = showEpisodeIDs(state, 7)
        let t0 = clock.now

        mode.set(failing: [7: Int.max])
        func read(at hours: Double) async -> Int {
            clock.now = t0.addingTimeInterval(hours * 3600)
            mode.resetCounts()
            await state.refreshLibraryIfChanged()
            return mode.totalAsked
        }
        // 1st failing read: every show once, show 7 twice.
        do { let n = await read(at: 7); XCTAssertEqual(n, Self.showCount + 1) }
        XCTAssertEqual(showEpisodeIDs(state, 7), show7)
        // Ten minutes on (a relaunch, a tick): not read again.
        do { let n = await read(at: 7 + 10.0 / 60); XCTAssertEqual(n, 0) }
        do { let n = await read(at: 7 + 59.0 / 60); XCTAssertEqual(n, 0) }
        // An hour on: read again, still kept (2nd failing read).
        do { let n = await read(at: 8.01); XCTAssertEqual(n, Self.showCount + 1) }
        XCTAssertEqual(showEpisodeIDs(state, 7), show7)
        // 3rd failing read: three reads, but not a day yet: kept.
        do { let n = await read(at: 9.1); XCTAssertEqual(n, Self.showCount + 1) }
        XCTAssertEqual(showEpisodeIDs(state, 7), show7)
        XCTAssertTrue(state.isLibraryStale)
        // A day after the first failure, the 4th: no longer kept, counted as missing, and the read is whole.
        do { let n = await read(at: 7 + 24.5); XCTAssertEqual(n, Self.showCount + 1) }
        XCTAssertTrue(showEpisodeIDs(state, 7).isEmpty, "no longer kept")
        XCTAssertEqual(state.guideReadyMissing, ScanMissing(shows: 1))
        XCTAssertEqual(state.headerLoadNotice?.text,
                       LoadNotice.incompleteLine(state.allItems.count, missing: ScanMissing(shows: 1)))
        XCTAssertFalse(state.isLibraryStale, "whole: the normal schedule applies")
        XCTAssertNil(state.scanGapLedger.lastPartialReadAt)
        XCTAssertEqual(state.lastLoadAtUnix, Int(clock.now.timeIntervalSince1970), "not backdated")
        // The show loads again: back, and the count is gone.
        mode.set()
        do { let n = await read(at: 7 + 24.6); XCTAssertEqual(n, Self.showCount) }
        XCTAssertEqual(showEpisodeIDs(state, 7).count, Self.episodesPerShow)
        XCTAssertTrue(state.scanGapLedger.entries.isEmpty)
        XCTAssertEqual(state.guideReadyMissing, .none)
    }

    /// A sign-out while the second pass runs stops it at once: the shows still waiting are not asked for.
    func testAppASignOutDuringTheSecondPassStopsIt() async throws {
        let mode = Mode()
        let s = try server(.plex, mode: mode)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        // Every show fails once; the second tries answer slowly, so the pass would take a few seconds.
        mode.set(failing: Dictionary(uniqueKeysWithValues: (0 ..< Self.showCount).map { ($0, 1) }), episodeDelayMs: 400)
        let load = Task { await state.loadLibrary() }
        let deadline = Date().addingTimeInterval(20)
        while mode.totalAsked <= Self.showCount, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertGreaterThan(mode.totalAsked, Self.showCount, "the second pass started")
        state.disconnect()
        await load.value
        let secondTries = mode.totalAsked - Self.showCount
        XCTAssertLessThanOrEqual(secondTries, 2, "only the two already asked; \(Self.showCount) were waiting")
        XCTAssertTrue(state.allItems.isEmpty, "nothing from a sign-in that has ended")
    }

    // MARK: Review fixes (I-162)

    /// A Jellyfin or Emby show whose episode list ends short keeps the episodes that came, is asked once more, and is a
    /// gap with its count and total, so a refresh fills in the rest from the saved guide. It is not counted as missing.
    func testAShortEpisodeListKeepsWhatCameAndTheRestIsFilledIn() async throws {
        for backend in [Backend.jellyfin, .emby] {
            let mode = Mode()
            let s = try server(backend, mode: mode)
            try await s.start()
            defer { s.stop() }
            let saved = try await service(backend, s).loadLibrary(excludedSectionKeys: [], progress: nil)

            mode.set(short: [5])
            mode.resetCounts()
            let api = service(backend, s)
            let read = try await api.loadLibrary(excludedSectionKeys: [], progress: nil)
            let show5 = read.filter { $0.showKey == Self.showKey(5) }.map(\.ratingKey)
            XCTAssertEqual(show5, ["show5e0", "show5e1"], "\(backend): the two that came are kept, not dropped")
            XCTAssertEqual(mode.askedCount(5), 2, "\(backend): asked once more")
            XCTAssertEqual(api.scanGaps.shows, [.init(serverID: Self.serverID, showKey: Self.showKey(5), title: "Show 5",
                                                      loaded: 2, short: ShortRead(count: 2, total: 4))], "\(backend)")
            XCTAssertEqual(api.scanGaps.missing, .none, "\(backend): a show that sent episodes is not missing")
            let merged = ScanCarry.merge(saved: saved, read: read, gaps: api.scanGaps)
            XCTAssertEqual(merged.items.map(\.id), saved.map(\.id), "\(backend): the saved two fill in, in place")
            // The same short list on the next read is taken as whole.
            let first = ScanGapLedger().counting(api.scanGaps, now: 1_000)
            let second = first.ledger.counting(api.scanGaps, now: 5_000)
            XCTAssertEqual(first.carried.shows.count, 1)
            XCTAssertEqual(second.settled.shows.count, 1, "\(backend): same count and total: whole")
            XCTAssertTrue(second.carried.isEmpty)
        }
    }

    /// Several movie libraries on one Plex server, each set to fail, overcount or lose titles.
    private final class Libs: @unchecked Sendable {
        private let lock = NSLock()
        private var failing: Set<String> = []
        private var removed: [String: Set<Int>] = [:]
        private var extra: [String: Int] = [:]
        private var sections: LoopbackReply?
        private var reads: [String: Int] = [:]
        private var zero: Set<String> = []
        private var slow: [String: Int] = [:]
        let sizes: [String: Int] = ["2": 150, "3": 40, "4": 20]

        /// `zero`: libraries that say they hold their titles and send none of them.
        func set(failing: Set<String> = [], removed: [String: Set<Int>] = [:], extra: [String: Int] = [:],
                 sections: LoopbackReply? = nil, zero: Set<String> = [], slow: [String: Int] = [:]) {
            lock.lock()
            self.failing = failing; self.removed = removed; self.extra = extra; self.sections = sections; self.zero = zero
            self.slow = slow
            lock.unlock()
        }
        static let directory: [String: Any] = ["MediaContainer": ["size": 3, "Directory": [
            ["key": "2", "title": "Movies", "type": "movie"], ["key": "3", "title": "More Movies", "type": "movie"],
            ["key": "4", "title": "Music Videos", "type": "movie"]]]]
        func reply(path: String, start: Int) -> LoopbackReply? {
            lock.lock(); defer { lock.unlock() }
            if path == "/library/sections" {
                return sections ?? LoopbackReply(delayMs: 0, body: Self.directory)
            }
            guard path.hasPrefix("/library/sections/"), path.hasSuffix("/all") else { return nil }
            let key = String(path.dropFirst("/library/sections/".count).dropLast("/all".count))
            if start == 0 { reads[key, default: 0] += 1 }
            if failing.contains(key) { return nil }
            let rows = (0 ..< (sizes[key] ?? 0)).filter { !(removed[key] ?? []).contains($0) }
                .map { StopWaitingHarnessTests.movie(key, $0) }
            if zero.contains(key) {
                return LoopbackReply(delayMs: 0, body: ["MediaContainer": ["totalSize": rows.count, "size": 0, "Metadata": [Any]()]])
            }
            let page = start == 0 ? rows : []
            return LoopbackReply(delayMs: slow[key] ?? 0, body: ["MediaContainer": [
                "totalSize": rows.count + (extra[key] ?? 0), "size": page.count, "Metadata": page]])
        }
        func readCount(_ key: String) -> Int { lock.lock(); defer { lock.unlock() }; return reads[key] ?? 0 }
    }

    private func libsServer(_ libs: Libs) throws -> LoopbackJSONServer {
        try LoopbackJSONServer { path, q in libs.reply(path: path, start: Int(q["X-Plex-Container-Start"] ?? "0") ?? 0) }
    }

    private func ids(_ state: AppState, library key: String) -> [String] {
        state.allItems.filter { $0.ratingKey.hasPrefix("m\(key)-") }.map(\.id)
    }

    /// A server whose total is always higher than what it sends: read again once, an hour on, then whole for good.
    /// Ticked every 15 minutes on a fake clock for eight hours, counting the reads; never "MISSING".
    func testAServerThatAlwaysOvercountsIsReadAgainOnceAndThenIsWhole() async throws {
        let libs = Libs()
        libs.set(extra: ["2": 10])
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        XCTAssertEqual(ids(state, library: "2").count, 150)
        XCTAssertEqual(state.guideReadyMissing, .none, "a library that sent titles is never missing")
        let t0 = clock.now
        var readAt: [Double] = []
        for tick in 1 ... 32 {
            clock.now = t0.addingTimeInterval(Double(tick) * 900)
            let before = libs.readCount("2")
            if state.libraryRefreshIsDue(now: Int(clock.now.timeIntervalSince1970)) { await state.refreshLibraryIfChanged() }
            if libs.readCount("2") > before { readAt.append(Double(tick) / 4) }
            XCTAssertNotEqual(state.headerLoadNotice?.text.contains("MISSING"), true, "tick \(tick)")
        }
        XCTAssertEqual(readAt, [1.0, 7.0], "once an hour on, then the normal six hours")
        XCTAssertFalse(state.isLibraryStale)
        XCTAssertTrue(state.scanGapLedger.entries.isEmpty, "taken as whole, so nothing is counted")
        XCTAssertEqual(state.scanGapLedger.shortReads.values.first, ShortRead(count: 150, total: 160))
    }

    /// Two movie libraries and a music video library; one movie library always fails. Its own saved films are kept, a
    /// film deleted from a healthy library goes (it is not held by the failing one), and once it has failed long enough
    /// it is "1 LIBRARY MISSING".
    func testTwoMovieLibrariesWithOneAlwaysFailing() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        XCTAssertFalse(state.channels.isEmpty)
        XCTAssertEqual(Set(state.allItems.compactMap(\.libraryKey)), ["2", "3", "4"], "every item names its library")
        let moreMovies = ids(state, library: "3")
        XCTAssertEqual(moreMovies.count, 40)
        let t0 = clock.now

        libs.set(failing: ["3"], removed: ["2": [0], "4": [0]])
        clock.now = t0.addingTimeInterval(7 * 3600)
        await state.refreshLibraryIfChanged()
        XCTAssertEqual(ids(state, library: "3"), moreMovies, "the failing library keeps its own films")
        XCTAssertFalse(state.allItems.contains { $0.ratingKey == "m2-0" }, "a film deleted from a healthy library goes")
        XCTAssertFalse(state.allItems.contains { $0.ratingKey == "m4-0" }, "and a deleted music video")
        XCTAssertEqual(state.guideReadyMissing, .none, "kept, so not missing")

        for hours in [8.01, 9.1] {
            clock.now = t0.addingTimeInterval(hours * 3600)
            await state.refreshLibraryIfChanged()
            XCTAssertEqual(ids(state, library: "3"), moreMovies, "\(hours) h: still kept")
        }
        clock.now = t0.addingTimeInterval(31.5 * 3600)
        await state.refreshLibraryIfChanged()
        XCTAssertTrue(ids(state, library: "3").isEmpty, "no longer kept")
        XCTAssertEqual(state.guideReadyMissing, ScanMissing(libraries: 1))
        XCTAssertEqual(state.headerLoadNotice?.text.hasSuffix("1 LIBRARY MISSING"), true)
        XCTAssertEqual(ids(state, library: "2").count, 149)
    }

    /// Items from a snapshot made before library keys stand in by kind and source: a failing music video library does
    /// not hold on to a deleted film, nor a failing film library to a deleted music video. After a switch the viewer
    /// made, they are not kept at all.
    func testItemsWithNoLibraryKeyStandInByKindAndSource() {
        func film(_ id: String, _ source: LibrarySource) -> PlexMediaItem {
            PlexMediaItem(
                id: id, title: id, artist: nil, episodeTitle: nil, seTag: nil, summary: "", year: 1990,
                originallyAvailableAt: nil, contentRating: nil, duration: 90, ratingKey: id, partKey: nil,
                container: "mp4", videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil, genres: [],
                rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil, viewCount: 0, addedAt: 0, studio: nil,
                tmdbID: nil, imdbID: nil, librarySource: source, serverID: Self.serverID)
        }
        let saved = [film("f1", .movie), film("f2", .movie), film("v1", .musicVideo), film("v2", .musicVideo)]
        let read = [film("f1", .movie)]   // f2 deleted; the music video library failed
        let gaps = ScanGaps(libraries: [.init(serverID: Self.serverID, key: "4", title: "Music Videos", type: "movie",
                                              source: .musicVideo)])
        let merged = ScanCarry.merge(saved: saved, read: read, gaps: gaps)
        XCTAssertEqual(merged.items.map(\.id), ["f1", "v1", "v2"], "the music videos are kept, the deleted film is not")
        XCTAssertEqual(merged.missing.missing, .none)
        let afterSwitch = ScanCarry.merge(saved: saved, read: read, gaps: gaps, byKind: false)
        XCTAssertEqual(afterSwitch.items.map(\.id), ["f1"], "after a switch only items that name their library are kept")
        XCTAssertEqual(afterSwitch.missing.missing, ScanMissing(libraries: 1))
    }

    /// A library turned off while another of the same kind is being kept: the turned-off one's films go at once, and
    /// the failing one's are still kept.
    func testALibraryTurnedOffWhileAnotherOfItsKindIsKept() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        let moreMovies = ids(state, library: "3")
        libs.set(failing: ["3"])
        clock.now += 7 * 3600
        await state.refreshLibraryIfChanged()
        XCTAssertEqual(ids(state, library: "3"), moreMovies, "kept")

        await state.refreshAvailableLibrarySections()
        let movies = try XCTUnwrap(state.librarySectionsForSettings.first { $0.sectionKey == "2" })
        state.toggleLibrarySection(movies)
        XCTAssertEqual(state.guideLoadInPlace, .changing)
        let deadline = Date().addingTimeInterval(30)
        while state.guideLoadInPlace != nil || state.isLoading, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(ids(state, library: "2").isEmpty, "the library turned off is gone")
        XCTAssertEqual(ids(state, library: "3"), moreMovies, "the failing one is still kept")
        XCTAssertEqual(ids(state, library: "4").count, 20)
        XCTAssertEqual(state.guideReadyMissing, .none)
    }

    /// The snapshot and the ledger go round a relaunch together: the kept films still name their library, the ledger
    /// comes back as it was saved (counts, short reads), and the next read goes on from it.
    func testSnapshotAndLedgerRoundTrip() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let first = signedInState(on: s, clock: clock)
        await first.loadLibrary()
        libs.set(failing: ["3"], extra: ["2": 10])
        clock.now += 7 * 3600
        await first.refreshLibraryIfChanged()
        let kept = ids(first, library: "3")
        XCTAssertEqual(kept.count, 40)
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
        let savedLedger = first.scanGapLedger
        XCTAssertEqual(savedLedger.entries.count, 2, "the failing library and the short one")
        XCTAssertEqual(savedLedger.shortReads.count, 1)

        let second = signedInState(on: s, clock: clock)
        defer { second.disconnect() }
        let restored = await second.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored)
        XCTAssertEqual(second.allItems.map(\.id), first.allItems.map(\.id))
        XCTAssertEqual(second.allItems.filter { $0.libraryKey == "3" }.count, 40, "the library key survives the snapshot")
        XCTAssertEqual(second.scanGapLedger, savedLedger, "the ledger comes back as saved")

        clock.now += 3601
        await second.refreshLibraryIfChanged()
        XCTAssertEqual(ids(second, library: "3"), kept, "still kept after the relaunch")
        XCTAssertEqual(second.scanGapLedger.entries.count, 1, "the same short list again is whole: only the failing one counts")
        XCTAssertEqual(second.scanGapLedger.entries.values.first?.count, 2, "its count went on from the saved one")
        XCTAssertTrue(second.isLibraryStale)
    }

    /// The library list answers 500 with a JSON body, or a success with no list in it: a failed read, never "no
    /// libraries". The guide and its snapshot stay.
    func testAJSON500OrNoListOnTheLibraryListKeepsTheGuide() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        let guide = state.allItems.map(\.id)
        XCTAssertEqual(guide.count, 210)
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value

        let answers: [(String, LoopbackReply)] = [
            ("JSON 500", LoopbackReply(delayMs: 0, body: ["error": "Internal Server Error"], status: 500)),
            ("success, no list", LoopbackReply(delayMs: 0, body: ["MediaContainer": [String: Any]()])),
        ]
        for (name, answer) in answers {
            libs.set(sections: answer)
            clock.now += 7 * 3600
            await state.refreshLibraryIfChanged()
            XCTAssertEqual(state.allItems.map(\.id), guide, "\(name): the guide stays")
            await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
            let check = signedInState(on: s, clock: clock)
            let restored = await check.restoreLibraryFromSnapshotIfNeeded()
            XCTAssertTrue(restored, name)
            XCTAssertEqual(check.allItems.map(\.id), guide, "\(name): the snapshot was not overwritten")
        }
    }

    /// A background refresh that finds a really empty library does not replace a guide that has titles: kept, and read
    /// again in an hour. RESCAN LIBRARY, which the viewer asked for, takes the empty library as it is, so an emptied
    /// server can always be cleared.
    func testAReallyEmptyLibraryIsKeptOnARefreshAndTakenOnARescan() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        let guide = state.allItems.map(\.id)

        libs.set(sections: LoopbackReply(delayMs: 0, body: ["MediaContainer": ["size": 0]]))
        clock.now += 7 * 3600
        await state.refreshLibraryIfChanged()
        let now = Int(clock.now.timeIntervalSince1970)
        XCTAssertEqual(state.allItems.map(\.id), guide, "kept")
        XCTAssertTrue(state.isLibraryStale)
        XCTAssertFalse(state.libraryRefreshIsDue(now: now + 59 * 60))
        XCTAssertTrue(state.libraryRefreshIsDue(now: now + 3600), "read again in an hour")

        await state.rescanLibrary()
        XCTAssertTrue(state.allItems.isEmpty, "RESCAN LIBRARY takes the empty library")
        XCTAssertNil(state.errorMessage)
    }

    /// RESCAN LIBRARY whose read fails (a JSON 500 on the library list) keeps the guide, on screen and on disk.
    func testARescanThatFailsKeepsTheSavedGuide() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        let guide = state.allItems.map(\.id)
        libs.set(sections: LoopbackReply(delayMs: 0, body: ["error": "Internal Server Error"], status: 500))
        await state.rescanLibrary()
        XCTAssertNotNil(state.errorMessage, "the rescan failed")
        XCTAssertEqual(state.allItems.map(\.id), guide, "the guide stays")
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
        let check = signedInState(on: s, clock: clock)
        let restored = await check.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored, "a relaunch still finds the saved guide")
        XCTAssertEqual(check.allItems.map(\.id), guide)
    }

    /// A library that comes back short with a different count every read is not held and read again without end: after
    /// 3 reads and 24 h its old titles go and the read is whole. It sent titles, so it is never missing.
    func testAShortLibraryWithADifferentCountEachReadStopsBeingHeld() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        let t0 = clock.now
        // Films 0 to 4 are gone from the server, and every read the total says a different number more than came.
        var held: [Bool] = []
        for (k, hours) in [7.0, 8.01, 9.1, 31.5].enumerated() {
            libs.set(removed: ["2": Set(0 ..< 5)], extra: ["2": 10 + k])
            clock.now = t0.addingTimeInterval(hours * 3600)
            await state.refreshLibraryIfChanged()
            held.append(state.allItems.contains { $0.ratingKey == "m2-0" })
            XCTAssertEqual(state.guideReadyMissing, .none, "\(hours) h: it sent titles, so it is never missing")
        }
        XCTAssertEqual(held, [true, true, true, false], "held for three reads, then not, a day after the first")
        XCTAssertFalse(state.isLibraryStale, "the read is whole")
        XCTAssertNil(state.scanGapLedger.lastPartialReadAt)
        let now = Int(clock.now.timeIntervalSince1970)
        XCTAssertFalse(state.libraryRefreshIsDue(now: now + 3600), "no read an hour on: the normal schedule")
        XCTAssertTrue(state.libraryRefreshIsDue(now: now + 6 * 3600))
    }

    /// Jellyfin and Emby: the library list answering 500 with a JSON body, or a success with no `Items`, fails the read.
    func testMediaBrowserLibraryListFailuresThrow() async throws {
        for backend in [Backend.jellyfin, .emby] {
            for (name, answer) in [
                ("JSON 500", LoopbackReply(delayMs: 0, body: ["error": "boom"], status: 500)),
                ("no Items", LoopbackReply(delayMs: 0, body: ["TotalRecordCount": 0])),
            ] {
                let s = try LoopbackJSONServer { path, _ in
                    path.hasSuffix("/UserViews") || path.hasSuffix("/Views") ? answer : nil
                }
                try await s.start()
                do {
                    _ = try await service(backend, s).loadLibrary(excludedSectionKeys: [], progress: nil)
                    XCTFail("\(backend) \(name): read as a library with nothing in it")
                } catch {}
                s.stop()
            }
        }
    }

    /// A library that says it has its titles and sends none, the same 0 of N twice: never taken as whole. Its titles are
    /// kept for the 3 reads and the day, then it is "1 LIBRARY MISSING".
    func testZeroOfNIsNeverWholeAndEndsAsMissing() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        let moreMovies = ids(state, library: "3")
        let t0 = clock.now
        libs.set(zero: ["3"])
        for hours in [7.0, 8.01, 9.1] {
            clock.now = t0.addingTimeInterval(hours * 3600)
            await state.refreshLibraryIfChanged()
            XCTAssertEqual(ids(state, library: "3"), moreMovies, "\(hours) h: 0 of 40 again is not whole, the titles stay")
            XCTAssertTrue(state.isLibraryStale, "\(hours) h")
        }
        clock.now = t0.addingTimeInterval(31.5 * 3600)
        await state.refreshLibraryIfChanged()
        XCTAssertTrue(ids(state, library: "3").isEmpty)
        XCTAssertEqual(state.guideReadyMissing, ScanMissing(libraries: 1))
        XCTAssertEqual(state.headerLoadNotice?.text.hasSuffix(", 1 LIBRARY MISSING"), true)
    }

    /// The same for a show: 0 of 4 episodes twice is kept, not whole, and after the cap it is a missing show.
    func testAShowWithZeroOfNIsNeverWhole() {
        let show = ScanGaps.Show(serverID: Self.serverID, showKey: "s", title: "S", loaded: 0, short: ShortRead(count: 0, total: 4))
        let gaps = ScanGaps(shows: [show])
        let t0 = 1_800_000_000
        var ledger = ScanGapLedger()
        for k in 0 ..< 3 {
            let c = ledger.counting(gaps, now: t0 + k * 3600)
            XCTAssertEqual(c.carried.shows, [show], "read \(k + 1): kept")
            XCTAssertTrue(c.settled.isEmpty, "read \(k + 1): never whole")
            ledger = c.ledger
        }
        let capped = ledger.counting(gaps, now: t0 + 86_400)
        XCTAssertEqual(capped.capped.shows, [show])
        XCTAssertEqual(capped.capped.missing, ScanMissing(shows: 1), "it sent nothing: missing")
        // Two of four, the same twice, is whole: something came.
        let some = ScanGaps(shows: [.init(serverID: Self.serverID, showKey: "s", title: "S", loaded: 2, short: ShortRead(count: 2, total: 4))])
        XCTAssertEqual(ScanGapLedger().counting(some, now: t0).ledger.counting(some, now: t0 + 60).settled.shows.count, 1)
    }

    /// The app dies in the middle of RESCAN LIBRARY: the next launch shows the old guide, and RESCAN can be asked for
    /// again and reads the library.
    func testAKilledRescanLeavesTheSavedGuideAndCanBeAskedAgain() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let first = signedInState(on: s, clock: clock)
        await first.loadLibrary()
        let guide = first.allItems.map(\.id)
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value

        libs.set(sections: LoopbackReply(delayMs: 4000, body: Libs.directory))
        let rescan = Task { await first.rescanLibrary() }
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(first.guideLoadInPlace, .loading, "the rescan is out")
        // The relaunch, while that read is still out (the old process is gone).
        let second = signedInState(on: s, clock: clock)
        defer { second.disconnect() }
        let restored = await second.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored, "the saved guide is still there")
        XCTAssertEqual(second.allItems.map(\.id), guide)
        rescan.cancel()
        await rescan.value

        libs.set()
        let before = libs.readCount("2")
        await second.rescanLibrary()
        XCTAssertEqual(libs.readCount("2"), before + 1, "RESCAN reads the library again")
        XCTAssertEqual(second.allItems.count, guide.count)
        XCTAssertNil(second.errorMessage)
    }

    /// A RESCAN cut short after one library finished keeps that library's items in the scan progress store. The next
    /// RESCAN reads every library again rather than taking those (a title added in between shows up), and the saved
    /// guide is kept until it has.
    func testARescanReadsAgainWhatACutShortLoadKept() async throws {
        let libs = Libs()
        libs.set(removed: ["2": [149]])
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        XCTAssertEqual(ids(state, library: "2").count, 149)
        let guide = state.allItems.map(\.id)
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value

        // A RESCAN cut short: Movies finishes and is kept, More Movies is still out.
        libs.set(removed: ["2": [149]], slow: ["3": 5000])
        let cut = Task { await state.rescanLibrary() }
        let deadline = Date().addingTimeInterval(4)
        while libs.readCount("2") < 2, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 500_000_000)
        cut.cancel()
        await cut.value
        await Task.detached { LibraryScanProgressStore.waitForPendingWrites() }.value
        func keptSections() -> Int {
            guard let dir = LibraryScanProgressStore.directoryURL,
                  let all = FileManager.default.enumerator(atPath: dir.path) else { return 0 }
            return all.compactMap { $0 as? String }.filter { $0.hasSuffix("done.json") }.count
        }
        XCTAssertGreaterThan(keptSections(), 0, "the cut-short read kept Movies")
        XCTAssertEqual(state.allItems.map(\.id), guide, "the guide stays")

        // A film is added to Movies; RESCAN reads Movies again and shows it.
        libs.set()
        let before = libs.readCount("2")
        await state.rescanLibrary()
        XCTAssertEqual(libs.readCount("2"), before + 1, "Movies read again, not taken from what the cut-short read kept")
        XCTAssertTrue(state.allItems.contains { $0.ratingKey == "m2-149" }, "the added film shows up")
        XCTAssertEqual(ids(state, library: "2").count, 150)
    }

    /// RESCAN LIBRARY cancelled while its read is out: the guide stays on screen and on disk.
    func testACancelledRescanKeepsTheSavedGuide() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        let guide = state.allItems.map(\.id)
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value

        libs.set(sections: LoopbackReply(delayMs: 4000, body: Libs.directory))
        let rescan = Task { await state.rescanLibrary() }
        try await Task.sleep(nanoseconds: 400_000_000)
        rescan.cancel()
        await rescan.value
        XCTAssertEqual(state.allItems.map(\.id), guide, "on screen")
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
        let check = signedInState(on: s, clock: clock)
        let restored = await check.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored)
        XCTAssertEqual(check.allItems.map(\.id), guide, "and on disk")
    }

    /// A library the viewer turned off is not kept for a server that could not be read; the server's other libraries are.
    func testATurnedOffLibraryIsNotKeptForAFailedServer() {
        func film(_ id: String, library: String) -> PlexMediaItem {
            var item = PlexMediaItem(
                id: "x:\(id)", title: id, artist: nil, episodeTitle: nil, seTag: nil, summary: "", year: 1990,
                originallyAvailableAt: nil, contentRating: nil, duration: 90, ratingKey: id, partKey: nil,
                container: "mp4", videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil, genres: [],
                rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil, viewCount: 0, addedAt: 0, studio: nil,
                tmdbID: nil, imdbID: nil, librarySource: .movie, serverID: "x")
            item.libraryKey = library
            return item
        }
        let saved = [film("a1", library: "A"), film("b1", library: "B"), film("a2", library: "A")]
        let merged = ScanCarry.merge(saved: saved, read: [], gaps: ScanGaps(servers: ["x"]), byKind: false,
                                     turnedOff: [LibrarySectionRef.storageKey(serverID: "x", sectionKey: "A")])
        XCTAssertEqual(merged.items.map(\.ratingKey), ["b1"])
        XCTAssertTrue(merged.missing.isEmpty, "the server's saved part was kept")
    }

    // MARK: One of two servers failing (the Roku review's case)

    private func twoServerState(up: LoopbackJSONServer, downURL: String, clock: Clock) -> AppState {
        let state = AppState(credentialStore: Memory())
        state.libraryClock = { clock.now }
        state.completePlexSignIn(token: "acct", servers: [
            AppState.ServerRef(machineIdentifier: "srv-up", name: "Up", baseURL: up.url, owned: true, token: "t"),
            AppState.ServerRef(machineIdentifier: "srv-down", name: "Down", baseURL: downURL, owned: true, token: "t"),
        ])
        return state
    }

    private func titles(_ state: AppState, server: String) -> Int { state.allItems.filter { $0.serverID == server }.count }

    /// A first load with the second server answering 500 on its library list: the guide is built from the first, and the
    /// header says "1 SERVER MISSING". A whole-server failure is a gap, not a cut-short read, so the line is not hidden.
    func testOneOfTwoServersFailingOnAFirstLoadSaysServerMissing() async throws {
        let up = Libs(), down = Libs()
        down.set(sections: LoopbackReply(delayMs: 0, body: ["error": "Internal Server Error"], status: 500))
        let s1 = try libsServer(up), s2 = try libsServer(down)
        try await s1.start(); try await s2.start()
        defer { s1.stop(); s2.stop() }
        let state = twoServerState(up: s1, downURL: s2.url, clock: Clock())
        defer { state.disconnect() }
        await state.loadLibrary()
        XCTAssertFalse(state.channels.isEmpty, "the guide is built from the server that answered")
        XCTAssertEqual(titles(state, server: "srv-up"), 210)
        XCTAssertEqual(titles(state, server: "srv-down"), 0)
        XCTAssertEqual(state.guideReadyMissing, ScanMissing(servers: 1))
        XCTAssertEqual(state.headerLoadNotice?.text, "GUIDE READY: 210 TITLES, 1 SERVER MISSING")
    }

    /// The same on a background refresh: the failed server's saved titles are kept (not missing) for three reads and a
    /// day, then they go and the header says "1 SERVER MISSING".
    func testOneOfTwoServersFailingOnARefreshIsKeptThenSaysServerMissing() async throws {
        let up = Libs(), down = Libs()
        let s1 = try libsServer(up), s2 = try libsServer(down)
        try await s1.start(); try await s2.start()
        defer { s1.stop(); s2.stop() }
        let clock = Clock()
        let state = twoServerState(up: s1, downURL: s2.url, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        XCTAssertEqual(titles(state, server: "srv-down"), 210)
        XCTAssertEqual(state.guideReadyMissing, .none)
        let t0 = clock.now

        down.set(sections: LoopbackReply(delayMs: 0, body: ["error": "Internal Server Error"], status: 500))
        for hours in [7.0, 8.01, 9.1] {
            clock.now = t0.addingTimeInterval(hours * 3600)
            await state.refreshLibraryIfChanged()
            XCTAssertEqual(titles(state, server: "srv-down"), 210, "\(hours) h: its saved titles are kept")
            XCTAssertEqual(titles(state, server: "srv-up"), 210)
            XCTAssertEqual(state.guideReadyMissing, .none, "\(hours) h: kept, so not missing")
        }
        clock.now = t0.addingTimeInterval(31.5 * 3600)
        await state.refreshLibraryIfChanged()
        XCTAssertEqual(titles(state, server: "srv-down"), 0, "no longer kept")
        XCTAssertEqual(state.guideReadyMissing, ScanMissing(servers: 1))
        XCTAssertEqual(state.headerLoadNotice?.text, "GUIDE READY: 210 TITLES, 1 SERVER MISSING")
    }

    /// A server that is switched off: nothing listens on its port, so the connection is refused. That is a failed
    /// server (a gap, "1 SERVER MISSING"), not the stall that hides the line.
    func testASwitchedOffServerThatRefusesIsAFailedServer() async throws {
        let up = Libs()
        let s1 = try libsServer(up)
        try await s1.start()
        defer { s1.stop() }
        let off = try libsServer(Libs())
        try await off.start()
        let offURL = off.url
        off.stop()
        try await Task.sleep(nanoseconds: 200_000_000)
        let state = twoServerState(up: s1, downURL: offURL, clock: Clock())
        defer { state.disconnect() }
        let started = Date()
        await state.loadLibrary()
        XCTAssertLessThan(Date().timeIntervalSince(started), 30, "refused at once, three tries")
        XCTAssertEqual(titles(state, server: "srv-up"), 210)
        XCTAssertEqual(state.guideReadyMissing, ScanMissing(servers: 1))
        XCTAssertEqual(state.headerLoadNotice?.text, "GUIDE READY: 210 TITLES, 1 SERVER MISSING")
    }

    /// The cheap guard for the case below: a request that never gets an answer fails for good (every try, and the waits
    /// between them) before the stall watch gives up, on every backend. Plex is about 183 seconds against 210; a longer
    /// timeout, another try or a shorter stall watch that closes the gap fails here.
    func testARequestThatNeverAnswersFailsBeforeTheStallWatch() {
        let stall = LibraryLoadStallDetector.defaultStallAfter
        XCTAssertEqual(PlexAPIService.longestRequestSeconds, 183, "3 tries of 60 s, waits of 1 s and 2 s")
        XCTAssertLessThan(PlexAPIService.longestRequestSeconds, stall)
        XCTAssertLessThan(JellyfinAPIService.requestTimeout, stall)
        XCTAssertLessThan(EmbyAPIService.requestTimeout, stall)
    }

    /// A server that takes the connection and never answers (a hung box, a sleeping NAS). Each request times out at 60
    /// seconds and is tried three times, about 181 seconds, before the stall watch's 210: a failed server, not a stall.
    /// Real time, about three minutes, so it is skipped unless asked for (the timeouts sit in a shared URLSession and
    /// cannot be shortened for one test); the test above guards the order on every run. Passed on 2026-12-29 in 183 s.
    /// To run it: `TEST_RUNNER_NOSTALGEX_SLOW_TESTS=1 xcodebuild test ... -only-testing:NostalgexTests/ScanGapTests/testAServerThatTimesOutIsAFailedServerNotAStall`
    func testAServerThatTimesOutIsAFailedServerNotAStall() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NOSTALGEX_SLOW_TESTS"] == "1",
                          "about three minutes of real time; set NOSTALGEX_SLOW_TESTS=1 to run it")
        let up = Libs(), hung = Libs()
        hung.set(sections: LoopbackReply(delayMs: 400_000, body: Libs.directory))
        let s1 = try libsServer(up), s2 = try libsServer(hung)
        try await s1.start(); try await s2.start()
        defer { s1.stop(); s2.stop() }
        let state = twoServerState(up: s1, downURL: s2.url, clock: Clock())
        defer { state.disconnect() }
        let started = Date()
        await state.loadLibrary()
        let took = Date().timeIntervalSince(started)
        print("[ScanGapTests] timed-out server: load took \(Int(took))s")
        XCTAssertLessThan(took, LibraryLoadStallDetector.defaultStallAfter + 30)
        XCTAssertEqual(titles(state, server: "srv-up"), 210)
        XCTAssertEqual(state.guideReadyMissing, ScanMissing(servers: 1), "a failed server, not a stall")
        XCTAssertEqual(state.headerLoadNotice?.text, "GUIDE READY: 210 TITLES, 1 SERVER MISSING")
    }

    // MARK: A library switch the read did not finish (#406)

    private func settle(_ state: AppState) async throws {
        let deadline = Date().addingTimeInterval(30)
        while state.guideLoadInPlace != nil || state.isLoading, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func unix(_ clock: Clock) -> Int { Int(clock.now.timeIntervalSince1970) }

    /// Movies is switched off and the read after the switch fails. The guide still on screen holds Movies: it is saved
    /// without them, so a relaunch opens on a guide and never brings Movies back, and the switch is read again an hour
    /// on, not after 6 hours or 24.
    func testASwitchWhoseReadFailsSavesTheGuideWithoutTheLibraryAndIsReadAgainAnHourOn() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        XCTAssertEqual(ids(state, library: "2").count, 150)
        await state.refreshAvailableLibrarySections()
        let movies = try XCTUnwrap(state.librarySectionsForSettings.first { $0.sectionKey == "2" })

        libs.set(sections: LoopbackReply(delayMs: 0, body: ["error": "Internal Server Error"], status: 500))
        state.toggleLibrarySection(movies)
        try await settle(state)
        XCTAssertNotNil(state.errorMessage, "the read after the switch failed")
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
        let relaunch = signedInState(on: s, clock: clock)
        let restored = await relaunch.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored, "a relaunch with the server down opens on a guide")
        XCTAssertTrue(ids(relaunch, library: "2").isEmpty,
                      "a relaunch brought back the library that was switched off: \(ids(relaunch, library: "2").count) titles")
        XCTAssertEqual(ids(relaunch, library: "3").count, 40)
        XCTAssertEqual(ids(relaunch, library: "4").count, 20)
        // A package switched on or a channel rebuild saves the guide in memory, which still holds Movies.
        state.saveLibrarySnapshotIfNeeded()
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
        let again = signedInState(on: s, clock: clock)
        let restored1 = await again.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored1)
        XCTAssertTrue(ids(again, library: "2").isEmpty, "a later save never brings Movies back")

        libs.set()
        clock.now += 30 * 60
        XCTAssertFalse(state.libraryRefreshIsDue(now: unix(clock)), "not again within the hour")
        clock.now += 31 * 60
        XCTAssertTrue(state.libraryRefreshIsDue(now: unix(clock)), "the switch is read again an hour on")
        await state.refreshLibraryIfChanged()
        XCTAssertTrue(ids(state, library: "2").isEmpty, "read again: the library switched off is gone")
        XCTAssertEqual(ids(state, library: "3").count, 40)
        XCTAssertEqual(ids(state, library: "4").count, 20)
    }

    /// The read after the switch is stopped (STOP WAITING) after one library: the mark stays and the switch is read
    /// again an hour on; the read that finishes clears it. Nothing saved ever holds the library switched off.
    func testAStoppedSwitchReadKeepsTheMarkAndTheReadThatFinishesClearsIt() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        await state.refreshAvailableLibrarySections()
        let movies = try XCTUnwrap(state.librarySectionsForSettings.first { $0.sectionKey == "2" })

        libs.set(slow: ["3": 5000])
        let musicReads = libs.readCount("4")
        state.toggleLibrarySection(movies)
        let deadline = Date().addingTimeInterval(4)
        while libs.readCount("4") == musicReads, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 300_000_000)
        state.stopWaitingForLibraryScan()
        try await settle(state)
        XCTAssertNotNil(state.libraryChoiceMark, "a stopped read leaves the mark")
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
        let relaunch = signedInState(on: s, clock: clock)
        let restored2 = await relaunch.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored2, "a relaunch opens on a guide")
        XCTAssertTrue(ids(relaunch, library: "2").isEmpty, "the saved guide never holds the library switched off")

        libs.set()
        clock.now += 3601
        XCTAssertTrue(state.libraryRefreshIsDue(now: unix(clock)))
        await state.refreshLibraryIfChanged()
        XCTAssertNil(state.libraryChoiceMark, "the read that finished clears it")
        XCTAssertEqual(ids(state, library: "3").count, 40)
        XCTAssertEqual(ids(state, library: "4").count, 20)
        XCTAssertFalse(state.libraryRefreshIsDue(now: unix(clock) + 3601), "and nothing is owed any more")
    }

    /// Two servers: Movies is switched off on the first while the second is down. A relaunch opens on a guide that has
    /// the second server's titles and the first server's other libraries, and not Movies.
    func testASwitchWithOneOfTwoServersDownRelaunchesOnAGuide() async throws {
        let up = Libs(), down = Libs()
        let su = try libsServer(up), sd = try libsServer(down)
        try await su.start()
        try await sd.start()
        defer { su.stop(); sd.stop() }
        let clock = Clock()
        let state = twoServerState(up: su, downURL: sd.url, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        XCTAssertGreaterThan(titles(state, server: "srv-down"), 0)
        await state.refreshAvailableLibrarySections()
        let movies = try XCTUnwrap(state.librarySectionsForSettings.first { $0.serverID == "srv-up" && $0.sectionKey == "2" })

        down.set(sections: LoopbackReply(delayMs: 0, body: ["error": "Internal Server Error"], status: 500))
        state.toggleLibrarySection(movies)
        try await settle(state)
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
        let relaunch = twoServerState(up: su, downURL: sd.url, clock: clock)
        let restored3 = await relaunch.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored3, "a relaunch opens on a guide")
        let upMovies = relaunch.allItems.filter { $0.serverID == "srv-up" && $0.ratingKey.hasPrefix("m2-") }
        XCTAssertTrue(upMovies.isEmpty, "Movies, switched off, is not back: \(upMovies.count)")
        XCTAssertGreaterThan(titles(relaunch, server: "srv-up"), 0, "the server that is up keeps its other libraries")
        XCTAssertGreaterThan(titles(relaunch, server: "srv-down"), 0, "the server that is down keeps its titles")
    }

    /// The read after the switch finishes with another library still failing: it saves its own guide (the failing
    /// library's own titles kept, Movies gone) and clears the mark, as the web tuner does.
    func testAFinishedSwitchReadWithALibraryFailingSavesItsOwnGuide() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        await state.refreshAvailableLibrarySections()
        let movies = try XCTUnwrap(state.librarySectionsForSettings.first { $0.sectionKey == "2" })

        libs.set(failing: ["3"])
        state.toggleLibrarySection(movies)
        try await settle(state)
        XCTAssertNil(state.libraryChoiceMark, "a finished read clears the mark, a library still failing or not")
        XCTAssertTrue(ids(state, library: "2").isEmpty)
        XCTAssertEqual(ids(state, library: "3").count, 40, "the failing library's own titles are kept")
        await Task.detached { LibrarySnapshotStore.waitForPendingSaves() }.value
        let relaunch = signedInState(on: s, clock: clock)
        let restored = await relaunch.restoreLibraryFromSnapshotIfNeeded()
        XCTAssertTrue(restored, "it saved its own guide")
        XCTAssertTrue(ids(relaunch, library: "2").isEmpty)
        XCTAssertEqual(ids(relaunch, library: "3").count, 40)
    }

    /// A switch whose reads keep failing is tried at most once an hour: each failed try moves the next one an hour on,
    /// and the mark outlives a relaunch.
    func testAFailingSwitchIsTriedAtMostOnceAnHour() async throws {
        let libs = Libs()
        let s = try libsServer(libs)
        try await s.start()
        defer { s.stop() }
        let clock = Clock()
        let state = signedInState(on: s, clock: clock)
        defer { state.disconnect() }
        await state.loadLibrary()
        await state.refreshAvailableLibrarySections()
        let movies = try XCTUnwrap(state.librarySectionsForSettings.first { $0.sectionKey == "2" })

        libs.set(sections: LoopbackReply(delayMs: 0, body: ["error": "Internal Server Error"], status: 500))
        state.toggleLibrarySection(movies)
        try await settle(state)
        let switchedAt = unix(clock)
        XCTAssertEqual(state.libraryChoiceMark?.triedAt, switchedAt, "the switch's own read tried it")
        XCTAssertFalse(state.libraryRefreshIsDue(now: switchedAt + 3599))
        clock.now += 3600
        XCTAssertTrue(state.libraryRefreshIsDue(now: unix(clock)))
        await state.refreshLibraryIfChanged()
        XCTAssertEqual(state.libraryChoiceMark?.triedAt, unix(clock), "the failed try moves the next one an hour on")
        XCTAssertFalse(state.libraryRefreshIsDue(now: unix(clock) + 1800))
        XCTAssertTrue(state.libraryRefreshIsDue(now: unix(clock) + 3600))
        XCTAssertEqual(LibraryChoiceMark.load(), state.libraryChoiceMark, "saved, so a relaunch still owes the read")
    }
}
