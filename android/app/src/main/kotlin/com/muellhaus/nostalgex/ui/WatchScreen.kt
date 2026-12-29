package com.muellhaus.nostalgex.ui

import androidx.compose.foundation.layout.PaddingValues
import android.view.KeyEvent as AndroidKeyEvent
import android.view.LayoutInflater
import android.view.View
import androidx.annotation.OptIn
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.focusProperties
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.composed
import com.muellhaus.nostalgex.engine.DesignTokens
import com.muellhaus.nostalgex.engine.HeaderNotice
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.muellhaus.nostalgex.engine.RetroPicture
import com.muellhaus.nostalgex.engine.ScreenAwakePolicy
import com.muellhaus.nostalgex.engine.SeasonalInviteSize
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.zIndex
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import androidx.media3.ui.SubtitleView
import com.muellhaus.nostalgex.playback.CaptionLook
import androidx.tv.material3.Text
import com.muellhaus.nostalgex.AppModel
import com.muellhaus.nostalgex.R
import com.muellhaus.nostalgex.engine.DailyManifest
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.ui.graphics.drawscope.clipPath
import com.muellhaus.nostalgex.engine.GuideCursor
import com.muellhaus.nostalgex.engine.UpNextLabel
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import com.muellhaus.nostalgex.engine.GuideStripes
import com.muellhaus.nostalgex.engine.GuideTextMetrics
import com.muellhaus.nostalgex.engine.InfoPanelLayout
import com.muellhaus.nostalgex.engine.InfoPanelSection
import com.muellhaus.nostalgex.engine.GuideChannel
import com.muellhaus.nostalgex.engine.ChannelConfig
import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.PlaybackFailure
import com.muellhaus.nostalgex.engine.Schedule
import com.muellhaus.nostalgex.engine.Season
import com.muellhaus.nostalgex.engine.ScheduleEntry
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

// The Apple TV app's tuner (TunerView.swift, InfoPanelView.swift, ChannelGuideView.swift) and
// full screen (PlayerView.swift), at its measurements. Sizes are the Apple TV's points on a
// 1920 x 1080 screen, scaled to this one by LocalUnit.

/** One Apple TV point at 1920 x 1080, on this screen. */
internal val LocalUnit = staticCompositionLocalOf { 0.5.dp }

@Composable
internal fun u(n: Number): Dp = LocalUnit.current * n.toFloat()

@Composable
internal fun sp(n: Number): TextUnit = with(LocalDensity.current) { (LocalUnit.current * n.toFloat()).toSp() }

@Composable
internal fun font(family: FontFamily, size: Number, color: Color, tracking: Number = 0) =
    TextStyle(fontFamily = family, fontSize = sp(size), color = color, letterSpacing = sp(tracking))

internal fun hex(s: String?): Color =
    runCatching { Color(android.graphics.Color.parseColor(s ?: "#FFE500")) }.getOrDefault(Color(0xFFFFE500))

internal val GuideBackground = Color(0.05f, 0.05f, 0.12f)
private val PanelTop = Color(0.04f, 0.04f, 0.10f)
internal val BrandCyan = Color(0f, 0.831f, 1f)
private val Yellow = Color(0xFFFFE500)

// The Apple TV 1.0.32 grid (#268). The column is its 340, to be checked against its
// screenshots when they land on main: the width is what lets three-digit numbers and 22 pt
// names fit.
private const val CHANNEL_COLUMN = 340
/** 24-hour horizon in 30-minute slots, four visible: Left and Right scroll up to 44 slots on. */
private const val MAX_SLOT_OFFSET = 44
private const val VISIBLE_SECONDS = 7200L
/** The seasonal invite's focus id (ChannelGuideView.seasonalRowID): no channel's id is negative. */
private const val SEASONAL_ROW_ID = -900

private val clock = DateTimeFormatter.ofPattern("h:mm a")
private fun time(sec: Long) = clock.format(Instant.ofEpochSecond(sec).atZone(ZoneId.systemDefault()))

internal fun formatTime(totalSeconds: Long): String {
    val h = totalSeconds / 3600
    val m = (totalSeconds % 3600) / 60
    val s = totalSeconds % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}

private fun nowSec() = System.currentTimeMillis() / 1000.0

/** The seconds clock the progress bars, the OSD and the now line read. */
@Composable
internal fun ticking(): Double {
    var now by remember { mutableStateOf(nowSec()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(1000 - System.currentTimeMillis() % 1000)
            now = nowSec()
        }
    }
    return now
}

/**
 * The tuner, or full screen. One PlayerView serves both: it sits in the tuner's 4:3 box and
 * fills the screen in full screen, so changing modes never restarts the stream.
 */
