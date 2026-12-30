package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.DailyManifest
import com.muellhaus.nostalgex.engine.DailyRefresh
import com.muellhaus.nostalgex.engine.LibraryPicker
import com.muellhaus.nostalgex.engine.ServerIds
import com.muellhaus.nostalgex.engine.SectionTally
import com.muellhaus.nostalgex.engine.LibrarySection
import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.ScanGaps
import com.muellhaus.nostalgex.engine.ScanProgress
import com.muellhaus.nostalgex.engine.MusicTitle
import com.muellhaus.nostalgex.plex.PlexClient.Companion.long
import com.muellhaus.nostalgex.plex.PlexClient.Companion.str
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import android.util.Log

/**
 * Reads a Plex server into programmes, in library order: a port of plex-tuner.html
 * scanOnePlexServer and fetchPlexSectionPaged. The order is the server's, never shuffled, since
 * the schedule's running order depends on it.
 *
 * Every answer comes through PlexClient.getJson, which repairs bytes that aren't UTF-8
 * (PlexUtf8Repair, #196). Music videos are split into artist and title by MusicTitle.
 */
class PlexLibrary(private val client: PlexClient, private val retryPauseMs: Long = RETRY_PAUSE_MS) {
    /** Movies and episodes dropped for having no runtime, across this instance's scans (skippedNoRuntimeCount). */
    val skippedNoRuntime = java.util.concurrent.atomic.AtomicInteger()

    fun interface Progress {
        fun update(progress: ScanProgress)
    }

    /** Every library the server lists, whatever its type. */
    private suspend fun allDirectories(server: PlexServer): List<JsonObject> {
        // An answer with no MediaContainer is a failed read, not a server with no libraries (which has a container and no Directory).
        val container = client.get(server, "/library/sections")["MediaContainer"]?.jsonObject ?: throw IllegalStateException("no MediaContainer in the library list")
        return container.array("Directory")
    }

    /**
     * The libraries Nostalgex lists and reads: movie and show only (N-016 rule 1). A Music or Photo library is never listed and never asked for
     * items: every row of one was dropped for having no runtime. A music video library is type movie in Plex, so it stays, found by its name.
     */
    private suspend fun directories(server: PlexServer) = allDirectories(server).filter { LibraryPicker.isPlexVideoType(it.str("type")) }

    /**
     * Each section's change stamps, for the refresh's signature (LibraryChangeSignature, #195):
     * one small request, where a scan reads every item.
     */
    suspend fun stamps(server: PlexServer): List<DailyRefresh.SectionStamp> = directories(server).map {
        DailyRefresh.SectionStamp(it.str("key") ?: "", it.long("updatedAt"), it.long("contentChangedAt"))
    }

    /** Every library on the server, for the library-selection screen and Settings (loadSections). */
    suspend fun sections(server: PlexServer): List<LibrarySection> = LibraryPicker.plexListed(server.machineIdentifier, server.name, allDirectories(server))

