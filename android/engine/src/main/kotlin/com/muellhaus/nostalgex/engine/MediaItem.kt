package com.muellhaus.nostalgex.engine

import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient

/**
 * One programme as the loaders build it: the web tuner's item shape (plex-tuner.html
 * scanOnePlexServer), which is PlexMediaItem's on the Apple TV. `duration` is whole minutes,
 * truncated (DailyManifest.minutesFromPlexMs), and `title` is the show's name for an episode.
 */
@Serializable
data class MediaItem(
    val ratingKey: String,
    val title: String = "",
    val type: String = "movie",
    val duration: Int = 0,
    val addedAt: Long = 0,
    val episodeTitle: String? = null,
    /** "S01E04", as PlexMediaItem.seTag. */
    val seTag: String? = null,
    val artist: String? = null,
    val summary: String = "",
    val year: Int? = null,
    val originallyAvailableAt: String? = null,
    val contentRating: String? = null,
    val genres: List<String> = emptyList(),
    /**
     * The server's own countries for the title, as it names them in server order (Plex `Country` tags, Jellyfin and Emby
     * `ProductionLocations`); the `countries` rule reads them as codes when it runs (CountryRule). Empty when the server lists none,
     * and for a copy saved before they were kept. An episode carries its show's.
     */
    val countries: List<String> = emptyList(),
    val rating: Double = 0.0,
    val userRating: Double = 0.0,
    val viewCount: Int = 0,
    val studio: String? = null,
    val librarySource: String = "movie",
    val tmdbID: Long? = null,
    val doviProfile: Int? = null,
    val enrichment: Enrichment? = null,
    // Playback, Plex only for now.
    val partKey: String? = null,
    val container: String? = null,
    val videoCodec: String? = null,
    val audioCodec: String? = null,
    /** The file's bitrate in kbps (Plex `Media.bitrate`), for the remote direct-play ceiling. */
    val bitrate: Int? = null,
    val serverUrl: String? = null,
    /**
     * The server's token, for playback. Never saved: `library.json` and the kept scan sections
     * would otherwise hold it once per item. Filled back in from the signed-in server with the
     * item's address when a saved copy is read (ServerTokens.fill).
     */
    @Transient
    val serverToken: String? = null,
    /** Plex artwork path (`thumb`), for the Now Playing poster. */
    val thumb: String? = null,
    /**
     * An episode's show: Plex `grandparentRatingKey`, Jellyfin and Emby `SeriesId`, as the
     * web tuner's `showKey` and PlexMediaItem.showKey. A server collection that lists a
     * show resolves to every episode carrying its key (Collections.resolveMembers).
     */
    val showKey: String? = null,
    /** Which server the item came from, the web tuner's `serverID`. A ratingKey is unique on one server only. */
    val serverID: String? = null,
    /** Jellyfin and Emby: the source's audio tracks (plex-tuner.html audioStreams), for the transcode's track. */
    val audioStreams: List<AudioStream> = emptyList(),
    /** The picture's size, for the startup watchdog's 4K deadline (PlexMediaItem.videoWidth/videoHeight). */
    val videoWidth: Int? = null,
    val videoHeight: Int? = null,
    /**
     * The file's real runtime in seconds (Plex `duration` in ms, Jellyfin and Emby `RunTimeTicks`), kept next to
     * the floored minutes in [duration] so the schedule can give a programme its real length ([slotSeconds], #315).
     * Null for a copy saved before one was kept.
     */
    val exactDurationSeconds: Double? = null,
    /**
     * Plex artwork paths for the poster, in the order to try them (#312, the Apple TV's PlexPosterChain): for an episode its
     * season's poster, then the series', then the episode's own frame; for a film its poster. Empty when none, and for a
     * copy saved before the chain was kept (the poster then falls back to [thumb]).
     */
    val posterThumbs: List<String> = emptyList(),
) {
    /**
     * The title across servers: "<serverID>:<ratingKey>", the ratingKey alone when the item has no server id (or an empty one).
     * A ratingKey is unique on one server only, so two servers can number two different titles the same; everything that says
     * which title it means (the guide, collections, the watch state, the schedule's entries) uses this, the web engine's `itemID`
     * and the Apple TV's `compositeID`. The server's own calls (playback, watch reports, open-in links) still use [ratingKey].
     * Not saved: it is made from the two fields that are.
     */
    val id: String get() = serverID?.takeIf { it.isNotEmpty() }?.let { "$it:$ratingKey" } ?: ratingKey

    /** The server this item is from, by [ServerIds.key]: its id, or the address it was read from when it has none. */
    val serverKey: String get() = ServerIds.key(serverID, serverUrl.orEmpty())

    /**
     * How long the schedule gives this programme, in seconds: the file's real runtime rounded up to a whole
     * second, so the slot and the file end together and nothing is cut at a boundary (#315). The servers floor a
     * runtime to whole minutes, which left a file 0 to 59 s past its slot. An item with no real runtime, or a
     * runtime that disagrees with [duration] by 61 s or more (a bad value), gets `duration` minutes, as every
     * build up to release 6 did. The Apple TV's `PlexMediaItem.slotSeconds`.
     */
    val slotSeconds: Int
        get() {
            val exact = exactDurationSeconds
            if (exact != null && exact.isFinite() && exact >= 1 && kotlin.math.abs(exact - duration * 60.0) < 61) {
                return kotlin.math.ceil(exact).toInt()
            }
            return duration * 60
        }
}

/**
 * TMDB and OMDb values, as MediaEnrichment on the Apple TV and the web tuner's record
 * (scripts/nostalgex-enrichment.js). Null on an item when TMDB has no record.
 */
@Serializable
data class Enrichment(
    val keywords: List<String> = emptyList(),
    val productionCompanies: List<String> = emptyList(),
    val networks: List<String> = emptyList(),
    val tmdbGenres: List<String> = emptyList(),
    /**
     * TMDB's origin countries as upper-case codes in TMDB's order (the shared table's `origin_countries`); a film with no origin has its
     * production countries. Empty when TMDB has none; null when the record has not been asked for them (a row from before the column).
     */
    val originCountries: List<String>? = null,
    val imdbRating: Double? = null,
    val imdbVotes: Double? = null,
    /** Rotten Tomatoes, the web record's `rottenTomatoesScore`. */
    val rtScore: Double? = null,
    val metacriticScore: Double? = null,
    val awards: String? = null,
    // What the caches and the write-backs carry beyond what the filter reads.
    val tmdbID: String? = null,
    val imdbID: String? = null,
    /** "movie" or "tv". */
    val mediaType: String? = null,
    val franchiseID: Double? = null,
    val franchiseName: String? = null,
    val fetchedAt: String? = null,
)

/** One audio track of a Jellyfin or Emby source, as plex-tuner.html keeps it, plus IsDefault for the fallback. */
@Serializable
data class AudioStream(
    val index: Int,
    /** Lower-cased, "" when untagged. */
    val lang: String = "",
    val codec: String = "",
    val channels: Int = 0,
    val title: String = "",
    val isDefault: Boolean = false,
    /** The track's own Title as the server has it, for the commentary rule (#286): DisplayTitle can leave it out. */
    val rawTitle: String = "",
)
