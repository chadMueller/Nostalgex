package com.muellhaus.nostalgex.engine

/**
 * Decides which analytics events actually leave the device (N-103): the Apple TV's `AnalyticsGate` (1.0.35), same rules, same
 * numbers. TelemetryDeck counts (and bills) every signal, and the free plan is at 80%, so the app can be as chatty as it likes
 * and the gate decides what is worth a signal.
 *
 * Every rule works per session: one foreground visit, closed by `app.session.ended`. A TV left playing never goes to the
 * background, so a session longer than `windowSeconds` gets a fresh allowance each window.
 *
 * - High-rate signals are sent the first time each kind happens in a session (one `playback.error` per backend and code, one
 *   `playback.ready` per backend and delivery, one `channel.tuned` per backend and method), then only counted.
 * - `playback.stopped` is merged per channel stay: programme boundaries on the same channel add up into one signal, and stays
 *   shorter than `minStaySeconds` (surfing) are dropped. The summed watch time per channel survives.
 * - Every signal name has a ceiling and the window has one overall, so a loop nobody has found yet cannot run up the bill.
 * - `app.session.ended` always goes out and carries the session's counts (tunes, playback starts, errors, signals held back).
 *
 * A plain class with the clock passed in, so the caps are tested without timers. Not thread safe: [Analytics] holds a lock.
 */
class AnalyticsGate(val limits: Limits = Limits()) {
    data class Limits(
        /** Allowance reset for sessions that never background (a TV left on overnight). */
        val windowSeconds: Double = 4.0 * 3600,
        /** Most signals one window may send, whatever their names. A backstop only. */
        val perWindow: Int = 60,
        /** A channel stay shorter than this is surfing, not watching, and is not sent. */
        val minStaySeconds: Double = 60.0,
        /** Most merged `playback.stopped` signals per window. */
        val stopsPerWindow: Int = 12,
    )

    /**
     * How one signal name is thinned. `identity` lists the parameters that make two events "the same kind" (empty = the name
     * alone, null = every parameter); only the first of each kind per window is sent. `limit` caps the name per window.
     */
    data class Rule(val identity: List<String>?, val limit: Int)

    private var windowStartMs: Long? = null
    private val seenKinds = HashSet<String>()
    private val sentByName = HashMap<String, Int>()
    private var sentInWindow = 0
    private var stopsInWindow = 0
    private var held: Held? = null
    private var summary = AnalyticsSessionSummary()

    private class Held(val event: AnalyticsEvent.PlaybackStopped, val kind: String, val seconds: Double)

    /** Takes one event and returns what to send now: usually none or one, two when a held `playback.stopped` is released with it. */
    fun admit(event: AnalyticsEvent, nowMs: Long): List<AnalyticsEvent> {
        val out = ArrayList<AnalyticsEvent>(2)
        val start = windowStartMs
        if (start != null && (nowMs - start) / 1000.0 >= limits.windowSeconds) {
            releaseHeld(out); startWindow(nowMs)
        } else if (start == null) startWindow(nowMs)
        summary = summary.observe(event)

        when (event) {
            is AnalyticsEvent.SessionEnded -> {
                releaseHeld(out)
                out += AnalyticsEvent.SessionEnded(event.activeSeconds, summary)
                reset()
            }
            is AnalyticsEvent.PlaybackStopped -> {
                val kind = kindOf(event, null)
                val h = held
                if (h != null && h.kind == kind) held = Held(h.event, kind, h.seconds + event.activeWatchSeconds)
                else { releaseHeld(out); held = Held(event, kind, event.activeWatchSeconds) }
            }
            else -> if (admitByRule(event)) out += event else summary = summary.copy(suppressed = summary.suppressed + 1)
        }
        return out
    }

    private fun reset() {
        windowStartMs = null; seenKinds.clear(); sentByName.clear(); sentInWindow = 0; stopsInWindow = 0; held = null
        summary = AnalyticsSessionSummary()
    }

    private fun startWindow(nowMs: Long) {
        windowStartMs = nowMs; seenKinds.clear(); sentByName.clear(); sentInWindow = 0; stopsInWindow = 0
    }

    private fun admitByRule(event: AnalyticsEvent): Boolean {
        val rule = rule(event.name) ?: return true
        val kind = kindOf(event, rule.identity)
        if (kind in seenKinds || (sentByName[event.name] ?: 0) >= rule.limit || sentInWindow >= limits.perWindow) return false
        seenKinds += kind
        sentByName[event.name] = (sentByName[event.name] ?: 0) + 1
        sentInWindow++
        return true
    }

    /** Sends the held channel stay if it was long enough to be watching and there is room for it; otherwise counts it as held back. */
    private fun releaseHeld(out: MutableList<AnalyticsEvent>) {
        val h = held ?: return
        held = null
        if (h.seconds < limits.minStaySeconds || stopsInWindow >= limits.stopsPerWindow || sentInWindow >= limits.perWindow) {
            summary = summary.copy(suppressed = summary.suppressed + 1)
            return
        }
        stopsInWindow++; sentInWindow++
        val e = h.event
        out += AnalyticsEvent.PlaybackStopped(e.channelNumber, e.backend, e.delivery, e.channel, h.seconds)
    }

    companion object {
        /** The policy table. `null` means the signal always goes out. */
        fun rule(name: String): Rule? = when (name) {
            "app.launch", "app.session.ended" -> null
            "channel.tuned" -> Rule(listOf("backend", "method"), 4)
            "playback.ready" -> Rule(listOf("backend", "delivery"), 4)
            "playback.error" -> Rule(listOf("backend", "code"), 6)
            "playback.transcode_fallback" -> Rule(listOf("backend"), 2)
            "setting.changed" -> Rule(null, 20)
            "rate.tapped", "rate.opened", "rating_nudge.shown", "rating_nudge.tapped", "rating_nudge.opened",
            "library.load.empty", "library.load.stop_waiting_tapped" -> Rule(emptyList(), 1)
            // connect.*, library.*, and anything added later.
            else -> Rule(null, 5)
        }

        /** `name|key=value|...` over the identity parameters, in a fixed order. */
        fun kindOf(event: AnalyticsEvent, identity: List<String>?): String {
            val params = event.parameters
            val keys = identity ?: params.keys.sorted()
            return (listOf(event.name) + keys.map { "$it=${params[it] ?: ""}" }).joinToString("|")
        }
    }
}
