package com.muellhaus.nostalgex.engine

/**
 * Static franchise channel numbers (Chad, 2026-12-08: "we should impose static real numbers").
 *
 * The franchise pool (found franchises and the server's franchise collections, CH 311-399) used to be numbered A to Z on
 * every build, so switching one on moved every channel after it. Now each channel keeps the number it was first given,
 * remembered by its pool key (`f:dict:STAR WARS`, `f:tmdb:2806`, `c:<collection id>`):
 *
 * - A channel with a remembered number keeps it. Switching one off, or a library losing one, leaves a gap; the rest
 *   never move. Switched back on, it gets its old number back.
 * - A new one takes the lowest free number from CH 311 (CH 310 is the stock ROCKY). Free means held by nothing on now
 *   and remembered for nothing. Several new ones at once are numbered A to Z, so a first build, or an install from
 *   before this (the migration), comes out exactly as the old A to Z numbering did and freezes it.
 * - A curated franchise that took over found collections keeps the number of the first of them that had one.
 * - When every number is held, numbers remembered for channels that are not on now are given back, lowest first. Past
 *   that, the most films stay, then the name.
 *
 * Ported from `assignStickyNumbers` in scripts/nostalgex-collections.js and FranchiseNumbering.swift;
 * `stickyNumbers`, `numberMapMerges` and `numberMapStrings` in scripts/franchise-golden.json pin all three.
 */
object FranchiseNumbering {
    /** The Apple TV's key (PreferenceSync.franchiseNumbersKey). */
    const val STORAGE_KEY = "nostalgex_franchise_numbers"

    /** One pool entry: its key, name, film count and the pool keys whose number it may take over. */
    data class Entry(val key: String, val name: String, val films: Int, val inherits: List<String> = emptyList())

    class Result(
        /** Pool key to number, for every entry that got a channel. */
        val numbers: Map<String, Int>,
        /** The remembered map after this build. */
        val map: Map<String, Int>,
        /** Entries switched on that got no number (the block is full). */
        val skipped: Int,
    )

    fun assign(entries: List<Entry>, stored: Map<String, Int>, base: Int, capacity: Int): Result {
        val end = base + capacity
        val map = LinkedHashMap<String, Int>()
        for ((k, n) in stored) if (n >= base && n < end) map[k] = n
        val alphabetical = Comparator<Entry> { a, b ->
            Collections.compareStrings(a.name, b.name).takeIf { it != 0 } ?: Collections.compareStrings(a.key, b.key)
        }
        val ordered = entries.sortedWith(alphabetical)
        val poolKeys = entries.mapTo(HashSet()) { it.key }

        // 1. Take over a former found collection's number (a merge keeps the survivor's).
        for (e in ordered) {
            if (e.key in map || e.inherits.isEmpty()) continue
            e.inherits.firstOrNull { it in map }?.let { map[e.key] = map.getValue(it) }
            for (k in e.inherits) if (k !in poolKeys) map.remove(k)
        }

        // 2. Remembered numbers stay; two keys on one number (a bad sync) keep the first A to Z.
        val numbers = LinkedHashMap<String, Int>()
        val taken = HashSet<Int>()
        val fresh = ArrayList<Entry>()
        for (e in ordered) {
            val n = map[e.key]
            if (n != null && n !in taken) {
                numbers[e.key] = n
                taken.add(n)
            } else {
                map.remove(e.key)
                fresh.add(e)
            }
        }

        // 3. New ones take free numbers; numbers remembered for channels that are off are given back when needed.
        val held = map.values.toHashSet()
        val free = ArrayList<Int>()
        for (n in base until end) if (n !in taken && n !in held) free.add(n)
        if (fresh.size > free.size) {
            val reclaimable = map.entries.filter { it.key !in poolKeys }.sortedBy { it.value }
            for ((k, n) in reclaimable.take(fresh.size - free.size)) {
                map.remove(k)
                free.add(n)
            }
            free.sort()
        }
        var chosen: List<Entry> = fresh
        if (fresh.size > free.size) {
            chosen = fresh
                .sortedWith { a, b -> if (a.films != b.films) b.films.compareTo(a.films) else alphabetical.compare(a, b) }
                .take(free.size)
                .sortedWith(alphabetical)
        }
        chosen.forEachIndexed { i, e ->
            numbers[e.key] = free[i]
            map[e.key] = free[i]
        }
        val sortedMap = LinkedHashMap<String, Int>()
        for (k in map.keys.sortedWith { a, b -> Collections.compareStrings(a, b) }) sortedMap[k] = map.getValue(k)
        return Result(numbers, sortedMap, fresh.size - chosen.size)
    }

    // MARK: - Storage

    /** `["c:12=311", "f:dict:STAR WARS=310"]`, sorted, the shape the synced string set carries. */
    fun encode(map: Map<String, Int>): List<String> =
        map.map { (k, n) -> "$k=$n" }.sortedWith { a, b -> Collections.compareStrings(a, b) }

    private val INT = Regex("-?\\d+")

    /** Reads [encode]'s strings; anything unreadable is dropped. Split at the last `=`, so a key may hold one. */
    fun decode(strings: Collection<String>): Map<String, Int> {
        val out = LinkedHashMap<String, Int>()
        for (s in strings) {
            val eq = s.lastIndexOf('=')
            if (eq <= 0) continue
            val tail = s.substring(eq + 1)
            if (!INT.matches(tail)) continue
            out[s.substring(0, eq)] = tail.toIntOrNull() ?: continue
        }
        return out
    }

    /**
     * Joins the map another TV synced with this TV's: the incoming one wins a key both hold; a key only
     * this TV holds stays unless its number is taken in the incoming map (it is then numbered again at
     * the next build).
     */
    fun merge(incoming: Map<String, Int>, local: Map<String, Int>): Map<String, Int> {
        val out = LinkedHashMap(incoming)
        val used = incoming.values.toHashSet()
        for ((k, n) in local) if (k !in out && n !in used) out[k] = n
        return out
    }
}
