package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * I-151 / I-159 on Jellyfin and Emby: a show that fails is not an empty one. It is asked once more after the rest and its episodes go
 * back where it stood; one that still fails is named in the gaps, its library is not kept as read in full, and the refresh carries the
 * saved guide's episodes of it (ScanCarry). The same rules as Plex's (PlexLibraryFailuresTest).
 */
class MediaBrowserScanFailuresTest {
    private fun view(id: String, type: String) = JsonObject(mapOf(
        "Id" to JsonPrimitive(id), "Name" to JsonPrimitive(id), "CollectionType" to JsonPrimitive(type),
    ))

    private fun show(id: String) = JsonObject(mapOf(
        "Id" to JsonPrimitive(id), "Name" to JsonPrimitive("Show $id"), "Type" to JsonPrimitive("Series"),
    ))

    private fun episode(id: String) = JsonObject(mapOf(
        "Id" to JsonPrimitive(id), "Name" to JsonPrimitive("Ep $id"), "Type" to JsonPrimitive("Episode"),
        "RunTimeTicks" to JsonPrimitive(30L * 60 * 10_000_000),
    ))

    private fun film(id: String) = JsonObject(mapOf(
        "Id" to JsonPrimitive(id), "Name" to JsonPrimitive("Film $id"), "Type" to JsonPrimitive("Movie"),
        "RunTimeTicks" to JsonPrimitive(90L * 60 * 10_000_000),
    ))

    private fun page(items: List<JsonObject>, total: Int = items.size) =
        200 to JsonObject(mapOf("Items" to JsonArray(items), "TotalRecordCount" to JsonPrimitive(total)))

    /** A server with TV library `tv` (shows s0..s5, two episodes each) and film library `films` (f0..f2). */
    private class Fake(
        val failuresLeft: MutableMap<String, Int> = HashMap(), var filmsFail: Boolean = false, var filmsShort: Boolean = false,
        /** The library list's own answer, when it is not the good one. */
        var viewsAnswer: Pair<Int, JsonElement?>? = null,
        /** Shows whose episode list says two and sends one, and a film library that says five and sends none. */
        val shortEpisodes: MutableSet<String> = HashSet(), var filmsNone: Boolean = false,
        /** Shows whose episode answer is a success with no list in it. */
        val episodesNoItems: MutableSet<String> = HashSet(),
    ) {
        val asked = HashMap<String, Int>()
    }

    private fun library(fake: Fake, shows: Int = 6): MediaBrowserLibrary {
        fun v(id: String, type: String) = view(id, type)
        return MediaBrowserLibrary({ path ->
            when {
                path.contains("Views") && fake.viewsAnswer != null -> fake.viewsAnswer as Pair<Int, JsonElement?>
                path.contains("Views") -> 200 to JsonObject(mapOf("Items" to JsonArray(listOf(v("tv", "tvshows"), v("films", "movies")))))
                path.contains("/Items?") -> {
                    val parent = Regex("ParentId=([^&]+)").find(path)!!.groupValues[1]
                    fake.asked[parent] = (fake.asked[parent] ?: 0) + 1
                    val left = fake.failuresLeft[parent] ?: 0
                    when {
                        parent == "tv" -> page((0 until shows).map { show("s$it") })
                        parent == "films" && fake.filmsFail -> 500 to null
                        parent == "films" && fake.filmsNone -> page(emptyList(), total = 5)
                        parent in fake.episodesNoItems -> 200 to JsonObject(mapOf("Message" to JsonPrimitive("ok")))
                        parent in fake.shortEpisodes -> if (path.contains("StartIndex=0")) page(listOf(episode("${parent}e1")), total = 2) else page(emptyList(), total = 2)
                        parent == "films" && fake.filmsShort -> {
                            // The server says five and sends two, then none.
                            if (path.contains("StartIndex=0")) page(listOf(film("f0"), film("f1")), total = 5) else page(emptyList(), total = 5)
                        }
                        parent == "films" -> page((0 until 3).map { film("f$it") })
                        left > 0 -> { fake.failuresLeft[parent] = left - 1; 500 to null }
                        else -> page(listOf(episode("${parent}e1"), episode("${parent}e2")))
                    } as Pair<Int, JsonElement?>
                }
                else -> 404 to null
            }
        }, "u1", "jellyfin", retryPauseMs = 0)
    }

    private class Keep : SectionKeep {
        val done = ArrayList<String>()
        override fun kept(key: String, stamp: String?): List<MediaItem>? = null
        override fun done(key: String, stamp: String?, items: List<MediaItem>) { done += key }
    }

    private val allEpisodes = (0 until 6).flatMap { listOf("s${it}e1", "s${it}e2") }

