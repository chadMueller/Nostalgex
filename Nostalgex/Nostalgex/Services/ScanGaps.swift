import CryptoKit
import Foundation

/// What a scan could not read (I-162, #393): a show whose episodes never came back, even on the second try, a library that
/// failed or came back short of the server's own total, a server that could not be read while another was. The scan still
/// goes on without them, but it now says so, instead of reading a failed show as a show with no episodes:
///
/// - a refresh keeps what the guide already had of what failed (`ScanCarry`), until it has failed long enough
///   (`ScanGapLedger`);
/// - a read with gaps is not recorded as whole: no change stamp, and it is read again, at most once an hour;
/// - the header says what is missing (`LoadNotice.incompleteLine`).
///
/// Everything is named by the server's own id (Plex's machineIdentifier, the Jellyfin or Emby server id: what the items
/// carry as `serverID`) and the show's or library's key, never by address. The same behaviour as Android's `ScanGaps.kt`.
struct ScanGaps: Equatable, Sendable {
    /// A show whose episodes could not all be read. `showKey` is what its episodes carry as `PlexMediaItem.showKey`.
    /// `loaded` is how many episodes did come (a list that ended short keeps them); `short` is the list's count and the
    /// server's total when it ended short, nil when the request failed.
    struct Show: Hashable, Sendable {
        var serverID: String
        var showKey: String
        var title: String
        var loaded = 0
        var short: ShortRead? = nil
    }

    /// A library that failed, or came back short. `type` is the library's own ("show", "movie", "artist", "musicvideo");
    /// `source` is what its items carry as `librarySource`. `loaded` and `short` as for a show.
    struct Library: Hashable, Sendable {
        var serverID: String
        var key: String
        var title: String
        var type: String
        var source: LibrarySource = .movie
        var loaded = 0
        var short: ShortRead? = nil

        /// What its items are: episodes for a TV library, `.movie` items for every other kind.
        var itemType: MediaType { type == "show" ? .episode : .movie }
    }

    var shows: [Show] = []
    var libraries: [Library] = []
    /// Servers that could not be read at all while another server was.
    var servers: [String] = []

    var isEmpty: Bool { shows.isEmpty && libraries.isEmpty && servers.isEmpty }

    /// What the header counts. A show or library that sent anything is in the guide, so it is never counted as missing,
    /// even when its list ended short.
    var missing: ScanMissing {
        ScanMissing(shows: shows.filter { $0.loaded == 0 }.count,
                    libraries: libraries.filter { $0.loaded == 0 }.count,
                    servers: servers.count)
    }

    mutating func add(_ other: ScanGaps) {
        for s in other.shows where !shows.contains(s) { shows.append(s) }
        for l in other.libraries where !libraries.contains(l) { libraries.append(l) }
        for v in other.servers where !servers.contains(v) { servers.append(v) }
    }
}

/// A list that ended before the server's own total: how many came, and the total the server gave.
struct ShortRead: Codable, Hashable, Sendable {
    var count: Int
    var total: Int
}

/// How much is missing from the guide, for the header: the shows, libraries and servers the guide has nothing of.
struct ScanMissing: Equatable, Sendable {
    var shows = 0
    var libraries = 0
    var servers = 0

    static let none = ScanMissing()
    var isEmpty: Bool { shows == 0 && libraries == 0 && servers == 0 }
}

/// One service's gaps while its scan runs. A class, like `ScanSkipCounter`, so every copy of the service value adds to the
/// same list, safe from the concurrent episode fetches.
final class ScanGapRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var gaps = ScanGaps()

    var current: ScanGaps { lock.lock(); defer { lock.unlock() }; return gaps }

    func reset() { lock.lock(); gaps = ScanGaps(); lock.unlock() }

    func show(serverID: String, showKey: String, title: String, loaded: Int = 0, short: ShortRead? = nil) {
        let show = ScanGaps.Show(serverID: serverID, showKey: showKey, title: title, loaded: loaded, short: short)
        lock.lock(); gaps.add(ScanGaps(shows: [show])); lock.unlock()
    }

    func library(serverID: String, key: String, title: String, type: String, source: LibrarySource,
                 loaded: Int = 0, short: ShortRead? = nil) {
        let library = ScanGaps.Library(serverID: serverID, key: key, title: title, type: type, source: source,
                                       loaded: loaded, short: short)
        lock.lock(); gaps.add(ScanGaps(libraries: [library])); lock.unlock()
    }
}

