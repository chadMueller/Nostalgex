import Foundation

/// FILM ROTATION and the SAME-DAY RULE (I-158): two separate switches, both on. A platform that packs a day too slowly
/// with the same-day rule can leave it off; a day packed with a switch off is packed again when it changes (the switches
/// are part of a day's fingerprint, and add nothing when both are on).
///
/// - Rotation: a channel of films offers a slice of them a day (`FilmRotation`).
/// Both apply only to a film-only channel (`FilmRotation.isFilmOnlyPool`, short pools of one slice included): a channel
/// that mixes films and shows, or is all shows, is packed as it was.
/// - Same-day: a film is not put on a channel the same day another channel already has it on, while one of the first
///   `DailyManifestScheduler.lookahead` programmes waiting (none due after tomorrow) is not on another channel that day
///   (`DailyManifestScheduler.pickCandidate`). Films only; episodes keep the rules they had.
///
/// Mirrors `setFilmRotation` and `setSameDayRule` in scripts/nostalgex-daily-manifest.js.
enum FilmScheduling {
    private static let lock = NSLock()
    private static var rotationOn = true
    private static var sameDayOn = true

    /// Read where a day is packed, on any thread.
    static var filmRotation: Bool {
        get { lock.lock(); defer { lock.unlock() }; return rotationOn }
        set { lock.lock(); rotationOn = newValue; lock.unlock() }
    }

    static var sameDayRule: Bool {
        get { lock.lock(); defer { lock.unlock() }; return sameDayOn }
        set { lock.lock(); sameDayOn = newValue; lock.unlock() }
    }

    /// Added to a day's pool fingerprint after the episode order's, so a day packed with a switch off is packed again
    /// once it is on. Empty with both on.
    static var fingerprintSuffix: String { Rules.current.fingerprintSuffix }

    /// Both switches as one value, read once for a day: what it is packed and fingerprinted with. Passed down rather
    /// than read from the app's switches, so a timing run can measure each setting without flipping them.
    struct Rules: Equatable, Sendable {
        var filmRotation: Bool
        var sameDayRule: Bool

        static var current: Rules { Rules(filmRotation: FilmScheduling.filmRotation, sameDayRule: FilmScheduling.sameDayRule) }

        var fingerprintSuffix: String {
            (filmRotation ? "" : "|rot=off") + (sameDayRule ? "" : "|sd=off")
        }
    }
}

/// FILM ROTATION (I-158). A channel of films offers its films a slice a day, so alone on the guide none comes back
/// within L-1 days. A promise about the order the channel offers, not the guide: a few films skip a cycle, a film added to
/// or removed from the pool can move every slice boundary after it, and a channel that is not left alone (FRESH, the
/// premiere channels, the holiday channels) gets no real guarantee. The same-day rule keeps channels that share films from
/// airing one the same day. Whole numbers, 64-bit, so every platform cuts the same slices
/// (scripts/film-rotation-golden.json):
///
/// - Applies when the pool has 2 or more items and every item with a duration above 0 is a `.movie` (music videos are
///   `.movie` items, so a HIGH ROTATION channel rotates too). One episode with a duration leaves the channel as it was.
/// - `hash(s)`: h = 7; for each UTF-16 code unit c of s, h = (h * 257 + c) mod 2147483647.
/// - `scramble(s)`: splitmix64(hash(s)) >> 33 (unsigned), a 31-bit number.
/// 1. Items are grouped: a film with a sequel mark goes with the other parts of its story (`sequelMark`'s lower-cased
///    story), key text "<channelId>|#<story>"; every other item is a group of its own, key text "<channelId>|<ratingKey>"
///    (no server id, so every platform cuts the same slices; two films sharing a number on two servers share a slice).
/// 2. Groups sorted by (scramble(key text), the pool index of the group's first item); inside a group the pool's order.
/// 3. total = the sum of duration * 60 (whole minutes, never the exact seconds); L = max(1, total / 86400). L = 1 leaves
///    the channel as it was.
/// 4. Walking the groups with cum = the seconds before the group: every item of it is in slice cum * L / total.
/// 5. An item is due ((slice - day) mod L + L) mod L days on, day = `DailyManifestStore.rotationDayNumber` (the local
///    calendar date), so today's slice is due 0, tomorrow's due 1.
/// 6. The day's order (the daily shuffle) is cut into L stacks by due and joined, due 0 first, each stack in the daily
///    shuffle's order, so inside a slice the order still changes every day.
///
/// Nothing is stored. Mirrors `rotationHash`, `rotationSlices`, `rotationDue` and `rotateFilms` in
/// scripts/nostalgex-daily-manifest.js.
enum FilmRotation {
    static let modulus = 2_147_483_647

