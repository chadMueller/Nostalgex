package com.muellhaus.nostalgex

import com.muellhaus.nostalgex.LocalPlexSignInTest.MemoryPrefs
import com.muellhaus.nostalgex.engine.EpisodeOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** EPISODE ORDER's saved choice (I-103): under the Apple TV's and the web tuner's key, the default saved as no key. */
class EpisodeOrderPrefsTest {
    @Test fun nothingSavedIsClassicReruns() {
        assertEquals(EpisodeOrder.CLASSIC_RERUNS, Prefs(MemoryPrefs()).episodeOrder)
    }

    @Test fun shuffleIsSavedUnderTheSharedKeyAndSurvivesARelaunch() {
        val store = MemoryPrefs()
        Prefs(store).episodeOrder = EpisodeOrder.SHUFFLE
        assertEquals("shuffle", store.values["nostalgex_episode_order"])
        assertEquals(EpisodeOrder.SHUFFLE, Prefs(store).episodeOrder)
    }

    @Test fun theDefaultIsSavedAsNoKey() {
        val store = MemoryPrefs()
        val prefs = Prefs(store)
        prefs.episodeOrder = EpisodeOrder.SHUFFLE
        assertTrue(store.contains("nostalgex_episode_order"))
        prefs.episodeOrder = EpisodeOrder.CLASSIC_RERUNS
        assertFalse(store.contains("nostalgex_episode_order"))
        assertEquals(EpisodeOrder.CLASSIC_RERUNS, Prefs(store).episodeOrder)
    }

    @Test fun anythingElseSavedReadsAsClassicReruns() {
        val store = MemoryPrefs()
        store.values["nostalgex_episode_order"] = "random"
        assertEquals(EpisodeOrder.CLASSIC_RERUNS, Prefs(store).episodeOrder)
    }
}
