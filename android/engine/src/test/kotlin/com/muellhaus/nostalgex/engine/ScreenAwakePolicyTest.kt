package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** N-103: the screen stays on only while something is playing, as the Apple TV's ScreenAwakePolicy. */
class ScreenAwakePolicyTest {
    private val idle = 1; private val buffering = 2; private val ready = 3; private val ended = 4

    @Test fun aProgrammePlayingHoldsTheScreen() {
        assertTrue(ScreenAwakePolicy.keepsAwake(playing = ScreenAwakePolicy.isPlaying(true, ready)))
        assertTrue("a rebuffer does not let go", ScreenAwakePolicy.keepsAwake(playing = ScreenAwakePolicy.isPlaying(true, buffering)))
    }

    @Test fun aPausedFilmLetsTheScreenSleep() {
        assertFalse(ScreenAwakePolicy.keepsAwake(playing = ScreenAwakePolicy.isPlaying(false, ready)))
        assertFalse(ScreenAwakePolicy.keepsAwake(playing = ScreenAwakePolicy.isPlaying(false, buffering)))
    }

    @Test fun anIdleOrEndedPlayerLetsItSleep() {
        assertFalse(ScreenAwakePolicy.isPlaying(true, idle))
        assertFalse(ScreenAwakePolicy.isPlaying(true, ended))
        assertFalse(ScreenAwakePolicy.keepsAwake(playing = false))
    }

    @Test fun theSleepTimersStopLetsItSleep() {
        // The sleep timer stops the player: not playing, and the weather channel is off screen.
        assertFalse(ScreenAwakePolicy.keepsAwake(playing = false, weatherOnScreen = false))
    }

    @Test fun theWeatherChannelOnScreenHoldsTheScreenWithNoVideo() {
        assertTrue(ScreenAwakePolicy.keepsAwake(playing = false, weatherOnScreen = true))
        assertFalse("tuned away from CH 299", ScreenAwakePolicy.keepsAwake(playing = false, weatherOnScreen = false))
    }

    @Test fun aLoadTheViewerSitsInFrontOfHoldsItButOnlyWithASignIn() {
        assertTrue(ScreenAwakePolicy.keepsAwake(playing = false, isLoading = true, hasCredentials = true))
        assertFalse("a sign-out during a load releases it", ScreenAwakePolicy.keepsAwake(playing = false, isLoading = true, hasCredentials = false))
        assertFalse(ScreenAwakePolicy.keepsAwake(playing = false, isLoading = false))
    }
}