    static func hash(_ text: String) -> Int {
        var h = 7
        for c in text.utf16 { h = (h * 257 + Int(c)) % modulus }
        return h
    }

    static func scramble(_ text: String) -> Int {
        Int(splitmix64(UInt64(hash(text))) >> 33)
    }

    /// `hash(prefix + text)` from `hash(prefix)`: the hash reads one code unit at a time, so it carries on from where
    /// the prefix left it. The same number as hashing the joined text, without building it.
    static func hash(continuing h: Int, _ text: String) -> Int {
        var h = h
        for c in text.utf16 { h = (h * 257 + Int(c)) % modulus }
        return h
    }

    struct Slices: Equatable {
        /// Item id to slice. A pool that holds one id twice keeps the slice of the later in the scrambled order, as the
        /// web engine's Map does.
        let byID: [String: Int]
        /// L, the number of slices: more than 1.
        let count: Int
    }

    /// Text as its UTF-16 code units, for a dictionary key: Swift's `String` equality is canonical ("é" and "e" plus a
    /// combining accent are one key), JavaScript's is code unit for code unit (two). The story and id texts are
    /// hashed by their code units, so they are told apart by them too.
    struct UnitKey: Hashable {
        let units: [UInt16]
        init(_ text: String) { units = Array(text.utf16) }
    }

    /// The rotation test: 2 or more items, and every item with a duration above 0 is a `.movie` (music videos included).
    /// The same test decides which channels the same-day rule applies to, short pools (L = 1) too. Mirrors
    /// `isFilmOnlyPool` in scripts/nostalgex-daily-manifest.js.
    static func isFilmOnlyPool(_ pool: [PlexMediaItem]) -> Bool {
        pool.count >= 2 && pool.allSatisfy { $0.duration <= 0 || $0.type == .movie }
    }

    /// The slices of a pool rotation applies to, or nil when it does not. Kept per channel while its pool reads the
    /// same (`SliceMemo`): every film channel asks every day, and a day not packed yet can be asked for on the main
    /// thread.
    static func slices(pool: [PlexMediaItem], channelId: Int) -> Slices? {
        guard isFilmOnlyPool(pool) else { return nil }
        return SliceMemo.shared.slices(pool: pool, channelId: channelId) { cut(pool: pool, channelId: channelId)?.slices }
    }

    /// The ids in the order the slices were cut (the scrambled groups, a group's items in the pool's order), as the web
    /// engine's Map lists them: for the golden file only, so a pack never builds it.
    static func cutOrder(pool: [PlexMediaItem], channelId: Int) -> [String]? {
        guard isFilmOnlyPool(pool) else { return nil }
        return cut(pool: pool, channelId: channelId)?.order
    }

