package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.PlaybackFailure
import com.muellhaus.nostalgex.engine.ServerIds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.UnknownHostException

/** #399: a saved Plex address that stops answering is mended at launch and on a failed play, once, without the viewer. */
class SavedAddressTest {
    private val lan = PlexServer("Home", "mach-a", "http://192.168.1.5:32400", "tok-a")
    private val publicAddress = PlexServer("Home", "mach-a", "https://203-0-113-9.abcdef0123456789.plex.direct:32400", "tok-a")
    private val other = PlexServer("Other", "mach-b", "http://192.168.1.9:32400", "tok-b")

    private class Calls {
        val probed = ArrayList<String>()
        val found = ArrayList<String>()
    }

    private fun check(c: Calls, dead: Set<String> = emptySet(), error: Throwable = ConnectException("refused"), moved: Map<String, PlexServer> = emptyMap(), server: PlexServer): SavedAddress.Outcome =
        runBlocking {
            SavedAddress.check(server,
                probe = { s -> c.probed += s.url; if (s.url in dead) throw error },
                find = { s -> c.found += s.url; moved[s.machineIdentifier] })
        }

    @Test fun anAddressThatAnswersCostsOneProbeAndNoLookUp() {
        val c = Calls()
        assertEquals(SavedAddress.Outcome.Alive, check(c, server = lan))
        assertEquals(listOf(lan.url), c.probed)
        assertTrue("plex.tv is not asked", c.found.isEmpty())
    }

    @Test fun aDeadSavedAddressIsLookedUpAndTheServerAtItsNewAddressIsReturnedWithItsToken() {
        val c = Calls()
        val newer = lan.copy(token = "tok-new")
        val outcome = check(c, dead = setOf(publicAddress.url), moved = mapOf("mach-a" to newer), server = publicAddress)
        assertEquals(SavedAddress.Outcome.Moved(newer), outcome)
        assertEquals(listOf(publicAddress.url), c.found)
    }

    @Test fun everyWayAnAddressCanBeDeadIsLookedUp() {
        for (e in listOf(ConnectException("refused"), SocketTimeoutException("timed out"), UnknownHostException("no such host"), PlexHttpException(502, "u"), PlexHttpException(504, "u"), PlexClient.AnotherServerException("u"))) {
            val c = Calls()
            val outcome = check(c, dead = setOf(publicAddress.url), error = e, moved = mapOf("mach-a" to lan), server = publicAddress)
            assertTrue("${e::class.simpleName}: $outcome", outcome is SavedAddress.Outcome.Moved)
        }
    }

    @Test fun aServerThatAnswersWithAnErrorOfItsOwnIsNotAWrongAddressAndPlexTvIsNotAsked() {
        for (e in listOf(PlexHttpException(500, "u"), PlexHttpException(404, "u"), PlexClient.PlexUnauthorizedException(401))) {
            val c = Calls()
            val outcome = check(c, dead = setOf(lan.url), error = e, moved = mapOf("mach-a" to publicAddress), server = lan)
            assertTrue("${e::class.simpleName}: $outcome", outcome is SavedAddress.Outcome.NotTheAddress)
            assertTrue(c.found.isEmpty())
        }
    }

    @Test fun aDeadAddressWithNoOtherAnswerIsDeadAndLeftAlone() {
        val c = Calls()
        val outcome = check(c, dead = setOf(publicAddress.url), server = publicAddress)
        assertTrue(outcome is SavedAddress.Outcome.Dead)
        assertEquals(listOf(publicAddress.url), c.found)
    }

    @Test fun aCancelIsACancelNotAVerdict() {
        try {
            runBlocking { SavedAddress.check(lan, probe = { throw CancellationException("switch") }, find = { fail("not asked"); null }) }
            fail("cancelled")
        } catch (e: CancellationException) {
            assertEquals("switch", e.message)
        }
    }

    @Test fun mendingPutsOnlyTheDeadServerOnItsNewAddressAndKeepsTheOrder() = runBlocking {
        val c = Calls()
        val mended = SavedAddress.mend(listOf(publicAddress, other)) { s ->
            SavedAddress.check(s, probe = { p -> c.probed += p.url; if (p.url == publicAddress.url) throw ConnectException("refused") }, find = { f -> c.found += f.url; lan })
        }
        assertTrue(mended.changed)
        assertEquals(listOf(lan, other), mended.servers)
        assertEquals(listOf(publicAddress to lan), mended.moves)
        assertEquals("the live one was probed and nothing else", listOf(publicAddress.url), c.found)
        assertTrue(other.url in c.probed)
    }

