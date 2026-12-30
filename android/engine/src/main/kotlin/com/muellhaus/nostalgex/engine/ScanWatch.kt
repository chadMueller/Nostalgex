package com.muellhaus.nostalgex.engine

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.CoroutineContext

/**
 * One server's scan under the stall watch (AppModel.watched). The scan runs apart from the caller, so an abandoned one isn't waited
 * for; its progress is sampled every [pollMs], and STOP WAITING or [LibraryLoadStallDetector] abandons it.
 *
 * The scan's calls block, so cancelling its coroutine alone does not end it: it asks `cancelled` before every request (Jellyfin and
 * Emby, MediaBrowserClient.library). That flag is set on every way out of the watch, not only an abandon: a caller cancelled by a
 * sign-out or a server switch ends the watch through its `finally`, and without the flag the scan went on asking the old server, the
 * second pass for the failed shows included, until it ran out (#393).
 */
object ScanWatch {
    /** What the watch returns: what the scan read, whether it was abandoned, and whether the viewer did it. */
    data class Outcome(val items: List<MediaItem>, val abandoned: Boolean, val byViewer: Boolean)

    suspend fun run(
        scope: CoroutineScope,
        context: CoroutineContext = Dispatchers.IO,
        pollMs: Long = 2_000,
        sample: () -> LibraryLoadProgressSample,
        nowSec: () -> Double,
        /** STOP WAITING, pressed since the last look. */
        viewerStopped: () -> Boolean,
        /** Each look's verdict, for the loading screen's "taking a while" line. */
        onVerdict: (LibraryLoadStallDetector.Verdict) -> Unit = {},
        /** The scan was abandoned: by the viewer, how long it had been quiet, how many items were kept. */
        onAbandoned: (byViewer: Boolean, quietSec: Double, kept: Int) -> Unit = { _, _, _ -> },
        run: suspend (onSection: (List<MediaItem>) -> Unit, cancelled: () -> Boolean) -> List<MediaItem>,
    ): Outcome {
        val sections = java.util.Collections.synchronizedList(ArrayList<MediaItem>())
        val stop = AtomicBoolean(false)
        val scan = scope.async(context) { run({ sections.addAll(it) }, { stop.get() }) }
        // Every way out: the flag first, so a blocking scan sees it at its next request, then the coroutine.
        fun end() {
            stop.set(true)
            scan.cancel()
        }
        val detector = LibraryLoadStallDetector(sample(), nowSec())
        try {
            while (true) {
                val done = withTimeoutOrNull(pollMs) { scan.await() }
                if (done != null) return Outcome(done, abandoned = false, byViewer = false)
                val user = viewerStopped()
                val verdict = detector.evaluate(sample(), nowSec())
                onVerdict(verdict)
                if (user || verdict is LibraryLoadStallDetector.Verdict.Stalled) {
                    end()
                    val kept = sections.toList()
                    val quiet = (verdict as? LibraryLoadStallDetector.Verdict.Stalled)?.secondsWithoutProgress
                        ?: (verdict as? LibraryLoadStallDetector.Verdict.Slow)?.secondsWithoutProgress ?: 0.0
                    onAbandoned(user, quiet, kept.size)
                    return Outcome(kept, abandoned = true, byViewer = user)
                }
            }
        } finally {
            end()
        }
    }
}