@OptIn(UnstableApi::class)
@Composable
fun WatchScreen(model: AppModel) {
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black)) {
        val unit = maxWidth / 1920f
        CompositionLocalProvider(LocalUnit provides unit, LocalGuideText provides model.guideTextSize.metrics) {
            val height = maxHeight / unit
            // TunerView: the top section is 51.43% of the screen; the picture is 4:3 at that height.
            val videoHeight = height * 0.5143f
            val videoWidth = minOf(1920f, videoHeight * 4f / 3f)
            val panelWidth = 1920f - videoWidth

            // The row the guide should put focus on, and a counter that asks it to.
            var focusTarget by remember { mutableIntStateOf(model.channel?.id ?: -1) }
            var focusRequest by remember { mutableIntStateOf(0) }
            var focusedId by remember { mutableStateOf<Int?>(null) }
            var osdUntil by remember { mutableLongStateOf(0L) }
            var overlay by remember { mutableStateOf(Overlay.NONE) }
            var picker by remember { mutableStateOf<PanelPicker?>(null) }
            var sidebarOpen by remember { mutableStateOf(false) }
            /** The seasonal package the invite's question is asking about (ChannelGuideView's confirmationDialog). */
            var asking by remember { mutableStateOf<ChannelConfig.Bundle?>(null) }
            fun flashOsd() { osdUntil = System.currentTimeMillis() + 8000 }
            fun focusLive() {
                focusTarget = model.channel?.id ?: return
                focusRequest++
            }

            // The OSD shows on entering full screen and on each new programme (PlayerView's onAppear, onChange of currentItem).
            LaunchedEffect(model.tuneCount, model.fullScreen, model.item) { if (model.fullScreen) flashOsd() }
            LaunchedEffect(model.fullScreen) { if (!model.fullScreen) overlay = Overlay.NONE }
            // A switch's load ended and the new guide is up: focus goes to its live row, as a fresh screen would have (guideLoad).
            LaunchedEffect(model.guideEpoch) { if (model.guideEpoch > 0) { model.channel?.id?.let { focusTarget = it }; focusRequest++ } }
            LaunchedEffect(overlay) { if (overlay != Overlay.PANEL) picker = null }

            // Back closes the strip or the panel first (PlayerView's onExitCommand), then leaves full
            // screen; in the guide it goes to the live row, and from there leaves the app
            // (GuideExitAction), which is when nothing here takes it.
            val backTakes = model.sleepGrace || asking != null || model.settingsOpen || sidebarOpen || model.fullScreen ||
                (focusedId != null && focusedId != model.channel?.id)
            fun back() {
                when {
                    // "STILL WATCHING?" takes the next key, Back included (SleepGracePrompt).
                    model.sleepGrace -> model.keepAwake()
                    // The invite's question: Back closes it, focus back on the invite.
                    asking != null -> { asking = null; focusTarget = SEASONAL_ROW_ID; focusRequest++ }
                    // Settings steps back one level at a time; from the rail it closes, back to the live row.
                    model.settingsOpen -> if (!model.settingsBack()) focusLive()
                    // The package sidebar closes back to the guide (BundleJumpSidebar's onExitCommand).
                    // Back from the bundle list closes it where the guide was, without jumping to a bundle or to the live row.
                    sidebarOpen -> { sidebarOpen = false; focusedId?.let { focusTarget = it; focusRequest++ } ?: focusLive() }
                    // An open picker first: dropping out of the panel from inside a list would lose it on a mis-press.
                    model.fullScreen && picker != null -> picker = null
                    model.fullScreen && overlay != Overlay.NONE -> overlay = Overlay.NONE
                    model.fullScreen -> { model.fullScreen = false; focusLive() }
                    else -> focusLive()
                }
            }

            Box(
                Modifier
                    .fillMaxSize()
                    .onBack(backTakes) { back() }
                    .onPreviewKeyEvent { e ->
                        val code = e.key.nativeKeyCode
                        val up = e.type == KeyEventType.KeyUp
                        // "STILL WATCHING?" takes the next key, whatever it is (SleepGracePrompt).
                        if (model.sleepGrace) {
                            if (up) model.keepAwake()
                            return@onPreviewKeyEvent true
                        }
                        when (code) {
                            // Play/Pause goes full screen from the guide, and shows the OSD there.
                            AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> {
                                if (up) { if (model.fullScreen) flashOsd() else if (model.channel != null) model.fullScreen = true }
                                true
                            }
                            else -> false
                        }
                    },
            ) {
                // Settings replaces the tuner; the programme plays on behind it, muted.
                if (model.settingsOpen) {
                    SettingsPage(model)
                    return@Box
                }
                if (!model.fullScreen) {
                    Tuner(
                        model = model,
                        panelWidth = panelWidth,
                        videoHeight = videoHeight,
                        focusTarget = focusTarget,
                        focusRequest = focusRequest,
                        onFocused = { focusedId = it },
                        onFocusTarget = { focusTarget = it; focusRequest++ },
                        sidebarOpen = sidebarOpen,
                        onSidebar = { sidebarOpen = it },
                        onInvite = { asking = it },
                    )
                }

                Box(
                    // Clipped here: the zoomed picture is wider than the box, and the PlayerView
                    // drew the overflow over the info panel.
                    (if (model.fullScreen) Modifier.fillMaxSize()
                    else Modifier.offset(x = u(panelWidth)).size(u(videoWidth), u(videoHeight))).clipToBounds(),
                ) {
                    // Black behind the full-screen picture, as the Apple TV's PlayerView: the player leaves its bars transparent, and the
                    // tuner's navy (VideoAreaView) showed in them, blue on a TV that lifts near-black. The tuner's box keeps the navy.
                    Box(Modifier.fillMaxSize().background(if (model.fullScreen) Color.Black else Color(0.02f, 0.02f, 0.05f)))
                    // RETRO MODE is on by default on the Apple TV: the picture fills its box
                    // (.resizeAspectFill), which crops a wide film to 4:3 in the tuner. Each mode
                    // has its own surface (see the layouts); the player moves between them
                    // without restarting.
                    val layout = if (model.fullScreen) R.layout.player_surface else R.layout.player_texture
                    val awake = ScreenAwakePolicy.keepsAwake(playing = model.playback.wantsToPlay, weatherOnScreen = model.weather.onScreenState)
                    // The same answer on the window's own view, so CH 299 (no video: the player is idle) holds the screen too.
                    val rootView = LocalView.current
                    DisposableEffect(awake) {
                        rootView.keepScreenOn = awake
                        onDispose { rootView.keepScreenOn = false }
                    }
                    // #375: full screen with Retro on, a picture narrower than the screen (4:3, 1.37, 1.66) is fitted to the screen's full
                    // height and centred, black bars at the sides. The picture, its 3% overscan and the CRT look are that frame's; the weather,
                    // the subtitles, the tuning card and the failure cards stay on the whole box. The guide's box is not touched.
                    val exo = model.playback.player
                    var pictureAspect by remember { mutableStateOf<Float?>(null) }
                    DisposableEffect(exo) {
                        // The last known shape is kept while a new item has none yet: no jump to full width and back on a channel change.
                        fun take(size: VideoSize) { RetroPicture.displayAspect(size.width, size.height, size.pixelWidthHeightRatio)?.let { pictureAspect = it } }
                        take(exo.videoSize)
                        val listener = object : Player.Listener {
                            override fun onVideoSizeChanged(videoSize: VideoSize) = take(videoSize)
                        }
                        exo.addListener(listener)
                        onDispose { exo.removeListener(listener) }
                    }
                    val screenWidth = this@BoxWithConstraints.maxWidth.value
                    // LOCAL WEATHER (CH 299) has no picture: no size while it is the channel, so its loop and the CRT look fill the screen and
                    // do not sit in the strip of the last programme's frame (the Apple TV's rule).
                    val aspect = if (model.channel?.weather == true) null else pictureAspect
                    val frame = if (model.fullScreen && model.retroMode) RetroPicture.fullScreenBox(screenWidth, this@BoxWithConstraints.maxHeight.value, aspect) else null
                    val frameModifier = if (frame != null && frame.width < screenWidth) Modifier.align(Alignment.Center).size(frame.width.dp, frame.height.dp) else Modifier.fillMaxSize()
                    key(layout) {
                        AndroidView(
                            factory = { ctx ->
                                (LayoutInflater.from(ctx).inflate(layout, null) as PlayerView).apply {
                                    // The player's own subtitle view sits inside its content frame, which RETRO MODE's zoom scales and crops, so the
                                    // subtitles were zoomed with the picture and could leave the screen (I-116). It stays hidden; SubtitleOverlay
                                    // below draws the cues over the whole box instead.
                                    subtitleView?.visibility = View.GONE
                                    player = model.playback.player
                                }
                            },
                            update = {
                                // ScreenAwakePolicy: the screen stays on only while a programme plays or CH 299 is on screen. It used to stay on
                                // through every screen of the app, so an idle guide, a failure card or a stopped player held it awake.
                                it.keepScreenOn = awake
                                it.resizeMode = if (model.retroMode) AspectRatioFrameLayout.RESIZE_MODE_ZOOM else AspectRatioFrameLayout.RESIZE_MODE_FIT
                                // CRT overscan (Apple TV 1.0.35, I-118): Retro scales the picture 3% past its frame, so a file's edge rows and
                                // columns never show. The view is scaled, not the subtitles (SubtitleOverlay is outside it), and the box clips.
                                val scale = if (model.retroMode) RetroPicture.OVERSCAN_SCALE else 1f
                                it.scaleX = scale
                                it.scaleY = scale
                            },
                            onRelease = { it.player = null },
                            modifier = frameModifier.clipToBounds(),
                        )
                    }
                    // LOCAL WEATHER (CH 299) has no programme: the app draws the loop over the empty player.
                    // Opaque first, so the last programme's picture (a surface keeps its last frame) never shows through.
                    if (model.channel?.weather == true) {
                        Box(Modifier.fillMaxSize().background(Color(0xFF0A0A1A)))
                        WeatherScreen(model, Modifier.fillMaxSize())
                    }
                    // Subtitles over the box, outside the zoomed frame, in the clean look (I-111, I-116).
                    SubtitleOverlay(model.playback.player, Modifier.fillMaxSize())
                    // RETRO MODE's CRT look over the picture, then the tuning card on a slow start.
                    if (model.retroMode) CrtOverlay(frameModifier)
                    TuningOverlay(
                        // While the library is read, the notice is in the guide's empty area, never over the video.
                        loading = model.item != null && model.delivery == null && model.failure == null && model.guideLoad == null,
                        retro = model.retroMode,
                        channelNumber = model.channel?.number,
                    )
                    // Smaller in the guide's box than in full screen, as the Apple TV's.
                    if (model.guideLoad == null) model.failure?.let { FailureCard(it, compact = !model.fullScreen) }
                    if (model.watershedHold) WatershedCard(compact = !model.fullScreen)
                }

                if (model.fullScreen) {
                    FullScreen(model, osdUntil = osdUntil, overlay = overlay, onOverlay = { overlay = it }, picker = picker, onPicker = { picker = it }, onFlash = ::flashOsd)
                }
                asking?.let { offer ->
                    if (!model.fullScreen) SeasonalQuestion(offer) { answer ->
                        asking = null
                        model.answerSeasonalPrompt(answer, offer)
                        // Answered, the invite goes: focus to the live row.
                        focusLive()
                    }
                }
                // The rating banner sits at the foot of the guide, taking focus on RATE; any way out puts focus back on the live row.
                if (model.ratingNudgeVisible && !model.fullScreen) {
                    Box(Modifier.fillMaxSize().padding(horizontal = u(60), vertical = u(40)), contentAlignment = Alignment.BottomCenter) {
                        RatingNudgeBanner(model, onDismissed = { focusLive() })
                    }
                }
                if (model.sleepGrace) SleepGracePrompt(model)
            }
        }
    }
}

/**
 * The subtitles, drawn over the whole box and not inside the PlayerView's content frame (I-116). With RETRO MODE on the frame is
 * zoomed to fill the box, so a subtitle view inside it was zoomed and cropped with the picture; here it is the size of the screen
 * (full screen) or of the tuner's box, and the text size follows that, as the system's captions do. The look is CaptionLook's:
 * white with an outline and no box, or the viewer's own accessibility style.
 */
@OptIn(UnstableApi::class)
@Composable
private fun SubtitleOverlay(player: Player, modifier: Modifier) {
    AndroidView(
        factory = { ctx ->
            SubtitleView(ctx).apply {
                CaptionLook.apply(this, ctx)
                val listener = object : Player.Listener {
                    override fun onCues(cueGroup: CueGroup) = setCues(cueGroup.cues)
                }
                player.addListener(listener)
                setCues(player.currentCues.cues)
                tag = listener
            }
        },
        onRelease = { (it.tag as? Player.Listener)?.let { l -> player.removeListener(l) } },
        modifier = modifier,
    )
}

// ── Full screen (PlayerView.swift) ───────────────────────────────────────

/** What full screen has open over the picture. */
internal enum class Overlay { NONE, STRIP, PANEL }


@Composable
private fun FullScreen(
    model: AppModel,
    osdUntil: Long,
    overlay: Overlay,
    onOverlay: (Overlay) -> Unit,
    picker: PanelPicker?,
    onPicker: (PanelPicker?) -> Unit,
    onFlash: () -> Unit,
) {
    val focus = remember { FocusRequester() }
    val now = ticking()
    Box(
        Modifier
            .fillMaxSize()
            .focusRequester(focus)
            .focusable()
            .onKeyEvent { e ->
                // With the strip or the panel open, their own rows take the keys.
                if (overlay != Overlay.NONE) return@onKeyEvent false
                val down = e.type == KeyEventType.KeyDown
                when (e.key.nativeKeyCode) {
                    // Left and Right change channel, wrapping (AppState.previousChannel/nextChannel).
                    AndroidKeyEvent.KEYCODE_DPAD_RIGHT, AndroidKeyEvent.KEYCODE_CHANNEL_UP -> { if (down) { model.nextChannel(); onFlash() }; true }
                    AndroidKeyEvent.KEYCODE_DPAD_LEFT, AndroidKeyEvent.KEYCODE_CHANNEL_DOWN -> { if (down) { model.previousChannel(); onFlash() }; true }
                    // Up: the mini channel strip, from the bottom. Down: Now Playing, from the top.
                    AndroidKeyEvent.KEYCODE_DPAD_UP -> { if (!down) onOverlay(Overlay.STRIP); true }
                    // (LOCAL WEATHER plays no programme, so there is no Now Playing to open.)
                    AndroidKeyEvent.KEYCODE_DPAD_DOWN -> { if (!down && model.item != null) onOverlay(Overlay.PANEL); true }
                    // OK flashes the OSD (live TV: nothing to pause).
                    AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER, AndroidKeyEvent.KEYCODE_INFO -> {
                        // LOCAL WEATHER with no location: OK is the card's SET LOCATION, and opens the same page as Settings.
                        if (!down) { if (model.channel?.weather == true && model.weather.place == null) model.openWeatherSettings() else onFlash() }
                        true
                    }
                    else -> false
                }
            },
    ) {
        val ch = model.channel
        val item = model.item
        // Always shown while nothing plays, for 8 s after a flash while something does.
        if (ch != null && item != null && (model.delivery == null || System.currentTimeMillis() < osdUntil)) {
            ChannelOsd(model, ch, item, model.lineup?.schedules?.get(ch.id), now)
        }
        when (overlay) {
            Overlay.STRIP -> MiniChannelStrip(model, onSelect = { picked ->
                model.tuneFromViewer(picked, com.muellhaus.nostalgex.engine.AnalyticsTuneMethod.MINI_STRIP)
                onOverlay(Overlay.NONE)
                onFlash()
            }, onDismiss = { onOverlay(Overlay.NONE) })
            Overlay.PANEL -> if (ch != null && item != null) NowPlayingPanel(model, ch, item, picker, onPicker, onClose = { onOverlay(Overlay.NONE) })
            Overlay.NONE -> {}
        }
    }
    // Focus comes back here whenever the strip or the panel closes.
    LaunchedEffect(overlay) { if (overlay == Overlay.NONE) runCatching { focus.requestFocus() } }
}