    /** Every library but those in `excluded` (section keys), which are skipped before any request for their items. */
    suspend fun scan(
        server: PlexServer,
        progress: Progress,
        baseCount: Int = 0,
        excluded: Set<String> = emptySet(),
        /** Each library once it is read whole, so a scan abandoned later still has these (LibraryScanInterrupted). */
        onSection: (List<MediaItem>) -> Unit = {},
        /** Sections kept from a scan that didn't finish, and each one read in full (#288). */
        keep: com.muellhaus.nostalgex.engine.SectionKeep = com.muellhaus.nostalgex.engine.SectionKeep.NONE,
        /** What could not be read: a show whose episodes failed twice, a library that failed or came back short (I-151). Named by the server's key. */
        gaps: ScanGaps = ScanGaps(),
    ): List<MediaItem> {
        val sections = directories(server).filter { (it.str("key") ?: "") !in excluded }
        val out = ArrayList<MediaItem>()
        val tally = SectionTally()
        val serverKey = ServerIds.key(ServerIds.idOf(server.machineIdentifier), server.url)
        for ((index, section) in sections.withIndex()) {
            val sectionStart = out.size
            val title = section.str("title") ?: ""
            val type = section.str("type") ?: ""
            val key = section.str("key") ?: ""
            val stamp = com.muellhaus.nostalgex.engine.ScanResume.plexStamp(section.long("updatedAt"), section.long("contentChangedAt"))
            // Read in full by a scan that didn't finish, unchanged on the server since: not read again (#288).
            keep.kept(key, stamp)?.let { kept ->
                out += kept
                onSection(kept)
                tally.read()
                progress.update(ScanProgress(index, sections.size, title, type, baseCount + out.size))
                continue
            }
            try {
                val onPage = { loaded: Int, total: Int? ->
                    progress.update(ScanProgress(index, sections.size, title, type, baseCount + out.size + if (type == "show") 0 else loaded,
                        sectionTotal = total.takeIf { type != "show" }, sectionDone = loaded.takeIf { type != "show" }))
                }
                val isMusicVideoSection = MUSIC_VIDEO_SECTION.containsMatchIn(title.trim())
                // This library's own gaps: when it has any it is not "read in full", so it is not kept for a resumed scan (Apple TV's incompleteReads).
                var whole = true
                // The server said there were more and sent none (a short library): the part that came is read. With items it is a gap
                // only if it differs from the last short read of the library (a server that always counts higher than it returns is the
                // same short every time, and that is the whole library), and never a missing one; with none it is a failed library.
                val source = if (isMusicVideoSection) "musicVideo" else if (type == "show") "tv" else if (type == "movie") "movie" else type
                var shortLoaded = -1
                var shortTotal = 0
                val onShort = { loaded: Int, total: Int -> shortLoaded = loaded; shortTotal = total }
                if (type == "show") {
                    // The shows keep only what their episodes take from them (slimShow): a section of them is held whole while their episodes are read.
                    val items = fetchSectionPaged(server, section.str("key")!!, onPage, onShort) { slimShow(it) }
                    var shows = 0
                    // A show whose episodes failed, and where in `out` they go: the library's order is kept when they come on the second try.
                    val failed = ArrayList<FailedShow>()
                    for (batch in items.chunked(5)) {
                        val results = coroutineScope { batch.map { show -> async { showEpisodes(server, show, isMusicVideoSection) } }.awaitAll() }
                        for ((i, episodes) in results.withIndex()) {
                            if (episodes == null) failed += FailedShow(batch[i], out.size) else out.addAll(episodes)
                        }
                        shows += batch.size
                        progress.update(ScanProgress(index, sections.size, title, type, baseCount + out.size, shows, items.size))
                    }
                    if (failed.isNotEmpty()) {
                        val still = retryFailedShows(server, failed, isMusicVideoSection, out) {
                            progress.update(ScanProgress(index, sections.size, title, type, baseCount + out.size, shows, items.size))
                        }
                        Log.w(TAG, "SHOWS ${failed.size} of ${items.size} in $title failed the first time; ${failed.size - still.size} read on the second, ${still.size} missing")
                        still.forEach { gaps.show(serverKey, it.show.str("ratingKey") ?: "", it.show.str("title") ?: "") }
                        if (still.isNotEmpty()) whole = false
                    }
                } else {
                    // Each page becomes programmes as it arrives: the section's raw answers are never all held at once (the vitals OutOfMemoryErrors of release 18).
                    out.addAll(fetchSectionPaged(server, section.str("key")!!, onPage, onShort) { movieItem(server, it, type, isMusicVideoSection) })
                }
                if (shortLoaded >= 0) {
                    if (shortLoaded == 0) {
                        whole = false
                        gaps.section(serverKey, key, title, source)
                        Log.w(TAG, "SECTION $title came back with none of the $shortTotal the server gave")
                    } else if (gaps.isNewShort('L', serverKey, key, shortLoaded, shortTotal)) {
                        whole = false
                        gaps.section(serverKey, key, title, source, partial = true)
                        Log.w(TAG, "SECTION $title came back short: $shortLoaded of the $shortTotal the server gave")
                    } else {
                        Log.i(TAG, "SECTION $title came back short as it did the last time ($shortLoaded of $shortTotal): read as whole")
                    }
                }
                onSection(out.subList(sectionStart, out.size).toList())
                tally.read()
                if (whole) keep.done(key, stamp, out.subList(sectionStart, out.size).toList())
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Failed to fetch section $title", e)
                tally.failed(e)
                gaps.section(serverKey, key, title, if (MUSIC_VIDEO_SECTION.containsMatchIn(title.trim())) "musicVideo" else if (type == "show") "tv" else if (type == "movie") "movie" else type)
            }
        }
        // Every section failing is a failed scan, not an empty library (#198).
        tally.check()
        return out
    }