/// The page lists of one scan that ended before the server's own total, with their count and total. A library's are
/// summed into one `ShortRead` (its show list and its episode sweep), so a server that always sends the same short
/// lists can be told from one that sent less this time (`ScanGapLedger`).
final class ShortReadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var reads: [ShortRead] = []

    func reset() { lock.lock(); reads = []; lock.unlock() }
    func add(count: Int, total: Int) { lock.lock(); reads.append(ShortRead(count: count, total: total)); lock.unlock() }
    /// Where the log is now, for `since`.
    func mark() -> Int { lock.lock(); defer { lock.unlock() }; return reads.count }
    /// The short lists since `mark`, summed; nil when there were none.
    func since(_ mark: Int) -> ShortRead? {
        lock.lock(); defer { lock.unlock() }
        guard reads.count > mark else { return nil }
        return reads[mark...].reduce(ShortRead(count: 0, total: 0)) { ShortRead(count: $0.count + $1.count, total: $0.total + $1.total) }
    }
}

/// One show's episode request: the whole list, a list that ended before the server's total (the episodes that came are
/// kept), or a failure. `skipped` is how many episodes it dropped for having no runtime, added to the scan's count only
/// for the read that is kept, so a show asked twice is not counted twice.
struct ShowRead: Sendable {
    var episodes: [PlexMediaItem]
    var short: ShortRead?
    var failed: Bool
    var skipped = 0

    static let failure = ShowRead(episodes: [], short: nil, failed: true)
    static func whole(_ episodes: [PlexMediaItem], skipped: Int = 0) -> ShowRead {
        ShowRead(episodes: episodes, short: nil, failed: false, skipped: skipped)
    }

    var isWhole: Bool { !failed && short == nil }

    /// The better of two reads of one show: a whole one, else the one with more episodes.
    func better(_ other: ShowRead) -> ShowRead {
        if isWhole { return self }
        if other.isWhole { return other }
        if other.failed { return self }
        if failed { return other }
        return other.episodes.count > episodes.count ? other : self
    }
}

/// The library source a Jellyfin or Emby library's items carry.
extension LibrarySource {
    static func mediaBrowser(sectionType: String) -> LibrarySource {
        switch sectionType {
        case "show": return .tv
        case "musicvideo": return .musicVideo
        default: return .movie
        }
    }
}

extension Array where Element == PlexMediaItem {
    /// Stamps the library the items were read from (`PlexMediaItem.libraryKey`), in place.
    mutating func stampLibrary(_ key: String) {
        for i in indices where self[i].libraryKey != key { self[i].libraryKey = key }
    }
}

/// The sign-in a scan is for, readable from the scan's own tasks: ended on a sign-out, a server switch or a library
/// change (`AppState.invalidateInFlightLibraryLoads`). The second pass over failed shows reads it before every request,
/// so it stops at once rather than at the stall watch's next poll.
final class ScanSessionFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var ended = false

    var isEnded: Bool { lock.lock(); defer { lock.unlock() }; return ended }
    func end() { lock.lock(); ended = true; lock.unlock() }
}

enum ScanSession {
    /// Set around a backend's `loadLibrary` by the app; nil (never ended) for a scan run on its own.
    @TaskLocal static var flag: ScanSessionFlag?

    static var isEnded: Bool { flag?.isEnded ?? false }
}

/// The second try for the shows whose episodes failed (I-162). After the library's other shows, and a short pause, each
/// failed show is asked once more, `width` at a time (Plex two, Jellyfin and Emby one). The pass stops after
/// `giveUpInARow` failures in a row (the server is still down: no point asking the rest), on a cancel, and when the
/// sign-in ends (`ScanSession`).
enum ShowSecondPass {
    #if DEBUG
    /// Tests set it to zero.
    nonisolated(unsafe) static var pause: Duration = .seconds(2)
    #else
    static let pause: Duration = .seconds(2)
    #endif
    static let giveUpInARow = 4

