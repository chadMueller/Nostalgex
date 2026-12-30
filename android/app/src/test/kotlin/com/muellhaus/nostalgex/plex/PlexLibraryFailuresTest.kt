package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.EveryLibraryFailed
import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.ScanGaps
import com.muellhaus.nostalgex.engine.SectionKeep
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress
import java.util.concurrent.ConcurrentHashMap

/**
 * I-151 (#393): a show whose episodes fail to load is a gap, not an empty show. It is asked for once more at the end of its
 * library, its episodes go back in the library's order, and what still fails is reported, so the library is not counted as read in
 * full. A library that fails or comes back short is reported the same way. All against a fake server that fails on request.
 */
class PlexLibraryFailuresTest {
    private lateinit var server: HttpServer
    private lateinit var plex: PlexServer
    private val allLeaves = java.util.Collections.synchronizedList(ArrayList<String>())
    private val leafHits = ConcurrentHashMap<String, Int>()

    /** Shows (by ratingKey) whose allLeaves answers 500 on the first N requests; Int.MAX_VALUE is for always. */
    private val failFirst = ConcurrentHashMap<String, Int>()
    @Volatile private var failMovies = false
    @Volatile private var failShowList = false
    /** The film library answers its first page, then an empty one, though it said it holds more. */
    @Volatile private var shortMovies = false
    @Volatile private var showCount = 6
    /** A 200 that is not a Plex answer: the library list, or the film library's page, with no MediaContainer in it. */
    @Volatile private var listWithoutContainer = false
    @Volatile private var moviesWithoutContainer = false
    /** The film library says it holds ten and sends none. */
    @Volatile private var moviesNone = false
    /** What the film library says it holds, and sends (the server that always counts higher: `moviesSaid` 10, `moviesSent` 9). */
    @Volatile private var moviesSaid = 10
    @Volatile private var moviesSent = -1
    /** The film library's whole answer, when it is a container of some other shape (empty, size 0, a total of 0). */
    @Volatile private var moviesAnswer: String? = null
    /** What show s1's episode list answers with, when it is a container of some other shape. */
    @Volatile private var episodesAnswer: String? = null

    private fun show(i: Int) = """{"ratingKey":"s$i","type":"show","title":"Show $i","guid":"plex://show/$i","Guid":[{"id":"tmdb://${1000 + i}"}]}"""
    private fun episode(show: Int, n: Int) = """{"ratingKey":"s${show}e$n","type":"episode","title":"Episode $n","index":$n,"parentIndex":1,"duration":1500000,"addedAt":1700000000}"""

