package com.muellhaus.nostalgex.engine

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The music pass that outlived its library (reviewer finding on release 8): a lookup started on one server, the viewer signed out or
 * switched, and the pass still swapped its lineup in. Each test stands in for the AppModel's pass: wait for the lookups, then
 * hand the lineup back only if `current()` still says it is this library's.
 */
class BackgroundPassTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    /** A pass that waits on [lookups] (the network), then swaps in [handedBack] if its library is still current. */
    private fun passOver(pass: BackgroundPass, lookups: CompletableDeferred<Unit>, handedBack: MutableList<String>, id: String): Boolean =
        pass.start { current ->
            lookups.await()
            if (!current()) return@start
            handedBack += id
        }

    private fun settle(ms: Long = 150) = Thread.sleep(ms)

    @Test fun aPassThatFinishesOnItsOwnLibraryHandsBackItsLineup() = runBlocking {
        val pass = BackgroundPass(scope)
        val lookups = CompletableDeferred<Unit>()
        val handedBack = ArrayList<String>()
        assertTrue(passOver(pass, lookups, handedBack, "A"))
        lookups.complete(Unit); settle()
        assertEquals(listOf("A"), handedBack)
    }

    @Test fun signingOutDuringTheLookupsStopsTheLineupFromBeingSwappedIn() = runBlocking {
        val pass = BackgroundPass(scope)
        val lookups = CompletableDeferred<Unit>()
        val handedBack = ArrayList<String>()
        passOver(pass, lookups, handedBack, "old server")
        pass.invalidate()                       // signOut, a server switch or a new library load
        lookups.complete(Unit); settle()        // the old server's lookups still finish
        assertTrue("the old library's lineup was swapped in after the library changed", handedBack.isEmpty())
    }

    @Test fun aPassThatIgnoresItsCancellationIsStillHeldByTheGeneration() = runBlocking {
        // The lookup is a blocking call that does not see the cancel; the generation is what keeps its result out.
        val pass = BackgroundPass(scope)
        val release = java.util.concurrent.CountDownLatch(1)
        val handedBack = ArrayList<String>()
        val started = java.util.concurrent.CountDownLatch(1)
        val finished = java.util.concurrent.CountDownLatch(1)
        val seenCurrent = java.util.concurrent.atomic.AtomicBoolean(true)
        pass.start { current ->
            started.countDown()
            release.await()                      // blocks the thread: cancellation cannot reach it
            seenCurrent.set(current())
            if (current()) handedBack += "old"
            finished.countDown()
        }
        assertTrue(started.await(5, java.util.concurrent.TimeUnit.SECONDS))
        pass.invalidate()
        release.countDown()
        assertTrue(finished.await(5, java.util.concurrent.TimeUnit.SECONDS))
        assertFalse(seenCurrent.get())
        assertTrue(handedBack.isEmpty())
    }

    @Test fun aNewPassCanStartOnceTheOldOneWasInvalidatedAndTheOldOneStaysOut() = runBlocking {
        val pass = BackgroundPass(scope)
        val oldLookups = CompletableDeferred<Unit>()
        val newLookups = CompletableDeferred<Unit>()
        val handedBack = ArrayList<String>()
        passOver(pass, oldLookups, handedBack, "old")
        pass.invalidate()
        assertFalse("invalidate stops the old pass", pass.running)
        assertTrue(passOver(pass, newLookups, handedBack, "new"))
        oldLookups.complete(Unit); newLookups.complete(Unit); settle()
        assertEquals(listOf("new"), handedBack)
    }

    @Test fun onlyOnePassRunsAtATime() = runBlocking {
        val pass = BackgroundPass(scope)
        val lookups = CompletableDeferred<Unit>()
        assertTrue(passOver(pass, lookups, ArrayList(), "first"))
        assertFalse("a second start while one runs is refused", passOver(pass, lookups, ArrayList(), "second"))
        pass.invalidate()
    }

    @Test fun aRefreshThatStartedOnAnEarlierLibraryCanTellItsTokenIsStale() {
        val pass = BackgroundPass(scope)
        val token = pass.generation
        assertTrue(pass.isCurrent(token))
        pass.invalidate()
        assertFalse(pass.isCurrent(token))
        assertTrue(pass.isCurrent(pass.generation))
    }

    /** A pass cancelled inside a blocking write (a cache save) keeps running until it returns: stopped() waits for that. */
    @Test fun stoppedWaitsForACancelledPassThatIsStillInsideABlockingWrite() = runBlocking {
        val pass = BackgroundPass(scope)
        val inWrite = java.util.concurrent.CountDownLatch(1)
        val release = java.util.concurrent.CountDownLatch(1)
        val finished = java.util.concurrent.atomic.AtomicBoolean(false)
        pass.start { _ ->
            inWrite.countDown()
            release.await()           // blocking, not a suspension point: cancel cannot interrupt it
            finished.set(true)
        }
        assertTrue(inWrite.await(2, java.util.concurrent.TimeUnit.SECONDS))
        pass.invalidate()
        val waiter = scope.launch { pass.stopped() }
        settle()
        assertTrue("still waiting while the write runs", waiter.isActive)
        release.countDown()
        waiter.join()
        assertTrue("the write finished before stopped() returned", finished.get())
    }

    @Test fun stoppedReturnsAtOnceWhenNothingWasCancelled() = runBlocking {
        val pass = BackgroundPass(scope)
        pass.stopped()
        pass.start { _ -> }
        settle()
        pass.stopped()
    }

    /** A pass that sits in a blocking write until its latch is released (cancel cannot interrupt it). */
    private fun blockingPass(pass: BackgroundPass, entered: java.util.concurrent.CountDownLatch, release: java.util.concurrent.CountDownLatch, log: MutableList<String>, name: String) {
        assertTrue(pass.start { _ -> log += "$name started"; entered.countDown(); release.await(); log += "$name ended" })
        assertTrue(entered.await(2, java.util.concurrent.TimeUnit.SECONDS))
    }

    @Test fun stoppedWaitsForEveryCancelledPassNotOnlyTheLastOne() = runBlocking {
        val pass = BackgroundPass(scope)
        val log = java.util.Collections.synchronizedList(ArrayList<String>())
        val aIn = java.util.concurrent.CountDownLatch(1); val aOut = java.util.concurrent.CountDownLatch(1)
        val bIn = java.util.concurrent.CountDownLatch(1); val bOut = java.util.concurrent.CountDownLatch(1)
        blockingPass(pass, aIn, aOut, log, "A")
        pass.invalidate()
        // B starts after A was cancelled and is itself cancelled while A is still inside its write: B first waits for A, so release A for B to enter.
        assertTrue(pass.start { _ -> log += "B started"; bIn.countDown(); bOut.await(); log += "B ended" })
        aOut.countDown()
        assertTrue(bIn.await(2, java.util.concurrent.TimeUnit.SECONDS))
        pass.invalidate()
        val waiter = scope.launch { pass.stopped() }
        settle()
        assertTrue("B is still inside its write", waiter.isActive)
        bOut.countDown()
        waiter.join()
        assertEquals(listOf("A started", "A ended", "B started", "B ended"), log.toList())
    }

    @Test fun aPassCancelledWhileItWaitsForAnEarlierOneNeverRunsAndStoppedStillWaitsForTheEarlierOne() = runBlocking {
        // A cancelled and still in its write, a fresh start (which waits for A), a second cancel before A ended.
        val pass = BackgroundPass(scope)
        val log = java.util.Collections.synchronizedList(ArrayList<String>())
        val aIn = java.util.concurrent.CountDownLatch(1); val aOut = java.util.concurrent.CountDownLatch(1)
        blockingPass(pass, aIn, aOut, log, "A")
        pass.invalidate()
        assertTrue(pass.start { _ -> log += "B started" })      // waits for A
        pass.invalidate()                                      // B cancelled before it began: it is still waiting on A
        val waiter = scope.launch { pass.stopped() }
        settle()
        assertTrue("A is still inside its write", waiter.isActive)
        assertEquals(listOf("A started"), log.toList())
        aOut.countDown()
        waiter.join()
        assertTrue("B never ran: it was cancelled while it waited", "B started" !in log)
    }

    @Test fun aNewPassDoesNotBeginWhileTheCancelledOneIsStillInsideItsWrite() = runBlocking {
        val pass = BackgroundPass(scope)
        val log = java.util.Collections.synchronizedList(ArrayList<String>())
        val aIn = java.util.concurrent.CountDownLatch(1); val aOut = java.util.concurrent.CountDownLatch(1)
        blockingPass(pass, aIn, aOut, log, "A")
        pass.invalidate()
        assertTrue(pass.start { current -> log += "B started"; assertTrue(current()) })
        settle()
        assertEquals("B waits for A", listOf("A started"), log.toList())
        aOut.countDown()
        settle()
        assertEquals(listOf("A started", "A ended", "B started"), log.toList())
    }
}
