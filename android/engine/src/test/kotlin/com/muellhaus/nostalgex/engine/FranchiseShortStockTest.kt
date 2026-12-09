package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId

/**
 * A stock franchise whose pool in this library runs under 12 hours (720 minutes) stays listed in Settings, off by
 * default, with "<N> movies · under 12 hours" in place of its channel number. Only an explicit ON airs it, at its
 * usual stock number. Same rules on the Apple TV, the web tuner and the Roku.
 */
class FranchiseShortStockTest {
    private val repoRoot = File(System.getProperty("nostalgex.repoRoot") ?: "..")
    private fun read(path: String) = Json.parseToJsonElement(repoRoot.resolve(path).readText()).jsonObject
    private val config = ChannelConfig(read("channels.json"))
    private val memberships = read("channels-memberships.json")
    private val definitions = FranchiseBuilder.parseDefinitions(repoRoot.resolve("franchises.json").readText())
    private val bundles = setOf("nostalgex", "franchises")

    private fun films(count: Int, minutes: Int) = (1..count).map { i ->
        MediaItem(ratingKey = "sw$i", title = "Star Wars: Chapter $i", type = "movie", duration = minutes, librarySource = "movie", serverUrl = "srv")
    }

    /** Unrelated films so the guide has something besides the classic under test. */
    private fun filler() = (0 until 300).map { i ->
        MediaItem(ratingKey = "m$i", title = "Film $i", type = "movie", duration = 85 + i % 60, year = 1975 + i % 30,
            genres = listOf(listOf("Comedy", "Drama", "Action")[i % 3]), librarySource = "movie", serverUrl = "srv")
    }

    private fun lineup(
        items: List<MediaItem>, enabled: Set<String> = emptySet(), disabled: Set<String> = emptySet(), frozen: Set<String> = emptySet(),
    ): Lineup {
        val l = Lineup(config, memberships, DailyManifest(ZoneId.of("America/New_York"), InMemoryManifestStore()), "test", "plex", definitions)
        l.franchiseChoices = Lineup.FranchiseChoices(enabledFranchises = enabled, disabledFranchises = disabled, frozenFranchises = frozen)
        l.build(items, bundles)
        return l
    }

    private fun Lineup.starWarsRow() = franchises!!.rows.first { it.id == "dict:STAR WARS" }
    private fun Lineup.onTheGuide() = channels.any { it.number == 300 }

    @Test fun aShortClassicIsListedOffWithItsRuntimeNoteAndNoNumber() {
        val l = lineup(filler() + films(3, 100))
        val row = l.starWarsRow()
        assertFalse(row.enabled)
        assertTrue(row.underTwelveHours)
        assertEquals("3 movies · under 12 hours", row.subtitle)
        assertNull(row.detail)
        assertFalse("a short classic with no stored choice is off the guide", l.onTheGuide())
    }

    @Test fun oneFilmReadsInTheSingular() {
        // Straight at the franchise step: a classic with one film never gets a pool in a lineup (minItems 3).
        val result = FranchiseLineup.build(
            definitions, true, emptySet(), emptySet(), emptyList(),
            listOf(FranchiseLineup.Stock(100, 300, "STAR WARS", films(1, 100))), listOf(100, 101, 102, 103, 104, 105, 106), null, emptyList(), null,
        )
        val row = result.rows.first { it.id == "dict:STAR WARS" }
        assertEquals("1 movie · under 12 hours", row.subtitle)
        assertFalse(row.enabled)
    }

    @Test fun anExplicitOnAirsAShortClassicAtItsStockNumber() {
        val l = lineup(filler() + films(3, 100), enabled = setOf("dict:STAR WARS"))
        val row = l.starWarsRow()
        assertTrue(row.enabled)
        assertTrue(l.onTheGuide())
        assertEquals("STAR WARS", l.channels.first { it.number == 300 }.name)
        assertEquals("3 movies · under 12 hours", row.subtitle)
        assertEquals("the number shows once it is on, as it airs there", "CH 300", row.detail)
    }

