package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.EveryLibraryFailed
import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.ScanGaps
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.io.IOException
import java.net.InetSocketAddress
import java.net.ServerSocket

/**
 * #393, the saved address: a server found on its public address at sign-in kept using it after the network was fixed, and every
 * refresh failed. A read that finds the saved address unreachable now looks the server up again and uses the address that answers.
 * Here the "dead" address is a port nothing listens on, the live one a fake Plex, and the lookup a stub for plex.tv.
 */
class AddressRecoveryTest {
    private lateinit var live: HttpServer
    private lateinit var liveServer: PlexServer
    private lateinit var deadServer: PlexServer
    @Volatile private var liveStatus = 200
    private val liveHits = java.util.Collections.synchronizedList(ArrayList<String>())

    @Before fun start() {
        live = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        live.createContext("/") { ex ->
            liveHits += ex.requestURI.path
            if (liveStatus != 200) { ex.sendResponseHeaders(liveStatus, -1); ex.close(); return@createContext }
            val body = when (ex.requestURI.path) {
                "/library/sections" -> """{"MediaContainer":{"Directory":[{"key":"1","type":"movie","title":"Movies"}]}}"""
                "/library/sections/1/all" -> """{"MediaContainer":{"totalSize":2,"Metadata":[""" +
                    """{"ratingKey":"m1","type":"movie","title":"One","duration":5400000},{"ratingKey":"m2","type":"movie","title":"Two","duration":5400000}]}}"""
                else -> """{"MediaContainer":{}}"""
            }.toByteArray()
            ex.sendResponseHeaders(200, body.size.toLong())
            ex.responseBody.use { it.write(body) }
        }
        live.start()
        liveServer = PlexServer("Basement", "machine1", "http://127.0.0.1:${live.address.port}", "tok2")
        // A port that was just free and has nothing on it: connecting is refused at once.
        val port = ServerSocket(0).use { it.localPort }
        deadServer = PlexServer("Basement", "machine1", "http://127.0.0.1:$port", "tok1", owned = false)
    }

    @After fun stop() = live.stop(0)

    private fun scanOn(s: PlexServer, gaps: ScanGaps = ScanGaps()): List<MediaItem> =
        runBlocking { PlexLibrary(PlexClient("c", "1"), 0).scan(s, PlexLibrary.Progress { }, gaps = gaps) }

    @Test fun aDeadSavedAddressIsLookedUpAgainAndTheAnsweringOneIsRead() = runBlocking {
        var moved: Pair<String, String>? = null
        var asked = 0
        val items = AddressRecovery.readWithRecovery(
            deadServer,
            find = { s -> asked++; AddressRecovery.movedTo(s, listOf(liveServer)) },
            onMoved = { from, to -> moved = from.url to to.url },
        ) { s -> scanOn(s) }
        assertEquals(listOf("m1", "m2"), items.map { it.ratingKey })
        assertEquals(1, asked)
        assertEquals(deadServer.url to liveServer.url, moved)
        // The items carry the address that answered, for playback.
        assertTrue(items.all { it.serverUrl == liveServer.url })
    }

    @Test fun aServerThatHasNotMovedIsNotAskedAgainAndTheFirstErrorStands() = runBlocking {
        try {
            AddressRecovery.readWithRecovery(deadServer, find = { s -> AddressRecovery.movedTo(s, listOf(deadServer)) }) { s -> scanOn(s) }
            fail("should have failed")
        } catch (e: IOException) {
            assertTrue(e !is EveryLibraryFailed)
        }
        Unit
    }

    @Test fun aServerThatAnswersWithItsOwnErrorIsNotLookedUpAgain() = runBlocking {
        liveStatus = 500
        var asked = 0
        try {
            AddressRecovery.readWithRecovery(liveServer, find = { asked++; null }) { s -> scanOn(s) }
            fail("should have failed")
        } catch (e: PlexHttpException) {
            assertEquals(500, e.code)
        }
        assertEquals(0, asked)
    }

