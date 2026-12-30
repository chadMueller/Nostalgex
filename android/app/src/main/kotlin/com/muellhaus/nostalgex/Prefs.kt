package com.muellhaus.nostalgex

import android.content.Context
import android.content.SharedPreferences
import com.muellhaus.nostalgex.engine.ChannelConfig
import com.muellhaus.nostalgex.engine.EpisodeOrder
import com.muellhaus.nostalgex.engine.FranchiseBuilder
import com.muellhaus.nostalgex.engine.FranchiseNumbering
import com.muellhaus.nostalgex.engine.GuideTextSize
import com.muellhaus.nostalgex.engine.GuideTimeout
import com.muellhaus.nostalgex.engine.LanguageChoice
import com.muellhaus.nostalgex.engine.LibrarySection
import com.muellhaus.nostalgex.engine.MediaBrowserLibrary
import com.muellhaus.nostalgex.engine.ManifestStore
import com.muellhaus.nostalgex.engine.StreamQuality
import com.muellhaus.nostalgex.engine.SyncedPreferences
import com.muellhaus.nostalgex.mediabrowser.MediaBrowserServer
import com.muellhaus.nostalgex.engine.LaunchChannelMemory
import com.muellhaus.nostalgex.engine.OpenOnWeather
import com.muellhaus.nostalgex.engine.PlaybackDiagnostics
import com.muellhaus.nostalgex.engine.PlexLocal
import com.muellhaus.nostalgex.plex.PlexServer
import com.muellhaus.nostalgex.plex.SavedServers
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID

/** The sign-in, the servers and the packages, kept across launches. */
class Prefs(private val prefs: SharedPreferences) {
    private companion object {
        const val GAP_STREAK_KEY = "nostalgex_gap_streak"
    }

    constructor(context: Context) : this(context.getSharedPreferences("nostalgex", Context.MODE_PRIVATE))
    private val json = Json { ignoreUnknownKeys = true }

    /** One id per install, sent as X-Plex-Client-Identifier, as the web tuner's getClientId. */
    val clientId: String
        get() = prefs.getString("clientId", null) ?: UUID.randomUUID().toString().also {
            prefs.edit().putString("clientId", it).apply()
        }

    var plexToken: String?
        get() = prefs.getString("plexToken", null)
        set(value) = prefs.edit().putString("plexToken", value).apply()

    /**
     * A Plex server signed in to without plex.tv (I-057): the server lets this network in without a sign-in, so [plexToken] is empty and
     * nothing asks plex.tv for it. Saved with the sign-in, cleared by [signOut] and by any other sign-in.
     */
    var plexNoPlexTv: Boolean
        get() = prefs.getBoolean("plexNoPlexTv", false)
        set(value) = prefs.edit().putBoolean("plexNoPlexTv", value).apply()

    /** Signed in to Plex, by plex.tv or locally. */
    val plexSignedIn: Boolean get() = PlexLocal.isSignedIn(plexToken, plexNoPlexTv, servers.size)

    /** A plex.tv sign-in: the account token with the servers chosen. */
    fun saveAccountSignIn(token: String, chosen: List<PlexServer>) {
        live = chosen.filter { it.plain }.associateBy { it.machineIdentifier }
        prefs.edit().remove(GAP_STREAK_KEY).putString("plexToken", token).putBoolean("plexNoPlexTv", false).putString("servers", json.encodeToString(SavedServers.storable(chosen, emptyList()))).apply()
    }

    /** LOCAL SERVER (NO PLEX.TV): one server, an empty token, the flag. */
    fun saveLocalPlexSignIn(server: PlexServer) {
        live = emptyMap()
        prefs.edit().remove(GAP_STREAK_KEY).putString("plexToken", "").putBoolean("plexNoPlexTv", true).putString("servers", json.encodeToString(listOf(server))).apply()
    }

