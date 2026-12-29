package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.ScanProgress
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress

/**
 * A section is turned into programmes page by page (fetchSectionPaged), and a show keeps only what its episodes take from it (slimShow):
 * release 18 held every raw answer of a section at once and ran a TV with a library of tens of thousands out of heap. The result must
 * not change: the same items in the same order, the same skipped count, the same progress, the same requests.
 */
class PlexLibraryPagesTest {
    private lateinit var server: HttpServer
    private lateinit var plex: PlexServer
    private val requested = java.util.Collections.synchronizedList(ArrayList<String>())

    /** `totalSize` is left out of the movie section's answers when [reportTotal] is false (an older server). */
    @Volatile private var reportTotal = true
    @Volatile private var movieCount = 700

    private fun movie(i: Int) = """{"ratingKey":"m$i","type":"movie","title":"Movie $i","addedAt":1700000000""" +
        (if (i % 10 == 9) "" else ""","duration":5400000""") + "}"

    @Before fun start() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { ex ->
            val path = ex.requestURI.path
            requested += ex.requestURI.toString()
            val q = (ex.requestURI.query ?: "").split('&').filter { it.contains('=') }.associate { it.substringBefore('=') to it.substringAfter('=') }
            val start = q["X-Plex-Container-Start"]?.toInt() ?: 0
            val size = q["X-Plex-Container-Size"]?.toInt() ?: 300
            val body = when {
                path == "/library/sections" ->
                    """{"MediaContainer":{"Directory":[{"key":"1","type":"movie","title":"Movies"},{"key":"2","type":"show","title":"Shows"}]}}"""
                path == "/library/sections/1/all" -> {
                    val end = minOf(movieCount, start + size)
                    val total = if (reportTotal) ""","totalSize":$movieCount""" else ""
                    """{"MediaContainer":{"size":${end - start}$total,"Metadata":[""" + (start until end).joinToString(",") { movie(it) } + "]}}"
                }
                path == "/library/sections/2/all" ->
                    // The cast, the crew and the media a show carries and an episode never reads from it, as a real server sends them.
                    """{"MediaContainer":{"totalSize":1,"Metadata":[{"ratingKey":"s1","type":"show","title":"A Show","summary":"The show.","year":2001,"rating":7.5,"userRating":9.0,""" +
                        """"studio":"A Studio","contentRating":"TV-14","originallyAvailableAt":"2001-02-03","thumb":"/library/metadata/s1/thumb/1","guid":"plex://show/abc",""" +
                        """"Genre":[{"tag":"Drama"},{"tag":"Crime"}],"Country":[{"tag":"United Kingdom"}],"Guid":[{"id":"imdb://tt1"},{"id":"tmdb://4242"}],""" +
                        """"Role":[{"tag":"An Actor"}],"Director":[{"tag":"A Director"}],"Media":[{"id":1,"Part":[{"key":"/library/parts/1/file.mkv"}]}]}]}}"""
                path == "/library/metadata/s1/allLeaves" ->
                    """{"MediaContainer":{"Metadata":[{"ratingKey":"e1","type":"episode","title":"Pilot","index":4,"parentIndex":1,"duration":1500000,"addedAt":1700000000,""" +
                        """"thumb":"/library/metadata/e1/thumb/1"}]}}"""
                else -> """{"MediaContainer":{}}"""
            }.toByteArray()
            ex.responseHeaders.add("Content-Type", "application/json")
            ex.sendResponseHeaders(200, body.size.toLong())
            ex.responseBody.use { it.write(body) }
        }
        server.start()
        plex = PlexServer("Test", "machine1", "http://127.0.0.1:${server.address.port}", "token")
    }

    @After fun stop() = server.stop(0)

    private class Scan(val items: List<com.muellhaus.nostalgex.engine.MediaItem>, val progress: List<ScanProgress>, val skipped: Int)

    private fun scan(): Scan {
        val progress = ArrayList<ScanProgress>()
        val lib = PlexLibrary(PlexClient("client", "1.0.0"))
        val items = runBlocking { lib.scan(plex, PlexLibrary.Progress { synchronized(progress) { progress += it } }) }
        return Scan(items, progress, lib.skippedNoRuntime.get())
    }

    /** The `X-Plex-Container-Start` of every request for the film section's items, in order. */
    private fun movieStarts() = requested.filter { it.startsWith("/library/sections/1/all") }.map { it.substringAfter("X-Plex-Container-Start=").substringBefore('&') }

    @Test fun aSectionOfSeveralPagesKeepsEveryFilmInTheServersOrderAndDropsThoseWithoutARuntime() {
        val s = scan()
        val films = s.items.filter { it.type == "movie" }
        assertEquals((0 until 700).filter { it % 10 != 9 }.map { "m$it" }, films.map { it.ratingKey })
        assertEquals(70, s.skipped)
    }

    @Test fun eachPageIsAskedForOnceAndTheReadStopsAtTheTotal() {
        scan()
        assertEquals(listOf("0", "300", "600"), movieStarts())
    }

    @Test fun progressCountsTheItemsReadNotTheOnesKept() {
        val films = scan().progress.filter { it.type == "movie" }
        assertEquals(listOf(300, 600, 700), films.map { it.sectionDone })
        assertEquals(listOf(700, 700, 700), films.map { it.sectionTotal })
    }

    @Test fun aServerWithNoTotalIsReadUntilAShortPage() {
        reportTotal = false
        val s = scan()
        assertEquals(listOf("0", "300", "600"), movieStarts())
        assertEquals(630, s.items.count { it.type == "movie" })
    }

    @Test fun aServerWithNoTotalAndAWholeLastPageIsReadUntilAnEmptyOne() {
        reportTotal = false
        movieCount = 600
        scan()
        assertEquals(listOf("0", "300", "600"), movieStarts())
    }

    @Test fun anEpisodeStillTakesWhatItNeedsFromItsShow() {
        val ep = scan().items.first { it.ratingKey == "e1" }
        assertEquals("A Show", ep.title)
        assertEquals(listOf("Drama", "Crime"), ep.genres)
        assertEquals(listOf("United Kingdom"), ep.countries)
        assertEquals(4242L, ep.tmdbID)
        assertEquals("The show.", ep.summary)
        assertEquals(2001, ep.year)
        assertEquals("2001-02-03", ep.originallyAvailableAt)
        assertEquals("TV-14", ep.contentRating)
        assertEquals(7.5, ep.rating, 0.0)
        assertEquals(9.0, ep.userRating, 0.0)
        assertEquals("A Studio", ep.studio)
        assertEquals("s1", ep.showKey)
        assertEquals("S01E04", ep.seTag)
        assertEquals(listOf("/library/metadata/s1/thumb/1", "/library/metadata/e1/thumb/1"), ep.posterThumbs)
    }

    @Test fun aShowKeepsNoCastCrewOrMedia() {
        val show = Json.parseToJsonElement(
            """{"ratingKey":"s1","title":"A Show","Genre":[{"tag":"Drama"}],"Guid":[{"id":"tmdb://1"}],"guid":"plex://show/a","Role":[{"tag":"x"}],"Director":[{"tag":"y"}],"Media":[{"id":1}],"summary":"s"}"""
        ).jsonObject
        val slim = PlexLibrary(PlexClient("client", "1.0.0")).slimShow(show)
        assertEquals(setOf("ratingKey", "title", "Genre", "Guid", "guid", "summary"), slim.keys)
        assertFalse(slim.containsKey("Role"))
        assertTrue(slim["Genre"] == show["Genre"])
    }
}
