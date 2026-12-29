package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * I-165: a Plex ratingKey is only unique on its own server, so two servers in one guide share many. The schedule named a title by its
 * ratingKey alone, so a stored day came back with the other server's title (and slot length) and a title that aired yesterday on one
 * server kept the same-numbered title of the other off the air. A title is now named by its server and ratingKey (`MediaItem.id`),
 * as the Apple TV's compositeID and the web engine's itemID. The web fixed the same bug in #397.
 */
class TwoServerIdsTest {
    private val ny = ZoneId.of("America/New_York")
    private val day0 = LocalDateTime.of(2026, 12, 7, 12, 0).atZone(ny).toInstant().toEpochMilli()
    private fun dayMs(n: Int) = day0 + n * 86_400_000L

    private fun film(server: String?, key: String, title: String, minutes: Int) =
        MediaItem(key, title, "movie", minutes, 0, serverID = server, serverUrl = server?.let { "http://$it" })

    /** Server A's films 1..n (90 to 102 minutes) and server B's, which share every number (120 to 132 minutes): different titles under one ratingKey. */
    private fun twoServers(n: Int = 30, minutesA: Int = 90, minutesB: Int = 120, stepA: Int = 3): List<MediaItem> =
        (1..n).map { film("srvA", "$it", "A film $it", minutesA + (it % 5) * stepA) } +
            (1..n).map { film("srvB", "$it", "B film $it", minutesB + (it % 5) * 3) }

    /** The same films with B's numbers made their own and no server, so nothing collides: what every day should come to. */
    private fun apart(pool: List<MediaItem>) =
        pool.map { if (it.serverID == "srvB") it.copy(ratingKey = "b${it.ratingKey}", serverID = null, serverUrl = null) else it.copy(serverID = null, serverUrl = null) }

    private fun engine(store: ManifestStore = InMemoryManifestStore(), rotation: Boolean = false) =
        DailyManifest(ny, store).also { it.filmRotation = rotation; it.sameDayRule = rotation }

    private fun days(pool: List<MediaItem>, n: Int, store: ManifestStore = InMemoryManifestStore(), sk: String = "k", rotation: Boolean = false): List<List<Triple<String, Long, Long>>> {
        val m = engine(store, rotation)
        val channel = ScheduleChannel(7)
        m.setLineup { listOf(channel to pool) }
        return (0 until n).map { d -> m.getManifestBlocks(channel, pool, dayMs(d), sk).map { Triple(it.item.title, it.startSec, it.endSec) } }
    }

    @Test fun aStoredDayComesBackWithTheTitlesAndLengthsThatWerePacked() {
        val pool = twoServers()
        val store = InMemoryManifestStore()
        val packed = days(pool, 1, store).single()
        assertTrue(packed.isNotEmpty())
        // A new engine on the same store reads the stored day back instead of packing it.
        val read = days(pool, 1, store).single()
        assertEquals(packed, read)
        // Every block is as long as the title it names: a title the stored number resolved to the other server's has its slot length.
        val length = pool.associate { it.title to it.slotSeconds.toLong() }
        for ((title, start, end) in read) assertEquals("$title's slot", length[title], end - start)
        // Both servers are on the air.
        assertTrue(read.any { it.first.startsWith("A ") } && read.any { it.first.startsWith("B ") })
    }

    @Test fun aTitleThatAiredYesterdayKeepsOnlyItselfOffTheAirNotTheSameNumberedTitleOfAnotherServer() {
        // Yesterday three of server A's films aired (numbers 7, 1 and 2). Today the pool is five more titles that did not, among them
        // server B's 7 and 2, which share a number with two that did, and three that did. The day starts with every title that did not air
        // yesterday, once each, so the first five blocks are those five: B's 7 and 2 are not "aired yesterday" because A's were.
        fun f(server: String, key: String) = film(server, key, "${server.last()} film $key", 90)
        val aired = listOf(f("srvA", "7"), f("srvA", "1"), f("srvA", "2"))
        val today = aired + listOf(f("srvB", "7"), f("srvB", "2"), f("srvB", "3"), f("srvA", "4"), f("srvB", "6"))
        val store = InMemoryManifestStore()
        val m = engine(store)
        val channel = ScheduleChannel(7)
        m.setLineup { listOf(channel to aired) }
        m.getManifestBlocks(channel, aired, dayMs(0), "k")
        m.setLineup { listOf(channel to today) }
        val day1 = m.getManifestBlocks(channel, today, dayMs(1), "k").map { it.item.title }
        assertEquals(setOf("B film 7", "B film 2", "B film 3", "A film 4", "B film 6"), day1.take(5).toSet())
    }

