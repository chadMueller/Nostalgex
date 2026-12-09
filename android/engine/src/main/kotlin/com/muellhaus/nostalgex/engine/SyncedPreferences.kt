package com.muellhaus.nostalgex.engine

/**
 * The preferences that follow the viewer to a new TV, and nothing else: the Apple TV's `PreferenceSync.syncedKeys`
 * under Android's own key names (the Apple TV's legacy report-playback key has no Android counterpart), 14 of them,
 * and two more of Android's own, [FRANCHISE_DEFAULTS_FROZEN_KEY] and [FRANCHISE_FREEZE_ON_KEY], 16 in all. Server
 * addresses, tokens, user ids, the saved library and every cache stay on the device; this list is the whole of what
 * Auto Backup is allowed to carry, through a mirror file of its own (`nostalgex_backup`) that is the only file the
 * backup rules include.
 */
object SyncedPreferences {
    enum class Kind { STRING_SET_NOT_EMPTY, STRING_SET, BOOL, STRING }

    data class Key(val name: String, val kind: Kind)

    /**
     * Set once the update's former-defaults freeze has run (Prefs.migrateFranchiseDefaultsIfNeeded), the Apple TV's key. A backup that
     * holds it was made after the update, so the TV that restores it must not migrate again; a backup without it was made before the
     * update, and the restored TV migrates as for an existing install. The Apple TV keeps it per TV (it is not in its syncedKeys).
     */
    const val FRANCHISE_DEFAULTS_FROZEN_KEY = "nostalgex_franchise_defaults_frozen"

    /**
     * The franchise ids that freeze switched on, the Apple TV's key. It travels with the ON (nostalgex_enabled_franchises) so a restored
     * TV still tells the freeze's ON from the viewer's own and never airs a franchise under 12 hours on the freeze's say.
     */
    const val FRANCHISE_FREEZE_ON_KEY = "nostalgex_franchise_freeze_on"

    val keys: List<Key> = listOf(
        Key("enabledBundles", Kind.STRING_SET_NOT_EMPTY),           // never an empty lineup
        Key("nostalgex_enabled_collections", Kind.STRING_SET),
        Key("nostalgex_enabled_franchises", Kind.STRING_SET),
        Key("nostalgex_disabled_franchises", Kind.STRING_SET),
        Key(FranchiseNumbering.STORAGE_KEY, Kind.STRING_SET),       // static franchise channel numbers
        Key("retroMode", Kind.BOOL),
        Key(GuideTextSize.STORAGE_KEY, Kind.STRING),
        Key("subtitlesInFullScreen", Kind.BOOL),
        Key("autoSubtitles", Kind.BOOL),
        Key("subtitleLanguage", Kind.STRING),
        Key("audioLanguage", Kind.STRING),
        Key(StreamQuality.STORAGE_KEY, Kind.STRING),
        Key("nostalgex_show_now_playing_v2", Kind.BOOL),
        Key("nostalgex_mark_watched_v2", Kind.BOOL),
        Key(FRANCHISE_DEFAULTS_FROZEN_KEY, Kind.BOOL),              // Android's own: a restored TV must not migrate again
        Key(FRANCHISE_FREEZE_ON_KEY, Kind.STRING_SET),              // Android's own: what the freeze switched on
    )

    /** The name of the mirror file in `shared_prefs`, the one file the backup rules include. */
    const val MIRROR_FILE = "nostalgex_backup"

    /**
     * What to copy from `all` (a preferences file's contents): only the listed keys, only when the value has the key's
     * kind (a set of strings, a boolean or a string), and never an empty lineup.
     */
    fun pick(all: Map<String, *>): Map<String, Any> {
        val out = LinkedHashMap<String, Any>()
        for ((name, kind) in keys) {
            val v = all[name] ?: continue
            val ok = when (kind) {
                Kind.STRING_SET_NOT_EMPTY -> v is Set<*> && v.isNotEmpty() && v.all { it is String }
                Kind.STRING_SET -> v is Set<*> && v.all { it is String }
                Kind.BOOL -> v is Boolean
                Kind.STRING -> v is String
            }
            if (ok) out[name] = v
        }
        return out
    }
}
