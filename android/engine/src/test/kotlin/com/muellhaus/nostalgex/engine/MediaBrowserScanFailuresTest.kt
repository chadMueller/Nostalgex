package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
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
    private class Fake(val failuresLeft: MutableMap<String, Int> = HashMap(), var filmsFail: Boolean = false, var filmsShort: Boolean = false) {
        val asked = HashMap<String, Int>()
    }

    private fun library(fake: Fake, shows: Int = 6): MediaBrowserLibrary {
        fun v(id: String, type: String) = view(id, type)
        return MediaBrowserLibrary({ path ->
            when {
                path.contains("Views") -> 200 to JsonObject(mapOf("Items" to JsonArray(listOf(v("tv", "tvshows"), v("films", "movies")))))
                path.contains("/Items?") -> {
                    val parent = Regex("ParentId=([^&]+)").find(path)!!.groupValues[1]
                    fake.asked[parent] = (fake.asked[parent] ?: 0) + 1
                    val left = fake.failuresLeft[parent] ?: 0
                    when {
                        parent == "tv" -> page((0 until shows).map { show("s$it") })
                        parent == "films" && fake.filmsFail -> 500 to null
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
        val items = library(fake).scan(gaps = gaps, serverUrl = "http://jf", keep = keep)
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
        val items = library(fake).scan(gaps = gaps, serverUrl = "http://jf", keep = keep)
        assertEquals(allEpisodes.filterNot { it.startsWith("s1") } + listOf("f0", "f1", "f2"), items.map { it.ratingKey })
        assertEquals(listOf(ScanGaps.Show("http://jf", "s1", "Show s1")), gaps.missedShows())
        assertTrue(gaps.sections().isEmpty())
        // The TV library is read again next time; the film library is kept.
        assertEquals(listOf("films"), keep.done)
        // Asked the first time and once more, not more.
        assertEquals(2, fake.asked["s1"])
    }

    @Test fun theRefreshKeepsTheSavedEpisodesOfAShowThatFailed() {
        val saved = library(Fake()).scan(serverUrl = "http://jf").map { it.copy(serverUrl = "http://jf") }
        val fake = Fake(failuresLeft = hashMapOf("s1" to 99, "s4" to 99))
        val gaps = ScanGaps()
        val read = library(fake).scan(gaps = gaps, serverUrl = "http://jf").map { it.copy(serverUrl = "http://jf") }
        assertEquals(2, gaps.missedShows().size)
        // The guide has all of it, in the order it had.
        assertEquals(saved.map { it.ratingKey }, ScanCarry.merge(saved, read, gaps).map { it.ratingKey })
    }

    @Test fun aFilmLibraryThatFailsIsAGapNotAnEmptyLibrary() {
        val fake = Fake(filmsFail = true)
        val gaps = ScanGaps()
        val keep = Keep()
        val items = library(fake).scan(gaps = gaps, serverUrl = "http://jf", keep = keep)
        assertEquals(allEpisodes, items.map { it.ratingKey })
        assertEquals(listOf(ScanGaps.Section("http://jf", "films", "films", "movie")), gaps.sections())
        assertEquals(listOf("tv"), keep.done)
        val saved = library(Fake()).scan(serverUrl = "http://jf").map { it.copy(serverUrl = "http://jf") }
        val merged = ScanCarry.merge(saved, items.map { it.copy(serverUrl = "http://jf") }, gaps)
        assertEquals(saved.map { it.ratingKey }, merged.map { it.ratingKey })
    }

    @Test fun aLibraryThatSendsLessThanItsTotalIsAGapAndItsPagesAreKept() {
        val fake = Fake(filmsShort = true)
        val gaps = ScanGaps()
        val keep = Keep()
        val items = library(fake).scan(gaps = gaps, serverUrl = "http://jf", keep = keep)
        assertEquals(allEpisodes + listOf("f0", "f1"), items.map { it.ratingKey })
        assertEquals(1, gaps.sections().size)
        assertEquals(listOf("tv"), keep.done)
    }

    @Test fun theSecondPassStopsAfterFourFailuresInARow() {
        // Eight shows all failing: the first pass asks eight, the second stops after four.
        val fake = Fake(failuresLeft = (0 until 8).associate { "s$it" to 99 }.toMutableMap())
        val gaps = ScanGaps()
        library(fake, shows = 8).scan(gaps = gaps, serverUrl = "http://jf")
        assertEquals(8, gaps.missedShows().size)
        val asks = (0 until 8).sumOf { fake.asked["s$it"] ?: 0 }
        assertEquals(8 + 4, asks)
    }

    @Test fun aScanWithNothingFailingHasNoGapsAndIsKeptWhole() {
        val gaps = ScanGaps()
        val keep = Keep()
        library(Fake()).scan(gaps = gaps, serverUrl = "http://jf", keep = keep)
        assertTrue(gaps.isEmpty)
        assertEquals(listOf("tv", "films"), keep.done)
    }
}