    /**
     * #338: true from the moment a sign-in is saved until the viewer has made, or never needed, the library choice. The sign-in is saved before
     * CHOOSE YOUR LIBRARIES is shown and that screen lives only in memory, so closing the app on it used to relaunch into a scan of every library.
     * Set when the sign-in reaches the picker step, cleared by CONTINUE, by a sign-in with nothing to choose and by [signOut].
     */
    var libraryPickOwed: Boolean
        get() = prefs.getBoolean("libraryPickOwed", false)
        set(value) = prefs.edit().putBoolean("libraryPickOwed", value).apply()

    /**
     * The servers that are on their plain home address right now, by machine id (#399). Held here and nowhere else, never written: a restart
     * starts with none, and [dropPlainAddresses] empties it when the network changes.
     */
    private var live: Map<String, PlexServer> = emptyMap()

    private fun savedServers(): List<PlexServer> =
        prefs.getString("servers", null)?.let { runCatching { json.decodeFromString<List<PlexServer>>(it) }.getOrNull() } ?: emptyList()

    /**
     * Each server on, with the address that answered at sign-in. A server on its plain home address is read at that address while it is
     * in use and is saved at the address it had before ([SavedServers.storable]).
     */
    var servers: List<PlexServer>
        get() = savedServers().map { live[it.machineIdentifier] ?: it }
        set(value) {
            val before = savedServers()
            live = value.filter { it.plain }.associateBy { it.machineIdentifier }
            prefs.edit().putString("servers", json.encodeToString(SavedServers.storable(value, before))).apply()
        }

    /**
     * Whether [url] is at an address a saved or in-use server has: a plain home address that was dropped is not, so nothing is sent to it
     * any more, while a local server the viewer typed in as http://192.168... is a saved address and stays one.
     */
    fun isServerAddress(url: String): Boolean =
        (live.values + savedServers()).any { it.url.isNotBlank() && url.startsWith(it.url) }

    /** Forgets every plain home address in use: the servers read as they are saved. True when there was one. */
    fun dropPlainAddresses(): Boolean = live.isNotEmpty().also { live = emptyMap() }

    /** The Jellyfin or Emby server signed in to; null on Plex. One backend at a time, as the Apple TV. */
    var mediaBrowser: MediaBrowserServer?
        get() = prefs.getString("mediaBrowser", null)?.let { runCatching { json.decodeFromString<MediaBrowserServer>(it) }.getOrNull() }
        set(value) = prefs.edit().putString("mediaBrowser", value?.let { json.encodeToString(it) }).apply()

    /** "nostalgex" on a first launch, as the web tuner and the Apple TV. */
    var enabledBundles: Set<String>
        get() = prefs.getStringSet("enabledBundles", null) ?: setOf("nostalgex")
        set(value) = prefs.edit().putStringSet("enabledBundles", value).apply()

    /** RETRO MODE, on unless switched off (AppState.retroMode, `nostalgex_retro_mode`). */
    var retroMode: Boolean
        get() = prefs.getBoolean("retroMode", true)
        set(value) = prefs.edit().putBoolean("retroMode", value).apply()

    /** The CC row: subtitles in full screen, off unless switched on (`nostalgex_subtitles_fullscreen`). */
    var subtitlesInFullScreen: Boolean
        get() = prefs.getBoolean("subtitlesInFullScreen", false)
        set(value) = prefs.edit().putBoolean("subtitlesInFullScreen", value).apply()

    /** AUTO SUBTITLES (FOREIGN AUDIO), on unless switched off (`nostalgex_auto_subs_foreign_audio`). */
    var autoSubtitles: Boolean
        get() = prefs.getBoolean("autoSubtitles", true)
        set(value) = prefs.edit().putBoolean("autoSubtitles", value).apply()

    /** SUBTITLE LANGUAGE and AUDIO LANGUAGE, following the TV's language until chosen. */
    var subtitleLanguage: String
        get() = prefs.getString("subtitleLanguage", null) ?: LanguageChoice.SYSTEM
        set(value) = prefs.edit().putString("subtitleLanguage", value).apply()
    var audioLanguage: String
        get() = prefs.getString("audioLanguage", null) ?: LanguageChoice.SYSTEM
        set(value) = prefs.edit().putString("audioLanguage", value).apply()

