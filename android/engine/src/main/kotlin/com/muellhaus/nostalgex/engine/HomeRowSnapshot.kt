package com.muellhaus.nostalgex.engine

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * What the home screen row shows (N-103, the counterpart of the Apple TV's Top Shelf `TopShelfSnapshot`): what is on now on a few
 * channels. The app writes this small file whenever the lineup's schedules are built; the row's background job reads it and does
 * nothing but pick, so it holds no credentials, asks no server and has no scheduling logic that could drift from the app's.
 *
 * Each channel keeps the next few hours of its programmes, so a row stays right while the app is closed: the job takes the
 * programme whose window holds the current time. A snapshot more than [MAX_AGE_MS] old shows nothing rather than lying.
 * The titles are the viewer's own library's and live only in this file and the home screen's own row; they are never logged
 * or sent anywhere.
 */
@Serializable
data class HomeRowSnapshot(val generatedMs: Long, val channels: List<Channel>) {
    @Serializable data class Channel(val id: Int, val number: Int, val name: String, val slots: List<Slot>)
    @Serializable data class Slot(val startMs: Long, val endMs: Long, val title: String)

    /** One tile: the channel, and the programme on it now. */
    data class Tile(val channelId: Int, val channelNumber: Int, val channelName: String, val title: String)

    /** The tiles for `nowMs`: each channel with a programme on now, in channel order, at most [MAX_TILES]; none for a stale snapshot. */
    fun tiles(nowMs: Long): List<Tile> {
        if (nowMs - generatedMs > MAX_AGE_MS || nowMs < generatedMs - 60_000) return emptyList()
        return channels.mapNotNull { c ->
            val s = c.slots.firstOrNull { it.startMs <= nowMs && it.endMs > nowMs } ?: return@mapNotNull null
            Tile(c.id, c.number, c.name, s.title)
        }.take(MAX_TILES)
    }

    fun toJson(): String = JSON.encodeToString(serializer(), this)

    companion object {
        const val MAX_TILES = 6
        /** Six hours: a snapshot is rewritten every time the guide's schedules are built, and every ten minutes while the app is open. */
        const val MAX_AGE_MS = 6L * 3600 * 1000
        /** How far ahead each channel's programmes are kept. */
        const val HORIZON_MS = 5L * 3600 * 1000
        private val JSON = Json { ignoreUnknownKeys = true }

        fun parse(json: String?): HomeRowSnapshot? =
            json?.let { runCatching { JSON.decodeFromString(serializer(), it) }.getOrNull() }

        /** Keeps the slots that matter: the one on now and the ones starting within the horizon, titles trimmed, blanks dropped. */
        fun of(nowMs: Long, channels: List<Channel>): HomeRowSnapshot = HomeRowSnapshot(
            nowMs,
            channels.take(MAX_TILES * 2).map { c ->
                c.copy(slots = c.slots.filter { it.title.isNotBlank() && it.endMs > nowMs && it.startMs < nowMs + HORIZON_MS }
                    .map { it.copy(title = it.title.trim()) })
            }.filter { it.slots.isNotEmpty() },
        )

        /** The deep link a tile opens: `nostalgex://channel/<id>` (DeepLink). */
        fun link(channelId: Int) = DeepLink.forChannel(channelId)
    }
}