    /// `failed`: the failed shows' places in the library's list, in order. Returns every answer that was not a failure
    /// (a whole list, or one that ended short again), by place; `asked` says how many were asked. A short answer is the
    /// server answering, so it does not count towards `giveUpInARow`.
    static func run(_ failed: [Int], width: Int,
                    fetch: @escaping @Sendable (Int) async -> ShowRead) async -> (found: [Int: ShowRead], asked: Int) {
        guard !failed.isEmpty, !Task.isCancelled, !ScanSession.isEnded else { return ([:], 0) }
        if pause > .zero {
            do { try await Task.sleep(for: pause) } catch { return ([:], 0) }
        }
        var found: [Int: ShowRead] = [:]
        var inARow = 0
        var next = 0
        while next < failed.count, inARow < giveUpInARow {
            if Task.isCancelled || ScanSession.isEnded { break }
            let batch = Array(failed[next ..< min(next + max(1, width), failed.count)])
            let results = await withTaskGroup(of: (Int, ShowRead).self) { group in
                for (offset, place) in batch.enumerated() { group.addTask { (offset, await fetch(place)) } }
                var byOffset = [ShowRead](repeating: .failure, count: batch.count)
                for await (offset, read) in group { byOffset[offset] = read }
                return byOffset
            }
            for (offset, read) in results.enumerated() {
                if read.failed { inARow += 1 } else { found[batch[offset]] = read; inARow = 0 }
            }
            next += batch.count
        }
        print("[Scan] SECOND TRY: \(found.values.filter(\.isWhole).count) of \(failed.count) show(s) loaded whole, \(next) asked")
        return (found, next)
    }
}

/// A read with gaps keeps what the guide already had of what failed (I-162): a smaller read never replaces a good guide
/// for the part that did not come back. Only what the gaps name is kept:
///
/// - a failed show: its saved episodes (by server id and show key) that the read did not return;
/// - a failed library: its own saved items that the read did not return, by the library key the scan stamps on every
///   item. A saved item with no key (a snapshot from before keys) stands in by its kind, `type` and `librarySource`, on
///   that server, and only when `byKind` allows it: two libraries of one kind on one server are not told apart then;
/// - a server that could not be read: everything the guide had from it.
///
/// A show that is gone from the server's list is not a gap (it was not asked for), so its episodes go, as before; so do
/// the items of a library that was turned off (`turnedOff`), even when its server could not be read. A saved item with
/// no library key cannot be told apart there and stays with its server until a whole read. Kept items go back where they were: after the saved item before them that
/// is in the read, so the order the schedule reads does not move. The same as Android's `ScanCarry`.
enum ScanCarry {
    struct Merged {
        var items: [PlexMediaItem]
        /// The gaps the guide still has nothing of: a show or library whose own saved items were kept is not missing.
        var missing: ScanGaps
    }