    /**
     * A section read page by page; `keep` turns each raw item into what the scan holds of it, or drops it (null). The raw items of a page
     * are garbage once it is converted: the whole section's answers (a movie's tree is about 12 KB, against about 3 KB of programme) were
     * held together before, and a library of tens of thousands ran a TV out of heap (release 18's OutOfMemoryErrors in getJson, seTag).
     */
    private suspend fun <T : Any> fetchSectionPaged(server: PlexServer, key: String, onPage: (Int, Int?) -> Unit, onShort: (loaded: Int, total: Int) -> Unit, keep: (JsonObject) -> T?): List<T> {
        val all = ArrayList<T>()
        var loaded = 0
        var start = 0
        while (true) {
            // includeGuids=1 puts tmdb:// ids on each item, for the membership manifest.
            // No MediaContainer is a failed read, not an empty library (which has a container with no Metadata).
            val container = client.get(server, "/library/sections/$key/all?includeGuids=1&X-Plex-Container-Start=$start&X-Plex-Container-Size=$PAGE_SIZE")["MediaContainer"]?.jsonObject
                ?: throw IllegalStateException("no MediaContainer in the answer for section $key")
            // Empty only when the server says so: a size of 0, or a total (the Apple TV's rule). An answer with no Metadata and neither is not a
            // library with nothing in it, it is an answer that is not one (a proxy's page, a half answer): a failed read, which keeps the saved guide.
            if (container["Metadata"] == null && container.long("size") == null && container.long("totalSize") == null)
                throw IllegalStateException("the answer for section $key has no Metadata and neither size nor totalSize")
            val page = container.array("Metadata")
            page.mapNotNullTo(all, keep)
            loaded += page.size
            val total = container.long("totalSize")?.toInt()
            onPage(loaded, total)
            if (page.isEmpty()) {
                // The server gave a total and sent none before it: a short section (the Apple TV's incompleteReads).
                if (total != null && loaded < total) onShort(loaded, total)
                break
            }
            if (total != null && loaded >= total) break
            if (total == null && page.size < PAGE_SIZE) break
            start += PAGE_SIZE
        }
        return all
    }

    /** A show's own answer less what showEpisodes never reads (cast, crew, media): the same keys it reads, the same values. */
    internal fun slimShow(show: JsonObject): JsonObject = JsonObject(show.filterKeys { it in SHOW_KEYS })

    /** A show whose episodes could not be read, and where in the scan's list they belong. */
    private class FailedShow(val show: JsonObject, val at: Int)

    /**
     * The shows that failed the first time, asked for once more at the end of their library (#393), two at a time: a thin connection that
     * timed out a fan-out of five often answers a pair. A pause first, and the pass stops after [RETRY_GIVE_UP] failures in a row (the
     * server is still not answering, and each one costs a timeout). Each show's episodes go back where its place in the library was,
     * since the schedule's running order is the library's. Returns the shows still missing.
     */
    private suspend fun retryFailedShows(server: PlexServer, failed: List<FailedShow>, isMusicVideoSection: Boolean, out: ArrayList<MediaItem>, tried: () -> Unit): List<FailedShow> {
        if (retryPauseMs > 0) delay(retryPauseMs)
        val found = arrayOfNulls<List<MediaItem>>(failed.size)
        var inARow = 0
        var next = 0
        while (next < failed.size && inARow < RETRY_GIVE_UP) {
            val upTo = minOf(next + RETRY_BATCH, failed.size)
            val results = coroutineScope { (next until upTo).map { i -> async { showEpisodes(server, failed[i].show, isMusicVideoSection) } }.awaitAll() }
            for ((offset, episodes) in results.withIndex()) {
                if (episodes == null) inARow++ else { found[next + offset] = episodes; inARow = 0 }
            }
            next = upTo
            tried()
        }
        // From the last place back, so the places before it have not moved.
        for (i in failed.indices.reversed()) found[i]?.let { out.addAll(failed[i].at, it) }
        return failed.filterIndexed { i, _ -> found[i] == null }
    }

