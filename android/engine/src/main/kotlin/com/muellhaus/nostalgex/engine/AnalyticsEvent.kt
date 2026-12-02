package com.muellhaus.nostalgex.engine

/**
 * Every signal the Android app can send to TelemetryDeck (N-103). The names and parameters are the Apple TV's
 * `AnalyticsEvent.swift` (1.0.35, `5d4da88d`), so one dashboard reads both; Android adds `platform=android` on every signal
 * (see [AnalyticsContext]). Closed on purpose: this file is the only place an event name or a parameter lives, so a grep for a
 * signal name lands here, and the privacy policy and Data safety answers are read from it ([AnalyticsEvent.catalog]).
 *
 * "Can send", not "sends every time": [AnalyticsGate] decides how many of each actually leave the device.
 *
 * What is never in an event: a programme or episode title, a library or collection name, a server address, a sign-in, a
 * place, an account. A channel is its fixed id and name from the app's own channels.json and its bundle key
 * ([AnalyticsChannel]); a viewer's own collection or franchise channel is its bundle key only.
 *
 * Not ported, because they have no Android counterpart: `credentials.*` (the Apple Keychain) and `tip.*` (no tip jar).
 */
enum class AnalyticsBackend(val wire: String) { PLEX("plex"), JELLYFIN("jellyfin"), EMBY("emby"), DEMO("demo") }

/** How a sign-in was started: the plex.tv PIN, a username and password (Jellyfin, Emby), or Jellyfin Quick Connect. */
enum class AnalyticsConnectMethod(val wire: String) { PIN("pin"), PASSWORD("password"), QUICK_CONNECT("quick_connect") }

/** How a channel change was started by the viewer. Automatic re-selections (a library load, a restore, a refresh) are never counted. */
enum class AnalyticsTuneMethod(val wire: String) { GUIDE("guide"), MINI_STRIP("mini_strip"), NEXT("next"), PREVIOUS("previous") }

enum class AnalyticsDelivery(val wire: String) { DIRECT_PLAY("direct_play"), TRANSCODE("transcode") }

/** A short fixed vocabulary of playback failures, so the dashboard groups them. */
enum class AnalyticsPlaybackError(val wire: String) {
    NO_PLAYABLE_SOURCE("no_playable_source"),
    TRANSCODING_UNAVAILABLE("transcoding_unavailable"),
    PLAYER_FAILED("player_failed"),
    WATCHDOG_SKIP("watchdog_skip"),
    STALLED("stalled");

    companion object {
        /** A failure as the dashboard groups it. Only the kind goes: never a server's name, an address or a status text. */
        fun of(failure: PlaybackFailure): AnalyticsPlaybackError = when (failure) {
            is PlaybackFailure.NoPlayableSource -> NO_PLAYABLE_SOURCE
            is PlaybackFailure.TranscodingUnavailable -> TRANSCODING_UNAVAILABLE
            is PlaybackFailure.ServerTooSlow -> STALLED
            is PlaybackFailure.ChannelStopped -> of(failure.last)
            else -> PLAYER_FAILED
        }
    }
}

enum class AnalyticsLaunch(val wire: String) { FIRST("first"), RETURNING("returning") }

/**
 * The cross-install identity of the channel a signal is about (the Apple TV's `AnalyticsChannelDescriptor`).
 * A static channel (in the app's own channels.json) sends its id, its name and its bundle key. A viewer's own collection or
 * franchise channel sends the bundle key only: its name is the viewer's own title and never leaves the TV.
 */
data class AnalyticsChannel(val kind: Kind, val channelId: Int?, val channelName: String?, val bundle: String) {
    enum class Kind(val wire: String) { STATIC("static"), COLLECTION("collection") }

    val wireParameters: Map<String, String>
        get() = buildMap {
            put("channelType", kind.wire)
            put("bundle", bundle)
            channelId?.let { put("channelID", it.toString()) }
            channelName?.let { put("channelName", it) }
        }