    /// `turnedOff`: the libraries the viewer has turned off, as `LibrarySectionRef.storageKey` (server id and library
    /// key). Their saved items are never kept, not even for a server that could not be read.
    static func merge(saved: [PlexMediaItem], read: [PlexMediaItem], gaps: ScanGaps, byKind: Bool = true,
                      turnedOff: Set<String> = []) -> Merged {
        guard !gaps.isEmpty, !saved.isEmpty else { return Merged(items: read, missing: gaps) }
        func server(_ item: PlexMediaItem) -> String { item.serverID ?? "" }
        struct ShowKey: Hashable { let server: String; let show: String }
        struct LibraryKey: Hashable { let server: String; let key: String }
        struct KindKey: Hashable { let server: String; let type: MediaType; let source: LibrarySource }
        func kind(_ l: ScanGaps.Library) -> KindKey { KindKey(server: l.serverID, type: l.itemType, source: l.source) }
        let missedShows = Set(gaps.shows.map { ShowKey(server: $0.serverID, show: $0.showKey) })
        let failedLibraries = Set(gaps.libraries.map { LibraryKey(server: $0.serverID, key: $0.key) })
        let failedKinds = byKind ? Set(gaps.libraries.map(kind)) : []
        let missedServers = Set(gaps.servers)
        var readIDs = Set<String>()
        readIDs.reserveCapacity(read.count)
        for r in read { readIDs.insert(r.id) }

        var pending: [String?: [PlexMediaItem]] = [:]
        var anchor: String?
        var carriedShows = Set<ShowKey>()
        var carriedLibraries = Set<LibraryKey>()
        var carriedKinds = Set<KindKey>()
        var carriedServers = Set<String>()
        var carried = 0
        for s in saved {
            if readIDs.contains(s.id) { anchor = s.id; continue }
            let sid = server(s)
            if !turnedOff.isEmpty, let lk = s.libraryKey,
               turnedOff.contains(LibrarySectionRef.storageKey(serverID: sid, sectionKey: lk)) { continue }
            let show = s.type == .episode ? s.showKey.map { ShowKey(server: sid, show: $0) } : nil
            let library = s.libraryKey.map { LibraryKey(server: sid, key: $0) }
            let byItsKind = library == nil && !failedKinds.isEmpty
                ? KindKey(server: sid, type: s.type, source: s.librarySource ?? (s.type == .episode ? .tv : .movie)) : nil
            let forServer = missedServers.contains(sid)
            let forShow = show.map(missedShows.contains) ?? false
            let forLibrary = library.map(failedLibraries.contains) ?? false
            let forKind = byItsKind.map(failedKinds.contains) ?? false
            guard forServer || forShow || forLibrary || forKind else { continue }
            pending[anchor, default: []].append(s)
            carried += 1
            if forServer { carriedServers.insert(sid) }
            if forShow, let show { carriedShows.insert(show) }
            if forLibrary, let library { carriedLibraries.insert(library) }
            if forKind, let byItsKind { carriedKinds.insert(byItsKind) }
        }
        guard carried > 0 else { return Merged(items: read, missing: gaps) }
        var out: [PlexMediaItem] = []
        out.reserveCapacity(read.count + carried)
        if let first = pending[nil] { out.append(contentsOf: first) }
        for r in read {
            out.append(r)
            if let after = pending[r.id] { out.append(contentsOf: after) }
        }
        var missing = ScanGaps()
        missing.shows = gaps.shows.filter { !carriedShows.contains(ShowKey(server: $0.serverID, show: $0.showKey)) }
        // A library is not missing only for its own kept items; one with no key only for items that stand in by kind.
        missing.libraries = gaps.libraries.filter {
            !carriedLibraries.contains(LibraryKey(server: $0.serverID, key: $0.key)) && !carriedKinds.contains(kind($0))
        }
        missing.servers = gaps.servers.filter { !carriedServers.contains($0) }
        print("[Scan] CARRY: kept \(carried) saved item(s) for \(gaps.shows.count) show(s), \(gaps.libraries.count) library(ies), \(gaps.servers.count) server(s) that did not load")
        return Merged(items: out, missing: missing)
    }
}