@Composable
private fun ChannelOsd(model: AppModel, ch: GuideChannel, item: MediaItem, schedule: Schedule?, now: Double) {
    val color = hex(ch.def.colorHex)
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomStart) {
        // The Apple TV's ChannelOSD: the poster (the Now Playing panel's 120 by 180, the same chain) beside the text block.
        Row(
            Modifier
                .background(Brush.horizontalGradient(listOf(Color.Black.copy(alpha = 0.85f), Color.Transparent)))
                .padding(u(32)),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(u(20)),
        ) {
            if (model.postersAvailable) OsdPoster(model, item)
            ChannelOsdText(ch, item, schedule, now, color)
        }
    }
}

/**
 * The full-screen card's poster (ChannelOSD's AsyncImage): the text is on screen at once, an empty frame holds the place while the poster
 * loads, and when there is none the frame goes and leaves no hole.
 */
@Composable
private fun OsdPoster(model: AppModel, item: MediaItem) {
    var poster by remember(item.ratingKey) { mutableStateOf<ImageBitmap?>(null) }
    var settled by remember(item.ratingKey) { mutableStateOf(false) }
    LaunchedEffect(item.ratingKey) { poster = model.poster(item); settled = true }
    if (settled && poster == null) return
    val shape = RoundedCornerShape(u(8))
    Box(Modifier.size(u(120), u(180)).clip(shape).background(Tokens.Row).then(if (poster != null) Modifier.border(u(2), Tokens.RestingOutline, shape) else Modifier)) {
        poster?.let { Image(it, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
    }
}

@Composable
private fun ChannelOsdText(ch: GuideChannel, item: MediaItem, schedule: Schedule?, now: Double, color: Color) {
    Column(verticalArrangement = Arrangement.spacedBy(u(8))) {
        Box(Modifier.size(u(48), u(4)).background(color))
        Text("CH ${ch.number}", style = font(DMMonoMedium, 20, color))
        // The title leads and the channel name follows smaller: viewers read this as
        // "what's playing" (PlayerView's ChannelOSD, 02ac78f). 29 and 22 as the Apple TV's.
        val headline = font(DMMonoMedium, 29, Color.White.copy(alpha = 0.95f))
        when {
            item.type == "episode" && item.episodeTitle != null ->
                Text("${item.title}  ${item.seTag ?: ""}  \"${item.episodeTitle}\"", style = headline)
            item.isMusicVideo -> Column(verticalArrangement = Arrangement.spacedBy(u(4))) {
                Text(item.title, style = headline)
                item.artist?.takeIf { it.isNotEmpty() }?.let { Text(it, style = font(DMMonoMedium, 29, Color.White.copy(alpha = 0.7f))) }
                val facts = listOfNotNull(item.year?.toString(), item.musicGenreDisplay)
                if (facts.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(u(12))) {
                    for (f in facts) Text(f, style = font(DMMonoMedium, 29, Color.White.copy(alpha = 0.55f)))
                }
            }
            else -> Text(item.title + (item.year?.let { "  $it" } ?: ""), style = headline)
        }
        Text(ch.name, style = font(DMMono, 22, Color.White.copy(alpha = 0.9f)))
        val np = schedule?.nowPlaying?.takeIf { it.item.ratingKey == item.ratingKey }
        val label = if (np != null) {
            "${formatTime(DailyManifest.liveElapsedSeconds(schedule, now) ?: 0)} / ${formatTime(maxOf(1L, item.slotSeconds.toLong()))}"
        } else formatTime(item.slotSeconds.toLong())
        Text(label, style = font(DMMono, 18, Color.Gray))
    }
}

// ── The tuner (TunerView.swift) ──────────────────────────────────────────

@Composable
private fun Tuner(
    model: AppModel,
    panelWidth: Float,
    videoHeight: Float,
    focusTarget: Int,
    focusRequest: Int,
    onFocused: (Int?) -> Unit,
    onFocusTarget: (Int) -> Unit,
    sidebarOpen: Boolean,
    onSidebar: (Boolean) -> Unit,
    onInvite: (ChannelConfig.Bundle) -> Unit,
) {
    var previewId by remember { mutableStateOf<Int?>(null) }
    // Where the guide's programme cursor is, as one instant in the focused programme (null: the live one); the info panel follows it.
    var cursor by remember { mutableStateOf<Long?>(null) }
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().height(u(videoHeight))) {
            Column(
                Modifier
                    .width(u(panelWidth))
                    .fillMaxHeight()
                    .background(Brush.linearGradient(listOf(PanelTop, GuideBackground))),
            ) {
                Spacer(Modifier.height(u(140)))
                // The focused channel, or the one on (TunerView.previewChannel). Schedules aren't
                // state, so the tick is read to redraw when they change: a channel off the air
                // for Watershed had none, and 9 PM gives it one with nothing else changing here.
                model.scheduleTick
                val lineup = model.lineup
                val ch = lineup?.channels?.firstOrNull { it.id == previewId } ?: model.channel
                val schedule = ch?.let { lineup?.schedules?.get(it.id) }
                if (ch != null && schedule != null) {
                    // A programme that is not the live one, focused in the guide: the panel shows it (I-089), with its time range.
                    val preview = GuideCursor.preview(schedule.entries, cursor, nowSec())
                    InfoPanel(model, ch, schedule, playingItem = if (ch.id == model.channel?.id) model.item else null, preview = preview)
                }
            }
            NavBar(panelWidth, model.headerNotice, onSettings = model::openSettings)
        }
        Guide(
            model = model,
            focusTarget = focusTarget,
            focusRequest = focusRequest,
            onFocused = { previewId = it; onFocused(it) },
            onCursor = { cursor = it },
            onFocusTarget = onFocusTarget,
            sidebarOpen = sidebarOpen,
            onSidebar = onSidebar,
            onInvite = onInvite,
        )
    }
}

/** TunerView's NavBar: the logo, and SETTINGS, which Up from channel one reaches. */
@Composable
private fun NavBar(panelWidth: Float, notice: HeaderNotice?, onSettings: () -> Unit) {
    // The Apple TV's TunerView NavBar: the wordmark 36 tall (about 272 wide, it is 7.5 times as wide as tall), and
    // SETTINGS as the pill every selectable thing is: 29 pt, 22 across and 6 up and down, the shared row surface and
    // selected state (3 pt cyan outline, glow, 3% lift).
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(u(PILL_CORNER))
    Row(
        Modifier.width(u(panelWidth)).height(u(140)).padding(start = u(40), end = u(40), top = u(40)),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Image(
            painterResource(R.drawable.wordmark),
            contentDescription = "Nostalgex",
            modifier = Modifier.height(u(36)).width(u(272)),
            alignment = Alignment.CenterStart,
        )
        // The header line takes the room between the wordmark and SETTINGS and is cut there: a long one (I-151's list of what is missing) pushed
        // SETTINGS off the row when it sat beside them as a third child.
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
            // The loading pattern's header line: UPDATING LIBRARY with a count while the library is read again behind the guide, then
            // GUIDE READY for a few seconds. It reads aloud when it changes.
            notice?.let {
                Text(
                    it.line,
                    style = font(DMMonoMedium, DesignTokens.Size.CAPTION, if (it is HeaderNotice.Ready || it is HeaderNotice.Incomplete) Tokens.Yellow else Tokens.Text2),
                    // Two lines at most, right-aligned: the room between the wordmark and SETTINGS holds about 38 characters, and the list of
                    // what is missing runs to 60 (the first line ends where the words allow it).
                    maxLines = 2,
                    textAlign = androidx.compose.ui.text.style.TextAlign.End,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(start = u(16), end = u(16)).semantics { liveRegion = LiveRegionMode.Polite; contentDescription = it.line },
                )
            }
        }
        Box(
            Modifier
                .zIndex(if (focused) 1f else 0f)
                .graphicsLayer { val k = if (focused) DesignTokens.Row.LIFT else 1f; scaleX = k; scaleY = k }
                // The pill's glow is the guide cursor's (round 3: radius 18 at 90% and 6 at 100%), kept close to the pill, not the shared row halo.
                .then(if (focused) Modifier.pillGlow(PILL_CORNER) else Modifier)
                .onFocusChanged { focused = it.isFocused }
                .focusable()
                .onKeyEvent { e ->
                    when (e.key.nativeKeyCode) {
                        AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> {
                            if (e.type == KeyEventType.KeyUp) onSettings()
                            true
                        }
                        else -> false
                    }
                }
                .clip(shape)
                .background(if (focused) Tokens.SelectedRow else Tokens.Row)
                .border(u(if (focused) DesignTokens.Row.SELECTED_OUTLINE.toFloat() else DesignTokens.Row.RESTING_OUTLINE), if (focused) Tokens.Cyan else Tokens.RestingOutline, shape)
                .padding(horizontal = u(22), vertical = u(6)),
        ) {
            Text("SETTINGS", style = font(DMMonoMedium, DesignTokens.Size.BODY, Tokens.Text), maxLines = 1)
        }
    }
}

// ── The info panel (InfoPanelView.swift) ─────────────────────────────────