    private static func cut(pool: [PlexMediaItem], channelId: Int) -> (slices: Slices, order: [String])? {
        final class Group {
            let key: Int
            let first: Int
            var members: [PlexMediaItem] = []
            var seconds = 0
            init(key: Int, first: Int) { self.key = key; self.first = first }
        }
        // scramble("<channelId>|..."), the prefix hashed once for the pool.
        let prefix = hash("\(channelId)|")
        var byText: [UnitKey: Group] = [:]
        var groups: [Group] = []
        for (index, item) in pool.enumerated() {
            // A single film's text is its own ratingKey (the Plex ratingKey, the Jellyfin or Emby Id), never the
            // composite id: platforms stamp server ids differently, and the slices must not depend on it. Two films that
            // share a number on two servers are one group (one slice); `byID` still keys each by its full id.
            let text = SchedulePoolOrdering.sequelMark(item).map { "#" + $0.base } ?? item.ratingKey
            let unitKey = UnitKey(text)
            let group: Group
            if let g = byText[unitKey] {
                group = g
            } else {
                group = Group(key: Int(splitmix64(UInt64(hash(continuing: prefix, text))) >> 33), first: index)
                byText[unitKey] = group
                groups.append(group)
            }
            group.members.append(item)
            group.seconds += item.duration * 60
        }
        groups.sort { a, b in a.key != b.key ? a.key < b.key : a.first < b.first }
        var total = 0
        for g in groups { total += g.seconds }
        let count = max(1, total / 86_400)
        guard total > 0, count > 1 else { return nil }
        var byID: [String: Int] = [:]
        byID.reserveCapacity(pool.count)
        var cum = 0
        for g in groups {
            let slice = cum * count / total
            for item in g.members { byID[item.id] = slice }
            cum += g.seconds
        }
        return (Slices(byID: byID, count: count), groups.flatMap { $0.members.map(\.id) })
    }

    /// Each channel's slices with what they were cut from: every item's id, ratingKey, minutes, type and title, compared code unit
    /// for code unit, so a hit is the pool the slices were cut from and gives the same answer as cutting again. One
    /// entry per channel (its latest pool); in memory only.
    final class SliceMemo: @unchecked Sendable {
        static let shared = SliceMemo()

        struct Input: Equatable {
            let id: String
            let ratingKey: String
            let minutes: Int
            let isMovie: Bool
            let title: String
            init(_ item: PlexMediaItem) {
                id = item.id; ratingKey = item.ratingKey; minutes = item.duration; isMovie = item.type == .movie; title = item.title
            }
            static func == (a: Input, b: Input) -> Bool {
                a.minutes == b.minutes && a.isMovie == b.isMovie
                    && a.id.utf16.elementsEqual(b.id.utf16) && a.ratingKey.utf16.elementsEqual(b.ratingKey.utf16)
                    && a.title.utf16.elementsEqual(b.title.utf16)
            }
        }

        private struct Entry { let inputs: [Input]; let slices: Slices? }
        private let lock = NSLock()
        private var byChannel: [Int: Entry] = [:]

        func slices(pool: [PlexMediaItem], channelId: Int, cut: () -> Slices?) -> Slices? {
            let inputs = pool.map(Input.init)
            lock.lock()
            let hit = byChannel[channelId]
            lock.unlock()
            if let hit, hit.inputs == inputs { return hit.slices }
            let fresh = cut()
            lock.lock()
            byChannel[channelId] = Entry(inputs: inputs, slices: fresh)
            lock.unlock()
            return fresh
        }

        func removeAll() { lock.lock(); byChannel.removeAll(); lock.unlock() }
    }

    /// How many days from `day` a slice comes up: 0 today, 1 tomorrow.
    static func due(slice: Int, day: Int, count: Int) -> Int {
        ((slice - day) % count + count) % count
    }

    /// `ordered` (the day's order) cut by `slices`: today's slice first, then tomorrow's, and so on; unchanged when
    /// `slices` is nil.
    static func rotate(_ ordered: [PlexMediaItem], slices: Slices?, dayNumber: Int) -> [PlexMediaItem] {
        guard ordered.count >= 2, let s = slices else { return ordered }
        var stacks = Array(repeating: [PlexMediaItem](), count: s.count)
        for item in ordered {
            stacks[due(slice: s.byID[item.id] ?? 0, day: dayNumber, count: s.count)].append(item)
        }
        return stacks.flatMap { $0 }
    }

    /// `ordered` (the day's order) with today's slice first, then tomorrow's, and so on; unchanged where rotation does
    /// not apply or the switch is off. `pool` is the channel's whole pool, which the slices are cut from.
    static func rotate(_ ordered: [PlexMediaItem], pool: [PlexMediaItem], channelId: Int, dayNumber: Int,
                       enabled: Bool = FilmScheduling.filmRotation) -> [PlexMediaItem] {
        guard enabled, ordered.count >= 2 else { return ordered }
        return rotate(ordered, slices: slices(pool: pool, channelId: channelId), dayNumber: dayNumber)
    }
}