/// How long a gap is kept (I-162). A show, library or server that fails refresh after refresh is not a hiccup: its saved
/// part is kept (`ScanCarry`) and the read is read again, until both are true for it: it has failed on at least
/// `carryReads` reads, and it was first seen failing at least `carrySeconds` ago. Three launches within minutes never end
/// it. After that it is not kept (the guide follows the server, and the header counts it as missing if it sent nothing),
/// and the read counts as whole, so the normal schedule applies. Anything that reads again leaves the ledger at once.
///
/// A list that ended short is a gap only when its count and total differ from the last short read of the same show or
/// library (`shortReads`). The same pair again is a server whose total is always higher than what it sends: that read is
/// taken as whole, so it never causes hourly reads or a missing library for good. Never when the list sent nothing: 0 of
/// N is always a gap.
///
/// A read with gaps is read again at most once in `rereadSeconds`, so a show that always fails cannot cause constant full
/// reads. Kept in the app's defaults as a hash per entry (never a title or an address), a count and when it was first seen.
struct ScanGapLedger: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var count: Int
        var firstSeen: Int
    }

    static let carryReads = 3
    static let carrySeconds = 24 * 3600
    static let rereadSeconds = 3600
    static let defaultsKey = "nostalgex_scan_gap_ledger"

    var entries: [String: Entry] = [:]
    /// When the last read with gaps finished (Unix seconds); nil after a whole read.
    var lastPartialReadAt: Int?
    /// The last short read of each show or library that ended short, by the same hash as `entries`.
    var shortReads: [String: ShortRead] = [:]

    init(entries: [String: Entry] = [:], lastPartialReadAt: Int? = nil, shortReads: [String: ShortRead] = [:]) {
        self.entries = entries
        self.lastPartialReadAt = lastPartialReadAt
        self.shortReads = shortReads
    }

    enum CodingKeys: String, CodingKey { case entries, lastPartialReadAt, shortReads }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entries = try c.decodeIfPresent([String: Entry].self, forKey: .entries) ?? [:]
        lastPartialReadAt = try c.decodeIfPresent(Int.self, forKey: .lastPartialReadAt)
        shortReads = try c.decodeIfPresent([String: ShortRead].self, forKey: .shortReads) ?? [:]
    }

    struct Counted {
        var ledger: ScanGapLedger
        /// The gaps still kept and read again.
        var carried: ScanGaps
        /// The gaps that have failed long enough: not kept, counted as missing, and the read counts as whole for them.
        var capped: ScanGaps
        /// The lists that ended short with the same count and total as last time: taken as whole.
        var settled: ScanGaps
    }

    static func key(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func key(_ s: ScanGaps.Show) -> String { key("S|\(s.serverID)|\(s.showKey)") }
    static func key(_ l: ScanGaps.Library) -> String { key("L|\(l.serverID)|\(l.key)") }
    static func key(server: String) -> String { key("V|\(server)") }

    /// The ledger after a read with these gaps at `now`. What is not failing now leaves it.
    func counting(_ gaps: ScanGaps, now: Int) -> Counted {
        var next = ScanGapLedger(lastPartialReadAt: lastPartialReadAt)
        var carried = ScanGaps()
        var capped = ScanGaps()
        var settled = ScanGaps()
        func seen(_ key: String) -> Bool {
            let before = entries[key]
            // A clock that went back: the first sighting starts again now, so the day never counts from the future.
            let first = before.map { now < $0.firstSeen ? now : $0.firstSeen } ?? now
            let entry = Entry(count: (before?.count ?? 0) + 1, firstSeen: first)
            next.entries[key] = entry
            return entry.count >= Self.carryReads && now - entry.firstSeen >= Self.carrySeconds
        }
        /// True when this short list is the same as the last one and sent something: taken as whole. A list that sent
        /// none of what it says it has never settles: it is a gap like a failed request, kept for the 3 reads and the
        /// day, then counted as missing. A failed request keeps the last pair.
        func settles(_ key: String, _ short: ShortRead?) -> Bool {
            guard let short else {
                if let last = shortReads[key] { next.shortReads[key] = last }
                return false
            }
            next.shortReads[key] = short
            return short.count > 0 && shortReads[key] == short
        }
        for s in gaps.shows {
            let key = Self.key(s)
            if settles(key, s.short) { settled.shows.append(s) }
            else if seen(key) { capped.shows.append(s) } else { carried.shows.append(s) }
        }
        for l in gaps.libraries {
            let key = Self.key(l)
            if settles(key, l.short) { settled.libraries.append(l) }
            else if seen(key) { capped.libraries.append(l) } else { carried.libraries.append(l) }
        }
        for v in gaps.servers { if seen(Self.key(server: v)) { capped.servers.append(v) } else { carried.servers.append(v) } }
        return Counted(ledger: next, carried: carried, capped: capped, settled: settled)
    }

    /// False while the last read with gaps is less than `rereadSeconds` old.
    func mayReadAgain(now: Int) -> Bool {
        guard let last = lastPartialReadAt, now >= last else { return true }
        return now - last >= Self.rereadSeconds
    }

    static func load(_ defaults: UserDefaults = AppDefaults.standard) -> ScanGapLedger {
        guard let data = defaults.data(forKey: defaultsKey),
              let ledger = try? JSONDecoder().decode(ScanGapLedger.self, from: data) else { return ScanGapLedger() }
        return ledger
    }

    func save(_ defaults: UserDefaults = AppDefaults.standard) {
        if entries.isEmpty, lastPartialReadAt == nil, shortReads.isEmpty {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}