    @Test fun anExplicitOffKeepsAShortClassicOff() {
        val l = lineup(filler() + films(3, 100), disabled = setOf("dict:STAR WARS"))
        assertFalse(l.starWarsRow().enabled)
        assertFalse(l.onTheGuide())
    }

    @Test fun theTwelveHourLineIsExactly720Minutes() {
        val under = lineup(filler() + films(3, 239) /* 717 */).starWarsRow()
        assertTrue(under.underTwelveHours)
        assertFalse(under.enabled)
        val exact = lineup(filler() + films(3, 240) /* 720 */, enabled = emptySet())
        val row = exact.starWarsRow()
        assertFalse(row.underTwelveHours)
        assertTrue("12 hours or more is on by default, as before", row.enabled)
        assertEquals("3 movies", row.subtitle)
        assertEquals("CH 300", row.detail)
        assertTrue(exact.onTheGuide())
    }

    @Test fun aLongClassicSwitchedOffStillLeaves() {
        val l = lineup(filler() + films(3, 240), disabled = setOf("dict:STAR WARS"))
        assertFalse(l.starWarsRow().enabled)
        assertFalse(l.onTheGuide())
    }

    /** Under minItems (3 films) the classic has no pool at all: its row is as it was before the 12 hour rule. */
    @Test fun aClassicUnderItsMinimumFilmsKeepsItsRowAsToday() {
        for (films in listOf(0, 2)) {
            val row = lineup(filler() + films(films, 100)).starWarsRow()
            assertFalse(row.underTwelveHours)
            assertTrue(row.enabled)
            assertEquals("None in your library yet", row.subtitle)
            assertEquals("CH 100", row.detail)  // as today: no pool, so the row shows the channel id
        }
    }

    @Test fun aFormerDefaultsFreezeWriteDoesNotSwitchAShortClassicOn() {
        val l = lineup(filler() + films(3, 100), enabled = setOf("dict:STAR WARS"), frozen = setOf("dict:STAR WARS"))
        assertFalse(l.starWarsRow().enabled)
        assertNull(l.starWarsRow().detail)
        assertFalse(l.onTheGuide())
    }

    /**
     * A new TV restores a backup made on a TV that had the update's freeze write STAR WARS on (under 12 hours here). The backup
     * carries the freeze record with the ON, so the classic stays off on the new TV too; without the record it would air.
     */
    @Test fun aRestoredFreezeRecordKeepsAShortClassicOffOnTheNewTv() {
        val backedUp = SyncedPreferences.pick(mapOf(
            "nostalgex_enabled_franchises" to setOf("dict:STAR WARS"),
            "nostalgex_franchise_freeze_on" to setOf("dict:STAR WARS"),
            "nostalgex_franchise_defaults_frozen" to true,
        ))
        @Suppress("UNCHECKED_CAST")
        val l = lineup(
            filler() + films(3, 100),
            enabled = backedUp["nostalgex_enabled_franchises"] as Set<String>,
            frozen = (backedUp["nostalgex_franchise_freeze_on"] as? Set<String>) ?: emptySet(),
        )
        assertFalse("the freeze's ON is still the freeze's after a restore", l.starWarsRow().enabled)
        assertFalse(l.onTheGuide())
    }

    @Test fun theViewersOwnToggleAfterTheFreezeDoesSwitchItOn() {
        // Prefs.frozenFranchises loses the id when the viewer toggles the row; the id stays in the enabled set.
        val l = lineup(filler() + films(3, 100), enabled = setOf("dict:STAR WARS"), frozen = emptySet())
        assertTrue(l.starWarsRow().enabled)
        assertTrue(l.onTheGuide())
    }

    @Test fun aFrozenIdOnALongClassicChangesNothing() {
        val l = lineup(filler() + films(3, 240), enabled = setOf("dict:STAR WARS"), frozen = setOf("dict:STAR WARS"))
        assertTrue(l.starWarsRow().enabled)
        assertTrue(l.onTheGuide())
    }