    @Before fun start() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { ex ->
            val path = ex.requestURI.path
            val q = (ex.requestURI.query ?: "").split('&').filter { it.contains('=') }.associate { it.substringBefore('=') to it.substringAfter('=') }
            val start = q["X-Plex-Container-Start"]?.toInt() ?: 0
            val size = q["X-Plex-Container-Size"]?.toInt() ?: 300
            fun fail() { ex.sendResponseHeaders(500, -1); ex.close() }
            val body: String = when {
                path == "/library/sections" && listWithoutContainer -> """{"message":"nope"}"""
                path == "/library/sections" ->
                    """{"MediaContainer":{"Directory":[{"key":"1","type":"movie","title":"Movies","updatedAt":5},{"key":"2","type":"show","title":"TV","updatedAt":6}]}}"""
                path == "/library/sections/1/all" -> {
                    if (failMovies) { fail(); return@createContext }
                    if (moviesWithoutContainer) { """{"error":"not a library"}""" } else if (moviesAnswer != null) { moviesAnswer!! } else {
                    // 10 films said, 4 sent when short.
                    val total = moviesSaid
                    val sent = if (moviesNone) 0 else if (shortMovies) (if (start == 0) 4 else 0) else if (moviesSent >= 0) (if (start == 0) moviesSent else 0) else minOf(total - start, size)
                    """{"MediaContainer":{"totalSize":$total,"Metadata":[""" + (start until start + sent).joinToString(",") { """{"ratingKey":"m$it","type":"movie","title":"Film $it","duration":5400000}""" } + "]}}"
                    }
                }
                path == "/library/sections/2/all" && failShowList -> { fail(); return@createContext }
                path == "/library/sections/2/all" ->
                    """{"MediaContainer":{"totalSize":$showCount,"Metadata":[""" + (start until minOf(showCount, start + size)).joinToString(",") { show(it) } + "]}}"
                path.startsWith("/library/metadata/s") && path.endsWith("/allLeaves") -> {
                    val key = path.removePrefix("/library/metadata/").removeSuffix("/allLeaves")
                    allLeaves += key
                    val hit = leafHits.merge(key, 1, Int::plus)!!
                    if (hit <= (failFirst[key] ?: 0)) { fail(); return@createContext }
                    val n = key.removePrefix("s").toInt()
                    if (key == "s1" && episodesAnswer != null) episodesAnswer!! else
                    """{"MediaContainer":{"Metadata":[${episode(n, 1)},${episode(n, 2)}]}}"""
                }
                else -> """{"MediaContainer":{}}"""
            }
            val bytes = body.toByteArray()
            ex.responseHeaders.add("Content-Type", "application/json")
            ex.sendResponseHeaders(200, bytes.size.toLong())
            ex.responseBody.use { it.write(bytes) }
        }
        server.start()
        plex = PlexServer("Test", "machine1", "http://127.0.0.1:${server.address.port}", "token")
    }

    @After fun stop() = server.stop(0)

    private class Kept : SectionKeep {
        val done = ArrayList<String>()
        override fun kept(key: String, stamp: String?): List<MediaItem>? = null
        override fun done(key: String, stamp: String?, items: List<MediaItem>) { done += key }
    }

    private class Result(val items: List<MediaItem>, val gaps: ScanGaps, val kept: Kept)

    private fun scan(previousShorts: Map<String, ScanGaps.ShortRead> = emptyMap()): Result {
        val gaps = ScanGaps(previousShorts)
        val kept = Kept()
        // No pause before the second try: the pause is for a real network.
        val lib = PlexLibrary(PlexClient("client", "1.0.0"), retryPauseMs = 0)
        val items = runBlocking { lib.scan(plex, PlexLibrary.Progress { }, keep = kept, gaps = gaps) }
        return Result(items, gaps, kept)
    }

    private fun episodeKeys(r: Result) = r.items.filter { it.type == "episode" }.map { it.ratingKey }

    @Test fun aLibraryThatReadsCleanHasNoGapsAndIsKeptWhole() {
        val r = scan()
        assertTrue(r.gaps.isEmpty)
        assertEquals(listOf("1", "2"), r.kept.done)
        assertEquals(12, episodeKeys(r).size)
    }

    @Test fun aShowThatFailsOnceIsReadOnTheSecondTryInItsPlaceInTheLibrary() {
        failFirst["s2"] = 1
        failFirst["s4"] = 1
        val r = scan()
        assertTrue("gaps: ${r.gaps.missedShows()}", r.gaps.isEmpty)
        // The library's order, as if nothing had failed.
        assertEquals((0 until 6).flatMap { listOf("s${it}e1", "s${it}e2") }, episodeKeys(r))
        assertEquals("the section is whole, so it is kept", listOf("1", "2"), r.kept.done)
        assertEquals("each failed show was asked for twice, the others once", listOf(1, 1, 2, 1, 2, 1), (0 until 6).map { leafHits["s$it"] })
    }

    @Test fun aShowThatFailsTwiceIsAGapTheRestOfTheLibraryIsKeptAndTheSectionIsNotCountedAsWhole() {
        failFirst["s3"] = Int.MAX_VALUE
        val r = scan()
        assertEquals(listOf("s3"), r.gaps.missedShows().map { it.showKey })
        assertEquals(listOf("Show 3"), r.gaps.missedShows().map { it.title })
        assertEquals(0, r.gaps.missingSections)
        assertEquals((0 until 6).filter { it != 3 }.flatMap { listOf("s${it}e1", "s${it}e2") }, episodeKeys(r))
        // The film library is whole and kept; the TV library lost a show, so it is not (Apple TV's incompleteReads).
        assertEquals(listOf("1"), r.kept.done)
    }

    @Test fun theSecondTryStopsAfterFourFailuresInARow() {
        showCount = 12
        for (i in 0 until 12) failFirst["s$i"] = Int.MAX_VALUE
        val r = scan()
        assertEquals(12, r.gaps.missingShows)
        // Twelve in the first pass, then two pairs, then it gives up: not twelve more timeouts on a server that is not answering.
        assertEquals(12 + 4, allLeaves.size)
    }

    @Test fun aShowThatFailedThenWorkedOnTheSecondTryDoesNotHideTheOnesThatDidNot() {
        failFirst["s1"] = 1
        failFirst["s2"] = Int.MAX_VALUE
        val r = scan()
        assertEquals(listOf("s2"), r.gaps.missedShows().map { it.showKey })
        assertTrue("s1e1" in episodeKeys(r))
        assertFalse("s2e1" in episodeKeys(r))
    }

    @Test fun aLibraryThatFailsIsAGapAndTheOtherIsStillRead() {
        failMovies = true
        val r = scan()
        assertEquals(listOf("Movies"), r.gaps.sections().map { it.title })
        assertEquals(listOf("movie"), r.gaps.sections().map { it.source })
        assertEquals(12, episodeKeys(r).size)
        assertEquals(listOf("2"), r.kept.done)
    }

    @Test fun aLibraryThatComesBackShortIsAGapAndIsNotKept() {
        shortMovies = true
        val r = scan()
        assertEquals(listOf("Movies"), r.gaps.sections().map { it.title })
        assertEquals(4, r.items.count { it.type == "movie" })
        assertEquals(listOf("2"), r.kept.done)
        // It came back with items: carried, but not a missing library.
        assertTrue(r.gaps.sections().single().partial)
        assertEquals(0, r.gaps.missingSections)
        assertEquals("movie", r.gaps.sections().single().source)
        assertEquals("machine1", r.gaps.sections().single().serverKey)
    }

    @Test fun aLibraryThatComesBackWithNoneOfItsTotalIsAMissingLibrary() {
        moviesNone = true
        val r = scan()
        assertFalse(r.gaps.sections().single().partial)
        assertEquals(1, r.gaps.missingSections)
        assertEquals(listOf("2"), r.kept.done)
    }

    @Test fun aServerThatAlwaysCountsHigherIsAGapOnceAndThenWholeAcrossManyReads() {
        moviesSent = 9
        var state = emptyMap<String, com.muellhaus.nostalgex.engine.GapStreak.Entry>()
        var shorts = emptyMap<String, ScanGaps.ShortRead>()
        val t0 = 1_800_000_000_000L
        val reads = ArrayList<Boolean>()
        // Ten refreshes over two fake days.
        for (n in 0 until 10) {
            val r = scan(shorts)
            val counted = com.muellhaus.nostalgex.engine.GapStreak.count(state, r.gaps, t0 + n * 5 * 3_600_000L)
            state = counted.state; shorts = counted.shorts
            reads += r.gaps.isEmpty
            assertEquals(9, r.items.count { it.type == "movie" })
            assertEquals("never a missing library", 0, counted.carried.missingSections + counted.capped.missingSections)
            assertFalse("never left to the server", counted.leftToServer)
            // The first read is not whole; after it the library is kept as read in full.
            assertEquals(if (n == 0) listOf("2") else listOf("1", "2"), r.kept.done)
        }
        assertEquals(listOf(false) + List(9) { true }, reads)
        assertTrue(state.isEmpty())
    }

    @Test fun aLibraryThatIsShortByAnotherCountThanLastTimeIsAGapAgain() {
        moviesSent = 9
        val first = scan()
        val shorts = com.muellhaus.nostalgex.engine.GapStreak.count(emptyMap(), first.gaps, 0L).shorts
        assertTrue(scan(shorts).gaps.isEmpty)
        moviesSent = 7
        assertEquals(1, scan(shorts).gaps.sections().size)
    }

    @Test fun anAnswerWithNoMediaContainerIsAFailedLibraryListNotAServerWithNoLibraries() {
        listWithoutContainer = true
        try {
            scan()
            fail("a list that is not a Plex answer is a failed read")
        } catch (e: IllegalStateException) {
            assertTrue(e.message!!.contains("MediaContainer"))
        }
    }

    @Test fun aServerThatReallyHasNoLibrariesIsAnEmptyGuide() {
        // The container is there and has no Directory: the empty answer of a real server.
        failMovies = false
        val empty = PlexLibrary(PlexClient("c", "1"), 0)
        val none = PlexServer("Other", "machine2", plex.url, "token")
        server.removeContext("/")
        server.createContext("/") { ex ->
            val bytes = """{"MediaContainer":{"size":0}}""".toByteArray()
            ex.sendResponseHeaders(200, bytes.size.toLong()); ex.responseBody.use { it.write(bytes) }
        }
        assertEquals(0, runBlocking { empty.scan(none, PlexLibrary.Progress { }) }.size)
    }

    @Test fun aLibraryPageWithNoMediaContainerIsAFailedLibraryNotAnEmptyOne() {
        moviesWithoutContainer = true
        val r = scan()
        assertEquals(listOf("Movies"), r.gaps.sections().map { it.title })
        assertEquals(1, r.gaps.missingSections)
        assertEquals(0, r.items.count { it.type == "movie" })
        assertEquals(listOf("2"), r.kept.done)
    }

    // The Apple TV's rule: a section is empty only when the server says so (size 0, or a total); a container with neither is a failed read.

    @Test fun aSectionAnswerWithNoMetadataAndNeitherSizeNorTotalIsAFailedLibraryNotAnEmptyOne() {
        moviesAnswer = """{"MediaContainer":{}}"""
        val r = scan()
        assertEquals(listOf("Movies"), r.gaps.sections().map { it.title })
        assertEquals("a missing library, so the saved guide's films are carried", 1, r.gaps.missingSections)
        assertFalse(r.gaps.sections().single().partial)
        assertEquals(listOf("2"), r.kept.done)
    }

    @Test fun aSectionAnswerWithSizeZeroIsAnEmptySectionAndNoGap() {
        moviesAnswer = """{"MediaContainer":{"size":0}}"""
        val r = scan()
        assertTrue(r.gaps.sections().isEmpty())
        assertEquals(0, r.items.count { it.type == "movie" })
        assertEquals(listOf("1", "2"), r.kept.done.sorted())
    }

    @Test fun aSectionAnswerWithATotalOfZeroIsAnEmptySectionAndNoGap() {
        moviesAnswer = """{"MediaContainer":{"totalSize":0}}"""
        val r = scan()
        assertTrue(r.gaps.sections().isEmpty())
        assertEquals(0, r.items.count { it.type == "movie" })
    }

    @Test fun aSectionAnswerWithAnEmptyMetadataListIsStillAnEmptySection() {
        moviesAnswer = """{"MediaContainer":{"Metadata":[]}}"""
        val r = scan()
        assertTrue(r.gaps.sections().isEmpty())
    }

    @Test fun aShowsEpisodeAnswerWithNoMetadataAndNeitherSizeNorTotalIsAFailedShowNotOneWithNoEpisodes() {
        episodesAnswer = """{"MediaContainer":{}}"""
        val r = scan()
        assertEquals(listOf("s1"), r.gaps.missedShows().map { it.showKey })
        assertEquals("asked twice, as any failed show", 2, leafHits["s1"])
        assertEquals(1, r.gaps.missingShows)
        assertTrue(episodeKeys(r).none { it.startsWith("s1e") })
        assertEquals("the TV library is not kept as read in full", listOf("1"), r.kept.done)
    }

    @Test fun aShowsEpisodeAnswerWithSizeZeroOrATotalOfZeroOrAnEmptyListIsAShowWithNoEpisodesAndNoGap() {
        for (answer in listOf("""{"MediaContainer":{"size":0}}""", """{"MediaContainer":{"totalSize":0}}""", """{"MediaContainer":{"Metadata":[]}}""")) {
            leafHits.clear()
            episodesAnswer = answer
            val r = scan()
            assertTrue("$answer: no gap", r.gaps.missedShows().isEmpty())
            assertEquals("$answer: asked once", 1, leafHits["s1"])
            assertTrue(episodeKeys(r).none { it.startsWith("s1e") })
        }
    }

    @Test fun everyLibraryFailingIsStillAFailedScanAndNamesBothGaps() {
        failMovies = true
        failShowList = true
        val gaps = ScanGaps()
        try {
            runBlocking { PlexLibrary(PlexClient("c", "1"), 0).scan(plex, PlexLibrary.Progress { }, gaps = gaps) }
            fail("a server whose every library failed is not an empty library")
        } catch (e: EveryLibraryFailed) {
            assertEquals(listOf("Movies", "TV"), gaps.sections().map { it.title })
        }
    }

    @Test fun theOrderOfTheEpisodesAfterARetryEqualsTheOrderOfACleanScan() {
        val clean = scan().items.map { it.ratingKey }
        leafHits.clear(); allLeaves.clear()
        failFirst["s0"] = 1
        failFirst["s5"] = 1
        failFirst["s3"] = 1
        assertEquals(clean, scan().items.map { it.ratingKey })
    }
}