    companion object {
        /**
         * A channel whose category is a collection category and that has no rules was built from the viewer's own collections or
         * franchises: only the bundle goes. Everything else is a static channel of the app's catalog.
         */
        fun describe(id: Int, name: String, category: String?, hasRules: Boolean): AnalyticsChannel {
            if (category != null && !hasRules && CollectionCategory.entries.any { it.wire == category }) {
                return AnalyticsChannel(Kind.COLLECTION, null, null, "collections-$category")
            }
            return AnalyticsChannel(Kind.STATIC, id, name, category ?: "uncategorized")
        }
    }
}

/** Counts for one session, sent as coarse buckets on `app.session.ended`. */
data class AnalyticsSessionSummary(
    val tunes: Int = 0,
    val playbackStarts: Int = 0,
    val playbackErrors: Int = 0,
    /** Signals the gate counted but did not send. */
    val suppressed: Int = 0,
    val backend: String? = null,
) {
    fun observe(event: AnalyticsEvent): AnalyticsSessionSummary = when (event) {
        is AnalyticsEvent.ChannelTuned -> copy(tunes = tunes + 1, backend = event.backend.wire)
        is AnalyticsEvent.PlaybackReady -> copy(playbackStarts = playbackStarts + 1, backend = event.backend.wire)
        is AnalyticsEvent.PlaybackError -> copy(playbackErrors = playbackErrors + 1, backend = event.backend.wire)
        else -> event.parameters["backend"]?.let { copy(backend = it) } ?: this
    }

    val wireParameters: Map<String, String>
        get() = buildMap {
            put("tunes", bucket(tunes)); put("playbackStarts", bucket(playbackStarts))
            put("playbackErrors", bucket(playbackErrors)); put("suppressed", bucket(suppressed))
            backend?.let { put("backend", it) }
        }

    companion object {
        fun bucket(n: Int): String = when {
            n < 1 -> "0"; n == 1 -> "1"; n <= 5 -> "2-5"; n <= 20 -> "6-20"; n <= 50 -> "21-50"; n <= 200 -> "51-200"; else -> "201+"
        }
    }
}

private fun Boolean.s() = if (this) "true" else "false"

sealed class AnalyticsEvent {
    abstract val name: String
    open val parameters: Map<String, String> get() = emptyMap()
    /** The numeric payload (`floatValue` on the wire): watch seconds, or seconds in the foreground. */
    open val floatValue: Double? get() = null

    // Launch
    data class Launch(val kind: AnalyticsLaunch) : AnalyticsEvent() {
        override val name get() = "app.launch"; override val parameters get() = mapOf("kind" to kind.wire)
    }

    // Connect
    data class ConnectStarted(val backend: AnalyticsBackend, val method: AnalyticsConnectMethod) : AnalyticsEvent() {
        override val name get() = "connect.started"; override val parameters get() = mapOf("backend" to backend.wire, "method" to method.wire)
    }
    data class ConnectCompleted(val backend: AnalyticsBackend, val serverCount: Int) : AnalyticsEvent() {
        override val name get() = "connect.completed"; override val parameters get() = mapOf("backend" to backend.wire, "serverCount" to serverCount.toString())
    }
    /** `reason` is a fixed short code, never a message. */
    data class ConnectFailed(val backend: AnalyticsBackend, val reason: String) : AnalyticsEvent() {
        override val name get() = "connect.failed"; override val parameters get() = mapOf("backend" to backend.wire, "reason" to reason)
    }
    data class ConnectCancelled(val backend: AnalyticsBackend, val method: AnalyticsConnectMethod) : AnalyticsEvent() {
        override val name get() = "connect.cancelled"; override val parameters get() = mapOf("backend" to backend.wire, "method" to method.wire)
    }
    data class ConnectCodeExpired(val backend: AnalyticsBackend, val method: AnalyticsConnectMethod) : AnalyticsEvent() {
        override val name get() = "connect.code_expired"; override val parameters get() = mapOf("backend" to backend.wire, "method" to method.wire)
    }
    data class ConnectServerPickerConfirmed(val backend: AnalyticsBackend, val serverCount: Int) : AnalyticsEvent() {
        override val name get() = "connect.server_picker.confirmed"; override val parameters get() = mapOf("backend" to backend.wire, "serverCount" to serverCount.toString())
    }
    data class ConnectLibrarySelectionConfirmed(val backend: AnalyticsBackend, val sectionCount: Int, val excludedCount: Int) : AnalyticsEvent() {
        override val name get() = "connect.library_selection.confirmed"
        override val parameters get() = mapOf("backend" to backend.wire, "sectionCount" to sectionCount.toString(), "excludedCount" to excludedCount.toString())
    }