@Composable
private fun InfoPanel(model: AppModel, ch: GuideChannel, schedule: Schedule, playingItem: MediaItem?, preview: ScheduleEntry? = null) {
    // The Apple TV's InfoPanelView at 106e8dda: gaps of 10 and 6, the order held in InfoPanelLayout.
    val color = hex(ch.def.colorHex)
    val now = ticking()
    val sectionGap = u(10)
    val innerGap = u(6)
    // Held to the room it is given and anchored to the top, as the Apple TV's panel is: a long title, an
    // artist, genres and a long description are taller than the room, and then the last line is cut.
    Column(Modifier.fillMaxSize().clipToBounds().padding(u(40))) {
        Spacer(Modifier.height(u(4)))
        Text(
            "CH %02d - %s".format(ch.number, ch.name.uppercase()),
            style = font(VT323, 36, color, tracking = 2),
            maxLines = 1,
            modifier = Modifier.padding(bottom = sectionGap),
        )
        val np = schedule.nowPlaying
        if (np == null && preview == null) return@Column
        // The item the player has, when this is the channel on: the schedule can run a few seconds apart. A programme
        // the guide's cursor is on, not the live one, is shown as it is on the schedule, with its time range (I-089).
        val item = preview?.item ?: playingItem ?: np!!.item
        val next = if (preview != null) GuideCursor.after(schedule.entries, preview) else schedule.upNext
        val isLoop = item.librarySource == "weather"
        val episodeLine = if (isLoop) item.episodeTitle.orEmpty() else if (item.type == "episode") listOfNotNull(item.seTag, item.episodeTitle?.takeIf { it.isNotEmpty() }).joinToString("  ") else ""
        val genres = item.musicGenreDisplay
        val sections = InfoPanelLayout.sections(
            hasArtist = !item.artist.isNullOrEmpty(),
            hasGenres = genres != null,
            hasEpisodeLine = episodeLine.isNotEmpty(),
            hasBadges = item.year != null || !item.contentRating.isNullOrEmpty() || item.rating > 0,
            hasUpNext = next != null,
        )
        // The poster beside the title, badges and description; the progress bar and UP NEXT under both, across the whole
        // panel (the Apple TV's InfoPanelView, appletv/integration-1115).
        val below = setOf(InfoPanelSection.PROGRESS, InfoPanelSection.UP_NEXT)
        @Composable fun renderSection(section: InfoPanelSection) { when (section) {
            InfoPanelSection.TITLE ->
                Text(item.title, style = font(DMMonoMedium, 38, Color.White), maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(bottom = innerGap))
            InfoPanelSection.ARTIST ->
                Text(item.artist.orEmpty(), style = font(DMMono, 22, Color.White.copy(alpha = 0.7f)), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(bottom = innerGap))
            InfoPanelSection.GENRES ->
                Text(genres.orEmpty(), style = font(DMMono, 22, color.copy(alpha = 0.75f)), maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(bottom = innerGap))
            InfoPanelSection.EPISODE ->
                Text(episodeLine, style = font(DMMono, 22, Color.White.copy(alpha = 0.7f)), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(bottom = innerGap))
            InfoPanelSection.DIVIDER ->
                Box(Modifier.padding(bottom = sectionGap).fillMaxWidth().height(u(1)).background(color.copy(alpha = 0.3f)))
            InfoPanelSection.BADGES ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(u(14)), modifier = Modifier.padding(bottom = sectionGap)) {
                    item.year?.let { MetaBadge(it.toString()) }
                    item.contentRating?.takeIf { it.isNotEmpty() }?.let { MetaBadge(it) }
                    if (item.rating > 0) {
                        Row(horizontalArrangement = Arrangement.spacedBy(u(6)), verticalAlignment = Alignment.CenterVertically) {
                            Text("★", style = font(DMMono, 22, Yellow))
                            Text("%.1f".format(item.rating), style = font(VT323, 24, Color.White.copy(alpha = 0.6f)))
                        }
                    }
                }
            // Always two lines tall, empty or not, so the progress bar and UP NEXT under it never move.
            InfoPanelSection.DESCRIPTION ->
                Box(Modifier.padding(bottom = sectionGap).fillMaxWidth().height(u(28 * InfoPanelLayout.DESCRIPTION_LINES))) {
                    Text(
                        item.summary,
                        style = font(DMMono, 20, Color.White.copy(alpha = 0.65f)).copy(lineHeight = sp(28)),
                        maxLines = InfoPanelLayout.DESCRIPTION_LINES,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            // LOCAL WEATHER is always live: a full bar and LIVE, no times.
            InfoPanelSection.PROGRESS -> if (isLoop) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(u(10)), modifier = Modifier.padding(bottom = sectionGap)) {
                    Box(Modifier.weight(1f).height(u(4)).clip(RoundedCornerShape(u(2))).background(color))
                    Text("LIVE", style = font(VT323, 24, Color.White.copy(alpha = 0.55f)))
                }
            } else if (preview != null) {
                // When it is on, where the progress bar is.
                Text(
                    "${time(preview.startSec)} - ${time(preview.endSec)}",
                    style = font(VT323, 24, color),
                    modifier = Modifier.padding(bottom = sectionGap),
                )
            } else {
                // The progress bar and time follow the wall clock (schedule.livePlayback).
                val total = maxOf(1L, item.slotSeconds.toLong())
                val elapsed = DailyManifest.liveElapsedSeconds(schedule, now) ?: schedule.elapsedSeconds
                val progress = (elapsed.toFloat() / total).coerceIn(0f, 1f)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(u(10)), modifier = Modifier.padding(bottom = sectionGap)) {
                    Box(Modifier.weight(1f).height(u(4)).clip(RoundedCornerShape(u(2))).background(Color.White.copy(alpha = 0.08f))) {
                        Box(Modifier.fillMaxHeight().fillMaxWidth(progress).background(color))
                    }
                    Text("${formatTime(elapsed)} / ${formatTime(total)}", style = font(VT323, 24, Color.White.copy(alpha = 0.55f)))
                }
            }
            InfoPanelSection.UP_NEXT -> next?.let { InfoUpNext(it) }
        } }
        Row(Modifier.padding(bottom = sectionGap), horizontalArrangement = Arrangement.spacedBy(u(18))) {
            if (model.postersAvailable) InfoPoster(model, item)
            Column(Modifier.weight(1f)) { for (section in sections) if (section !in below) renderSection(section) }
        }
        for (section in sections) if (section in below) renderSection(section)
    }
}

/**
 * A poster column where the server can give posters (Plex, as the Now Playing panel: the season's, then the series', then the
 * episode's frame for TV, the film's poster for films, #312). It is always there on such a server, art or not, so the text
 * beside it never moves from one programme to the next; a programme with no art shows an empty frame.
 */