    /** Set once a full library load has finished on this device: later ones skip the first-setup warning. */
    var initialLoadComplete: Boolean
        get() = prefs.getBoolean("nostalgex_completed_initial_load", false)
        set(value) = prefs.edit().putBoolean("nostalgex_completed_initial_load", value).apply()

    /**
     * INCLUDE LIBRARIES HIDDEN ON JELLYFIN (#224), on this TV only, under the web tuner's key.
     * Sign-out leaves it alone, as the web's does.
     */
    var includeHiddenLibraries: Boolean
        get() = prefs.getBoolean(MediaBrowserLibrary.INCLUDE_HIDDEN_KEY, MediaBrowserLibrary.INCLUDE_HIDDEN_DEFAULT)
        set(value) = prefs.edit().putBoolean(MediaBrowserLibrary.INCLUDE_HIDDEN_KEY, value).apply()

    /** Whether the old single switch was ever written (N-016 upgrade): its value is [includeHiddenLibraries]. */
    val hasLegacyHiddenSwitch: Boolean get() = prefs.contains(MediaBrowserLibrary.INCLUDE_HIDDEN_KEY)

    /** The old single switch is gone once its choice has been carried to the per-library list (or at a sign-in). */
    fun clearLegacyHiddenSwitch() = prefs.edit().remove(MediaBrowserLibrary.INCLUDE_HIDDEN_KEY).apply()

    /** The hidden Jellyfin libraries switched on (LibrarySection ids), under the Apple TV's key. A hidden library reads only this (N-016). */
    var includedHiddenSections: Set<String>
        get() = prefs.getStringSet(LibrarySection.INCLUDED_HIDDEN_KEY, null) ?: emptySet()
        set(value) = prefs.edit().putStringSet(LibrarySection.INCLUDED_HIDDEN_KEY, value).apply()

    /** The libraries switched off (LibrarySection ids), under the Apple TV's key. Absent means every library is on. */
    var deselectedSections: Set<String>
        get() = prefs.getStringSet(LibrarySection.STORAGE_KEY, null) ?: emptySet()
        set(value) = prefs.edit().putStringSet(LibrarySection.STORAGE_KEY, value).apply()

    /**
     * Franchises switched on and off by stable id ("dict:STAR WARS", "tmdb:2806"), under the
     * Apple TV's keys (PreferenceSync). A franchise in neither set takes its default: a stock
     * classic on, a found franchise off (since 1.0.36 no entry in franchises.json is on by default; FranchiseDictionary.isOn).
     */
    var enabledFranchises: Set<String>
        get() = prefs.getStringSet("nostalgex_enabled_franchises", null) ?: emptySet()
        set(value) = prefs.edit().putStringSet("nostalgex_enabled_franchises", value).apply()

    var disabledFranchises: Set<String>
        get() = prefs.getStringSet("nostalgex_disabled_franchises", null) ?: emptySet()
        set(value) = prefs.edit().putStringSet("nostalgex_disabled_franchises", value).apply()

    /**
     * The ids the one-time former-defaults freeze wrote into [enabledFranchises]. A write by the freeze is not the viewer's
     * choice, so it never switches a short stock classic on (under 12 hours); the viewer's own toggle (or ADD ALL) takes the id out of
     * here. The Apple TV's key name.
     */
    var frozenFranchises: Set<String>
        get() = prefs.getStringSet(SyncedPreferences.FRANCHISE_FREEZE_ON_KEY, null) ?: emptySet()
        set(value) = prefs.edit().putStringSet(SyncedPreferences.FRANCHISE_FREEZE_ON_KEY, value).apply()

    /**
     * Static franchise channel numbers, `key=number` strings (FranchiseNumbering.encode), under the Apple TV's key. Synced
     * with the rest of the settings; the key's presence, even holding nothing, says today's numbers were frozen.
     */
    var franchiseNumbers: Map<String, Int>
        get() = FranchiseNumbering.decode(prefs.getStringSet(FranchiseNumbering.STORAGE_KEY, null) ?: emptySet())
        set(value) = prefs.edit().putStringSet(FranchiseNumbering.STORAGE_KEY, FranchiseNumbering.encode(value).toSet()).apply()

