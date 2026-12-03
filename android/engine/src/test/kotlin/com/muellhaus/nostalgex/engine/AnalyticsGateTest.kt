package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** N-103: the Apple TV's AnalyticsGateTests, case for case, so the TelemetryDeck quota stays safe. */
class AnalyticsGateTest {
    private val ch = AnalyticsChannel(AnalyticsChannel.Kind.STATIC, 7, "VHS VAULT", "nostalgex")
    private val ch2 = AnalyticsChannel(AnalyticsChannel.Kind.STATIC, 8, "CLASSIC FAM JAMS", "nostalgex")
    private val plex = AnalyticsBackend.PLEX
    private fun tuned(n: Int = 7, m: AnalyticsTuneMethod = AnalyticsTuneMethod.GUIDE, b: AnalyticsBackend = plex) = AnalyticsEvent.ChannelTuned(n, b, m, ch)
    private fun ready(d: AnalyticsDelivery = AnalyticsDelivery.DIRECT_PLAY, b: AnalyticsBackend = plex) = AnalyticsEvent.PlaybackReady(7, b, d, ch)
    private fun stopped(secs: Double, c: AnalyticsChannel = ch, n: Int = 7, d: AnalyticsDelivery = AnalyticsDelivery.DIRECT_PLAY) = AnalyticsEvent.PlaybackStopped(n, plex, d, c, secs)
    private fun error(code: AnalyticsPlaybackError = AnalyticsPlaybackError.STALLED, b: AnalyticsBackend = plex) = AnalyticsEvent.PlaybackError(7, b, code)
    private fun names(l: List<AnalyticsEvent>) = l.map { it.name }

    /** Feeds events through one gate, one second apart, and returns everything sent. */
    private fun run(gate: AnalyticsGate = AnalyticsGate(), start: Long = 0, step: Long = 1000, events: List<AnalyticsEvent>): List<AnalyticsEvent> {
        val sent = ArrayList<AnalyticsEvent>(); var t = start
        for (e in events) { sent += gate.admit(e, t); t += step }
        return sent
    }

    @Test fun twoHundredChannelChangesSendAFewSignalsAtMost() {
        val events = ArrayList<AnalyticsEvent>()
        for (i in 0 until 200) {
            events += tuned(7 + i % 30, if (i % 2 == 0) AnalyticsTuneMethod.NEXT else AnalyticsTuneMethod.PREVIOUS)
            events += stopped(3.0, n = 7 + i % 30); events += ready()
        }
        val sent = run(events = events)
        assertTrue("sent ${sent.size}", sent.size <= 8)
        assertEquals("one tune per backend and method", 2, sent.count { it is AnalyticsEvent.ChannelTuned })
        assertEquals("one ready per backend and delivery", 1, sent.count { it is AnalyticsEvent.PlaybackReady })
        assertEquals("surfing stays are never sent", 0, sent.count { it is AnalyticsEvent.PlaybackStopped })
    }

    @Test fun anHourLongErrorLoopSendsOneErrorPerCode() {
        val sent = run(events = List(3600) { error() })
        assertEquals(1, sent.size)
        val two = run(events = List(100) { error(if (it % 2 == 0) AnalyticsPlaybackError.STALLED else AnalyticsPlaybackError.PLAYER_FAILED) })
        assertEquals(2, two.size)
    }

    @Test fun theSameErrorOnAnotherBackendIsItsOwnKind() {
        val sent = run(events = listOf(error(), error(b = AnalyticsBackend.JELLYFIN), error(), error(b = AnalyticsBackend.JELLYFIN)))
        assertEquals(2, sent.size)
    }

    @Test fun programmeBoundariesOnOneChannelMergeIntoOneStay() {
        val gate = AnalyticsGate()
        val sent = ArrayList<AnalyticsEvent>()
        sent += gate.admit(stopped(40.0), 0); sent += gate.admit(stopped(50.0), 1000); sent += gate.admit(stopped(30.0), 2000)
        assertTrue("held until the stay ends", sent.isEmpty())
        sent += gate.admit(AnalyticsEvent.SessionEnded(300.0), 3000)
        val s = sent.filterIsInstance<AnalyticsEvent.PlaybackStopped>().single()
        assertEquals(120.0, s.activeWatchSeconds, 0.0001)
    }

    @Test fun aStayEndsWhenTheChannelOrDeliveryChanges() {
        val gate = AnalyticsGate()
        val sent = ArrayList<AnalyticsEvent>()
        sent += gate.admit(stopped(90.0), 0)
        sent += gate.admit(stopped(80.0, c = ch2, n = 8), 1000)
        assertEquals(1, sent.size)
        sent += gate.admit(stopped(70.0, c = ch2, n = 8, d = AnalyticsDelivery.TRANSCODE), 2000)
        assertEquals("a delivery change ends the stay too", 2, sent.size)
    }

    @Test fun shortStaysAreCountedNotSent() {
        val gate = AnalyticsGate()
        val sent = ArrayList<AnalyticsEvent>()
        sent += gate.admit(stopped(30.0), 0)
        sent += gate.admit(AnalyticsEvent.SessionEnded(60.0), 1000)
        assertEquals(0, sent.count { it is AnalyticsEvent.PlaybackStopped })
        val summary = (sent.single { it is AnalyticsEvent.SessionEnded } as AnalyticsEvent.SessionEnded).summary!!
        assertEquals("the held stay is counted as suppressed", 1, summary.suppressed)
    }

