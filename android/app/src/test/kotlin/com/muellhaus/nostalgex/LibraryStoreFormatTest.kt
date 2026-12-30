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

    // A rescan that is killed or cancelled partway must leave the saved guide as it was: the copy is replaced only by a whole new one.

    @Test fun aSaveThatWasKilledHalfWayLeavesTheOldGuideToBeReadAndTheNextSaveReplacesIt() {
        val dir = tmp.newFolder()
        val store = LibraryStore(dir)
        store.save(emptyList(), listOf(item), emptyList())
        // A kill while the new copy was being written leaves a part of it next to the old one.
        File(dir, "library.json.tmp").writeText("""{"format":12,"servers":[],"items":[{"ratingKey":"half""")
        val back = store.load(emptyList())
        assertNotNull(back)
        assertEquals(listOf("United Kingdom"), back!!.items.single().countries)
        val newer = MediaItem("n", countries = listOf("France"))
        store.save(emptyList(), listOf(newer, item), emptyList())
        assertEquals(2, store.load(emptyList())!!.items.size)
    }

    @Test fun readingAGuideNeverDeletesIt() {
        val dir = tmp.newFolder()
        val store = LibraryStore(dir)
        store.save(emptyList(), listOf(item), emptyList())
        repeat(3) { assertNotNull(store.load(emptyList())) }
        assertNotNull(store.savedAtMs())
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

    private val second = PlexServer("Second", "mach-b", "http://192.168.1.6:32400", "token-second")

    /** A format 11 guide of two servers that number their titles and collections alike (both have a "11" and a collection "900"). */
    private fun twoServerGuide(): File {
        val dir = tmp.newFolder()
        val json = Json { explicitNulls = false }
        val a = MediaItem("11", "A Show", "episode", 40, 0, serverUrl = home.url, showKey = "10")
        val b = MediaItem("11", "B Show", "episode", 40, 0, serverUrl = second.url, showKey = "10")
        val ca = ServerCollection("${home.url}:900", "Marvel", listOf("11"), home.url)
        val cb = ServerCollection("${second.url}:900", "Bond", listOf("11"), second.url)
        File(dir, "library.json").writeText(
            """{"format":11,"servers":["mach-a@${home.url}","mach-b@${second.url}"],"items":[${json.encodeToString(a)},${json.encodeToString(b)}],"collections":[${json.encodeToString(ca)},${json.encodeToString(cb)}]}""",
        )
        return dir
    }

    @Test fun aFormat11GuideOfTwoServersThatShareANumberKeepsThemApart() {
        val dir = twoServerGuide()
        val back = LibraryStore(dir).load(listOf(home, second))!!
        assertEquals(listOf("mach-a:11", "mach-b:11"), back.items.map { it.id })
        assertEquals(listOf("token-home", "token-second"), back.items.map { it.serverToken })
        assertEquals(listOf("mach-a:900", "mach-b:900"), back.collections.map { it.id })
        assertEquals(listOf("mach-a", "mach-b"), back.collections.map { it.serverKey })
    }

    @Test fun aFormat11GuideOfTwoServersThatSwappedAddressesStillGivesEachItsOwn() {
        // Server A is reached at the address B had when the guide was saved, and B at A's: the header says who was who.
        val a = home.copy(url = second.url, token = "token-a-now")
        val b = second.copy(url = home.url, token = "token-b-now")
        val back = LibraryStore(twoServerGuide()).load(listOf(a, b))!!
        assertEquals(listOf("mach-a:11", "mach-b:11"), back.items.map { it.id })
        assertEquals(listOf("token-a-now", "token-b-now"), back.items.map { it.serverToken })
        assertEquals(listOf(second.url, home.url), back.items.map { it.serverUrl })
        assertEquals(listOf("mach-a:900", "mach-b:900"), back.collections.map { it.id })
    }

    @Test fun theAddressesOfAFormat11GuideAreReadFromItsHeader() {
        val dir = twoServerGuide()
        assertEquals(mapOf(home.url to "mach-a", second.url to "mach-b"), LibraryStore(dir).legacyAddressKeys())
        // A server that gave no id is its address.
        File(dir, "library.json").writeText("""{"format":11,"servers":["@http://nas:32400","mach-c@http://[fe80::1]:32400"],"items":[],"collections":[]}""")
        assertEquals(mapOf("http://nas:32400" to "http://nas:32400", "http://[fe80::1]:32400" to "mach-c"), LibraryStore(dir).legacyAddressKeys())
    }

    @Test fun onlyAFormat11GuideHasAddressesToRead() {
        val store = LibraryStore(tmp.newFolder())
        assertEquals("no file", emptyMap<String, String>(), store.legacyAddressKeys())
        store.save(listOf(home), listOf(episode), emptyList())
        assertEquals("a guide of now names ids, not addresses", emptyMap<String, String>(), store.legacyAddressKeys())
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
