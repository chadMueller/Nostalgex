package com.muellhaus.nostalgex.engine

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * The scan watch (AppModel.watched): a Jellyfin or Emby scan's calls block, so it asks `cancelled` before every request, and that flag
 * is set on every way out of the watch. A caller cancelled by a sign-out or a server switch used to leave it unset: the scan, and the
 * second pass for the failed shows, went on asking the old server until it ran out (#393). A normal finish, a stall and STOP WAITING
 * behave as they did.
 */
class ScanWatchTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @After fun tearDown() { scope.cancel() }

    private fun item(key: String) = MediaItem(ratingKey = key, title = "T $key", type = "movie", duration = 90)

    private fun obj(vararg p: Pair<String, JsonElement>) = JsonObject(mapOf(*p))
    private fun s(v: String) = JsonPrimitive(v)

    private fun page(items: List<JsonObject>) = 200 to obj("Items" to JsonArray(items), "TotalRecordCount" to JsonPrimitive(items.size))

    private val shows = 30

    /**
     * A server whose every show fails the first time and answers the second, so the scan has a second pass of `shows` requests. As
     * MediaBrowserClient.library, each request asks `cancelled` first. `reachedServer` counts the requests that got past that.
     * The second pass's first request waits on `gate`, so the test can end the watch while the scan is blocked in a call.
     */
    private class Server(val cancelled: () -> Boolean, val gate: CountDownLatch, val inSecondPass: CountDownLatch) {
        val reachedServer = AtomicInteger()
        val asked = HashMap<String, Int>()
    }

    private fun library(server: Server) = MediaBrowserLibrary({ path ->
        if (server.cancelled()) throw ScanCancelled()
        server.reachedServer.incrementAndGet()
        when {
            path.contains("Views") -> 200 to obj("Items" to JsonArray(listOf(obj("Id" to s("tv"), "Name" to s("tv"), "CollectionType" to s("tvshows")))))
            path.contains("/Items?") -> {
                val parent = Regex("ParentId=([^&]+)").find(path)!!.groupValues[1]
                val n = synchronized(server.asked) { (server.asked[parent] ?: 0) + 1 }.also { server.asked[parent] = it }
                when {
                    parent == "tv" -> page((0 until shows).map { obj("Id" to s("s$it"), "Name" to s("Show $it"), "Type" to s("Series")) })
                    n == 1 -> 500 to null
                    else -> {
                        if (parent == "s0") { server.inSecondPass.countDown(); server.gate.await(10, TimeUnit.SECONDS) }
                        page(listOf(obj("Id" to s("${parent}e1"), "Name" to s("Ep"), "Type" to s("Episode"), "RunTimeTicks" to JsonPrimitive(30L * 60 * 10_000_000))))
                    }
                } as Pair<Int, JsonElement?>
            }
            else -> 404 to null
        }
    }, "u1", "jellyfin", retryPauseMs = 0)

    @Test fun aCallerCancelledMidSecondPassStopsTheScanAskingTheServer() {
        val gate = CountDownLatch(1)
        val inSecondPass = CountDownLatch(1)
        val scanEnded = CountDownLatch(1)
        var server: Server? = null
        val caller = scope.launch {
            ScanWatch.run(
                scope = scope, pollMs = 20, sample = { LibraryLoadProgressSample() }, nowSec = { 0.0 }, viewerStopped = { false },
            ) { _, cancelled ->
                val sv = Server(cancelled, gate, inSecondPass).also { server = it }
                try { library(sv).scan(serverKey = "http://jf") } finally { scanEnded.countDown() }
            }
        }
        assertTrue("the second pass was reached", inSecondPass.await(10, TimeUnit.SECONDS))
        val before = server!!.reachedServer.get()
        // A sign-out or a server switch: the caller is cancelled, the scan is blocked in a request.
        runBlocking { caller.cancel(); caller.join() }
        gate.countDown()
        assertTrue("the scan ended", scanEnded.await(10, TimeUnit.SECONDS))
        // The request in flight finished; nothing more was asked of the old server.
        assertEquals(before, server.reachedServer.get())
    }

    @Test fun aScanThatFinishesIsReturnedWholeAndNotAbandoned() {
        val seen = ArrayList<Boolean>()
        val out = runBlocking {
            ScanWatch.run(scope = scope, pollMs = 20, sample = { LibraryLoadProgressSample() }, nowSec = { 0.0 }, viewerStopped = { false }) { onSection, cancelled ->
                seen += cancelled()
                onSection(listOf(item("a")))
                seen += cancelled()
                listOf(item("a"), item("b"))
            }
        }
        assertEquals(listOf("a", "b"), out.items.map { it.ratingKey })
        assertFalse(out.abandoned)
        assertFalse(out.byViewer)
        // Asked the whole way through, never set until the watch had ended.
        assertEquals(listOf(false, false), seen)
    }

    /** A scan that reads one section, then waits for the watch to say stop, as a blocked one does at its next request. */
    private fun waitsForStop(ended: CountDownLatch? = null): suspend ((List<MediaItem>) -> Unit, () -> Boolean) -> List<MediaItem> = { onSection, cancelled ->
        onSection(listOf(item("kept")))
        try {
            while (!cancelled()) Thread.sleep(5)
            throw ScanCancelled()
        } finally {
            ended?.countDown()
        }
    }

    @Test fun aStallAbandonsTheScanKeepingWhatItReadAndStopsIt() {
        val ended = CountDownLatch(1)
        var clock = 0.0
        val verdicts = ArrayList<LibraryLoadStallDetector.Verdict>()
        var abandonedWith: Triple<Boolean, Double, Int>? = null
        val out = runBlocking {
            ScanWatch.run(
                scope = scope, pollMs = 10, sample = { LibraryLoadProgressSample() }, nowSec = { clock += 100.0; clock }, viewerStopped = { false },
                onVerdict = { verdicts += it }, onAbandoned = { user, quiet, kept -> abandonedWith = Triple(user, quiet, kept) },
                run = waitsForStop(ended),
            )
        }
        assertTrue(out.abandoned)
        assertFalse(out.byViewer)
        assertEquals(listOf("kept"), out.items.map { it.ratingKey })
        assertTrue(verdicts.last() is LibraryLoadStallDetector.Verdict.Stalled)
        assertEquals(false, abandonedWith!!.first)
        assertEquals(1, abandonedWith.third)
        assertTrue("the scan stopped", ended.await(10, TimeUnit.SECONDS))
    }

    @Test fun stopWaitingAbandonsTheScanAtTheNextLook() {
        val ended = CountDownLatch(1)
        val pressed = AtomicBoolean(false)
        var abandonedWith: Triple<Boolean, Double, Int>? = null
        val out = runBlocking {
            ScanWatch.run(
                scope = scope, pollMs = 10, sample = { LibraryLoadProgressSample() }, nowSec = { 0.0 }, viewerStopped = { pressed.getAndSet(true).not() },
                onAbandoned = { user, quiet, kept -> abandonedWith = Triple(user, quiet, kept) },
                run = waitsForStop(ended),
            )
        }
        assertTrue(out.abandoned)
        assertTrue(out.byViewer)
        assertEquals(listOf("kept"), out.items.map { it.ratingKey })
        assertEquals(Triple(true, 0.0, 1), abandonedWith)
        assertTrue("the scan stopped", ended.await(10, TimeUnit.SECONDS))
    }

    @Test fun anAbandonedScanThatKeptNothingSaysSoForTheCaller() {
        val out = runBlocking {
            ScanWatch.run(scope = scope, pollMs = 10, sample = { LibraryLoadProgressSample() }, nowSec = { 0.0 }, viewerStopped = { true }) { _, cancelled ->
                while (!cancelled()) Thread.sleep(5)
                throw ScanCancelled()
            }
        }
        assertTrue(out.abandoned)
        assertTrue(out.items.isEmpty())
        assertTrue(out.byViewer)
    }
}
