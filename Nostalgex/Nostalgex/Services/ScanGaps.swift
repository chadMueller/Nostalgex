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
    /// A show whose episodes could not be read. `showKey` is what its episodes carry as `PlexMediaItem.showKey`.
    struct Show: Hashable, Sendable {
        var serverID: String
        var showKey: String
        var title: String
    }

    /// A library that failed, or came back short. `type` is the library's own ("show", "movie", "artist", "musicvideo").
    struct Library: Hashable, Sendable {
        var serverID: String
        var key: String
        var title: String
        var type: String

        /// What its items are: episodes for a TV library, `.movie` items for every other kind.
        var itemType: MediaType { type == "show" ? .episode : .movie }
    }

    var shows: [Show] = []
    var libraries: [Library] = []
    /// Servers that could not be read at all while another server was.
    var servers: [String] = []

    var isEmpty: Bool { shows.isEmpty && libraries.isEmpty && servers.isEmpty }

    var missing: ScanMissing { ScanMissing(shows: shows.count, libraries: libraries.count, servers: servers.count) }

    mutating func add(_ other: ScanGaps) {
        for s in other.shows where !shows.contains(s) { shows.append(s) }
        for l in other.libraries where !libraries.contains(l) { libraries.append(l) }
        for v in other.servers where !servers.contains(v) { servers.append(v) }
    }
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

    func show(serverID: String, showKey: String, title: String) {
        lock.lock(); gaps.add(ScanGaps(shows: [.init(serverID: serverID, showKey: showKey, title: title)])); lock.unlock()
    }

    func library(serverID: String, key: String, title: String, type: String) {
        lock.lock()
        gaps.add(ScanGaps(libraries: [.init(serverID: serverID, key: key, title: title, type: type)]))
        lock.unlock()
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

    /// `failed`: the failed shows' places in the library's list, in order. Returns the episodes of the ones that loaded,
    /// by place; `asked` says how many were asked.
    static func run(_ failed: [Int], width: Int,
                    fetch: @escaping @Sendable (Int) async -> [PlexMediaItem]?) async -> (found: [Int: [PlexMediaItem]], asked: Int) {
        guard !failed.isEmpty, !Task.isCancelled, !ScanSession.isEnded else { return ([:], 0) }
        if pause > .zero {
            do { try await Task.sleep(for: pause) } catch { return ([:], 0) }
        }
        var found: [Int: [PlexMediaItem]] = [:]
        var inARow = 0
        var next = 0
        while next < failed.count, inARow < giveUpInARow {
            if Task.isCancelled || ScanSession.isEnded { break }
            let batch = Array(failed[next ..< min(next + max(1, width), failed.count)])
            let results = await withTaskGroup(of: (Int, [PlexMediaItem]?).self) { group in
                for (offset, place) in batch.enumerated() { group.addTask { (offset, await fetch(place)) } }
                var byOffset = [[PlexMediaItem]?](repeating: nil, count: batch.count)
                for await (offset, eps) in group { byOffset[offset] = eps }
                return byOffset
            }
            for (offset, eps) in results.enumerated() {
                if let eps { found[batch[offset]] = eps; inARow = 0 } else { inARow += 1 }
            }
            next += batch.count
        }
        print("[Scan] SECOND TRY: \(found.count) of \(failed.count) failed show(s) loaded, \(next) asked")
        return (found, next)
    }
}

/// A read with gaps keeps what the guide already had of what failed (I-162): a smaller read never replaces a good guide
/// for the part that did not come back. Only what the gaps name is kept:
///
/// - a failed show: its saved episodes (by server id and show key);
/// - a failed library: the saved items of its kind (episodes or films) from that server that the read did not return.
///   Items carry no library, so two libraries of one kind on one server are not told apart: a title removed from the one
///   that read stays until the next whole read, or until the ledger stops keeping the failed one;
/// - a server that could not be read: everything the guide had from it.
///
/// A show that is gone from the server's list is not a gap (it was not asked for), so its episodes go, as before.
/// Kept items go back where they were: after the saved item before them that is in the read, so the order the schedule
/// reads does not move. The same as Android's `ScanCarry`.
enum ScanCarry {
    struct Merged {
        var items: [PlexMediaItem]
        /// The gaps the guide still has nothing of: a show whose saved episodes were kept is not missing.
        var missing: ScanGaps
    }

