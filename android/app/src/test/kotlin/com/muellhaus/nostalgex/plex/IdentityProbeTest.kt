package com.muellhaus.nostalgex.plex

import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress

/**
 * The probe behind every "is this address alive" question (#399): it carries no token (so whatever answers at an address that may be
 * another server's now never receives the account's), and an answer counts only when it is a Plex answer naming this server.
 */
class IdentityProbeTest {
    private lateinit var server: HttpServer
    private var status = 200
    private var body: String = ""
    private val tokensSeen = ArrayList<String?>()
    private val client = PlexClient("client-id", "1.0.0")
    private val base get() = "http://127.0.0.1:${server.address.port}"
    private fun saved(machine: String = "mach-a") = PlexServer("Home", machine, base, "secret-token")

    @Before fun start() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { ex ->
            tokensSeen += ex.requestHeaders.getFirst("X-Plex-Token") ?: ex.requestURI.rawQuery?.takeIf { "X-Plex-Token" in it }
            val bytes = body.toByteArray()
            ex.sendResponseHeaders(status, if (bytes.isEmpty()) -1 else bytes.size.toLong())
            if (bytes.isNotEmpty()) ex.responseBody.use { it.write(bytes) } else ex.responseBody.close()
        }
        server.start()
    }

    @After fun stop() = server.stop(0)

    private fun plexAnswer(machine: String) = """{"MediaContainer":{"machineIdentifier":"$machine","version":"1.41.0"}}"""

    private fun failure(server: PlexServer = saved()): Throwable? = runCatching { runBlocking { client.identity(server) } }.exceptionOrNull()

    @Test fun theProbeSendsNoTokenAndStillNamesTheClient() {
        val request = client.identityRequest("https://example.invalid:32400")
        assertNull(request.header("X-Plex-Token"))
        assertNull(request.url.queryParameter("X-Plex-Token"))
        assertEquals("client-id", request.header("X-Plex-Client-Identifier"))
        assertEquals("/identity", request.url.encodedPath)
    }

    @Test fun aSavedServerWithATokenIsProbedWithoutItAndTheTokenNeverReachesTheServer() {
        body = plexAnswer("mach-a")
        assertNull(failure())
        assertEquals(listOf<String?>(null), tokensSeen)
    }

    @Test fun anAnswerThatNamesAnotherServerIsAnotherServer() {
        body = plexAnswer("mach-other")
        assertTrue(failure() is PlexClient.AnotherServerException)
    }

    @Test fun aRoutersPageOrACaptivePortalThatAnswers200IsNotThisServer() {
        for (page in listOf("<html><body>Sign in to the network</body></html>", "OK", "", """{"hello":"world"}""", """{"MediaContainer":{}}""", """{"MediaContainer":{"machineIdentifier":""}}""", "{ not json")) {
            body = page
            val e = failure()
            assertTrue("\"$page\" -> $e", e is PlexClient.AnotherServerException)
        }
    }

    @Test fun aServerSavedWithNoIdAcceptsAnyReadablePlexAnswerButNotAPage() {
        body = plexAnswer("anything")
        assertNull(failure(saved(machine = "")))
        body = "<html>portal</html>"
        assertTrue(failure(saved(machine = "")) is PlexClient.AnotherServerException)
    }

    @Test fun aGatewayErrorIsAnHttpFailureTheAddressRecoveryReadsAsUnreachable() {
        status = 502; body = "<html>Bad gateway</html>"
        val e = failure()
        assertTrue(e is PlexHttpException && e.code == 502)
        assertTrue(SavedAddress.unreachable(e!!))
    }

    @Test fun everyShapeOfNotThisServerCountsAsADeadAddressForTheSavedAddressCheck() = runBlocking {
        for (page in listOf("<html>portal</html>", "", plexAnswer("mach-other"))) {
            body = page
            val outcome = SavedAddress.check(saved(), probe = client::identity, find = { null })
            assertTrue("\"$page\" -> $outcome", outcome is SavedAddress.Outcome.Dead)
        }
        body = plexAnswer("mach-a")
        assertEquals(SavedAddress.Outcome.Alive, SavedAddress.check(saved(), probe = client::identity, find = { fail("not asked"); null }))
    }

    @Test fun theMachineIdIsReadFromAPlexAnswerAndFromNothingElse() {
        assertEquals("abc", client.plexMachineId(plexAnswer("abc")))
        for (nope in listOf(null, "", "<html></html>", """{"MediaContainer":{}}""", """{"MediaContainer":[]}""", "[]", "null")) assertNull("$nope", client.plexMachineId(nope))
    }
}
