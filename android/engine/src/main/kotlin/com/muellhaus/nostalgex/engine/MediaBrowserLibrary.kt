package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import java.net.URLEncoder

/**
 * A Jellyfin or Emby library read into programmes, in library order: plex-tuner.html's
 * fetchJellyfinLibraryFromServer (JellyfinAPIService and EmbyAPIService on the Apple TV), held
 * to its answers by MediaBrowserScanTest over roku/tests/fixtures/mediabrowser-server.json.
 * Both servers speak the MediaBrowser API; where they differ, `backend` says which.
 */
class MediaBrowserLibrary(
    private val fetch: Fetch,
    private val userId: String,
    /** "jellyfin" or "emby". */
    var backend: String,
    /** The wait before a failed show is asked again (a server that just timed out is often back a moment later). Tests pass 0. */
    private val retryPauseMs: Long = RETRY_PAUSE_MS,
) {
    /** One GET relative to the server, answered with its status and JSON (null on an error status). */
    fun interface Fetch {
        fun get(path: String): Pair<Int, JsonElement?>
    }

    fun interface Progress {
        fun update(progress: ScanProgress)
    }

    /** Set when a server saved as Jellyfin answered as Emby (adoptMediaBrowserKind). */
    var adoptedEmby = false
        private set

    /**
     * The user's libraries (views). An Emby server still saved as Jellyfin answers /UserViews
     * with a 404. `includeHidden` asks Jellyfin for the libraries the user hides from the home
     * screen too; Emby's list has no such switch.
     */
    // An answer that is not a success, or a success with no list in it, is a failed read and throws: it is never "this server has no
    // libraries", which would give an empty guide and write over the saved one (the web tuner read a JSON 500 that way).
    private fun views(includeHidden: Boolean = false): List<JsonObject> {
        var (status, views) = fetch.get(userViewsPath(backend, userId, includeHidden))
        if (status == 404 && backend == "jellyfin") {
            val emby = fetch.get(userViewsPath("emby", userId))
            if (emby.first in 200..299) {
                backend = "emby"
                adoptedEmby = true
                status = emby.first
                views = emby.second
            }
        }
        if (status !in 200..299) throw IllegalStateException("HTTP $status for the library list")
        val items = (views as? JsonObject)?.get("Items") as? JsonArray ?: throw IllegalStateException("the library list has no Items")
        return items.mapNotNull { it as? JsonObject }
    }

    /** One ask of the user's libraries, or null when it failed or answered something that is not a list (N-016: the second ask may fail). */
    private fun viewsOrNull(includeHidden: Boolean): List<JsonObject>? = try {
        val (status, body) = fetch.get(userViewsPath(backend, userId, includeHidden))
        (body as? JsonObject)?.takeIf { status in 200..299 }?.get("Items")?.let { it as? JsonArray }?.mapNotNull { it as? JsonObject }
    } catch (e: ScanCancelled) {
        throw e
    } catch (e: Exception) {
        null
    }

    /** The libraries listed, and whether the includeHidden list was answered (so hidden ones are known). */
    class Listing(val sections: List<LibrarySection>, val hiddenKnown: Boolean)

    /**
     * Every library, for the library-selection screen and Settings (N-016, LibraryPicker): the plain list, and on Jellyfin, when asked
     * (`askHidden`), the includeHidden list beside it. A library only the second has is hidden: listed on its own row, marked, and off until
     * the viewer switches it on. If the second ask fails the plain list stands and nothing is hidden; if the plain ask fails the second
     * stands, with nothing marked. A view that holds no videos (Playlists, Music, Collections...) is not listed (#206).
     */
    fun listing(serverId: String, serverName: String, askHidden: Boolean): Listing {
        // A plain list that failed is no list here (the second ask may stand in for it); a scan never takes it for an empty one.
        val plain = try { views() } catch (e: ScanCancelled) { throw e } catch (e: Exception) { emptyList() }
        val all = if (askHidden && backend == "jellyfin") viewsOrNull(true) else null
        return if (plain.isEmpty() && all != null && all.isNotEmpty()) {
            // The plain list gave nothing but the second answered: nothing is known about which are hidden.
            Listing(LibraryPicker.mediaBrowserListed(serverId, serverName, all, null), hiddenKnown = false)
        } else Listing(LibraryPicker.mediaBrowserListed(serverId, serverName, plain, all), hiddenKnown = all != null)
    }

    /** The libraries, as [listing] (hidden ones marked when `includeHidden` asks for them on Jellyfin). */
    fun sections(serverId: String, serverName: String, includeHidden: Boolean = false): List<LibrarySection> =
        listing(serverId, serverName, includeHidden).sections

    /**
     * Every item in every library but those in `excluded` (view ids), which are skipped before
     * any request for their items goes out.
     */
    fun scan(
        progress: Progress = Progress { },
        excluded: Set<String> = emptySet(),
        /** Each library once it is read whole, so a scan abandoned later still has these (LibraryScanInterrupted). */
        onSection: (List<MediaItem>) -> Unit = {},
        /**
         * INCLUDE LIBRARIES HIDDEN ON JELLYFIN: the list is asked with includeHidden=true, so a
         * library the user hides from the Jellyfin home screen is read like any other. Off, the
         * request is the plain one. Emby has no such list (userViewsPath).
         */
        includeHidden: Boolean = INCLUDE_HIDDEN_DEFAULT,
        /**
         * N-016: with the includeHidden list asked, the keys of the hidden libraries the viewer switched on. A hidden library (one only the
         * includeHidden list has) not among them is not read; with the plain list unanswered nothing is known to be hidden and none is dropped.
         * Null keeps every library of the list read (the old single switch).
         */
        hiddenRead: Set<String>? = null,
        /** A movie or episode dropped for having no runtime, for the coverage line (skippedNoRuntimeCount). */
        onSkippedNoRuntime: () -> Unit = {},
        /** Sections kept from a scan that didn't finish, and each one read in full (#288). */
        keep: SectionKeep = SectionKeep.NONE,
        /** What did not come back, for a refresh to keep the saved guide's part of it (I-159). Named by `serverKey` (the server's id, its address when it gave none), which the items do not carry here. */
        gaps: ScanGaps = ScanGaps(),
        serverKey: String = "",
    ): List<MediaItem> {
        // A view with no videos in it is never asked for items (#206).
        val asked = views(includeHidden)
        val plainIds = if (includeHidden && hiddenRead != null && backend == "jellyfin") views().mapNotNull { it.str("Id") }.toSet().takeIf { it.isNotEmpty() } else null
        val viewList = asked.filter {
            val id = it.str("Id") ?: ""
            id !in excluded && holdsVideos(it) && (plainIds == null || id in plainIds || id in (hiddenRead ?: emptySet()))
        }
        val out = ArrayList<MediaItem>()
        val tally = SectionTally()
        for ((index, view) in viewList.withIndex()) {
            val sectionStart = out.size
            val type = sectionType(view.str("CollectionType"))
            val isMusicVideoSection = type == "musicvideo"
            val name = view.str("Name") ?: "Library"
            progress.update(ScanProgress(index, viewList.size, name, type, out.size))
            val viewId = view.str("Id") ?: ""
            // False once something of this library did not come back: a library read in part is not kept as read in full (#288).
            var whole = true
            // What the library's saved items carry as their librarySource, which ScanCarry matches a failed library by (a failing music video
            // library holds on to music videos, not to films).
            val gapSource = if (isMusicVideoSection) "musicVideo" else if (type == "show") "tv" else "movie"
            // A list that came back short: with items it is a gap only if it differs from the last short read of it (a server that always
            // counts higher than it returns is the same short every time, and that is the whole list), and never a missing library;
            // with none it is a failed library.
            val onShortLibrary = { loaded: Int, total: Int ->
                if (loaded == 0) { whole = false; gaps.section(serverKey, viewId, name, gapSource) }
                else if (gaps.isNewShort('L', serverKey, viewId, loaded, total)) { whole = false; gaps.section(serverKey, viewId, name, gapSource, partial = true) }
            }
            // A show whose episode list ended short: the episodes that did load stay, and what the saved guide has of the rest is carried
            // (a gap, as a failed show), when it differs from the last short read of that show.
            val onShortEpisodes = { show: JsonObject, loaded: Int, total: Int ->
                val id = show.str("Id") ?: ""
                if (gaps.isNewShort('S', serverKey, id, loaded, total)) { whole = false; gaps.show(serverKey, id, show.str("Name") ?: "", partial = true) }
            }
            // Read in full by a scan that didn't finish, and still good: not asked again (#288).
            keep.kept(viewId, null)?.let { items ->
                out += items
                onSection(items)
                tally.read()
                progress.update(ScanProgress(index, viewList.size, name, type, out.size))
                continue
            }
            try {
                if (type == "show") {
                    // The shows listed before the list stopped are in; the rest are not.
                    val shows = fetchItems(viewId, itemTypes(type)!!, onShort = onShortLibrary)
                    val failed = ArrayList<FailedShow>()
                    for ((done, show) in shows.withIndex()) {
                        val episodes = showEpisodes(show, isMusicVideoSection, onSkippedNoRuntime, onShortEpisodes)
                        if (episodes == null) failed += FailedShow(show, out.size) else out += episodes
                        progress.update(ScanProgress(index, viewList.size, name, type, out.size, done + 1, shows.size))
                    }
                    if (failed.isNotEmpty()) {
                        val still = retryFailedShows(failed, isMusicVideoSection, onSkippedNoRuntime, out, onShortEpisodes)
                        still.forEach { gaps.show(serverKey, it.show.str("Id") ?: "", it.show.str("Name") ?: "") }
                        if (still.isNotEmpty()) whole = false
                    }
                } else {
                    // A music video library also holds MusicVideo items, which a request for Movie
                    // never returns (I-067, #172); a clip filed as a film still loads.
                    val types = itemTypes(type)!!
                    // Each page goes in as it arrives, with its progress, as Plex does: a big library
                    // keeps the stall watch seeing it arrive, and a stopped scan keeps the pages
                    // read (EmbyAPIService and JellyfinAPIService, N-033).
                    fetchItems(viewId, types, onShort = onShortLibrary) { page ->
                        val pageStart = out.size
                        for (jf in page) {
                            val genres = jf.strings("Genres").toMutableList()
                            if (isMusicVideoSection && genres.none { MUSIC.containsMatchIn(it) }) genres += "Music Video"
                            val minutes = DailyManifest.minutesFromTicks(jf.long("RunTimeTicks"))
                            if (minutes <= 0) { onSkippedNoRuntime(); continue }
                            // A music-video library, or a short item tagged Music (10 minutes keeps musicals out).
                            val isMusicVideo = isMusicVideoSection || (minutes <= 10 && genres.any { MUSIC.containsMatchIn(it) })
                            val mi = mediaInfo(jf)
                            var title = jf.str("Name")?.ifEmpty { null } ?: "Unknown"
                            var artist: String? = null
                            if (isMusicVideo) {
                                val (song, a) = MusicTitle.musicVideo(title, jf.str("parentTitle"), jf.str("grandparentTitle"))
                                title = song
                                artist = a
                            }
                            out += MediaItem(
                                ratingKey = jf.str("Id") ?: "",
                                title = title,
                                type = "movie",
                                duration = minutes,
                                exactDurationSeconds = DailyManifest.secondsFromTicks(jf.long("RunTimeTicks")),
                                posterThumbs = listOfNotNull(jf.str("Id")).filter { it.isNotEmpty() }.map(::primaryImagePath),
                                addedAt = DailyManifest.unixSecondsFromISO(jf.str("DateCreated")),
                                artist = artist,
                                summary = jf.str("Overview") ?: "",
                                year = jf.long("ProductionYear")?.toInt()?.takeIf { it != 0 },
                                contentRating = jf.str("OfficialRating") ?: "",
                                genres = genres,
                                countries = jf.strings("ProductionLocations"),
                                rating = jf.num("CommunityRating"),
                                viewCount = jf.obj("UserData")?.long("PlayCount")?.toInt() ?: 0,
                                studio = jf.arr("Studios").firstOrNull()?.str("Name") ?: "",
                                librarySource = if (isMusicVideo) "musicVideo" else "movie",
                                tmdbID = tmdbFromProviderIds(jf.obj("ProviderIds")),
                                doviProfile = mi.doviProfile,
                                audioStreams = mi.audioStreams,
                                videoWidth = mi.width,
                                videoHeight = mi.height,
                                partKey = mi.msid,
                                container = mi.container,
                                videoCodec = mi.videoCodec,
                                audioCodec = mi.audioCodec,
                                bitrate = mi.bitrate,
                            )
                        }
                        onSection(out.subList(pageStart, out.size).toList())
                        progress.update(ScanProgress(index, viewList.size, name, type, out.size))
                    }
                    progress.update(ScanProgress(index, viewList.size, name, type, out.size))
                }
                // A TV library goes in whole; a movie library already went in page by page.
                if (type == "show") onSection(out.subList(sectionStart, out.size).toList())
                tally.read()
                if (whole) keep.done(viewId, null, out.subList(sectionStart, out.size).toList())
            } catch (e: ScanCancelled) {
                throw e
            } catch (e: Exception) {
                // One library that fails leaves the others, as the web tuner's per-view catch, and
                // leaves none of its own items: the web reads a library whole before it keeps any.
                // (Only a stop keeps a movie library's pages, through onSection.)
                while (out.size > sectionStart) out.removeAt(out.lastIndex)
                tally.failed(e)
                gaps.section(serverKey, viewId, name, gapSource)
            }
        }
        // Every library failing is a failed scan, not an empty library (#198).
        tally.check()
        return out
    }

    /** A show that did not answer, and where its episodes go in the library's order. */
    private class FailedShow(val show: JsonObject, val at: Int)

    /**
     * The shows that failed are asked once more after the rest, as Plex's are: a server that timed out on one is often answering a
     * moment later, and a failed show is not an empty one. Each recovered show's episodes go back where its place in the library was
     * (the schedule's running order is the library's). The pass stops after [RETRY_GIVE_UP] failures in a row (the server is still
     * not answering, and each one costs a timeout). Returns the shows still missing.
     */
    private fun retryFailedShows(failed: List<FailedShow>, isMusicVideoSection: Boolean, onSkippedNoRuntime: () -> Unit, out: ArrayList<MediaItem>, onShortEpisodes: (JsonObject, Int, Int) -> Unit): List<FailedShow> {
        if (retryPauseMs > 0) Thread.sleep(retryPauseMs)
        val found = arrayOfNulls<List<MediaItem>>(failed.size)
        var inARow = 0
        var next = 0
        while (next < failed.size && inARow < RETRY_GIVE_UP) {
            val episodes = showEpisodes(failed[next].show, isMusicVideoSection, onSkippedNoRuntime, onShortEpisodes)
            if (episodes == null) inARow++ else { found[next] = episodes; inARow = 0 }
            next++
        }
        // From the last place back, so the places before it have not moved.
        for (i in failed.indices.reversed()) found[i]?.let { out.addAll(failed[i].at, it) }
        return failed.filterIndexed { i, _ -> found[i] == null }
    }

    /**
     * A show's episodes, or null when they could not be read (a failed show is not an empty one). A stop is not a failure. A list that
     * ended short but gave some episodes is the episodes it gave, and `onShortEpisodes` is told (a list that gave none is a failure).
     */
    private fun showEpisodes(show: JsonObject, isMusicVideoSection: Boolean, onSkippedNoRuntime: () -> Unit, onShortEpisodes: (JsonObject, Int, Int) -> Unit): List<MediaItem>? {
        val episodes = try {
            fetchItems(show.str("Id") ?: "", "Episode", onShort = { loaded, total ->
                if (loaded == 0) throw IllegalStateException("short list of episodes under ${show.str("Id")}") else onShortEpisodes(show, loaded, total)
            })
        } catch (e: ScanCancelled) {
            throw e
        } catch (e: Exception) {
            return null
        }
        val showGenres = show.strings("Genres")
        val showCountries = show.strings("ProductionLocations")
        val showTmdb = tmdbFromProviderIds(show.obj("ProviderIds"))
        val out = ArrayList<MediaItem>(episodes.size)
        for (ep in episodes) {
            val minutes = DailyManifest.minutesFromTicks(ep.long("RunTimeTicks"))
            if (minutes <= 0) { onSkippedNoRuntime(); continue }
            val mi = mediaInfo(ep)
            val s = ep.long("ParentIndexNumber")?.takeIf { it != 0L }?.let { "S%02d".format(it) } ?: ""
            val e = ep.long("IndexNumber")?.takeIf { it != 0L }?.let { "E%02d".format(it) } ?: ""
            out += MediaItem(
                ratingKey = ep.str("Id") ?: "",
                title = show.str("Name")?.ifEmpty { null } ?: "Unknown",
                type = "episode",
                duration = minutes,
                exactDurationSeconds = DailyManifest.secondsFromTicks(ep.long("RunTimeTicks")),
                // The season's Primary image, then the series', then the episode's own (#312, as the Plex chain).
                posterThumbs = listOfNotNull(ep.str("SeasonId"), show.str("Id"), ep.str("Id")).filter { it.isNotEmpty() }.distinct().map(::primaryImagePath),
                addedAt = DailyManifest.unixSecondsFromISO(ep.str("DateCreated")),
                episodeTitle = ep.str("Name") ?: "",
                seTag = (s + e).ifEmpty { null },
                // The series, for a server collection of shows (plex-tuner.html showKey).
                showKey = show.str("Id"),
                summary = ep.str("Overview")?.ifEmpty { null } ?: show.str("Overview") ?: "",
                year = show.long("ProductionYear")?.toInt()?.takeIf { it != 0 },
                originallyAvailableAt = (ep.str("PremiereDate")?.ifEmpty { null } ?: show.str("PremiereDate")?.ifEmpty { null })?.take(10),
                contentRating = show.str("OfficialRating")?.ifEmpty { null } ?: ep.str("OfficialRating") ?: "",
                genres = showGenres,
                countries = showCountries,
                rating = show.num("CommunityRating"),
                viewCount = ep.obj("UserData")?.long("PlayCount")?.toInt() ?: 0,
                studio = show.arr("Studios").firstOrNull()?.str("Name") ?: "",
                librarySource = if (isMusicVideoSection) "musicVideo" else "tv",
                tmdbID = showTmdb,
                doviProfile = mi.doviProfile,
                audioStreams = mi.audioStreams,
                videoWidth = mi.width,
                videoHeight = mi.height,
                partKey = mi.msid,
                container = mi.container,
                videoCodec = mi.videoCodec,
                audioCodec = mi.audioCodec,
                bitrate = mi.bitrate,
            )
        }
        return out
    }

    /**
     * Every item of a type (or a comma list of types) under a parent, 200 at a time, with the
     * fields the channel rules read. `onPage` sees each page as it arrives. OfficialRating and
     * CommunityRating are named because Emby 4.10 leaves both out unless asked (#204); Jellyfin
     * sends them regardless.
     */
    private fun fetchItems(parentId: String, types: String, onShort: (loaded: Int, total: Int) -> Unit = { _, _ -> }, onPage: (List<JsonObject>) -> Unit = {}): List<JsonObject> {
        val all = ArrayList<JsonObject>()
        var start = 0
        while (true) {
            val path = "/Items?userId=${enc(userId)}&ParentId=${enc(parentId)}&Recursive=true&IncludeItemTypes=$types" +
                "&Fields=ProviderIds,Overview,Genres,Studios,MediaSources,ProductionYear,PremiereDate,DateCreated,UserData,OfficialRating,CommunityRating,ProductionLocations" +
                "&StartIndex=$start&Limit=200&SortBy=SortName" +
                // With Jellyfin's "group movies into collections" on, a recursive Movie query returns each collection as one BoxSet
                // row in place of its films, and only the asked type is kept below, so those films went missing (I-148). Last, as the web tuner has it.
                "&CollapseBoxSetItems=false"
            val (status, body) = fetch.get(path)
            if (status !in 200..299) throw IllegalStateException("HTTP $status for items under $parentId")
            val d = body as? JsonObject ?: JsonObject(emptyMap())
            // A success with no list in it is a failed read, not an empty one.
            if (d["Items"] !is JsonArray) throw IllegalStateException("no Items in the answer for $parentId")
            val raw = d.arr("Items")
            // Only the types asked for: a row of another type is dropped (#206).
            val items = raw.filter { hasAskedType(it.str("Type"), types) }
            all += items
            onPage(items)
            val total = d.long("TotalRecordCount")?.toInt() ?: (start + raw.size)
            start += raw.size
            if (raw.isEmpty()) {
                // The server gave a total and sent none before it: a short list, as Plex's (the Apple TV's incompleteReads).
                if (d.long("TotalRecordCount") != null && start < total) onShort(start, total)
                break
            }
            if (start >= total) break
        }
        return all
    }

    private data class MediaInfo(
        val msid: String?, val container: String?, val videoCodec: String?, val audioCodec: String?, val doviProfile: Int?, val bitrate: Int,
        val audioStreams: List<AudioStream>, val width: Int?, val height: Int?,
    )

    /** The best source (highest bitrate, then tallest) and what plays from it. */
    private fun mediaInfo(jf: JsonObject): MediaInfo {
        val sources = jf.arr("MediaSources")
        val src = pickBestVersion(sources)
        val streams = src?.arr("MediaStreams") ?: emptyList()
        val v = streams.firstOrNull { it.str("Type") == "Video" }
        val a = streams.firstOrNull { it.str("Type") == "Audio" }
        return MediaInfo(
            msid = src?.str("Id"),
            container = src?.str("Container")?.ifEmpty { null },
            videoCodec = v?.str("Codec")?.ifEmpty { null }?.lowercase(),
            audioCodec = a?.str("Codec")?.ifEmpty { null }?.lowercase(),
            // Emby only: Jellyfin has no ExtendedVideoSubType.
            doviProfile = v?.let { embyDoviProfile(it.str("ExtendedVideoSubType")) },
            bitrate = src?.num("Bitrate")?.takeIf { it > 0 }?.let { Math.round(it / 1000).toInt() } ?: 0,
            audioStreams = streams.filter { it.str("Type") == "Audio" }.map { s ->
                AudioStream(
                    index = s.long("Index")?.toInt() ?: 0,
                    lang = (s.str("Language") ?: "").lowercase(),
                    codec = (s.str("Codec") ?: "").lowercase(),
                    channels = s.long("Channels")?.toInt() ?: 0,
                    title = s.str("DisplayTitle")?.ifEmpty { null } ?: s.str("Title")?.ifEmpty { null } ?: s.str("Language")?.ifEmpty { null } ?: "Audio",
                    isDefault = (s["IsDefault"] as? JsonPrimitive)?.content == "true",
                    rawTitle = s.str("Title") ?: "",
                )
            },
            width = v?.long("Width")?.toInt()?.takeIf { it > 0 },
            height = v?.long("Height")?.toInt()?.takeIf { it > 0 },
        )
    }

    companion object {
        const val RETRY_PAUSE_MS = 2_000L
        private const val RETRY_GIVE_UP = 4
        private val MUSIC = Regex("music", RegexOption.IGNORE_CASE)
        private val DOVI = Regex("doviprofile(\\d{2,})", RegexOption.IGNORE_CASE)

        /**
         * CollectionTypes with no videos in them (#206): never asked for items and not offered
         * in library selection. nostalgex-jellyfin-urls.js NON_VIDEO_VIEWS and the Apple TV's
         * nonVideoCollectionTypes, pinned by `sections` in scripts/jellyfin-library-golden.json.
         */
        private val NON_VIDEO_VIEWS = setOf(
            "music", "playlists", "boxsets", "books", "audiobooks", "photos", "homevideos", "livetv", "trailers", "folders", "channels",
        )

        /**
         * A view's CollectionType as the section type the scan branches on: "show", "musicvideo",
         * "other" (a view that holds no videos, never read), or "movie". A Playlists view answers
         * any items request with its playlists, whatever IncludeItemTypes says (Jellyfin's
         * PlaylistsFolder overwrites it), so asking it for films filed a 33 minute workout mix as
         * a film on VHS VAULT. A view with no CollectionType, or one not known here, is mixed
         * content and still a film view.
         */
        fun sectionType(collectionType: String?): String {
            val kind = collectionType?.lowercase() ?: return "movie"
            return when {
                kind == "tvshows" -> "show"
                kind == "musicvideos" -> "musicvideo"
                kind in NON_VIDEO_VIEWS -> "other"
                else -> "movie"
            }
        }

        /**
         * IncludeItemTypes for a section, or null for one that is not read. A music video library
         * is asked for MusicVideo and for Movie, for a clip filed as a film (I-067).
         */
        fun itemTypes(sectionType: String): String? = when (sectionType) {
            "show" -> "Series"
            "musicvideo" -> "Movie,MusicVideo"
            "movie" -> "Movie"
            else -> null
        }

        /**
         * False for a row whose Type is not among the types asked for, for a view that answers
         * with more than it was asked (Playlists does). A row with no Type is kept. Case does
         * not matter. nostalgex-jellyfin-urls.js hasAskedType.
         */
        fun hasAskedType(type: String?, asked: String): Boolean {
            if (type.isNullOrEmpty()) return true
            return asked.lowercase().split(',').contains(type.lowercase())
        }

        /** True for a view the scan reads (one that holds videos). */
        /** The Primary image of an item, on Jellyfin and Emby alike; the caller adds the size and the sign-in. */
        fun primaryImagePath(id: String) = "/Items/${enc(id)}/Images/Primary"

        private fun holdsVideos(view: JsonObject) = sectionType(view.str("CollectionType")) != "other"

        /**
         * The request that lists a user's libraries (nostalgex-jellyfin-urls.js userViewsPath),
         * held to `views` in scripts/jellyfin-library-golden.json. `includeHidden` adds Jellyfin's
         * includeHidden=true, which lifts only the home-screen hiding: a library the user has no
         * access to is still left out.
         */
        fun userViewsPath(backend: String, userId: String, includeHidden: Boolean = false) =
            if (backend == "emby") "/Users/${enc(userId)}/Views"
            else "/UserViews?userId=${enc(userId)}" + if (includeHidden) "&includeHidden=true" else ""

        /**
         * INCLUDE LIBRARIES HIDDEN ON JELLYFIN starts off (nostalgex-jellyfin-urls.js
         * INCLUDE_HIDDEN_DEFAULT): hiding a library can be on purpose (adult content, test or
         * plugin folders), so its titles must not start airing by surprise.
         */
        const val INCLUDE_HIDDEN_DEFAULT = false

        /** Where the switch is kept on the TV, under the web tuner's key. */
        const val INCLUDE_HIDDEN_KEY = "nostalgex_include_hidden_libraries"

        /** "DoviProfile50" is profile 5, "DoviProfile81" profile 8. */
        fun embyDoviProfile(subtype: String?): Int? =
            DOVI.matchEntire(subtype ?: "")?.groupValues?.get(1)?.dropLast(1)?.toIntOrNull()

        private fun enc(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

        private fun tmdbFromProviderIds(ids: JsonObject?): Long? =
            ids?.entries?.firstOrNull { it.key.lowercase() == "tmdb" }?.value?.let { (it as? JsonPrimitive)?.content?.toLongOrNull() }

        /** pickBestVersion: highest bitrate; equal ones by height; the first when none has a bitrate. */
        private fun pickBestVersion(sources: List<JsonObject>): JsonObject? {
            if (sources.isEmpty()) return null
            if (sources.none { it["Bitrate"].let { b -> b != null && b !is JsonNull } }) return sources[0]
            fun height(s: JsonObject) = s.arr("MediaStreams").firstOrNull { it.str("Type") == "Video" }?.num("Height") ?: 0.0
            return sources.reduce { best, s ->
                val bb = best.num("Bitrate", -1.0)
                val bs = s.num("Bitrate", -1.0)
                if (bs != bb) (if (bs > bb) s else best) else if (height(s) > height(best)) s else best
            }
        }

        private fun JsonObject.str(k: String) = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content
        private fun JsonObject.long(k: String) = (this[k] as? JsonPrimitive)?.longOrNull
        private fun JsonObject.num(k: String, default: Double = 0.0) = (this[k] as? JsonPrimitive)?.doubleOrNull ?: default
        private fun JsonObject.obj(k: String) = this[k] as? JsonObject
        private fun JsonObject.arr(k: String) = (this[k] as? JsonArray)?.mapNotNull { it as? JsonObject } ?: emptyList()
        private fun JsonObject.strings(k: String) = (this[k] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content } ?: emptyList()
        @Suppress("unused") private fun JsonObject.bool(k: String) = (this[k] as? JsonPrimitive)?.booleanOrNull
    }
}
