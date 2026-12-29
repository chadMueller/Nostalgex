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
 * several slices long, on every backend, with the manifest and the country rule in play, and with filter passes overlapping
 * on several threads as a package switch and the coverage line do.
 */
class SlicedLineupFilterTest {
    private val repoRoot = File(System.getProperty("nostalgex.repoRoot") ?: "..")
    private fun read(path: String) = Json.parseToJsonElement(repoRoot.resolve(path).readText()).jsonObject
    private val config = ChannelConfig(read("channels.json"))
    private val memberships = read("channels-memberships.json")

    private val genres = listOf("Comedy", "Drama", "Action", "Adventure", "Thriller", "Romance", "Crime", "Science Fiction", "Family", "Fantasy", "Horror", "Animation", "Documentary")
    private val keywords = listOf("heist", "road trip", "space", "murder", "sitcom", "time travel", "christmas", "friendship")
    private val networks = listOf("BBC One", "NBC", "HBO", "Channel 4", "ABC")

    private val manifestKeys = memberships.getValue("items").jsonObject.keys.toList()
    private val movieIds = manifestKeys.filter { it.startsWith("movie:") }.map { it.substringAfter(':').toLong() }
    private val tvIds = manifestKeys.filter { it.startsWith("tv:") }.map { it.substringAfter(':').toLong() }
    private val countryLists = listOf(listOf("United States"), listOf("United Kingdom"), listOf("France", "Germany"), listOf("Ireland"), listOf("Australia", "United States"), emptyList())

    /**
     * [n] items: movies and episodes with enrichment, summaries and mixed-case titles, so every kind of rule has something to read;
     * tmdb ids that the membership manifest knows (so its channels and exclusive claims fire) and some it does not; countries, so the
     * country rule's channels (the add-on THE TELLY) fill; and some Dolby Vision profile 5, which Emby leaves off every channel.
     */
    private fun library(n: Int): List<MediaItem> = List(n) { i ->
        val episode = i % 5 < 2
        MediaItem(
            ratingKey = "k$i", title = "Title Number $i", type = if (episode) "episode" else "movie", duration = 22 + i % 110,
            addedAt = 1_600_000_000L + i * 1_000L, episodeTitle = if (episode) "Episode $i Of The Night" else null,
            summary = "A Summary For Item $i about a night in the city", year = 1950 + i % 75, originallyAvailableAt = "20${10 + i % 15}-0${1 + i % 9}-1${i % 9}",
            contentRating = listOf("G", "PG", "PG-13", "R", "TV-PG", "TV-14", "TV-MA")[i % 7],
            genres = listOf(genres[i % genres.size], genres[(i * 7 + 3) % genres.size]),
            countries = countryLists[i % countryLists.size],
            tmdbID = when {
                i % 3 == 0 -> if (episode) tvIds[i / 3 % tvIds.size] else movieIds[i / 3 % movieIds.size]
                i % 3 == 1 -> 9_000_000L + i
                else -> null
            },
            doviProfile = if (i % 97 == 0) 5 else null,
            rating = (i % 100) / 10.0, viewCount = i % 4, studio = "Studio ${i % 17}", librarySource = if (episode) "tv" else "movie",
            enrichment = Enrichment(
                keywords = listOf(keywords[i % keywords.size], keywords[(i * 3 + 1) % keywords.size]),
                productionCompanies = listOf("Company ${i % 23}"), networks = if (episode) listOf(networks[i % networks.size]) else emptyList(),
                tmdbGenres = listOf(genres[(i * 5) % genres.size]), imdbRating = 4.0 + (i % 60) / 10.0, imdbVotes = (i % 50) * 10_000.0,
            ),
        )
    }

    private fun lineup(backend: String) = Lineup(config, memberships, DailyManifest(ZoneId.of("America/New_York"), InMemoryManifestStore()), "test", backend)

    /** What one pass over the whole library gives for a channel: the facts of every item held together, no slicing. */
    private fun unsliced(items: List<MediaItem>, backend: String): (ChannelConfig.StockChannel) -> List<String> {
        val whole = ChannelFilter.Options(memberships, config.exclusiveRules, backend).also { it.prepare(items) }
        return { def -> ChannelFilter.filterPool(items, ChannelFilter.Channel(def.id, def.rules, def.category), whole).map { it.ratingKey } }
    }

