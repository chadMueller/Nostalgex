package com.muellhaus.nostalgex.analytics

import android.util.Log
import com.muellhaus.nostalgex.engine.AnalyticsEvent
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * TelemetryDeck's HTTPS ingest, API v2 (https://docs.telemetrydeck.com/ingest/v2/): a POST of a JSON array of signals to
 * `https://nom.telemetrydeck.com/v2/`, each `{type, appID, clientUser, sessionID, isTestMode, floatValue?, payload}`. No SDK:
 * one small request, batched, so the app takes on no dependency and sends nothing the catalog does not list.
 *
 * Cheap on purpose: signals wait in memory, go out in one request every 30 seconds or at 10 queued, and a request that fails is
 * dropped (analytics never retry into a TV's memory or storage). The session ID is random per app start. Never logs a payload.
 */
class TelemetryDeckTransport(private val appId: String, private val clientUser: String) {
    private val sessionId = UUID.randomUUID().toString()
    private val queue = ArrayList<JSONObject>()
    private val executor = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "nostalgex-analytics").apply { isDaemon = true } }
    private val http = OkHttpClient.Builder().callTimeout(10, TimeUnit.SECONDS).build()
    private var scheduled = false

    fun enqueue(event: AnalyticsEvent, context: Map<String, String>) {
        val payload = JSONObject()
        for ((k, v) in context) payload.put(k, v)
        for ((k, v) in event.parameters) payload.put(k, v)
        val signal = JSONObject()
            .put("type", event.name).put("appID", appId).put("clientUser", clientUser)
            .put("sessionID", sessionId).put("isTestMode", false).put("payload", payload)
        event.floatValue?.let { signal.put("floatValue", it) }
        synchronized(this) {
            queue += signal
            if (queue.size >= 10) { executor.execute(::flush); return }
            if (!scheduled) { scheduled = true; executor.schedule({ synchronized(this) { scheduled = false }; flush() }, 30, TimeUnit.SECONDS) }
        }
    }

    fun flushSoon() { executor.execute(::flush) }

    private fun flush() {
        val batch = synchronized(this) { if (queue.isEmpty()) return; val b = ArrayList(queue); queue.clear(); b }
        val body = JSONArray(batch).toString().toRequestBody("application/json; charset=utf-8".toMediaType())
        val ok = runCatching { http.newCall(Request.Builder().url(ENDPOINT).post(body).build()).execute().use { it.isSuccessful } }.getOrDefault(false)
        Log.i("Nostalgex", "ANALYTICS sent ${batch.size} signal(s): ${if (ok) "ok" else "dropped"}")
    }

    companion object { const val ENDPOINT = "https://nom.telemetrydeck.com/v2/" }
}