    /**
     * An install from before 1.0.36 that has not frozen its franchise numbers yet: a lineup was chosen once, and no
     * numbers were ever stored. Until the first build that knows its franchises freezes them, every franchise keeps the
     * old gate (3+ films), so the 12 hour rule never takes away a channel the viewer already has.
     */
    val franchiseNumbersAwaitFreeze: Boolean get() = prefs.contains("enabledBundles") && !hasFranchiseNumbers

    /** Numbers were stored once, even an empty map: a new install writes one at its first build so it never looks like an old one. */
    val hasFranchiseNumbers: Boolean get() = prefs.contains(FranchiseNumbering.STORAGE_KEY)

    /**
     * 1.0.36 turned STAR TREK and FAST & FURIOUS off by default (and JASON BOURNE left the stock franchises' defaults).
     * Once per install, at launch: an install that has chosen a lineup before records the former defaults as switched
     * on unless the viewer switched them off, so no channel leaves anyone's guide. A new install only sets the flag
     * and starts with them off. Returns the ids it recorded, empty when nothing changed (FranchiseBuilder.freezeFormerDefaults).
     */
    fun migrateFranchiseDefaultsIfNeeded(): Set<String> {
        if (prefs.getBoolean(SyncedPreferences.FRANCHISE_DEFAULTS_FROZEN_KEY, false)) return emptySet()
        // The flag, the ONs and the freeze record go in one edit (one write to the file), so a process that dies part way leaves
        // all of it or none of it: the flag alone would mean the migration never runs again and the three channels are gone.
        val edit = prefs.edit().putBoolean(SyncedPreferences.FRANCHISE_DEFAULTS_FROZEN_KEY, true)
        if (!prefs.contains("enabledBundles")) { edit.apply(); return emptySet() }
        val frozen = FranchiseBuilder.freezeFormerDefaults(enabledFranchises, disabledFranchises)
        if (frozen == enabledFranchises) { edit.apply(); return emptySet() }
        edit.putStringSet("nostalgex_enabled_franchises", frozen)
        edit.putStringSet(SyncedPreferences.FRANCHISE_FREEZE_ON_KEY, frozenFranchises + (frozen - enabledFranchises))
        edit.apply()
        return frozen
    }

    /** Server collections switched on, by collection id; every collection starts off. The Apple TV's key. */
    var enabledCollections: Set<String>
        get() = prefs.getStringSet("nostalgex_enabled_collections", null) ?: emptySet()
        set(value) = prefs.edit().putStringSet("nostalgex_enabled_collections", value).apply()

    /** SHOW NOW PLAYING and MARK WATCHED, off unless switched on, under the Apple TV's keys (PlaybackReportingPreferences). */
    var showNowPlaying: Boolean
        get() = prefs.getBoolean("nostalgex_show_now_playing_v2", false)
        set(value) = prefs.edit().putBoolean("nostalgex_show_now_playing_v2", value).apply()

    var markWatched: Boolean
        get() = prefs.getBoolean("nostalgex_mark_watched_v2", false)
        set(value) = prefs.edit().putBoolean("nostalgex_mark_watched_v2", value).apply()

    /** The seasonal invite's answers, under the Apple TV's keys (Season.neverKey, Season.dismissedKey): set means silenced. */
    fun flag(key: String) = prefs.getBoolean(key, false)
    fun setFlag(key: String) = prefs.edit().putBoolean(key, true).apply()

    /** GUIDE TEXT SIZE: "small", "normal" or "large" under the Apple TV's key; nothing saved or anything else is DEFAULT. */
    var guideTextSize: GuideTextSize
        get() = GuideTextSize.fromStored(prefs.getString(GuideTextSize.STORAGE_KEY, null))
        set(value) = prefs.edit().putString(GuideTextSize.STORAGE_KEY, value.raw).apply()

