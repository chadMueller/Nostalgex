package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.net.URLDecoder

/**
 * The Kotlin Jellyfin and Emby scan against the web tuner's own, over the same saved server
 * answers (roku/tests/fixtures/mediabrowser-server.json, served as the Roku's serveFixture
 * serves them): the same items, in the same order, field for field.
 */
class MediaBrowserScanTest {
    private val vectors = Json.parseToJsonElement(File(System.getProperty("nostalgex.mediaBrowserVectors")).readText()).jsonObject
    private val fixture = vectors["fixture"]!!.jsonObject

    private fun serve(path: String): Pair<Int, JsonElement?> {
        val bare = path.substringBefore('?')
        val q = path.substringAfter('?', "").split('&').filter { it.isNotEmpty() }
            .associate { URLDecoder.decode(it.substringBefore('='), "UTF-8") to URLDecoder.decode(it.substringAfter('=', ""), "UTF-8") }
        val views = fixture["views"]!!.jsonArray
        if (bare.endsWith("/UserViews") || Regex("/Users/[^/]+/Views").matches(bare)) {
            return 200 to JsonObject(mapOf("Items" to views, "TotalRecordCount" to JsonPrimitive(views.size)))
        }
        if (bare.endsWith("/Items")) {
            val parent = q["ParentId"]
            if ((fixture["fail"] as? JsonArray)?.any { it.jsonPrimitive.content == parent } == true) return 500 to null
            val all = (fixture["items"]!!.jsonObject[parent] as? JsonArray ?: JsonArray(emptyList()))
                // A comma list, as the servers read it (Movie,MusicVideo for a music video library).
                .filter { it.jsonObject["Type"]?.jsonPrimitive?.content in (q["IncludeItemTypes"] ?: "").split(',') }
            val start = q["StartIndex"]?.toInt() ?: 0
            val limit = q["Limit"]?.toInt() ?: all.size
            return 200 to JsonObject(mapOf("Items" to JsonArray(all.drop(start).take(limit)), "TotalRecordCount" to JsonPrimitive(all.size)))
        }
        return 404 to null
    }

    private fun JsonObject.s(k: String) = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content
    private fun JsonObject.l(k: String) = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.longOrNull

    @Test
    fun theScanMakesTheWebTunersItems() {
        val requests = ArrayList<String>()
        val got = MediaBrowserLibrary({ p -> requests += p; serve(p) }, vectors["userId"]!!.jsonPrimitive.content, "jellyfin")
            // As the app scans a Jellyfin server (AppModel passes includeHidden for Jellyfin): the plain list and the includeHidden list are
            // both asked, which is what the web tuner's scan asks (N-016), and nothing is switched on among the hidden libraries.
            .scan(includeHidden = true, hiddenRead = emptySet())
        val want = vectors["items"]!!.jsonArray.map { it.jsonObject }
        assertEquals("item count", want.size, got.size)
        val problems = ArrayList<String>()
        for ((i, pair) in want.zip(got).withIndex()) {
            val (w, g) = pair
            fun check(field: String, expected: Any?, actual: Any?) {
                if (expected != actual) problems += "#$i ${w.s("ratingKey")} $field: web $expected, here $actual"
            }
            check("ratingKey", w.s("ratingKey"), g.ratingKey)
            check("title", w.s("title"), g.title)
            check("artist", w.s("artist"), g.artist)
            check("episodeTitle", w.s("episodeTitle"), g.episodeTitle)
            check("summary", w.s("summary") ?: "", g.summary)
            check("year", (w["year"] as? JsonPrimitive)?.intOrNull, g.year)
            check("originallyAvailableAt", w.s("originallyAvailableAt"), g.originallyAvailableAt)
            check("contentRating", w.s("contentRating") ?: "", g.contentRating ?: "")
            check("duration", w.l("duration")?.toInt(), g.duration)
            check("partKey", w.s("partKey"), g.partKey)
            check("container", w.s("container"), g.container)
            check("videoCodec", w.s("videoCodec"), g.videoCodec)
            check("audioCodec", w.s("audioCodec"), g.audioCodec)
            check("bitrate", w.l("bitrate")?.toInt() ?: 0, g.bitrate ?: 0)
            check("genres", w["genres"]!!.jsonArray.map { it.jsonPrimitive.content }, g.genres)
            check("rating", (w["rating"] as? JsonPrimitive)?.doubleOrNull ?: 0.0, g.rating)
            check("type", w.s("type"), g.type)
            check("viewCount", w.l("viewCount")?.toInt() ?: 0, g.viewCount)
            check("addedAt", w.l("addedAt") ?: 0, g.addedAt)
            check("studio", w.s("studio") ?: "", g.studio ?: "")
            check("librarySource", w.s("librarySource"), g.librarySource)
            check("tmdbID", w.s("tmdbID")?.toLongOrNull(), g.tmdbID)
            check("doviProfile", w.l("doviProfile")?.toInt(), g.doviProfile)
            check("showKey", w.s("showKey"), g.showKey)
            // The web keeps index, lang, codec, channels and title; isDefault is Android's own.
            check("audioStreams", (w["audioStreams"] as? JsonArray ?: JsonArray(emptyList())).map { it.jsonObject }.map {
                listOf(it.l("index"), it.s("lang"), it.s("codec"), it.l("channels"), it.s("title"))
            }, g.audioStreams.map { listOf(it.index.toLong(), it.lang, it.codec, it.channels.toLong(), it.title) })
        }
        assertEquals("fields that differ from the web tuner (first 15)", emptyList<String>(), problems.take(15))
        // The same requests, as a set: the web asks five series at once, so its order interleaves.
        assertEquals(vectors["requests"]!!.jsonArray.map { it.jsonPrimitive.content }.toSet(), requests.toSet())
    }

