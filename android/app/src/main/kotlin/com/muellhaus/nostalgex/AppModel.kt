package com.muellhaus.nostalgex

import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import com.muellhaus.nostalgex.engine.AudioPick
import com.muellhaus.nostalgex.engine.BackgroundPass
import com.muellhaus.nostalgex.engine.GuideLoad
import com.muellhaus.nostalgex.engine.HeaderNotice
import com.muellhaus.nostalgex.engine.LibraryLoadCommit
import com.muellhaus.nostalgex.engine.ScanWatch
import com.muellhaus.nostalgex.engine.LibraryPicker
import com.muellhaus.nostalgex.engine.MediaBrowserLibrary
import com.muellhaus.nostalgex.engine.LibraryRefresh
import com.muellhaus.nostalgex.engine.ScanGaps
import com.muellhaus.nostalgex.engine.LoadCommitEffects
import com.muellhaus.nostalgex.engine.LoadCrashMark
import com.muellhaus.nostalgex.engine.LoadMarkStore
import com.muellhaus.nostalgex.engine.LoadResult
import com.muellhaus.nostalgex.engine.LoadNotice
import com.muellhaus.nostalgex.engine.RefreshResult
import com.muellhaus.nostalgex.engine.readNotice
import com.muellhaus.nostalgex.engine.readyAfter
import com.muellhaus.nostalgex.engine.RefreshEffects
import com.muellhaus.nostalgex.engine.RefreshRead
import com.muellhaus.nostalgex.engine.DailyRefresh
import com.muellhaus.nostalgex.analytics.Analytics
import com.muellhaus.nostalgex.engine.AnalyticsBackend
import com.muellhaus.nostalgex.engine.HomeRowSnapshot
import com.muellhaus.nostalgex.homerow.HomeRow
import com.muellhaus.nostalgex.homerow.HomeRowWorker
import com.muellhaus.nostalgex.engine.AnalyticsChannel
import com.muellhaus.nostalgex.engine.AnalyticsConnectMethod
import com.muellhaus.nostalgex.engine.AnalyticsDelivery
import com.muellhaus.nostalgex.engine.AnalyticsEvent
import com.muellhaus.nostalgex.engine.AnalyticsPlaybackError
import com.muellhaus.nostalgex.engine.AnalyticsTuneMethod
import com.muellhaus.nostalgex.engine.DeepLink
import com.muellhaus.nostalgex.engine.ServerIds
import com.muellhaus.nostalgex.engine.ServerTokens
import com.muellhaus.nostalgex.engine.EveryLibraryFailed
import com.muellhaus.nostalgex.engine.GapStreak
import com.muellhaus.nostalgex.engine.GuideTimeout
import com.muellhaus.nostalgex.engine.GuideTextSize
import com.muellhaus.nostalgex.engine.MusicEnrichmentService
import com.muellhaus.nostalgex.engine.NaturalEnd
import com.muellhaus.nostalgex.engine.RatingNudgePolicy
import com.muellhaus.nostalgex.engine.PlexDecision
import com.muellhaus.nostalgex.engine.PlexPinWait
import com.muellhaus.nostalgex.engine.ScanResume
import com.muellhaus.nostalgex.engine.ServerScan
import com.muellhaus.nostalgex.engine.PlexLocal
import com.muellhaus.nostalgex.engine.SettingsLoadStatus
import com.muellhaus.nostalgex.engine.ServerSharing
import com.muellhaus.nostalgex.engine.LaunchChannelChoice
import com.muellhaus.nostalgex.engine.LaunchChannelMemory
import com.muellhaus.nostalgex.engine.LibraryDiagnostics
import com.muellhaus.nostalgex.engine.PlaybackDiagnostics
import com.muellhaus.nostalgex.engine.CollectionCategory
import com.muellhaus.nostalgex.engine.Collections
import com.muellhaus.nostalgex.engine.EnrichmentService
import com.muellhaus.nostalgex.engine.FranchiseBuilder
import com.muellhaus.nostalgex.engine.FranchiseDefinition
import com.muellhaus.nostalgex.engine.FranchiseLineup
import com.muellhaus.nostalgex.engine.ServerCollection
import com.muellhaus.nostalgex.engine.LanguageChoice
import com.muellhaus.nostalgex.engine.LibraryLoadProgressSample
import com.muellhaus.nostalgex.engine.LibraryLoadStallDetector
import com.muellhaus.nostalgex.engine.LibrarySection
import com.muellhaus.nostalgex.engine.StreamQuality
import com.muellhaus.nostalgex.playback.PlaybackInfo
import okhttp3.Request
import java.util.Locale
import android.os.SystemClock
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.muellhaus.nostalgex.engine.ChannelConfig
import com.muellhaus.nostalgex.engine.LiveChannels
import com.muellhaus.nostalgex.engine.LiveFranchises
import com.muellhaus.nostalgex.engine.OpenInJellyfin
import com.muellhaus.nostalgex.engine.OpenInPlex
import com.muellhaus.nostalgex.engine.OpenOnWeather
import com.muellhaus.nostalgex.engine.Weather
import com.muellhaus.nostalgex.weather.WeatherController
import com.muellhaus.nostalgex.engine.GuideChannel
import com.muellhaus.nostalgex.engine.Lineup
import com.muellhaus.nostalgex.engine.DailyManifest
import com.muellhaus.nostalgex.engine.ChannelFailureRun
import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.PlaybackFailure
import com.muellhaus.nostalgex.engine.Pick
import com.muellhaus.nostalgex.engine.ScanProgress
import com.muellhaus.nostalgex.engine.DemoData
import com.muellhaus.nostalgex.engine.Season
import java.time.LocalDateTime
import androidx.compose.runtime.mutableIntStateOf
import com.muellhaus.nostalgex.mediabrowser.CheckedServer
import com.muellhaus.nostalgex.mediabrowser.DiscoveredServer
import com.muellhaus.nostalgex.mediabrowser.MediaBrowserClient
import com.muellhaus.nostalgex.mediabrowser.MediaBrowserHttpException
import com.muellhaus.nostalgex.mediabrowser.MediaBrowserServer
import com.muellhaus.nostalgex.playback.Delivery
import com.muellhaus.nostalgex.playback.NowPlayingSession
import com.muellhaus.nostalgex.playback.Playback
import com.muellhaus.nostalgex.playback.WatchReporter
import com.muellhaus.nostalgex.plex.PlexClient
import com.muellhaus.nostalgex.plex.deviceLinks
import com.muellhaus.nostalgex.plex.networkSignature
import com.muellhaus.nostalgex.engine.PlainAddress
import com.muellhaus.nostalgex.plex.PlexHttpException
import com.muellhaus.nostalgex.plex.AddressRecovery
import com.muellhaus.nostalgex.plex.SavedAddress
import com.muellhaus.nostalgex.plex.PlexLibrary
import com.muellhaus.nostalgex.plex.PlexPin
import com.muellhaus.nostalgex.plex.PlexServer
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import java.time.ZoneId

sealed interface Screen {
    /** Plex's code, after CONNECT TO PLEX. */
    data class SignIn(val pin: PlexPin?, val error: String? = null) : Screen
    /** After Plex sign-in, when the account reaches more than one server: which to use (ServerPickerView). */
    data class ChooseServers(val servers: List<PlexServer>) : Screen
    /** After sign-in, when the servers have more than one library: which to build channels from. */
    data class ChooseLibraries(val sections: List<LibrarySection>) : Screen
    /** The connect screens: the backend picker, then Jellyfin or Emby: find, check and sign in. */
    data class Connect(val step: ConnectStep, val message: String? = null, val error: String? = null) : Screen
    /** A short wait: the headline and detail, or the logo alone when there is nothing to say. */
    data class Loading(val headline: String, val detail: String = "") : Screen
    /**
     * A library read in front of the guide (LoadingView): the step rail, what it is doing now,
     * a progress bar where there is a count, and START OVER.
     */
    data class LibraryLoad(
        val phase: LoadPhase,
        val headline: String,
        val detail: String = "",
        val progress: Float? = null,
        val caption: String = "",
        val firstRun: Boolean = false,
    ) : Screen
    /** The last two loads never finished (LaunchGuard): TRY AGAIN or START OVER. */
    data object UnfinishedLoads : Screen
    data class Failed(val message: String) : Screen
    data object NoChannels : Screen
    data object Watching : Screen
}

/** Settings' rail (SettingsCategory.swift). SUPPORT NOSTALGEX and NOSTALGEX PRO have no counterpart here. */
enum class SettingsCategory(val title: String, val subtitle: String, val icon: Int) {
    PLAYBACK("PLAYBACK & PICTURE", "Picture, quality, subtitles and audio", R.drawable.settings_hero_playback),
    CHANNELS("CHANNELS & BUNDLES", "Bundles and the schedule", R.drawable.settings_hero_channels),
    SERVERS("SERVERS & ACCOUNTS", "Servers, libraries, rescans and sign out", R.drawable.settings_hero_servers),
    ABOUT("ABOUT", "Version and links", R.drawable.settings_hero_about),
}

/** Where the connect screens are, as SettingsView.Screen and its waiting states. */
sealed interface ConnectStep {
    data object Picker : ConnectStep
    data class Find(val kind: String, val discovery: Discovery = Discovery.Idle) : ConnectStep
    data class TypeAddress(val kind: String) : ConnectStep
    data class Checking(val kind: String, val label: String) : ConnectStep
    data class SignIn(val server: CheckedServer) : ConnectStep
    data class QuickConnect(val server: CheckedServer, val code: String?) : ConnectStep
    data class SigningIn(val server: CheckedServer) : ConnectStep
    /** I-057: the address of a Plex server that needs no plex.tv sign-in; `checking` while its /identity and libraries are asked. */
    data class LocalPlex(val checking: Boolean = false) : ConnectStep
    /** The "can't reach your server" screen (ConnectHelp). `kind` and `label` are what TRY AGAIN checks again on Jellyfin and Emby; Plex has neither. */
    data class Help(val help: ConnectHelp, val kind: String? = null, val label: String = "") : ConnectStep

    companion object {
        /**
         * Where an address that answered, but isn't a Jellyfin or Emby server, shows its line: the address
         * screen, from the one it was typed on or from the help screen's TRY AGAIN (Apple TV's
         * SettingsView.checkServer drops the help and shows the line on the address). Anything else
         * (the find screen's own pick) goes back to find.
         */
        fun afterNotAServer(from: ConnectStep?, kind: String): ConnectStep = when {
            from is TypeAddress -> from
            from is Help && from.help.problem is ConnectHelp.Problem.ServerUnreachable -> TypeAddress(kind)
            else -> Find(kind)
        }
    }
}

/** LAN discovery on the find screen. */
sealed interface Discovery {
    data object Idle : Discovery
    data object Searching : Discovery
    data object NothingFound : Discovery
    data class Several(val servers: List<DiscoveredServer>) : Discovery
}

/** Everything the screens show, and every action the remote takes. One per activity. */
class AppModel(private val context: Context) : Playback.Listener {
    /** The application context, for the pieces that draw or play from the app's own resources (the weather channel). */
    val appContext: Context get() = context
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val prefs = Prefs(context)
    private val versionName = context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "0"
    private val plex = PlexClient(prefs.clientId, versionName).also { it.networkLinks = { deviceLinks(context) } }
    private val mediaBrowser = MediaBrowserClient(prefs.clientId, versionName)
    val playback = Playback(context, plex, mediaBrowser, this)

    /** The media session: the remote's play/pause, the Assistant and the system's now playing (N-103). */
    private val nowPlayingSession = NowPlayingSession(context, playback.player)

    // ── Analytics (N-103): the Apple TV's signals through the gate; see analytics/Analytics.kt and docs/ANDROID-ANALYTICS.md ──
    /** Which server kind a signal is about; demo mode is its own cohort. */
    private val analyticsBackend: AnalyticsBackend
        get() = when {
            demoMode -> AnalyticsBackend.DEMO
            mbServer?.kind == "jellyfin" -> AnalyticsBackend.JELLYFIN
            mbServer?.kind == "emby" -> AnalyticsBackend.EMBY
            else -> AnalyticsBackend.PLEX
        }

    /** A channel as an event names it: a static channel by its id, name and bundle, a viewer's own collection by its bundle only. */
    private fun analyticsChannel(ch: GuideChannel) = AnalyticsChannel.describe(ch.id, ch.name, ch.def.category, ch.def.rules != null)

    private fun track(event: AnalyticsEvent) = Analytics.track(event)

    // ── The home screen row (N-103): what is on now on a few channels, from a small file (homerow/HomeRow.kt) ──
    /** Writes the snapshot from the lineup's schedules and brings the row in line. Off the main thread; nothing is logged but a count. */
    private fun refreshHomeRow() {
        val l = lineup ?: return
        if (demoMode) return
        val now = System.currentTimeMillis()
        val channels = l.channels.filter { !it.weather }.take(12).map { ch ->
            HomeRowSnapshot.Channel(ch.id, ch.number, ch.name, l.schedules[ch.id]?.entries.orEmpty().map { e ->
                HomeRowSnapshot.Slot(e.startSec * 1000, e.endSec * 1000, e.item.title)
            })
        }
        scope.launch(Dispatchers.IO) {
            HomeRow.write(context, HomeRowSnapshot.of(now, channels))
            HomeRow.publish(context, now)
            HomeRowWorker.schedule(context)
        }
    }

    /** The app came to the front or left it (MainActivity): `app.session.ended` closes a visit, and the stay on the channel with it. */
    fun analyticsForeground(on: Boolean) {
        if (on) Analytics.foreground() else { flushWatch(); Analytics.background() }
    }

    /** The programme on now, for the `playback.stopped` that closes its stay (the active seconds are the player's own count). */
    private var watched: Triple<GuideChannel, Delivery, AnalyticsBackend>? = null

    private fun flushWatch() {
        val w = watched ?: return
        watched = null
        val seconds = playback.takeActiveSeconds()
        if (seconds <= 0) return
        track(AnalyticsEvent.PlaybackStopped(w.first.number, w.third, if (w.second == Delivery.DIRECT_PLAY) AnalyticsDelivery.DIRECT_PLAY else AnalyticsDelivery.TRANSCODE, analyticsChannel(w.first), seconds))
    }

    /** SHOW NOW PLAYING and MARK WATCHED: what the server is told about what plays (PlaybackTracker). */
    val watchReporter = WatchReporter(plex.headers) { token -> mediaBrowser.authHeader(token) }

    /** The Jellyfin or Emby server signed in to, read once from Prefs; null on Plex. */
    private var mbServer: MediaBrowserServer? = prefs.mediaBrowser
        set(value) {
            field = value
            prefs.mediaBrowser = value
            playback.mediaBrowserServer = value
        }

    /** "Plex", "Jellyfin" or "Emby": the Apple TV's backendDisplayName, in its copy. */
    val backendName: String get() = mbServer?.let { MediaBrowserClient.displayName(it.kind) } ?: "Plex"

    var screen: Screen by mutableStateOf(Screen.Loading(""))
        private set
    var lineup: Lineup? by mutableStateOf(null)
        private set
    var channel: GuideChannel? by mutableStateOf(null)
        private set
    var item: MediaItem? by mutableStateOf(null)
        private set
    var delivery: Delivery? by mutableStateOf(null)
        private set
    /** Full screen, or the tuner (info panel, picture and guide), which the app opens on as the Apple TV's does. */
    var fullScreen: Boolean
        get() = fullScreenState
        set(value) {
            val wasFullScreen = fullScreenState
            fullScreenState = value
            applySubtitles()
            // The one moment the rating banner is considered: the viewer has just left full screen for the guide.
            if (wasFullScreen && !value) ratingNudgeGuideDidReturn()
        }
    private var fullScreenState by mutableStateOf(false)

    // ── The Now Playing panel's settings and the player's tracks ─────────

    /** RETRO MODE: the CRT look, and the picture filling its frame, cropped (AppState.retroMode). */
    var retroMode by mutableStateOf(prefs.retroMode)
        private set

    fun toggleRetroMode() {
        retroMode = !retroMode
        prefs.retroMode = retroMode
        track(AnalyticsEvent.SettingChanged("retro_mode", retroMode.toString()))
    }

    /**
     * WATERSHED: 18, R and TV-MA titles wait for 9 PM on every channel but VHS VAULT, which
     * holds its own. A change reaches the schedules at once; what is on keeps playing, as on
     * the Apple TV, except that a channel held off the air comes back on when it's switched off.
     */
    var watershed by mutableStateOf(prefs.watershed)
        private set

    /** The channel on has nothing to show until 9 PM because of Watershed: its card is up. */
    var watershedHold by mutableStateOf(false)
        private set

    fun toggleWatershed() {
        watershed = !watershed
        prefs.watershed = watershed
        val l = lineup ?: return
        l.watershed = watershed
        scope.launch {
            withContext(Dispatchers.Default) { l.rebuildSchedules() }
            scheduleTick++
            if (watershedHold) channel?.let(::tune)
        }
    }

    /**
     * EPISODE ORDER (I-103), in Settings > CHANNELS: CLASSIC RERUNS airs two consecutive episodes of a show back to back,
     * SHUFFLE one at a time. A change packs today again under the new order (the order is in the day's fingerprint); what
     * is on keeps playing to its end, as on the Apple TV.
     */
    var episodeOrder by mutableStateOf(prefs.episodeOrder)
        private set

    fun cycleEpisodeOrder() {
        episodeOrder = episodeOrder.next
        prefs.episodeOrder = episodeOrder
        val l = lineup ?: return
        l.episodeOrder = episodeOrder
        scope.launch {
            withContext(Dispatchers.Default) { l.rebuildSchedules() }
            scheduleTick++
        }
    }

    /** SYNC WITH MY OTHER ANDROID TVS: whether this TV's settings are mirrored for Android's backup (SettingsBackup). Off by default. */
    var settingsBackup by mutableStateOf(prefs.settingsBackup)
        private set

    fun toggleSettingsBackup() {
        settingsBackup = !settingsBackup
        prefs.settingsBackup = settingsBackup
        SettingsBackup.mirror(context)
    }

    /** GUIDE TEXT SIZE: SMALLER, DEFAULT or LARGER for a couch nearer or further away (I-060); the guide, the bundle list and Now Playing follow it. */
    var guideTextSize by mutableStateOf(prefs.guideTextSize)
        private set

    /** SMALLER > DEFAULT > LARGER > SMALLER, what select does on the Settings row. */
    fun cycleGuideTextSize() {
        guideTextSize = guideTextSize.next
        prefs.guideTextSize = guideTextSize
    }

    /** STREAM QUALITY: read as each programme starts, so a change reaches the next one. */
    var streamQuality by mutableStateOf(StreamQuality.fromId(prefs.streamQuality))
        private set

    fun chooseStreamQuality(q: StreamQuality) {
        streamQuality = q
        prefs.streamQuality = q.id
        playback.quality = q
        track(AnalyticsEvent.SettingChanged("stream_quality", q.id))
    }

    /** CC: subtitles, shown in full screen only (AppState.subtitlesInFullscreenEnabled). */
    var subtitlesInFullScreen by mutableStateOf(prefs.subtitlesInFullScreen)
        private set

    fun toggleSubtitles() {
        if (!hasSubtitleTracks) return
        subtitlesInFullScreen = !subtitlesInFullScreen
        prefs.subtitlesInFullScreen = subtitlesInFullScreen
        applySubtitles()
    }

    /** AUTO SUBTITLES (FOREIGN AUDIO): on by default. */
    var autoSubtitles by mutableStateOf(prefs.autoSubtitles)
        private set

    fun toggleAutoSubtitles() {
        autoSubtitles = !autoSubtitles
        prefs.autoSubtitles = autoSubtitles
        applySubtitles()
        track(AnalyticsEvent.SettingChanged("auto_subtitles_foreign_audio", autoSubtitles.toString()))
    }

