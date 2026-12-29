package com.muellhaus.nostalgex.engine

import java.time.ZoneId

/**
 * FILM ROTATION (I-158). A channel of films offers its films a slice a day, so alone on the guide none comes back within
 * L-1 days. A promise about the order the channel offers, not about the guide: a few films skip a cycle, a film added to or
 * removed from the pool can move every slice boundary after it, and a channel that is not left alone (FRESH, the premiere
 * channels, the holiday channels) gets no real guarantee. The same-day rule (DailyManifest.pickCandidate) keeps channels
 * that share films from airing one the same day.
 *
 * A port of the algorithm in the comment above `rotationHash` in scripts/nostalgex-daily-manifest.js, which the Apple TV's
 * FilmRotation.swift follows, held to the same answers by scripts/film-rotation-golden.json (FilmRotationGoldenTest) and
 * the film-rotation cases of scripts/schedule-parity-golden.json. All whole numbers, 64-bit wherever one is made: `h * 257 + c`,
 * the splitmix64 steps and `cum * L` all pass 32 bits. A shift is an unsigned shift. Text is hashed by its UTF-16 code units,
 * which is what a Kotlin String is made of (a character outside the BMP is its two surrogates, each one a unit).
 *
 * - Applies when the pool has 2 or more items and every item with a duration above 0 is a film (`movie`, music videos too: they
 *   are `movie` items). One episode with a duration leaves the channel as it was.
 * - `hash(s)`: h = 7; for each code unit c of s, h = (h * 257 + c) mod 2147483647.
 * - `scramble(s)`: splitmix64(hash(s)) >> 33, unsigned, a 31-bit number.
 * 1. Items are grouped: a film with a sequel mark goes with the other parts of its story, key text "<channelId>|#<story>";
 *    every other item is a group of its own, key text "<channelId>|<itemID>".
 * 2. Groups sorted by (scramble(key text), the pool index of the group's first item); inside a group the pool's order.
 * 3. total = the sum of duration * 60 (whole minutes, never the exact seconds); L = max(1, total / 86400). L = 1 leaves the
 *    channel as it was.
 * 4. Walking the groups with cum = the seconds before the group: every item of it is in slice cum * L / total.
 * 5. An item is due ((slice - day) mod L + L) mod L days on, day = [rotationDayNumber] (the local calendar date), so today's
 *    slice is due 0, tomorrow's due 1.
 * 6. The day's order (the daily shuffle) is cut into L stacks by due and joined, due 0 first, each stack in the daily
 *    shuffle's order, so inside a slice the order still changes every day.
 *
 * Nothing is stored: the slices depend on the pool.
 */
object FilmRotation {
    private const val MODULUS = 2_147_483_647L

    fun hash(text: String): Long {
        var h = 7L
        for (c in text) h = (h * 257 + c.code) % MODULUS
        return h
    }

    /** `hash(prefix + text)` from `hash(prefix)`: the hash reads one code unit at a time, so it carries on from where the prefix left it. */
    private fun hash(continuing: Long, text: String): Long {
        var h = continuing
        for (c in text) h = (h * 257 + c.code) % MODULUS
        return h
    }

    private fun scrambled(h: Long): Long = (DailyManifest.splitmix64Of(h.toULong()) shr 33).toLong()

    fun scramble(text: String): Long = scrambled(hash(text))

    /** An item's id in the web engine's sense: "<serverID>:<ratingKey>", or the ratingKey alone when there is no serverID or it is empty. */
    fun itemId(item: MediaItem): String = item.serverID?.takeIf { it.isNotEmpty() }?.let { "$it:${item.ratingKey}" } ?: item.ratingKey

    /**
     * Days since 1970-01-01 of the local calendar date of `dayStartSec` (the day's local midnight): year, month and day read in
     * the viewer's zone, then counted as if UTC, so every date is its own number, also where the clocks change.
     * `DailyManifest.localDayNumber` floors the UTC instant of local midnight, which gives London's 2027-03-28 and 29 one number;
     * the daily shuffle's seeds keep using it as they were. java.time's LocalDate is always the Gregorian (ISO) date, whatever
     * calendar the device is set to.
     */
    fun rotationDayNumber(dayStartSec: Long, zone: ZoneId): Long =
        java.time.Instant.ofEpochSecond(dayStartSec).atZone(zone).toLocalDate().toEpochDay()

    /** The slices of a pool rotation applies to: item id to slice, and L (more than 1). */
    class Slices(val byId: HashMap<String, Int>, val count: Int) {
        /** How many days from `day` the slice of `item` comes up: 0 today, 1 tomorrow. A film with no slice is in slice 0. */
        fun due(item: MediaItem, day: Long): Int = due(byId[itemId(item)] ?: 0, day, count)
    }

    /** The rotation test: 2 or more items, and every item with a duration above 0 is a film (music videos included). The same test decides which channels the same-day rule applies to, short pools (L = 1) too. */
    fun isFilmOnlyPool(pool: List<MediaItem>): Boolean = pool.size >= 2 && pool.all { it.duration <= 0 || it.type == "movie" }

    private class Group(val key: Long, val first: Int) {
        val members = ArrayList<MediaItem>(1)
        var seconds = 0L
    }

    /** The slices of a pool rotation applies to, or null when it does not (not films only, or under two days of films). */
    fun slices(pool: List<MediaItem>, channelId: Int): Slices? {
        if (!isFilmOnlyPool(pool)) return null
        // scramble("<channelId>|..."), the prefix hashed once for the pool.
        val prefix = hash("$channelId|")
        val byText = HashMap<String, Group>()
        val groups = ArrayList<Group>()
        for ((index, item) in pool.withIndex()) {
            val mark = DailyManifest.sequelMark(item)
            val text = if (mark != null) "#" + mark.base else itemId(item)
            val group = byText.getOrPut(text) { Group(scrambled(hash(prefix, text)), index).also { groups.add(it) } }
            group.members.add(item)
            group.seconds += item.duration.toLong() * 60
        }
        groups.sortWith(compareBy<Group>({ it.key }, { it.first }))
        var total = 0L
        for (g in groups) total += g.seconds
        val count = maxOf(1L, total / 86_400L)
        if (total <= 0 || count <= 1) return null
        val byId = HashMap<String, Int>(pool.size * 2)
        var cum = 0L
        for (g in groups) {
            val slice = (cum * count / total).toInt()
            for (item in g.members) byId[itemId(item)] = slice
            cum += g.seconds
        }
        return Slices(byId, count.toInt())
    }

    /** How many days from `day` a slice comes up: 0 today, 1 tomorrow. */
    fun due(slice: Int, day: Long, count: Int): Int = Math.floorMod(slice - day, count.toLong()).toInt()

    /** `ordered` (the day's order) cut by `slices`: today's slice first, then tomorrow's, and so on; unchanged when `slices` is null. */
    fun rotate(ordered: List<MediaItem>, slices: Slices?, day: Long): List<MediaItem> {
        if (ordered.size < 2 || slices == null) return ordered
        val stacks = List(slices.count) { ArrayList<MediaItem>() }
        for (item in ordered) stacks[slices.due(item, day)].add(item)
        val out = ArrayList<MediaItem>(ordered.size)
        for (s in stacks) out.addAll(s)
        return out
    }
}
