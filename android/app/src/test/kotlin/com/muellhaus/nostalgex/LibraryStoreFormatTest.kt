package com.muellhaus.nostalgex

import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.ServerCollection
import com.muellhaus.nostalgex.plex.PlexServer
import kotlinx.serialization.json.Json
import kotlinx.serialization.encodeToString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** A saved library from before items carried their server countries is read again, not used as it is. */
class LibraryStoreFormatTest {
    @get:Rule val tmp = TemporaryFolder()

    private val item = MediaItem("k", countries = listOf("United Kingdom"))

    @Test fun aLibrarySavedBeforeItemsCarriedCountriesIsNotUsed() {
        val dir = tmp.newFolder()
        val json = Json { explicitNulls = false }
        File(dir, "library.json").writeText("""{"format":10,"servers":[],"items":[${json.encodeToString(item)}]}""")
        assertNull(LibraryStore(dir).load(emptyList()))
    }

    @Test fun aLibrarySavedNowComesBackWithItsCountries() {
        val dir = tmp.newFolder()
        val store = LibraryStore(dir)
        store.save(emptyList(), listOf(item), emptyList())
        val back = store.load(emptyList())
        assertNotNull(back)
        assertEquals(listOf("United Kingdom"), back!!.items.single().countries)
    }

    // ── I-165: the saved guide is the server's, not an address's ─────────────────────────────────

    private val home = PlexServer("Home", "mach-a", "http://192.168.1.5:32400", "token-home")
    private val outside = PlexServer("Home", "mach-a", "https://plex.example.net:443", "token-out")
    private val episode = MediaItem("11", "A Show", "episode", 40, 0, serverID = "mach-a", serverUrl = home.url, showKey = "10")

    @Test fun aGuideSavedAtHomeIsUsedFromOutsideWithTheAddressAndTokenOfNow() {
        val store = LibraryStore(tmp.newFolder())
        store.save(listOf(home), listOf(episode), emptyList())
        val back = store.load(listOf(outside))!!.items.single()
        assertEquals("mach-a:11", back.id)
        assertEquals(outside.url, back.serverUrl)
        assertEquals("token-out", back.serverToken)
    }

    @Test fun aGuideOfOtherServersIsNotUsed() {
        val store = LibraryStore(tmp.newFolder())
        store.save(listOf(home), listOf(episode), emptyList())
        assertNull(store.load(listOf(PlexServer("Other", "mach-b", home.url, "t"))))
        assertNull("one of two servers is not the same guide", store.load(listOf(home, PlexServer("Other", "mach-b", "http://x:1", "t"))))
    }

    @Test fun aServerThatGaveNoIdIsToldByItsAddress() {
        val noId = PlexServer("Nas", "", "http://nas:32400", "t1")
        val store = LibraryStore(tmp.newFolder())
        store.save(listOf(noId), listOf(MediaItem("1", serverUrl = noId.url)), emptyList())
        assertNotNull(store.load(listOf(noId)))
        assertNull(store.load(listOf(noId.copy(url = "http://nas:32401"))))
    }

    /** What release 19 and before saved: format 11, the header "<machine id>@<address>", items with an address and no server id, collections under the address. */
    @Test fun aGuideSavedByTheBuildBeforeIsReadAndCarriedOver() {
        val dir = tmp.newFolder()
        val json = Json { explicitNulls = false }
        val old = MediaItem("11", "A Show", "episode", 40, 0, serverUrl = home.url, showKey = "10")
        val collection = ServerCollection("${home.url}:900", "Marvel", listOf("11"), home.url)
        File(dir, "library.json").writeText(
            """{"format":11,"servers":["mach-a@${home.url}"],"items":[${json.encodeToString(old)}],"collections":[${json.encodeToString(collection)}]}""",
        )
        // From outside, as saved at home: the same server.
        val back = LibraryStore(dir).load(listOf(outside))!!
        val item = back.items.single()
        assertEquals("mach-a:11", item.id)
        assertEquals(outside.url, item.serverUrl)
        assertEquals("token-out", item.serverToken)
        assertEquals(ServerCollection("mach-a:900", "Marvel", listOf("11"), "mach-a"), back.collections.single())
        // And the same address, with the item put on its server as before.
        assertEquals("token-home", LibraryStore(dir).load(listOf(home))!!.items.single().serverToken)
        // Another server's guide is not this one's.
        assertNull(LibraryStore(dir).load(listOf(PlexServer("Other", "mach-b", home.url, "t"))))
    }

    @Test fun aJellyfinGuideIsKeptPerServerAndUser() {
        val jf = PlexServer("Jelly", "srv1/userA", "http://nas:8096", "tj")
        val store = LibraryStore(tmp.newFolder())
        store.save(listOf(jf), listOf(MediaItem("abc", serverID = "srv1", serverUrl = jf.url)), emptyList())
        val moved = jf.copy(url = "https://jelly.example.net", token = "tj2")
        val item = store.load(listOf(moved))!!.items.single()
        assertEquals("srv1:abc", item.id)
        assertEquals("https://jelly.example.net", item.serverUrl)
        assertEquals("tj2", item.serverToken)
        assertNull("another user of the same server has a guide of his own", store.load(listOf(jf.copy(machineIdentifier = "srv1/userB"))))
    }
}
