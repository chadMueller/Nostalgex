package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Release 17's ANR (Play vitals, Chromecast with Google TV, Android 14): the main thread sat in
 * `DailyManifest.setEpisodeOrder` waiting for the engine's lock while a background rebuild from the
 * viewer's earlier press on EPISODE ORDER held it in `packLineupDay`. The setter is called from the
 * key handler, so it must never wait for a pack.
 */
class EpisodeOrderLockTest {
    private val zone = ZoneId.of("America/New_York")
    private val atMs = LocalDateTime.of(2026, 12, 10, 12, 0).atZone(zone).toInstant().toEpochMilli()
    private val channel = ScheduleChannel(10)
    private val pool = (0 until 30).map { MediaItem("m$it", "Film $it", "movie", 90 + it, 0) }

    @Test
    fun changingTheOrderDoesNotWaitForAPackInProgress() {
        val m = DailyManifest(zone, InMemoryManifestStore())
        val packing = CountDownLatch(1)
        val letPackFinish = CountDownLatch(1)
        // The lineup is read inside the pack, with the engine's lock held: block there to hold a pack open.
        m.setLineup {
            packing.countDown()
            letPackFinish.await(30, TimeUnit.SECONDS)
            listOf(channel to pool)
        }
        val pool1 = Executors.newFixedThreadPool(2)
        try {
            val pack = pool1.submit { m.getManifestBlocks(channel, pool, atMs, "lock-test") }
            assertTrue("the pack started", packing.await(10, TimeUnit.SECONDS))
            // The viewer presses OK on EPISODE ORDER again while that pack runs (the main thread's call).
            val set = pool1.submit { m.episodeOrder = EpisodeOrder.SHUFFLE }
            try {
                set.get(2, TimeUnit.SECONDS)
            } catch (e: TimeoutException) {
                throw AssertionError("setting the episode order waited more than 2 s for a pack to finish (ANR on the main thread)")
            } finally {
                letPackFinish.countDown()
            }
            pack.get(10, TimeUnit.SECONDS)
            assertEquals(EpisodeOrder.SHUFFLE, m.episodeOrder)
        } finally {
            letPackFinish.countDown()
            pool1.shutdownNow()
        }
    }

    @Test
    fun aDayPackedUnderTheOldOrderIsNotReusedUnderTheNewOne() {
        // The order is in the day's fingerprint; and the lineup memo of a channel off the guide must not outlive a change.
        val m = DailyManifest(zone, InMemoryManifestStore())
        m.setLineup { emptyList() }
        val classic = m.getManifestBlocks(channel, pool, atMs, "lock-test2").map { it.item.ratingKey }
        m.episodeOrder = EpisodeOrder.SHUFFLE
        val shuffled = m.getManifestBlocks(channel, pool, atMs, "lock-test2").map { it.item.ratingKey }
        m.episodeOrder = EpisodeOrder.CLASSIC_RERUNS
        assertEquals(classic, m.getManifestBlocks(channel, pool, atMs, "lock-test2").map { it.item.ratingKey })
        assertTrue(shuffled.isNotEmpty())
    }
}