@Composable
private fun InfoPoster(model: AppModel, item: MediaItem) {
    var poster by remember(item.ratingKey) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(item.ratingKey) { poster = model.poster(item) }
    Box(Modifier.size(u(120), u(180)).clip(RoundedCornerShape(u(10))).background(Tokens.Row)) {
        poster?.let { Image(it, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
    }
}

/** One plain line, the title first in the highlight colour and then the minutes: "Varsity Blues  UP NEXT IN 24 MIN". It re-reads the clock every 15 s. */
@Composable
private fun InfoUpNext(next: ScheduleEntry) {
    var nowS by remember { mutableStateOf(nowSec()) }
    LaunchedEffect(next.id) {
        while (true) { nowS = nowSec(); delay(UpNextLabel.REFRESH_MS) }
    }
    Row(
        Modifier.semantics(mergeDescendants = true) { contentDescription = UpNextLabel.line(next.item.musicDisplayLine, next.startSec - nowS) },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(next.item.musicDisplayLine, style = font(DMMono, 18, Tokens.UpNextTitle), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        // Two spaces of the title's face (a monospace character is 0.6 of its size).
        Spacer(Modifier.width(u(18 * 1.2f)))
        Text(UpNextLabel.text(next.startSec - nowS), style = font(VT323, 24, Color.White.copy(alpha = 0.5f), tracking = 3), maxLines = 1, softWrap = false)
    }
}

@Composable
private fun MetaBadge(text: String) {
    Text(
        text,
        style = font(VT323, 24, Color.White.copy(alpha = 0.7f)),
        modifier = Modifier
            .border(u(1), Color.White.copy(alpha = 0.15f), RoundedCornerShape(u(4)))
            .padding(horizontal = u(12), vertical = u(5)),
    )
}

// ── The guide (ChannelGuideView.swift) ───────────────────────────────────

@Composable
private fun Guide(
    model: AppModel,
    focusTarget: Int,
    focusRequest: Int,
    onFocused: (Int?) -> Unit,
    onCursor: (Long?) -> Unit,
    onFocusTarget: (Int) -> Unit,
    sidebarOpen: Boolean,
    onSidebar: (Boolean) -> Unit,
    onInvite: (ChannelConfig.Bundle) -> Unit,
) {
    val lineup = model.lineup
    if (lineup == null) {
        // A library is read in front of this guide (a server or library switch): the empty guide says so (GuideLoadBlock).
        model.guideLoad?.let { GuideLoadBlock(model, it) }
        return
    }
    // Read so the rows redraw when the schedules are rebuilt.
    model.scheduleTick
    val channels = lineup.channels
    // The seasonal invite sits above channel one while a seasonal package is in season and off.
    val offer = model.seasonalOffer
    val lead = if (offer != null) 1 else 0
    var slotOffset by remember { mutableIntStateOf(0) }
    var rowFocus by remember { mutableStateOf<Int?>(null) }
    // The bundle stripe at the left edge (GuideStripes): Left from the first half hour enters it, Up and Down
    // jump between bundles, Right goes back to the rows, Left again or Select opens the bundle list.
    var stripeMode by remember { mutableStateOf(false) }
    var stripeGroupIndex by remember { mutableStateOf<Int?>(null) }
    var stripeJumped by remember { mutableStateOf(false) }
    var stripeReturnRow by remember { mutableStateOf<Int?>(null) }
    var suppressFocusScroll by remember { mutableStateOf(false) }
    val stripeFocus = remember { FocusRequester() }
    val scope = rememberCoroutineScope()
    val enabled = model.enabledBundles
    val stripeGroups = remember(lineup, enabled, channels) { GuideStripes.groups(channels.map { it.id }, lineup.stripeMembership(enabled)) }
    val stripeCells = remember(stripeGroups, channels.size) { GuideStripes.rowCells(stripeGroups, channels.size) }
    val listState = rememberLazyListState(initialFirstVisibleItemIndex = maxOf(0, channels.indexOfFirst { it.id == focusTarget } + lead - 2))
    val visibleStart = lineup.windowStartSec + slotOffset * 1800L
    val now = ticking()
    // The programme cursor: Left and Right move programme by programme, Up and Down keep the column (GuideCursor).
    var cursorSec by remember { mutableStateOf<Long?>(null) }
    LaunchedEffect(cursorSec) { onCursor(cursorSec) }
    // Back on the live programme, the window at its start: after a return to the playing channel (Back, the bundle list),
    // a return from full screen, and a select (the Apple TV's resetCursorToLive).
    fun resetToLive() { cursorSec = null; slotOffset = 0 }
    LaunchedEffect(focusRequest) { resetToLive() }
    LaunchedEffect(model.fullScreen) { if (!model.fullScreen) resetToLive() }
    fun rowEntries(): List<ScheduleEntry> = rowFocus?.let { lineup.schedules[it]?.entries } ?: emptyList()
    fun moveCursorTo(entry: ScheduleEntry) {
        val n = nowSec()
        cursorSec = GuideCursor.cursorFor(entry, n)
        slotOffset = GuideCursor.windowOffset(entry, slotOffset, lineup.windowStartSec, n, MAX_SLOT_OFFSET)
    }

    fun canEnterStripe(): Boolean {
        val id = rowFocus ?: return false
        return GuideStripes.hasBundles(stripeGroups) && (id == SEASONAL_ROW_ID || channels.any { it.id == id })
    }
    fun enterStripe() {
        val row = channels.indexOfFirst { it.id == rowFocus }
        stripeReturnRow = rowFocus
        stripeJumped = false
        stripeGroupIndex = (if (row >= 0) GuideStripes.groupIndexContainingRow(row, stripeGroups) else null)
            ?: stripeGroups.indexOfFirst { it.bundle != null }.takeIf { it >= 0 }
        stripeMode = true
    }
    // Up or Down on the stripe: the guide scrolls so the previous or next bundle's first channel is at the top.
    // Focus stays on the stripe; past the last bundle it wraps to the first, and back, as the channel rows do.
    fun jumpBundle(step: Int) {
        val next = GuideStripes.neighbourIndexWrapping(stripeGroupIndex ?: return, step, stripeGroups) ?: return
        val first = stripeGroups[next].firstRow
        if (first !in channels.indices) return
        stripeGroupIndex = next
        stripeJumped = true
        // The first bundle goes to the very top, seasonal invite and all.
        val index = if (first == 0 && offer != null) 0 else first + lead
        scope.launch { listState.animateScrollToItem(index) }
    }
    // Right on the stripe: back to the row the viewer left, or the first channel of the bundle the stripe was
    // moved to. The list stays where the jump put it.
    fun returnFromStripe() {
        var target = stripeReturnRow
        val idx = stripeGroupIndex
        if (stripeJumped && idx != null && stripeGroups.indices.contains(idx) && stripeGroups[idx].firstRow in channels.indices) {
            target = channels[stripeGroups[idx].firstRow].id
        }
        if (target == null || (target != SEASONAL_ROW_ID && channels.none { it.id == target })) target = model.channel?.id ?: channels.firstOrNull()?.id
        stripeMode = false
        suppressFocusScroll = true
        scope.launch { delay(400); suppressFocusScroll = false }
        target?.let(onFocusTarget)
    }
    fun openBundleList() { stripeMode = false; onSidebar(true) }
    // Select on the stripe: the guide goes to the first channel of the bundle it is on, with focus on that row (the bundle list, on Left, is
    // where select used to go).
    fun selectBundle() {
        val target = GuideStripes.jumpTargetRow(stripeGroupIndex, stripeGroups, channels.size) ?: return
        val index = if (target == 0 && offer != null) 0 else target + lead
        stripeMode = false
        suppressFocusScroll = true
        scope.launch { listState.animateScrollToItem(index); delay(400); suppressFocusScroll = false }
        onFocusTarget(channels[target].id)
    }

    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .background(GuideBackground)
            .onPreviewKeyEvent { e ->
                val down = e.type == KeyEventType.KeyDown
                if (stripeMode && !sidebarOpen) {
                    return@onPreviewKeyEvent when (e.key.nativeKeyCode) {
                        AndroidKeyEvent.KEYCODE_DPAD_UP -> { if (down) jumpBundle(-1); true }
                        AndroidKeyEvent.KEYCODE_DPAD_DOWN -> { if (down) jumpBundle(1); true }
                        AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> { if (down) returnFromStripe(); true }
                        AndroidKeyEvent.KEYCODE_DPAD_LEFT -> { if (down) openBundleList(); true }
                        AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> { if (e.type == KeyEventType.KeyUp) selectBundle(); true }
                        else -> false
                    }
                }
                // With the sidebar open, its rows take Up and Down; Right closes it, Left does nothing.
                if (sidebarOpen) {
                    return@onPreviewKeyEvent when (e.key.nativeKeyCode) {
                        AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> { if (down) { onSidebar(false); rowFocus?.let(onFocusTarget) }; true }
                        AndroidKeyEvent.KEYCODE_DPAD_LEFT -> true
                        else -> false
                    }
                }
                when (e.key.nativeKeyCode) {
                    // Left and Right go to the previous or next programme on the row, whatever its length, and the grid
                    // moves in time to keep it in view. Left on the row's first programme goes to the bundle stripe,
                    // or opens the bundle list when there is none.
                    AndroidKeyEvent.KEYCODE_DPAD_LEFT -> {
                        if (down) {
                            val prev = GuideCursor.previous(rowEntries(), cursorSec, nowSec())
                            if (prev != null) moveCursorTo(prev) else if (canEnterStripe()) enterStripe() else onSidebar(true)
                        }
                        true
                    }
                    AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> {
                        if (down) GuideCursor.next(rowEntries(), cursorSec, nowSec())?.let(::moveCursorTo)
                        true
                    }
                    // Down off the last channel wraps to the first; Up off the first does not.
                    AndroidKeyEvent.KEYCODE_DPAD_DOWN -> {
                        if (channels.size > 1 && rowFocus == channels.last().id) {
                            if (down) onFocusTarget(channels.first().id)
                            true
                        } else false
                    }
                    else -> false
                }
            },
    ) {
        val programsWidth = maxWidth / LocalUnit.current - CHANNEL_COLUMN - GuideStripes.STRIPE_WIDTH
        Column(Modifier.fillMaxSize()) {
            GridHeader(visibleStart, programsWidth)
            Box(Modifier.fillMaxWidth().height(u(1)).background(Color.White.copy(alpha = 0.25f)))
            Box(Modifier.fillMaxSize()) {
            LazyColumn(state = listState, modifier = Modifier.fillMaxSize()) {
                if (offer != null) item(key = "seasonal-invite") {
                    SeasonalInviteRow(
                        bundle = offer,
                        requestFocus = focusTarget == SEASONAL_ROW_ID,
                        focusRequest = focusRequest,
                        onFocused = { rowFocus = SEASONAL_ROW_ID; onFocused(SEASONAL_ROW_ID) },
                        onSelect = { onInvite(offer) },
                    )
                }
                itemsIndexed(channels, key = { _, ch -> ch.id }) { index, ch ->
                    EpgRow(
                        ch = ch,
                        schedule = lineup.schedules[ch.id],
                        watershedHold = model.watershed && lineup.schedules[ch.id] == null && lineup.isWatershedHold(ch),
                        isLive = ch.id == model.channel?.id,
                        isEvenRow = index % 2 == 0,
                        programsWidth = programsWidth,
                        visibleStart = visibleStart,
                        now = now,
                        requestFocus = ch.id == focusTarget,
                        focusRequest = focusRequest,
                        cursorStart = if (ch.id == rowFocus && !stripeMode) GuideCursor.current(lineup.schedules[ch.id]?.entries.orEmpty(), cursorSec, now)?.startSec else null,
                        onFocused = {
                            rowFocus = ch.id
                            stripeMode = false
                            onFocused(ch.id)
                        },
                        onSelect = {
                            resetToLive()
                            // Selecting the channel that is on goes full screen, unless it stopped after
                            // repeated failures: then selecting it retries. Any other channel tunes.
                            if (ch.id == model.channel?.id && !model.channelStopped) model.fullScreen = true else model.tuneFromViewer(ch)
                        },
                    )
                }
            }
            GuideStripeOverlay(stripeGroups, listState, leading = if (offer != null) LocalGuideText.current.rowHeight.toFloat() else 0f, hasInvite = offer != null, rowPitch = LocalGuideText.current.rowHeight + 1f, focusedGroup = if (stripeMode) stripeGroupIndex else null, cells = stripeCells, itemsBeforeChannels = lead)
            }
        }
        // The stripe's own focus target, only while the viewer is in the stripe, so it can never be reached by accident.
        if (stripeMode) {
            Box(Modifier.width(u(GuideStripes.STRIPE_WIDTH)).fillMaxHeight().focusRequester(stripeFocus).focusable())
            LaunchedEffect(Unit) { runCatching { stripeFocus.requestFocus() } }
        }
        // The now line, across header and rows.
        val fraction = (now - visibleStart) / VISIBLE_SECONDS
        if (fraction in 0.0..1.0) {
            Box(
                Modifier
                    .offset(x = u(GuideStripes.STRIPE_WIDTH + CHANNEL_COLUMN + fraction * programsWidth))
                    .width(u(2))
                    .fillMaxHeight()
                    .background(BrandCyan),
            )
        }
        if (sidebarOpen) {
            PackageSidebar(
                targets = lineup.jumpTargets(model.enabledBundles),
                onSelect = { ch -> onSidebar(false); onFocusTarget(ch.id) },
                onSettings = { onSidebar(false); model.openSettings() },
            )
        }
    }

    // Bring the asked-for row into the middle of the guide (proxy.scrollTo(id, anchor: .center)).
    // The invite, when there is one, is the list's first item, so a channel's place is one further on.
    fun lazyIndex(id: Int?) = if (id == SEASONAL_ROW_ID && offer != null) 0 else channels.indexOfFirst { it.id == id }.let { if (it < 0) -1 else it + lead }
    LaunchedEffect(focusRequest) {
        val index = lazyIndex(focusTarget)
        if (index >= 0 && !suppressFocusScroll) listState.animateScrollToItem(maxOf(0, index - 2))
    }
    // And keep a row moved to with Up and Down there too.
    LaunchedEffect(rowFocus) {
        val index = lazyIndex(rowFocus)
        if (index >= 0 && !suppressFocusScroll) listState.animateScrollToItem(maxOf(0, index - 2))
    }
}

@Composable
private fun GridHeader(visibleStart: Long, programsWidth: Float) {
    Row(Modifier.fillMaxWidth().height(u(LocalGuideText.current.headerHeight)).background(Color(0.04f, 0.04f, 0.08f)), verticalAlignment = Alignment.CenterVertically) {
        // The Apple TV's header runs 12 points wide of the rows (its padding is outside the
        // column's frame); kept in line with the rows here, as the Roku port does.
        Spacer(Modifier.width(u(GuideStripes.STRIPE_WIDTH)))
        Text("CHANNEL", style = font(DMMonoMedium, LocalGuideText.current.channelHeading, Tokens.Text2), modifier = Modifier.width(u(CHANNEL_COLUMN)).padding(start = u(12)))
        for (i in 0 until 4) {
            Box(Modifier.width(u(programsWidth / 4)).fillMaxHeight()) {
                Box(Modifier.width(u(1)).fillMaxHeight().background(Color.White.copy(alpha = 0.2f)))
                Text(
                    time(visibleStart + i * 1800L),
                    style = font(DMMonoMedium, LocalGuideText.current.timeLabel, Tokens.Text),
                    modifier = Modifier.align(Alignment.CenterStart).padding(start = u(14)),
                )
            }
        }
    }
}

@Composable
private fun EpgRow(
    ch: GuideChannel,
    schedule: Schedule?,
    /** No schedule because Watershed emptied the channel: the row says so rather than nothing. */
    watershedHold: Boolean,
    isLive: Boolean,
    isEvenRow: Boolean,
    programsWidth: Float,
    visibleStart: Long,
    now: Double,
    requestFocus: Boolean,
    focusRequest: Int,
    /** The start of the programme the cursor is on, when this is the focused row: that cell is highlighted. */
    cursorStart: Long?,
    onFocused: () -> Unit,
    onSelect: () -> Unit,
) {
    val color = hex(ch.def.colorHex)
    var focused by remember { mutableStateOf(false) }
    val requester = remember { FocusRequester() }
    LaunchedEffect(focusRequest, requestFocus) { if (requestFocus) runCatching { requester.requestFocus() } }
    val accent = isLive || focused

    Column(Modifier.zIndex(if (focused) 1f else 0f)) {
      // The stripe has its own column at the left of the row, and the row's focus (fill, outline, glow and lift) starts
      // to the right of it, as on the Apple TV: the stripe is never inside the focus ring, and runs on unbroken through
      // the focused row. Its colours are drawn by GuideStripeOverlay, above every row, so no row's glow can wash over them.
      Box(Modifier.fillMaxWidth().height(u(LocalGuideText.current.rowHeight))) {
       Row(Modifier.fillMaxSize()) {
        Spacer(Modifier.width(u(GuideStripes.STRIPE_WIDTH)))
        Box(
            Modifier
                .weight(1f)
                // The shared focus (#267): a 3% lift and a cyan glow behind the row. A guide row is
                // as wide as the screen, so it grows from its left edge, keeping the number on screen.
                .graphicsLayer {
                    val k = if (focused) DesignTokens.Row.LIFT else 1f
                    scaleX = k; scaleY = k
                    transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 0.5f)
                }
                // The row's own focus: stepped back while a programme cell has the cursor, as it was when the row has no cell.
                .then(
                    if (!focused) Modifier
                    else if (cursorStart != null) Modifier.rowGlow(DesignTokens.RowFocus.STEPPED_BACK_GLOW_RADIUS.toFloat(), DesignTokens.RowFocus.STEPPED_BACK_GLOW_ALPHA, color)
                    else Modifier.rowGlow(DesignTokens.RowFocus.GLOW_RADIUS.toFloat(), DesignTokens.RowFocus.GLOW_ALPHA, Tokens.Cyan),
                )
                .fillMaxHeight()
                .focusRequester(requester)
                .onFocusChanged { focused = it.isFocused; if (it.isFocused) onFocused() }
                .focusable()
                // Selected on release: the press may be the one that brought this screen up.
                .onKeyEvent { e ->
                    when (e.key.nativeKeyCode) {
                        AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> {
                            if (e.type == KeyEventType.KeyUp) onSelect()
                            true
                        }
                        else -> false
                    }
                }
                // The selected-row fill under the cursor (#267), not the channel colour.
                .background(if (focused) Tokens.SelectedRow else if (isEvenRow) Color.White.copy(alpha = 0.03f) else Tokens.Guide),
        ) {
            Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(u(if (accent) 8 else 4)).fillMaxHeight().background(if (accent) color else color.copy(alpha = 0.4f)))
                Row(
                    Modifier.width(u(CHANNEL_COLUMN - (if (accent) 8 else 4))).padding(start = u(if (isLive) 8 else 6), end = u(4)),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (isLive) {
                        BoltBadge(color)
                        Spacer(Modifier.width(u(6)))
                    }
                    Text(
                        ch.number.toString(),
                        // A channel's own colour is never text (#267).
                        style = font(DMMonoMedium, LocalGuideText.current.number, Tokens.Text),
                        modifier = Modifier.width(u(LocalGuideText.current.numberWidth + 8)).padding(end = u(8)),
                        maxLines = 1,
                    )
                    Text(
                        ch.name.uppercase(),
                        style = font(DMMonoMedium, LocalGuideText.current.name, if (focused) Tokens.Text else Tokens.Text2),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Box(Modifier.width(u(1)).fillMaxHeight().background(Color.White.copy(alpha = 0.15f)))
                // The cursor's cell shows only while the row has focus: with focus on SETTINGS no cell stays lit.
                ProgramBlocks(schedule, watershedHold, color, focused, if (focused) cursorStart else null, programsWidth, visibleStart, now)
            }
            if (focused) {
                // The shared focus outline: 3 pt cyan, not the channel colour (#268).
                if (cursorStart != null) {
                    Box(Modifier.matchParentSize().padding(u(2)).border(u(DesignTokens.RowFocus.STEPPED_BACK_OUTLINE.toFloat()), color.copy(alpha = DesignTokens.RowFocus.STEPPED_BACK_OUTLINE_ALPHA), RoundedCornerShape(u(6))))
                } else {
                    Box(Modifier.matchParentSize().padding(u(2)).border(u(DesignTokens.Row.SELECTED_OUTLINE), Tokens.Cyan, RoundedCornerShape(u(6))))
                }
            }
        }
       }
      }
        Box(Modifier.fillMaxWidth().height(u(1)).background(Color.White.copy(alpha = 0.08f)))
    }
}

/** The bolt on the live channel's row (SF Symbol bolt.fill), black on the channel colour. */
@Composable
private fun BoltBadge(color: Color) {
    Box(Modifier.clip(RoundedCornerShape(u(2))).background(color).padding(horizontal = u(4), vertical = u(5))) {
        Canvas(Modifier.size(u(11), u(14))) {
            val w = size.width
            val h = size.height
            val bolt = Path().apply {
                moveTo(w * 0.62f, 0f)
                lineTo(w * 0.05f, h * 0.58f)
                lineTo(w * 0.45f, h * 0.58f)
                lineTo(w * 0.35f, h)
                lineTo(w * 0.95f, h * 0.40f)
                lineTo(w * 0.55f, h * 0.40f)
                close()
            }
            drawPath(bolt, Color.Black.copy(alpha = 0.95f))
        }
    }
}

/** ProgramRowLayout.segments: a cursor walked from the window start, so gaps keep their place and overlap is trimmed. */
private sealed interface Segment {
    val fraction: Double
    data class Gap(override val fraction: Double) : Segment
    data class Block(val entry: ScheduleEntry, override val fraction: Double) : Segment
}

private fun segments(entries: List<ScheduleEntry>, windowStart: Long, duration: Long): List<Segment> {
    val windowEnd = windowStart + duration
    val out = ArrayList<Segment>()
    var cursor = windowStart
    for (e in entries.sortedBy { it.startSec }) {
        if (cursor >= windowEnd) break
        val visStart = maxOf(e.startSec, cursor)
        val visEnd = minOf(e.endSec, windowEnd)
        if (visEnd <= visStart) continue
        if (visStart > cursor) out.add(Segment.Gap((visStart - cursor).toDouble() / duration))
        out.add(Segment.Block(e, (visEnd - visStart).toDouble() / duration))
        cursor = visEnd
    }
    return out
}

private fun entryTitle(e: ScheduleEntry): String =
    // LOCAL WEATHER's bar: its name and the temperature now, not the place (the info panel has that).
    if (e.item.librarySource == "weather") listOfNotNull(e.item.title, e.item.seTag).joinToString("  ")
    else if (e.item.type == "episode") listOfNotNull(e.item.title, e.item.episodeTitle).joinToString(": ") else e.item.title

@Composable
private fun ProgramBlocks(schedule: Schedule?, watershedHold: Boolean, color: Color, focused: Boolean, cursorStart: Long?, programsWidth: Float, visibleStart: Long, now: Double) {
    // Clipped to the programme area: the cursor cell's glow never reaches the channel column, the bundle stripe or the rows above and below.
    Row(Modifier.width(u(programsWidth)).fillMaxHeight().clipToBounds()) {
        if (schedule == null) {
            // ChannelGuideView's watershedRowPlaceholder.
            if (watershedHold) Row(Modifier.fillMaxSize().background(Color.White.copy(alpha = 0.02f)), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(u(1)).fillMaxHeight().background(Color.White.copy(alpha = 0.12f)))
                Text("BROADCASTS RESUME AT 9 PM", style = font(DMMonoMedium, LocalGuideText.current.placeholder, Tokens.Text2), maxLines = 1, modifier = Modifier.padding(start = u(14)))
            }
            return@Row
        }
        for (segment in segments(schedule.entries, visibleStart, VISIBLE_SECONDS)) {
            val width = u(maxOf(segment.fraction * programsWidth, 1.0))
            when (segment) {
                is Segment.Gap -> Spacer(Modifier.width(width))
                is Segment.Block -> {
                    val e = segment.entry
                    val isPast = e.endSec < now && !e.isNowPlaying
                    // The cursor's programme is a cell of its own: lifted off the row, filled and ringed in cyan, so the
                    // viewer always sees which programme Left and Right have reached.
                    val isCursor = cursorStart != null && e.startSec == cursorStart
                    val cursorShape = RoundedCornerShape(u(DesignTokens.Cursor.CORNER))
                    Row(
                        Modifier
                            .width(width)
                            .fillMaxHeight()
                            .zIndex(if (isCursor) 1f else 0f)
                            .then(if (isCursor) Modifier.padding(u(DesignTokens.Cursor.RING_INSET)).cursorGlow().clip(cursorShape).background(Tokens.Cyan.copy(alpha = DesignTokens.Cursor.FILL_ALPHA)).border(u(DesignTokens.Cursor.RING.toFloat()), Tokens.Cyan, cursorShape) else Modifier)
                            .background(
                                when {
                                    isCursor -> Color.Transparent
                                    // Kept at 25% when focused: white titles stay at 4.5:1 on a bright channel colour.
                                    // LOCAL WEATHER's bar is the row colour at 13% (the web tuner's): it is always on, so it is the quietest fill.
                                    e.isNowPlaying && e.item.librarySource == "weather" -> color.copy(alpha = 0.13f)
                                    e.isNowPlaying -> color.copy(alpha = 0.25f)
                                    isPast -> Color.White.copy(alpha = 0.02f)
                                    else -> Color.Transparent
                                },
                            ),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(Modifier.width(u(1)).fillMaxHeight().background(Color.White.copy(alpha = 0.12f)))
                        Text(
                            entryTitle(e),
                            style = font(
                                DMMonoMedium, LocalGuideText.current.title,
                                // White for the live programme and the focused row; every other title,
                                // past or upcoming, textDim (#268).
                                if (e.isNowPlaying || focused || isCursor) Tokens.Text else Tokens.TextDim,
                            ),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(start = u(14)),
                        )
                    }
                }
            }
        }
    }
}