    /** I-148: with "group movies into collections" on, a Jellyfin library scan must ask the server not to collapse collections. */
    @Test
    fun everyLibraryScanAsksTheServerNotToCollapseCollections() {
        val requests = ArrayList<String>()
        MediaBrowserLibrary({ p -> requests += p; serve(p) }, vectors["userId"]!!.jsonPrimitive.content, "jellyfin")
            .scan(includeHidden = true, hiddenRead = emptySet())
        val scans = requests.filter { it.substringBefore('?').endsWith("/Items") && "Recursive=true" in it && "ParentId=" in it }
        assertTrue("some library scans were asked", scans.isNotEmpty())
        for (p in scans) assertTrue("no CollapseBoxSetItems=false in $p", "&CollapseBoxSetItems=false" in p)
    }

    /** Answers taken from the JS itself (parseMusicVideoFromPlex), its "( )" quirk included. */
    @Test
    fun musicVideoTitlesSplitAsTheWebSplitsThem() {
        assertEquals("One More Time" to "Daft Punk", MusicTitle.musicVideo("Daft Punk - One More Time (Official Video) [HD]", null, null))
        assertEquals("Bohemian Rhapsody" to "Queen", MusicTitle.musicVideo("Bohemian Rhapsody by Queen", null, null))
        assertEquals("Song" to "Artist", MusicTitle.musicVideo("Artist feat. Someone - Song ft. Other (1999)", null, null))
        assertEquals("Just A Title" to null, MusicTitle.musicVideo("Just A Title", null, null))
        assertTrue(MusicTitle.musicVideo("Daft Punk - One More Time", "Daft Punk Official", null).second == "Daft Punk Official")
    }

    @Test
    fun embyDolbyVisionProfiles() {
        assertEquals(5, MediaBrowserLibrary.embyDoviProfile("DoviProfile50"))
        assertEquals(8, MediaBrowserLibrary.embyDoviProfile("doviprofile81"))
        assertEquals(null, MediaBrowserLibrary.embyDoviProfile("Hdr10"))
    }

    /**
     * Library selection (LibrarySelectionTests.swift): a library switched off is skipped before
     * any request for its items, not fetched and dropped; the others scan as before.
     */
    @Test
    fun anExcludedLibraryIsNeverFetched() {
        val userId = vectors["userId"]!!.jsonPrimitive.content
        val library = MediaBrowserLibrary(::serve, userId, "jellyfin")
        val sections = library.sections("server", "Server")
        assertTrue("the fixture has more than one library", sections.size > 1)
        val off = sections.first()
        val requests = ArrayList<String>()
        val got = MediaBrowserLibrary({ p -> requests += p; serve(p) }, userId, "jellyfin").scan(excluded = setOf(off.key))
        assertTrue("no request names ${off.key}", requests.none { "ParentId=${off.key}" in it })
        val all = MediaBrowserLibrary(::serve, userId, "jellyfin").scan()
        assertTrue("fewer items without ${off.title}", got.size < all.size)
        assertEquals("everything else is unchanged", all.filter { it in got }, got)
    }
}