    /** SUBTITLE LANGUAGE and AUDIO LANGUAGE, as stored (LanguageChoice.SYSTEM follows the TV). */
    var subtitleLanguage by mutableStateOf(prefs.subtitleLanguage)
        .also { playback.subtitleLanguage = LanguageChoice.resolved(prefs.subtitleLanguage) }
        private set
    var audioLanguage by mutableStateOf(prefs.audioLanguage)
        .also { playback.audioLanguages = listOf(LanguageChoice.resolved(prefs.audioLanguage)) }
        private set

    fun chooseSubtitleLanguage(code: String) {
        subtitleLanguage = code
        prefs.subtitleLanguage = code
        track(AnalyticsEvent.SettingChanged("subtitle_language", code))
        playback.subtitleLanguage = LanguageChoice.resolved(code)
        applySubtitles()
    }

    /** Applies to the programme playing as well as the next (Roku #118, AppState's didSet). */
    // ── WATCH HISTORY (SettingsPlaybackView): both off by default ──────

    var showNowPlaying by mutableStateOf(prefs.showNowPlaying)
        private set
    var markWatched by mutableStateOf(prefs.markWatched)
        private set

    fun toggleShowNowPlaying() {
        showNowPlaying = !showNowPlaying
        prefs.showNowPlaying = showNowPlaying
        track(AnalyticsEvent.SettingChanged("show_now_playing", showNowPlaying.toString()))
        watchReporter.setChoices(showNowPlaying, markWatched)
    }

    fun toggleMarkWatched() {
        markWatched = !markWatched
        prefs.markWatched = markWatched
        track(AnalyticsEvent.SettingChanged("mark_watched", markWatched.toString()))
        watchReporter.setChoices(showNowPlaying, markWatched)
    }

    /** Where a programme's reports go: the server it came from. */
    private fun reportServer(item: MediaItem): WatchReporter.Server? {
        mbServer?.let { return WatchReporter.Server.MediaBrowser(item.serverUrl ?: it.url, it.userId, it.token) }
        val url = item.serverUrl ?: return null
        return WatchReporter.Server.Plex(url, item.serverToken ?: "")
    }

    fun chooseAudioLanguage(code: String) {
        audioLanguage = code
        prefs.audioLanguage = code
        track(AnalyticsEvent.SettingChanged("audio_language", code))
        // A transcode asks for its track when it starts; the next one carries the new language.
        playback.audioLanguages = listOf(LanguageChoice.resolved(code))
        audioChosenFor = null
        lastTracks?.let(::onTracks)
    }

    data class AudioTrack(val name: String, val selected: Boolean, internal val group: Tracks.Group, internal val index: Int)

    var audioTracks: List<AudioTrack> by mutableStateOf(emptyList())
        private set
    /** A real subtitle track, not only forced ones (they show anyway, so CC has nothing to switch). */
    var hasSubtitleTracks by mutableStateOf(false)
        private set
    var playbackInfo: PlaybackInfo? by mutableStateOf(null)
        private set
    var videoSize: Pair<Int, Int>? by mutableStateOf(null)
        private set

    private var lastTracks: Tracks? = null
    /** The programme the preferred audio language was last applied to, so it is applied once and a choice in Now Playing stands. */
    private var audioChosenFor: MediaItem? = null

    /** One track for this programme only, as AppState.selectAudioTrack: the next starts from its own default. */
    fun selectAudioTrack(track: AudioTrack) {
        val p = playback.player
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setOverrideForType(TrackSelectionOverride(track.group.mediaTrackGroup, track.index))
            .build()
    }

    private data class Option(val group: Tracks.Group, val index: Int, val format: Format) {
        val tag get() = LanguageChoice.tag(format.language)
        val forced get() = format.selectionFlags and C.SELECTION_FLAG_FORCED != 0
    }

    private fun options(tracks: Tracks, type: Int) = tracks.groups.filter { it.type == type }.flatMap { g ->
        (0 until g.length).filter { g.isTrackSupported(it) }.map { Option(g, it, g.getTrackFormat(it)) }
    }

    private fun onTracks(tracks: Tracks) {
        lastTracks = tracks
        val audio = options(tracks, C.TRACK_TYPE_AUDIO)
        audioTracks = audio.mapIndexed { i, o -> AudioTrack(audioTrackName(o.format, i), o.group.isTrackSelected(o.index), o.group, o.index) }
        hasSubtitleTracks = options(tracks, C.TRACK_TYPE_TEXT).any { !it.forced }
        // The preferred audio language, once per programme; the default track if none matches.
        val current = item
        if (current != null && audioChosenFor != current && audio.isNotEmpty()) {
            audioChosenFor = current
            val preferred = LanguageChoice.resolved(audioLanguage).lowercase()
            // Never a commentary while the file has another track (#286, the Roku's direct-play rule):
            // the player names it by the track's label, from the file or the server's playlist.
            val pool = AudioPick.skippingCommentary(audio) { listOf(it.format.label) }
            val pick = pool[LanguageChoice.preferredTrackIndex(pool.map { it.tag }, preferred)]
            if (!pick.group.isTrackSelected(pick.index)) selectAudioTrack(AudioTrack("", false, pick.group, pick.index))
        }
        applySubtitles()
    }

    /**
     * AppState.applySubtitleSelection: in full screen, the preferred-language subtitles when CC
     * is on, or when AUTO SUBTITLES finds no audio in the preferred language (and then only a
     * matching track: wrong-language subtitles are worse than none). Otherwise a forced track in
     * the preferred language (a film's foreign dialogue), else none.
     */
    private fun applySubtitles() {
        val p = playback.player
        val tracks = lastTracks
        val texts = tracks?.let { options(it, C.TRACK_TYPE_TEXT) } ?: emptyList()
        val preferred = LanguageChoice.resolved(subtitleLanguage).lowercase()
        val preferredAudio = LanguageChoice.resolved(audioLanguage).lowercase()
        val forced = texts.firstOrNull { it.forced && LanguageChoice.matches(it.tag, preferred) }

        var enable = subtitlesInFullScreen && fullScreenState
        var auto = false
        if (!enable && autoSubtitles && fullScreenState && tracks != null) {
            enable = LanguageChoice.shouldAutoEnableSubtitles(options(tracks, C.TRACK_TYPE_AUDIO).map { it.tag }, preferredAudio)
            auto = enable
        }
        val choice = if (!enable || texts.isEmpty()) {
            forced
        } else {
            val pick = texts.firstOrNull { !it.forced && LanguageChoice.matches(it.tag, preferred) }
                ?: texts[LanguageChoice.preferredTrackIndex(texts.map { it.tag }, preferred)]
            if (auto && !LanguageChoice.matches(pick.tag, preferred)) forced else pick
        }
        val params = p.trackSelectionParameters.buildUpon()
        if (choice == null) {
            params.clearOverridesOfType(C.TRACK_TYPE_TEXT).setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
        } else {
            params.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                .setOverrideForType(TrackSelectionOverride(choice.group.mediaTrackGroup, choice.index))
        }
        p.trackSelectionParameters = params.build()
    }

    /** AudioTrackDescriptorBuilder: the track's name, else its language, else "Track N". */
    private fun audioTrackName(format: Format, index: Int): String {
        format.label?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
        val lang = format.language?.takeIf { it.isNotEmpty() && it != "und" }
        if (lang != null) {
            val name = Locale.forLanguageTag(lang).getDisplayLanguage(Locale.getDefault())
            return if (name.isNotEmpty() && name != lang) name else lang.uppercase()
        }
        return "Track ${index + 1}"
    }

    override fun onInfo(info: PlaybackInfo) {
        playbackInfo = info
    }

    // ── The sleep timer (AppState+Playback.swift) ────────────────────────

    /** When an armed timer runs out, and the preset it was armed with. */
    var sleepEndMs: Long? by mutableStateOf(null)
        private set
    var sleepMinutes: Int? by mutableStateOf(null)
        private set
    /** "STILL WATCHING?": the next key keeps watching; 20 s with none stops playback. */
    var sleepGrace by mutableStateOf(false)
        private set
    private var sleepJob: Job? = null

    fun startSleepTimer(minutes: Int) {
        sleepJob?.cancel()
        sleepGrace = false
        if (minutes <= 0) {
            sleepEndMs = null
            sleepMinutes = null
            return
        }
        sleepEndMs = System.currentTimeMillis() + minutes * 60_000L
        sleepMinutes = minutes
        track(AnalyticsEvent.SettingChanged("sleep_timer_minutes", minutes.toString()))
        sleepJob = scope.launch {
            delay(minutes * 60_000L)
            sleepGrace = true
            delay(20_000)
            // AppState.expireSleepTimer: pause, drop the transcode, back to the guide; the sign-in stays.
            playback.pause()
            watchReporter.onPause()
            weather.deactivate()
            cancelSleepTimer()
            fullScreen = false
        }
    }

    fun cancelSleepTimer() {
        sleepJob?.cancel()
        sleepJob = null
        sleepEndMs = null
        sleepMinutes = null
        sleepGrace = false
    }

    /** An answer to "STILL WATCHING?": keep playing, the timer is used up. */
    fun keepAwake() = cancelSleepTimer()

    // ── The rating banner (the Apple TV's AppState+RatingNudge, rules in RatingNudgePolicy) ──────────────

    var ratingNudgeVisible by mutableStateOf(false)
        private set
    /** RATE was pressed on the banner or in Settings: the banner never shows again and the Settings row says thanks. */
    var hasTappedRate by mutableStateOf(prefs.nudgeRated)
        private set
    private var nudgeLaunch = RatingNudgePolicy.Launch(appVersion = versionName, isFirstLaunch = prefs.consumeFirstLaunch())
    /** When the programme now playing first showed a picture, for counting a viewing session. */
    private var watchStartMs: Long? = null
    private var watchKey: String? = null
    private var watchCounted = false

    private fun noteWatchStarted(item: MediaItem) {
        if (watchKey != item.id) { watchKey = item.id; watchStartMs = System.currentTimeMillis(); watchCounted = false }
    }

    private fun countViewingSessionIfQualifies() {
        val start = watchStartMs ?: return
        if (watchCounted || !RatingNudgePolicy.countsAsViewingSession((System.currentTimeMillis() - start) / 1000.0)) return
        watchCounted = true
        prefs.nudgeSessions = prefs.nudgeSessions + 1
        Log.i(TAG, "RATING viewing session counted, total ${prefs.nudgeSessions}")
    }

    private fun ratingNudgeGuideDidReturn() {
        // Playback carries on in the guide's preview, so the watch that just ended in full screen has not stopped: count it now.
        countViewingSessionIfQualifies()
        val persisted = RatingNudgePolicy.Persisted(prefs.nudgeSessions, prefs.nudgeShownVersion, prefs.nudgeRated)
        if (!RatingNudgePolicy.shouldShow(persisted, nudgeLaunch)) return
        nudgeLaunch = nudgeLaunch.copy(shownThisLaunch = true)
        prefs.nudgeShownVersion = nudgeLaunch.appVersion   // recorded on appearance, so it never repeats this version
        Log.i(TAG, "RATING banner shown (sessions ${persisted.qualifyingSessions}, version ${nudgeLaunch.appVersion})")
        ratingNudgeVisible = true
        track(AnalyticsEvent.RatingNudgeShown)
    }

    /** NOT NOW, Up, Back, the timeout: every way out ends here. */
    fun dismissRatingNudge() { ratingNudgeVisible = false }

    /** RATE, on the banner or in Settings: opens the Play listing, never asks again. */
    fun rate() {
        val fromBanner = ratingNudgeVisible
        track(if (fromBanner) AnalyticsEvent.RatingNudgeTapped else AnalyticsEvent.RateTapped)
        prefs.nudgeRated = true
        hasTappedRate = true
        dismissRatingNudge()
        val id = context.packageName
        val opened = runCatching {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$id")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true
        }.getOrDefault(false)
        if (!opened) runCatching {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$id")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        Log.i(TAG, "RATING RATE pressed, opened=$opened")
        track(if (fromBanner) AnalyticsEvent.RatingNudgeOpened(opened, "play") else AnalyticsEvent.RateOpened(opened, "play"))
    }

    // ── OPEN IN PLEX (the Apple TV's AppState.canOpenCurrentItemInPlex and openCurrentItemInPlex) ──────────

    /** Whether something on this TV handles a `plex://` link, asked once. */
    private val plexLinkHandled: Boolean by lazy {
        runCatching { context.packageManager.resolveActivity(Intent(Intent.ACTION_VIEW, Uri.parse("plex://")), 0) != null }.getOrDefault(false)
    }

    /** Whether the guide's info panel keeps room for a poster: on Plex, Jellyfin and Emby alike (outside demo mode), art or not, so its text never moves from one programme to the next. */
    val postersAvailable: Boolean get() = !demoMode

    /**
     * OPEN IN PLEX and OPEN IN JELLYFIN: the app on this TV that can show the programme on the server it came from, and only
     * when it is installed. Plex: a `plex://preplay` link, as the Apple TV's. Jellyfin: the Jellyfin app for Android TV
     * (org.jellyfin.androidtv), whose startup activity opens an item's details for an `ItemId` extra (read from its source,
     * StartupActivity.EXTRA_ITEM_ID). Emby has none: the Emby apps have no item deep link. The name is Plex or Jellyfin, null when
     * there is nothing to offer.
     */
    val openInName: String?
        get() = when {
            demoMode || channel == null -> null
            mbServer == null -> "PLEX".takeIf { plexLinkHandled }
            mbServer?.kind == "jellyfin" -> "JELLYFIN".takeIf { jellyfinAppInstalled }
            else -> null
        }

    private val jellyfinAppInstalled: Boolean by lazy {
        runCatching { context.packageManager.getLaunchIntentForPackage(JELLYFIN_PACKAGE) != null }.getOrDefault(false)
    }

    /** False when nothing took the link, so the row can say so instead of failing silently. */
    fun openInApp(item: MediaItem): Boolean = when (openInName) {
        "PLEX" -> openInPlex(item)
        "JELLYFIN" -> openInJellyfin(item)
        else -> false
    }

    private fun openInPlex(item: MediaItem): Boolean {
        // The server the title is on, by its id first (the address can have changed since the item was read), then by address.
        val machineID = (item.serverID?.takeIf { it.isNotEmpty() }?.let { id -> selectedServers.firstOrNull { it.machineIdentifier == id } }
            ?: selectedServers.firstOrNull { it.url == item.serverUrl })?.machineIdentifier
            ?: selectedServers.firstOrNull()?.machineIdentifier
        // Plex for Android TV's watch link (OpenInPlex): it plays this title in the Plex app, from where it is now (Plex's own `&offset=`).
        OpenInPlex.watchLink(machineID, item.ratingKey, playback.positionSec())?.let { link ->
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(link)).setPackage(OpenInPlex.PACKAGE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (runCatching { context.startActivity(intent) }.isSuccess) {
                Log.i(TAG, "OPEN IN PLEX: ${OpenInPlex.PACKAGE} watch link, item ${item.ratingKey}")
                return true
            }
            Log.i(TAG, "OPEN IN PLEX: the watch link was not taken; opening Plex as before")
        }
        // The fallback is what this sent before: the Apple TV's link, which opens Plex at least.
        val uri = Uri.parse(OpenInPlex.preplayLink(machineID, item.ratingKey))
        return runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true }.getOrDefault(false)
    }

    private fun openInJellyfin(item: MediaItem): Boolean {
        val intent = context.packageManager.getLaunchIntentForPackage(OpenInJellyfin.PACKAGE) ?: return false
        return runCatching {
            context.startActivity(intent.putExtra(OpenInJellyfin.ITEM_ID_EXTRA, OpenInJellyfin.itemId(item.ratingKey)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true
        }.getOrDefault(false)
    }

    // ── Posters (PlexAPIService.thumbnailURL, 300 wide) ──────────────────

    private val posters = object : LinkedHashMap<String, ImageBitmap>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ImageBitmap>?) = size > 12
    }

    suspend fun poster(item: MediaItem): ImageBitmap? {
        val server = item.serverUrl ?: mbServer?.url ?: return null
        val mb = mbServer
        // The season's poster, then the series', then the episode's own frame (#312), a film's poster: the same chain on Plex, Jellyfin
        // and Emby. A copy saved before the chain was kept has only its thumb (Plex).
        for (thumb in item.posterThumbs.ifEmpty { listOfNotNull(item.thumb) }) {
            val request = if (mb != null) {
                // Jellyfin and Emby: the item's Primary image, signed in as the other requests are.
                val url = Uri.parse("$server$thumb").buildUpon().appendQueryParameter("maxWidth", "300").build().toString()
                Request.Builder().url(url).header("Authorization", mediaBrowser.authHeader(item.serverToken ?: mb.token))
            } else {
                val url = Uri.parse("$server/photo/:/transcode").buildUpon()
                    .appendQueryParameter("url", thumb)
                    .appendQueryParameter("width", "300")
                    .appendQueryParameter("height", "450")
                    .apply { if (PlexLocal.hasToken(item.serverToken)) appendQueryParameter("X-Plex-Token", item.serverToken) }
                    .build().toString()
                Request.Builder().url(url)
            }
            val built = request.build()
            val cacheKey = built.url.toString().substringBefore("X-Plex-Token")
            posters[cacheKey]?.let { return it }
            val got = withContext(Dispatchers.IO) {
                runCatching {
                    plex.http.newCall(built).execute().use { res ->
                        if (!res.isSuccessful) return@use null
                        BitmapFactory.decodeStream(res.body.byteStream())?.asImageBitmap()
                    }
                }.getOrNull()
            }
            if (got != null) { posters[cacheKey] = got; return got }
        }
        return null
    }
    /** Bumped on each tune, so the channel banner shows again. */
    var tuneCount by mutableStateOf(0)
        private set
    /** The card over the picture when a programme won't play (PlaybackFailureCard). */
    var failure: PlaybackFailure? by mutableStateOf(null)
        private set
    /** Failures in a row on this channel; at the limit the channel stops trying. */
    private val failureRun = ChannelFailureRun()
    val channelStopped get() = failureRun.isStopped
    private var skipJob: Job? = null
    /** The guide rebuilds on the minute; this changes so it redraws. */
    var scheduleTick by mutableStateOf(0L)
        private set

    /** True while the servers are read again behind the guide. */
    var refreshing by mutableStateOf(false)
        private set

    private val libraryStore = LibraryStore(context)

    /** Sections read in full by a scan that hasn't finished (#288). */
    private val sectionStore = SectionStore(context)

    /**
     * The scan's question about each section of one server (#288): a kept section stands in for
     * reading it while ScanResume.reusable says so, and each section read in full is kept.
     */
    private fun keepFor(serverId: String, server: PlexServer, stampRequired: Boolean, stampedId: String?) = object : com.muellhaus.nostalgex.engine.SectionKeep {
        override fun kept(key: String, stamp: String?): List<MediaItem>? {
            val k = sectionStore.load(serverId, key) ?: return null
            if (!ScanResume.reusable(k, System.currentTimeMillis() / 1000, BuildConfig.VERSION_CODE, stamp, stampRequired)) return null
            Log.i(TAG, "RESUME section $key: ${k.items.size} items kept from a scan that didn't finish, ${System.currentTimeMillis() / 1000 - k.savedAtSec} s ago")
            // Kept sections hold no token (MediaItem.serverToken): every item in one is this server's.
            return ServerTokens.claim(k.items, server.url, server.token, stampedId)
        }

        override fun done(key: String, stamp: String?, items: List<MediaItem>) =
            sectionStore.save(ScanResume.Kept(serverId, key, System.currentTimeMillis() / 1000, BuildConfig.VERSION_CODE, stamp, items))
    }

    /** TMDB and OMDb, in a build that turned them on (EnrichmentSetup); null otherwise. */
    private val enrichment = EnrichmentSetup.create(context)

    // Music video genres from MusicBrainz and Deezer (#319), resolved in the background and kept on the TV.
    private val music by lazy { newMusicEnrichment(context, versionName) }
    /** Ends with the library it started on: signOut, a server or backend switch and every library load call [endBackgroundWork]. */
    private val musicPass = BackgroundPass(scope)

    /** The refresh behind the guide (LibraryRefresh), ended the same way. */
    private val refreshPass = BackgroundPass(scope)

