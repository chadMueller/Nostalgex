package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NowPlayingTest {
    @Test fun aMovieIsItsTitleOnTheChannel() {
        val t = NowPlaying.text(7, "VHS VAULT", "A Goofy Movie", null)
        assertEquals("A Goofy Movie", t.title)
        assertNull(t.subtitle)
        assertEquals("CH 7 VHS VAULT", t.channel)
    }

    @Test fun anEpisodeCarriesItsNameAsTheSubtitle() {
        val t = NowPlaying.text(5, "90S SITCOMS", "Charlie Show", "Episode 1x1")
        assertEquals("Charlie Show", t.title)
        assertEquals("Episode 1x1", t.subtitle)
    }

    @Test fun aBlankOrRepeatedEpisodeNameIsNone() {
        assertNull(NowPlaying.text(5, "X", "Show", "  ").subtitle)
        assertNull(NowPlaying.text(5, "X", "Show", "show").subtitle)
    }

    @Test fun noChannelNumberLeavesItOff() {
        assertEquals("LOCAL WEATHER", NowPlaying.text(0, "LOCAL WEATHER", "t", null).channel)
    }
}