    @Test fun aGatewayWithNothingBehindItIsLookedUpAgain() = runBlocking {
        liveStatus = 502
        var asked = 0
        try {
            AddressRecovery.readWithRecovery(liveServer, find = { asked++; null }) { s -> scanOn(s) }
            fail("should have failed")
        } catch (e: PlexHttpException) {
            assertEquals(502, e.code)
        }
        assertEquals(1, asked)
    }

    @Test fun anAddressThatCannotBeLookedUpLeavesTheFirstError() = runBlocking {
        try {
            AddressRecovery.readWithRecovery(deadServer, find = { null }) { s -> scanOn(s) }
            fail("should have failed")
        } catch (e: IOException) {
            assertTrue(liveHits.isEmpty())
        }
        Unit
    }

    @Test fun everyLibraryFailingOnTimeoutsCountsAsUnreachable() {
        assertTrue(AddressRecovery.looksUnreachable(EveryLibraryFailed(java.net.SocketTimeoutException("timeout"))))
        assertTrue(AddressRecovery.looksUnreachable(java.net.UnknownHostException("gone")))
        assertTrue(AddressRecovery.looksUnreachable(EveryLibraryFailed(PlexHttpException(503, "u"))))
    }

    @Test fun theServersOwnErrorsAndRefusalsAreNotAWrongAddress() {
        for (code in listOf(400, 401, 403, 404, 500)) assertTrue("$code", !AddressRecovery.looksUnreachable(PlexHttpException(code, "u")))
        assertTrue(!AddressRecovery.looksUnreachable(EveryLibraryFailed(PlexHttpException(401, "u"))))
        assertTrue(!AddressRecovery.looksUnreachable(PlexClient.PlexUnauthorizedException(401)))
        assertTrue(!AddressRecovery.looksUnreachable(IllegalStateException("x")))
    }

    @Test fun movedToNeedsTheSameMachineOnAnotherAddress() {
        val other = PlexServer("Other", "machine2", "http://elsewhere", "t")
        assertNull(AddressRecovery.movedTo(deadServer, listOf(other)))
        assertNull(AddressRecovery.movedTo(deadServer, listOf(deadServer)))
        assertEquals(liveServer.url, AddressRecovery.movedTo(deadServer, listOf(other, liveServer))!!.url)
    }

    @Test fun theSameServerWrittenAnotherWayIsNotAMove() {
        val raw = PlexServer("Home", "machine9", "http://192.168.1.5:32400", "t")
        val direct = raw.copy(url = "https://192-168-1-5.abcdef0123456789.plex.direct:32400")
        assertTrue(AddressRecovery.sameAddress(raw.url, direct.url))
        assertTrue(AddressRecovery.sameAddress("HTTPS://192-168-1-5.ABCDEF.plex.direct:32400/", raw.url))
        assertTrue(AddressRecovery.sameAddress("http://192.168.1.5", raw.url))
        assertNull(AddressRecovery.movedTo(raw, listOf(direct)))
        assertNull(AddressRecovery.movedTo(direct, listOf(raw)))
        // A different host or port is a different address.
        assertTrue(!AddressRecovery.sameAddress("http://192.168.1.6:32400", raw.url))
        assertTrue(!AddressRecovery.sameAddress("http://192.168.1.5:32401", raw.url))
        assertTrue(!AddressRecovery.sameAddress("https://192-168-1-6.abcdef.plex.direct:32400", raw.url))
        assertEquals("http://10.0.0.9:32400", AddressRecovery.movedTo(raw, listOf(raw.copy(url = "http://10.0.0.9:32400")))!!.url)
    }

    @Test fun replacingKeepsTheOrderAndTheOtherServers() {
        val other = PlexServer("Other", "machine2", "http://elsewhere", "t")
        val out = AddressRecovery.replaced(listOf(other, deadServer), liveServer)
        assertEquals(listOf("machine2", "machine1"), out.map { it.machineIdentifier })
        assertEquals(listOf("http://elsewhere", liveServer.url), out.map { it.url })
    }
}