    /** A show's episodes, or null when they could not be read (a failed show is not an empty one). */
    private suspend fun showEpisodes(server: PlexServer, show: JsonObject, isMusicVideoSection: Boolean): List<MediaItem>? {
        val showGenres = show.array("Genre").mapNotNull { it.str("tag") }
        val showCountries = show.array("Country").mapNotNull { it.str("tag") }
        // Episodes take the show's TMDB id, as PlexMediaItem does on tvOS.
        val showTmdb = tmdbId(show, false)
        return try {
            // No MediaContainer is a failed show, not one with no episodes.
            val container = client.get(server, "/library/metadata/${show.str("ratingKey")}/allLeaves")["MediaContainer"]?.jsonObject
                ?: throw IllegalStateException("no MediaContainer in the answer for the episodes of ${show.str("ratingKey")}")
            // Empty only when the server says so (a size of 0, or a total): a container with neither is not an answer, so a failed read.
            if (container["Metadata"] == null && container.long("size") == null && container.long("totalSize") == null)
                throw IllegalStateException("the answer for the episodes of ${show.str("ratingKey")} has no Metadata and neither size nor totalSize")
            val episodes = container.array("Metadata")
            episodes.mapNotNull { ep ->
                val minutes = DailyManifest.minutesFromPlexMs(ep.long("duration"))
                if (minutes <= 0) { skippedNoRuntime.incrementAndGet(); return@mapNotNull null }
                val media = pickBestVersion(ep.array("Media"))
                MediaItem(
                    ratingKey = ep.str("ratingKey")!!,
                    title = show.str("title") ?: "Unknown",
                    type = "episode",
                    duration = minutes,
                    // The real runtime next to the floored minutes: the schedule's slot (#315).
                    exactDurationSeconds = DailyManifest.secondsFromPlexMs(ep.long("duration")),
                    addedAt = ep.long("addedAt") ?: 0,
                    episodeTitle = ep.str("title") ?: "",
                    seTag = seTag(ep),
                    // The show, for a server collection of shows (plex-tuner.html showKey).
                    showKey = show.str("ratingKey"),
                    summary = ep.str("summary")?.ifEmpty { null } ?: show.str("summary") ?: "",
                    year = show.long("year")?.toInt(),
                    originallyAvailableAt = ep.str("originallyAvailableAt") ?: show.str("originallyAvailableAt"),
                    contentRating = show.str("contentRating")?.ifEmpty { null } ?: ep.str("contentRating") ?: "",
                    genres = showGenres,
                    countries = showCountries,
                    rating = show.num("rating"),
                    userRating = show.num("userRating"),
                    viewCount = ep.long("viewCount")?.toInt() ?: 0,
                    studio = show.str("studio") ?: "",
                    librarySource = if (isMusicVideoSection) "musicVideo" else "tv",
                    tmdbID = showTmdb ?: tmdbId(ep, true),
                    partKey = media?.array("Part")?.firstOrNull()?.str("key"),
                    container = media?.str("container"),
                    videoCodec = media?.str("videoCodec")?.lowercase(),
                    audioCodec = media?.str("audioCodec")?.lowercase(),
                    bitrate = media?.long("bitrate")?.toInt()?.takeIf { it > 0 },
                    videoWidth = media?.long("width")?.toInt()?.takeIf { it > 0 },
                    videoHeight = media?.long("height")?.toInt()?.takeIf { it > 0 },
                    serverUrl = server.url,
                    serverToken = server.token,
                    serverID = ServerIds.idOf(server.machineIdentifier),
                    thumb = ep.str("thumb") ?: show.str("thumb"),
                    // The season's poster, then the series', then the episode's own frame (#312).
                    posterThumbs = listOfNotNull(ep.str("parentThumb"), ep.str("grandparentThumb") ?: show.str("thumb"), ep.str("thumb"))
                        .filter { it.isNotEmpty() }.distinct(),
                )
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            // A stopped scan, not a missing show: the section mustn't be counted as read whole.
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Failed to fetch episodes for ${show.str("title")}", e)
            null
        }
    }

    private fun movieItem(server: PlexServer, item: JsonObject, sectionType: String, isMusicVideoSection: Boolean): MediaItem? {
        val genres = item.array("Genre").mapNotNull { it.str("tag") }.toMutableList()
        val countries = item.array("Country").mapNotNull { it.str("tag") }
        if (isMusicVideoSection && genres.none { MUSIC.containsMatchIn(it) }) genres.add("Music Video")
        val minutes = DailyManifest.minutesFromPlexMs(item.long("duration"))
        if (minutes <= 0) { skippedNoRuntime.incrementAndGet(); return null }
        // A dedicated music-video library, or a short item tagged Music (10-minute cap keeps out musicals).
        val isMusicVideo = isMusicVideoSection || (minutes <= 10 && genres.any { MUSIC.containsMatchIn(it) })
        val media = pickBestVersion(item.array("Media"))
        // "Artist - Song" for a music video, as the web tuner's parseMusicVideoFromPlex.
        val (title, artist) = (item.str("title") ?: "Unknown").let {
            if (isMusicVideo) MusicTitle.musicVideo(it, item.str("parentTitle"), item.str("grandparentTitle")) else it to null
        }
        return MediaItem(
            ratingKey = item.str("ratingKey")!!,
            title = title,
            artist = artist,
            type = if (sectionType == "show") "episode" else sectionType,
            duration = minutes,
            exactDurationSeconds = DailyManifest.secondsFromPlexMs(item.long("duration")),
            addedAt = item.long("addedAt") ?: 0,
            summary = item.str("summary") ?: "",
            year = item.long("year")?.toInt(),
            originallyAvailableAt = item.str("originallyAvailableAt"),
            contentRating = item.str("contentRating") ?: "",
            genres = genres,
            countries = countries,
            rating = item.num("rating"),
            userRating = item.num("userRating"),
            viewCount = item.long("viewCount")?.toInt() ?: 0,
            studio = item.str("studio") ?: "",
            librarySource = if (isMusicVideo) "musicVideo" else if (sectionType == "movie") "movie" else sectionType,
            tmdbID = tmdbId(item, false),
            partKey = media?.array("Part")?.firstOrNull()?.str("key"),
            container = media?.str("container"),
            videoWidth = media?.long("width")?.toInt()?.takeIf { it > 0 },
            videoHeight = media?.long("height")?.toInt()?.takeIf { it > 0 },
            videoCodec = media?.str("videoCodec")?.lowercase(),
            audioCodec = media?.str("audioCodec")?.lowercase(),
            bitrate = media?.long("bitrate")?.toInt()?.takeIf { it > 0 },
            serverUrl = server.url,
            serverToken = server.token,
            serverID = ServerIds.idOf(server.machineIdentifier),
            thumb = item.str("thumb"),
            posterThumbs = listOfNotNull(item.str("thumb")).filter { it.isNotEmpty() },
        )
    }

    companion object {
        private const val TAG = "Nostalgex"
        private const val PAGE_SIZE = 300
        /** The pause before the failed shows are asked for again, the retry's batch, and how many failures in a row end it. */
        internal const val RETRY_PAUSE_MS = 2_000L
        private const val RETRY_BATCH = 2
        private const val RETRY_GIVE_UP = 4
        /** Every key showEpisodes reads of a show (and tmdbId: guid and the Guid array). */
        internal val SHOW_KEYS = setOf("ratingKey", "title", "summary", "year", "originallyAvailableAt", "contentRating", "rating", "userRating", "studio", "thumb",
            "Genre", "Country", "Guid", "guid")
        private val MUSIC_VIDEO_SECTION = Regex("music.?video|^music$|^mvs?$", RegexOption.IGNORE_CASE)
        private val MUSIC = Regex("music", RegexOption.IGNORE_CASE)
        private val TMDB = Regex("tmdb://(\\d+)")

        private fun JsonObject.array(key: String): List<JsonObject> =
            (this[key] as? JsonArray)?.mapNotNull { it as? JsonObject } ?: emptyList()

        private fun JsonObject.num(key: String): Double = (this[key] as? JsonPrimitive)?.doubleOrNull ?: 0.0

        /** "S01E04" from the season and episode numbers, as the web tuner's `sNum + eNum`. */
        private fun seTag(ep: JsonObject): String? {
            val s = ep.long("parentIndex")?.takeIf { it > 0 }?.let { "S%02d".format(it) } ?: ""
            val e = ep.long("index")?.takeIf { it > 0 }?.let { "E%02d".format(it) } ?: ""
            return (s + e).ifEmpty { null }
        }

        /** `tmdb://456` in the Guid array or an agent guid, as parseTmdbIdFromPlex. */
        fun tmdbId(raw: JsonObject, isEpisode: Boolean): Long? {
            val candidates = ArrayList<String>()
            raw.array("Guid").mapNotNullTo(candidates) { it.str("id") }
            raw.str("guid")?.let(candidates::add)
            if (isEpisode) {
                raw.str("grandparentGuid")?.let(candidates::add)
                raw.str("parentGuid")?.let(candidates::add)
            }
            return candidates.firstNotNullOfOrNull { TMDB.find(it)?.groupValues?.get(1)?.toLongOrNull() }
        }

        /** The highest bitrate version, then the tallest; the first when none has a bitrate. */
        fun pickBestVersion(versions: List<JsonObject>): JsonObject? {
            if (versions.isEmpty()) return null
            if (versions.none { it.long("bitrate") != null }) return versions[0]
            return versions.reduce { best, v ->
                val bb = best.long("bitrate") ?: -1
                val bv = v.long("bitrate") ?: -1
                if (bv != bb) (if (bv > bb) v else best)
                else if (resolutionHeight(v.str("videoResolution")) > resolutionHeight(best.str("videoResolution"))) v else best
            }
        }

        private fun resolutionHeight(res: String?): Int {
            if (res.isNullOrEmpty()) return 0
            val s = res.lowercase()
            s.substringAfterLast('x').takeWhile { it.isDigit() }.toIntOrNull()?.let { return it }
            return when {
                "4k" in s -> 2160
                "1080" in s -> 1080
                "720" in s -> 720
                else -> 0
            }
        }
    }
}