    static func merge(saved: [PlexMediaItem], read: [PlexMediaItem], gaps: ScanGaps) -> Merged {
        guard !gaps.isEmpty, !saved.isEmpty else { return Merged(items: read, missing: gaps) }
        func server(_ item: PlexMediaItem) -> String { item.serverID ?? "" }
        struct ShowKey: Hashable { let server: String; let show: String }
        struct KindKey: Hashable { let server: String; let type: MediaType }
        let missedShows = Set(gaps.shows.map { ShowKey(server: $0.serverID, show: $0.showKey) })
        let failedKinds = Set(gaps.libraries.map { KindKey(server: $0.serverID, type: $0.itemType) })
        let missedServers = Set(gaps.servers)
        var readIDs = Set<String>()
        readIDs.reserveCapacity(read.count)
        for r in read { readIDs.insert(r.id) }

        var pending: [String?: [PlexMediaItem]] = [:]
        var anchor: String?
        var carriedShows = Set<ShowKey>()
        var carriedKinds = Set<KindKey>()
        var carriedServers = Set<String>()
        var carried = 0
        for s in saved {
            if readIDs.contains(s.id) { anchor = s.id; continue }
            let sid = server(s)
            let show = s.type == .episode ? s.showKey.map { ShowKey(server: sid, show: $0) } : nil
            let keeps = missedServers.contains(sid)
                || (show.map(missedShows.contains) ?? false)
                || failedKinds.contains(KindKey(server: sid, type: s.type))
            guard keeps else { continue }
            pending[anchor, default: []].append(s)
            carried += 1
            if let show { carriedShows.insert(show) }
            carriedKinds.insert(KindKey(server: sid, type: s.type))
            carriedServers.insert(sid)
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
        missing.libraries = gaps.libraries.filter { !carriedKinds.contains(KindKey(server: $0.serverID, type: $0.itemType)) }
        missing.servers = gaps.servers.filter { !carriedServers.contains($0) }
        print("[Scan] CARRY: kept \(carried) saved item(s) for \(gaps.shows.count) show(s), \(gaps.libraries.count) library(ies), \(gaps.servers.count) server(s) that did not load")
        return Merged(items: out, missing: missing)
    }
}

/// How long a gap is kept (I-162). A show, library or server that fails refresh after refresh is not a hiccup: its saved
/// part is kept (`ScanCarry`) and the read is read again, until both are true for it: it has failed on at least
/// `carryReads` reads, and it was first seen failing at least `carrySeconds` ago. Three launches within minutes never end
/// it. After that it is not kept (the guide follows the server, and the header counts it as missing), and the read counts
/// as whole, so the normal schedule applies. Anything that reads again leaves the ledger at once.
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

    struct Counted {
        var ledger: ScanGapLedger
        /// The gaps still kept and read again.
        var carried: ScanGaps
        /// The gaps that have failed long enough: not kept, counted as missing, and the read counts as whole for them.
        var capped: ScanGaps
    }

    static func key(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func key(_ s: ScanGaps.Show) -> String { key("S|\(s.serverID)|\(s.showKey)") }
    static func key(_ l: ScanGaps.Library) -> String { key("L|\(l.serverID)|\(l.key)") }
    static func key(server: String) -> String { key("V|\(server)") }

    /// The ledger after a read with these gaps at `now`. What is not failing now leaves it.
    func counting(_ gaps: ScanGaps, now: Int) -> Counted {
        var next = ScanGapLedger(entries: [:], lastPartialReadAt: lastPartialReadAt)
        var carried = ScanGaps()
        var capped = ScanGaps()
        func seen(_ key: String) -> Bool {
            let before = entries[key]
            // A clock that went back: the first sighting starts again now, so the day never counts from the future.
            let first = before.map { now < $0.firstSeen ? now : $0.firstSeen } ?? now
            let entry = Entry(count: (before?.count ?? 0) + 1, firstSeen: first)
            next.entries[key] = entry
            return entry.count >= Self.carryReads && now - entry.firstSeen >= Self.carrySeconds
        }
        for s in gaps.shows { if seen(Self.key(s)) { capped.shows.append(s) } else { carried.shows.append(s) } }
        for l in gaps.libraries { if seen(Self.key(l)) { capped.libraries.append(l) } else { carried.libraries.append(l) } }
        for v in gaps.servers { if seen(Self.key(server: v)) { capped.servers.append(v) } else { carried.servers.append(v) } }
        return Counted(ledger: next, carried: carried, capped: capped)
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
        if entries.isEmpty, lastPartialReadAt == nil {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// A show's episode list that ended before the server's own total: the show is read again, like a failed one.
struct ScanShortList: Error {}
