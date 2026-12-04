package com.muellhaus.nostalgex.analytics

import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.util.Log
import com.muellhaus.nostalgex.BuildConfig
import com.muellhaus.nostalgex.engine.AnalyticsContext
import com.muellhaus.nostalgex.engine.AnalyticsDestination
import com.muellhaus.nostalgex.engine.AnalyticsEvent
import com.muellhaus.nostalgex.engine.AnalyticsGate
import com.muellhaus.nostalgex.engine.AnalyticsLaunch
import java.security.MessageDigest
import java.util.UUID

/**
 * Usage analytics to TelemetryDeck, the same app and the same signals as the Apple TV (N-103). The facade every call site uses:
 * `Analytics.track(event)`. Nothing leaves unless this is a release build on a real TV with an app ID ([enabled]); in a debug
 * build, on an emulator, in a test or a harness every call is a no-op, so no signal is spent on development.
 *
 * Each event goes through one [AnalyticsGate] (the Apple TV's thinning and caps) and then to [TelemetryDeckTransport], which
 * batches them. The only identifier is a random install ID made on this TV, kept in a file Auto Backup does not copy, and sent
 * as a SHA-256 hash; no Android ID, advertising ID, account, address or title. Nothing here is logged beyond a signal's name.
 *
 * The signals and what each carries are listed in `AnalyticsEvent.catalog()` and in docs/ANDROID-ANALYTICS.md.
 */
object Analytics {
    private const val TAG = "Nostalgex"
    private const val FILE = "nostalgex_analytics"

    @Volatile private var transport: TelemetryDeckTransport? = null
    private val gate = AnalyticsGate()
    private val lock = Any()
    @Volatile private var demo = false
    @Volatile private var version = ""
    private var foregroundSince = 0L

    /** Whether this process sends anything. Decided once at [configure]. */
    @Volatile var enabled = false
        private set

    /** Called once from the Application's first activity. Safe to call in any build: a build that does not send keeps no state. */
    fun configure(context: Context) {
        val app = context.applicationContext
        val isEmulator = AnalyticsDestination.looksLikeEmulator(
            Build.FINGERPRINT, Build.HARDWARE, Build.PRODUCT, Build.MODEL, Build.MANUFACTURER, Build.BRAND, Build.DEVICE,
        )
        enabled = AnalyticsDestination.sendsSignals(
            isDebugBuild = BuildConfig.DEBUG, isEmulator = isEmulator, isConfigured = BuildConfig.TELEMETRYDECK_APP_ID.isNotBlank(),
        )
        if (!enabled) {
            Log.i(TAG, "ANALYTICS off (debug=${BuildConfig.DEBUG}, emulator=$isEmulator, configured=${BuildConfig.TELEMETRYDECK_APP_ID.isNotBlank()})")
            return
        }
        version = "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})"
        val prefs = app.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        var id = prefs.getString("install", null)
        val first = id == null
        if (id == null) { id = UUID.randomUUID().toString(); prefs.edit().putString("install", id).apply() }
        transport = TelemetryDeckTransport(BuildConfig.TELEMETRYDECK_APP_ID, clientUser = sha256("nostalgex-android:$id"))
        Log.i(TAG, "ANALYTICS on")
        track(AnalyticsEvent.Launch(if (first) AnalyticsLaunch.FIRST else AnalyticsLaunch.RETURNING))
    }

    /** Demo mode is its own cohort: every signal says so, as on the Apple TV. */
    fun setDemoMode(on: Boolean) { demo = on }

    /** Offer one event. The gate may send it, hold it, merge it or only count it. */
    fun track(event: AnalyticsEvent) {
        val t = transport ?: return
        val out = synchronized(lock) { gate.admit(event, System.currentTimeMillis()) }
        if (out.isEmpty()) return
        val context = AnalyticsContext.parameters(demo, version)
        for (e in out) t.enqueue(e, context)
        // The session's end is the app going to the background: send now, the process may not live long.
        if (out.any { it is AnalyticsEvent.SessionEnded }) t.flushSoon()
    }

    /** The app came to the front (an activity started). */
    fun foreground() {
        if (!enabled) return
        synchronized(lock) { foregroundSince = SystemClock.elapsedRealtime() }
    }

    /** The app left the front: one `app.session.ended` with the seconds spent in it. */
    fun background() {
        if (!enabled) return
        val secs = synchronized(lock) {
            val s = if (foregroundSince > 0) (SystemClock.elapsedRealtime() - foregroundSince) / 1000.0 else 0.0
            foregroundSince = 0; s
        }
        if (secs > 0) track(AnalyticsEvent.SessionEnded(secs))
    }

    private fun sha256(s: String): String =
        MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
}
