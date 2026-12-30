package com.muellhaus.nostalgex

import com.muellhaus.nostalgex.plex.PlexClient
import com.muellhaus.nostalgex.plex.PlexServer
import com.muellhaus.nostalgex.plex.SavedAddress
import com.muellhaus.nostalgex.plex.SavedServers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

/**
 * #399: the plain home address is never written to disk. A server on it is saved at the address it had before, found again at every
 * launch with every rule, and dropped when the network changes.
 */
class PlainNeverSavedTest {
    private val secure = "https://192-168-1-5.abc.plex.direct:32400"
    private val plainUrl = "http://192.168.1.5:32400"
    private fun saved() = PlexServer("Home", "m1", secure, "tok")
    private fun onPlain(from: PlexServer = saved()) = SavedAddress.movedTo(from, plainUrl, "tok")

    @Test fun `a server on its plain address is saved at the address it had`() {
        val out = SavedServers.storable(listOf(onPlain()), listOf(saved()))
        assertEquals(secure, out.single().url)
        assertFalse(out.single().plain)
    }

    @Test fun `a server with no earlier address is saved at the listed fallback, a relay one marked as the relay`() {
        val relay = "https://1-2-3-4.abc.plex.direct:8443"
        val none = PlexServer("Home", "m1", plainUrl, "tok", plain = true, fallbackUrl = relay)
        val out = SavedServers.storable(listOf(none), emptyList()).single()
        assertEquals(relay, out.url)
        assertTrue(out.relay)
        val secureFallback = SavedServers.storable(listOf(none.copy(fallbackUrl = secure)), emptyList()).single()
        assertEquals(secure, secureFallback.url)
        assertFalse(secureFallback.relay)
    }

    @Test fun `a server with no address at all is saved with none, to be looked up at plex tv`() {
        val out = SavedServers.storable(listOf(PlexServer("Home", "m1", plainUrl, "tok", plain = true)), emptyList()).single()
        assertEquals("", out.url)
        assertTrue(out.relay)
        // and an empty address is a failed answer, which sends the check to plex.tv
        assertTrue(runCatching { runBlocking { PlexClient("c", "1").identity(out) } }.exceptionOrNull() is IOException)
    }

    @Test fun `a server that is not on a plain address is saved as it is`() {
        val s = saved()
        assertEquals(listOf(s), SavedServers.storable(listOf(s), listOf(s)))
    }

    @Test fun `the plain flag and its fallback are never in what is written`() {
        val json = Json.encodeToString(onPlain().copy(fallbackUrl = secure))
        assertFalse(json, json.contains("plain"))
        assertFalse(json, json.contains("fallback"))
    }

    @Test fun `the plain address is read while in use, never read back after a restart, and gone when dropped`() {
        val store = LocalPlexSignInTest.MemoryPrefs()
        val prefs = Prefs(store)
        prefs.saveAccountSignIn("acct", listOf(saved()))
        prefs.servers = listOf(onPlain())
        assertEquals(plainUrl, prefs.servers.single().url)
        assertTrue(prefs.isServerAddress("$plainUrl/library/sections"))
        val raw = store.getString("servers", null).orEmpty()
        assertFalse(raw, raw.contains("192.168"))
        assertEquals(secure, Prefs(store).servers.single().url)
        assertFalse(Prefs(store).servers.single().plain)
        assertTrue(prefs.dropPlainAddresses())
        assertEquals(secure, prefs.servers.single().url)
        assertFalse(prefs.isServerAddress("$plainUrl/library/sections"))
        assertFalse(prefs.dropPlainAddresses())
    }

    @Test fun `a sign-in that found only the plain address saves the listed one and reads the plain one while in use`() {
        val store = LocalPlexSignInTest.MemoryPrefs()
        val prefs = Prefs(store)
        val found = PlexServer("Home", "m1", plainUrl, "tok", plain = true, fallbackUrl = secure)
        prefs.saveAccountSignIn("acct", listOf(found))
        assertEquals(plainUrl, prefs.servers.single().url)
        assertFalse(store.getString("servers", null).orEmpty().contains("192.168"))
        assertEquals(secure, Prefs(store).servers.single().url)
    }

    @Test fun `a server saved moving off the plain address to a secure one is no longer held as plain`() {
        val store = LocalPlexSignInTest.MemoryPrefs()
        val prefs = Prefs(store)
        prefs.saveAccountSignIn("acct", listOf(saved()))
        prefs.servers = listOf(onPlain())
        prefs.servers = listOf(SavedAddress.movedTo(prefs.servers.single(), secure, "tok"))
        assertEquals(secure, prefs.servers.single().url)
        assertFalse(prefs.dropPlainAddresses())
    }

    @Test fun `a local server typed in as an http address is a saved address and stays one`() {
        val store = LocalPlexSignInTest.MemoryPrefs()
        val prefs = Prefs(store)
        prefs.saveLocalPlexSignIn(PlexServer("NAS", "m2", "http://192.168.1.9:32400", ""))
        assertEquals("http://192.168.1.9:32400", Prefs(store).servers.single().url)
        assertTrue(prefs.isServerAddress("http://192.168.1.9:32400/status"))
    }

    @Test fun `moving onto the plain address keeps the saved address it came from as the one to save`() {
        val onPlain = onPlain()
        assertEquals(secure, onPlain.fallbackUrl)
        // a second move while on plain keeps it, and a move back to a secure address clears it
        assertEquals(secure, SavedAddress.movedTo(onPlain, "http://192.168.1.6:32400", "tok").fallbackUrl)
        assertNull(SavedAddress.movedTo(onPlain, secure, "tok").fallbackUrl)
    }

    @Test fun `plex tv's listed connections give the fallback, secure first then the relay, never a plain address`() {
        fun conn(uri: String, relay: Boolean) = buildJsonObject { put("uri", uri); put("relay", relay) }
        val resource = buildJsonObject {
            put("connections", buildJsonArray {
                add(conn("http://192.168.1.5:32400", false))
                add(conn("https://1-2-3-4.abc.plex.direct:8443", true))
                add(conn(secure, false))
            })
        }
        assertEquals(secure, PlexClient("c", "1").savedFallback(resource))
        val relayOnly = buildJsonObject { put("connections", buildJsonArray { add(conn("http://192.168.1.5:32400", false)); add(conn("https://1-2-3-4.abc.plex.direct:8443", true)) }) }
        assertEquals("https://1-2-3-4.abc.plex.direct:8443", PlexClient("c", "1").savedFallback(relayOnly))
        assertNull(PlexClient("c", "1").savedFallback(buildJsonObject { put("connections", buildJsonArray { add(conn("http://192.168.1.5:32400", false)) }) }))
    }
}
