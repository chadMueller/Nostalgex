package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** N-103: the wire contract, the Apple TV's AnalyticsEventTests and AnalyticsDestinationTests. */
class AnalyticsEventTest {
    private val static = AnalyticsChannel(AnalyticsChannel.Kind.STATIC, 7, "VHS VAULT", "nostalgex")

    @Test fun eventNamesAndParametersAreTheAppleTVs() {
        assertEquals("app.launch" to mapOf("kind" to "first"), AnalyticsEvent.Launch(AnalyticsLaunch.FIRST).let { it.name to it.parameters })
        assertEquals(mapOf("backend" to "plex", "method" to "pin"), AnalyticsEvent.ConnectStarted(AnalyticsBackend.PLEX, AnalyticsConnectMethod.PIN).parameters)
        assertEquals(mapOf("backend" to "jellyfin", "method" to "quick_connect"), AnalyticsEvent.ConnectCancelled(AnalyticsBackend.JELLYFIN, AnalyticsConnectMethod.QUICK_CONNECT).parameters)
        assertEquals(mapOf("backend" to "emby", "serverCount" to "1"), AnalyticsEvent.ConnectCompleted(AnalyticsBackend.EMBY, 1).parameters)
        assertEquals("connect.code_expired", AnalyticsEvent.ConnectCodeExpired(AnalyticsBackend.PLEX, AnalyticsConnectMethod.PIN).name)
        assertEquals("connect.library_selection.confirmed", AnalyticsEvent.ConnectLibrarySelectionConfirmed(AnalyticsBackend.PLEX, 3, 1).name)
        assertEquals(
            mapOf("channelCount" to "60", "itemCount" to "11800", "background" to "false", "durationMs" to "9000", "partial" to "true"),
            AnalyticsEvent.LibraryLoadCompleted(60, 11800, false, 9000, true).parameters,
        )
        assertEquals(mapOf("background" to "true", "itemsFound" to "5", "userInitiated" to "true"), AnalyticsEvent.LibraryLoadAbandoned(true, 5, true).parameters)
        assertTrue(AnalyticsEvent.LibraryLoadEmpty.parameters.isEmpty())
        assertEquals("library.load.stop_waiting_tapped", AnalyticsEvent.LibraryStopWaitingTapped.name)
        assertEquals("library.refresh.background_failed", AnalyticsEvent.LibraryRefreshBackgroundFailed("x").name)
    }

    @Test fun aStaticChannelCarriesItsIdItsNameAndItsBundle() {
        val e = AnalyticsEvent.ChannelTuned(7, AnalyticsBackend.PLEX, AnalyticsTuneMethod.MINI_STRIP, static)
        assertEquals(
            mapOf("channelNumber" to "7", "backend" to "plex", "method" to "mini_strip", "channelType" to "static", "bundle" to "nostalgex", "channelID" to "7", "channelName" to "VHS VAULT"),
            e.parameters,
        )
    }

    @Test fun aViewersOwnCollectionChannelSendsItsBundleOnly() {
        val d = AnalyticsChannel.describe(1_000_042, "MY FAVOURITE ACTOR", "custom", hasRules = false)
        assertEquals(AnalyticsChannel.Kind.COLLECTION, d.kind)
        assertNull(d.channelId); assertNull(d.channelName)
        assertEquals("collections-custom", d.bundle)
        val f = AnalyticsChannel.describe(1_000_043, "STAR WARS", "franchises", hasRules = false)
        assertEquals("collections-franchises", f.bundle)
        assertFalse(f.wireParameters.containsKey("channelName") || f.wireParameters.containsKey("channelID"))
    }

    @Test fun aStaticChannelWithRulesOrAnotherCategoryStaysStatic() {
        assertEquals(AnalyticsChannel.Kind.STATIC, AnalyticsChannel.describe(310, "STAR WARS", "franchises", hasRules = true).kind)
        val k = AnalyticsChannel.describe(12, "KIDZ", "kids", hasRules = true)
        assertEquals(listOf(12, "KIDZ", "kids"), listOf(k.channelId, k.channelName, k.bundle))
        assertEquals("uncategorized", AnalyticsChannel.describe(9, "X", null, hasRules = true).bundle)
    }

    @Test fun playbackStoppedSendsWatchSecondsAsTheFloatNotAParameter() {
        val e = AnalyticsEvent.PlaybackStopped(7, AnalyticsBackend.PLEX, AnalyticsDelivery.TRANSCODE, static, 123.5)
        assertEquals(123.5, e.floatValue!!, 0.0)
        assertFalse(e.parameters.containsKey("activeWatchSeconds"))
        assertEquals("transcode", e.parameters["delivery"])
        assertEquals("direct_play", AnalyticsEvent.PlaybackReady(7, AnalyticsBackend.PLEX, AnalyticsDelivery.DIRECT_PLAY, static).parameters["delivery"])
    }

    @Test fun onlyTheDurationEventsCarryAFloat() {
        val withFloat = AnalyticsEvent.catalog().filterValues { "floatValue" in it }.keys
        assertEquals(setOf("playback.stopped", "app.session.ended"), withFloat)
    }

