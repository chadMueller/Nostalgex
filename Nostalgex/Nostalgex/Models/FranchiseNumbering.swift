import Foundation

/// Static franchise channel numbers (Chad, 2026-12-08: "we should impose static real numbers").
///
/// The franchise pool (found franchises and the server's franchise collections, CH 311-399) used to be numbered A to
/// Z on every build, so switching one on moved every channel after it. Now each channel keeps the number it was first
/// given, remembered by its pool key (`f:dict:STAR WARS`, `f:tmdb:2806`, `c:<collection id>`):
///
/// - A channel with a remembered number keeps it. Switching one off, or a library losing one, leaves a gap; the rest
///   never move. Switched back on, it gets its old number back.
/// - A new one takes the lowest free number from CH 311 (CH 310 is the stock ROCKY). Free means held by nothing on now and remembered for nothing.
///   Several new ones at once are numbered A to Z, so a first build, or an install from before this (the migration),
///   comes out exactly as the old A to Z numbering did and freezes it.
/// - A curated franchise that took over found collections (ROCKY took tmdb:1575 and tmdb:553717) keeps the number of
///   the first of them that had one, lowest collection id first; the others' numbers become gaps.
/// - When every number is held, numbers remembered for channels that are not on now are given back, lowest first.
///   Past that, the old rule picks who stays: the most films, then the name.
///
/// The map is stored as `key=number` strings (`encode`) under `PreferenceSync.franchiseNumbersKey`, which iCloud sync
/// carries, so TVs on one Apple ID agree; `merge` joins two maps on arrival. The web port is
/// `assignStickyNumbers` in scripts/nostalgex-collections.js; `stickyNumbers` in scripts/franchise-golden.json pins
/// both.
enum FranchiseNumbering {

    struct Entry: Equatable {
        /// Pool key: `f:` + the found franchise's stable id, or `c:` + the collection id.
        let key: String
        let name: String
        let films: Int
        /// Pool keys whose number this entry may take over (a curated franchise's former found collections).
        var inherits: [String] = []
    }

    struct Result: Equatable {
        /// Pool key -> number, for every entry that got a channel.
        var numbers: [String: Int]
        /// The remembered map after this build.
        var map: [String: Int]
        /// Entries switched on that got no number (the block is full).
        var skipped: Int
    }

    static func assign(_ entries: [Entry], map stored: [String: Int], base: Int, capacity: Int) -> Result {
        let range = base..<(base + capacity)
        var map = stored.filter { range.contains($0.value) }

        func alphabetical(_ a: Entry, _ b: Entry) -> Bool {
            a.name != b.name ? a.name < b.name : a.key < b.key
        }
        let ordered = entries.sorted(by: alphabetical)
        let poolKeys = Set(entries.map(\.key))

        // 1. Take over a former found collection's number (a merge keeps the survivor's).
        for e in ordered where map[e.key] == nil && !e.inherits.isEmpty {
            if let n = e.inherits.compactMap({ map[$0] }).first {
                map[e.key] = n
            }
            for k in e.inherits where !poolKeys.contains(k) { map[k] = nil }
        }

        // 2. Remembered numbers stay; two keys on one number (a bad sync) keep the first A to Z.
        var numbers: [String: Int] = [:]
        var taken = Set<Int>()
        var fresh: [Entry] = []
        for e in ordered {
            if let n = map[e.key], !taken.contains(n) {
                numbers[e.key] = n
                taken.insert(n)
            } else {
                map[e.key] = nil
                fresh.append(e)
            }
        }

        // 3. New ones take free numbers; numbers remembered for channels that are off are given back when needed.
        var free = range.filter { n in !taken.contains(n) && !map.values.contains(n) }
        if fresh.count > free.count {
            let reclaimable = map.filter { !poolKeys.contains($0.key) }.sorted { $0.value < $1.value }
            for (key, n) in reclaimable.prefix(fresh.count - free.count) {
                map[key] = nil
                free.append(n)
            }
            free.sort()
        }
        var chosen = fresh
        if fresh.count > free.count {
            chosen = Array(fresh.sorted { a, b in a.films != b.films ? a.films > b.films : alphabetical(a, b) }
                .prefix(free.count)).sorted(by: alphabetical)
        }
        for (e, n) in zip(chosen, free) {
            numbers[e.key] = n
            map[e.key] = n
        }
        return Result(numbers: numbers, map: map, skipped: fresh.count - chosen.count)
    }

    // MARK: - Storage

    /// `["c:12=311", "f:dict:STAR WARS=310"]`, sorted, the shape iCloud sync carries as a string set.
    static func encode(_ map: [String: Int]) -> [String] {
        map.map { "\($0.key)=\($0.value)" }.sorted()
    }

    /// Reads `encode`'s strings; anything unreadable is dropped. Split at the last `=`, so a key may hold one.
    static func decode(_ strings: [String]) -> [String: Int] {
        var map: [String: Int] = [:]
        for s in strings {
            guard let eq = s.lastIndex(of: "="), let n = Int(s[s.index(after: eq)...]) else { continue }
            let key = String(s[..<eq])
            guard !key.isEmpty else { continue }
            map[key] = n
        }
        return map
    }

    /// Joins the map another TV synced with this TV's: the incoming one wins a key both hold; a key only this TV
    /// holds stays unless its number is taken in the incoming map (it is then numbered again at the next build).
    static func merge(incoming: [String: Int], local: [String: Int]) -> [String: Int] {
        var out = incoming
        let used = Set(incoming.values)
        for (key, n) in local where out[key] == nil && !used.contains(n) {
            out[key] = n
        }
        return out
    }
}
