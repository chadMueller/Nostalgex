package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.ServerResolve
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.InetSocketAddress
import java.util.concurrent.CopyOnWriteArrayList

/**
 * The plain home address on the wire (#399): servers on localhost stand in for the home address and for the relay, the names are ones
 * that never resolve (a router that blocks plex.direct). Which addresses are tried at all is PlainAddressTest; this is what a probe of one
 * does: the token stays home until the machine id has matched, and a redirect, a refusal or silence falls through to the relay.
 */
class PlainAddressProbeTest {
    private class Stand(var status: Int = 200, var body: String = "", var location: String? = null) {
        val seen = CopyOnWriteArrayList<String>()
        val tokens = CopyOnWriteArrayList<String>()
        val server: HttpServer = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0).apply {
            createContext("/") { ex ->
                seen += ex.requestURI.path
                ex.requestHeaders.getFirst("X-Plex-Token")?.let { tokens += it }
                ex.requestURI.rawQuery?.takeIf { "X-Plex-Token" in it }?.let { tokens += it }
                location?.let { ex.responseHeaders.add("Location", it) }
                val bytes = body.toByteArray()
                ex.sendResponseHeaders(status, if (bytes.isEmpty()) -1 else bytes.size.toLong())
                if (bytes.isNotEmpty()) ex.responseBody.use { it.write(bytes) } else ex.responseBody.close()
            }
            start()
        }
        val url get() = "http://127.0.0.1:${server.address.port}"
        fun stop() = server.stop(0)
    }

    private val stands = ArrayList<Stand>()
    private fun stand(status: Int = 200, body: String = "", location: String? = null) = Stand(status, body, location).also { stands += it }
    @After fun stopAll() = stands.forEach { it.stop() }

    private fun plexAnswer(machine: String) = """{"MediaContainer":{"machineIdentifier":"$machine","version":"1.41.0"}}"""
    private val client = PlexClient("client-id", "1.0.0")
    private fun resource(machine: String? = "mach-a"): JsonObject =
        Json.parseToJsonElement("""{"name":"Home"${if (machine != null) ""","clientIdentifier":"$machine"""" else ""}}""") as JsonObject

    /** The names that a router blocks: they never resolve. */
    private val blockedName = ServerResolve.Conn("https://192-168-1-5.abc.plex.direct.invalid:32400", local = true, relay = false)
    private val blockedPublic = ServerResolve.Conn("https://203-0-113-9.abc.plex.direct.invalid:32400", local = false, relay = false)

    private fun resolve(plain: Stand?, relay: Stand, machine: String? = "mach-a", extra: List<ServerResolve.Conn> = emptyList()): ServerResolve.Conn? = runBlocking {
        val conns = extra + listOf(blockedName, blockedPublic, ServerResolve.Conn(relay.url, local = false, relay = true))
        client.resolveAddress(resource(machine), conns, listOfNotNull(plain?.url))
    }

    @Test fun theHomeAddressIsTakenOverTheRelayWhenItIsThisServer() {
        val plain = stand(body = plexAnswer("mach-a")); val relay = stand(body = plexAnswer("mach-a"))
        assertEquals(plain.url, resolve(plain, relay)?.uri)
    }

    @Test fun noTokenIsSentToItNoMatterHowItAnswers() {
        val plain = stand(body = plexAnswer("mach-a")); val relay = stand(body = plexAnswer("mach-a"))
        resolve(plain, relay)
        assertEquals("/identity", plain.seen.single())
        assertTrue("no X-Plex-Token in header or query: ${plain.tokens}", plain.tokens.isEmpty())
    }

    @Test fun anotherServersMachineIdIsTurnedDownAndTheRelayIsTaken() {
        val plain = stand(body = plexAnswer("mach-someone-else")); val relay = stand(body = plexAnswer("mach-a"))
        assertEquals(relay.url, resolve(plain, relay)?.uri)
    }

    @Test fun anAnswerThatIsNotPlexIsTurnedDown() {
        for (page in listOf("<html>router login</html>", "", "{}", """{"MediaContainer":{}}""")) {
            val plain = stand(body = page); val relay = stand(body = plexAnswer("mach-a"))
            assertEquals("body: $page", relay.url, resolve(plain, relay)?.uri)
        }
    }

    @Test fun noMachineIdOnFileMeansNoPlainAddress() {
        val plain = stand(body = plexAnswer("mach-a")); val relay = stand(body = plexAnswer("mach-a"))
        assertEquals("there is nothing to match the answer against", relay.url, resolve(plain, relay, machine = null)?.uri)
    }

    @Test fun aServerThatWillNotTakeHttpFallsThroughToTheRelay() {
        for (code in listOf(401, 403, 404, 426, 500, 502)) {
            val plain = stand(status = code, body = plexAnswer("mach-a")); val relay = stand(body = plexAnswer("mach-a"))
            assertEquals("HTTP $code", relay.url, resolve(plain, relay)?.uri)
        }
    }

    @Test fun aRedirectIsNotFollowed() {
        val elsewhere = stand(body = plexAnswer("mach-a"))
        for (code in listOf(301, 302, 307, 308)) {
            val plain = stand(status = code, location = elsewhere.url + "/identity"); val relay = stand(body = plexAnswer("mach-a"))
            assertEquals("HTTP $code", relay.url, resolve(plain, relay)?.uri)
        }
        assertTrue("nothing asked the place it pointed to: ${elsewhere.seen}", elsewhere.seen.isEmpty())
    }

    @Test fun silenceFallsThroughQuickly() {
        val plain = stand(body = plexAnswer("mach-a")); plain.stop()
        val relay = stand(body = plexAnswer("mach-a"))
        val t = System.nanoTime()
        assertEquals(relay.url, resolve(plain, relay)?.uri)
        assertTrue("a closed port is refused at once, not waited out", (System.nanoTime() - t) / 1_000_000 < 3_000)
    }

    @Test fun aSecureHomeAddressThatAnswersBeatsThePlainOne() {
        val secure = stand(body = plexAnswer("mach-a")) // listed local, so the resolver ranks it first
        val plain = stand(body = plexAnswer("mach-a")); val relay = stand(body = plexAnswer("mach-a"))
        assertEquals(secure.url, resolve(plain, relay, extra = listOf(ServerResolve.Conn(secure.url, local = true, relay = false)))?.uri)
    }

    @Test fun noPlainAddressAndNothingElseAnsweringIsNull() {
        val relay = stand(status = 503)
        assertNull(resolve(null, relay))
    }

    @Test fun aSavedPlainAddressIsCheckedWithoutFollowingARedirect() {
        val elsewhere = stand(body = plexAnswer("mach-a"))
        val plain = stand(status = 302, location = elsewhere.url + "/identity")
        val saved = PlexServer("Home", "mach-a", plain.url, "secret", plain = true)
        try { runBlocking { client.identity(saved) }; fail("a redirect is not an answer") } catch (e: PlexHttpException) { assertEquals(302, e.code) }
        assertTrue(elsewhere.seen.isEmpty())
        assertTrue(plain.tokens.isEmpty())
    }

    @Test fun aSavedPlainAddressThatAnswersAsAnotherServerIsAnotherServer() {
        val plain = stand(body = plexAnswer("mach-b"))
        val saved = PlexServer("Home", "mach-a", plain.url, "secret", plain = true)
        try { runBlocking { client.identity(saved) }; fail() } catch (e: PlexClient.AnotherServerException) { assertFalse(plain.seen.isEmpty()) }
    }
}