    /**
     * SYNC WITH MY OTHER ANDROID TVS (Settings > SERVERS & ACCOUNTS, the Apple TV's iCloud row): per TV, off by default, and never
     * itself synced. Off, nothing is mirrored for the backup; on, the 16 settings in SyncedPreferences are (SettingsBackup).
     */
    var settingsBackup: Boolean
        get() = prefs.getBoolean(SettingsBackup.ENABLED_KEY, false)
        set(value) = prefs.edit().putBoolean(SettingsBackup.ENABLED_KEY, value).apply()

    /** The rating banner's counters, under the Apple TV's keys (RatingNudgeStore). */
    var nudgeSessions: Int
        get() = prefs.getInt("nostalgex_rating_nudge_sessions", 0)
        set(value) = prefs.edit().putInt("nostalgex_rating_nudge_sessions", value).apply()
    var nudgeShownVersion: String?
        get() = prefs.getString("nostalgex_rating_nudge_shown_version", null)
        set(value) = prefs.edit().putString("nostalgex_rating_nudge_shown_version", value).apply()
    var nudgeRated: Boolean
        get() = prefs.getBoolean("nostalgex_rating_nudge_rated", false)
        set(value) = prefs.edit().putBoolean("nostalgex_rating_nudge_rated", value).apply()

    /** Once per process: whether this is the first launch ever, recorded as it is asked. */
    fun consumeFirstLaunch(): Boolean {
        val seenBefore = prefs.getBoolean("nostalgex_rating_nudge_has_launched", false)
        prefs.edit().putBoolean("nostalgex_rating_nudge_has_launched", true).apply()
        return !seenBefore
    }

    /**
     * EPISODE ORDER (Settings > CHANNELS), under the Apple TV's and the web tuner's key. The default, CLASSIC RERUNS, is saved
     * as no key, as they do.
     */
    var episodeOrder: EpisodeOrder
        get() = EpisodeOrder.fromWire(prefs.getString(EpisodeOrder.STORAGE_KEY, null))
        set(value) {
            val editor = prefs.edit()
            if (value == EpisodeOrder.CLASSIC_RERUNS) editor.remove(EpisodeOrder.STORAGE_KEY) else editor.putString(EpisodeOrder.STORAGE_KEY, value.wire)
            editor.apply()
        }

    /** WATERSHED (Settings > SCHEDULE), off unless switched on, under the Apple TV's key. */
    var watershed: Boolean
        get() = prefs.getBoolean(ChannelConfig.WATERSHED_STORAGE_KEY, false)
        set(value) = prefs.edit().putBoolean(ChannelConfig.WATERSHED_STORAGE_KEY, value).apply()

    /** STREAM QUALITY's level id, under the Apple TV's key. */
    var streamQuality: String
        get() = prefs.getString(StreamQuality.STORAGE_KEY, null) ?: StreamQuality.AUTO.id
        set(value) = prefs.edit().putString(StreamQuality.STORAGE_KEY, value).apply()

    /**
     * The daily refresh's clock and baseline (#195), as the Apple TV keeps them with its
     * snapshot: when the library last loaded (backdated a day after an abandoned scan), when it
     * was last checked, and the Plex signature it loaded with. Seconds since the epoch.
     */
    var lastLoadSec: Long
        get() = prefs.getLong("nostalgex_last_load_at", 0L)
        set(value) = prefs.edit().putLong("nostalgex_last_load_at", value).apply()

    var lastCheckSec: Long
        get() = prefs.getLong("nostalgex_last_library_check_at", 0L)
        set(value) = prefs.edit().putLong("nostalgex_last_library_check_at", value).apply()

    /** What each failed library or server has failed on, and since when, as GapStreak encodes it (#393). Null: the last read lost nothing. Cleared on sign-out and when the servers change. */
    var gapStreak: String?
        get() = prefs.getString(GAP_STREAK_KEY, null)
        set(value) = prefs.edit().apply { if (value == null) remove(GAP_STREAK_KEY) else putString(GAP_STREAK_KEY, value) }.apply()

