package com.muellhaus.nostalgex.engine

import java.net.URLEncoder

/**
 * OPEN IN PLEX and OPEN IN JELLYFIN (#321, N-102): what the Now Playing panel sends to the server's own app, so the
 * app lands on the programme and not on its home screen.
 *
 * What Plex for Android TV (2026.23.1, `com.plexapp.android`) answers to, proven on the basement Google TV on 2026-12-01:
 * `plex://watch/video?uri=<url-encoded server://<machineIdentifier>/com.plexapp.plugins.library/library/metadata/<ratingKey>>`,
 * ACTION_VIEW aimed at the package. It starts the item playing at once (Aladdin, key 604). The other forms (the Apple TV's
 * `plex://preplay/...`, `plex://server://...` with or without `autoPlay`, and an app.plex.tv link) were delivered to Plex and
 * ignored: it stayed on its home screen. The form is Plex's own: its deep link handling matches
 * `^server://([^/]+)/com\.plexapp\.plugins\.library(/.+)$` and its own Continue Watching rows build
 * `plex://watch/video?uri=<encoded server uri>&offset=<viewOffset / 1000>` (read from the APK's dex), so the offset is in
 * seconds. A cold start with Plex profiles shows Plex's "Who's watching?" first; that is Plex's own behaviour.
 */
object OpenInPlex {
    /** Plex for Android TV (and for Android). */
    const val PACKAGE = "com.plexapp.android"

    private val machineId = Regex("[A-Za-z0-9]{8,64}")
    private val key = Regex("[0-9]{1,12}")

    /** The item as Plex names it, `server://<machine>/com.plexapp.plugins.library/library/metadata/<key>`, or null when the server or the item can't be named (a demo or odd key). */
    fun serverUri(machineIdentifier: String?, ratingKey: String?): String? {
        if (machineIdentifier == null || ratingKey == null || !machineId.matches(machineIdentifier) || !key.matches(ratingKey)) return null
        return "server://$machineIdentifier/com.plexapp.plugins.library/library/metadata/$ratingKey"
    }

    /**
     * The link that plays the item in Plex for Android TV, from `offsetSec` seconds in (Plex's own `&offset=`, seconds), or null
     * when the item can't be named. A negative offset counts as the start.
     */
    fun watchLink(machineIdentifier: String?, ratingKey: String?, offsetSec: Long = 0): String? {
        val uri = serverUri(machineIdentifier, ratingKey) ?: return null
        return "plex://watch/video?uri=${URLEncoder.encode(uri, "UTF-8")}&offset=${maxOf(0L, offsetSec)}"
    }

    /** The Apple TV's link, kept as the fallback: it is what OPEN IN PLEX sent before, and Plex at least opens for it. */
    fun preplayLink(machineIdentifier: String?, ratingKey: String): String =
        "plex://preplay/?metadataKey=%2Flibrary%2Fmetadata%2F$ratingKey&server=${machineIdentifier.orEmpty()}"
}

object OpenInJellyfin {
    /** Jellyfin for Android TV's launcher activity, which opens an item's details for an `ItemId` extra. */
    const val PACKAGE = "org.jellyfin.androidtv"
    const val ITEM_ID_EXTRA = "ItemId"

    private val hex32 = Regex("[0-9a-fA-F]{32}")

    /** The app reads the id as a UUID (`toUUIDOrNull`), so the server's 32 hex digits get their dashes. Anything else goes as it is. */
    fun itemId(ratingKey: String): String =
        if (hex32.matches(ratingKey)) "${ratingKey.substring(0, 8)}-${ratingKey.substring(8, 12)}-${ratingKey.substring(12, 16)}-${ratingKey.substring(16, 20)}-${ratingKey.substring(20)}"
        else ratingKey
}