    @Test fun stockNumbersAndTheFoundFranchiseBlockDoNotMove() {
        val l = lineup(filler() + films(3, 100), enabled = setOf("dict:STAR WARS"))
        val classics = l.channels.filter { it.number in 300..310 }.map { it.number }
        assertEquals(listOf(300), classics)
        assertEquals(emptyList<Int>(), l.channels.filter { it.number >= Collections.FRANCHISE_NUMBER_BASE }.map { it.number })
    }

    // ── The former-defaults freeze (STAR TREK, 1.0.36) on a lineup where channels.json has the stock STAR TREK, CH 307 ──

    /** channels.json as it will be with the stock additions: STAR TREK (id 107) joins the FRANCHISES package at CH 307. */
    private fun withStockStarTrek(): ChannelConfig {
        val raw = read("channels.json")
        val template = raw["channels"]!!.jsonArray.map { it.jsonObject }.first { (it["id"] as JsonPrimitive).content == "106" }
        val trek = JsonObject(template + mapOf(
            "id" to JsonPrimitive(107), "name" to JsonPrimitive("STAR TREK"), "number" to JsonPrimitive(307),
            "rules" to JsonObject(mapOf("type" to JsonPrimitive("movie"), "titleContains" to JsonArray(listOf(JsonPrimitive("Star Trek"))))),
        ))
        val bundles = raw["bundles"]!!.jsonArray.map { b ->
            val o = b.jsonObject
            if ((o["id"] as JsonPrimitive).content != "franchises") o
            else JsonObject(o + ("channelIDs" to JsonArray(o["channelIDs"]!!.jsonArray + JsonPrimitive(107))))
        }
        return ChannelConfig(JsonObject(raw + mapOf("channels" to JsonArray(raw["channels"]!!.jsonArray + trek), "bundles" to JsonArray(bundles))))
    }

    private fun trekFilms(count: Int, minutes: Int) = (1..count).map { i ->
        MediaItem(ratingKey = "st$i", title = "Star Trek: Voyage $i", type = "movie", duration = minutes, librarySource = "movie", serverUrl = "srv")
    }

    private fun trekLineup(items: List<MediaItem>, enabled: Set<String>, frozen: Set<String>): Lineup {
        val l = Lineup(withStockStarTrek(), memberships, DailyManifest(ZoneId.of("America/New_York"), InMemoryManifestStore()), "test", "plex", definitions)
        l.franchiseChoices = Lineup.FranchiseChoices(enabledFranchises = enabled, frozenFranchises = frozen)
        l.build(items, bundles)
        return l
    }

    private fun Lineup.trekRow() = franchises!!.rows.first { it.id == "dict:STAR TREK" }
    private fun Lineup.trekOnTheGuide() = channels.any { it.number == 307 }
    private val trek = setOf("dict:STAR TREK")

    @Test fun aLongFrozenStarTrekStaysOn() {
        val l = trekLineup(filler() + trekFilms(3, 240), enabled = trek, frozen = trek)
        assertTrue(l.trekRow().enabled)
        assertFalse(l.trekRow().underTwelveHours)
        assertEquals("CH 307", l.trekRow().detail)
        assertTrue(l.trekOnTheGuide())
    }

    @Test fun aShortFrozenStarTrekStaysOff() {
        val l = trekLineup(filler() + trekFilms(3, 100), enabled = trek, frozen = trek)
        assertFalse(l.trekRow().enabled)
        assertEquals("3 movies · under 12 hours", l.trekRow().subtitle)
        assertNull(l.trekRow().detail)
        assertFalse(l.trekOnTheGuide())
    }

    @Test fun theViewersToggleTurnsAShortStarTrekOn() {
        // The toggle writes the id to the enabled set and takes it out of the freeze's record (AppModel.toggleFranchiseRow).
        val l = trekLineup(filler() + trekFilms(3, 100), enabled = trek, frozen = emptySet())
        assertTrue(l.trekRow().enabled)
        assertEquals("CH 307", l.trekRow().detail)
        assertTrue(l.trekOnTheGuide())
    }
}
