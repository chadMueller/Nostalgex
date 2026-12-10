package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/**
 * Bot review on #363, ported from the Apple TV's 1.0.36 (`keepingOnlyWhatHadAChannel`, commit c0f7af36): the first build after
 * the update (`keepAll`) keeps every franchise on the gate it was built under, and freezes the numbers of what it built. Up to
 * release 17 a franchise with no stock channel needed 3 films. A small curated one (one Star Trek film and four episodes of one
 * show, 5 hours) never had a channel then, and is under the 12 hours a new channel needs now. The former-defaults freeze writes
 * STAR TREK down as on, so the first build must not give it a channel, or its number would keep it for good.
 */
class FranchiseFirstBuildKeepsOnlyWhatHadAChannelTest {
    private val repoRoot = File(System.getProperty("nostalgex.repoRoot") ?: "..")
    private val definitions = FranchiseBuilder.parseDefinitions(repoRoot.resolve("franchises.json").readText())
    private val classics = listOf(100, 101, 102, 103, 104, 105, 106)

    private fun trekFilm(key: String, minutes: Int) = MediaItem(
        ratingKey = key, title = "Star Trek $key", type = "movie", duration = minutes, librarySource = "movie", serverUrl = "srv",
        enrichment = Enrichment(franchiseID = 151.0, franchiseName = "Star Trek: The Original Series Collection"),
    )

    private fun picard(n: Int) = MediaItem(
        ratingKey = "pic$n", title = "Star Trek: Picard", type = "episode", duration = 45, librarySource = "tv", serverUrl = "srv", year = 2020,
    )

    private fun build(items: List<MediaItem>, keepAll: Boolean, numberMap: Map<String, Int> = emptyMap()) = FranchiseLineup.build(
        definitions, true, setOf("dict:STAR TREK"), emptySet(), items, emptyList(), classics, null, emptyList(), null,
        numberMap = numberMap, keepAll = keepAll,
    )

    @Test fun theFirstBuildNeverKeepsASmallFranchiseThatHadNoChannel() {
        val small = listOf(trekFilm("st1", 130)) + (1..4).map(::picard)
        val first = build(small, keepAll = true)
        assertNull("no number: it never had a channel", first.numberMap["f:dict:STAR TREK"])
        assertEquals(emptyList<String>(), first.channels.map { it.name })
        // And from then on the 12 hour rule keeps it off.
        val later = build(small, keepAll = false, numberMap = first.numberMap)
        assertEquals(emptyList<String>(), later.channels.map { it.name })
    }

    @Test fun theControlThreeFilmsHadAChannelSoTheFirstBuildKeepsItHoweverShort() {
        val three = (1..3).map { trekFilm("st$it", 110) }   // 5.5 hours: under 12, but 3 films had a channel
        val first = build(three, keepAll = true)
        assertEquals(311, first.numberMap["f:dict:STAR TREK"])
        val later = build(three, keepAll = false, numberMap = first.numberMap)
        assertEquals(listOf("STAR TREK"), later.channels.map { it.name })
    }

    @Test fun aSmallFranchiseThatMakes12HoursIsStillBuiltOnTheFirstBuild() {
        // One film and enough episodes for 12 hours: a new channel today, as on any later build.
        val long = listOf(trekFilm("st1", 130)) + (1..16).map(::picard)   // 130 + 720 minutes
        val first = build(long, keepAll = true)
        assertEquals(311, first.numberMap["f:dict:STAR TREK"])
    }
}