// ── The package sidebar (ChannelGuideView.swift's BundleJumpSidebar) ──────

/** Left at the guide's first half hour: SETTINGS, then each package on. A package jumps to its first channel. */
@Composable
private fun PackageSidebar(
    targets: List<Pair<ChannelConfig.Bundle, GuideChannel>>,
    onSelect: (GuideChannel) -> Unit,
    onSettings: () -> Unit,
) {
    val first = remember { FocusRequester() }
    Row(Modifier.fillMaxHeight()) {
        Column(
            Modifier
                .width(u(380))
                .fillMaxHeight()
                .background(Tokens.Panel),
        ) {
            Text(
                "BUNDLES",
                style = font(DMMonoMedium, LocalGuideText.current.packageHeading, Tokens.Text2),
                modifier = Modifier.padding(horizontal = u(24), vertical = u(18)),
            )
            // 6 between rows, with room for the selected row's lift and glow (#270).
            LazyColumn(verticalArrangement = Arrangement.spacedBy(u(6)), contentPadding = PaddingValues(horizontal = u(16), vertical = u(4))) {
                item(key = "settings") {
                    // A row of the list, first, so Up from the first package reaches it. Its accent is cyan.
                    SidebarRow("\u2699  SETTINGS", Tokens.Cyan, Modifier, onSettings)
                    Box(Modifier.padding(top = u(6)).fillMaxWidth().height(u(1)).background(Color.White.copy(alpha = 0.1f)))
                }
                itemsIndexed(targets, key = { _, t -> t.first.id }) { i, (bundle, ch) ->
                    SidebarRow(bundle.name, hex(ch.def.colorHex), if (i == 0) Modifier.focusRequester(first) else Modifier) { onSelect(ch) }
                }
            }
        }
        Box(Modifier.width(u(1)).fillMaxHeight().background(Color.White.copy(alpha = 0.1f)))
    }
    // The sidebar opens on the first package.
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
}