    private fun bare(pool: List<MediaItem>) = pool.map { it.copy(serverID = null, serverUrl = null) }

    @Test fun aDayStoredWithBareRatingKeysIsReadUnderTheIdsOfOneServer() {
        // What release 19 and before stored (bare ratingKeys) read by a pool whose items carry their server's id: the day is the same day.
        val one = (1..40).map { film("srvA", "$it", "A film $it", 100 + it % 5) }
        val store = InMemoryManifestStore()
        val packedBare = days(bare(one), 1, store).single()
        val readUnderIds = days(one, 1, store).single()
        assertEquals(packedBare, readUnderIds)
    }

    @Test fun yesterdayStoredWithBareKeysStillKeepsThoseTitlesOffToday() {
        val one = (1..40).map { film("srvA", "$it", "A film $it", 170 + it % 5) }
        // Day 0 is stored the way the build before stored it (bare keys); day 1 is packed after the update, by items with server ids.
        val store = InMemoryManifestStore()
        days(bare(one), 1, store)
        val m = engine(store)
        val channel = ScheduleChannel(7)
        m.setLineup { listOf(channel to one) }
        val day1 = m.getManifestBlocks(channel, one, dayMs(1), "k").map { Triple(it.item.title, it.startSec, it.endSec) }
        val controlStore = InMemoryManifestStore()
        val control = days(bare(one), 2, controlStore).last()
        assertEquals("the same day as when nothing was ever stored differently", control, day1)
        val day0 = days(bare(one), 1, controlStore).single().map { it.first }.toSet()
        assertTrue("a title that aired yesterday is not first on the air today: ${day1.first().first}", day1.first().first !in day0 || day0.size == one.size)
    }

    @Test fun otherChannelsAreAskedByServerAndRatingKey() {
        val o = DailyManifest.Occupancy()
        o.add(1, "srvA:5", 0, 3600, false)
        assertEquals(3600L, o.overlap("srvA:5", 0, 3600, 2, false))
        assertEquals("the other server's title with the same number is not on", 0L, o.overlap("srvB:5", 0, 3600, 2, false))
        assertEquals("a bare key is not either server's title", 0L, o.overlap("5", 0, 3600, 2, false))
    }

    @Test fun aTitleOnAnotherChannelMakesOnlyItselfWaitNotTheSameNumberedTitleOfAnotherServer() {
        val a5 = film("srvA", "5", "A 5", 90); val b5 = film("srvB", "5", "B 5", 90); val x = film("srvB", "9", "B 9", 90)
        val o = DailyManifest.Occupancy()
        o.add(2, a5.id, 0, 6_000, false)
        val pick = engine().pickCandidate(listOf(a5, b5, x), 0, { 5_400L }, o, 1, null, mustFit = false, skipGated = false)
        assertEquals("A's 5 is on elsewhere, B's 5 is a title of its own and next in line", 1, pick)
    }

    @Test fun theNaturalEndAndTheGuideNameATitleByItsId() {
        val a = film("srvA", "5", "A", 100); val b = film("srvB", "5", "B", 100)
        // The programme that ended is A; the guide has moved on to B, which has A's number.
        val picked = NaturalEnd.pick(a.id, Pick(b, 0), Pick(b, 30))
        assertEquals(30L, picked!!.seekSeconds)
        // The guide still has A on: nothing moved.
        assertEquals(0L, NaturalEnd.pick(a.id, Pick(b, 0), Pick(a, 30))!!.seekSeconds)
    }

    @Test fun aPoolFromOneServerKeepsItsFingerprintAndSeveralServersChangeIt() {
        val one = (1..20).map { film("srvA", "$it", "A film $it", 100) }
        assertEquals("one server: the fingerprint is the bare keys', so a stored day is kept", DailyManifest.poolFingerprint(bare(one)), DailyManifest.poolFingerprint(one))
        val two = twoServers(20)
        val apartTwo = apart(two)
        assertTrue("two servers: the ids are in it", DailyManifest.poolFingerprint(two) != DailyManifest.poolFingerprint(two.map { it.copy(serverID = "srvA") }))
        assertEquals(40, two.map { it.id }.toSet().size)
        assertEquals(40, apartTwo.map { it.id }.toSet().size)
    }

    @Test fun aPoolsSlicesDoNotChangeWithServerIds() {
        val two = (1..60).map { film(if (it % 2 == 0) "srvA" else "srvB", "$it", "Film $it", 100 + it % 7) }
        val with = FilmRotation.slices(two, 11)!!.slicesById().mapKeys { it.key.substringAfter(':') }
        val without = FilmRotation.slices(bare(two), 11)!!.slicesById()
        assertEquals(without, with)
    }
}
