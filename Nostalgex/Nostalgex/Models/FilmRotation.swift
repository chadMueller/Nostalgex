import Foundation

/// FILM ROTATION and the SAME-DAY RULE (I-158): two separate switches, both on. A platform that packs a day too slowly
/// with the same-day rule can leave it off; a day packed with a switch off is packed again when it changes (the switches
/// are part of a day's fingerprint, and add nothing when both are on).
///
/// - Rotation: a channel of films only goes through all its films before any comes back (`FilmRotation`).
/// - Same-day: a film is not put on a channel the same day another channel already has it on, while one of the first
///   `DailyManifestScheduler.lookahead` programmes waiting is not on another channel that day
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
    static var fingerprintSuffix: String {
        (filmRotation ? "" : "|rot=off") + (sameDayRule ? "" : "|sd=off")
    }
}

/// FILM ROTATION (I-158). A channel whose pool is films only goes through all its films before any comes back.
/// Integers only, so every platform cuts the same slices (scripts/film-rotation-golden.json):
///
/// - `hash(s)`: h = 7; for each UTF-16 code unit c of s, h = (h * 257 + c) mod 2147483647.
/// - `scramble(s)`: splitmix64(hash(s)) >> 33, a 31-bit number.
/// 1. The pool's films sorted by (scramble("<channelId>|<id>"), index in the pool).
/// 2. total = the sum of duration * 60 (whole minutes, never the exact seconds); L = max(1, total / 86400).
/// 3. Walking that order with cum = the seconds before a film: its slice is cum * L / total.
/// 4. A film is due ((slice - dayNumber) mod L + L) mod L days from today.
/// 5. The day's order (the daily shuffle) is cut into L stacks by due and joined, due 0 first, each stack in the daily
///    shuffle's order, so inside a slice the order still changes every day.
///
/// A pool with any episode in it is left as it was (a mixed channel's films share the day with shows, so a slice of
/// films has no length that is not a guess), and so is one of a single slice (L = 1). Nothing is stored: the slices
/// come from the pool, so a film added to a library moves some slice boundaries.
/// Mirrors `rotationHash`, `rotationSlices` and `rotateFilms` in scripts/nostalgex-daily-manifest.js.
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

    struct Slices: Equatable {
        /// Item id to slice. A pool that holds one id twice keeps the slice of the later in the scrambled order, as the
        /// web engine's Map does.
        let byID: [String: Int]
        /// L, the number of slices: more than 1.
        let count: Int
    }

    /// The slices of a films-only pool, or nil when rotation does not apply to it.
    static func slices(pool: [PlexMediaItem], channelId: Int) -> Slices? {
        guard pool.count >= 2, pool.allSatisfy({ $0.type == .movie }) else { return nil }
        struct Keyed { let key: Int; let index: Int; let item: PlexMediaItem }
        var keyed: [Keyed] = []
        keyed.reserveCapacity(pool.count)
        for (index, item) in pool.enumerated() {
            keyed.append(Keyed(key: scramble("\(channelId)|\(item.id)"), index: index, item: item))
        }
        keyed.sort { a, b in a.key != b.key ? a.key < b.key : a.index < b.index }
        var total = 0
        for k in keyed { total += k.item.duration * 60 }
        let count = max(1, total / 86_400)
        guard total > 0, count > 1 else { return nil }
        var byID: [String: Int] = [:]
        byID.reserveCapacity(keyed.count)
        var cum = 0
        for k in keyed {
            byID[k.item.id] = cum * count / total
            cum += k.item.duration * 60
        }
        return Slices(byID: byID, count: count)
    }

    /// `ordered` (the day's order) with today's slice first, then tomorrow's, and so on; unchanged where rotation does
    /// not apply or the switch is off. `pool` is the channel's whole pool, which the slices are cut from.
    static func rotate(_ ordered: [PlexMediaItem], pool: [PlexMediaItem], channelId: Int, dayNumber: Int,
                       enabled: Bool = FilmScheduling.filmRotation) -> [PlexMediaItem] {
        guard enabled, ordered.count >= 2, let s = slices(pool: pool, channelId: channelId) else { return ordered }
        var stacks = Array(repeating: [PlexMediaItem](), count: s.count)
        for item in ordered {
            let slice = s.byID[item.id] ?? 0
            stacks[((slice - dayNumber) % s.count + s.count) % s.count].append(item)
        }
        return stacks.flatMap { $0 }
    }
}