    // Library
    data class LibraryLoadStarted(val background: Boolean, val firstLoad: Boolean) : AnalyticsEvent() {
        override val name get() = "library.load.started"; override val parameters get() = mapOf("background" to background.s(), "firstLoad" to firstLoad.s())
    }
    data class LibraryLoadCompleted(val channelCount: Int, val itemCount: Int, val background: Boolean, val durationMs: Int, val partial: Boolean) : AnalyticsEvent() {
        override val name get() = "library.load.completed"
        override val parameters get() = mapOf(
            "channelCount" to channelCount.toString(), "itemCount" to itemCount.toString(), "background" to background.s(),
            "durationMs" to durationMs.toString(), "partial" to partial.s(),
        )
    }
    data class LibraryLoadFailed(val reason: String, val background: Boolean) : AnalyticsEvent() {
        override val name get() = "library.load.failed"; override val parameters get() = mapOf("reason" to reason, "background" to background.s())
    }
    data class LibraryLoadAbandoned(val background: Boolean, val itemsFound: Int, val userInitiated: Boolean) : AnalyticsEvent() {
        override val name get() = "library.load.abandoned"
        override val parameters get() = mapOf("background" to background.s(), "itemsFound" to itemsFound.toString(), "userInitiated" to userInitiated.s())
    }
    data object LibraryLoadEmpty : AnalyticsEvent() { override val name get() = "library.load.empty" }
    data object LibraryStopWaitingTapped : AnalyticsEvent() { override val name get() = "library.load.stop_waiting_tapped" }
    data class LibraryRefreshBackgroundFailed(val reason: String) : AnalyticsEvent() {
        override val name get() = "library.refresh.background_failed"; override val parameters get() = mapOf("reason" to reason)
    }

    // Tuning and playback
    data class ChannelTuned(val channelNumber: Int, val backend: AnalyticsBackend, val method: AnalyticsTuneMethod, val channel: AnalyticsChannel) : AnalyticsEvent() {
        override val name get() = "channel.tuned"
        override val parameters get() = mapOf("channelNumber" to channelNumber.toString(), "backend" to backend.wire, "method" to method.wire) + channel.wireParameters
    }
    data class PlaybackReady(val channelNumber: Int, val backend: AnalyticsBackend, val delivery: AnalyticsDelivery, val channel: AnalyticsChannel) : AnalyticsEvent() {
        override val name get() = "playback.ready"
        override val parameters get() = mapOf("channelNumber" to channelNumber.toString(), "backend" to backend.wire, "delivery" to delivery.wire) + channel.wireParameters
    }
    /** `activeWatchSeconds` rides as the float value, not as a parameter. */
    data class PlaybackStopped(val channelNumber: Int, val backend: AnalyticsBackend, val delivery: AnalyticsDelivery, val channel: AnalyticsChannel, val activeWatchSeconds: Double) : AnalyticsEvent() {
        override val name get() = "playback.stopped"
        override val parameters get() = mapOf("channelNumber" to channelNumber.toString(), "backend" to backend.wire, "delivery" to delivery.wire) + channel.wireParameters
        override val floatValue get() = activeWatchSeconds
    }
    data class PlaybackError(val channelNumber: Int, val backend: AnalyticsBackend, val code: AnalyticsPlaybackError) : AnalyticsEvent() {
        override val name get() = "playback.error"
        override val parameters get() = mapOf("channelNumber" to channelNumber.toString(), "backend" to backend.wire, "code" to code.wire)
    }
    data class PlaybackTranscodeFallback(val channelNumber: Int, val backend: AnalyticsBackend) : AnalyticsEvent() {
        override val name get() = "playback.transcode_fallback"; override val parameters get() = mapOf("channelNumber" to channelNumber.toString(), "backend" to backend.wire)
    }