    @Test fun staysAreCappedPerWindow() {
        val gate = AnalyticsGate()
        val sent = ArrayList<AnalyticsEvent>()
        for (i in 0 until 30) sent += gate.admit(stopped(120.0, c = AnalyticsChannel(AnalyticsChannel.Kind.STATIC, 100 + i, "C$i", "x"), n = 100 + i), i * 1000L)
        sent += gate.admit(AnalyticsEvent.SessionEnded(1.0), 40_000)
        assertEquals(12, sent.count { it is AnalyticsEvent.PlaybackStopped })
    }

    @Test fun perNameLimits() {
        val settings = run(events = List(50) { AnalyticsEvent.SettingChanged("k$it", "true") })
        assertEquals(20, settings.size)
        val connect = run(events = List(30) { AnalyticsEvent.ConnectFailed(plex, "r$it") })
        assertEquals(5, connect.size)
        val oneShot = run(events = List(10) { AnalyticsEvent.RateTapped })
        assertEquals(1, oneShot.size)
        val fallback = run(events = List(10) { AnalyticsEvent.PlaybackTranscodeFallback(7, plex) })
        assertEquals("one per backend", 1, fallback.size)
    }

    @Test fun theWindowCeilingHoldsAcrossNames() {
        val events = ArrayList<AnalyticsEvent>()
        for (i in 0 until 40) events += AnalyticsEvent.SettingChanged("s$i", "x")
        for (i in 0 until 40) events += AnalyticsEvent.ConnectFailed(plex, "c$i")
        for (i in 0 until 40) events += AnalyticsEvent.LibraryLoadFailed("l$i", false)
        val sent = run(events = events)
        assertTrue(sent.size <= 60)
    }

    @Test fun aLongSessionGetsAFreshAllowanceEachWindow() {
        val gate = AnalyticsGate()
        val first = gate.admit(error(), 0)
        val same = gate.admit(error(), 1000)
        assertEquals(1, first.size); assertEquals(0, same.size)
        val later = gate.admit(error(), (4 * 3600 + 1) * 1000L)
        assertEquals("a new window sends the kind again", 1, later.size)
    }

    @Test fun aSessionEndResetsTheAllowance() {
        val gate = AnalyticsGate()
        assertEquals(1, gate.admit(error(), 0).size)
        gate.admit(AnalyticsEvent.SessionEnded(10.0), 1000)
        assertEquals(1, gate.admit(error(), 2000).size)
    }

    @Test fun theSessionEndAlwaysGoesOutWithTheSessionsCounts() {
        val gate = AnalyticsGate()
        repeat(7) { gate.admit(tuned(7 + it, AnalyticsTuneMethod.NEXT), it * 1000L) }
        repeat(3) { gate.admit(ready(), 8000L + it) }
        gate.admit(error(), 9000)
        val end = gate.admit(AnalyticsEvent.SessionEnded(95.0), 10_000).single() as AnalyticsEvent.SessionEnded
        assertEquals(95.0, end.floatValue!!, 0.0)
        assertEquals(mapOf("tunes" to "6-20", "playbackStarts" to "2-5", "playbackErrors" to "1", "suppressed" to "6-20", "backend" to "plex"), end.parameters)
    }

    @Test fun bucketsAreCoarse() {
        val b = AnalyticsSessionSummary.Companion::bucket
        assertEquals(listOf("0", "1", "2-5", "2-5", "6-20", "21-50", "51-200", "201+"), listOf(0, 1, 2, 5, 6, 21, 51, 201).map { b(it) })
    }

    @Test fun theGateNeverAddsParametersToWhatItSends() {
        val e = tuned()
        val sent = AnalyticsGate().admit(e, 0).single()
        assertEquals(e.parameters, sent.parameters)
    }

    @Test fun launchAndSessionEndAreNeverThinned() {
        assertTrue(AnalyticsGate.rule("app.launch") == null && AnalyticsGate.rule("app.session.ended") == null)
        val sent = run(events = List(5) { AnalyticsEvent.Launch(AnalyticsLaunch.RETURNING) })
        assertEquals(5, sent.size)
    }

    @Test fun theRulesTableMatchesTheAppleTVs() {
        assertEquals(AnalyticsGate.Rule(listOf("backend", "method"), 4), AnalyticsGate.rule("channel.tuned"))
        assertEquals(AnalyticsGate.Rule(listOf("backend", "delivery"), 4), AnalyticsGate.rule("playback.ready"))
        assertEquals(AnalyticsGate.Rule(listOf("backend", "code"), 6), AnalyticsGate.rule("playback.error"))
        assertEquals(AnalyticsGate.Rule(listOf("backend"), 2), AnalyticsGate.rule("playback.transcode_fallback"))
        assertEquals(AnalyticsGate.Rule(null, 20), AnalyticsGate.rule("setting.changed"))
        assertEquals(AnalyticsGate.Rule(null, 5), AnalyticsGate.rule("connect.started"))
        assertFalse(AnalyticsGate.rule("library.load.empty")!!.limit > 1)
        val l = AnalyticsGate.Limits()
        assertEquals(listOf(4.0 * 3600, 60.0, 12.0), listOf(l.windowSeconds, l.perWindow.toDouble(), l.stopsPerWindow.toDouble()))
        assertEquals(60.0, l.minStaySeconds, 0.0)
    }
}