/**
 * A row of the bundle list (#270): the shared row (resting #141B33 with a 1.5 pt outline;
 * selected #0B2A3A with a 3 pt cyan outline, glow and lift), 64 tall, 22 pt text in white when
 * selected and text-2 at rest. The bundle's own colour is a stripe down the left edge, not text.
 */
@Composable
private fun SidebarRow(title: String, color: Color, modifier: Modifier, onSelect: () -> Unit) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(u(DesignTokens.Row.CORNER))
    Box(
        modifier
            .fillMaxWidth()
            .zIndex(if (focused) 1f else 0f)
            .graphicsLayer { val k = if (focused) DesignTokens.Row.LIFT else 1f; scaleX = k; scaleY = k }
            .then(if (focused) Modifier.cyanGlow() else Modifier)
            .height(u(LocalGuideText.current.rowHeight))
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .onKeyEvent { e ->
                when (e.key.nativeKeyCode) {
                    AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> {
                        if (e.type == KeyEventType.KeyUp) onSelect()
                        true
                    }
                    else -> false
                }
            }
            .clip(shape)
            .background(if (focused) Tokens.SelectedRow else Tokens.Row)
            .border(u(if (focused) DesignTokens.Row.SELECTED_OUTLINE.toFloat() else DesignTokens.Row.RESTING_OUTLINE), if (focused) Tokens.Cyan else Tokens.RestingOutline, shape),
    ) {
        Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(u(14))) {
            Box(Modifier.width(u(if (focused) 8 else 4)).fillMaxHeight().background(if (focused) color else color.copy(alpha = 0.4f)))
            Text(title, style = font(DMMonoMedium, LocalGuideText.current.packageRowText, if (focused) Tokens.Text else Tokens.Text2), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// ── GUIDE TEXT SIZE (GuideTextSize.swift, Roku's GuideText.brs) ──────────

// The step's sizes are in the engine (GuideTextSize.kt, GuideTextMetrics): only text changes, so a step never moves a row or a block.

internal val LocalGuideText = staticCompositionLocalOf { GuideTextMetrics.NORMAL }

// ── CONNECTION FAILED and NO CHANNELS FOUND (Plex90App.swift) ──────────────

/** The library failed to load: the Apple TV's CONNECTION FAILED, the reason, RETRY and SETTINGS. */
@Composable
fun ConnectionFailedScreen(model: AppModel, message: String) = StatusScreen(model) {
    Text("CONNECTION FAILED", style = font(DMMonoMedium, 28, Color.Red.copy(alpha = 0.8f)))
    Text(message, style = font(DMMono, 18, Color.White.copy(alpha = 0.5f)), textAlign = TextAlign.Center, modifier = Modifier.widthIn(max = u(1200)))
    Row(horizontalArrangement = Arrangement.spacedBy(u(16))) {
        OnboardingButton("RETRY", primary = true, focusFirst = true, onClick = model::start)
        OnboardingButton("SETTINGS", primary = false, onClick = model::openSettings)
    }
}

/** No package fills a channel: the Apple TV's two lines and OPEN SETTINGS. */
@Composable
fun NoChannelsScreen(model: AppModel) = StatusScreen(model) {
    Text("NO CHANNELS FOUND", style = font(DMMonoMedium, 28, Color.White.copy(alpha = 0.6f)))
    Text(
        "Your library didn't have enough content to fill any channels.\nOpen Settings to see which bundles your library supports.",
        style = font(DMMono, 18, Color.White.copy(alpha = 0.3f)),
        textAlign = TextAlign.Center,
    )
    OnboardingButton("OPEN SETTINGS", primary = true, focusFirst = true, onClick = model::openSettings)
}

/** The logo over a status, on black; Settings opens over it, and Back closes Settings. */
@Composable
private fun StatusScreen(model: AppModel, content: @Composable () -> Unit) {
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black)) {
        CompositionLocalProvider(LocalUnit provides maxWidth / 1920f) {
            Box(
                Modifier
                    .fillMaxSize()
                    .onBack(model.settingsOpen) { model.settingsBack() },
                contentAlignment = Alignment.Center,
            ) {
                if (model.settingsOpen) SettingsPage(model)
                else Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(u(32))) {
                    Image(painterResource(R.drawable.wordmark), contentDescription = "Nostalgex", modifier = Modifier.width(u(540)))
                    content()
                }
            }
        }
    }
}

/**
 * OnboardingButtonStyle: cyan outline (primary) or a faint one (secondary), and a solid cyan
 * slab with dark text, a little larger, when focused.
 */
@Composable
internal fun OnboardingButton(
    label: String,
    primary: Boolean,
    focusFirst: Boolean = false,
    fontSize: Int = 24,
    fullWidth: Boolean = false,
    /** A cyan outline instead of the slab, for a screen whose main thing is a code. */
    quietFocus: Boolean = false,
    requester: FocusRequester = remember { FocusRequester() },
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(u(14))
    val slab = focused && !quietFocus
    val style = font(
        DMMonoMedium, fontSize,
        when {
            slab -> Color(0f, 0.06f, 0.09f)
            focused -> Color.White
            primary -> BrandCyan
            else -> Color.White.copy(alpha = 0.62f)
        },
        tracking = 1,
    ).copy(textAlign = TextAlign.Center)
    // A label too long for its button shrinks to as little as 60%, as minimumScaleFactor(0.6).
    BasicText(
        label,
        style = style,
        maxLines = 1,
        autoSize = TextAutoSize.StepBased(minFontSize = style.fontSize * 0.6f, maxFontSize = style.fontSize),
        modifier = Modifier
            .focusRequester(requester)
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .onKeyEvent { e ->
                when (e.key.nativeKeyCode) {
                    AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> {
                        if (e.type == KeyEventType.KeyUp) onClick()
                        true
                    }
                    else -> false
                }
            }
            .graphicsLayer { scaleX = if (focused) (if (quietFocus) 1.04f else 1.07f) else 1f; scaleY = scaleX }
            .then(if (fullWidth) Modifier.fillMaxWidth() else Modifier)
            .clip(shape)
            .background(if (slab) BrandCyan else Color.White.copy(alpha = if (focused) 0.07f else 0.03f))
            .then(
                when {
                    focused && quietFocus -> Modifier.border(u(3), BrandCyan, shape)
                    focused -> Modifier
                    else -> Modifier.border(u(if (primary) 2.5 else 1.5), if (primary) BrandCyan.copy(alpha = 0.75f) else Color.White.copy(alpha = 0.28f), shape)
                },
            )
            .padding(horizontal = u(36), vertical = u(if (primary) 24 else 20)),
    )
    if (focusFirst) LaunchedEffect(Unit) { runCatching { requester.requestFocus() } }
}

// ── The seasonal invite (ChannelGuideView.swift's SeasonalInviteRow) ────

/** Each season its own colour, so the invite reads as part of that season, not a notice. */
private fun seasonAccent(bundle: ChannelConfig.Bundle) = when (bundle.id) {
    "seasonal" -> Color(0xFFFF6B00)        // pumpkin
    "tis-the-season" -> Color(0xFFE74C3C)  // holiday red
    else -> Color(0xFFFFE500)
}

/**
 * The invite above channel one while a seasonal package is in season and off. Exactly one
 * channel row high, so the guide still reads as a grid: the outline, the fill and the pill do
 * the separating. Nothing is added to anyone's lineup until they answer its question.
 */