    var librarySignature: String?
        get() = prefs.getString("nostalgex_library_signature", null)
        set(value) = prefs.edit().putString("nostalgex_library_signature", value).apply()

    /** The last few playback verdicts, newest first (PlaybackDiagnostics), under the Apple TV's key. */
    var playbackVerdicts: List<String>
        get() = prefs.getString(PlaybackDiagnostics.KEY, null)?.let { runCatching { json.decodeFromString<List<String>>(it) }.getOrNull() } ?: emptyList()
        set(value) = prefs.edit().putString(PlaybackDiagnostics.KEY, json.encodeToString(value)).apply()

    /** GUIDE TIMEOUT (#290), on this TV only, as "off", "5m" or "15m" under the Apple TV's and web's key. */
    var guideTimeout: GuideTimeout
        get() = GuideTimeout.parse(prefs.getString(GuideTimeout.STORAGE_KEY, null))
        set(value) = prefs.edit().putString(GuideTimeout.STORAGE_KEY, value.stored).apply()

    /** OPEN ON LAST CHANNEL's switch and the channel last tuned (LaunchChannelMemory), on this TV only. */
    var openOnLastChannel: Boolean
        get() = LaunchChannelMemory.isOn(
            if (prefs.contains(LaunchChannelMemory.ENABLED_KEY)) prefs.getBoolean(LaunchChannelMemory.ENABLED_KEY, false) else null,
        )
        set(value) = prefs.edit().putBoolean(LaunchChannelMemory.ENABLED_KEY, value).apply()

    /** OPEN ON WEATHER's switch (N-100): off unless the viewer turned it on, on this TV only. */
    var openOnWeather: Boolean
        get() = OpenOnWeather.isOn(
            if (prefs.contains(OpenOnWeather.ENABLED_KEY)) prefs.getBoolean(OpenOnWeather.ENABLED_KEY, false) else null,
        )
        set(value) = prefs.edit().putBoolean(OpenOnWeather.ENABLED_KEY, value).apply()

    var lastWatchedChannel: LaunchChannelMemory.Saved?
        get() = prefs.getString(LaunchChannelMemory.SAVED_KEY, null)?.let { runCatching { json.decodeFromString<LaunchChannelMemory.Saved>(it) }.getOrNull() }
        set(value) = prefs.edit().apply {
            if (value == null) remove(LaunchChannelMemory.SAVED_KEY) else putString(LaunchChannelMemory.SAVED_KEY, json.encodeToString(value))
        }.apply()

    // The saved channel belongs to the lineup just left; the switch stays (the Apple TV's disconnect).
    fun signOut() = prefs.edit().remove("plexToken").remove("plexNoPlexTv").remove("libraryPickOwed").remove("servers").remove("mediaBrowser").remove(LaunchChannelMemory.SAVED_KEY)
        .remove("nostalgex_last_load_at").remove("nostalgex_last_library_check_at").remove("nostalgex_library_signature").remove(GAP_STREAK_KEY).apply()
}

/**
 * Manifests as one small file each under filesDir/manifests, read through a memory cache: a
 * guide rebuild reads every channel's two days, and SharedPreferences would rewrite one big
 * file on each new day.
 */
class FileManifestStore(context: Context) : ManifestStore {
    private val dir = File(context.filesDir, "manifests").apply { mkdirs() }
    private val cache = HashMap<String, String?>()

    private fun file(key: String) = File(dir, key.replace(Regex("[^A-Za-z0-9_.-]"), "_"))

    @Synchronized
    override fun get(key: String): String? = cache.getOrPut(key) { file(key).takeIf { it.exists() }?.readText() }

    @Synchronized
    override fun set(key: String, value: String) {
        cache[key] = value
        file(key).writeText(value)
    }

    @Synchronized
    override fun remove(key: String) {
        cache.remove(key)
        file(key).delete()
    }

    @Synchronized
    override fun keys(): Set<String> = dir.list()?.toSet() ?: emptySet()
}
