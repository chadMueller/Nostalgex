package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

/**
 * The #332 weather fixes (N-087), ported from the Apple TV's WeatherPlaceSearchTests and the web tuner's
 * scripts/nostalgex-weather-smoke.mjs (sections 4b and 4c), which are the reference: a place list that fails to
 * load is not remembered (only a real 404 is), place search gives up to 36 matches, and a place with no radar
 * coverage plays a loop of CURRENT, TODAY and 5-DAY with no radar slide.
 */
class WeatherPlaceAndLoopTest {
    private val fakeMeta = """{"tz":["UTC"],"postcodes":["US"],"split":[]}"""

    /** `n` codes that begin with 902, in file order, as the shard rows read: code, name, region, lat, lon, zone index. */
    private fun fakeRows(n: Int) = (0 until n).map { i -> """["902${i + 10}","Place $i","CA",34.1,-118.4,0]""" }

    private fun shard(rows: List<String>) = rows.joinToString(",", "[", "]")

    /** A loader over a map of path to JSON text, counting each path's calls; `fail(path, n)` says whether call n (from 1) throws. */
    private class Loader(val files: Map<String, String>, val fail: (String, Int) -> Boolean = { _, _ -> false }) {
        val calls = HashMap<String, Int>()
        fun load(path: String): JsonElement? {
            val n = (calls[path] ?: 0) + 1
            calls[path] = n
            if (fail(path, n)) throw IOException("offline")
            return files[path]?.let { Json.parseToJsonElement(it) }
        }
    }

    // ── A place list that fails to load is not remembered ──

    @Test
    fun aLoadThatFailsOnceSucceedsOnTheNextSearch() {
        val io = Loader(mapOf("places/meta.json" to fakeMeta, "places/z/US/90.json" to shard(fakeRows(3)))) { path, n -> path == "places/meta.json" && n == 1 }
        val index = Weather.PlaceIndex(io::load)
        val first = index.search("90210")
        assertEquals(0, first.places.size)
        assertEquals("PLACE LIST NOT AVAILABLE", first.hint)
        assertEquals("the second search asks again and finds it", 1, index.search("90210").places.size)
        assertEquals(2, io.calls["places/meta.json"])
    }

    @Test
    fun aShardThatFailsOnceIsAskedAgainAndOneThatIsA404IsAskedOnce() {
        val io = Loader(mapOf("places/meta.json" to fakeMeta, "places/z/US/90.json" to shard(fakeRows(3)))) { path, n -> path == "places/z/US/90.json" && n == 1 }
        val index = Weather.PlaceIndex(io::load)
        assertEquals(0, index.search("90210").places.size)
        assertEquals(1, index.search("90210").places.size)
        assertEquals(2, io.calls["places/z/US/90.json"])
        assertEquals(0, index.search("55555").places.size)
        assertEquals(0, index.search("55555").places.size)
        assertEquals("a file that is not there (null) is remembered", 1, io.calls["places/z/US/55.json"])
        assertEquals("a file that loaded is kept", 1, io.calls["places/meta.json"])
    }

    @Test
    fun aListThatIsNotThereAtAllIsAskedOnceAndSaysSo() {
        val io = Loader(emptyMap())
        val index = Weather.PlaceIndex(io::load)
        assertEquals("PLACE LIST NOT AVAILABLE", index.search("toronto").hint)
        assertEquals("PLACE LIST NOT AVAILABLE", index.search("toronto").hint)
        assertEquals("a real 404 is asked once", 1, io.calls["places/meta.json"])
    }

    // ── 36 matches ──

    @Test
    fun thirtySixMatchesTheWholeCodeFirstThenLongerCodesInFileOrder() {
        assertEquals(36, Weather.MAX_RESULTS)
        // 40 codes that begin with 902, and the whole code 902 itself, last in the file.
        val rows = fakeRows(40) + """["902","The Whole Code","CA",34.1,-118.4,0]"""
        val io = Loader(mapOf("places/meta.json" to fakeMeta, "places/z/US/90.json" to shard(rows)))
        val found = Weather.PlaceIndex(io::load).search("902").places
        assertEquals(36, found.size)
        assertEquals("the whole code first", "902", found[0].code)
        assertEquals("then the rest in file order", (0 until 35).map { "902${it + 10}" }, found.drop(1).map { it.code })
    }

    // ── A place with no radar coverage ──

    private fun place(cc: String) = Weather.Place("X", "", cc, 45.0, -75.0, "UTC")

    @Test
    fun theFullLoopIsTheDefaultAndTheGoldenVectorsStand() {
        assertTrue(Weather.hasRadar(null))
        assertEquals(listOf("current", "today", "week", "radar"), Weather.activeScreens().map { it.id })
        assertEquals(65, Weather.loopSeconds())
        assertEquals("radar", Weather.screenAt(50_000).screen.id)
        assertEquals(3, Weather.screenAt(50_000, true).index)
    }

    @Test
    fun hasRadarFollowsTheRadarSources() {
        for (cc in listOf("US", "CA", "DE")) assertTrue(cc, Weather.hasRadar(place(cc)))
        for (cc in listOf("GB", "AU", "FR", "MX", "")) assertFalse(cc, Weather.hasRadar(place(cc)))
    }

    @Test
    fun withoutRadarTheLoopIsCurrentTodayAnd5DayFor45SecondsAndTheIndexCountsWithinIt() {
        assertEquals(listOf("current", "today", "week"), Weather.activeScreens(false).map { it.id })
        assertEquals(45, Weather.loopSeconds(false))
        // Seconds into the wall clock, the screen that is up, its index in the loop, and how far into it.
        class Case(val s: Double, val id: String, val index: Int, val elapsed: Double)
        for (c in listOf(
            Case(0.0, "current", 0, 0.0), Case(14.9, "current", 0, 14.9), Case(15.0, "today", 1, 0.0), Case(44.9, "week", 2, 14.9),
            Case(45.0, "current", 0, 0.0), Case(50.0, "current", 0, 5.0), Case(65.0, "today", 1, 5.0), Case(-1.0, "week", 2, 14.0),
        )) {
            val r = Weather.screenAt((c.s * 1000).toLong(), false)
            assertEquals("${c.s} s", c.id to c.index, r.screen.id to r.index)
            assertEquals("${c.s} s elapsed", c.elapsed, r.elapsed, 1e-9)
        }
        assertEquals("the shared loop is untouched", 4, Weather.SCREENS.size)
    }

    @Test
    fun theInfoPanelLineHasNoRadarForAPlaceWithoutIt() {
        assertTrue(Weather.loopSummary(place("CA")).contains("and radar"))
        assertTrue(Weather.loopSummary(null).contains("and radar"))
        val none = Weather.loopSummary(place("GB"))
        assertFalse(none, none.contains("radar", ignoreCase = true))
        assertTrue(none, none.contains("5-day forecast"))
        assertNotEquals(Weather.SUMMARY, none)
    }
}