    @Test fun aShowThatFailsOnceIsReadOnTheSecondTryAndGoesBackInPlace() {
        val fake = Fake(failuresLeft = hashMapOf("s2" to 1, "s3" to 1))
        val gaps = ScanGaps()
        val keep = Keep()
        val items = library(fake).scan(gaps = gaps, serverKey = "http://jf", keep = keep)
        assertEquals(allEpisodes + listOf("f0", "f1", "f2"), items.map { it.ratingKey })
        assertTrue(gaps.isEmpty)
        // Both libraries read in full.
        assertEquals(listOf("tv", "films"), keep.done)
        assertEquals(2, fake.asked["s2"])
        assertEquals(1, fake.asked["s0"])
    }

    @Test fun aShowThatKeepsFailingIsMissingNotEmptyAndItsLibraryIsNotKept() {
        val fake = Fake(failuresLeft = hashMapOf("s1" to 99))
        val gaps = ScanGaps()
        val keep = Keep()
        val items = library(fake).scan(gaps = gaps, serverKey = "http://jf", keep = keep)
        assertEquals(allEpisodes.filterNot { it.startsWith("s1") } + listOf("f0", "f1", "f2"), items.map { it.ratingKey })
        assertEquals(listOf(ScanGaps.Show("http://jf", "s1", "Show s1")), gaps.missedShows())
        assertTrue(gaps.sections().isEmpty())
        // The TV library is read again next time; the film library is kept.
        assertEquals(listOf("films"), keep.done)
        // Asked the first time and once more, not more.
        assertEquals(2, fake.asked["s1"])
    }

    @Test fun theRefreshKeepsTheSavedEpisodesOfAShowThatFailed() {
        val saved = library(Fake()).scan(serverKey = "http://jf").map { it.copy(serverUrl = "http://jf") }
        val fake = Fake(failuresLeft = hashMapOf("s1" to 99, "s4" to 99))
        val gaps = ScanGaps()
        val read = library(fake).scan(gaps = gaps, serverKey = "http://jf").map { it.copy(serverUrl = "http://jf") }
        assertEquals(2, gaps.missedShows().size)
        // The guide has all of it, in the order it had.
        assertEquals(saved.map { it.ratingKey }, ScanCarry.merge(saved, read, gaps).map { it.ratingKey })
    }

    @Test fun aFilmLibraryThatFailsIsAGapNotAnEmptyLibrary() {
        val fake = Fake(filmsFail = true)
        val gaps = ScanGaps()
        val keep = Keep()
        val items = library(fake).scan(gaps = gaps, serverKey = "http://jf", keep = keep)
        assertEquals(allEpisodes, items.map { it.ratingKey })
        assertEquals(listOf(ScanGaps.Section("http://jf", "films", "films", "movie")), gaps.sections())
        assertEquals(listOf("tv"), keep.done)
        val saved = library(Fake()).scan(serverKey = "http://jf").map { it.copy(serverUrl = "http://jf") }
        val merged = ScanCarry.merge(saved, items.map { it.copy(serverUrl = "http://jf") }, gaps)
        assertEquals(saved.map { it.ratingKey }, merged.map { it.ratingKey })
    }

    @Test fun aLibraryThatSendsLessThanItsTotalIsAGapAndItsPagesAreKept() {
        val fake = Fake(filmsShort = true)
        val gaps = ScanGaps()
        val keep = Keep()
        val items = library(fake).scan(gaps = gaps, serverKey = "http://jf", keep = keep)
        assertEquals(allEpisodes + listOf("f0", "f1"), items.map { it.ratingKey })
        assertEquals(1, gaps.sections().size)
        assertEquals(listOf("tv"), keep.done)
    }

    @Test fun theSecondPassStopsAfterFourFailuresInARow() {
        // Eight shows all failing: the first pass asks eight, the second stops after four.
        val fake = Fake(failuresLeft = (0 until 8).associate { "s$it" to 99 }.toMutableMap())
        val gaps = ScanGaps()
        library(fake, shows = 8).scan(gaps = gaps, serverKey = "http://jf")
        assertEquals(8, gaps.missedShows().size)
        val asks = (0 until 8).sumOf { fake.asked["s$it"] ?: 0 }
        assertEquals(8 + 4, asks)
    }

    @Test fun aScanWithNothingFailingHasNoGapsAndIsKeptWhole() {
        val gaps = ScanGaps()
        val keep = Keep()
        library(Fake()).scan(gaps = gaps, serverKey = "http://jf", keep = keep)
        assertTrue(gaps.isEmpty)
        assertEquals(listOf("tv", "films"), keep.done)
    }

    // ── The library list that does not answer ─────────────────────────────────────────────────────

    private fun scanFails(fake: Fake): IllegalStateException = try {
        library(fake).scan()
        throw AssertionError("a library list that did not answer is a failed read, not an empty library")
    } catch (e: IllegalStateException) { e }

    @Test fun aJsonErrorAnswerOnTheLibraryListIsAFailedReadNotAServerWithNoLibraries() {
        val e = scanFails(Fake(viewsAnswer = 500 to JsonObject(mapOf("Message" to JsonPrimitive("boom")))))
        assertTrue(e.message!!.contains("500"))
        // Also an answer that is not a success but is not a 5xx.
        assertTrue(scanFails(Fake(viewsAnswer = 403 to JsonObject(mapOf("Items" to JsonArray(emptyList()))))).message!!.contains("403"))
        assertTrue(scanFails(Fake(viewsAnswer = 400 to null)).message!!.contains("400"))
    }

