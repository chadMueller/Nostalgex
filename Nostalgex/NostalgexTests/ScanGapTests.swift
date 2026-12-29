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
        ShowSecondPass.pause = .zero
    }

    override func tearDown() async throws {
        ShowSecondPass.pause = .seconds(2)
        LibraryScanProgressStore.waitForPendingWrites()
        LibrarySnapshotStore.waitForPendingSaves()
        LibraryScanProgressStore.clearAll()
        LibrarySnapshotStore.clear()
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
        private var asked: [Int: Int] = [:]
        private var episodeDelayMs = 0
        /// Show index -> when its episode requests were answered, in order.
        private(set) var answeredOrder: [Int] = []

        func set(failing: [Int: Int] = [:], removed: Set<Int> = [], episodeDelayMs: Int = 0) {
            lock.lock(); self.failing = failing; self.removed = removed; self.episodeDelayMs = episodeDelayMs; lock.unlock()
        }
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
            if mode.episodesFail(i) { return nil }
            let eps: [[String: Any]] = (0 ..< episodesPerShow).map { e in
                ["Id": "\(showKey(i))e\(e)", "Name": "Episode \(e + 1)", "SeriesName": "Show \(i)", "Type": "Episode",
                 "ParentIndexNumber": 1, "IndexNumber": e + 1, "RunTimeTicks": Int64(22 * 60) * 10_000_000]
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
        XCTAssertEqual(state.missingLastLoad, .none, "kept, so not missing")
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
        XCTAssertEqual(state.missingLastLoad, ScanMissing(shows: 1))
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
        XCTAssertEqual(state.missingLastLoad, .none)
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
}