    @Test fun playbackErrorCodesAreAFixedShortVocabulary() {
        assertEquals(listOf("no_playable_source", "transcoding_unavailable", "player_failed", "watchdog_skip", "stalled"), AnalyticsPlaybackError.entries.map { it.wire })
    }

    /** The privacy rule: no programme titles, library names, server addresses, accounts or places in any event. */
    @Test fun aFailureGoesAsItsKindNeverItsServer() {
        assertEquals(AnalyticsPlaybackError.NO_PLAYABLE_SOURCE, AnalyticsPlaybackError.of(PlaybackFailure.NoPlayableSource("http://192.168.1.5:32400")))
        assertEquals(AnalyticsPlaybackError.TRANSCODING_UNAVAILABLE, AnalyticsPlaybackError.of(PlaybackFailure.TranscodingUnavailable("MEDIA MINI")))
        assertEquals(AnalyticsPlaybackError.STALLED, AnalyticsPlaybackError.of(PlaybackFailure.ServerTooSlow("x")))
        assertEquals(AnalyticsPlaybackError.PLAYER_FAILED, AnalyticsPlaybackError.of(PlaybackFailure.FileMissing("x")))
        assertEquals(AnalyticsPlaybackError.NO_PLAYABLE_SOURCE, AnalyticsPlaybackError.of(PlaybackFailure.ChannelStopped(PlaybackFailure.NoPlayableSource("x"))))
    }

    @Test fun noEventCanCarryATitleAServerOrAnAccount() {
        val forbidden = setOf("title", "episode", "episodetitle", "library", "libraryname", "collection", "collectionname", "server", "servername", "url", "address", "host", "user", "username", "account", "email", "token", "place", "location", "ip")
        for ((name, keys) in AnalyticsEvent.catalog()) for (k in keys) {
            assertFalse("$name carries $k", k.lowercase() in forbidden)
            assertFalse("$name carries $k", k.lowercase().contains("title"))
        }
        // The only name a signal carries is a channel's, and only a static channel's from the app's own catalog.
        val named = AnalyticsEvent.catalog().filterValues { keys -> keys.any { it.endsWith("Name") } }.values.flatten().filter { it.endsWith("Name") }.toSet()
        assertEquals(setOf("channelName"), named)
    }

    @Test fun theCatalogIsWhatAndroidSends() {
        val c = AnalyticsEvent.catalog()
        assertEquals(27, c.size)
        assertEquals(setOf("channelNumber", "backend", "method", "channelType", "bundle", "channelID", "channelName"), c.getValue("channel.tuned"))
        assertEquals(setOf("kind"), c.getValue("app.launch"))
        assertEquals(setOf("key", "value"), c.getValue("setting.changed"))
        assertEquals(setOf("tunes", "playbackStarts", "playbackErrors", "suppressed", "backend", "floatValue"), c.getValue("app.session.ended"))
    }

    @Test fun everySignalCarriesThePlatformAndTheDemoFlag() {
        assertEquals(mapOf("platform" to "android", "demo" to "false", "appVersion" to "1.0.0 (17)"), AnalyticsContext.parameters(false, "1.0.0 (17)"))
        assertEquals("true", AnalyticsContext.parameters(true, "x")["demo"])
    }

    // AnalyticsDestination: only a release build on a real TV sends.
    @Test fun onlyAReleaseBuildOnARealTVSends() {
        assertTrue(AnalyticsDestination.sendsSignals(isDebugBuild = false, isEmulator = false, isConfigured = true))
        assertFalse("debug", AnalyticsDestination.sendsSignals(isDebugBuild = true, isEmulator = false, isConfigured = true))
        assertFalse("emulator", AnalyticsDestination.sendsSignals(isDebugBuild = false, isEmulator = true, isConfigured = true))
        assertFalse("no app id", AnalyticsDestination.sendsSignals(isDebugBuild = false, isEmulator = false, isConfigured = false))
        assertFalse("a test run", AnalyticsDestination.sendsSignals(isDebugBuild = false, isEmulator = false, isConfigured = true, isTestRun = true))
        assertFalse("a harness", AnalyticsDestination.sendsSignals(isDebugBuild = false, isEmulator = false, isConfigured = true, isHarness = true))
    }

    @Test fun anEmulatorIsRecognisedAndARealTVIsNot() {
        assertTrue(AnalyticsDestination.looksLikeEmulator("generic/sdk_gphone64_arm64/emu64a:14/...", "ranchu", "sdk_gphone64_arm64", "sdk_gphone64_arm64", "Google", "google", "emu64a"))
        assertTrue(AnalyticsDestination.looksLikeEmulator("google/sdk_google_atv_x86/generic_x86:11/...", "goldfish", "sdk_google_atv_x86", "Android SDK built for x86", "Google", "google", "generic_x86"))
        assertFalse(AnalyticsDestination.looksLikeEmulator("realtek/smart_tv_pro/g08:14/UP1A.231005.007/eng.20260101:user/release-keys", "mt9602", "smart_tv_pro", "Smart TV Pro", "Realtek", "realtek", "g08"))
        assertFalse(AnalyticsDestination.looksLikeEmulator(null, null, null, null, null, null, null))
    }
}
