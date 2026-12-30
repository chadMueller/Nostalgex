package com.muellhaus.nostalgex.engine

/**
 * The query of the Plex server stream's request (`/video/:/transcode/universal/start.m3u8`, and its `decision`),
 * in the order the app sends it. One place, so a test can pin it.
 *
 * Subtitles: `subtitles=none` asks Plex not to burn the account's selected track into the picture. Left out or
 * `auto`, a selected ASS or SRT track is burned, and a video copy becomes a re-encode (GitHub #382, I-146).
 * Plex's profile for the `Android` platform burns whatever is selected and ignores `none`, measured on the
 * decision endpoint (a title with an ASS track: copy and ignore only with `none` AND a platform that is not `Android`).
 * So the platform is sent in lower case, which Plex does not know as Android: video and audio decisions were the
 * same as `Android` on 14 titles of mixed codecs, only the subtitle handling differs. Until proper subtitles
 * exist (N-110) a server stream carries none.
 */
object PlexServerStream {
    /** The platform name Plex's Android profile does not match (see above). */
    const val PLATFORM = "android"

    fun params(
        ratingKey: String, offsetSec: Long, token: String?, session: String, clientId: String,
        local: Boolean, quality: StreamQuality, profileExtra: String,
    ): List<Pair<String, String>> = buildList {
        add("path" to "/library/metadata/$ratingKey")
        add("mediaIndex" to "0")
        add("partIndex" to "0")
        add("protocol" to "hls")
        add("offset" to offsetSec.toString())
        add("copyts" to "1")
        if (PlexLocal.hasToken(token)) add("X-Plex-Token" to token!!)
        add("session" to session)
        add("X-Plex-Session-Identifier" to session)
        add("X-Plex-Client-Identifier" to clientId)
        add("X-Plex-Product" to "Nostalgex")
        add("X-Plex-Platform" to PLATFORM)
        add("X-Plex-Device" to "Android TV")
        add("subtitles" to "none")
        add("location" to if (local) "lan" else "wan")
        add("maxVideoBitrate" to quality.maxBitrateKbps.toString())
        add("videoQuality" to quality.videoQualityIndex.toString())
        add("videoResolution" to quality.resolutionString)
        add("autoAdjustQuality" to "0")
        add("directStream" to "1")
        add("directStreamAudio" to "1")
        add("X-Plex-Client-Profile-Extra" to profileExtra)
    }
}
