package com.muellhaus.nostalgex.engine

/**
 * EPISODE ORDER (I-103): how a channel picks the episodes of a show. One setting for the whole app, in
 * Settings > CHANNELS. Movies are never affected: a film is its own group in the day's ordering.
 *
 * CLASSIC RERUNS is the default: two consecutive episodes of a show back to back, from a random spot in the
 * series. SHUFFLE airs one at a time, picked at random. The Apple TV's `EpisodeOrder`, the web tuner's
 * `episodeOrder` in scripts/nostalgex-daily-manifest.js and the Roku's EpisodeOrder.brs say the same words.
 * More orders can be added as cases.
 */
enum class EpisodeOrder(
    /** What is saved, under [STORAGE_KEY]; the same words the other products save. */
    val wire: String,
    val title: String,
    val explanation: String,
) {
    /** Two consecutive episodes of a show back to back, from a random spot in the series. */
    CLASSIC_RERUNS("classic", "CLASSIC RERUNS", "Two episodes of a show back to back, in order. Movie channels are not affected."),

    /** One episode at a time, picked at random. */
    SHUFFLE("shuffle", "SHUFFLE", "One episode at a time, picked at random. Movie channels are not affected."),
    ;

    /**
     * Added to a day's pool fingerprint, so a day packed under another order is packed again. Empty for
     * CLASSIC RERUNS: its fingerprint is the one a day packed without a choice has always carried.
     */
    val fingerprintSuffix: String get() = if (this == CLASSIC_RERUNS) "" else "|order=$wire"

    /** The next choice when the row is pressed. */
    val next: EpisodeOrder get() = entries[(ordinal + 1) % entries.size]

    companion object {
        /** The Apple TV's and the web tuner's key (`nostalgex_episode_order`). The default is saved as no key. */
        const val STORAGE_KEY = "nostalgex_episode_order"

        /** A saved word read back; anything else, or nothing, is CLASSIC RERUNS. */
        fun fromWire(wire: String?): EpisodeOrder = entries.firstOrNull { it.wire == wire } ?: CLASSIC_RERUNS
    }
}