    private fun assertPoolsMatch(lineup: Lineup, items: List<MediaItem>, backend: String, label: String): Int {
        val expected = unsliced(items, backend)
        var compared = 0
        for (ch in lineup.channels) {
            val def = config.channels.firstOrNull { it.id == ch.id } ?: continue
            assertEquals("$label: channel ${ch.id}", expected(def), ch.pool.map { it.ratingKey })
            compared++
        }
        return compared
    }

    @Test
    fun everyChannelGetsTheSamePoolFromSlicesAsFromOnePassOnEveryBackend() {
        val items = library(9_000)
        for (backend in listOf("plex", "jellyfin", "emby")) {
            val lineup = lineup(backend)
            lineup.build(items, config.bundles.map { it.id }.toSet())
            val compared = assertPoolsMatch(lineup, items, backend, backend)
            assertTrue("$backend: compared $compared channels", compared > 20)
            // The manifest and the country rule were both in play: a THE TELLY channel (country rule) and a manifest-claimed pool filled.
            val telly = lineup.channels.firstOrNull { it.id == 426 }
            assertTrue("$backend: THE TELLY's channel 426 should have items", telly != null && telly.pool.isNotEmpty())
            assertTrue("$backend: some pool should hold a manifest-listed title", lineup.channels.any { ch -> ch.pool.any { it.tmdbID in movieIds || it.tmdbID in tvIds } })
        }
        // Emby leaves Dolby Vision profile 5 off, the others do not: the slices must have kept that difference.
        val emby = lineup("emby").also { it.build(items, config.bundles.map { b -> b.id }.toSet()) }
        val plex = lineup("plex").also { it.build(items, config.bundles.map { b -> b.id }.toSet()) }
        assertTrue(emby.channels.none { ch -> ch.pool.any { it.doviProfile == 5 } })
        assertTrue(plex.channels.any { ch -> ch.pool.any { it.doviProfile == 5 } })
    }

    @Test
    fun coveragePassesOverlappingOnSeveralThreadsLeaveTheSamePools() {
        val items = library(9_000)
        val all = config.bundles.map { it.id }.toSet()
        repeat(3) { round ->
            val lineup = lineup("plex")
            lineup.build(items, setOf(config.bundles.first().id))
            // The coverage line, run on Dispatchers.Default beside a package switch, filters the channels not built yet from several threads.
            val pool = java.util.concurrent.Executors.newFixedThreadPool(4)
            val start = java.util.concurrent.CountDownLatch(1)
            val jobs = (1..4).map { pool.submit<Any?> { start.await(); lineup.coverage() } }
            start.countDown()
            jobs.forEach { it.get() }
            pool.shutdown()
            lineup.setBundles(all)
            val compared = assertPoolsMatch(lineup, items, "plex", "round $round")
            assertTrue("round $round: compared $compared channels", compared > 20)
        }
    }

    @Test
    fun slicesOfOneOptionsFilteredOnSeveralThreadsEachGetTheirOwnFacts() {
        val items = library(9_000)
        val opts = ChannelFilter.Options(memberships, config.exclusiveRules, "plex")
        val expected = unsliced(items, "plex")
        val defs = config.channels.filter { it.rules != null }.take(30)
        val slices = items.chunked(1_500)
        val pool = java.util.concurrent.Executors.newFixedThreadPool(6)
        val got = java.util.concurrent.ConcurrentHashMap<Pair<Int, Int>, List<String>>()
        val jobs = slices.indices.flatMap { s ->
            (0 until 3).map { _ ->
                pool.submit {
                    val facts = opts.factsOf(slices[s])
                    for (def in defs) got[def.id to s] = ChannelFilter.filterPool(slices[s], ChannelFilter.Channel(def.id, def.rules, def.category), opts, facts).map { it.ratingKey }
                }
            }
        }
        jobs.forEach { it.get() }
        pool.shutdown()
        for (def in defs) assertEquals("channel ${def.id}", expected(def), slices.indices.flatMap { got.getValue(def.id to it) })
    }
}
