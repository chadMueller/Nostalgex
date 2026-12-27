package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId

/**
 * Lineup.build filters a slice of the library at a time and lets go of each slice's item facts (I-153). A pool is per item,
 * so every channel's pool must be exactly what one pass over the whole library gives, in the same order, with a library
 * several slices long.
 */
class SlicedLineupFilterTest {
    private val repoRoot = File(System.getProperty("nostalgex.repoRoot") ?: "..")
    private fun read(path: String) = Json.parseToJsonElement(repoRoot.resolve(path).readText()).jsonObject
    private val config = ChannelConfig(read("channels.json"))
    private val memberships = read("channels-memberships.json")

    private val genres = listOf("Comedy", "Drama", "Action", "Adventure", "Thriller", "Romance", "Crime", "Science Fiction", "Family", "Fantasy", "Horror", "Animation", "Documentary")
    private val keywords = listOf("heist", "road trip", "space", "murder", "sitcom", "time travel", "christmas", "friendship")
    private val networks = listOf("BBC One", "NBC", "HBO", "Channel 4", "ABC")

    /** 9,000 items: movies and episodes with enrichment, summaries and mixed-case titles, so every kind of rule has something to read. */
    private fun library(n: Int): List<MediaItem> = List(n) { i ->
        val episode = i % 5 < 2
        MediaItem(
            ratingKey = "k$i", title = "Title Number $i", type = if (episode) "episode" else "movie", duration = 22 + i % 110,
            addedAt = 1_600_000_000L + i * 1_000L, episodeTitle = if (episode) "Episode $i Of The Night" else null,
            summary = "A Summary For Item $i about a night in the city", year = 1950 + i % 75, originallyAvailableAt = "20${10 + i % 15}-0${1 + i % 9}-1${i % 9}",
            contentRating = listOf("G", "PG", "PG-13", "R", "TV-PG", "TV-14", "TV-MA")[i % 7],
            genres = listOf(genres[i % genres.size], genres[(i * 7 + 3) % genres.size]),
            rating = (i % 100) / 10.0, viewCount = i % 4, studio = "Studio ${i % 17}", librarySource = if (episode) "tv" else "movie",
            enrichment = Enrichment(
                keywords = listOf(keywords[i % keywords.size], keywords[(i * 3 + 1) % keywords.size]),
                productionCompanies = listOf("Company ${i % 23}"), networks = if (episode) listOf(networks[i % networks.size]) else emptyList(),
                tmdbGenres = listOf(genres[(i * 5) % genres.size]), imdbRating = 4.0 + (i % 60) / 10.0, imdbVotes = (i % 50) * 10_000.0,
            ),
        )
    }

    @Test
    fun everyChannelGetsTheSamePoolFromSlicesAsFromOnePass() {
        val items = library(9_000)
        val lineup = Lineup(config, memberships, DailyManifest(ZoneId.of("America/New_York"), InMemoryManifestStore()), "test", "plex")
        lineup.build(items, config.bundles.map { it.id }.toSet())
        val whole = ChannelFilter.Options(memberships, config.exclusiveRules, "plex").also { it.prepare(items) }
        var compared = 0
        for (ch in lineup.channels) {
            val def = config.channels.firstOrNull { it.id == ch.id } ?: continue
            val expected = ChannelFilter.filterPool(items, ChannelFilter.Channel(def.id, def.rules, def.category), whole)
            assertEquals("channel ${ch.id}", expected.map { it.ratingKey }, ch.pool.map { it.ratingKey })
            compared++
        }
        assertTrue("compared $compared channels", compared > 20)
    }

    @Test
    fun factsLetGoOfAreWorkedOutAgain() {
        val items = library(600)
        val o = ChannelFilter.Options(memberships, config.exclusiveRules, "plex")
        val def = config.channels.first { it.rules != null }
        val ch = ChannelFilter.Channel(def.id, def.rules, def.category)
        o.prepare(items)
        val before = ChannelFilter.filterPool(items, ch, o)
        o.forget(items)
        assertEquals(before.map { it.ratingKey }, ChannelFilter.filterPool(items, ch, o).map { it.ratingKey })
    }
}
