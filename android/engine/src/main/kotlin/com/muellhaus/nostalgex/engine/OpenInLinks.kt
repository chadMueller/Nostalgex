package com.muellhaus.nostalgex.engine

/**
 * OPEN IN PLEX and OPEN IN JELLYFIN (#321, N-102): what the Now Playing panel sends to the server's own app, so the
 * app lands on the programme and not on its home screen.
 *
 * The Apple TV's link, `plex://preplay/?metadataKey=...&server=...`, is the iOS and tvOS form; Plex for Android TV
 * opens and ignores it. The form Plex for Android and Android TV answers to is
 * `plex://server://<machineIdentifier>/com.plexapp.plugins.library/library/metadata/<ratingKey>` with ACTION_VIEW,
 * reported on Plex's forum (Android Intents, Android TV Intents) as opening the item's page, and playing it with
 * the extra `android.intent.extra.START_PLAYBACK` true. That is read from reports, not yet from a device.
 */
object OpenInPlex {
    /** Plex for Android TV (and for Android). */
    const val PACKAGE = "com.plexapp.android"

    /** `true` plays the item, `false` opens its page. */
    const val START_PLAYBACK_EXTRA = "android.intent.extra.START_PLAYBACK"

    private val machineId = Regex("[A-Za-z0-9]{8,64}")
    private val key = Regex("[0-9]{1,12}")

    /** The link Plex for Android TV opens at the item, or null when the server or the item can't be named (a demo or odd key). */
    fun itemLink(machineIdentifier: String?, ratingKey: String?): String? {
        if (machineIdentifier == null || ratingKey == null || !machineId.matches(machineIdentifier) || !key.matches(ratingKey)) return null
        return "plex://server://$machineIdentifier/com.plexapp.plugins.library/library/metadata/$ratingKey"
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