    @Test fun aSuccessWithNoListInItIsAFailedReadButARealEmptyListIsEmpty() {
        assertTrue(scanFails(Fake(viewsAnswer = 200 to JsonObject(mapOf("Message" to JsonPrimitive("ok"))))).message!!.contains("Items"))
        assertTrue(scanFails(Fake(viewsAnswer = 200 to JsonObject(mapOf("Items" to JsonPrimitive("none"))))).message!!.contains("Items"))
        // A server with no libraries says so with a list.
        assertEquals(emptyList<MediaItem>(), library(Fake(viewsAnswer = 200 to JsonObject(mapOf("Items" to JsonArray(emptyList()))))).scan())
    }

    @Test fun aShowWhoseAnswerHasNoListIsAFailedShowNotAnEmptyOne() {
        val gaps = ScanGaps()
        val items = library(Fake(episodesNoItems = hashSetOf("s2"))).scan(gaps = gaps, serverKey = "http://jf")
        assertEquals(listOf("s2"), gaps.missedShows().map { it.showKey })
        assertTrue(items.none { it.ratingKey.startsWith("s2") })
    }

    // ── A list that ends short ───────────────────────────────────────────────────────────────────

    @Test fun aShowWhoseEpisodeListEndsShortKeepsTheEpisodesThatLoadedAndTheSavedGuideFillsTheRest() {
        val saved = library(Fake()).scan(serverKey = "http://jf").map { it.copy(serverUrl = "http://jf") }
        val gaps = ScanGaps()
        val keep = Keep()
        val read = library(Fake(shortEpisodes = hashSetOf("s1"))).scan(gaps = gaps, serverKey = "http://jf", keep = keep).map { it.copy(serverUrl = "http://jf") }
        // The one episode that came is in the read, and nothing was asked a second time for it (it is not a failed show).
        assertTrue("s1e1" in read.map { it.ratingKey })
        assertTrue("s1e2" !in read.map { it.ratingKey })
        assertEquals(listOf(ScanGaps.Show("http://jf", "s1", "Show s1")), gaps.missedShows())
        assertEquals("the library is not kept as read in full", listOf("films"), keep.done)
        // The refresh puts the saved episode back, in its place.
        assertEquals(saved.map { it.ratingKey }, ScanCarry.merge(saved, read, gaps).map { it.ratingKey })
    }

    @Test fun aShowThatAlwaysEndsShortByTheSameCountIsAGapOnceAndThenWhole() {
        val fake = Fake(shortEpisodes = hashSetOf("s1"))
        var shorts = emptyMap<String, ScanGaps.ShortRead>()
        val outcomes = ArrayList<Boolean>()
        var state = emptyMap<String, GapStreak.Entry>()
        for (n in 0 until 6) {
            val gaps = ScanGaps(shorts)
            library(fake).scan(gaps = gaps, serverKey = "http://jf")
            val counted = GapStreak.count(state, gaps, 1_800_000_000_000L + n * 7 * 3_600_000L)
            state = counted.state; shorts = counted.shorts
            outcomes += gaps.isEmpty
            assertFalse(counted.leftToServer)
        }
        assertEquals(listOf(false, true, true, true, true, true), outcomes)
        assertTrue(state.isEmpty())
    }

    @Test fun aLibraryThatEndsShortWithItemsIsNotMissingAndIsWholeTheSecondTime() {
        val fake = Fake(filmsShort = true)
        val first = ScanGaps()
        library(fake).scan(gaps = first, serverKey = "http://jf")
        assertEquals(0, first.missingSections)
        assertTrue(first.sections().single().partial)
        assertEquals("movie", first.sections().single().source)
        val counted = GapStreak.count(emptyMap(), first, 1_800_000_000_000L)
        val second = ScanGaps(counted.shorts)
        val keep = Keep()
        library(fake).scan(gaps = second, serverKey = "http://jf", keep = keep)
        assertTrue(second.isEmpty)
        assertEquals("kept as read in full", listOf("tv", "films"), keep.done)
    }

    @Test fun aLibraryThatEndsShortWithNoItemsIsAMissingLibrary() {
        val gaps = ScanGaps()
        // Said five, sent none, every read: never "whole", it stays a failing library for the cap to deal with.
        var shorts = emptyMap<String, ScanGaps.ShortRead>()
        repeat(3) {
            val g = ScanGaps(shorts)
            library(Fake(filmsNone = true)).scan(gaps = g, serverKey = "http://jf")
            assertEquals(1, g.missingSections)
            assertFalse(g.sections().single().partial)
            shorts = GapStreak.count(emptyMap(), g, 0L).shorts
        }
        assertTrue(gaps.isEmpty)
    }
}