    // Settings and UX. `key` is a short fixed identifier, `value` a short serialized value (true/false, a language code, a bucket, "tapped").
    data class SettingChanged(val key: String, val value: String) : AnalyticsEvent() {
        override val name get() = "setting.changed"; override val parameters get() = mapOf("key" to key, "value" to value)
    }
    data object RateTapped : AnalyticsEvent() { override val name get() = "rate.tapped" }
    data object RatingNudgeShown : AnalyticsEvent() { override val name get() = "rating_nudge.shown" }
    data object RatingNudgeTapped : AnalyticsEvent() { override val name get() = "rating_nudge.tapped" }
    data class RatingNudgeOpened(val accepted: Boolean, val variant: String) : AnalyticsEvent() {
        override val name get() = "rating_nudge.opened"; override val parameters get() = mapOf("accepted" to accepted.s(), "variant" to variant)
    }
    data class RateOpened(val accepted: Boolean, val variant: String) : AnalyticsEvent() {
        override val name get() = "rate.opened"; override val parameters get() = mapOf("accepted" to accepted.s(), "variant" to variant)
    }

    /** Once every time the app goes to the background, with the seconds in the foreground as the float value. The gate fills `summary`. */
    data class SessionEnded(val activeSeconds: Double, val summary: AnalyticsSessionSummary? = null) : AnalyticsEvent() {
        override val name get() = "app.session.ended"
        override val parameters get() = summary?.wireParameters ?: emptyMap()
        override val floatValue get() = activeSeconds
    }

    companion object {
        /**
         * Every signal name and the parameter names it can carry, for the privacy policy and the Data safety answers. Generated
         * from samples, so a new event class that is not listed here fails the catalog test.
         */
        fun catalog(): Map<String, Set<String>> {
            val ch = AnalyticsChannel(AnalyticsChannel.Kind.STATIC, 1, "X", "nostalgex")
            val p = AnalyticsBackend.PLEX
            val m = AnalyticsConnectMethod.PIN
            val samples = listOf<AnalyticsEvent>(
                Launch(AnalyticsLaunch.FIRST), ConnectStarted(p, m), ConnectCompleted(p, 1), ConnectFailed(p, "x"), ConnectCancelled(p, m),
                ConnectCodeExpired(p, m), ConnectServerPickerConfirmed(p, 1), ConnectLibrarySelectionConfirmed(p, 1, 0),
                LibraryLoadStarted(false, true), LibraryLoadCompleted(1, 1, false, 1, false), LibraryLoadFailed("x", false),
                LibraryLoadAbandoned(false, 0, true), LibraryLoadEmpty, LibraryStopWaitingTapped, LibraryRefreshBackgroundFailed("x"),
                ChannelTuned(1, p, AnalyticsTuneMethod.GUIDE, ch), PlaybackReady(1, p, AnalyticsDelivery.DIRECT_PLAY, ch),
                PlaybackStopped(1, p, AnalyticsDelivery.DIRECT_PLAY, ch, 1.0), PlaybackError(1, p, AnalyticsPlaybackError.STALLED),
                PlaybackTranscodeFallback(1, p), SettingChanged("k", "v"), RateTapped, RatingNudgeShown, RatingNudgeTapped,
                RatingNudgeOpened(true, "a"), RateOpened(true, "a"), SessionEnded(1.0, AnalyticsSessionSummary(backend = "plex")),
            )
            return samples.associate { it.name to (it.parameters.keys + if (it.floatValue != null) setOf("floatValue") else emptySet()) }
        }
    }
}