@Composable
private fun SeasonalInviteRow(
    bundle: ChannelConfig.Bundle,
    requestFocus: Boolean,
    focusRequest: Int,
    onFocused: () -> Unit,
    onSelect: () -> Unit,
) {
    val accent = seasonAccent(bundle)
    var focused by remember { mutableStateOf(false) }
    val requester = remember { FocusRequester() }
    LaunchedEffect(focusRequest, requestFocus) { if (requestFocus) runCatching { requester.requestFocus() } }
    val shape = RoundedCornerShape(u(6))
    Box(
        Modifier
            .zIndex(1f)
            .fillMaxWidth()
            .height(u(LocalGuideText.current.rowHeight))
            .focusRequester(requester)
            .onFocusChanged { focused = it.isFocused; if (it.isFocused) onFocused() }
            .focusable()
            .onKeyEvent { e ->
                when (e.key.nativeKeyCode) {
                    AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> {
                        if (e.type == KeyEventType.KeyUp) onSelect()
                        true
                    }
                    else -> false
                }
            }
            .background(if (focused) accent else accent.copy(alpha = 0.22f)),
    ) {
        Box(Modifier.matchParentSize().padding(u(2)).border(u(if (focused) 4 else 2), accent, shape))
        Box(Modifier.width(u(if (focused) 8 else 4)).fillMaxHeight().background(accent))
        // Both lines are the channel name's size and face at this GUIDE TEXT SIZE (SeasonalInviteSize), so the invite is part of the
        // grid at every step. One line always: when the headline and the pill do not both fit, the headline goes and the pill stays.
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val text = LocalGuideText.current
            val size = SeasonalInviteSize.textSize(text)
            val padH = SeasonalInviteSize.padH(size)
            val padV = SeasonalInviteSize.padV(size)
            val headline = Season.headline(bundle, java.time.LocalDateTime.now())
            // No second "THE" in front of a name that has its own: TIS THE SEASON read "ADD THE TIS THE SEASON BUNDLE".
            // (The Apple TV says the same; this is Android only.)
            val article = if (bundle.name.startsWith("THE ") || bundle.name.startsWith("TIS THE ")) "" else "THE "
            val cta = "PRESS TO ADD $article${bundle.name} BUNDLE"
            val headStyle = font(DMMonoMedium, size, if (focused) Color.Black else accent)
            val pillStyle = font(DMMonoMedium, size, if (focused) Color.Black.copy(alpha = 0.65f) else Color.Black)
            val measurer = rememberTextMeasurer()
            val unitPx = with(LocalDensity.current) { u(1).toPx() }
            val headlineW = measurer.measure(headline, headStyle, maxLines = 1).size.width / unitPx.toDouble()
            val pillW = measurer.measure(cta, pillStyle, maxLines = 1).size.width / unitPx.toDouble() + 2 * padH
            val showHeadline = SeasonalInviteSize.fits(headlineW, pillW, constraints.maxWidth / unitPx.toDouble())
            Row(
                Modifier.fillMaxSize().padding(horizontal = u(SeasonalInviteSize.MARGIN)),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(u(SeasonalInviteSize.GAP)),
            ) {
                if (showHeadline) BasicText(headline, style = headStyle, maxLines = 1, softWrap = false)
                // One call to action, not two.
                Text(
                    cta,
                    style = pillStyle,
                    maxLines = 1,
                    softWrap = false,
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(if (focused) Color.Black.copy(alpha = 0.18f) else accent)
                        .padding(horizontal = u(padH), vertical = u(padV)),
                )
            }
        }
    }
}

/**
 * The invite's question (ChannelGuideView's confirmationDialog): the package stays on until
 * switched off. Focus starts on YES; Back closes it with nothing changed.
 */
@Composable
private fun SeasonalQuestion(bundle: ChannelConfig.Bundle, onAnswer: (Season.Answer) -> Unit) {
    val shape = RoundedCornerShape(u(18))
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.7f)), contentAlignment = Alignment.Center) {
        Column(
            Modifier
                .widthIn(max = u(900))
                .clip(shape)
                .background(Color(0xFF16161C))
                .border(u(1), Color.White.copy(alpha = 0.12f), shape)
                // Focus stays on the three answers, as in the Apple TV's dialog: Back is the way out.
                .focusProperties { onExit = { cancelFocusChange() } }
                .focusGroup()
                .padding(horizontal = u(64), vertical = u(48)),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(u(20)),
        ) {
            Text(
                "Add ${bundle.name} to your lineup? It stays on until you switch it off.",
                style = font(DMMonoMedium, 28, Color.White), textAlign = TextAlign.Center,
                modifier = Modifier.padding(bottom = u(12)),
            )
            OnboardingButton("YES, TURN IT ON", primary = true, focusFirst = true, fontSize = 24, fullWidth = true) { onAnswer(Season.Answer.YES) }
            OnboardingButton("NOT THIS YEAR", primary = false, fontSize = 24, fullWidth = true) { onAnswer(Season.Answer.NOT_NOW) }
            OnboardingButton("DON'T ASK AGAIN", primary = false, fontSize = 24, fullWidth = true) { onAnswer(Season.Answer.NEVER) }
        }
    }
}

// ── Watershed's slate (WatershedCard.swift) ─────────────────────────────

/**
 * The channel has content, but all of it is 18, R or TV-MA and Watershed holds it until 9 PM.
 * The failure card's shape in cyan: nothing is broken. It clears itself at 9 PM, or when
 * Watershed is switched off.
 */
@Composable
private fun WatershedCard(compact: Boolean) {
    val shape = RoundedCornerShape(u(if (compact) 10 else 14))
    Box(Modifier.fillMaxSize().padding(u(if (compact) 24 else 60)), contentAlignment = Alignment.Center) {
        Column(
            Modifier
                .clip(shape)
                .background(Color.Black.copy(alpha = 0.82f))
                .border(u(1), BrandCyan.copy(alpha = 0.35f), shape)
                .padding(horizontal = u(if (compact) 32 else 72), vertical = u(if (compact) 28 else 48)),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(u(if (compact) 12 else 18)),
        ) {
            Text("BROADCASTS WILL RESUME AT 9 PM", style = font(DMMonoMedium, if (compact) 26 else 38, BrandCyan), textAlign = TextAlign.Center)
            Text(
                "This channel's 18 and R-rated titles wait for 9 PM, like broadcast TV. Everything in its pool right now falls in that window.",
                style = font(DMMono, if (compact) 16 else 22, Color.White.copy(alpha = 0.75f)).copy(lineHeight = sp(if (compact) 20 else 26)),
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = u(if (compact) 520 else 900)),
            )
            Text("Turn off Watershed in Settings to watch now.", style = font(DMMono, if (compact) 13 else 17, Color.White.copy(alpha = 0.4f)))
        }
    }
}

// ── When a programme won't play (PlaybackFailureCard.swift) ───────────────

/** What happened and whose problem it is: amber when it's the server, red when the file or the device. */
@Composable
internal fun FailureCard(failure: PlaybackFailure, compact: Boolean) {
    val accent = if (failure.isServerSide) Color(0xFFFFB020) else Color(0xFFFF2244)
    val shape = RoundedCornerShape(u(if (compact) 10 else 14))
    Box(Modifier.fillMaxSize().padding(u(if (compact) 24 else 60)), contentAlignment = Alignment.Center) {
        Column(
            Modifier
                .clip(shape)
                .background(Color.Black.copy(alpha = 0.82f))
                .border(u(1), accent.copy(alpha = 0.35f), shape)
                .padding(horizontal = u(if (compact) 32 else 72), vertical = u(if (compact) 28 else 48)),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(u(if (compact) 12 else 18)),
        ) {
            Text(failure.headline, style = font(DMMonoMedium, if (compact) 26 else 38, accent), textAlign = TextAlign.Center)
            Text(
                failure.detail,
                style = font(DMMono, if (compact) 16 else 22, Color.White.copy(alpha = 0.75f)).copy(lineHeight = sp(if (compact) 20 else 26)),
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = u(if (compact) 520 else 900)),
            )
            Text(failure.nextStep, style = font(DMMono, if (compact) 13 else 17, Color.White.copy(alpha = 0.4f)))
        }
    }
}

/**
 * The shared selected glow (#267): cyan, 30 pt radius at 55%, drawn behind the content as rings
 * that fade outwards, since Compose has no coloured blur of its own.
 */
internal fun Modifier.cyanGlow(): Modifier = glow(DesignTokens.Row.GLOW_RADIUS.toFloat(), DesignTokens.Row.GLOW_ALPHA, DesignTokens.Row.CORNER.toFloat(), Tokens.Cyan)

/** The guide row's glow, in a colour and at a strength of its own (DesignTokens.RowFocus). */
internal fun Modifier.rowGlow(radius: Float, alpha: Float, colour: Color): Modifier = glow(radius, alpha, DesignTokens.Row.CORNER.toFloat(), colour)

/** The guide's cursor cell: two cyan glow layers, an outer one and an inner one (DesignTokens.Cursor). */
internal fun Modifier.cursorGlow(): Modifier =
    glow(DesignTokens.Cursor.GLOW_OUTER_RADIUS.toFloat(), DesignTokens.Cursor.GLOW_OUTER_ALPHA, DesignTokens.Cursor.CORNER.toFloat(), Tokens.Cyan)
        .glow(DesignTokens.Cursor.GLOW_INNER_RADIUS.toFloat(), DesignTokens.Cursor.GLOW_INNER_ALPHA, DesignTokens.Cursor.CORNER.toFloat(), Tokens.Cyan)

/** The Settings pill's corner: a capsule at its height. */
private const val PILL_CORNER = 40f

/**
 * The Settings pill's focus glow: the guide cursor's two layers (DesignTokens.Cursor, round 3: radius 18 at 90% and radius 6 at
 * 100%) on the pill's own corners, so it hugs the pill. The shared row halo (radius 30) was far too big for a button this small.
 */
internal fun Modifier.pillGlow(corner: Float): Modifier =
    glow(DesignTokens.Cursor.GLOW_OUTER_RADIUS.toFloat(), DesignTokens.Cursor.GLOW_OUTER_ALPHA, corner, Tokens.Cyan)
        .glow(DesignTokens.Cursor.GLOW_INNER_RADIUS.toFloat(), DesignTokens.Cursor.GLOW_INNER_ALPHA, corner, Tokens.Cyan)

private fun Modifier.glow(glowRadius: Float, glowAlpha: Float, corner: Float, colour: Color): Modifier = composed {
    val unit = LocalUnit.current
    drawBehind {
        val radius = glowRadius * unit.toPx()
        val steps = 10
        // A glow is a shadow: drawn around the shape only, so what is inside it (a translucent fill) is not washed by it.
        val inside = androidx.compose.ui.graphics.Path().apply {
            addRoundRect(androidx.compose.ui.geometry.RoundRect(0f, 0f, size.width, size.height, androidx.compose.ui.geometry.CornerRadius(corner * unit.toPx())))
        }
        clipPath(inside, androidx.compose.ui.graphics.ClipOp.Difference) {
            for (i in steps downTo 1) {
                val spread = radius * i / steps
                val alpha = glowAlpha * (1f - i.toFloat() / (steps + 1)) / steps * 2
                drawRoundRect(
                    colour.copy(alpha = alpha),
                    topLeft = androidx.compose.ui.geometry.Offset(-spread, -spread),
                    size = androidx.compose.ui.geometry.Size(size.width + 2 * spread, size.height + 2 * spread),
                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(corner * unit.toPx() + spread),
                )
            }
        }
    }
}
