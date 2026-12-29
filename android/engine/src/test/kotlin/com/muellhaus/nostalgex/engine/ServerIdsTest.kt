package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/** I-165: a server is told by its id, not its address; what was saved under an address is carried over. */
class ServerIdsTest {
    private val home = ServerIds.Current("mach-a", "http://192.168.1.5:32400", "token-home")

    @Test fun anIdIsTheMachineIdentifierOrNothing() {
        assertEquals("mach-a", ServerIds.idOf("mach-a"))
        assertEquals("srv", ServerIds.idOf("srv/user-1"))
        assertNull(ServerIds.idOf(""))
        assertNull(ServerIds.idOf(null))
        assertNull("an address standing in for one", ServerIds.idOf("http://192.168.1.5:32400"))
        assertNull("a Jellyfin sign-in with no server id", ServerIds.idOf("/user-1"))
        assertEquals("mach-a", ServerIds.key("mach-a", "http://x"))
        assertEquals("http://x", ServerIds.key(null, "http://x"))
        assertEquals("http://x", ServerIds.key("", "http://x"))
    }

    @Test fun anItemSavedAtHomeIsOnTheServerNowReachedFromOutside() {
        val saved = listOf(MediaItem("1", serverID = "mach-a", serverUrl = "http://192.168.1.5:32400"), MediaItem("2", serverID = "mach-a", serverUrl = "http://192.168.1.5:32400"))
        val outside = ServerIds.Current("mach-a", "https://plex.example.net:443", "token-out")
        val back = ServerIds.restamp(saved, listOf(outside))
        assertEquals(listOf("https://plex.example.net:443", "https://plex.example.net:443"), back.map { it.serverUrl })
        assertEquals(listOf("token-out", "token-out"), back.map { it.serverToken })
        assertEquals(listOf("mach-a:1", "mach-a:2"), back.map { it.id })
    }

    @Test fun aCopyFromBeforeItemsCarriedAnIdIsPutOnTheServerItsAddressHad() {
        val old = listOf(MediaItem("1", serverUrl = "http://192.168.1.5:32400"), MediaItem("2", serverUrl = "http://nas:8096"))
        val servers = listOf(ServerIds.Current("mach-a", "https://plex.example.net:443", "ta"), ServerIds.Current("jf-1", "http://nas:8096", "tj"))
        val back = ServerIds.restamp(old, servers, mapOf("http://192.168.1.5:32400" to "mach-a", "http://nas:8096" to "jf-1"))
        assertEquals(listOf("mach-a:1", "jf-1:2"), back.map { it.id })
        assertEquals(listOf("https://plex.example.net:443", "http://nas:8096"), back.map { it.serverUrl })
        assertEquals(listOf("ta", "tj"), back.map { it.serverToken })
    }

    @Test fun aServerWithNoIdIsToldByItsAddress() {
        val items = listOf(MediaItem("1", serverUrl = "http://nas:32400"), MediaItem("2", serverUrl = "http://gone:32400"))
        val back = ServerIds.restamp(items, listOf(ServerIds.Current("", "http://nas:32400", "t")))
        assertEquals(listOf("t", null), back.map { it.serverToken })
        assertEquals(listOf("1", "2"), back.map { it.id })
    }

    @Test fun anItemOfAServerNoLongerSignedInKeepsItsIdAndGetsNoToken() {
        val back = ServerIds.restamp(listOf(MediaItem("1", serverID = "gone", serverUrl = "http://x:1", serverToken = "old")), listOf(home))
        assertEquals("gone:1", back.single().id)
        assertNull(back.single().serverToken)
    }

    @Test fun nothingChangesWhenNothingMoved() {
        val item = MediaItem("1", serverID = "mach-a", serverUrl = home.url, serverToken = home.token)
        assertSame(item, ServerIds.restamp(listOf(item), listOf(home)).single())
    }

    // ── Collection ids ──────────────────────────────────────────────────────────────────────────

    @Test fun aCollectionSwitchedOnByAddressIsCarriedToTheServerId() {
        val on = setOf("http://192.168.1.5:32400:123", "http://192.168.1.5:32400:77", "mach-a:5")
        val carried = ServerIds.migrateCollectionIds(on, mapOf("http://192.168.1.5:32400" to "mach-a"))
        assertEquals(setOf("mach-a:123", "mach-a:77", "mach-a:5"), carried)
        // Again: nothing more to carry.
        assertEquals(carried, ServerIds.migrateCollectionIds(carried, mapOf("http://192.168.1.5:32400" to "mach-a")))
    }

    @Test fun withOneServerACollectionOfAnAddressItHadBeforeItMovedIsThatServers() {
        val carried = ServerIds.migrateCollectionIds(setOf("http://192.168.1.5:32400:123"), mapOf("https://plex.example.net:443" to "mach-a"))
        assertEquals(setOf("mach-a:123"), carried)
    }

    @Test fun withTwoServersAnUnknownAddressIsLeftAlone() {
        val ids = setOf("http://elsewhere:32400:9")
        assertEquals(ids, ServerIds.migrateCollectionIds(ids, mapOf("http://a:1" to "a", "http://b:1" to "b")))
    }

    @Test fun savedCollectionsFollowTheirServer() {
        val c = ServerCollection("http://192.168.1.5:32400:123", "Marvel", listOf("1", "2"), "http://192.168.1.5:32400")
        val back = ServerIds.migrateCollections(listOf(c), mapOf("http://192.168.1.5:32400" to "mach-a")).single()
        assertEquals(ServerCollection("mach-a:123", "Marvel", listOf("1", "2"), "mach-a"), back)
        assertSame(back, ServerIds.migrateCollections(listOf(back), mapOf("http://192.168.1.5:32400" to "mach-a")).single())
    }

    @Test fun aCollectionFindsItsItemsUnderTheServerKey() {
        val items = listOf(MediaItem("1", "A", serverID = "mach-a", serverUrl = "http://h:1"), MediaItem("1", "B", serverID = "mach-b", serverUrl = "http://i:1"))
        val index = Collections.indexLibrary(items) { it.serverKey }
        assertEquals(setOf("mach-a", "mach-b"), index.keys)
        assertEquals("B", Collections.resolveMembers(listOf("1"), index["mach-b"]).single().title)
        assertEquals("A", Collections.resolveMembers(listOf("1"), index["mach-a"]).single().title)
    }
}