    /** The saved addresses checked beside the saved guide at launch, and the look-up a failed play starts (#399), ended the same way. */
    private val addressPass = BackgroundPass(scope)
    private val addressLimiter = SavedAddress.Limiter()

    /**
     * The plain home address is held only while the TV is on the network it was found on (#399). A change of the default network, or a VPN
     * coming up, drops every plain address at once: the servers read as they are saved, what is on screen is put on them, and the saved
     * addresses are checked again (which finds the plain one again, with every rule, if the new network allows it).
     */
    private var networkSeen = networkSignature(context)
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = changed()
        override fun onLost(network: Network) = changed()
        override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) = changed()
        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) = changed()
        private fun changed() { scope.launch(Dispatchers.Main.immediate) { onNetworkMaybeChanged() } }
    }

    private fun onNetworkMaybeChanged() {
        val now = networkSignature(context)
        if (now == networkSeen) return
        networkSeen = now
        val playingOnPlain = PlainAddress.isPlainUrl(item?.serverUrl)
        if (!prefs.dropPlainAddresses()) return
        Log.i(TAG, "NETWORK changed: the plain home address is dropped and looked for again")
        // What the viewer was watching came from the dropped address: it stops here (nothing more is sent to it) and starts again on the saved one.
        if (playingOnPlain) { watchReporter.stop(); playback.stop() }
        val saved = prefs.servers
        availableServers = availableServers.mapNotNull { s ->
            if (!s.plain) s else saved.firstOrNull { it.machineIdentifier == s.machineIdentifier } ?: s.fallbackUrl?.let { s.copy(url = it, plain = false, fallbackUrl = null) }
        }
        scannedItems = placed(scannedItems)
        scope.launch {
            val restamped = placed(libraryItems)
            libraryItems = restamped
            val fresh = if (restamped.isEmpty() || mbServer != null) null else buildLineup(restamped, "network")
            if (fresh != null && fresh.channels.isNotEmpty()) {
                val id = channel?.id
                lineup = fresh
                channel = fresh.channels.firstOrNull { it.id == id } ?: channel
                scheduleTick++
            }
            if (lineup != null) mendThenRefresh(selectedServers, scannedItems)
            if (playingOnPlain) channel?.takeIf { !it.weather }?.let { play(lineup?.tune(it)) }
        }
    }
    private val addressLookups = SavedAddress.Lookups()

    /** The library load (loadLibrary): ended the same way, so a load the viewer signed out of mid-way saves and shows nothing. */
    private val loadPass = BackgroundPass(scope)

    /**
     * The library is about to change (signed out, another server or backend, a new load): the music lookups and the refresh stop, and
     * nothing either has read but not yet written is kept. Called first, before the new state is set.
     */
    private fun endBackgroundWork() {
        musicPass.invalidate()
        refreshPass.invalidate()
        addressPass.invalidate()
        // What was learned about the servers' addresses was about the library that is going: a new one starts fresh.
        addressLimiter.reset()
        addressLookups.reset()
        loadPass.invalidate()
        // A load ended from outside leaves its marker behind (its own cleanup no longer runs for a library that is gone).
        loadMark.loadAbandoned()
        refreshing = false
        loadingLibrary = false
        guideLoad = null
        showHeader(null)
    }

    /**
     * The loading pattern (Chad, 2026-11-15). A library read in front of a guide that is up (a server or library switch from Settings)
     * says so in the empty guide area: this is that block's state, null when none is. The full screen is for a load with no guide yet.
     */
    var guideLoad: GuideLoad? by mutableStateOf(null)
        private set

    /** UPDATING LIBRARY while a refresh reads behind the guide, then GUIDE READY for [LoadNotice.READY_MS]: the header's line. */
    var headerNotice: HeaderNotice? by mutableStateOf(null)
        private set
    private var readyJob: Job? = null

    /** Counts the guides brought up after an empty one (a switch's load ends): the screen asks focus to go to the new live row. */
    var guideEpoch by mutableIntStateOf(0)
        private set

    private fun showHeader(notice: HeaderNotice?) {
        readyJob?.cancel()
        headerNotice = notice
        if (notice is HeaderNotice.Ready || notice is HeaderNotice.Incomplete) readyJob = scope.launch {
            delay(if (notice is HeaderNotice.Incomplete) LoadNotice.INCOMPLETE_MS else LoadNotice.READY_MS)
            if (headerNotice === notice) headerNotice = null
        }
    }

    /** The library is read and the guide is up: say so, with how many titles it holds, and what did not load when something didn't (I-151). */
    private fun guideReady(gaps: ScanGaps? = null) {
        if (demoMode) return
        showHeader(readNotice(libraryItems.size, gaps))
    }
    private suspend fun musicApplied(items: List<MediaItem>): List<MediaItem> = withContext(Dispatchers.Default) { music.first.apply(items) }
    val enrichmentOn: Boolean get() = enrichment != null

    /**
     * channels.json and channels-memberships.json (1.3 MB), parsed once per launch and started
     * at once, so the parse overlaps the library read instead of following it.
     */
    private val liveChannels = LiveChannelsSetup.create(context)
    @Volatile private var channelData: Deferred<Pair<ChannelConfig, JsonObject?>> = scope.async(Dispatchers.Default) {
        val t0 = SystemClock.elapsedRealtime()
        // N-074: the last good copy fetched from nostalgex.app, else the bundled one. Files only, no network on this path.
        val loaded = liveChannels.load()
        val config = loaded.config
        val memberships = runCatching { Json.parseToJsonElement(asset("channels-memberships.json")).jsonObject }.getOrNull()
        Log.i(TAG, "CONFIG channels.json v${config.version} (${loaded.source}) and memberships parsed in ${SystemClock.elapsedRealtime() - t0} ms")
        config to memberships
    }
    /** A copy fetched from nostalgex.app that passed the checks, waiting for the next guide rebuild (N-074). Never applied under a playing guide on its own. */
    @Volatile private var pendingChannels: ChannelConfig? = null

    /** franchises.json the same way (LiveFranchises): the last good copy fetched from nostalgex.app, else the bundled one. */
    private val liveFranchises = LiveChannelsSetup.createFranchises(context)
    /** franchises.json: the dictionary the franchise builder and the fold read. Files only, no network on this path. */
    @Volatile private var franchiseDefinitions: Deferred<List<FranchiseDefinition>> = scope.async(Dispatchers.Default) {
        runCatching { liveFranchises.load() }.getOrNull()
            ?.also { Log.i(TAG, "CONFIG franchises.json v${it.version} (${it.source}), ${it.definitions.size} entries") }?.definitions
            ?: runCatching { FranchiseBuilder.parseDefinitions(asset("franchises.json")) }.getOrDefault(emptyList())
    }
    /** A franchises.json fetched from nostalgex.app that passed the checks, waiting for the next guide rebuild, as [pendingChannels]. */
    @Volatile private var pendingFranchises: LiveFranchises.Refresh.Updated? = null

    // ── LOCAL WEATHER, CH 299 (I-016) ──

    val weather = WeatherController(context, scope)
    private val weatherGuideChannel = GuideChannel(
        ChannelConfig.StockChannel(Weather.CHANNEL_ID, Weather.CHANNEL_NUMBER, Weather.CHANNEL_NAME, Weather.CHANNEL_COLOR, "weather", 0, null, null, false),
        emptyList(), weather = true,
    )

    init {
        // A forecast arrived or the numbers moved: the info panel's line is rebuilt with the guide's schedules, not a minute later.
        weather.onUpdated = {
            val l = lineup
            if (l != null) scope.launch {
                withContext(Dispatchers.Default) { l.rebuildSchedules() }
                scheduleTick++
            }
        }
    }

    /** The channel's row in the guide while its switch in Settings is on; never in demo mode. */
    private fun weatherRow(): Lineup.WeatherRow? =
        if (!weather.channelOn || demoMode) null
        else Lineup.WeatherRow(
            weatherGuideChannel,
            place = { weather.place?.let(Weather::placeLabel).orEmpty() },
            temperature = { weather.model?.let { "${Weather.fmtTemp(it.current.tempC, weather.units)}\u00B0${weather.units}" }.orEmpty() },
            summary = {
                weather.model?.let { Weather.infoSummary(it, weather.units) }
                    ?: if (weather.place == null) Weather.NO_PLACE_SUMMARY else Weather.loopSummary(weather.place)
            },
        )

    /** The switch, the place or the units changed: the guide's row and the info panel say so, and the channel leaves the air if it was switched off. */
    fun weatherChanged() {
        val l = lineup ?: return
        scope.launch {
            withContext(Dispatchers.Default) {
                l.setWeather(weatherRow())
                l.rebuildSchedules()
            }
            // Switched off while it is on: the guide has nothing at this number, so the first channel is tuned.
            val on = channel
            if (on != null && on.weather && l.channels.none { it.id == on.id }) l.channels.firstOrNull()?.let { tuneFromViewer(it) }
            scheduleTick++
        }
    }

    /** The place finder over the shards in the app's assets (weather/places): nothing is asked of the network. */
    val weatherPlaces: Weather.PlaceIndex by lazy {
        Weather.PlaceIndex { path ->
            // A file that is not in the assets is a real 404 (remembered); a read error or bad JSON throws, and is asked again.
            val text = try {
                context.assets.open("weather/$path").bufferedReader().use { it.readText() }
            } catch (e: java.io.FileNotFoundException) {
                return@PlaceIndex null
            }
            Json.parseToJsonElement(text)
        }
    }

    /** SET LOCATION on the weather channel's card: Settings, CHANNELS & BUNDLES, LOCAL WEATHER, with focus on LOCATION. Back returns to the guide. */
    fun openWeatherSettings() {
        fullScreen = false
        openSettings()
        settingsCategory = SettingsCategory.CHANNELS
        paneSwapping = true
        channelsPage = "weather"
        settingsOnRail = false
        focusPane("weather_place")
    }

    fun chooseWeatherPlace(p: Weather.Place) { weather.choosePlace(p); weatherChanged() }
    fun clearWeatherPlace() { weather.clearPlace(); weatherChanged() }
    fun chooseWeatherUnits(setting: String) { weather.chooseUnits(setting); weatherChanged() }
    fun toggleWeatherChannel() { weather.switchChannel(!weather.channelOn); weatherChanged() }

    /** The guide is about to be rebuilt anyway (a library load, a refresh, the music pass): take the waiting copy. */
    private suspend fun adoptPendingChannels() {
        val fresh = pendingChannels ?: return
        pendingChannels = null
        val memberships = channelData.await().second
        Log.i(TAG, "CONFIG channels.json v${fresh.version} applied at this guide rebuild")
        channelData = CompletableDeferred(fresh to memberships)
    }

    private fun adoptPendingFranchises() {
        val fresh = pendingFranchises ?: return
        pendingFranchises = null
        Log.i(TAG, "CONFIG franchises.json v${fresh.version} applied at this guide rebuild, ${fresh.definitions.size} entries")
        franchiseDefinitions = CompletableDeferred(fresh.definitions)
    }

    /**
     * At launch and about every 24 hours while the app runs, ask the site for channels.json, behind everything else (its own thread, an 8 second
     * limit). A copy that fails the checks is thrown away and the one in use stays (LiveChannels).
     */
    private val liveChannelsJob = scope.launch(Dispatchers.IO) {
        while (isActive) {
            val t0 = SystemClock.elapsedRealtime()
            val r = liveChannels.refresh()
            Log.i(TAG, "CONFIG live channels.json checked in ${SystemClock.elapsedRealtime() - t0} ms")
            when (r) {
                is LiveChannels.Refresh.Updated -> { pendingChannels = r.config; Log.i(TAG, "CONFIG live channels.json v${r.config.version} kept, applies at the next guide rebuild") }
                is LiveChannels.Refresh.Unchanged -> Log.i(TAG, "CONFIG live channels.json unchanged")
                is LiveChannels.Refresh.Kept -> Log.i(TAG, "CONFIG live channels.json not used (${r.reason}); keeping the copy in use")
            }
            // franchises.json the same way, behind the channels (LiveFranchises).
            val tf = SystemClock.elapsedRealtime()
            when (val f = liveFranchises.refresh()) {
                is LiveFranchises.Refresh.Updated -> { pendingFranchises = f; Log.i(TAG, "CONFIG live franchises.json v${f.version} kept, applies at the next guide rebuild") }
                is LiveFranchises.Refresh.Unchanged -> Log.i(TAG, "CONFIG live franchises.json unchanged (${SystemClock.elapsedRealtime() - tf} ms)")
                is LiveFranchises.Refresh.Kept -> Log.i(TAG, "CONFIG live franchises.json not used (${f.reason}); keeping the copy in use")
            }
            delay(LiveChannels.REFRESH_MS)
        }
    }
    private val manifestStore = FileManifestStore(context)
    private var signInJob: Job? = null
    private var clockJob: Job? = null

    init {
        // 1.0.36 turned STAR TREK, FAST & FURIOUS and JASON BOURNE off by default; an install that has a lineup keeps them as they were.
        prefs.migrateFranchiseDefaultsIfNeeded().takeIf { it.isNotEmpty() }
            ?.let { Log.i(TAG, "FRANCHISES: kept the former defaults as they were (${it.sorted().joinToString(", ")})") }
        watchReporter.setChoices(prefs.showNowPlaying, prefs.markWatched)
        // The plain home address gets a report only while it is the address in use (#399).
        watchReporter.urlAllowed = { url -> !PlainAddress.isPlainUrl(url) || prefs.isServerAddress(url) }
        runCatching { context.getSystemService(ConnectivityManager::class.java)?.registerDefaultNetworkCallback(networkCallback) }
        playback.quality = streamQuality
        playback.mediaBrowserServer = mbServer
        playback.player.addListener(object : Player.Listener {
            override fun onTracksChanged(tracks: Tracks) = onTracks(tracks)
            override fun onVideoSizeChanged(size: VideoSize) {
                videoSize = if (size.width > 0 && size.height > 0) size.width to size.height else null
            }
        })
        applySubtitles()
    }

    private val launchGuard = LaunchGuard(context)
    private val loadMark = LoadCrashMark(object : LoadMarkStore {
        override fun set() = launchGuard.loadStarted()
        override fun clear(resetCount: Boolean) = launchGuard.loadEnded(resetCount)
        override fun resetCount() = launchGuard.resetUnfinishedLoads()
    })

    fun start() {
        // Once per process: an activity recreated mid-load must not count that load as unfinished.
        if (!launchRecorded) {
            launchRecorded = true
            launchGuard.recordLaunch()
        }
        // #338: closed on CHOOSE YOUR LIBRARIES last time, so the choice is still owed and nothing is scanned before it (AppState.resumeLibraryPickIfOwed).
        when (LibraryPicker.launchStep(signedIn, prefs.libraryPickOwed, askBeforeLoading = signedIn && launchGuard.shouldAskBeforeLoading())) {
            LibraryPicker.LaunchStep.SIGN_IN -> showPicker()
            LibraryPicker.LaunchStep.RESUME_PICK -> chooseLibrariesOrScan(resuming = true)
            LibraryPicker.LaunchStep.ASK_BEFORE_LOADING -> screen = Screen.UnfinishedLoads
            LibraryPicker.LaunchStep.LOAD -> loadLibrary()
        }
    }

    /** Signed in to a server: Jellyfin or Emby, or Plex by plex.tv or locally. */
    private val signedIn: Boolean get() = mbServer != null || prefs.plexSignedIn

    /** TRY AGAIN after two unfinished loads: the next load gets the full allowance again. */
    fun tryLoadingAgain() {
        launchGuard.resetUnfinishedLoads()
        loadLibrary()
    }

    /** The server named in START OVER's question. */
    val serverName: String get() = selectedServers.firstOrNull()?.name ?: ""

    /**
     * START OVER (AppState.startOver): stops the load, then signs out, so a library that won't
     * finish loading is never the only way forward.
     */
    fun startOver() {
        // signOut ends the load (endBackgroundWork), as it does for every other library change.
        Log.i(TAG, "START OVER")
        // A fresh start by choice: the loads that never finished (the question that led here) are forgotten.
        loadMark.startedOver()
        signOut()
    }

    // ── Sign-in ──────────────────────────────────────────────────────────

    /** The first connect screen: CONNECT TO PLEX, or Jellyfin or Emby. */
    fun showPicker(error: String? = null) {
        signInJob?.cancel()
        connectJob?.cancel()
        plexHelpToken = null
        screen = Screen.Connect(ConnectStep.Picker, error = error)
    }

    /** The plex.tv token while the server picker is open; saved only with the chosen servers. */
    private var pendingPlexToken: String? = null

    /** CONNECT TO PLEX: the plex.tv/link code. */
    fun signIn() {
        signInJob?.cancel()
        plexHelpToken = null
        track(AnalyticsEvent.ConnectStarted(AnalyticsBackend.PLEX, AnalyticsConnectMethod.PIN))
        screen = Screen.SignIn(null)
        signInJob = scope.launch {
            try {
                val pin = plex.createPin()
                screen = Screen.SignIn(pin)
                // Every 2 s for as long as plex.tv keeps the code (#284, PlexPinWait), by the clock.
                val waitMs = PlexPinWait.seconds(pin.expiresIn) * 1000
                val shownAt = SystemClock.elapsedRealtime()
                Log.i(TAG, "PLEX CODE waits ${waitMs / 1000} s (plex.tv says ${pin.expiresIn ?: "nothing"})")
                while (true) {
                    delay(PlexPinWait.POLL_MS)
                    val token = runCatching { plex.pollPin(pin) }.getOrNull()
                    if (token != null) {
                        runPlexDiscovery(token)
                        return@launch
                    }
                    // An approval on the last poll still counts; after it, a new code.
                    if (SystemClock.elapsedRealtime() - shownAt >= waitMs) break
                }
                Log.i(TAG, "PLEX CODE expired after ${(SystemClock.elapsedRealtime() - shownAt) / 1000} s; asking for a new one")
                track(AnalyticsEvent.ConnectCodeExpired(AnalyticsBackend.PLEX, AnalyticsConnectMethod.PIN))
                signIn()
            } catch (e: Exception) {
                Log.w(TAG, "Sign-in failed", e)
                track(AnalyticsEvent.ConnectFailed(AnalyticsBackend.PLEX, "plex_tv_unreachable"))
                screen = Screen.SignIn(null, "COULD NOT REACH PLEX.TV. CHECK YOUR CONNECTION")
            }
        }
    }

    /**
     * The servers the account reaches once the code is approved, or again from TRY AGAIN on the
     * "can't reach" screen. Nothing reachable keeps the token in memory and puts that screen up
     * (ConnectHelp); the analytics reasons are the same ones as before it.
     */
    private suspend fun runPlexDiscovery(token: String) {
        endBackgroundWork()
        mbServer = null
        screen = Screen.Loading("FINDING YOUR SERVERS")
        // Every reachable server, shared ones too, as the Apple TV finds them: with
        // more than one, the viewer picks (ServerPickerView).
        val servers = try {
            plex.discoverServers(token, includeShared = true)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Server discovery failed", e)
            nudgeLaunch = nudgeLaunch.copy(hadConnectError = true)
            plexDiscoveryFailed(token, ConnectHelp.Problem.PlexTVUnreachable, "server_discovery")
            return
        }
        // AppState.recoverPlexServersIfNeeded's words, now the screen's steps.
        if (servers.isEmpty()) {
            plexDiscoveryFailed(
                token,
                ConnectHelp.plexProblem(plex.lastServerCount, plex.lastOwnedCount),
                if (plex.lastServerCount == 0) "no_server" else "unreachable",
            )
            return
        }
        plexHelpToken = null
        Log.i(TAG, "SERVERS ${servers.size} reachable (${servers.count { it.owned }} owned)")
        track(AnalyticsEvent.ConnectCompleted(AnalyticsBackend.PLEX, servers.size))
        if (servers.size > 1) {
            // Held until the picker confirms, as the Apple TV does: the token is
            // saved together with the chosen servers.
            pendingPlexToken = token
            screen = Screen.ChooseServers(servers)
        } else {
            forgetFailuresUnlessShared(servers.map { ServerSharing.Ref(it.machineIdentifier, it.url) })
            prefs.saveAccountSignIn(token, servers)
            chooseLibrariesOrScan()
        }
    }

    private fun plexDiscoveryFailed(token: String, problem: ConnectHelp.Problem, reason: String) {
        track(AnalyticsEvent.ConnectFailed(AnalyticsBackend.PLEX, reason))
        plexHelpToken = token
        go(ConnectStep.Help(ConnectHelp.of(problem)))
    }

    /** The plex.tv token from a sign-in whose servers didn't answer, so TRY AGAIN needs no new code. Memory only; BACK and sign-out drop it. */
    private var plexHelpToken: String? = null

    /** TRY AGAIN on the "can't reach" screen: Plex looks for the servers again; Jellyfin and Emby check the address again. A new connect attempt, counted as before. */
    fun retryHelp() {
        val help = connect?.step as? ConnectStep.Help ?: return
        val problem = help.help.problem
        if (problem is ConnectHelp.Problem.ServerUnreachable) {
            checkServer(help.kind ?: return, problem.address, help.label)
            return
        }
        val token = plexHelpToken ?: return
        signInJob?.cancel()
        track(AnalyticsEvent.ConnectStarted(AnalyticsBackend.PLEX, AnalyticsConnectMethod.PIN))
        signInJob = scope.launch { runPlexDiscovery(token) }
    }

    /** BACK on that screen: Plex to the picker, Jellyfin and Emby to the address, filled in, to fix it. */
    private fun helpBack(help: ConnectStep.Help) {
        val problem = help.help.problem
        if (problem is ConnectHelp.Problem.ServerUnreachable && help.kind != null) {
            lastAddress = problem.address
            typeAddress(help.kind)
        } else showPicker()
    }

    // ── LOCAL SERVER (NO PLEX.TV), I-057 ─────────────────────────────────

    /** LOCAL SERVER (NO PLEX.TV) on the Plex code screen: the code is dropped and the address screen opens. */
    fun typeLocalPlexAddress() {
        signInJob?.cancel()
        connectJob?.cancel()
        go(ConnectStep.LocalPlex())
    }

    /**
     * CONNECT on the address screen (the Apple TV's `connectLocalPlex`): the address with Plex's port added when none was typed, its /identity,
     * then its libraries with no token; signed in with an empty token and the "no plex.tv" flag saved. Nothing here asks plex.tv.
     */
    fun connectLocalPlex(raw: String) {
        lastAddress = raw
        val urls = PlexLocal.candidates(raw)
        if (urls.isEmpty()) {
            go(ConnectStep.LocalPlex(), message = "Type your Plex server's address.")
            return
        }
        connectJob?.cancel()
        go(ConnectStep.LocalPlex(checking = true))
        connectJob = scope.launch {
            var last: Throwable? = null
            for (url in urls) {
                try {
                    val found = plex.checkLocalServer(url)
                    Log.i(TAG, "LOCAL PLEX \"${found.name}\" answered at $url with no sign-in")
                    finishLocalPlexSignIn(PlexServer(found.name, found.machineIdentifier.ifEmpty { url }, url, token = ""))
                    return@launch
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (e: PlexClient.PlexUnauthorizedException) {
                    Log.i(TAG, "LOCAL PLEX $url wants a sign-in (HTTP ${e.code})")
                    go(ConnectStep.LocalPlex(), message = PlexLocal.NEEDS_AUTH_MESSAGE)
                    return@launch
                } catch (e: Exception) {
                    last = e
                }
            }
            Log.w(TAG, "Local Plex not reachable", last)
            go(
                ConnectStep.LocalPlex(),
                message = if (last is PlexClient.NotPlexException) "That address answered, but not as a Plex server. Check the address and port (Plex uses 32400)."
                else unreachableMessage(last ?: java.io.IOException(), "Plex"),
            )
        }
    }

    private fun finishLocalPlexSignIn(server: PlexServer) {
        endBackgroundWork()
        mbServer = null
        forgetFailuresUnlessShared(listOf(ServerSharing.Ref(server.machineIdentifier, server.url)))
        prefs.saveLocalPlexSignIn(server)
        chooseLibrariesOrScan()
    }

    // ── Demo mode (AppState.enterDemoMode) ───────────────────────────────

    /**
     * Demo mode: the Apple TV's five sample channels, no account and no server. Every channel
     * plays Apple's public sample stream. Not saved, as on the Apple TV: the next launch is the
     * sign-in screen again, and DISCONNECT leaves it.
     */
    var demoMode by mutableStateOf(false)
        private set
    private var demoJob: Job? = null
    /** When the block the clip stands in for ends, unix seconds (demoBlockEnd). */
    private var demoBlockEndSec = 0.0

    fun enterDemoMode() {
        signInJob?.cancel()
        connectJob?.cancel()
        plexHelpToken = null
        Log.i(TAG, "DEMO MODE")
        demoMode = true
        Analytics.setDemoMode(true)
        playback.demo = true
        screen = Screen.Loading("")
        scope.launch {
            val (config, _) = channelData.await()
            bundles = config.bundles
            val l = withContext(Dispatchers.Default) {
                Lineup(config, null, DailyManifest(ZoneId.systemDefault(), manifestStore), DemoData.SERVER_KEY).apply {
                    watershed = prefs.watershed
                    episodeOrder = prefs.episodeOrder
                    airFixed(DemoData.channels())
                    rebuildSchedules()
                }
            }
            show(l)
        }
        // demoScheduleTick: the clip's length has nothing to do with the schedule, so the clock
        // says when a block ends and the next programme starts.
        demoJob?.cancel()
        demoJob = scope.launch {
            while (isActive) {
                delay(1000)
                val ch = channel ?: continue
                if (item != null && failure == null && System.currentTimeMillis() / 1000.0 >= demoBlockEndSec) {
                    Log.i(TAG, "DEMO: block ended at the clock, moving to the next programme")
                    play(lineup?.tune(ch))
                }
            }
        }
    }

    private fun leaveDemoMode() {
        if (!demoMode) return
        demoJob?.cancel()
        demoMode = false
        Analytics.setDemoMode(false)
        playback.demo = false
    }

    fun signOut() {
        HomeRowWorker.cancel(context)
        HomeRow.clear(context)
        track(AnalyticsEvent.SettingChanged("disconnect", "tapped"))
        flushWatch()
        endBackgroundWork()
        closeSettings()
        stopDailyRefresh()
        playback.stop()
        leaveDemoMode()
        prefs.signOut()
        // The failures were about the server just left (#289, the Apple TV's PlaybackDiagnostics.clear()).
        forgetPlaybackFailures()
        mbServer = null
        libraryStore.clear()
        sectionStore.clear()
        lineup?.release()
        lineup = null
        guideLoad = null
        showPicker()
    }

    // ── Jellyfin and Emby sign-in (SettingsView.swift and SignInFlow) ────

    private var connectJob: Job? = null
    private val connect get() = screen as? Screen.Connect

    /** What was typed last, so a wrong address or password needn't be typed again in full. */
    var lastAddress = ""
    var lastUsername = ""

    /** Back on a connect screen goes one step back; on the picker it leaves the app. */
    val connectCanGoBack get() = screen is Screen.SignIn || (connect != null && connect?.step != ConnectStep.Picker)

    fun connectBack() {
        when (val step = connect?.step) {
            null -> if (screen is Screen.SignIn) { track(AnalyticsEvent.ConnectCancelled(AnalyticsBackend.PLEX, AnalyticsConnectMethod.PIN)); showPicker() }
            ConnectStep.Picker -> {}
            is ConnectStep.Find -> showPicker()
            is ConnectStep.TypeAddress -> backToFind(step.kind)
            is ConnectStep.Checking -> backToFind(step.kind)
            is ConnectStep.SignIn -> backToFind(step.server.kind)
            is ConnectStep.QuickConnect -> backToFind(step.server.kind)
            is ConnectStep.SigningIn -> usePassword(step.server)
            // Back from the local address goes to the Plex code again.
            is ConnectStep.LocalPlex -> signIn()
            is ConnectStep.Help -> helpBack(step)
        }
    }

    private fun go(step: ConnectStep, message: String? = null, error: String? = null) {
        screen = Screen.Connect(step, message, error)
    }

    /** JELLYFIN on the picker: the find screen, already searching. */
    fun connectTo(kind: String) {
        go(ConnectStep.Find(kind))
        findServers(kind)
    }

    /** FIND MY SERVER, or SEARCH AGAIN. One answer goes straight to it. */
    fun findServers(kind: String) {
        connectJob?.cancel()
        go(ConnectStep.Find(kind, Discovery.Searching))
        connectJob = scope.launch {
            val found = mediaBrowser.discover(kind)
            when (found.size) {
                0 -> go(ConnectStep.Find(kind, Discovery.NothingFound))
                1 -> checkServer(kind, found[0].address, found[0].name)
                else -> go(ConnectStep.Find(kind, Discovery.Several(found)))
            }
        }
    }

    fun typeAddress(kind: String) {
        connectJob?.cancel()
        go(ConnectStep.TypeAddress(kind))
    }

    /**
     * Who is at this address, then the shortest way in it allows (SettingsView.checkServer and
     * open). A failure says why on the screen the check started from.
     */
    fun checkServer(kind: String, address: String, label: String) {
        val trimmed = address.trim()
        if (trimmed.isEmpty()) return
        connectJob?.cancel()
        val from = ConnectStep.afterNotAServer(connect?.step, kind)
        // TRY AGAIN checks the address again: the address screen shows it filled in, to fix.
        if (connect?.step is ConnectStep.Help) lastAddress = trimmed
        go(ConnectStep.Checking(kind, label))
        connectJob = scope.launch {
            val server = try {
                mediaBrowser.check(trimmed)
            } catch (e: java.io.IOException) {
                // Nothing answered: the steps to check, not one line (a wrong kind of answer, below, stays a line).
                val backend = MediaBrowserClient.displayName(kind)
                go(ConnectStep.Help(ConnectHelp.of(ConnectHelp.Problem.ServerUnreachable(backend, unreachableMessage(e, backend), trimmed)), kind, label))
                return@launch
            }
            if (server == null) {
                go(from, message = "That address answered, but it isn't a Jellyfin or Emby server. Check the port (both use 8096 unless you changed it).")
                return@launch
            }
            val switched = if (server.kind != kind) MediaBrowserClient.displayName(server.kind).let { "That address is a $it server, so this is a $it sign-in." } else null
            go(ConnectStep.SignIn(server), message = switched)
            if (server.prefersQuickConnect) startQuickConnect(server)
        }
    }

    /** CANCEL while checking, or BACK: the find screen for this kind. */
    fun backToFind(kind: String) {
        connectJob?.cancel()
        go(ConnectStep.Find(kind))
    }

    /** USE QUICK CONNECT: a code to approve in Jellyfin, polled every 2 s for 5 minutes. */
    fun startQuickConnect(server: CheckedServer) {
        connectJob?.cancel()
        track(AnalyticsEvent.ConnectStarted((if (server.kind == "emby") AnalyticsBackend.EMBY else AnalyticsBackend.JELLYFIN), AnalyticsConnectMethod.QUICK_CONNECT))
        val message = connect?.message
        go(ConnectStep.QuickConnect(server, null), message)
        connectJob = scope.launch {
            val qc = try {
                mediaBrowser.quickConnectInitiate(server)
            } catch (e: Exception) {
                Log.w(TAG, "Quick Connect failed to start", e)
                track(AnalyticsEvent.ConnectFailed((if (server.kind == "emby") AnalyticsBackend.EMBY else AnalyticsBackend.JELLYFIN), "quick_connect_failed"))
                go(ConnectStep.SignIn(server), message, error = quickConnectFailure(e))
                return@launch
            }
            go(ConnectStep.QuickConnect(server, qc.code), message)
            repeat(150) {
                delay(2000)
                if (mediaBrowser.quickConnectApproved(server, qc)) {
                    val signedIn = runCatching { mediaBrowser.quickConnectSignIn(server, qc) }.getOrNull()
                    if (signedIn != null) finishSignIn(signedIn)
                    else go(ConnectStep.SignIn(server), message, error = "Could not start Quick Connect. Check the server address, or sign in with your password.")
                    return@launch
                }
            }
            track(AnalyticsEvent.ConnectCodeExpired((if (server.kind == "emby") AnalyticsBackend.EMBY else AnalyticsBackend.JELLYFIN), AnalyticsConnectMethod.QUICK_CONNECT))
            go(ConnectStep.SignIn(server), message, error = "The code expired. Press USE QUICK CONNECT for a new one, or sign in with your password.")
        }
    }

    /** SIGN IN WITH A PASSWORD, or CANCEL while signing in. */
    fun usePassword(server: CheckedServer) {
        connectJob?.cancel()
        go(ConnectStep.SignIn(server), connect?.message)
    }

    /** SIGN IN, or a user tile with no password. */
    fun signInWithPassword(server: CheckedServer, username: String, password: String) {
        if (username.isBlank()) {
            go(ConnectStep.SignIn(server), connect?.message, error = "Enter your ${MediaBrowserClient.displayName(server.kind)} username.")
            return
        }
        connectJob?.cancel()
        val message = connect?.message
        track(AnalyticsEvent.ConnectStarted((if (server.kind == "emby") AnalyticsBackend.EMBY else AnalyticsBackend.JELLYFIN), AnalyticsConnectMethod.PASSWORD))
        go(ConnectStep.SigningIn(server), message)
        connectJob = scope.launch {
            try {
                val signedIn = mediaBrowser.signIn(server, username.trim(), password)
                if (signedIn == null) { track(AnalyticsEvent.ConnectFailed((if (server.kind == "emby") AnalyticsBackend.EMBY else AnalyticsBackend.JELLYFIN), "incorrect_login")); go(ConnectStep.SignIn(server), message, error = "Incorrect username or password.") }
                else finishSignIn(signedIn)
            } catch (e: Exception) {
                Log.w(TAG, "Sign-in failed", e)
                track(AnalyticsEvent.ConnectFailed((if (server.kind == "emby") AnalyticsBackend.EMBY else AnalyticsBackend.JELLYFIN), "unreachable"))
                go(ConnectStep.SignIn(server), message, error = unreachableMessage(e, MediaBrowserClient.displayName(server.kind)))
            }
        }
    }

    private fun finishSignIn(server: MediaBrowserServer) {
        endBackgroundWork()
        track(AnalyticsEvent.ConnectCompleted((if (server.kind == "emby") AnalyticsBackend.EMBY else AnalyticsBackend.JELLYFIN), 1))
        forgetFailuresUnlessShared(listOf(ServerSharing.Ref(server.serverId, server.url)))
        prefs.signOut()
        libraryStore.clear()
        mbServer = server
        chooseLibrariesOrScan()
    }

    // ── Libraries (library selection: AppState+Auth.swift, I-054) ────────

    /** The libraries switched off, as LibrarySection ids. A library never seen before is on. */
    /** Whether a library is scanned: one switched off isn't, and a hidden Jellyfin library is only while the viewer has switched it on (N-016). */
    fun isSectionOn(section: LibrarySection) = LibraryPicker.isOn(section, pickerState)

    var deselectedSections by mutableStateOf(prefs.deselectedSections)
        private set

    /** The hidden Jellyfin libraries switched on: each has its own row, off until switched on (N-016). */
    var includedHidden by mutableStateOf(prefs.includedHiddenSections)
        private set

    private val pickerState get() = LibraryPicker.State(deselectedSections, includedHidden)

    private fun saveChoices(state: LibraryPicker.State) {
        deselectedSections = state.off
        includedHidden = state.includedHidden
        prefs.deselectedSections = state.off
        prefs.includedHiddenSections = state.includedHidden
    }

    /** Every library on the servers in use, for Settings' LIBRARIES list. */
    var availableSections: List<LibrarySection> by mutableStateOf(emptyList())
        private set

    private suspend fun loadAllSections(): List<LibrarySection> {
        mbServer?.let { mb ->
            val listing = runCatching { mediaBrowser.listing(mb, selectedServers.first().machineIdentifier, askHidden = mb.kind == "jellyfin") }.getOrNull()
            // The old single switch carries over once the hidden libraries are known (N-016).
            if (listing != null) carryOverHiddenSwitch(mb, listing)
            return listing?.sections ?: emptyList()
        }
        val library = PlexLibrary(plex)
        return prefs.servers.flatMap { server -> runCatching { library.sections(server) }.getOrDefault(emptyList()) }
    }

    /**
     * presentLibrarySelectionOrScan: the step after sign-in. Every library starts on again for
     * this sign-in; with more than one, the viewer can leave some out before the first scan
     * touches them. One library (or none readable: the scan reports its own error) scans at once.
     */
    private fun chooseLibrariesOrScan(resuming: Boolean = false) {
        // Owed from here (#338): the sign-in is already saved, so a launch before the choice is made must come back to this step.
        prefs.libraryPickOwed = true
        // Every sign-in starts again (N-016 rule 9): every library on, every hidden one off, and the old single hidden switch gone.
        saveChoices(LibraryPicker.afterSignIn())
        prefs.clearLegacyHiddenSwitch()
        screen = Screen.Loading("READING YOUR ${backendName.uppercase()} LIBRARY")
        scope.launch {
            val sections = loadAllSections()
            // A disconnect while the libraries were being read: nothing is signed in to choose for.
            if (!signedIn) return@launch
            availableSections = sections
            // Still owed while the picker is offered; cleared when there is nothing to choose, unless a relaunch could not list any library.
            prefs.libraryPickOwed = LibraryPicker.pickStillOwed(sections, resuming)
            Log.i(TAG, "LIBRARIES ${sections.size} on ${selectedServers.size} server(s)")
            // Offered only when there is something to choose: more than one library, or a hidden one (it starts off) (N-016 rule 8).
            if (LibraryPicker.offersPicker(sections)) screen = Screen.ChooseLibraries(sections) else loadLibrary()
        }
    }

    /** CONTINUE on the server picker (confirmServerSelection): the chosen servers, then the libraries. */
    fun confirmServers(chosen: Set<String>) {
        val servers = (screen as? Screen.ChooseServers)?.servers ?: return
        val token = pendingPlexToken ?: return
        val picked = servers.filter { it.machineIdentifier in chosen }
        if (picked.isEmpty()) return
        Log.i(TAG, "SERVERS ${picked.size} of ${servers.size} chosen")
        track(AnalyticsEvent.ConnectServerPickerConfirmed(AnalyticsBackend.PLEX, picked.size))
        pendingPlexToken = null
        forgetFailuresUnlessShared(picked.map { ServerSharing.Ref(it.machineIdentifier, it.url) })
        prefs.saveAccountSignIn(token, picked)
        chooseLibrariesOrScan()
    }

    /** CONTINUE on the library-selection screen: the ones left off are never scanned. */
    fun confirmLibraries(included: Set<String>) {
        val sections = (screen as? Screen.ChooseLibraries)?.sections ?: return
        if (included.isEmpty()) return
        saveChoices(LibraryPicker.withOn(sections, included))
        prefs.libraryPickOwed = false
        Log.i(TAG, "LIBRARIES ${included.size} of ${sections.size} included")
        track(AnalyticsEvent.ConnectLibrarySelectionConfirmed(analyticsBackend, sections.size, sections.size - included.size))
        loadLibrary()
    }

    val enabledSectionCount get() = availableSections.count { isSectionOn(it) }

    /** A LIBRARIES row in Settings, as toggleServer: never the last one on; the library is then read again. */
    fun toggleLibrarySection(section: LibrarySection) {
        if (loadingLibrary || refreshing) return
        val on = isSectionOn(section)
        if (on && enabledSectionCount <= 1) return
        val toggled = LibraryPicker.toggled(section, pickerState)
        // The saved guide goes before the new choice is saved: a process death in between must not leave the old guide next to the new choice.
        libraryStore.clear()
        saveChoices(toggled)
        track(AnalyticsEvent.SettingChanged("library_section", (!on).toString()))
        prefs.gapStreak = null
        playback.stop()
        loadLibrary(afterSwitch = true)
    }

    private fun refreshSections() {
        scope.launch { loadAllSections().takeIf { it.isNotEmpty() }?.let { availableSections = it } }
    }

    /** AppState.serverUnreachableMessage, for the errors the JVM gives. */
    private fun unreachableMessage(e: Throwable, backend: String): String = when (e) {
        is java.net.UnknownHostException -> "Could not find that host. Check the address."
        is java.net.ConnectException -> "Nothing answered at that address and port. Check the port (Jellyfin and Emby default to 8096)."
        is java.net.SocketTimeoutException, is java.io.InterruptedIOException -> "The $backend server took too long to answer. Check the address, or that the TV can reach it."
        is javax.net.ssl.SSLException -> "The server's HTTPS certificate is not trusted by this TV."
        else -> "Could not reach the $backend server. Check the address."
    }

    /** AppState.quickConnectFailureMessage. */
    private fun quickConnectFailure(e: Throwable): String = when {
        e is MediaBrowserHttpException && e.code == 401 ->
            "Quick Connect is off on this server. Turn it on in Jellyfin (Dashboard, then General), or sign in with your password."
        e is MediaBrowserHttpException && e.code == 404 -> "That address answered, but it isn't Jellyfin. Check the address and port (Jellyfin uses 8096)."
        e is java.io.IOException && e !is MediaBrowserHttpException -> unreachableMessage(e, "Jellyfin")
        else -> "Could not start Quick Connect. Check the server address, or sign in with your password."
    }

    // ── Settings (SettingsContainerView: a rail of categories, a pane of rows) ──

    /** Settings, over the tuner. The picture plays on, muted, as on the Apple TV. */
    var settingsOpen by mutableStateOf(false)
        private set
    /** A picker page over Settings: "stream_quality", "sub_lang" or "audio_lang". */
    var settingsPicker: String? by mutableStateOf(null)

    /** The category the pane shows. It follows focus on the rail, with no press. */
    var settingsCategory by mutableStateOf(SettingsCategory.PLAYBACK)
    /** The CHANNELS & BUNDLES sub-page on show: "packages", "missing", "franchises", "collections", "weather", or null for its list. */
    var channelsPage: String? by mutableStateOf(null)
    /** Whether focus is on the rail (true) or in the pane's rows. Set by the rail's rows. */
    var settingsOnRail by mutableStateOf(true)
    /** Asks the screen to put focus on the rail's selected category, or on a pane row. */
    var railFocusTick by mutableStateOf(0)
        private set
    var paneFocusTick by mutableStateOf(0)
        private set
    /**
     * Set while the pane swaps one sub-page for another. The row that had focus goes away, and
     * Compose drops focus on the first thing it finds, a rail row; that must not switch the
     * category. Cleared when the new page's row takes focus.
     */
    var paneSwapping = false

    /** The last pane tick the pane acted on. Different from `paneFocusTick`: a pane row is waiting for focus. */
    var paneTickHandled = 0

    /** The pane row to focus at the next pane tick; null is the first row. */
    var paneFocusKey: String? = null
        private set

    fun openSettings() {
        settingsOpen = true
        settingsPicker = null
        settingsCategory = SettingsCategory.PLAYBACK
        channelsPage = null
        settingsOnRail = true
        paneSwapping = false
        paneTickHandled = paneFocusTick
        playback.player.volume = 0f
        weather.mute(true)
        refreshServers()
        refreshSections()
    }

    fun closeSettings() {
        settingsOpen = false
        // Back from Settings, the guide gets the full timeout again (#290), as on the Apple TV.
        noteRemoteActivity()
        settingsPicker = null
        playback.player.volume = 1f
        weather.mute(false)
    }

    /** Right or OK on the rail, or a link row: focus a pane row (`key`), or its first. */
    fun focusPane(key: String? = null) {
        paneSwapping = true
        paneFocusKey = key
        paneFocusTick++
    }

    /** Left from the rows: back to the selected category, not whichever is level with the row. */
    fun focusRail() {
        railFocusTick++
    }

    /** A link row on CHANNELS & BUNDLES: the sub-page, focus on its first row. */
    fun openChannelsPage(page: String) {
        paneSwapping = true
        channelsPage = page
        focusPane()
    }

    /**
     * Back in Settings, one step at a time: a picker closes; a sub-page goes up to the page
     * that opened it, focus on the row that did; the rows give focus to the rail; the rail
     * closes Settings. False when Settings closed, so the caller can put focus on the guide.
     */
    fun settingsBack(): Boolean {
        when {
            // The picker's row is keyed by the picker's own name.
            settingsPicker != null -> { val row = settingsPicker; settingsPicker = null; focusPane(row) }
            !settingsOnRail && channelsPage == "missing" -> { paneSwapping = true; channelsPage = "packages"; focusPane("channels_missing") }
            !settingsOnRail && channelsPage == "packages" -> { paneSwapping = true; channelsPage = null; focusPane("channels_packages") }
            !settingsOnRail && channelsPage == "franchises" -> { paneSwapping = true; channelsPage = null; focusPane("channels_franchises") }
            !settingsOnRail && channelsPage == "weather" -> { paneSwapping = true; channelsPage = null; focusPane("channels_weather") }
            !settingsOnRail && channelsPage == "collections" -> { paneSwapping = true; channelsPage = null; focusPane("channels_collections") }
            !settingsOnRail -> focusRail()
            else -> { closeSettings(); return false }
        }
        return true
    }

    /** Every package in channels.json, in its order. */
    var bundles: List<ChannelConfig.Bundle> by mutableStateOf(emptyList())
        private set

    /** CHANNEL PACKAGES: the packages on, and the ones whose channels are being built. */
    var enabledBundles by mutableStateOf(prefs.enabledBundles)
        private set
    var buildingBundles by mutableStateOf(emptySet<String>())
        private set

    /** As AppState.toggleBundle: the last package on can't be switched off. */
    fun toggleBundle(id: String) {
        // Demo mode's channels belong to no package; a switch here would only change the saved choice.
        if (demoMode) return
        val l = lineup ?: return
        val on = id in enabledBundles
        if (on && enabledBundles.size <= 1) return
        val next = if (on) enabledBundles - id else enabledBundles + id
        enabledBundles = next
        prefs.enabledBundles = next
        track(AnalyticsEvent.SettingChanged("bundle:$id", (!on).toString()))
        if (!on) buildingBundles = buildingBundles + id
        scope.launch {
            withContext(Dispatchers.Default) {
                l.setBundles(next)
                l.rebuildSchedules()
            }
            buildingBundles = buildingBundles - id
            // The channel on keeps playing even if its package went; the guide just no longer lists it.
            scheduleTick++
            // From NO CHANNELS FOUND, a package with content brings the guide up.
            if (screen == Screen.NoChannels && l.channels.isNotEmpty()) {
                closeSettings()
                show(l)
            }
        }
    }

    // ── The seasonal invite (AppState+Channels.swift) ────────────────────

    /** Bumped when an invite is answered: the answer lives in Prefs, which Compose can't see. */
    private var seasonalRevision by mutableIntStateOf(0)

    /**
     * The seasonal package the invite above channel one offers, or null (seasonalBundleOnOffer).
     * Read with the minute's tick, so a season starting at midnight shows its invite then.
     * Seasonal packages are never switched on for anyone: only YES, TURN IT ON does that.
     */
    val seasonalOffer: ChannelConfig.Bundle?
        get() {
            seasonalRevision
            scheduleTick
            if (demoMode) return null
            val now = LocalDateTime.now()
            return Season.bundleToOffer(bundles, enabledBundles, now) { Season.isSilenced(it, now, prefs::flag) }
        }

    /**
     * The viewer's answer (answerSeasonalPrompt). YES switches the package on, and it stays on
     * until switched off; NOT THIS YEAR is quiet until the season ends; DON'T ASK AGAIN is for good.
     */
    fun answerSeasonalPrompt(answer: Season.Answer, bundle: ChannelConfig.Bundle) {
        val turnOn = Season.record(answer, bundle.id, LocalDateTime.now(), prefs::setFlag)
        Log.i(TAG, "SEASONAL INVITE ${bundle.id}: $answer")
        seasonalRevision++
        if (turnOn && bundle.id !in enabledBundles) toggleBundle(bundle.id)
    }

    // ── Franchises and collections (AppState+Franchises.swift) ──────────

    /** A row's switch in the franchise list: a classic or a found franchise, by stable id. */
    fun toggleFranchiseRow(row: FranchiseLineup.Row) {
        val on = !row.enabled
        prefs.enabledFranchises = if (on) prefs.enabledFranchises + row.id else prefs.enabledFranchises - row.id
        prefs.disabledFranchises = if (on) prefs.disabledFranchises - row.id else prefs.disabledFranchises + row.id
        prefs.frozenFranchises = prefs.frozenFranchises - row.id
        applyFranchiseChoices()
    }

    /**
     * ADD ALL / REMOVE ALL (setAllFranchises): every classic, found franchise and franchise
     * collection in the list, as one choice.
     */
    fun setAllFranchises(on: Boolean) {
        val f = lineup?.franchises ?: return
        val rowIds = f.rows.map { it.id }.toSet()
        val collectionIds = f.candidates.filter { it.category == CollectionCategory.FRANCHISES && it.foldedInto == null }.map { it.id }.toSet()
        prefs.enabledFranchises = if (on) prefs.enabledFranchises + rowIds else prefs.enabledFranchises - rowIds
        prefs.disabledFranchises = if (on) prefs.disabledFranchises - rowIds else prefs.disabledFranchises + rowIds
        prefs.frozenFranchises = prefs.frozenFranchises - rowIds
        prefs.enabledCollections = if (on) prefs.enabledCollections + collectionIds else prefs.enabledCollections - collectionIds
        applyFranchiseChoices()
    }

    /** A server collection's switch, under FRANCHISES or MY COLLECTIONS. Every collection starts off. */
    fun toggleCollection(id: String) {
        val now = prefs.enabledCollections
        prefs.enabledCollections = if (id in now) now - id else now + id
        applyFranchiseChoices()
    }

    /** The franchise step again with the new choices, then the guide (rebuildLineupAfterBundleChange). */
    private fun applyFranchiseChoices() {
        val l = lineup ?: return
        val choices = franchiseChoices()
        scope.launch {
            withContext(Dispatchers.Default) {
                l.setFranchiseChoices(choices, enabledBundles)
                l.rebuildSchedules()
            }
            scheduleTick++
            franchiseTick++
        }
    }

    /** Bumped when the franchise list or the collections change, so Settings reads them again. */
    var franchiseTick by mutableStateOf(0)
        private set

    /** SERVERS: every server the account can reach, plus any switched on that didn't answer this time. */
    var availableServers: List<PlexServer> by mutableStateOf(emptyList())
        private set
    /** On Jellyfin and Emby, the one server signed in to, shown as the Apple TV does: a single row with no switch. */
    val selectedServers: List<PlexServer>
        get() = mbServer?.let { listOf(PlexServer(it.name, "${it.serverId}/${it.userId}", it.url, it.token)) } ?: prefs.servers
    val serversForSettings: List<PlexServer>
        get() = (availableServers + selectedServers).distinctBy { it.machineIdentifier }

    private fun refreshServers() {
        // A local server with no plex.tv sign-in has nothing to ask plex.tv about (I-057).
        if (mbServer != null || !PlexLocal.asksPlexTv(prefs.plexNoPlexTv)) return
        val token = prefs.plexToken ?: return
        scope.launch {
            availableServers = runCatching { plex.discoverServers(token, includeShared = true) }.getOrDefault(availableServers)
        }
    }

    /** Switches a server's library in or out of the lineup; the last one stays. The library is then read again. */
    fun toggleServer(server: PlexServer) {
        if (loadingLibrary || refreshing || mbServer != null) return
        val current = prefs.servers
        val included = current.any { it.machineIdentifier == server.machineIdentifier }
        if (included && current.size <= 1) return
        prefs.servers = if (included) current.filterNot { it.machineIdentifier == server.machineIdentifier } else current + server
        // Another set of servers is another library: the counts of what failed on the one before are not carried over (GapStreak).
        prefs.gapStreak = null
        // Settings stays open: the progress shows on this page (SettingsLoadStatus), and the guide shows its own block if the viewer leaves.
        playback.stop()
        loadLibrary(afterSwitch = true)
    }

    /** RESCAN LIBRARY: read every server again behind the guide, as the launch refresh does. */
    fun rescanLibrary() {
        // Demo mode is fully bundled: never the network (loadLibrary's isDemoMode return).
        if (demoMode || loadingLibrary || refreshing) return
        track(AnalyticsEvent.SettingChanged("rescan", "tapped"))
        // The viewer asked: a server that now has nothing is taken as empty (the guide goes to NO CHANNELS), not kept as a failed read.
        refreshInBackground(selectedServers, scannedItems, emptyIsRight = true)
    }

    /** What the app holds, enrichment attached, for the RESCAN LIBRARY row (LibraryDiagnostics.summary). */
    var libraryItems: List<MediaItem> = emptyList()
        private set

    /** The same items as the servers gave them, before enrichment: what a refresh compares and saves. */
    private var scannedItems: List<MediaItem> = emptyList()

    /** The servers' collections, read with the library (CollectionScan). */
    private var serverCollections: List<ServerCollection> = emptyList()

    /** The franchise and collection switches, as Prefs keeps them. */
    private fun franchiseChoices() = Lineup.FranchiseChoices(prefs.enabledFranchises, prefs.disabledFranchises, prefs.enabledCollections, prefs.frozenFranchises)

    /**
     * What a build before I-165 saved under a server's address is put under the server's id, so it follows the server: the collections the
     * viewer switched on ("http://192.168.1.5:32400:123") and the music video rows ("<address>#<ratingKey>"). An address is read as the
     * server it was when the saved guide was written (its header, [LibraryStore.legacyAddressKeys], which is why this runs before that
     * copy is written over), then as the server that has that address now; an address found in neither stays as it is and switches
     * nothing on. Idempotent: what is already under a server key is left alone.
     */
    private fun carryAddressKeyedState(servers: List<PlexServer>) {
        val on = prefs.enabledCollections
        val rows = music.first.cache.keys.any { '#' in it }
        if (on.none { "://" in it } && !rows) return
        val current = servers.map { ServerIds.Current(ServerIds.idOf(it.machineIdentifier).orEmpty(), it.url, it.token) }
        val byAddress = ServerIds.keyByAddress(current, libraryStore.legacyAddressKeys())
        val carried = ServerIds.migrateCollectionIds(on, byAddress)
        if (carried != on) prefs.enabledCollections = carried
        if (rows && music.first.carryAddressKeys(byAddress)) music.second.save(music.first.cache)
    }

    /**
     * Each server's collections (scanCollections): Plex's from its movie and TV sections, a
     * Jellyfin or Emby server's BoxSets. A server that fails gives none and the rest go on.
     */
    private suspend fun readCollections(servers: List<PlexServer>): List<ServerCollection> {
        val t0 = SystemClock.elapsedRealtime()
        val out = mbServer?.let { mb -> runCatching { mediaBrowser.collections(mb) }.onFailure { Log.w(TAG, "Collections failed", it) }.getOrDefault(emptyList()) }
            ?: servers.flatMap { server -> runCatching { plex.collections(server) { key -> LibrarySection.storageKey(server.machineIdentifier, key) !in deselectedSections } }.onFailure { Log.w(TAG, "Collections on ${server.name} failed", it) }.getOrDefault(emptyList()) }
        Log.i(TAG, "COLLECTIONS ${out.size} read in ${SystemClock.elapsedRealtime() - t0} ms")
        return out
    }
    var libraryUpdatedMs: Long? by mutableStateOf(null)
        private set
    private var loadingLibrary = false

    fun librarySummary(): String {
        val items = libraryItems
        if (items.isEmpty()) return "No titles loaded. The scan came back empty."
        val fmt = java.text.NumberFormat.getIntegerInstance()
        fun pct(n: Int) = Math.round(n * 100.0 / items.size).toInt()
        val movies = items.count { it.type == "movie" }
        val episodes = items.filter { it.type == "episode" }
        val parts = mutableListOf("${fmt.format(items.size)} titles")
        if (movies > 0) parts += "${fmt.format(movies)} movies"
        if (episodes.isNotEmpty()) parts += "${fmt.format(episodes.size)} episodes from ${fmt.format(episodes.map { it.title }.toSet().size)} shows"
        parts += "${pct(items.count { it.genres.isNotEmpty() })}% with genres"
        parts += "${pct(items.count { it.tmdbID != null })}% matched to TMDB"
        return parts.joinToString(" \u00B7 ")
    }

    /** SUBTITLES: off, then foreign audio only, then always, then off again (cycleSubtitleMode). */
    fun cycleSubtitleMode() {
        when {
            subtitlesInFullScreen -> {
                subtitlesInFullScreen = false
                autoSubtitles = false
            }
            autoSubtitles -> subtitlesInFullScreen = true
            else -> autoSubtitles = true
        }
        prefs.subtitlesInFullScreen = subtitlesInFullScreen
        prefs.autoSubtitles = autoSubtitles
        applySubtitles()
        track(AnalyticsEvent.SettingChanged("subtitles_fullscreen", subtitlesInFullScreen.toString()))
    }

    val versionLabel: String = context.packageManager.getPackageInfo(context.packageName, 0).let {
        "VERSION ${it.versionName} (${androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(it)})"
    }

    // ── The library and the lineup ───────────────────────────────────────

    /**
     * Opens on the library saved at the last load when there is one, so the guide is up in
     * seconds, then reads the servers again behind it and swaps the lineup in only if the
     * library changed: the Roku port's start-up. With nothing saved, the first read happens
     * in front of a loading screen.
     */

    /** `afterSwitch`: the load follows a server or library switch in Settings, so the empty guide says the guide is changing. */
    private fun loadLibrary(afterSwitch: Boolean = false) {
        endBackgroundWork()
        // A guide is up behind this load (a switch from Settings): the read shows in the guide's empty area, not on a full screen.
        val inGuide = screen == Screen.Watching
        loadingLibrary = true
        val loadStartedAt = SystemClock.elapsedRealtime()
        track(AnalyticsEvent.LibraryLoadStarted(background = inGuide, firstLoad = !prefs.initialLoadComplete))
        loadPass.start { current ->
            // Set until the load ends any way the process lives to see (LaunchGuard).
            loadMark.loadStarted()
            var fullLoad = false
            try {
                val servers = selectedServers
                val t0 = SystemClock.elapsedRealtime()
                // The music cache is a plain map the lookups write and save: a pass ended by this load may still be inside one of those
                // writes, so the carry waits until it has really stopped (cancelling does not wait).
                musicPass.stopped()
                val saved = withContext(Dispatchers.IO) { carryAddressKeyedState(servers); libraryStore.load(servers) }
                // Signed out or switched while the saved library was read: nothing of it is held or shown.
                if (!current()) return@start
                if (saved != null) {
                    Log.i(TAG, "SAVED LIBRARY ${saved.items.size} items and ${saved.collections.size} collections read in ${SystemClock.elapsedRealtime() - t0} ms")
                    prefs.initialLoadComplete = true
                    scannedItems = saved.items
                    serverCollections = saved.collections
                    libraryUpdatedMs = libraryStore.savedAtMs()
                    val effects = object : LoadCommitEffects<Lineup> {
                        override suspend fun save(items: List<MediaItem>, collections: List<ServerCollection>) {}
                        // The local enrichment cache only: the network waits for the refresh behind the guide.
                        override suspend fun enrich(items: List<MediaItem>, remote: Boolean) = this@AppModel.enrich(items, remote).also { libraryItems = it }
                        override suspend fun build(items: List<MediaItem>) = buildLineup(items, "saved")
                        override suspend fun show(built: Lineup) = this@AppModel.show(built)
                    }
                    if (LibraryLoadCommit(current, effects).runSaved(saved.items) != LoadResult.SHOWN) return@start
                    mendThenRefresh(servers, saved.items)
                } else {
                    fullLoad = true
                    val firstRun = !prefs.initialLoadComplete
                    var phaseNow = LoadPhase.PREPARING
                    if (inGuide) {
                        // The old guide goes, and the empty guide says why (the loading pattern); the old server's schedules must not show.
                        lineup?.release()
                        lineup = null
                        guideLoad = GuideLoad(afterSwitch)
                    }
                    /** What the loading pattern's block says under the count while a step that has no count of its own runs. */
                    fun inGuideDetail(headline: String, caption: String) = (caption.ifEmpty { headline }).uppercase()
                    fun step(phase: LoadPhase, headline: String = phase.headline(), detail: String = "", progress: Float? = null, caption: String = "") {
                        // A load the viewer left (signed out, another server) draws nothing: its steps must not bring a loading screen back.
                        if (!current()) return
                        phaseNow = phase
                        if (inGuide) guideLoad = (guideLoad ?: GuideLoad(afterSwitch)).copy(detail = inGuideDetail(headline, caption))
                        else screen = Screen.LibraryLoad(phase, headline, detail, progress, caption, firstRun)
                    }
                    /** A step's progress lines arriving after the step moved on, or after the load was left, are dropped. */
                    fun onScreenFor(phase: LoadPhase) = current() && phaseNow == phase && (inGuide && guideLoad != null || (screen as? Screen.LibraryLoad)?.phase == phase)
                    step(LoadPhase.PREPARING, LoadPhase.PREPARING.headline(if (firstRun) "First setup" else "Updating lineup"), LoadPhase.PREPARING.hint.uppercase())
                    step(LoadPhase.SCANNING, LoadPhase.SCANNING.headline("Connecting to $backendName"), LoadPhase.SCANNING.hint.uppercase())
                    val scanned = scan(servers) { p, serverName ->
                        // Posted from the scan's threads: one arriving after the scan moved on is dropped.
                        if (!onScreenFor(LoadPhase.SCANNING)) return@scan
                        // AppState+Library's scan events: the kind of library as the headline, the section under it.
                        val label = when (p.type) {
                            "show" -> "TV shows"
                            "movie" -> if ("music" in p.title.lowercase()) "Music" else "Movies"
                            "artist" -> "Music"
                            "photo" -> "Photos"
                            else -> "Library"
                        }
                        val prefix = if (servers.size > 1) "$serverName · " else ""
                        val section = "Section ${p.section + 1}/${maxOf(p.sections, 1)}"
                        if (inGuide) {
                            // The block: titles read so far, and the library being read with how far through it when the server said.
                            guideLoad = (guideLoad ?: GuideLoad(afterSwitch)).copy(
                                read = p.itemsSoFar,
                                detail = LoadNotice.scanLine(p, label, serverName.takeIf { servers.size > 1 }),
                            )
                            return@scan
                        }
                        if (p.showsDone != null && p.showsTotal != null) {
                            step(LoadPhase.SCANNING, LoadPhase.SCANNING.headline("$label ${p.showsDone}/${p.showsTotal}"),
                                "$prefix$section · ${p.showsDone}/${p.showsTotal} shows".uppercase(),
                                (p.section + 1f) / maxOf(p.sections, 1), "Section ${p.section + 1} of ${p.sections} · ${p.itemsSoFar} items")
                        } else {
                            step(LoadPhase.SCANNING, LoadPhase.SCANNING.headline(label), "$prefix$section · ${p.itemsSoFar} items".uppercase(),
                                (p.section + 1f) / maxOf(p.sections, 1), "Section ${p.section + 1} of ${p.sections} · ${p.itemsSoFar} items")
                        }
                    }
                    val items = scanned.items
                    // Abandoned partway: a reduced guide beats an error screen; the next launch's
                    // refresh fills in the rest (isLibraryStale).
                    if (scanned.abandoned) Log.i(TAG, "LOAD abandoned mid-scan; building from the ${items.size} items read")
                    Log.i(TAG, "LIBRARY ${items.size} items from ${servers.size} server(s) read in ${SystemClock.elapsedRealtime() - t0} ms")
                    // COLLECTIONS: the servers' own collections, before metadata (the fold reads TMDB collection ids).
                    step(LoadPhase.COLLECTIONS, LoadPhase.COLLECTIONS.headline(), LoadPhase.COLLECTIONS.hint.uppercase())
                    // Not after an abandoned scan: the server just went quiet, and the viewer has
                    // stopped waiting on it. The next refresh reads them with the rest.
                    val collections = if (scanned.abandoned) {
                        Log.i(TAG, "COLLECTIONS skipped: the scan was abandoned")
                        emptyList()
                    } else readCollections(withMoves(servers, scanned.gaps))
                    val effects = object : LoadCommitEffects<Lineup> {
                        override suspend fun save(items: List<MediaItem>, collections: List<ServerCollection>) {
                            serverCollections = collections
                            // A server that moved during the read is saved at its new address with the library read from it.
                            commitMoves(scanned.gaps)
                            withContext(Dispatchers.IO) { libraryStore.save(selectedServers, items, serverCollections) }
                            // A read that lost shows or libraries is not read in full (I-151): marked like an abandoned one, so the next check reads it again,
                            // for as many reads as the same gap lasts (GapStreak). After that the kept sections go too: the library is as the server gives it.
                            val counted = if (scanned.abandoned) GapStreak.uncounted(scanned.gaps) else noteGapStreak(scanned.gaps)
                            val forced = scanned.abandoned || !counted.carried.isEmpty
                            // The whole library is read and saved: the kept sections have done their job (#288). A read with gaps keeps them, so the next read resumes.
                            if (!scanned.abandoned && !forced) sectionStore.clear()
                            scannedItems = placed(items)
                            libraryUpdatedMs = System.currentTimeMillis()
                            markLoaded(forced, recheck = !forced && counted.leftToServer)
                            skippedNoRuntime = scanned.skippedNoRuntime
                        }
                        override suspend fun enrich(items: List<MediaItem>, remote: Boolean): List<MediaItem> {
                            if (enrichment != null) {
                                val titles = items.count { it.tmdbID != null }
                                step(LoadPhase.METADATA, LoadPhase.METADATA.headline("$titles titles"), LoadPhase.METADATA.hint.uppercase())
                            }
                            libraryItems = this@AppModel.enrich(placed(items), remote = remote) { status, done, total ->
                                if (!onScreenFor(LoadPhase.METADATA)) return@enrich
                                if (inGuide) {
                                    guideLoad = guideLoad?.copy(detail = if (total > 0 && done >= 0) "METADATA $done/$total" else status.uppercase())
                                    return@enrich
                                }
                                val now = screen as Screen.LibraryLoad
                                screen = now.copy(
                                    detail = status.uppercase(),
                                    progress = if (total > 0 && done >= 0) done.toFloat() / total else null,
                                    caption = if (total > 0 && done >= 0) "Metadata $done/$total" else "",
                                )
                            }
                            return libraryItems
                        }
                        override suspend fun build(items: List<MediaItem>): Lineup {
                            step(LoadPhase.BUILDING)
                            return buildLineup(items, "read", { done, total ->
                                if (onScreenFor(LoadPhase.BUILDING)) step(LoadPhase.BUILDING, progress = done.toFloat() / maxOf(total, 1), caption = "Channel $done of $total")
                            }, onSchedule = {
                                // The channels are matched; the schedules are packed next (the Settings page says so).
                                if (inGuide && current()) guideLoad = guideLoad?.copy(detail = SettingsLoadStatus.SCHEDULE)
                            })
                        }
                        override suspend fun show(built: Lineup): Boolean {
                            step(LoadPhase.FINISHING)
                            prefs.initialLoadComplete = true
                            guideLoad = null
                            if (inGuide) guideEpoch++
                            return this@AppModel.show(built)
                        }
                    }
                    // Asked before the library store is written and before the guide is shown (LibraryLoadCommit).
                    if (LibraryLoadCommit(current, effects).run(items, collections) == LoadResult.SHOWN) {
                        // The read is done and the guide is up: say so (the loading pattern's GUIDE READY), and start the music lookups,
                        // which a first full load has no refresh to start (the Apple TV's startDeferredMusicEnrichmentIfNeeded).
                        track(AnalyticsEvent.LibraryLoadCompleted(lineup?.channels?.size ?: 0, scannedItems.size, inGuide, (SystemClock.elapsedRealtime() - loadStartedAt).toInt(), partial = !scanned.gaps.isEmpty))
                        guideReady(scanned.gaps)
                        startMusicEnrichment()
                    }
                }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Library load failed", e)
                track(AnalyticsEvent.LibraryLoadFailed(if (e is EveryLibraryFailed) "every_library_failed" else "error", inGuide))
                // A load the viewer left (signed out, another server) has no say over the screen.
                if (current()) {
                    nudgeLaunch = nudgeLaunch.copy(hadConnectError = true)
                    screen = Screen.Failed(connectionFailure(e))
                }
            } finally {
                // Reading the saved library proves nothing about whether a full load can finish.
                loadMark.loadEnded(current(), resetCount = fullLoad)
                // A load that was ended left these to whoever ended it (endBackgroundWork): a newer load may own them.
                if (current()) {
                    loadingLibrary = false
                    guideLoad = null
                }
            }
        }
    }

    /** AppState.userFacingPlexAPIServiceError: what CONNECTION FAILED says for each way a load fails. */
    private fun connectionFailure(e: Throwable): String = when {
        // Every library failed (#198): say why the first one did.
        e is EveryLibraryFailed -> connectionFailure(e.cause)
        // userFacingLoadLibraryError: nothing usable came back, so say what happened and what to check.
        e is LoadStalled && e.userInitiated -> "Stopped waiting. Nothing had come back from your server, so no channels were built. Retry when the connection looks better."
        e is LoadStalled -> "Your server stopped sending data partway through the scan and never resumed. Check that it is awake and reachable on this network, then Retry."
        // No plex.tv sign-in to expire: the server stopped letting this network in (I-057).
        e is PlexHttpException && (e.code == 401 || e.code == 403) && mbServer == null && prefs.plexNoPlexTv -> PlexLocal.NEEDS_AUTH_MESSAGE
        e is PlexHttpException && e.code == 401 -> "Session expired. Please reconnect in Settings."
        e is MediaBrowserHttpException && e.code == 401 -> "Session expired. Please reconnect in Settings."
        e is MediaBrowserHttpException -> "$backendName returned HTTP ${e.code}. Check the server is running, then try again."
        mbServer != null && e is kotlinx.serialization.SerializationException -> "Invalid reply from $backendName. Disconnect and reconnect in Settings."
        mbServer != null -> unreachableMessage(e, backendName)
        e is PlexHttpException -> "Plex (or your network path) returned HTTP ${e.code}. If you use a reverse proxy or custom domain, " +
            "confirm it proxies /library and /identity without injecting a login page. Then reconnect."
        e is kotlinx.serialization.SerializationException -> "Invalid reply from Plex. Disconnect and reconnect in Settings."
        else -> "Signed in, but no Plex server was reachable. Confirm Plex is running and Remote Access is enabled, then try again."
    }

    /** Every library but those switched off, with where the scan has got to (on the main thread) and the server's name. */
    /** What a scan read, and whether some server's scan was abandoned (LibraryScanInterrupted). */
    private class ScanResult(val items: List<MediaItem>, val abandoned: Boolean, val skippedNoRuntime: Int = 0, val gaps: ScanGaps = ScanGaps())

    /** Nothing came back before the scan was abandoned (LibraryLoadStalled). */
    private class LoadStalled(val userInitiated: Boolean) : Exception("library scan abandoned")

    /** True while a foreground scan has gone quiet long enough to say so (isLoadStalling). */
    var loadStalling by mutableStateOf(false)
        private set

    /** STOP WAITING, read by the scan's watch on its next look (loadCancelRequested). */
    @Volatile private var stopWaitingRequested = false

    /** The scan's counters as they last moved, for the watch (libraryScanProgressSample). */
    @Volatile private var scanSample = LibraryLoadProgressSample()

    /** STOP WAITING: the same way out as the watchdog's, at once (stopWaitingForLibraryScan). */
    fun stopWaitingForLibraryScan() {
        track(AnalyticsEvent.LibraryStopWaitingTapped)
        if (loadingLibrary) stopWaitingRequested = true
    }

    /**
     * Every library but those switched off, under the stall watch, one server at a time.
     * `foreground` is a load the viewer is watching: it says when the scan goes quiet and
     * offers STOP WAITING. A server whose scan is abandoned keeps the libraries it read whole,
     * and on Jellyfin and Emby the pages of a movie library it was part way through;
     * one with none counts as failed, and if every server failed that way the load fails with
     * the Apple TV's words.
     */
    private suspend fun scan(servers: List<PlexServer>, foreground: Boolean = true, onProgress: (ScanProgress, String) -> Unit): ScanResult {
        fun progress(p: ScanProgress, name: String) {
            scanSample = LibraryLoadProgressSample(1, p.section, p.sections, p.itemsSoFar, "$name|${p.title}|${p.showsDone}/${p.showsTotal}")
            scope.launch { onProgress(p, name) }
        }
        mbServer?.let { mb ->
            // The old single hidden switch carries over before the first read of a Jellyfin library (N-016).
            carryOverHiddenSwitch(mb)
            val excluded = LibrarySection.excludedKeys(deselectedSections, servers.first().machineIdentifier)
            val hiddenRead = LibrarySection.excludedKeys(includedHidden, servers.first().machineIdentifier)
            val skipped = java.util.concurrent.atomic.AtomicInteger()
            // What the server did not give back (a show that failed twice, a library that failed), as Plex's (I-151, I-159).
            val mbGaps = ScanGaps(GapStreak.decodeShorts(prefs.gapStreak))
            val (items, abandoned, _) = watched(foreground, mb.name) { onSection, cancelled ->
                mediaBrowser.scan(mb, { p -> progress(p, mb.name) }, excluded, onSection, cancelled, mb.kind == "jellyfin", hiddenRead, { skipped.incrementAndGet() },
                    keepFor(mb.serverId.ifEmpty { mb.url }, servers.first(), stampRequired = false, stampedId = ServerIds.idOf(mb.serverId)), mbGaps)
            }
            return ScanResult(items, abandoned, skipped.get(), mbGaps)
        }
        val library = PlexLibrary(plex)
        // What the scan could not read, over every server (I-151); each server's attempt is kept apart until it is known to count.
        val shortsBefore = GapStreak.decodeShorts(prefs.gapStreak)
        val gaps = ScanGaps(shortsBefore)
        // STOP WAITING ends the whole scan: no server after the press is read (#285, ServerScan).
        // Items read from the servers before, so the loading screen keeps counting across servers.
        var readSoFar = 0
        val totals = ServerScan.readAll(servers) { server ->
            try {
                // A saved address that no longer answers is looked up again at plex.tv, and the one that answers is read now and saved with
                // the library (commitMoves), not before: a read cut short leaves the saved guide where it is found (#393). A stall is not
                // an address that does not answer: the 210 s watch ends the read as it did, with no second full read.
                val (got, gaveUp, byViewer) = AddressRecovery.readWithRecovery(
                    server,
                    find = ::rediscoverServer,
                    onMoved = { from, to -> gaps.moved(keyOf(from), to.url, to.token) },
                ) { s ->
                    val attempt = ScanGaps(shortsBefore)
                    val read = watched(foreground, s.name) { onSection, _ ->
                        library.scan(s, { p -> progress(p, s.name) }, readSoFar,
                            LibrarySection.excludedKeys(deselectedSections, s.machineIdentifier), onSection,
                            keepFor(s.machineIdentifier, s, stampRequired = true, stampedId = ServerIds.idOf(s.machineIdentifier)), attempt)
                    }
                    gaps.addAll(attempt)
                    read
                }
                readSoFar += got.size
                ServerScan.Outcome.Read(got, gaveUp, byViewer)
            } catch (e: LoadStalled) {
                ServerScan.Outcome.Stalled(e.userInitiated, e)
            } catch (e: EveryLibraryFailed) {
                // A server whose every library failed adds nothing; the others still count (#198). A refresh keeps what the guide had of it (I-159).
                Log.w(TAG, "Every library on ${server.name} failed", e)
                gaps.server(keyOf(server))
                ServerScan.Outcome.Failed(e)
            }
        }
        if (totals.serversSkipped > 0) Log.i(TAG, "STOP WAITING: ${totals.serversSkipped} server(s) not read; building from the ${totals.items.size} items kept")
        totals.error?.let { throw it }
        return ScanResult(totals.items, totals.abandoned, library.skippedNoRuntime.get(), gaps)
    }

    /** The server as plex.tv lists it now, when it answers on another address than the saved one; null when it cannot be asked or has not moved. */
    private suspend fun rediscoverServer(server: PlexServer): PlexServer? = addressLookups.find(server, keyOf(server), ::askPlexTv)

    /** The question itself: plex.tv's list of servers, probed, and the answer for this one when it is on another address. */
    private suspend fun askPlexTv(server: PlexServer): PlexServer? {
        // A local server with no plex.tv sign-in has nobody to ask (I-057).
        if (mbServer != null || !PlexLocal.asksPlexTv(prefs.plexNoPlexTv)) return null
        val token = prefs.plexToken?.takeIf { it.isNotEmpty() } ?: return null
        val discovered = try {
            plex.discoverServers(token, includeShared = true)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            return null
        }
        val moved = AddressRecovery.movedTo(server, discovered)
        Log.i(TAG, "SERVER ADDRESS \"${server.name}\" looked up again: ${if (moved != null) "another address answers" else "no other address answers"}")
        return moved
    }

    /** A server as the gaps and the saved guide name it: its id, its address when it gave none ([MediaItem.serverKey]). */
    private fun keyOf(s: PlexServer) = ServerIds.key(ServerIds.idOf(s.machineIdentifier), s.url)

    /** `servers` at the addresses the scan answered on: a server that moved during the read is at its new address (collections are read there). */
    private fun withMoves(servers: List<PlexServer>, gaps: ScanGaps): List<PlexServer> =
        servers.map { s -> gaps.moveOf(keyOf(s))?.let { SavedAddress.movedTo(s, it.url, it.token) } ?: s }

    /**
     * The new address of a server that moved during the read, saved together with the library read from it (the store files the library
     * under its servers' addresses, so the two change in the same step): a refresh cut short before this leaves both as they were.
     */
    private fun commitMoves(gaps: ScanGaps) {
        if (gaps.moveList().isEmpty()) return
        prefs.servers = withMoves(prefs.servers, gaps)
        availableServers = withMoves(availableServers, gaps)
    }

    /**
     * The gap streak after a read that counts (GapStreak): each failed library, each failed show and each missed server on its own, with
     * when it was first seen. What failed long enough is left to the server; the rest is carried. A library or show that read again drops
     * out of the count. What came back short is kept with it, to tell the same short next time from a new one.
     */
    private fun noteGapStreak(gaps: ScanGaps): GapStreak.Counted {
        val counted = GapStreak.count(GapStreak.decode(prefs.gapStreak), gaps, System.currentTimeMillis())
        prefs.gapStreak = GapStreak.encode(counted.state, counted.shorts)
        if (!gaps.isEmpty) {
            val most = counted.state.values.maxOfOrNull { it.count } ?: 0
            Log.i(TAG, "GAPS ${gaps.missingShows} show(s), ${gaps.missingSections} library(ies), ${gaps.missingServers} server(s) not read; " +
                "${counted.capped.missingShows} show(s), ${counted.capped.missingSections} library(ies) and ${counted.capped.missingServers} server(s) left to the server, the longest failing on $most read(s)")
        }
        return counted
    }

    /**
     * One server's scan under the stall watch (withLibraryLoadStallWatch): its progress is
     * sampled every 2 s, and STOP WAITING or 210 s without progress abandons it. The scan runs
     * apart from the caller, so an abandoned one isn't waited for: its request in flight finishes
     * on its own and is dropped. Returns what it read and whether it was abandoned.
     */
    private suspend fun watched(
        foreground: Boolean,
        label: String,
        run: suspend (onSection: (List<MediaItem>) -> Unit, cancelled: () -> Boolean) -> List<MediaItem>,
    ): Triple<List<MediaItem>, Boolean, Boolean> {
        // Each server's watch starts unpressed; a press ends the whole scan (#285, ServerScan),
        // so none can be left over from the server before.
        stopWaitingRequested = false
        if (foreground) loadStalling = false
        try {
            val out = ScanWatch.run(
                scope = scope,
                sample = { scanSample },
                nowSec = { SystemClock.elapsedRealtime() / 1000.0 },
                viewerStopped = { stopWaitingRequested },
                // A background refresh has no loading screen: it says nothing and keeps the guide.
                onVerdict = { verdict -> if (foreground) loadStalling = verdict !is LibraryLoadStallDetector.Verdict.Progressing },
                onAbandoned = { user, quiet, kept ->
                    Log.i(TAG, "STALL ${if (user) "viewer stopped waiting on" else "no progress from"} $label after ${quiet.toInt()} s quiet; " +
                        "$kept items kept from what was read")
                },
                run = run,
            )
            if (out.abandoned && out.items.isEmpty()) throw LoadStalled(out.byViewer)
            return Triple(out.items, out.abandoned, out.byViewer)
        } finally {
            if (foreground) loadStalling = false
            stopWaitingRequested = false
        }
    }

    /**
     * A saved Plex address that has stopped answering is mended without the viewer (#399). The saved guide is already up; each server's saved
     * address is asked for its /identity (5 s at most, no token) beside it, and a server that does not answer is looked up again at plex.tv.
     * One that has another address that answers is saved there, the saved items are put on it and the guide is rebuilt on it, and then the
     * refresh reads from the new address. A server saved on plex.tv's relay is asked again for a direct address, since the relay always
     * answers. A server that answers costs one small request, nothing else. Jellyfin and Emby have no plex.tv to ask.
     */
    private fun mendThenRefresh(servers: List<PlexServer>, saved: List<MediaItem>) {
        if (demoMode || mbServer != null || servers.isEmpty()) return refreshInBackground(servers, saved)
        val effects = object : SavedAddress.LaunchEffects {
            override suspend fun check(server: PlexServer) = SavedAddress.check(server, plex::identity, ::rediscoverServer)
            override suspend fun adopt(mended: SavedAddress.Mended) = adoptMovedAddresses(mended)
            override fun refresh(readFrom: List<PlexServer>) = refreshInBackground(readFrom, scannedItems)
            override fun note(line: String, e: Throwable?) { Log.w(TAG, line, e) }
        }
        val started = addressPass.start { current -> SavedAddress.LaunchMend(current, effects).run(servers) }
        if (!started) refreshInBackground(servers, saved)
    }

    /** The items as the servers in use are now: an item read from an address that has since moved is put on the new one, with its token. */
    private fun placed(items: List<MediaItem>): List<MediaItem> {
        if (mbServer != null) return items
        val now = prefs.servers.map { ServerIds.Current(ServerIds.idOf(it.machineIdentifier).orEmpty(), it.url, it.token) }
        return ServerIds.restamp(items, now)
    }

    /** The moved servers are saved at their new address, the items are put on it, and the guide is rebuilt there with the channel kept. */
    private suspend fun adoptMovedAddresses(found: SavedAddress.Mended) {
        // A plain home address is adopted only if it is still on a network the TV is on, with no VPN up: the network may have changed since it was found.
        val links = if (found.moves.any { it.second.plain }) deviceLinks(context) else emptyList()
        val moves = found.moves.filter { (_, to) -> !to.plain || PlainAddress.onLink(runCatching { java.net.URI(to.url).host }.getOrNull(), links) }
        if (moves.size < found.moves.size) Log.i(TAG, "SERVER ADDRESS a plain home address found is not on the network the TV is on now; left")
        if (moves.isEmpty()) return
        val mended = SavedAddress.Mended(found.servers, moves)
        for ((from, to) in mended.moves) {
            Log.i(TAG, "SERVER ADDRESS \"${to.name}\" no longer answers where it was saved; it answers elsewhere now, saved there")
            addressLimiter.moved(keyOf(from))
            addressLookups.forget(keyOf(from))
        }
        val replaceAll = { list: List<PlexServer> -> mended.moves.fold(list) { acc, (_, to) -> AddressRecovery.replaced(acc, to) } }
        prefs.servers = replaceAll(prefs.servers)
        availableServers = replaceAll(availableServers)
        scannedItems = placed(scannedItems)
        val restamped = placed(libraryItems)
        libraryItems = restamped
        val fresh = buildLineup(restamped, "address")
        if (fresh.channels.isEmpty()) return
        val id = channel?.id
        lineup = fresh
        channel = fresh.channels.firstOrNull { it.id == id } ?: channel
        scheduleTick++
    }

    /**
     * A programme failed in a way an unreachable address would cause: the Plex server it is on is asked at its saved address, and looked up
     * again if that does not answer, once in ten minutes per server (SavedAddress.Limiter, spent when the look-up really starts). Returns
     * true when a look-up is under way; its answer is adopted whichever channel the viewer is on by then, and plays the programme again
     * only if it is still the one whose card is up (SavedAddress.FailedPlayRecovery).
     */
    private fun recoverAddressFor(ch: GuideChannel, item: MediaItem, failure: PlaybackFailure): Boolean {
        if (demoMode || mbServer != null || !SavedAddress.worthALook(failure)) return false
        val server = prefs.servers.firstOrNull { keyOf(it) == item.serverKey } ?: return false
        if (!addressLimiter.canLook(item.serverKey)) return false
        val effects = object : SavedAddress.RecoveryEffects {
            override val channelId get() = channel?.id
            override val failureShown get() = this@AppModel.failure != null
            override suspend fun check(server: PlexServer) = SavedAddress.check(server, plex::identity, ::rediscoverServer)
            override suspend fun adopt(mended: SavedAddress.Mended) = adoptMovedAddresses(mended)
            override fun replay() { channel?.takeIf { !it.weather }?.let { play(lineup?.tune(it)) } }
            override fun afterFailure() = this@AppModel.afterFailure(ch, item, failure)
        }
        // The card says the server cannot be reached while it is asked (a programme that fails again on the new address shows it again).
        this.failure = failure
        return addressPass.start { current ->
            addressLimiter.spend(item.serverKey)
            SavedAddress.FailedPlayRecovery(current, effects).run(server, ch.id)
        }
    }

    /**
     * Reads every server again while the guide is up, then asks for the enrichment the local
     * cache didn't have. The guide changes only if the library or its enrichment did.
     */
    /** `alwaysSave` saves what it read even when nothing changed, for a library store that was just cleared. */
    private fun refreshInBackground(servers: List<PlexServer>, saved: List<MediaItem>, alwaysSave: Boolean = false, emptyIsRight: Boolean = false) {
        // Ends with the library it began on (LibraryRefresh): signOut, a server or backend switch and every library load stop it.
        refreshPass.start { current ->
            refreshing = true
            // The guide stays up while the library is read again: the header says so, with a count, and then GUIDE READY.
            if (!demoMode) showHeader(HeaderNotice.Updating(null))
            try {
                var skipped = 0
                // What the read could not get (I-151), for the header once the refresh is done.
                var gapsSeen = ScanGaps()
                // The servers that moved during the read, for the collections and for the save.
                var movesSeen = ScanGaps()
                val effects = object : RefreshEffects {
                    override val savedItems get() = saved
                    override val heldCollections get() = serverCollections
                    override val currentItems get() = libraryItems
                    override suspend fun scan(): RefreshRead {
                        val t0 = SystemClock.elapsedRealtime()
                        val scanned = scan(servers, foreground = false) { p, _ -> if (current() && !demoMode) showHeader(HeaderNotice.Updating(p.itemsSoFar)) }
                        skipped = scanned.skippedNoRuntime
                        gapsSeen = scanned.gaps
                        movesSeen = scanned.gaps
                        return RefreshRead(scanned.items, scanned.abandoned, SystemClock.elapsedRealtime() - t0, scanned.gaps)
                    }
                    // Counted by LibraryRefresh once the refresh is known to count (not replaced, not cut short): a library that failed for
                    // long enough is the server's now, no more carrying, no more forced re-read for it (GapStreak).
                    override fun countGaps(gaps: ScanGaps) = noteGapStreak(gaps)
                    override suspend fun markLoadedLeftToServer() = this@AppModel.markLoaded(abandoned = false, recheck = true)
                    /** What the saved guide could not stand in for: the header counts only this (I-151). */
                    override fun missing(gaps: ScanGaps) { gapsSeen = gaps }
                    override suspend fun markLoaded(abandoned: Boolean) = this@AppModel.markLoaded(abandoned)
                    override suspend fun readComplete(read: RefreshRead) {
                        // A whole library read: the kept sections have done their job (#288). One with gaps keeps them for the next read.
                        if (!read.incomplete) sectionStore.clear()
                        skippedNoRuntime = skipped
                        libraryUpdatedMs = System.currentTimeMillis()
                    }
                    override suspend fun readCollections() = this@AppModel.readCollections(withMoves(servers, movesSeen))
                    override suspend fun save(items: List<MediaItem>, collections: List<ServerCollection>) {
                        serverCollections = collections
                        // A server that moved during the read is saved at its new address in the same step as the library read from it.
                        commitMoves(movesSeen)
                        // The items, whichever address they were read or carried from, are on the servers as they are now (a move can land while this reads).
                        val onNow = placed(items)
                        scannedItems = onNow
                        withContext(Dispatchers.IO) { libraryStore.save(selectedServers, onNow, collections) }
                    }
                    override suspend fun enrich(items: List<MediaItem>) = this@AppModel.enrich(items, remote = true)
                    override fun note(line: String) { Log.i(TAG, line) }
                    override suspend fun adopt(enriched: List<MediaItem>) {
                        // On the servers as they are now: a move that landed while this read would otherwise bring the old address back.
                        val onNow = placed(enriched)
                        libraryItems = onNow
                        val fresh = buildLineup(onNow, "refreshed")
                        if (!current()) return
                        if (fresh.channels.isEmpty()) {
                            // A rescan the viewer asked for found a server with nothing on it: the guide says so (NO CHANNELS FOUND), as it
                            // does after a library switch. Any other empty build keeps the guide that is up.
                            if (emptyIsRight && enriched.isEmpty()) {
                                playback.stop()
                                closeSettings()
                                show(fresh)
                            }
                            return
                        }
                        // From NO CHANNELS FOUND, a rescan that finds channels brings the guide up, as a
                        // package switch does (#198).
                        if (screen == Screen.NoChannels) {
                            closeSettings()
                            show(fresh)
                            return
                        }
                        // What is on keeps playing; the channel now airs from its new pool from the next programme.
                        val id = channel?.id
                        lineup = fresh
                        channel = fresh.channels.firstOrNull { it.id == id } ?: channel
                        scheduleTick++
                    }
                }
                val result = LibraryRefresh(current, effects, alwaysSave, emptyIsRight).run()
                // A refresh replaced by a new load leaves the header to it; one cut short keeps the old guide and says nothing.
                if (readyAfter(result)) guideReady(gapsSeen) else if (result != RefreshResult.STALE) showHeader(null)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Background refresh failed; keeping the saved library", e)
                if (current()) showHeader(null)
            } finally {
                // A refresh that was ended (endBackgroundWork) left `refreshing` alone: a newer one may own it.
                if (current()) {
                    refreshing = false
                    startMusicEnrichment()
                }
            }
        }
    }

    /**
     * The items with their TMDB and OMDb records attached (EnrichmentService). With `remote`
     * false only the local cache is read. `onStatus(line, done, total)` gets the Apple TV's
     * status lines, on the main thread; `done` is -1 while there is no count to show.
     * Without enrichment, the items as they came.
     */
    private suspend fun enrich(items: List<MediaItem>, remote: Boolean, onStatus: (String, Int, Int) -> Unit = { _, _, _ -> }): List<MediaItem> {
        val service = enrichment ?: return musicApplied(items)
        val rules = channelData.await().first.channels.map { it.rules }
        val t0 = SystemClock.elapsedRealtime()
        val result = withContext(Dispatchers.IO) {
            service.enrich(items, if (remote) rules else emptyList(), remote) { done, total, phase ->
                val line = if (phase == "cache") "Checking metadata cache $done/$total" else "Fetching metadata $done/$total"
                scope.launch { onStatus(line, if (phase == "fetch") done else -1, if (phase == "fetch") total else 0) }
            }
        }
        Log.i(TAG, "ENRICHMENT (${if (remote) "full" else "local"}) ${result.stats} in ${SystemClock.elapsedRealtime() - t0} ms")
        return musicApplied(withContext(Dispatchers.Default) { EnrichmentService.attach(items, result.records) })
    }

    /**
     * Asks MusicBrainz and then Deezer for the music videos that have no genre yet, once the guide is up and behind it (the Apple TV
     * waits until after the first tune-in too). When it has something new the lineup is built again, so the channels that match on
     * genre take the videos in. One run at a time; a stopped run keeps what it did (the cache is saved as it grows).
     */
    private fun startMusicEnrichment() {
        if (demoMode || musicPass.running) return
        val items = libraryItems
        if (items.none(MusicEnrichmentService::isMusicVideo)) return
        musicPass.start { current ->
            try {
                val changed = withContext(Dispatchers.IO) {
                    music.first.enrich(items, { System.currentTimeMillis() }, { music.second.save(it) }, current)
                }
                // The lookups take minutes: the library they read may be gone (signed out, another server, a new load).
                if (!changed || !current()) return@start
                val applied = placed(musicApplied(libraryItems))
                if (applied == libraryItems || !current()) return@start
                libraryItems = applied
                Log.i(TAG, "MUSIC genres resolved, rebuilding")
                val fresh = buildLineup(applied, "music")
                if (fresh.channels.isEmpty() || !current()) return@start
                val id = channel?.id
                lineup = fresh
                channel = fresh.channels.firstOrNull { it.id == id } ?: channel
                scheduleTick++
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Music genre lookups failed; keeping what the guide has", e)
            }
        }
    }

    private suspend fun buildLineup(items: List<MediaItem>, source: String, onBuild: (Int, Int) -> Unit = { _, _ -> }, onSchedule: () -> Unit = {}): Lineup = withContext(Dispatchers.Default) {
        val t0 = SystemClock.elapsedRealtime()
        adoptPendingChannels()
        adoptPendingFranchises()
        val (config, memberships) = channelData.await()
        withContext(Dispatchers.Main) { bundles = config.bundles }
        // Only the wait: the parse itself runs while the library is read.
        val configMs = SystemClock.elapsedRealtime() - t0
        val serverKey = (mbServer?.let { "${it.kind}_${it.serverId}" } ?: ("plex_" + prefs.servers.joinToString("_") { it.machineIdentifier }))
            .replace(Regex("[^A-Za-z0-9]"), "_").take(60)
        val lineup = Lineup(config, memberships, DailyManifest(ZoneId.systemDefault(), manifestStore), serverKey, mbServer?.kind ?: "plex", franchiseDefinitions.await())
        lineup.watershed = prefs.watershed
        lineup.episodeOrder = prefs.episodeOrder
        lineup.franchiseChoices = franchiseChoices()
        // Static franchise numbers: each franchise channel keeps the number it was first given (FranchiseNumbering). An install
        // from before 1.0.36 keeps the old gate for every franchise until this build has frozen today's numbers.
        lineup.keepAll = prefs.franchiseNumbersAwaitFreeze
        // A new install has no numbers to freeze: write an empty map, so it never looks like an old one at its next launch.
        if (!lineup.keepAll && !prefs.hasFranchiseNumbers) prefs.franchiseNumbers = emptyMap()
        lineup.numberMap = prefs.franchiseNumbers
        lineup.onNumberMap = { map ->
            prefs.franchiseNumbers = map
            Log.i(TAG, "FRANCHISES: ${map.size} static number(s) remembered")
        }
        lineup.setWeather(weatherRow())
        val switchedOn = lineup.build(items, prefs.enabledBundles, serverCollections) { done, total ->
            scope.launch { onBuild(done, total) }
        }
        if (switchedOn.isNotEmpty()) {
            prefs.enabledBundles = prefs.enabledBundles + switchedOn
            withContext(Dispatchers.Main) { enabledBundles = prefs.enabledBundles }
        }
        // The Apple TV's COLLECTIONS and FRANCHISES lines: each collection's place, and the franchises found.
        lineup.franchises?.let { f ->
            for (c in f.candidates) Log.i(TAG, "COLLECTIONS: '${c.title}' -> ${Collections.memberSummary(c)} [${c.category?.wire}]" +
                (c.foldedInto?.let { " folded into $it" } ?: "") + (Collections.duplicateWarning(c)?.let { " ($it)" } ?: "") + if (c.enabled) " ON" else "")
            Log.i(TAG, "FRANCHISES: ${f.found.count { !it.isCovered }} found (${f.found.count { !it.isCovered && it.enabled }} on), " +
                "${f.found.count { it.isCovered }} on classics; ${f.channels.size} runtime channel(s)")
        }
        val tFilter = SystemClock.elapsedRealtime()
        onSchedule()
        lineup.rebuildSchedules()
        Log.i(TAG, "LINEUP ($source) ${items.size} items; ${lineup.channelsFiltered} channels in ${tFilter - t0} ms (config ${configMs}, item facts ${lineup.prepareMs}, filter ${tFilter - t0 - configMs - lineup.prepareMs}); " +
            "${lineup.channels.size} in the guide; schedules in ${SystemClock.elapsedRealtime() - tFilter} ms; " +
            lineup.doubledMinutes().let { (d, t) -> "$d of $t guide minutes on two channels at once; " } + "channels.json v${config.version}")
        lineup
    }

    /** Puts the lineup on screen and tunes in. False when it has no channels. */
    private fun show(built: Lineup): Boolean {
        lineup = built
        refreshHomeRow()
        if (built.channels.isEmpty()) {
            track(AnalyticsEvent.LibraryLoadEmpty)
            screen = Screen.NoChannels
            return false
        }
        screen = Screen.Watching
        startClock()
        startDailyRefresh()
        // What a launch tunes first (LaunchChannelChoice): a link's channel, then CH 299 with OPEN ON WEATHER on
        // and a place set, then the channel last tuned with OPEN ON LAST CHANNEL on (when it is still in the
        // lineup under the same name), then the first library channel. LOCAL WEATHER is a guest in the guide.
        val link = pendingLink?.also { pendingLink = null }?.takeIf { !demoMode }
        val linked = link?.let { DeepLink.channelIndex(built.channels, { it.id }, { it.number }, it) }?.takeIf { it >= 0 }?.let { built.channels[it] }
        if (link != null && linked == null) Log.i(TAG, "LINK channel $link names no channel in the guide; opening as usual")
        val launch = LaunchChannelChoice.choose(
            built.channels, { it.weather }, linked,
            openOnWeather = prefs.openOnWeather, weatherHasPlace = weather.place != null,
            remembered = LaunchChannelMemory.channelToOpen(built.channels, { it.id }, { it.name }, prefs.openOnLastChannel, prefs.lastWatchedChannel),
            demo = demoMode,
        )!!
        if (launch.viaLink) {
            tuneFromViewer(launch.channel)
            fullScreen = true
        } else {
            tune(launch.channel)
        }
        return true
    }

    private fun asset(name: String) = context.assets.open(name).bufferedReader().use { it.readText() }

    /** The guide's schedules follow the clock: rebuilt each minute, off the main thread. */
    private fun startClock() {
        clockJob?.cancel()
        clockJob = scope.launch {
            while (isActive) {
                delay(60_000 - System.currentTimeMillis() % 60_000)
                lineup?.let { l -> withContext(Dispatchers.Default) { l.rebuildSchedules() } }
                scheduleTick++
                if (scheduleTick % 10L == 0L) refreshHomeRow()
                // 9 PM lifts a Watershed hold: the channel comes on the air.
                if (watershedHold) channel?.let { ch -> if (lineup?.isWatershedHold(ch) == false) tune(ch) }
            }
        }
    }

    // ── The daily refresh (startDailyRefresh, refreshLibraryIfChanged, #195) ──

    private var dailyRefreshJob: Job? = null

    /**
     * Every 15 minutes while the guide is up, once the library last loaded 6 hours ago or more
     * and the last check was as long ago, the library is read again behind the guide. Stopped
     * with the activity (MainActivity.onStop), as tvOS suspends the Apple TV's loop; the first
     * check after coming back is 15 minutes later.
     */
    fun startDailyRefresh() {
        dailyRefreshJob?.cancel()
        if (screen != Screen.Watching || demoMode) return
        dailyRefreshJob = scope.launch {
            while (isActive) {
                delay(DailyRefresh.CHECK_SECONDS * 1000)
                val now = System.currentTimeMillis() / 1000
                if (demoMode || loadingLibrary || refreshing || screen != Screen.Watching) continue
                if (DailyRefresh.due(now, prefs.lastLoadSec, prefs.lastCheckSec)) refreshIfChanged(now)
            }
        }
    }

    fun stopDailyRefresh() {
        dailyRefreshJob?.cancel()
        dailyRefreshJob = null
    }

    /**
     * The 6-hour refresh, made to ask before it scans: on Plex an unchanged signature on a scan
     * under a day old skips it. Jellyfin and Emby have no signature and always scan.
     */
    private suspend fun refreshIfChanged(now: Long) {
        prefs.lastCheckSec = now
        val age = now - prefs.lastLoadSec
        val t0 = SystemClock.elapsedRealtime()
        val current = currentSignature()
        if (DailyRefresh.shouldSkip(age, prefs.librarySignature, current)) {
            Log.i(TAG, "REFRESH: library unchanged on server (${age / 3600}h since scan, checked in ${SystemClock.elapsedRealtime() - t0} ms), skipping rebuild")
            return
        }
        Log.i(TAG, "REFRESH: ${age / 3600}h since scan, signature ${if (current == null) "unavailable" else "changed"}, reloading in background")
        refreshInBackground(selectedServers, scannedItems)
    }

    /** Every Plex server's signature as one (currentLibrarySignature); null on Jellyfin and Emby, or when a server can't say. */
    private suspend fun currentSignature(): String? {
        if (mbServer != null || demoMode) return null
        val servers = selectedServers.takeIf { it.isNotEmpty() } ?: return null
        val library = PlexLibrary(plex)
        val parts = servers.map { server ->
            val stamps = runCatching { library.stamps(server) }.getOrNull() ?: return null
            DailyRefresh.signature(server.machineIdentifier, stamps) ?: return null
        }
        return DailyRefresh.combine(parts)
    }

    /**
     * A load or refresh finished: the clock and baseline the daily refresh reads. An abandoned
     * scan is backdated a day, so the next check reads it again, and carries no signature.
     */
    private suspend fun markLoaded(abandoned: Boolean, recheck: Boolean = false) {
        val now = System.currentTimeMillis() / 1000
        // `recheck`: a library or server is left to the server (GapStreak). No signature, so the 6-hour check reads it again instead of
        // skipping on an unchanged signature for up to a day: a library that came back up is picked up there.
        prefs.librarySignature = if (abandoned || recheck) null else currentSignature()
        prefs.lastLoadSec = if (abandoned) now - DailyRefresh.FORCE_AFTER_SECONDS else now
        prefs.lastCheckSec = now
    }

    // ── Watching ─────────────────────────────────────────────────────────

    fun tune(ch: GuideChannel) {
        val l = lineup ?: return
        channel = ch
        // The viewer chose a channel: count again (ChannelFailureRun.reset).
        failureRun.reset()
        skipsInRow = 0
        tuneCount++
        flushWatch()
        if (ch.weather) return tuneWeather()
        weather.deactivate()
        playback.channelNumber = ch.number
        playback.channelName = ch.name
        play(l.tune(ch))
    }

    /** LOCAL WEATHER: no programme. What was playing stops, and the app draws the loop and plays its own music. */
    private fun tuneWeather() {
        audioChosenFor = null
        lastTracks = null
        skipJob?.cancel()
        failure = null
        watershedHold = false
        item = null
        delivery = null
        watchReporter.stop()
        playback.stop()
        weather.activate()
    }

    private fun play(picked: Pick?) {
        // The programme as the servers are NOW: a lineup built by a read that was already running when a server moved still names the
        // old address, and this is the one place every start passes through (#399).
        val pick = picked?.let { p -> placed(listOf(p.item)).firstOrNull()?.let { p.copy(item = it) } ?: p }
        audioChosenFor = null
        lastTracks = null
        // An audio track chosen in Now Playing was for that programme only.
        playback.player.trackSelectionParameters = playback.player.trackSelectionParameters.buildUpon()
            .clearOverridesOfType(C.TRACK_TYPE_AUDIO).build()
        skipJob?.cancel()
        failure = null
        watershedHold = false
        item = pick?.item
        delivery = null
        if (pick == null) {
            watchReporter.stop()
            playback.stop()
            val ch = channel
            if (ch != null && lineup?.isWatershedHold(ch) == true) {
                Log.i(TAG, "WATERSHED HOLD on CH ${ch.number}")
                watershedHold = true
            } else {
                failure = PlaybackFailure.NoPlayableSource(backendName)
            }
            return
        }
        if (demoMode) demoBlockEndSec = System.currentTimeMillis() / 1000.0 - pick.seekSeconds + pick.item.slotSeconds.toLong()
        watchReporter.begin(pick.item, pick.seekSeconds, reportServer(pick.item))
        playback.play(pick.item, pick.seekSeconds)
    }

    /** The next channel in guide order, wrapping, as AppState.nextChannel. */
    fun nextChannel() = step(1)

    /** The previous channel in guide order, wrapping, as AppState.previousChannel. */
    fun previousChannel() = step(-1)

    private fun step(by: Int) {
        val list = lineup?.channels ?: return
        if (list.isEmpty()) return
        val i = list.indexOfFirst { it.id == channel?.id }
        tuneFromViewer(list[Math.floorMod(i + by, list.size)], if (by > 0) AnalyticsTuneMethod.NEXT else AnalyticsTuneMethod.PREVIOUS)
    }

    // ── Links that tune a channel (#194, DeepLink) ──────────────────────

    /** A link that came before the guide was up (a cold start, or during a load); applied by [show]. */
    private var pendingLink: String? = null

    /**
     * `nostalgex://channel/<id>`: the channel it names, by id then number, tuned full screen
     * (the Roku's DeepLink). A link that names no channel leaves the guide as it is. One that
     * arrives before the guide is up waits for it.
     */
    fun openLink(uri: String?) {
        val contentId = DeepLink.contentId(uri) ?: return
        Log.i(TAG, "LINK channel $contentId")
        if (screen != Screen.Watching || lineup == null || demoMode) {
            pendingLink = contentId
            return
        }
        applyLink(contentId)
    }

    private fun applyLink(contentId: String) {
        val list = lineup?.channels ?: return
        val i = DeepLink.channelIndex(list, { it.id }, { it.number }, contentId)
        if (i < 0) {
            Log.i(TAG, "LINK channel $contentId names no channel in the guide; leaving it as it is")
            return
        }
        closeSettings()
        tuneFromViewer(list[i])
        fullScreen = true
    }

    // ── OPEN ON LAST CHANNEL (I-017, LaunchChannelMemory) ────────────────

    var openOnLastChannel by mutableStateOf(prefs.openOnLastChannel)
        private set

    fun toggleOpenOnLastChannel() {
        openOnLastChannel = !openOnLastChannel
        prefs.openOnLastChannel = openOnLastChannel
    }

    // ── OPEN ON WEATHER (N-100, OpenOnWeather) ───────────────────────────

    var openOnWeather by mutableStateOf(prefs.openOnWeather)
        private set

    /** Why the OPEN ON WEATHER row can't be used right now (CHANNEL OFF, NO LOCATION), or null when it can. */
    val openOnWeatherBlocker: String? get() = OpenOnWeather.blocker(weather.channelOn, weather.place != null)

    fun toggleOpenOnWeather() {
        if (openOnWeatherBlocker != null) return
        openOnWeather = !openOnWeather
        prefs.openOnWeather = openOnWeather
    }

    /** GUIDE TIMEOUT (#290): 5 MIN unless the viewer chose otherwise. */
    var guideTimeout by mutableStateOf(prefs.guideTimeout)
        private set

    /** One press on the row: OFF, 5 MIN, 15 MIN, and round again. */
    fun cycleGuideTimeout() {
        guideTimeout = guideTimeout.next
        prefs.guideTimeout = guideTimeout
    }

    /** The last remote press anywhere (the Apple TV's RemoteActivityMonitor); MainActivity notes every key. */
    private var lastRemoteActivityMs = SystemClock.elapsedRealtime()

    fun noteRemoteActivity() {
        lastRemoteActivityMs = SystemClock.elapsedRealtime()
    }

    /**
     * Every 5 s, as the Apple TV's timer: a guide left alone that long, in front of the viewer
     * with a channel playing, goes full screen on the playing channel, the same as Select on it.
     */
    private val guideTimeoutJob = scope.launch {
        while (true) {
            delay(GuideTimeout.CHECK_MS)
            val frontmost = screen == Screen.Watching && !fullScreen && !settingsOpen
            // CH 299 counts as playing like a film does (#343): its picture is the app's own, over an idle player.
            val playing = GuideTimeout.channelIsPlaying(channel != null, playback.player.isPlaying, weather.onScreen)
            if (GuideTimeout.shouldGoFullScreen(guideTimeout, lastRemoteActivityMs, SystemClock.elapsedRealtime(), frontmost, playing)) {
                Log.i(TAG, "GUIDE TIMEOUT: ${guideTimeout.label} with no press on the guide; full screen on CH ${channel?.number}")
                fullScreen = true
            }
        }
    }

    /**
     * N-016: Jellyfin's hidden libraries have a row each (off until switched on), and the one switch for all of them is gone. A viewer who had
     * it on keeps the same libraries on: once the hidden libraries are known, each one not turned off by hand goes into the included list, and
     * the old switch is cleared. With them not yet known (the includeHidden ask failed) nothing changes and the switch waits for the next read.
     */
    private suspend fun carryOverHiddenSwitch(mb: MediaBrowserServer, known: MediaBrowserLibrary.Listing? = null) {
        if (!prefs.hasLegacyHiddenSwitch) return
        val on = prefs.includeHiddenLibraries
        val listing = if (on) known ?: runCatching { mediaBrowser.listing(mb, selectedServers.first().machineIdentifier, askHidden = true) }.getOrNull() else null
        if (on && listing == null) return
        val (state, done) = LibraryPicker.carryOverHiddenSwitch(on, listing?.hiddenKnown ?: true, listing?.sections ?: emptyList(), pickerState)
        if (state != pickerState) saveChoices(state)
        if (done) prefs.clearLegacyHiddenSwitch()
        Log.i(TAG, "HIDDEN LIBRARIES the old switch was ${if (on) "on" else "off"}; ${if (done) "carried over: ${state.includedHidden.size} hidden library(ies) on" else "kept for the next read"}")
    }

    /**
     * A channel the viewer tuned (tuneChannelFromUser): the guide, the mini strip, channel up and
     * down. It is remembered whether or not the switch is on, so turning it on opens on what was
     * last watched. A tune the app makes on its own isn't remembered, so a launch that falls
     * back to the first channel doesn't forget the missing one. Demo mode remembers nothing.
     */
    fun tuneFromViewer(ch: GuideChannel, method: AnalyticsTuneMethod = AnalyticsTuneMethod.GUIDE) {
        track(AnalyticsEvent.ChannelTuned(ch.number, analyticsBackend, method, analyticsChannel(ch)))
        if (!demoMode) {
            val saved = LaunchChannelMemory.Saved(ch.id, ch.name)
            if (prefs.lastWatchedChannel != saved) prefs.lastWatchedChannel = saved
        }
        tune(ch)
    }

    override fun onStarted(item: MediaItem, delivery: Delivery) {
        this.delivery = delivery
        channel?.let { ch ->
            track(AnalyticsEvent.PlaybackReady(ch.number, analyticsBackend, if (delivery == Delivery.DIRECT_PLAY) AnalyticsDelivery.DIRECT_PLAY else AnalyticsDelivery.TRANSCODE, analyticsChannel(ch)))
            // A programme boundary on the same channel adds to the stay; a new channel closed the last one when it was tuned.
            if (watched?.first?.id != ch.id) { flushWatch(); watched = Triple(ch, delivery, analyticsBackend); playback.takeActiveSeconds() }
        }
        skipsInRow = 0
        watchReporter.onReady()
        // The guide follows what is on, as TunerView rebuilds on a change of current item.
        lineup?.let { l ->
            scope.launch {
                withContext(Dispatchers.Default) { l.rebuildSchedules() }
                scheduleTick++
            }
        }
    }

    /**
     * The startup watchdog saw a picture: count again. Reaching ready is not enough, as on the
     * Apple TV: a file the TV opens but can't decode reaches ready with a black screen.
     */
    override fun onPicture(item: MediaItem) {
        failureRun.reset()
        noteWatchStarted(item)
    }

    override fun onEnded(item: MediaItem) {
        val ch = channel ?: return
        // Demo mode: the clip running out says nothing about the schedule. Stay on the block
        // that is on, at the clock's position (advanceToNextItem's demo branch).
        if (demoMode) return play(lineup?.tune(ch))
        // A file plays to its end (#315): the schedule gives it its real runtime, so the next programme
        // starts at 0, and joins where the guide is only once the guide is 10 s or more into it (NaturalEnd).
        val guide = lineup?.tune(ch)
        val next = NaturalEnd.pick(item.id, lineup?.next(ch, item, fromNaturalEnd = true), guide)
        play(next)
    }

    /**
     * AppState.showFailureThenAdvance: the card for 5 s, then the next programme from where it
     * is now. The fifth failure in a row on a channel stops it, so a dead server isn't asked
     * again until the viewer tunes or selects the channel again.
     */
    /** Programmes skipped in a row on this channel with none starting (PlexDecision.SKIPS_BEFORE_STOP). */
    private var skipsInRow = 0

    /**
     * A programme neither this TV nor the server can play, for a known reason (#193: Dolby Vision
     * profile 5 on a TV with no decoder for it). It isn't a failure: no card, nothing counted
     * toward the channel's five, and the next programme straight away. A channel of nothing but
     * such titles stops after SKIPS_BEFORE_STOP in a row, with the card saying why.
     */
    override fun onSkipped(item: MediaItem, reason: String) {
        val ch = channel ?: return
        skipJob?.cancel()
        skipsInRow++
        Log.i(TAG, "SKIP ${item.title} on CH ${ch.number} ($skipsInRow in a row): $reason")
        track(AnalyticsEvent.PlaybackError(ch.number, analyticsBackend, AnalyticsPlaybackError.WATCHDOG_SKIP))
        if (skipsInRow >= PlexDecision.SKIPS_BEFORE_STOP) {
            playback.stop()
            val stopped = PlaybackFailure.ChannelStopped(PlaybackFailure.DeviceCannotRender("Dolby Vision profile 5"))
            recordVerdict(stopped.diagnosticSummary, item.title, stopped.headline)
            this.failure = stopped
            return
        }
        play(lineup?.next(ch, item, fromNaturalEnd = false))
    }

    override fun onFailed(item: MediaItem, failure: PlaybackFailure) {
        nudgeLaunch = nudgeLaunch.copy(hadPlaybackFailure = true)
        val ch = channel ?: return
        track(AnalyticsEvent.PlaybackError(ch.number, analyticsBackend, AnalyticsPlaybackError.of(failure)))
        skipJob?.cancel()
        recordVerdict(failure.diagnosticSummary, item.title, failure.headline)
        if (recoverAddressFor(ch, item, failure)) return
        afterFailure(ch, item, failure)
    }

    /** What a failed programme leads to: the channel stops after a run of them, otherwise the card shows and the next programme plays in 5 s. */
    private fun afterFailure(ch: GuideChannel, item: MediaItem, failure: PlaybackFailure) {
        if (failureRun.recordFailure(ch.id)) {
            playback.stop()
            val stopped = PlaybackFailure.ChannelStopped(failure)
            recordVerdict(stopped.diagnosticSummary, item.title, stopped.headline)
            this.failure = stopped
            return
        }
        this.failure = failure
        skipJob = scope.launch {
            delay(5_000)
            if (channel?.id == ch.id) play(lineup?.next(ch, item, fromNaturalEnd = false))
        }
    }

    // ── The last playback failure (PlaybackDiagnostics) ─────────────────

    /** The newest verdict, for "Last playback failure" under RESCAN LIBRARY (latestForSettings). */
    var lastPlaybackFailure by mutableStateOf(prefs.playbackVerdicts.firstOrNull())
        private set

    override fun onVerdict(outcome: String, title: String, detail: String) = recordVerdict(outcome, title, detail)

    /** The saved verdicts and the line in Settings, gone (#289). */
    private fun forgetPlaybackFailures() {
        prefs.playbackVerdicts = emptyList()
        lastPlaybackFailure = null
    }

    /** The servers in use now: the Jellyfin or Emby one, else the chosen Plex ones. */
    private fun serverRefs(): List<ServerSharing.Ref> =
        mbServer?.let { listOf(ServerSharing.Ref(it.serverId, it.url)) } ?: prefs.servers.map { ServerSharing.Ref(it.machineIdentifier, it.url) }

    /**
     * About to use `next`: the saved failures stay only if it shares a server with the old set
     * (ServerSharing.sharesAServer), so adding or removing one of several keeps them.
     */
    private fun forgetFailuresUnlessShared(next: List<ServerSharing.Ref>) {
        val old = serverRefs()
        if (lastPlaybackFailure == null && prefs.playbackVerdicts.isEmpty()) return
        if (ServerSharing.sharesAServer(old, next)) return
        Log.i(TAG, "PLAYBACK FAILURES forgotten: none of the ${next.size} new server(s) was in use before")
        forgetPlaybackFailures()
    }

    /** A watchdog or end-of-item decision, kept so Settings can say "device" or "server" (PlaybackDiagnostics.record). */
    private fun recordVerdict(outcome: String, title: String, detail: String) {
        val stamp = java.text.SimpleDateFormat("MMM d HH:mm", java.util.Locale.US).format(java.util.Date())
        val line = PlaybackDiagnostics.line(stamp, outcome, title, detail)
        Log.i(TAG, "WATCHDOG VERDICT: $line")
        prefs.playbackVerdicts = PlaybackDiagnostics.push(prefs.playbackVerdicts, line)
        lastPlaybackFailure = line
    }

    // ── RESCAN LIBRARY's coverage line (LibraryDiagnostics) ─────────────

    /** Movies and episodes the last scan dropped for having no runtime (skippedNoRuntimeCount). */
    var skippedNoRuntime by mutableIntStateOf(0)
        private set

    /** Where the library lands with every package on, once counted; null until then. */
    var libraryCoverage by mutableStateOf<LibraryDiagnostics.Coverage?>(null)
        private set
    private var coverageFor: Lineup? = null

    /**
     * Counts the coverage when SERVERS & ACCOUNTS opens, and again after the lineup changes
     * (ensureLibraryCoverage). Off the main thread: a package that is off has its channels
     * filtered here for the first time.
     */
    fun ensureLibraryCoverage() {
        val l = lineup ?: return
        if (demoMode || coverageFor === l) return
        coverageFor = l
        scope.launch {
            val t0 = SystemClock.elapsedRealtime()
            val c = withContext(Dispatchers.Default) { l.coverage() }
            if (lineup !== l) return@launch
            libraryCoverage = c
            c?.let { Log.i(TAG, "COVERAGE: ${it.totalOnChannels} of ${it.totalLoaded} on a channel with every package on, ${it.totalOnNoChannel} on none; counted in ${SystemClock.elapsedRealtime() - t0} ms") }
        }
    }

    fun release() {
        // A load the scope's cancel ends no longer clears its own mark (it is not current): clear it here, so Back during a long load
        // is not counted as an unfinished load at the next cold start.
        loadMark.released()
        runCatching { context.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(networkCallback) }
        scope.cancel()
        nowPlayingSession.release()
        weather.release()
        watchReporter.stop()
        playback.release()
    }

    companion object {
        private const val TAG = "Nostalgex"
        private const val JELLYFIN_PACKAGE = "org.jellyfin.androidtv"
        /** LaunchGuard reads the last launch's marker once per process. */
        private var launchRecorded = false
    }
}
