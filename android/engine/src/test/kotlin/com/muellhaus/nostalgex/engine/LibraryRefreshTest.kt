package com.muellhaus.nostalgex.engine

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The background refresh that outlived its library (found with the music pass on release 8): a refresh started on one server, the viewer signed
 * out or switched, and it still wrote the old server's library into the store and swapped its lineup in. The fake records every
 * effect, so each test reads what the refresh wrote.
 */
class LibraryRefreshTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private fun item(key: String) = MediaItem(key, title = key, serverUrl = "http://s")

    private class Fake(
        override var savedItems: List<MediaItem>,
        override var heldCollections: List<ServerCollection> = emptyList(),
        override var currentItems: List<MediaItem> = savedItems,
        val read: List<MediaItem> = savedItems,
        val abandoned: Boolean = false,
        val gate: CompletableDeferred<Unit>? = null,
        val blocking: java.util.concurrent.CountDownLatch? = null,
        val onStep: (String) -> Unit = {},
        val gaps: ScanGaps = ScanGaps(),
        val count: (ScanGaps) -> GapStreak.Counted = { GapStreak.uncounted(it) },
        val scanFails: Boolean = false,
        val scanCancelled: Boolean = false,
    ) : RefreshEffects {
        var counted = 0
        val log = ArrayList<String>()
        var savedWith: List<MediaItem>? = null
        private fun did(s: String) { log += s; onStep(s) }
        override suspend fun scan(): RefreshRead { did("scan"); if (scanFails) throw java.io.IOException("server did not answer"); if (scanCancelled) throw kotlinx.coroutines.CancellationException("rescan cancelled"); gate?.await(); blocking?.await(); return RefreshRead(read, abandoned, 5, gaps) }
        override suspend fun markLoaded(abandoned: Boolean) = did("markLoaded($abandoned)")
        override suspend fun markLoadedLeftToServer() = did("markLoadedLeftToServer")
        override fun countGaps(gaps: ScanGaps): GapStreak.Counted { counted++; return count(gaps) }
        override suspend fun readComplete(read: RefreshRead) = did("clearKeptSections")
        override suspend fun readCollections(): List<ServerCollection> { did("readCollections"); return heldCollections }
        override suspend fun save(items: List<MediaItem>, collections: List<ServerCollection>) { savedWith = items; did("save(${items.size})") }
        override suspend fun enrich(items: List<MediaItem>): List<MediaItem> { did("enrich"); return items }
        override suspend fun adopt(enriched: List<MediaItem>) = did("adopt(${enriched.size})")
        override fun note(line: String) {}
        var missing: ScanGaps? = null
        override fun missing(gaps: ScanGaps) { missing = gaps }
    }

    private val writes = setOf("markLoaded(true)", "markLoaded(false)", "markLoadedLeftToServer", "clearKeptSections", "save(1)", "save(2)", "adopt(1)", "adopt(2)")

    @Test fun aRefreshOfTheLibraryInUseWritesItInOrder() = runBlocking {
        val fx = Fake(savedItems = listOf(item("a")), read = listOf(item("a"), item("b")), currentItems = listOf(item("a")))
        val result = LibraryRefresh({ true }, fx).run()
        assertEquals(RefreshResult.ADOPTED, result)
        assertEquals(listOf("scan", "markLoaded(false)", "clearKeptSections", "readCollections", "save(2)", "enrich", "adopt(2)"), fx.log)
    }

    @Test fun signingOutDuringAScanThatSeesTheCancelKeepsEverythingItRead() = runBlocking {
        val pass = BackgroundPass(scope)
        val gate = CompletableDeferred<Unit>()
        val fx = Fake(savedItems = listOf(item("a")), read = listOf(item("old server 1"), item("old server 2")), gate = gate)
        pass.start { current -> LibraryRefresh(current, fx).run() }
        while (!fx.log.contains("scan")) Thread.sleep(5)
        pass.invalidate()                       // signOut
        gate.complete(Unit)
        Thread.sleep(100)
        assertTrue("wrote after the library changed: ${fx.log}", fx.log.none { it in writes })
    }

    @Test fun signingOutDuringAScanThatBlocksThroughTheCancelKeepsEverythingItRead() = runBlocking {
        // A blocking read of the old server does not see the cancel: only the generation keeps its result out.
        val pass = BackgroundPass(scope)
        val latch = java.util.concurrent.CountDownLatch(1)
        val fx = Fake(savedItems = listOf(item("a")), read = listOf(item("old server 1"), item("old server 2")), blocking = latch)
        var result: RefreshResult? = null
        val done = CompletableDeferred<Unit>()
        pass.start { current -> try { result = LibraryRefresh(current, fx).run() } finally { done.complete(Unit) } }
        while (!fx.log.contains("scan")) Thread.sleep(5)
        pass.invalidate()
        latch.countDown()
        done.await()
        assertEquals(RefreshResult.STALE, result)
        assertTrue("wrote after the library changed: ${fx.log}", fx.log.none { it in writes })
    }

    @Test fun signingOutAfterTheScanStopsTheLibraryStoreWrite() = runBlocking {
        val pass = BackgroundPass(scope)
        val fx = Fake(savedItems = listOf(item("a")), read = listOf(item("a"), item("b")), onStep = { if (it == "readCollections") pass.invalidate() })
        var result: RefreshResult? = null
        val done = CompletableDeferred<Unit>()
        pass.start { current -> try { result = LibraryRefresh(current, fx).run() } finally { done.complete(Unit) } }
        done.await()
        assertEquals(RefreshResult.STALE, result)
        assertTrue("saved the old server's library after the change: ${fx.log}", "save(2)" !in fx.log && "adopt(2)" !in fx.log)
    }

    @Test fun signingOutDuringEnrichmentStopsTheLineupSwap() = runBlocking {
        val pass = BackgroundPass(scope)
        val fx = Fake(savedItems = listOf(item("a")), read = listOf(item("a"), item("b")), onStep = { if (it == "enrich") pass.invalidate() })
        var result: RefreshResult? = null
        val done = CompletableDeferred<Unit>()
        pass.start { current -> try { result = LibraryRefresh(current, fx).run() } finally { done.complete(Unit) } }
        done.await()
        assertEquals(RefreshResult.STALE, result)
        assertTrue("swapped the old lineup in: ${fx.log}", "adopt(2)" !in fx.log)
    }

    @Test fun anAbandonedScanOfAnEarlierLibraryDoesNotMarkTheNewOneLoaded() = runBlocking {
        val pass = BackgroundPass(scope)
        val gate = CompletableDeferred<Unit>()
        val fx = Fake(savedItems = listOf(item("a")), abandoned = true, gate = gate)
        val done = CompletableDeferred<Unit>()
        pass.start { current -> try { LibraryRefresh(current, fx).run() } finally { done.complete(Unit) } }
        while (!fx.log.contains("scan")) Thread.sleep(5)
        pass.invalidate()
        gate.complete(Unit); done.await()
        assertTrue(fx.log.none { it in writes })
    }

    @Test fun anAbandonedScanOfTheLibraryInUseIsMarkedAndTheGuideKept() = runBlocking {
        val fx = Fake(savedItems = listOf(item("a")), abandoned = true)
        assertEquals(RefreshResult.ABANDONED, LibraryRefresh({ true }, fx).run())
        assertEquals(listOf("scan", "markLoaded(true)"), fx.log)
    }

    @Test fun aLibraryThatHasNotChangedIsNotSavedOrRebuilt() = runBlocking {
        val same = listOf(item("a"))
        val fx = Fake(savedItems = same, read = same, currentItems = same)
        assertEquals(RefreshResult.UNCHANGED, LibraryRefresh({ true }, fx).run())
        assertTrue("save(1)" !in fx.log && "adopt(1)" !in fx.log)
    }

    @Test fun aStoreThatWasJustClearedIsSavedEvenWhenNothingChanged() = runBlocking {
        val same = listOf(item("a"))
        val fx = Fake(savedItems = same, read = same, currentItems = same)
        LibraryRefresh({ true }, fx, alwaysSave = true).run()
        assertTrue("save(1)" in fx.log)
    }

    // I-159 / I-151: a read that lost something.

    private fun ep(key: String, show: String) = MediaItem(key, title = "Show $show", type = "episode", showKey = show, serverUrl = "http://s")

    @Test fun aRefreshThatLostAShowKeepsItsSavedEpisodesAndIsNotMarkedAsReadInFull() = runBlocking {
        val saved = listOf(ep("e1", "s1"), ep("e2", "s2"), ep("e3", "s3"))
        val gaps = ScanGaps().apply { show("http://s", "s2", "Show s2") }
        val fx = Fake(savedItems = saved, read = listOf(ep("e1", "s1"), ep("e3", "s3"), ep("e4", "s3")), gaps = gaps)
        val result = LibraryRefresh({ true }, fx).run()
        assertEquals(RefreshResult.ADOPTED, result)
        assertEquals(listOf("e1", "e2", "e3", "e4"), fx.savedWith!!.map { it.ratingKey })
        // Marked like an abandoned read, so the next check reads it again.
        assertEquals("markLoaded(true)", fx.log[1])
        assertEquals(listOf("scan", "markLoaded(true)", "clearKeptSections", "readCollections", "save(4)", "enrich", "adopt(4)"), fx.log)
    }

    @Test fun aRefreshThatLostALibraryDoesNotReplaceTheSavedGuideWithASmallerOne() = runBlocking {
        val films = listOf(MediaItem("m1", type = "movie", serverUrl = "http://s"), MediaItem("m2", type = "movie", serverUrl = "http://s"))
        val saved = films + listOf(ep("e1", "s1"))
        val gaps = ScanGaps().apply { section("http://s", "1", "Movies", "movie") }
        val fx = Fake(savedItems = saved, read = listOf(ep("e1", "s1")), currentItems = saved, gaps = gaps)
        // What the guide had of the failed library is carried, so the read equals the saved copy: nothing is saved or rebuilt.
        assertEquals(RefreshResult.UNCHANGED, LibraryRefresh({ true }, fx).run())
        assertTrue("saved a smaller guide: ${fx.log}", fx.log.none { it.startsWith("save(") || it.startsWith("adopt(") })
        assertEquals("markLoaded(true)", fx.log[1])
    }

    @Test fun aReadWithNoGapsIsMarkedAsReadInFullAsBefore() = runBlocking {
        val fx = Fake(savedItems = listOf(item("a")), read = listOf(item("a"), item("b")))
        LibraryRefresh({ true }, fx).run()
        assertTrue("markLoaded(false)" in fx.log)
    }

    @Test fun theHeaderIsToldOnlyWhatTheSavedGuideCouldNotStandInFor() = runBlocking {
        val url = "http://s"
        val saved = listOf(MediaItem("e1", title = "A", type = "episode", showKey = "s1", serverUrl = url), MediaItem("e2", title = "B", type = "episode", showKey = "s2", serverUrl = url))
        val gaps = ScanGaps().apply { show(url, "s1", "A"); show(url, "s9", "Never saved") }
        val fx = Fake(savedItems = saved, read = listOf(saved[1]), gaps = gaps)
        LibraryRefresh({ true }, fx).run()
        // s1's saved episode is carried, so it is not missing; s9 never was in the guide.
        assertEquals(listOf("s9"), fx.missing!!.missedShows().map { it.showKey })
    }

    @Test fun aLibraryLeftToTheServerIsNotCarriedAndTheHeaderStillSaysItIsMissing() = runBlocking {
        // GapStreak says this library has failed for long enough: nothing is carried, the read is whole but for it.
        val failed = ScanGaps().apply { section("http://s", "1", "Movies", "movie") }
        val fx = Fake(savedItems = listOf(item("a"), item("b")), read = listOf(item("a")), gaps = failed,
            count = { GapStreak.Counted(emptyMap(), ScanGaps(), it) })
        LibraryRefresh({ true }, fx).run()
        assertEquals(listOf("a"), fx.savedWith!!.map { it.ratingKey })
        // Marked loaded with no signature to skip on, so the next check reads it again, and not forced like a partial read.
        assertEquals("markLoadedLeftToServer", fx.log.first { it.startsWith("markLoaded") })
        assertEquals(1, fx.missing!!.missingSections)
    }

    @Test fun aShowStillForcesTheReadWhileALibraryIsLeftToTheServer() = runBlocking {
        val failed = ScanGaps().apply { section("http://s", "1", "Movies", "movie"); show("http://s", "s2", "Show") }
        val fx = Fake(savedItems = listOf(ep("e2", "s2")), read = emptyList(), gaps = failed,
            count = { g -> GapStreak.Counted(emptyMap(), ScanGaps().also { c -> g.missedShows().forEach { c.show(it.serverKey, it.showKey, it.title) } },
                ScanGaps().also { c -> g.sections().forEach { c.section(it.serverKey, it.key, it.title, it.source) } }) })
        LibraryRefresh({ true }, fx).run()
        assertEquals("markLoaded(true)", fx.log.first { it.startsWith("markLoaded") })
        assertEquals(1, fx.missing!!.missingSections)
    }

    // The streak is counted only for a refresh that counts.

    @Test fun aReplacedRefreshIsNotCounted() = runBlocking {
        val failed = ScanGaps().apply { section("http://s", "1", "Movies", "movie") }
        val pass = BackgroundPass(scope)
        val gate = CompletableDeferred<Unit>()
        val fx = Fake(savedItems = listOf(item("a")), gaps = failed, gate = gate)
        val done = CompletableDeferred<Unit>()
        pass.start { current -> try { LibraryRefresh(current, fx).run() } finally { done.complete(Unit) } }
        while (!fx.log.contains("scan")) Thread.sleep(5)
        pass.invalidate()
        gate.complete(Unit); done.await()
        assertEquals(0, fx.counted)
    }

    @Test fun anAbandonedRefreshIsNotCounted() = runBlocking {
        val failed = ScanGaps().apply { section("http://s", "1", "Movies", "movie") }
        val fx = Fake(savedItems = listOf(item("a")), abandoned = true, gaps = failed)
        LibraryRefresh({ true }, fx).run()
        assertEquals(0, fx.counted)
    }

    @Test fun aRefreshThatCountsIsCountedOnce() = runBlocking {
        val failed = ScanGaps().apply { section("http://s", "1", "Movies", "movie") }
        val fx = Fake(savedItems = listOf(item("a")), gaps = failed)
        LibraryRefresh({ true }, fx).run()
        assertEquals(1, fx.counted)
    }

    // A read of nothing over a guide that has titles is a server that did not answer with its libraries, not a library that emptied.

    @Test fun aReadOfNothingOverASavedGuideKeepsTheSavedGuideAndReadsAgainLater() = runBlocking {
        val fx = Fake(savedItems = listOf(item("a"), item("b")), read = emptyList())
        val result = LibraryRefresh({ true }, fx).run()
        assertEquals(RefreshResult.ABANDONED, result)
        assertEquals(listOf("scan", "markLoaded(true)"), fx.log)
        assertEquals(null, fx.savedWith)
    }

    @Test fun aReadOfNothingOverAGuideOfNothingIsLeftAlone() = runBlocking {
        val fx = Fake(savedItems = emptyList(), read = emptyList())
        assertEquals(RefreshResult.UNCHANGED, LibraryRefresh({ true }, fx).run())
    }

    @Test fun aReadOfNothingIsRightWhenTheStoreWasJustCleared() = runBlocking {
        // The viewer turned libraries off or switched server: the saved guide is cleared first, and the refresh over it saves what it read.
        val fx = Fake(savedItems = listOf(item("a")), read = emptyList())
        LibraryRefresh({ true }, fx, alwaysSave = true).run()
        assertEquals(emptyList<MediaItem>(), fx.savedWith)
    }

    // RESCAN LIBRARY: the viewer asked, so a server that really has nothing now is cleared; a failed read still keeps the guide.

    @Test fun aRescanTheViewerAskedForTakesAnEmptyAnswerAsItIs() = runBlocking {
        val fx = Fake(savedItems = listOf(item("a"), item("b")), read = emptyList())
        val result = LibraryRefresh({ true }, fx, emptyIsRight = true).run()
        assertEquals(RefreshResult.ADOPTED, result)
        assertEquals(emptyList<MediaItem>(), fx.savedWith)
        assertEquals(listOf("scan", "markLoaded(false)", "clearKeptSections", "readCollections", "save(0)", "enrich", "adopt(0)"), fx.log)
    }

    @Test fun aRescanOverAGuideOfNothingIsStillLeftAlone() = runBlocking {
        val fx = Fake(savedItems = emptyList(), read = emptyList())
        assertEquals(RefreshResult.UNCHANGED, LibraryRefresh({ true }, fx, emptyIsRight = true).run())
    }

    @Test fun aRescanThatHadAFailedLibraryInItKeepsTheSavedGuideEvenWhenNothingCameBack() = runBlocking {
        // A library that did not answer is not an answer of nothing: even on a rescan the saved guide stays.
        val failed = ScanGaps().apply { section("http://s", "1", "Shows", "tv") }
        val fx = Fake(savedItems = listOf(item("a")), read = emptyList(), gaps = failed)
        val result = LibraryRefresh({ true }, fx, emptyIsRight = true).run()
        assertEquals(RefreshResult.ABANDONED, result)
        assertEquals(null, fx.savedWith)
        assertTrue(fx.log.none { it.startsWith("adopt") })
    }

    @Test fun aRescanWhoseReadFailedKeepsTheSavedGuideAndWritesNothing() = runBlocking {
        val fx = Fake(savedItems = listOf(item("a")), scanFails = true)
        val thrown = try { LibraryRefresh({ true }, fx, emptyIsRight = true).run(); null } catch (e: java.io.IOException) { e }
        assertTrue("the failure reaches the caller, which keeps the guide", thrown != null)
        assertEquals(null, fx.savedWith)
        assertEquals(listOf("scan"), fx.log)
    }

    // A RESCAN cut short (STOP WAITING, a stall, a cancel) with a guide on screen keeps that guide, on every platform: what the cut-short read
    // got is a part of the library, never the library. (The Apple TV replaced the whole guide with the one library it had read.)

    private fun library(prefix: String, n: Int) = (1..n).map { item("$prefix$it") }

    @Test fun aRescanCutShortAfterOneLibraryWasReadKeepsTheWholeGuide() = runBlocking {
        val guide = library("movie", 6) + library("show", 4) + library("anime", 3)
        val fx = Fake(savedItems = guide, currentItems = guide, read = library("movie", 6), abandoned = true)
        val result = LibraryRefresh({ true }, fx, emptyIsRight = true).run()
        assertEquals(RefreshResult.ABANDONED, result)
        assertEquals(null, fx.savedWith)
        assertTrue("nothing saved or rebuilt: ${fx.log}", fx.log.none { it.startsWith("save") || it.startsWith("adopt") })
        assertEquals(listOf("scan", "markLoaded(true)"), fx.log)
        assertEquals(null, fx.missing)
    }

    @Test fun aRescanCutShortAfterOneServerWasReadKeepsTheGuideOfBoth() = runBlocking {
        // The same through the real server loop: server A answered in full, the viewer stopped waiting on B (what the loop gives the refresh).
        val a = library("a", 5); val b = library("b", 7)
        val totals = ServerScan.readAll(listOf("A", "B")) { s ->
            if (s == "A") ServerScan.Outcome.Read(a, abandoned = false, byViewer = false)
            else ServerScan.Outcome.Stalled(byViewer = true, error = RuntimeException("stopped"))
        }
        assertTrue(totals.abandoned)
        val fx = Fake(savedItems = a + b, currentItems = a + b, read = totals.items, abandoned = totals.abandoned)
        assertEquals(RefreshResult.ABANDONED, LibraryRefresh({ true }, fx, emptyIsRight = true).run())
        assertEquals(null, fx.savedWith)
        assertTrue(fx.log.none { it.startsWith("save") || it.startsWith("adopt") })
    }

    @Test fun aRescanThatStallsInTheLastLibraryOfOneServerKeepsTheGuide() = runBlocking {
        // A stall part way through a server's libraries (ScanWatch keeps the items read so far and says abandoned).
        val guide = library("movie", 6) + library("show", 4)
        val totals = ServerScan.readAll(listOf("A")) { ServerScan.Outcome.Read(library("movie", 6), abandoned = true, byViewer = false) }
        val fx = Fake(savedItems = guide, currentItems = guide, read = totals.items, abandoned = totals.abandoned)
        assertEquals(RefreshResult.ABANDONED, LibraryRefresh({ true }, fx, emptyIsRight = true).run())
        assertEquals(null, fx.savedWith)
    }

    @Test fun aRescanThatIsCancelledWritesNothingAndKeepsTheGuide() = runBlocking {
        val guide = library("movie", 6)
        val fx = Fake(savedItems = guide, currentItems = guide, scanCancelled = true)
        val thrown = try { LibraryRefresh({ true }, fx, emptyIsRight = true).run(); null } catch (e: kotlinx.coroutines.CancellationException) { e }
        assertTrue("the cancel reaches the caller", thrown != null)
        assertEquals(null, fx.savedWith)
        assertEquals(listOf("scan"), fx.log)
    }

    @Test fun aLaunchRefreshStillKeepsTheSavedGuideOverAnEmptyAnswer() = runBlocking {
        val fx = Fake(savedItems = listOf(item("a")), read = emptyList())
        assertEquals(RefreshResult.ABANDONED, LibraryRefresh({ true }, fx).run())
        assertEquals(null, fx.savedWith)
    }

    // A library or show that came back short with items and has reached the cap is read as whole: nothing carried, nothing missing.

    @Test fun aShortLibraryAtTheCapIsReadAsWholeAndNeverMissing() = runBlocking {
        val g = ScanGaps().apply { section("http://s", "1", "Films", "movie", partial = true) }
        val t0 = 1_800_000_000_000L
        val previous = mapOf(GapStreak.libraryKey(g.sections().single()) to GapStreak.Entry(2, t0 - 25 * 3_600_000L))
        val saved = listOf(item("a"), item("gone"))
        val fx = Fake(savedItems = saved, read = listOf(item("a")), gaps = g, count = { GapStreak.count(previous, it, t0) })
        val result = LibraryRefresh({ true }, fx).run()
        assertEquals(RefreshResult.ADOPTED, result)
        assertEquals("what the library no longer gives is let go", listOf("a"), fx.savedWith!!.map { it.ratingKey })
        assertEquals(null, fx.missing)
        assertTrue("read as whole", "markLoaded(false)" in fx.log && "markLoadedLeftToServer" !in fx.log)
    }

    @Test fun aShortLibraryBeforeTheCapKeepsWhatTheSavedGuideHad() = runBlocking {
        val g = ScanGaps().apply { section("http://s", "1", "Films", "movie", partial = true) }
        val t0 = 1_800_000_000_000L
        val saved = listOf(item("a"), item("kept"))
        val fx = Fake(savedItems = saved, read = listOf(item("a")), gaps = g, count = { GapStreak.count(emptyMap(), it, t0) })
        LibraryRefresh({ true }, fx).run()
        assertEquals(listOf("a", "kept"), fx.savedWith?.map { it.ratingKey } ?: listOf("a", "kept"))
        assertTrue("read again later", "markLoaded(true)" in fx.log)
    }

    // One of two servers fails outright: the header says "1 SERVER MISSING" after a background refresh, the same as after a first load.

    private fun twoServers(vararg saved: MediaItem) = listOf(*saved)
    private fun itemOn(key: String, url: String) = MediaItem(key, title = key, serverUrl = url)

    @Test fun oneServerOfTwoThatFailedWithNothingSavedForItIsMissingAfterARefresh() = runBlocking {
        val failed = ScanGaps().apply { server("http://s2") }
        val saved = listOf(itemOn("a", "http://s1"))
        val fx = Fake(savedItems = saved, read = listOf(itemOn("a", "http://s1"), itemOn("b", "http://s1")), gaps = failed, count = { GapStreak.count(emptyMap(), it, 1_800_000_000_000L) })
        val result = LibraryRefresh({ true }, fx).run()
        assertTrue("the header is shown after it (readyAfter)", readyAfter(result))
        val notice = readNotice(fx.read.size, fx.missing)
        assertEquals("GUIDE READY: 2 TITLES, 1 SERVER MISSING", notice.line)
        // The read is not taken as whole: it is read again at the next check.
        assertTrue("markLoaded(true)" in fx.log)
    }

    @Test fun oneServerOfTwoThatFailedIsNotMissingWhileItsSavedTitlesAreCarried() = runBlocking {
        val failed = ScanGaps().apply { server("http://s2") }
        val saved = listOf(itemOn("a", "http://s1"), itemOn("b", "http://s2"))
        val fx = Fake(savedItems = saved, read = listOf(itemOn("a", "http://s1")), gaps = failed, count = { GapStreak.count(emptyMap(), it, 1_800_000_000_000L) })
        val result = LibraryRefresh({ true }, fx).run()
        assertTrue(readyAfter(result))
        // What the guide still holds of it is in the guide: GUIDE READY, nothing missing.
        assertEquals(HeaderNotice.Ready(2), readNotice(2, fx.missing ?: ScanGaps()))
    }

    @Test fun aServerLeftToTheServerAtTheCapIsStillMissingInTheHeader() = runBlocking {
        val failed = ScanGaps().apply { server("http://s2") }
        val t0 = 1_800_000_000_000L
        val previous = mapOf(GapStreak.serverKey("http://s2") to GapStreak.Entry(2, t0 - 25 * 3_600_000L))
        val saved = listOf(itemOn("a", "http://s1"), itemOn("b", "http://s2"))
        val fx = Fake(savedItems = saved, read = listOf(itemOn("a", "http://s1")), gaps = failed, count = { GapStreak.count(previous, it, t0) })
        val result = LibraryRefresh({ true }, fx).run()
        assertTrue(readyAfter(result))
        assertEquals("GUIDE READY: 1 TITLE, 1 SERVER MISSING", readNotice(1, fx.missing).line)
        assertTrue("left to the server: read as settled, not read again at once", "markLoadedLeftToServer" in fx.log)
    }
}
