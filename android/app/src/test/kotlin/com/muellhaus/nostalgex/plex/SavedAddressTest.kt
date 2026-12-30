package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.PlaybackFailure
import com.muellhaus.nostalgex.engine.ServerIds
import kotlinx.coroutines.CancellationException
import com.muellhaus.nostalgex.engine.BackgroundPass
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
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
    private val direct = PlexServer("Home", "mach-a", "https://192-168-1-5.abcdef0123456789.plex.direct:32400", "tok-a")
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
        assertEquals(SavedAddress.Outcome.Alive, check(c, server = direct))
        assertEquals(listOf(direct.url), c.probed)
        assertTrue("plex.tv is not asked", c.found.isEmpty())
    }

    @Test fun aDeadSavedAddressIsLookedUpAndTheServerAtItsNewAddressIsReturnedWithItsToken() {
        val c = Calls()
        val newer = direct.copy(token = "tok-new")
        val outcome = check(c, dead = setOf(publicAddress.url), moved = mapOf("mach-a" to newer), server = publicAddress)
        assertEquals(SavedAddress.Outcome.Moved(newer), outcome)
        assertEquals(listOf(publicAddress.url), c.found)
    }

    @Test fun everyWayAnAddressCanBeDeadIsLookedUp() {
        for (e in listOf(ConnectException("refused"), SocketTimeoutException("timed out"), UnknownHostException("no such host"), PlexHttpException(502, "u"), PlexHttpException(504, "u"), PlexClient.AnotherServerException("u"))) {
            val c = Calls()
            val outcome = check(c, dead = setOf(publicAddress.url), error = e, moved = mapOf("mach-a" to direct), server = publicAddress)
            assertTrue("${e::class.simpleName}: $outcome", outcome is SavedAddress.Outcome.Moved)
        }
    }

    @Test fun aServerThatAnswersWithAnErrorOfItsOwnIsNotAWrongAddressAndPlexTvIsNotAsked() {
        for (e in listOf(PlexHttpException(500, "u"), PlexHttpException(404, "u"), PlexClient.PlexUnauthorizedException(401))) {
            val c = Calls()
            val outcome = check(c, dead = setOf(direct.url), error = e, moved = mapOf("mach-a" to publicAddress), server = direct)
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
            runBlocking { SavedAddress.check(direct, probe = { throw CancellationException("switch") }, find = { fail("not asked"); null }) }
            fail("cancelled")
        } catch (e: CancellationException) {
            assertEquals("switch", e.message)
        }
    }

    @Test fun mendingPutsOnlyTheDeadServerOnItsNewAddressAndKeepsTheOrder() = runBlocking {
        val c = Calls()
        val mended = SavedAddress.mend(listOf(publicAddress, other)) { s ->
            SavedAddress.check(s, probe = { p -> c.probed += p.url; if (p.url == publicAddress.url) throw ConnectException("refused") }, find = { f -> c.found += f.url; direct })
        }
        assertTrue(mended.changed)
        assertEquals(listOf(direct, other), mended.servers)
        assertEquals(listOf(publicAddress to direct), mended.moves)
        assertEquals("the live one was probed and nothing else", listOf(publicAddress.url), c.found)
        assertTrue(other.url in c.probed)
    }

    @Test fun mendingWhenEverythingAnswersChangesNothing() = runBlocking {
        val mended = SavedAddress.mend(listOf(direct, other)) { SavedAddress.check(it, probe = {}, find = { fail("not asked"); null }) }
        assertFalse(mended.changed)
        assertEquals(listOf(direct, other), mended.servers)
    }

    /** The #399 case: the server was saved on its public address, that address stopped answering, the app is opened again. */
    @Test fun theSavedPublicAddressDiesTheNextLaunchMendsItAndTheOneAfterCostsOnlyAProbe() = runBlocking {
        var saved = listOf(publicAddress)
        val answering = mutableSetOf(direct.url)                 // the saved public address does not answer, the one plex.tv gives does
        var lookUps = 0
        suspend fun launch(): SavedAddress.Mended {
            val mended = SavedAddress.mend(saved) { s ->
                SavedAddress.check(s, probe = { if (it.url !in answering) throw ConnectException("no route") }, find = { lookUps++; direct })
            }
            if (mended.changed) saved = mended.servers            // what prefs.servers keeps
            return mended
        }
        val first = launch()
        assertEquals(listOf(direct), first.servers)
        assertEquals(1, lookUps)
        assertEquals("saved: the next launch starts from the address that answers", listOf(direct), saved)
        val second = launch()
        assertFalse(second.changed)
        assertEquals("a live saved address is not looked up again", 1, lookUps)
    }

    @Test fun theSavedItemsAreMovedToTheNewAddressAndTokenSoThePictureIsAskedForThere() {
        val onPublic = MediaItem("11", "Film", "movie", 90, 0, serverID = "mach-a", serverUrl = publicAddress.url, serverToken = "tok-a")
        val onOther = MediaItem("21", "Film B", "movie", 90, 0, serverID = "mach-b", serverUrl = other.url, serverToken = "tok-b")
        val now = listOf(ServerIds.Current("mach-a", direct.url, "tok-new"), ServerIds.Current("mach-b", other.url, "tok-b"))
        val restamped = ServerIds.restamp(listOf(onPublic, onOther), now)
        assertEquals(direct.url, restamped[0].serverUrl)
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

    // ── A saved relay is not settled ─────────────────────────────────────────────

    private val relayed = PlexServer("Home", "mach-a", "https://203-0-113-9.abcdef0123456789.plex.direct:8443", "tok-a", relay = true)

    @Test fun aSavedRelayThatAnswersIsAskedForADirectAddressAndMovesWhenThereIsOne() {
        val c = Calls()
        val outcome = check(c, moved = mapOf("mach-a" to direct), server = relayed)
        assertEquals(SavedAddress.Outcome.Moved(direct), outcome)
        assertEquals("the relay answered, and plex.tv was asked anyway", listOf(relayed.url), c.found)
    }

    @Test fun aSavedRelayStaysWhenNoDirectAddressAnswersEitherBecauseNoneIsGivenOrOnlyAnotherRelay() {
        val c = Calls()
        assertEquals(SavedAddress.Outcome.Alive, check(c, server = relayed))
        val anotherRelay = relayed.copy(url = "https://203-0-113-9.abcdef0123456789.plex.direct:8443/other")
        assertEquals(SavedAddress.Outcome.Alive, check(Calls(), moved = mapOf("mach-a" to anotherRelay), server = relayed))
    }

    @Test fun plexTvBeingUnreachableLeavesASavedRelayWhereItIs() = runBlocking {
        val outcome = SavedAddress.check(relayed, probe = {}, find = { throw ConnectException("plex.tv unreachable") })
        assertEquals(SavedAddress.Outcome.Alive, outcome)
    }

    @Test fun aRelaySavedByABuildBeforeTheFlagIsKnownByItsPort() {
        assertTrue(SavedAddress.isRelay(relayed))
        assertTrue(SavedAddress.isRelay(relayed.copy(relay = false)))
        assertFalse(SavedAddress.isRelay(direct))
        assertFalse(SavedAddress.isRelay(publicAddress))
        assertFalse("a plain address on 8443 is not plex.tv's relay", SavedAddress.isRelay(direct.copy(url = "http://192.168.1.5:8443")))
    }

    @Test fun aServerMovedOffTheRelayByAReadIsNoLongerMarkedAsOne() {
        val moved = SavedAddress.movedTo(relayed, direct.url, "tok-new")
        assertEquals(direct.url, moved.url)
        assertEquals("tok-new", moved.token)
        assertFalse("the flag is worked out from the new address: plex.tv is not asked at every launch", moved.relay)
        assertFalse(SavedAddress.isRelay(moved))
        assertEquals("the rest of the server is kept", Triple(relayed.name, relayed.machineIdentifier, relayed.owned), Triple(moved.name, moved.machineIdentifier, moved.owned))
    }

    @Test fun aServerMovedOntoTheRelayByAReadIsMarkedAsOne() {
        val moved = SavedAddress.movedTo(direct, relayed.url, "tok-new")
        assertTrue(moved.relay)
        assertTrue("and a relay that was marked and moves to another relay stays one", SavedAddress.movedTo(relayed, relayed.url, "t").relay)
    }

    @Test fun aProgrammeFromALineupBuiltBeforeAMoveStartsOnTheNewAddress() {
        // What AppModel.play does with the programme it is about to start: through the same restamp the guide's items go through.
        val stale = MediaItem("11", "Film", "movie", 90, 0, serverID = "mach-a", serverUrl = publicAddress.url, serverToken = "tok-old")
        val now = listOf(ServerIds.Current("mach-a", direct.url, "tok-new"))
        val started = ServerIds.restamp(listOf(stale), now).single()
        assertEquals(direct.url, started.serverUrl)
        assertEquals("tok-new", started.serverToken)
        assertEquals("one that is already there is the same item", started, ServerIds.restamp(listOf(started), now).single())
    }

    // ── The plain home address is a fallback, never a place to stay (#399) ───────────────────

    private val plainHome = PlexServer("Home", "mach-a", "http://192.168.1.5:32400", "tok-a", plain = true)

    @Test fun theRankSaysHowFarDownTheListASavedAddressIs() {
        assertEquals(0, SavedAddress.rank(direct))
        assertEquals(0, SavedAddress.rank(publicAddress))
        assertEquals(1, SavedAddress.rank(plainHome))
        assertEquals(2, SavedAddress.rank(relayed))
    }

    @Test fun aSavedPlainAddressThatAnswersStillAsksForASecureOne_andMovesBackWhenOneWorks() {
        val c = Calls()
        val outcome = check(c, moved = mapOf("mach-a" to direct), server = plainHome)
        assertEquals(SavedAddress.Outcome.Moved(direct), outcome)
        assertEquals("it answered, and plex.tv was asked anyway", listOf(plainHome.url), c.found)
    }

    @Test fun aSavedPlainAddressStaysWhenNothingBetterAnswers() {
        assertEquals("plex.tv has the same plain address again", SavedAddress.Outcome.Alive, check(Calls(), moved = mapOf("mach-a" to plainHome), server = plainHome))
        assertEquals("or only the relay, which is further down", SavedAddress.Outcome.Alive, check(Calls(), moved = mapOf("mach-a" to relayed), server = plainHome))
        assertEquals("or nothing", SavedAddress.Outcome.Alive, check(Calls(), server = plainHome))
    }

    @Test fun aSavedPlainAddressWhenPlexTvCannotBeAskedIsKept() {
        val outcome = runBlocking { SavedAddress.check(plainHome, probe = {}, find = { throw ConnectException("plex.tv unreachable") }) }
        assertEquals(SavedAddress.Outcome.Alive, outcome)
    }

    @Test fun aSavedRelayMovesUpToThePlainAddressWhenThatIsAllThereIs() {
        assertEquals(SavedAddress.Outcome.Moved(plainHome), check(Calls(), moved = mapOf("mach-a" to plainHome), server = relayed))
    }

    @Test fun aSavedSecureNameThatDiesWhenTheRouterStartsBlockingItMovesToThePlainAddressAtTheSamePlace() {
        // The same host and port as the name spells: not "has not moved".
        val name = PlexServer("Home", "mach-a", "https://192-168-1-5.abcdef0123456789.plex.direct:32400", "tok-a")
        val c = Calls()
        val outcome = check(c, dead = setOf(name.url), moved = mapOf("mach-a" to plainHome), server = name)
        assertEquals(SavedAddress.Outcome.Moved(plainHome), outcome)
        assertEquals(plainHome, AddressRecovery.movedTo(name, listOf(plainHome)))
    }

    @Test fun aSavedPlainAddressThatDiesMovesBackToTheNameAtTheSamePlaceWhenItResolvesAgain() {
        val name = PlexServer("Home", "mach-a", "https://192-168-1-5.abcdef0123456789.plex.direct:32400", "tok-a")
        assertEquals(name, AddressRecovery.movedTo(plainHome, listOf(name)))
        assertNull("the same plain address is not a move", AddressRecovery.movedTo(plainHome, listOf(plainHome)))
        assertNull("the same name is not a move", AddressRecovery.movedTo(name, listOf(name)))
    }

    @Test fun aServerMovedByAReadIsMarkedFromItsNewAddress() {
        val toPlain = SavedAddress.movedTo(direct, "http://192.168.1.5:32400", "t")
        assertTrue(toPlain.plain); assertFalse(toPlain.relay)
        val backToName = SavedAddress.movedTo(toPlain, direct.url, "t")
        assertFalse("a server moved off the plain address is not marked as one", backToName.plain)
        val toRelay = SavedAddress.movedTo(toPlain, relayed.url, "t")
        assertTrue(toRelay.relay); assertFalse(toRelay.plain)
        assertFalse("a public address over http is not the plain home address", SavedAddress.movedTo(direct, "http://203.0.113.9:32400", "t").plain)
    }

    @Test fun aServerThatIsNotOnTheRelayAndAnswersNeverCostsALookUp() {
        val c = Calls()
        assertEquals(SavedAddress.Outcome.Alive, check(c, moved = mapOf("mach-a" to publicAddress), server = direct))
        assertTrue(c.found.isEmpty())
    }

    // ── Limiter: spent when a look-up really starts ──────────────────────────────

    @Test fun askingWhetherToLookCostsNothingAndSpendingIsWhatBlocksTheNextOne() {
        var t = 0L
        val limiter = SavedAddress.Limiter(cooldownMs = 600_000, now = { t })
        assertTrue(limiter.canLook("a"))
        assertTrue("asking twice changes nothing", limiter.canLook("a"))
        limiter.spend("a")
        assertFalse(limiter.canLook("a"))
        assertTrue("another server is its own", limiter.canLook("b"))
        t = 599_999; assertFalse(limiter.canLook("a"))
        t = 600_000; assertTrue(limiter.canLook("a"))
    }

    @Test fun signOutForgetsWhatWasSpent() {
        val limiter = SavedAddress.Limiter(now = { 0L })
        limiter.spend("a")
        limiter.reset()
        assertTrue(limiter.canLook("a"))
    }

    // ── Lookups: one plex.tv question per server for a minute ────────────────────

    @Test fun aServerLookedUpAMomentAgoIsNotLookedUpAgainWhetherItGotAnAnswerOrNone() = runBlocking {
        var t = 0L
        val lookups = SavedAddress.Lookups(ttlMs = 60_000, now = { t })
        var asked = 0
        suspend fun find(key: String, answer: PlexServer?) = lookups.find(publicAddress, key) { asked++; answer }
        assertNull(find("dead", null))
        assertNull("the refresh's own recovery takes the launch check's answer", find("dead", direct))
        assertEquals(1, asked)
        assertEquals(direct, find("moved", direct))
        assertEquals(direct, find("moved", null))
        assertEquals(2, asked)
        t = 60_000
        assertEquals("a minute later it is asked again", direct, find("dead", direct))
        assertEquals(3, asked)
    }

    @Test fun twoCallersAtOnceMakeOneLookUp() = runBlocking {
        val lookups = SavedAddress.Lookups()
        val gate = CompletableDeferred<Unit>()
        var asked = 0
        val both = listOf(1, 2).map { async(Dispatchers.Default) { lookups.find(publicAddress, "k") { asked++; gate.await(); direct } } }
        Thread.sleep(50)
        gate.complete(Unit)
        assertEquals(listOf(direct, direct), both.awaitAll())
        assertEquals(1, asked)
    }

    @Test fun aLookUpThatIsCancelledIsNotRememberedAsAnAnswer() = runBlocking {
        val lookups = SavedAddress.Lookups()
        try { lookups.find(publicAddress, "k") { throw CancellationException("signed out") } } catch (e: CancellationException) {}
        assertEquals(direct, lookups.find(publicAddress, "k") { direct })
    }

    @Test fun aMendedServerAndASignOutForgetTheLookUps() = runBlocking {
        val lookups = SavedAddress.Lookups()
        lookups.find(publicAddress, "k") { null }
        lookups.forget("k")
        assertEquals(direct, lookups.find(publicAddress, "k") { direct })
        lookups.reset()
        assertNull(lookups.find(publicAddress, "k") { null })
    }

    // ── An older lineup landing after a move is put on the new address ───────────

    @Test fun anItemReadFromTheOldAddressBeforeTheMoveLandedIsPutOnTheNewAddressAndTokenWhateverPathBringsItBack() {
        val servers = listOf(ServerIds.Current("mach-a", direct.url, "tok-new"), ServerIds.Current("mach-b", other.url, other.token))
        val stale = listOf(
            MediaItem("11", "Film", "movie", 90, 0, serverID = "mach-a", serverUrl = publicAddress.url, serverToken = "tok-a"),
            MediaItem("21", "Film B", "movie", 90, 0, serverID = "mach-b", serverUrl = other.url, serverToken = "tok-b"),
        )
        val placed = ServerIds.restamp(stale, servers)
        assertEquals(direct.url, placed[0].serverUrl); assertEquals("tok-new", placed[0].serverToken)
        assertEquals("a server that did not move is untouched", stale[1], placed[1])
    }

    // ── The launch check, as the app runs it ─────────────────────────────────────

    private class LaunchFx(val outcomes: Map<String, SavedAddress.Outcome>, val gate: CompletableDeferred<Unit>? = null, val boom: Boolean = false) : SavedAddress.LaunchEffects {
        val log = ArrayList<String>()
        var refreshedFrom: List<PlexServer>? = null
        override suspend fun check(server: PlexServer): SavedAddress.Outcome {
            log += "check ${server.machineIdentifier}"
            gate?.await()
            if (boom) throw IllegalStateException("plex.tv answered rubbish")
            return outcomes[server.machineIdentifier] ?: SavedAddress.Outcome.Alive
        }
        override suspend fun adopt(mended: SavedAddress.Mended) { log += "adopt ${mended.moves.size}" }
        override fun refresh(readFrom: List<PlexServer>) { log += "refresh"; refreshedFrom = readFrom }
    }

    @Test fun theLaunchCheckAdoptsAMoveThenTheRefreshReadsFromTheNewAddress() = runBlocking {
        val fx = LaunchFx(mapOf("mach-a" to SavedAddress.Outcome.Moved(direct)))
        SavedAddress.LaunchMend({ true }, fx).run(listOf(publicAddress, other))
        assertEquals(listOf("check mach-a", "check mach-b", "adopt 1", "refresh").sorted(), fx.log.sorted())
        assertEquals("adopt comes before refresh", listOf("adopt 1", "refresh"), fx.log.filter { !it.startsWith("check") })
        assertEquals(listOf(direct, other), fx.refreshedFrom)
    }

    @Test fun theLaunchCheckWithNothingMovedJustRefreshesFromTheSavedAddresses() = runBlocking {
        val fx = LaunchFx(emptyMap())
        SavedAddress.LaunchMend({ true }, fx).run(listOf(direct, other))
        assertTrue(fx.log.none { it.startsWith("adopt") })
        assertEquals(listOf(direct, other), fx.refreshedFrom)
    }

    @Test fun aCheckThatFailsOutrightStillRefreshesFromTheSavedAddresses() = runBlocking {
        val fx = LaunchFx(emptyMap(), boom = true)
        SavedAddress.LaunchMend({ true }, fx).run(listOf(direct))
        assertEquals(listOf(direct), fx.refreshedFrom)
    }

    @Test fun aSignOutOrBackendSwitchDuringTheLaunchCheckAdoptsNothingAndRefreshesNothing() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val pass = BackgroundPass(scope)
        val gate = CompletableDeferred<Unit>()
        val fx = LaunchFx(mapOf("mach-a" to SavedAddress.Outcome.Moved(direct)), gate = gate)
        val done = CompletableDeferred<Unit>()
        pass.start { current -> try { SavedAddress.LaunchMend(current, fx).run(listOf(publicAddress)) } finally { done.complete(Unit) } }
        while (fx.log.isEmpty()) Thread.sleep(5)
        pass.invalidate()                                   // what endBackgroundWork does on sign-out and on a backend or library switch
        gate.complete(Unit); done.await()
        assertEquals(listOf("check mach-a"), fx.log)
    }

    // ── A failed play, as the app runs it ────────────────────────────────────────

    private class PlayFx(
        val outcome: SavedAddress.Outcome,
        var channel: Int? = 5,
        var failureUp: Boolean = true,
        val gate: CompletableDeferred<Unit>? = null,
        val boom: Boolean = false,
        val onCheck: () -> Unit = {},
    ) : SavedAddress.RecoveryEffects {
        val log = ArrayList<String>()
        override val channelId: Int? get() = channel
        override val failureShown: Boolean get() = failureUp
        override suspend fun check(server: PlexServer): SavedAddress.Outcome {
            log += "check"; onCheck(); gate?.await()
            if (boom) throw IllegalStateException("rubbish")
            return outcome
        }
        override suspend fun adopt(mended: SavedAddress.Mended) { log += "adopt" }
        override fun replay() { log += "replay" }
        override fun afterFailure() { log += "afterFailure" }
    }

    private val moved = SavedAddress.Outcome.Moved(direct)

    @Test fun aFailedPlayOnAServerThatMovedAdoptsTheNewAddressAndPlaysTheProgrammeAgain() = runBlocking {
        val fx = PlayFx(moved)
        SavedAddress.FailedPlayRecovery({ true }, fx).run(publicAddress, failedChannel = 5)
        assertEquals(listOf("check", "adopt", "replay"), fx.log)
    }

    @Test fun pressingChannelUpDuringTheLookUpStillKeepsTheFoundAddressButReplaysNothing() = runBlocking {
        val fx = PlayFx(moved, onCheck = {})
        fx.channel = 6                                       // the viewer moved on while plex.tv was asked
        SavedAddress.FailedPlayRecovery({ true }, fx).run(publicAddress, failedChannel = 5)
        assertEquals("the address is the server's, not the channel's", listOf("check", "adopt"), fx.log)
    }

    @Test fun aProgrammeThatIsNoLongerFailingIsNotPlayedAgainOverWhateverStartedAfterIt() = runBlocking {
        val fx = PlayFx(moved, failureUp = false)
        SavedAddress.FailedPlayRecovery({ true }, fx).run(publicAddress, failedChannel = 5)
        assertEquals(listOf("check", "adopt"), fx.log)
    }

    @Test fun aServerThatDidNotMoveGoesOnWithTheFailureOnTheChannelThatFailed() = runBlocking {
        for (outcome in listOf(SavedAddress.Outcome.Alive, SavedAddress.Outcome.Dead(ConnectException("x")), SavedAddress.Outcome.NotTheAddress(PlexHttpException(500, "u")))) {
            val fx = PlayFx(outcome)
            SavedAddress.FailedPlayRecovery({ true }, fx).run(publicAddress, failedChannel = 5)
            assertEquals(listOf("check", "afterFailure"), fx.log)
        }
    }

    @Test fun aServerThatDidNotMoveLeavesAChannelTheViewerMovedToAlone() = runBlocking {
        val fx = PlayFx(SavedAddress.Outcome.Dead(ConnectException("x")), channel = 6)
        SavedAddress.FailedPlayRecovery({ true }, fx).run(publicAddress, failedChannel = 5)
        assertEquals(listOf("check"), fx.log)
    }

    @Test fun aLookUpThatThrowsIsADeadAddressNotACrash() = runBlocking {
        val fx = PlayFx(moved, boom = true)
        SavedAddress.FailedPlayRecovery({ true }, fx).run(publicAddress, failedChannel = 5)
        assertEquals(listOf("check", "afterFailure"), fx.log)
    }

    @Test fun aSignOutOrBackendSwitchDuringTheLookUpDoesNothingAtAll() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val pass = BackgroundPass(scope)
        val gate = CompletableDeferred<Unit>()
        val fx = PlayFx(moved, gate = gate)
        val done = CompletableDeferred<Unit>()
        pass.start { current -> try { SavedAddress.FailedPlayRecovery(current, fx).run(publicAddress, failedChannel = 5) } finally { done.complete(Unit) } }
        while (fx.log.isEmpty()) Thread.sleep(5)
        pass.invalidate()
        gate.complete(Unit); done.await()
        assertEquals("no adopt, no replay, no failure card for a library that is gone", listOf("check"), fx.log)
    }
}
