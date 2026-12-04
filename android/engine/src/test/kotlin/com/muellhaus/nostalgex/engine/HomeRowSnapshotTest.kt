package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** N-103: the home screen row is what is on now, from a small file the app writes. */
class HomeRowSnapshotTest {
    private val hour = 3_600_000L
    private val now = 1_800_000_000_000L
    private fun ch(id: Int, vararg slots: Pair<LongRange, String>) =
        HomeRowSnapshot.Channel(id, id, "CH$id", slots.map { HomeRowSnapshot.Slot(it.first.first, it.first.last, it.second) })

    @Test fun eachChannelShowsTheProgrammeWhoseWindowHoldsNow() {
        val s = HomeRowSnapshot(now, listOf(
            ch(7, (now - hour..now + hour) to "A Goofy Movie", (now + hour..now + 2 * hour) to "Babe"),
            ch(8, (now - 2 * hour..now - hour) to "Over", (now - hour..now + 1) to "Hercules"),
        ))
        val tiles = s.tiles(now + 30 * 60_000)
        assertEquals(listOf("A Goofy Movie"), tiles.map { it.title })
        assertEquals(7, tiles.single().channelId)
    }

    @Test fun aLaterTimePicksTheNextProgrammeWithoutTheAppRunning() {
        val s = HomeRowSnapshot(now, listOf(ch(7, (now - hour..now + hour) to "A Goofy Movie", (now + hour..now + 2 * hour) to "Babe")))
        assertEquals("Babe", s.tiles(now + hour + 1).single().title)
    }

    @Test fun aStaleSnapshotShowsNothingRatherThanLying() {
        val s = HomeRowSnapshot(now, listOf(ch(7, (now - hour..now + 20 * hour) to "Long")))
        assertEquals(1, s.tiles(now + hour).size)
        assertTrue(s.tiles(now + HomeRowSnapshot.MAX_AGE_MS + 1).isEmpty())
    }

    @Test fun atMostSixTilesInChannelOrder() {
        val s = HomeRowSnapshot(now, (1..10).map { ch(it, (now - hour..now + hour) to "T$it") })
        assertEquals((1..6).toList(), s.tiles(now).map { it.channelId })
    }

    @Test fun theSnapshotKeepsTheNowAndTheNextFewHoursOnly() {
        val raw = listOf(ch(7, (now - 3 * hour..now - 2 * hour) to "Gone", (now - hour..now + hour) to " On now ", (now + hour..now + 2 * hour) to "Soon", (now + 8 * hour..now + 9 * hour) to "Far", (now..now + hour) to "  "))
        val s = HomeRowSnapshot.of(now, raw)
        assertEquals(listOf("On now", "Soon"), s.channels.single().slots.map { it.title })
    }

    @Test fun aChannelWithNothingOnIsLeftOut() {
        val s = HomeRowSnapshot.of(now, listOf(ch(7, (now - 3 * hour..now - 2 * hour) to "Gone"), ch(8, (now - hour..now + hour) to "Here")))
        assertEquals(listOf(8), s.channels.map { it.id })
    }

    @Test fun itRoundTripsThroughItsFile() {
        val s = HomeRowSnapshot(now, listOf(ch(7, (now..now + hour) to "A Goofy Movie")))
        assertEquals(s, HomeRowSnapshot.parse(s.toJson()))
        assertNull(HomeRowSnapshot.parse("{not json"))
        assertNull(HomeRowSnapshot.parse(null))
    }

    @Test fun aTileOpensItsChannelThroughTheDeepLink() {
        assertEquals("nostalgex://channel/7", HomeRowSnapshot.link(7))
        assertEquals("7", DeepLink.contentId(HomeRowSnapshot.link(7)))
    }
}