    @Test fun mendingWhenEverythingAnswersChangesNothing() = runBlocking {
        val mended = SavedAddress.mend(listOf(lan, other)) { SavedAddress.check(it, probe = {}, find = { fail("not asked"); null }) }
        assertFalse(mended.changed)
        assertEquals(listOf(lan, other), mended.servers)
    }

    /** tydude001's case: the router's DNS blocks plex.direct, the server was saved on its public address, that address stopped answering, the app is opened again. */
    @Test fun theSavedPublicAddressDiesTheNextLaunchMendsItAndTheOneAfterCostsOnlyAProbe() = runBlocking {
        var saved = listOf(publicAddress)
        val answering = mutableSetOf(lan.url)                    // the public address and the blocked name do not answer
        var lookUps = 0
        suspend fun launch(): SavedAddress.Mended {
            val mended = SavedAddress.mend(saved) { s ->
                SavedAddress.check(s, probe = { if (it.url !in answering) throw ConnectException("no route") }, find = { lookUps++; lan })
            }
            if (mended.changed) saved = mended.servers            // what prefs.servers keeps
            return mended
        }
        val first = launch()
        assertEquals(listOf(lan), first.servers)
        assertEquals(1, lookUps)
        assertEquals("saved: the next launch starts from the address that answers", listOf(lan), saved)
        val second = launch()
        assertFalse(second.changed)
        assertEquals("a live saved address is not looked up again", 1, lookUps)
    }

    @Test fun theSavedItemsAreMovedToTheNewAddressAndTokenSoThePictureIsAskedForThere() {
        val onPublic = MediaItem("11", "Film", "movie", 90, 0, serverID = "mach-a", serverUrl = publicAddress.url, serverToken = "tok-a")
        val onOther = MediaItem("21", "Film B", "movie", 90, 0, serverID = "mach-b", serverUrl = other.url, serverToken = "tok-b")
        val now = listOf(ServerIds.Current("mach-a", lan.url, "tok-new"), ServerIds.Current("mach-b", other.url, "tok-b"))
        val restamped = ServerIds.restamp(listOf(onPublic, onOther), now)
        assertEquals(lan.url, restamped[0].serverUrl)
        assertEquals("tok-new", restamped[0].serverToken)
        assertEquals("another server's items are untouched", onOther, restamped[1])
    }

    @Test fun aServerIsLookedUpOnceInTenMinutesHoweverManyProgrammesFail() {
        var now = 1_000_000L
        val limiter = SavedAddress.Limiter(cooldownMs = 10 * 60_000L) { now }
        assertTrue(limiter.allow("mach-a"))
        assertFalse("the same failure again", limiter.allow("mach-a"))
        assertTrue("another server has its own", limiter.allow("mach-b"))
        now += 9 * 60_000L
        assertFalse(limiter.allow("mach-a"))
        now += 2 * 60_000L
        assertTrue("ten minutes on", limiter.allow("mach-a"))
        assertFalse(limiter.allow("mach-a"))
    }

    @Test fun aServerThatWasMovedMayBeLookedUpAgainWhenItFailsOnTheNewAddress() {
        var now = 1_000_000L
        val limiter = SavedAddress.Limiter { now }
        assertTrue(limiter.allow("mach-a"))
        limiter.moved("mach-a")
        assertTrue(limiter.allow("mach-a"))
        assertFalse(limiter.allow("mach-a"))
    }

    @Test fun onlyTheFailuresAnUnreachableAddressCausesStartALookUp() {
        assertTrue(SavedAddress.worthALook(PlaybackFailure.ServerUnreachable("s")))
        assertTrue(SavedAddress.worthALook(PlaybackFailure.ServerTooSlow("s")))
        assertTrue(SavedAddress.worthALook(PlaybackFailure.Unknown("s")))
        assertFalse(SavedAddress.worthALook(PlaybackFailure.FileMissing("s")))
        assertFalse(SavedAddress.worthALook(PlaybackFailure.NotAuthorised("s")))
        assertFalse(SavedAddress.worthALook(PlaybackFailure.ServerRefused("s", 500)))
        assertFalse(SavedAddress.worthALook(PlaybackFailure.DeviceCannotRender("hevc")))
        assertFalse(SavedAddress.worthALook(PlaybackFailure.TranscodingUnavailable("s")))
        assertNull(null)
    }
}
