package com.muellhaus.nostalgex.ui

import com.muellhaus.nostalgex.engine.AboutLinks
import com.muellhaus.nostalgex.engine.DesignTokens
import com.muellhaus.nostalgex.engine.FranchisesPageGate
import android.text.format.DateUtils
import android.view.KeyEvent as AndroidKeyEvent
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.res.imageResource
import androidx.compose.ui.text.style.TextAlign
import androidx.tv.material3.Text
import com.muellhaus.nostalgex.AppModel
import com.muellhaus.nostalgex.SettingsCategory
import com.muellhaus.nostalgex.engine.LibraryDiagnostics
import com.muellhaus.nostalgex.engine.ChannelConfig
import com.muellhaus.nostalgex.engine.CollectionCategory
import com.muellhaus.nostalgex.engine.Collections
import com.muellhaus.nostalgex.engine.FranchiseLineup
import com.muellhaus.nostalgex.engine.ChannelRequirements
import com.muellhaus.nostalgex.engine.LanguageChoice
import com.muellhaus.nostalgex.engine.Lineup
import com.muellhaus.nostalgex.engine.Season
import com.muellhaus.nostalgex.engine.StreamQuality
import com.muellhaus.nostalgex.engine.SettingsLoadStatus
import com.muellhaus.nostalgex.engine.Weather
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.time.LocalDateTime

// Settings as a rail plus a pane (SettingsContainerView, N-028), at the Apple TV's measurements.
// Up and Down on the rail swap the pane with no press; Right or OK moves into its rows; Left
// from the rows lands on the selected category; Back steps out one level at a time.
// Not here: SUPPORT NOSTALGEX and NOSTALGEX PRO (no store tips or Pro on a sideloaded app),
// iCloud sync (Apple only), SCAN MY COLLECTIONS
// (collections are read with every load and rescan), and DISCORD and RATE NOSTALGEX, hidden on
// the Apple TV too.

private val PageTop = Color(0.04f, 0.04f, 0.10f)
private val PageBottom = Color(0.05f, 0.05f, 0.12f)
private val Amber = Color(0xFFFFB020)
private val Cyan = Color(0f, 0.831f, 1f)

@Composable
internal fun SettingsPage(model: AppModel) {
    when (model.settingsPicker) {
        "stream_quality" -> PickerPage(
            title = "STREAM QUALITY",
            subtitle = "Lower quality uses less bandwidth. Auto adjusts as your connection changes.",
            options = StreamQuality.entries.map { Triple(it.id, it.displayName.uppercase(), it.detail) },
            selected = model.streamQuality.id,
        ) { model.chooseStreamQuality(StreamQuality.fromId(it)); model.settingsPicker = null; model.focusPane("stream_quality") }
        "sub_lang" -> PickerPage(
            title = "SUBTITLE LANGUAGE",
            subtitle = "When the video has multiple subtitle tracks, prefer this language",
            options = LanguageChoice.presets.map { Triple(it.code, it.label, null) },
            selected = model.subtitleLanguage,
        ) { model.chooseSubtitleLanguage(it); model.settingsPicker = null; model.focusPane("sub_lang") }
        "audio_lang" -> PickerPage(
            title = "AUDIO LANGUAGE",
            subtitle = "When the video has multiple audio tracks, prefer this language",
            options = LanguageChoice.presets.map { Triple(it.code, it.label, null) },
            selected = model.audioLanguage,
        ) { model.chooseAudioLanguage(it); model.settingsPicker = null; model.focusPane("audio_lang") }
        "weather_place" -> WeatherLocationPage(model)
        else -> RailAndPane(model)
    }
}

/** The pane's rows register here, so focus can be put on one by key, or on the first. */
private class PaneRows {
    val requesters = LinkedHashMap<String, FocusRequester>()
}

private val LocalPaneRows = compositionLocalOf { PaneRows() }

/**
 * A pane row: focusable under `key`. Focus on it means focus is in the pane, so Back
 * goes to the rail. Put before the row's own focusable.
 */
@Composable
private fun Modifier.paneRow(model: AppModel, key: String): Modifier {
    val requester = remember { FocusRequester() }
    LocalPaneRows.current.requesters[key] = requester
    return focusRequester(requester).onFocusChanged {
        if (it.isFocused) {
            model.settingsOnRail = false
            model.paneSwapping = false
        }
    }
}

@Composable
private fun RailAndPane(model: AppModel) {
    val railRequesters = remember { SettingsCategory.entries.associateWith { FocusRequester() } }
    // The rail takes focus as Settings opens, and whenever the rows hand it back; not while
    // a pane row is waiting for it (a picker just closed onto its row).
    LaunchedEffect(model.railFocusTick) {
        withFrameNanos { }
        if (model.paneFocusTick != model.paneTickHandled) return@LaunchedEffect
        runCatching { railRequesters.getValue(model.settingsCategory).requestFocus() }
    }
    Row(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(PageTop, PageBottom)))) {
        Rail(model, railRequesters)
        Pane(model)
    }
}

/** SettingsRailView: SETTINGS, then one row per category with an accent bar that thickens on focus. */
@Composable
private fun Rail(model: AppModel, requesters: Map<SettingsCategory, FocusRequester>) {
    Column(
        Modifier
            .width(u(420))
            .fillMaxHeight()
            .background(Tokens.Panel)
            .drawBehind {
                // A very faint scanline texture, the rail's only.
                var y = 0f
                val step = 4 * size.width / 420f
                while (y < size.height) {
                    drawRect(Color.White.copy(alpha = 0.05f), topLeft = Offset(0f, y), size = Size(size.width, step / 4))
                    y += step
                }
                drawRect(Color.White.copy(alpha = 0.1f), topLeft = Offset(size.width - 1f, 0f), size = Size(1f, size.height))
            },
    ) {
        Text("SETTINGS", style = font(VT323, DesignTokens.CompactSize.TAG, Tokens.Text2), modifier = Modifier.padding(start = u(40), top = u(70), bottom = u(24)))
        Column(Modifier.padding(horizontal = u(20)), verticalArrangement = Arrangement.spacedBy(u(10))) {
            val all = SettingsCategory.entries
            for ((i, category) in all.withIndex()) {
                RailRow(
                    category, selected = model.settingsCategory == category, requester = requesters.getValue(category),
                    first = i == 0, last = i == all.size - 1,
                    onFocused = {
                        // Focus dropped here by a page swap, on its way to the new page: not a choice.
                        if (model.paneSwapping) return@RailRow
                        model.settingsOnRail = true
                        if (model.settingsCategory != category) {
                            model.settingsCategory = category
                            model.channelsPage = null
                        }
                    },
                    onActivate = { model.focusPane() },
                )
            }
        }
    }
}

@Composable
private fun RailRow(
    category: SettingsCategory,
    selected: Boolean,
    requester: FocusRequester,
    first: Boolean,
    last: Boolean,
    onFocused: () -> Unit,
    onActivate: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val lit = focused || selected
    val shape = RoundedCornerShape(u(DesignTokens.Row.CORNER))
    Row(
        Modifier
            .fillMaxWidth()
            .settingsLift(focused)
            .height(u(64))
            .focusRequester(requester)
            .onFocusChanged {
                focused = it.isFocused
                if (it.isFocused) onFocused()
            }
            .focusable()
            .onKeyEvent { e ->
                when (e.key.nativeKeyCode) {
                    // Right or OK moves into the category's rows.
                    AndroidKeyEvent.KEYCODE_DPAD_RIGHT, AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> {
                        if (e.type == KeyEventType.KeyUp) onActivate()
                        true
                    }
                    // The rail ends at its first and last rows.
                    AndroidKeyEvent.KEYCODE_DPAD_UP -> first
                    AndroidKeyEvent.KEYCODE_DPAD_DOWN -> last
                    AndroidKeyEvent.KEYCODE_DPAD_LEFT -> true
                    else -> false
                }
            }
            .clip(shape)
            // The shared selected state under the cursor; the category on show, chosen-neutral (#269).
            .background(if (focused) Tokens.SelectedRow else if (selected) Tokens.ChosenNeutral else Color.Transparent)
            .then(if (focused) Modifier.border(u(DesignTokens.Row.SELECTED_OUTLINE), Tokens.Cyan, shape) else Modifier)
            .padding(end = u(16)),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(u(18)),
    ) {
        Box(Modifier.width(u(if (focused) 8 else if (selected) 6 else 4)).fillMaxHeight().background(if (lit) Cyan else Cyan.copy(alpha = 0.3f)))
        // The Apple TV draws an SF Symbol here; Android has none, so the category's pixel icon.
        Image(
            ImageBitmap.imageResource(category.icon), contentDescription = null, filterQuality = FilterQuality.None,
            modifier = Modifier.size(u(32)).alpha(if (lit) 1f else 0.6f),
        )
        Text(category.title, style = font(DMMonoMedium, DesignTokens.CompactSize.BODY, if (lit) Tokens.Text else Tokens.Text2), maxLines = 1)
    }
}

/** The pane: the category's pixel icon and title pinned at the top, its rows scrolling under them. */
@Composable
private fun Pane(model: AppModel) {
    val category = model.settingsCategory
    val page = if (category == SettingsCategory.CHANNELS) model.channelsPage else null
    val rows = remember(category, page) { PaneRows() }
    LaunchedEffect(model.paneFocusTick, category, page) {
        if (model.paneFocusTick == model.paneTickHandled) return@LaunchedEffect
        model.paneTickHandled = model.paneFocusTick
        withFrameNanos { }
        val target = model.paneFocusKey?.let { rows.requesters[it] } ?: rows.requesters.values.firstOrNull()
        runCatching { target?.requestFocus() }
        // Whether or not a row took it, the swap is over: the rail chooses categories again.
        model.paneSwapping = false
    }
    Column(
        Modifier
            .fillMaxSize()
            // Left from any row goes back to the selected category.
            .onPreviewKeyEvent { e ->
                if (e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_DPAD_LEFT || model.settingsOnRail) return@onPreviewKeyEvent false
                if (e.type == KeyEventType.KeyDown) model.focusRail()
                true
            },
    ) {
        Row(
            Modifier.padding(start = u(80), end = u(80), top = u(60), bottom = u(20)),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(u(28)),
        ) {
            // 16x16 pixel art at six design units a pixel, drawn without smoothing.
            Image(ImageBitmap.imageResource(category.icon), contentDescription = null, filterQuality = FilterQuality.None, modifier = Modifier.size(u(96)))
            Column(verticalArrangement = Arrangement.spacedBy(u(6))) {
                Text(category.title, style = font(DMMonoMedium, DesignTokens.CompactSize.HEADING, Tokens.Text), maxLines = 1)
                val status = if (category == SettingsCategory.SERVERS) SettingsLoadStatus.lines(model.guideLoad, model.headerNotice) else null
                if (status == null) Text(category.subtitle, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2))
                else LoadStatusBlock(status)
            }
        }
        Box(Modifier.padding(horizontal = u(80)).fillMaxWidth().height(u(1)).background(Color.White.copy(alpha = 0.06f)))
        Box(Modifier.fillMaxSize()) {
            CompositionLocalProvider(LocalPaneRows provides rows) {
                Column(
                    Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(start = u(80), end = u(80), top = u(48), bottom = u(80)),
                ) {
                    when (category) {
                        SettingsCategory.PLAYBACK -> PlaybackRows(model)
                        SettingsCategory.CHANNELS -> when (page) {
                            "packages" -> PackagesPage(model)
                            "missing" -> MissingPage(model)
                            "franchises" -> FranchisesPage(model)
                            "collections" -> CollectionsPage(model)
                            "weather" -> WeatherPage(model)
                            else -> ChannelsList(model)
                        }
                        SettingsCategory.SERVERS -> ServerRows(model)
                        SettingsCategory.ABOUT -> AboutRows(model)
                    }
                }
            }
            // Rows dissolve as they slide under the pinned hero instead of being cut mid-line.
            Box(Modifier.fillMaxWidth().height(u(32)).background(Brush.verticalGradient(listOf(PageTop, PageTop.copy(alpha = 0f)))))
        }
    }
}

// ── PLAYBACK & PICTURE ──

@Composable
private fun PlaybackRows(model: AppModel) {
    Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
        ToggleRow(
            title = "RETRO MODE",
            subtitle = "CRT scanlines, vignette, flicker, 4:3 aspect ratio",
            on = model.retroMode,
            modifier = Modifier.paneRow(model, "retro_mode"),
        ) { model.toggleRetroMode() }
        // Three built-in steps, SMALLER, DEFAULT and LARGER; OK moves to the next.
        ToggleRow(
            title = "GUIDE TEXT SIZE",
            subtitle = "Size of the text in the guide, the bundle list and Now Playing",
            detail = model.guideTextSize.label,
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "guide_text_size"),
        ) { model.cycleGuideTextSize() }
        // OFF, 5 MIN, 15 MIN; select moves to the next (#290, the Apple TV's row).
        ToggleRow(
            title = "GUIDE TIMEOUT",
            subtitle = "Go fullscreen when the guide is left alone, to protect OLED screens",
            detail = model.guideTimeout.label,
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "guide_timeout"),
        ) { model.cycleGuideTimeout() }
        ToggleRow(
            title = "STREAM QUALITY",
            subtitle = "Lower this when your connection is slow or shared",
            detail = model.streamQuality.displayName,
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "stream_quality"),
        ) { model.settingsPicker = "stream_quality" }
        // One row for two switches: ALWAYS is CC in full screen, FOREIGN AUDIO the automatic fallback alone.
        ToggleRow(
            title = "SUBTITLES",
            subtitle = when {
                model.subtitlesInFullScreen -> "Shown in fullscreen whenever the video has them"
                model.autoSubtitles -> "Shown in fullscreen when the audio isn't in your language"
                else -> "Never shown. Press to change"
            },
            detail = when {
                model.subtitlesInFullScreen -> "ALWAYS"
                model.autoSubtitles -> "FOREIGN AUDIO"
                else -> "OFF"
            },
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "subtitles"),
        ) { model.cycleSubtitleMode() }
        if (model.subtitlesInFullScreen || model.autoSubtitles) {
            ToggleRow(
                title = "SUBTITLE LANGUAGE",
                subtitle = "When the video has multiple subtitle tracks, prefer this language",
                detail = LanguageChoice.presets.firstOrNull { it.code == model.subtitleLanguage }?.label ?: model.subtitleLanguage.uppercase(),
                on = true,
                showToggle = false,
                modifier = Modifier.paneRow(model, "sub_lang"),
            ) { model.settingsPicker = "sub_lang" }
        }
        ToggleRow(
            title = "AUDIO LANGUAGE",
            subtitle = "When the video has multiple audio tracks, prefer this language",
            detail = LanguageChoice.presets.firstOrNull { it.code == model.audioLanguage }?.label ?: model.audioLanguage.uppercase(),
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "audio_lang"),
        ) { model.settingsPicker = "audio_lang" }
        // OPEN ON LAST CHANNEL and WATCH HISTORY aren't in demo mode, where the first does
        // nothing and there is no server to tell (launchMemoryApplies).
        if (model.demoMode) return@Column
        ToggleRow(
            title = "OPEN ON LAST CHANNEL",
            subtitle = "Start on the channel you were last watching",
            on = model.openOnLastChannel,
            modifier = Modifier.paneRow(model, "open_last_channel"),
        ) { model.toggleOpenOnLastChannel() }
        // WATCH HISTORY (SettingsPlaybackView): what the server is told about what you watch.
        val server = model.backendName
        SectionHeader("WATCH HISTORY", "What $server is told about what you watch")
        ToggleRow(
            title = "SHOW NOW PLAYING ON ${server.uppercase()}",
            subtitle = if (server == "Plex") "Show the current program on Plex. Leave Mark Watched off to keep watch history unchanged."
            else "Show the current program. Prior watch state is restored when playback ends; a working connection is required.",
            on = model.showNowPlaying,
            modifier = Modifier.paneRow(model, "now_playing_sync"),
        ) { model.toggleShowNowPlaying() }
        ToggleRow(
            title = "MARK WATCHED ON ${server.uppercase()}",
            subtitle = "Count a program as watched when you tune in during its first 15% and watch at least 75%. Independent of Now Playing. Off by default.",
            on = model.markWatched,
            modifier = Modifier.paneRow(model, "mark_watched"),
        ) { model.toggleMarkWatched() }
    }
}

// ── WEATHER (I-016): LOCAL WEATHER, CH 299 ──

/** The build's progress, pinned under the page's title so it shows wherever the rows are scrolled to. */
@Composable
private fun LoadStatusBlock(s: SettingsLoadStatus.Lines) {
    Column(verticalArrangement = Arrangement.spacedBy(u(2))) {
        Text(s.title, style = font(DMMonoMedium, DesignTokens.Size.CAPTION, if (s.ready) Tokens.Yellow else Tokens.Yellow), maxLines = 1)
        s.count?.let { Text(it, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2), maxLines = 1) }
        s.detail?.let { Text(it, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2.copy(alpha = 0.7f)), maxLines = 1, overflow = TextOverflow.Ellipsis) }
    }
}

/** What the LOCAL WEATHER row on the Channels list says: the place and whether the channel is in the guide, or NOT SET. */
private fun weatherStatus(model: AppModel): String {
    val p = model.weather.place ?: return "NOT SET"
    val where = (if (p.region.isNotEmpty() && (p.cc == "US" || p.cc == "CA" || p.cc == "AU")) "${p.name}, ${p.region}" else if (p.cc.isNotEmpty()) "${p.name}, ${p.cc}" else p.name).uppercase()
    return "$where \u00B7 ${if (model.weather.channelOn) "ON" else "OFF"}"
}

/** LOCAL WEATHER's page, opened from the Channels list as the collections are: LOCATION, UNITS and SHOW LOCAL WEATHER. */
@Composable
private fun WeatherPage(model: AppModel) {
    val wx = model.weather
    val place = wx.place
    Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
        CapNote("LOCAL WEATHER, channel ${Weather.CHANNEL_NUMBER}: the forecast and radar for one place.")
        ToggleRow(
            title = "LOCATION",
            subtitle = place?.let { Weather.placeLabel(it) + (it.code?.let { c -> " ($c)" } ?: "") } ?: "Type a city or a postcode",
            detail = if (place == null) "SET" else "CHANGE",
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "weather_place"),
        ) { model.settingsPicker = "weather_place" }
        // OPEN ON WEATHER (N-100): not in demo mode, like OPEN ON LAST CHANNEL. Unavailable, with the reason where the
        // switch would be, while the channel is switched off or has no place: a launch then opens as usual.
        if (!model.demoMode) {
            val blocker = model.openOnWeatherBlocker
            ToggleRow(
                title = "OPEN ON WEATHER",
                subtitle = when (blocker) {
                    "CHANNEL OFF" -> "Turn on SHOW LOCAL WEATHER to start on channel ${Weather.CHANNEL_NUMBER}"
                    "NO LOCATION" -> "Set a LOCATION to start on channel ${Weather.CHANNEL_NUMBER}"
                    else -> "Start on LOCAL WEATHER, channel ${Weather.CHANNEL_NUMBER}, instead of the last channel"
                },
                detail = blocker,
                on = blocker == null && model.openOnWeather,
                showToggle = blocker == null,
                modifier = Modifier.paneRow(model, "weather_open_on"),
            ) { model.toggleOpenOnWeather() }
        }
        ToggleRow(
            title = "UNITS",
            subtitle = if (place == null) "Fahrenheit in the United States, Celsius elsewhere, unless you choose" else
                "Showing ${if (wx.units == "F") "degrees Fahrenheit, miles per hour and inches" else "degrees Celsius, kilometres per hour and millimetres"}",
            detail = when (wx.unitsSetting) { "F" -> "\u00B0F"; "C" -> "\u00B0C"; else -> "AUTO" },
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "weather_units"),
        ) { model.chooseWeatherUnits(when (wx.unitsSetting) { "auto" -> "F"; "F" -> "C"; else -> "auto" }) }
        ToggleRow(
            title = "SHOW LOCAL WEATHER",
            subtitle = "Channel ${Weather.CHANNEL_NUMBER}, in the guide. Off takes it out",
            on = wx.channelOn,
            modifier = Modifier.paneRow(model, "weather_channel"),
        ) { model.toggleWeatherChannel() }
    }
}

/** The location page: a box to type a city or a postcode in, and the matches to pick from. OK on the box opens the keyboard. */
@Composable
private fun WeatherLocationPage(model: AppModel) {
    var query by remember { mutableStateOf("") }
    var editing by remember { mutableStateOf(false) }
    var results by remember { mutableStateOf<List<Weather.Place>>(emptyList()) }
    var hint by remember { mutableStateOf("Type at least 2 letters of a city, or a postcode.") }
    val first = remember { FocusRequester() }
    val input = remember { FocusRequester() }
    val well = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(query) {
        val q = query.trim()
        if (q.length < 2) { results = emptyList(); hint = "Type at least 2 letters of a city, or a postcode."; return@LaunchedEffect }
        delay(140)
        val r = withContext(Dispatchers.IO) { model.weatherPlaces.search(q) }
        results = r.places
        hint = if (r.places.isEmpty()) r.hint.ifEmpty { "NO MATCH. TRY THE CITY NAME OR A POSTCODE." } else "${r.places.size} ${if (r.places.size == 1) "match" else "matches"}. Pick one."
    }
    fun pick(p: Weather.Place) {
        keyboard?.hide()
        editing = false
        model.chooseWeatherPlace(p)
        model.settingsPicker = null
        model.focusPane("weather_place")
    }
    DisposableEffect(Unit) { onDispose { keyboard?.hide() } }
    Column(
        Modifier
            .fillMaxSize()
            .background(Brush.linearGradient(listOf(PageTop, PageBottom)))
            .verticalScroll(rememberScrollState())
            .padding(horizontal = u(80), vertical = u(60)),
        verticalArrangement = Arrangement.spacedBy(u(20)),
    ) {
        Text("WEATHER LOCATION", style = font(DMMonoMedium, DesignTokens.CompactSize.HEADING, Tokens.Text))
        Text("Type a city or a postcode, then pick it from the matches. The place is kept on this TV.", style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2))
        var wellFocused by remember { mutableStateOf(false) }
        val shape = RoundedCornerShape(u(12))
        val lit = wellFocused || editing
        val box = Modifier
            .fillMaxWidth()
            .height(u(76))
            .clip(shape)
            .background(if (lit) Color(0.03f, 0.10f, 0.13f) else Color(0.06f, 0.06f, 0.06f))
            .border(if (lit) u(3) else u(1.5), if (lit) Tokens.Cyan else Color.White.copy(alpha = 0.18f), shape)
            .padding(horizontal = u(24))
        if (editing) {
            var inputFocused by remember { mutableStateOf(false) }
            BasicTextField(
                value = query,
                onValueChange = { query = it },
                singleLine = true,
                textStyle = font(DMMono, 30, Color.White),
                cursorBrush = SolidColor(Color.White.copy(alpha = 0.9f)),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Text, imeAction = ImeAction.Search, autoCorrectEnabled = false),
                keyboardActions = KeyboardActions(onAny = {
                    keyboard?.hide()
                    editing = false
                    results.firstOrNull()?.let { pick(it) }
                }),
                modifier = box.focusRequester(input).onFocusChanged {
                    if (it.isFocused) inputFocused = true
                    else if (inputFocused) { inputFocused = false; keyboard?.hide(); editing = false }
                },
                decorationBox = { inner -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.CenterStart) { inner() } },
            )
            LaunchedEffect(Unit) { runCatching { input.requestFocus() } }
        } else {
            Box(
                box
                    .focusRequester(well)
                    .onFocusChanged { wellFocused = it.isFocused }
                    .focusable()
                    .onKeyEvent { e ->
                        if (e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_DPAD_CENTER && e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_ENTER) return@onKeyEvent false
                        if (e.type == KeyEventType.KeyUp) editing = true
                        true
                    },
                contentAlignment = Alignment.CenterStart,
            ) {
                Text(
                    query.ifEmpty { "Press to type" },
                    style = font(DMMono, 30, if (query.isEmpty()) Color.White.copy(alpha = if (wellFocused) 0.6f else 0.48f) else Color.White.copy(alpha = if (wellFocused) 1f else 0.78f)),
                    maxLines = 1,
                )
            }
            LaunchedEffect(Unit) { runCatching { well.requestFocus() } }
        }
        Text(hint, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2))
        Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
            results.forEachIndexed { i, p ->
                var focused by remember { mutableStateOf(false) }
                val rowShape = RoundedCornerShape(u(10))
                Row(
                    (if (i == 0) Modifier.focusRequester(first) else Modifier)
                        .fillMaxWidth()
                        .onFocusChanged { focused = it.isFocused }
                        .focusable()
                        .onKeyEvent { e ->
                            if (e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_DPAD_CENTER && e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_ENTER) return@onKeyEvent false
                            if (e.type == KeyEventType.KeyUp) pick(p)
                            true
                        }
                        .settingsRow(focused, rowShape)
                        .padding(horizontal = u(20), vertical = u(16)),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(Weather.resultLabel(p), style = font(DMMonoMedium, DesignTokens.CompactSize.BODY, Tokens.Text), maxLines = 1)
                }
            }
            if (model.weather.place != null) {
                var focused by remember { mutableStateOf(false) }
                val rowShape = RoundedCornerShape(u(10))
                Row(
                    Modifier
                        .fillMaxWidth()
                        .onFocusChanged { focused = it.isFocused }
                        .focusable()
                        .onKeyEvent { e ->
                            if (e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_DPAD_CENTER && e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_ENTER) return@onKeyEvent false
                            if (e.type == KeyEventType.KeyUp) { model.clearWeatherPlace(); model.settingsPicker = null; model.focusPane("weather_place") }
                            true
                        }
                        .settingsRow(focused, rowShape)
                        .padding(horizontal = u(20), vertical = u(16)),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("REMOVE MY LOCATION", style = font(DMMonoMedium, DesignTokens.CompactSize.BODY, Tokens.Amber), maxLines = 1)
                }
            }
        }
    }
}

// ── CHANNELS & BUNDLES ──

/**
 * The packages with a switch: every one but the per-category collection ones and FRANCHISES,
 * whose switch heads its own page (1.0.29).
 */
private fun lineupPackages(model: AppModel) = model.bundles.filter { !it.id.startsWith("collections-") && it.id != Lineup.FRANCHISES_BUNDLE }

/** The Channels list (ChannelsHomePage): CHANNEL PACKAGES, FRANCHISES and MY COLLECTIONS with how many are on, LOCAL WEATHER with its place, EPISODE ORDER, then WATERSHED. */
@Composable
private fun ChannelsList(model: AppModel) {
    Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
        model.franchiseTick
        val on = lineupPackages(model).count { it.id in model.enabledBundles }
        LinkRow("CHANNEL BUNDLES", "$on ON", Modifier.paneRow(model, "channels_packages")) { model.openChannelsPage("packages") }
        val packageOn = Lineup.FRANCHISES_BUNDLE in model.enabledBundles
        val franchisesOn = franchiseOnCount(model)
        LinkRow("FRANCHISES", if (!packageOn && franchisesOn == 0) "OFF" else "$franchisesOn ON", Modifier.paneRow(model, "channels_franchises")) {
            model.openChannelsPage("franchises")
        }
        LinkRow("MY COLLECTIONS", "${otherCollections(model).count { it.enabled }} ON", Modifier.paneRow(model, "channels_collections")) {
            model.openChannelsPage("collections")
        }
        LinkRow("LOCAL WEATHER", weatherStatus(model), Modifier.paneRow(model, "channels_weather")) { model.openChannelsPage("weather") }
        // EPISODE ORDER (I-103): one row that goes round the orders, as the Apple TV's does; its words say which is on.
        ToggleRow(
            title = "EPISODE ORDER",
            subtitle = model.episodeOrder.explanation,
            on = true,
            detail = model.episodeOrder.title,
            showToggle = false,
            modifier = Modifier.paneRow(model, "episode_order"),
        ) { model.cycleEpisodeOrder() }
        ToggleRow(
            title = "WATERSHED",
            subtitle = "18 and R-rated titles wait until 9 PM",
            on = model.watershed,
            modifier = Modifier.paneRow(model, "watershed"),
        ) { model.toggleWatershed() }
    }
}

/** The packages that are on and built, and their channels the library doesn't fill (I-004). */
private fun missingGroups(model: AppModel): List<Pair<ChannelConfig.Bundle, List<Lineup.OffAir>>> {
    val lineup = model.lineup ?: return emptyList()
    return lineupPackages(model).filter { it.id in model.enabledBundles && it.id !in model.buildingBundles }
        .map { it to lineup.offAir(it) }.filter { it.second.isNotEmpty() }
}

@Composable
private fun PackagesPage(model: AppModel) {
    val lineup = model.lineup
    val now = LocalDateTime.now()
    val missingCount = missingGroups(model).sumOf { it.second.size }
    Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
        SectionHeader("CHANNEL BUNDLES", "Each bundle adds a set of channels")
        Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
            for (bundle in lineupPackages(model)) {
                val enabled = bundle.id in model.enabledBundles
                val availability = if (enabled) lineup?.availability(bundle) ?: emptyList() else emptyList()
                val available = availability.count { it.second }
                val missing = availability.size - available
                val total = bundle.channelIDs.size
                val building = enabled && bundle.id in model.buildingBundles
                // A seasonal package works in any month; its months decide when it's offered and leads.
                val subtitle = when {
                    building -> "Finding $total channel${if (total == 1) "" else "s"} in your library"
                    enabled && available == 0 -> "Not enough content to build this bundle"
                    Season.isSeasonal(bundle) && !Season.isInSeason(bundle, now) -> Season.spotlightLabel(bundle, now)
                    else -> bundle.description
                }
                ToggleRow(
                    title = bundle.name,
                    subtitle = subtitle.ifEmpty { null },
                    detail = if (enabled) "$available/$total CH" else "$total CH",
                    // Channels still short of content: an amber count, explained below.
                    badge = if (enabled && !building && available > 0 && missing > 0) missing else null,
                    on = enabled,
                    loading = if (building) "BUILDING" else null,
                    modifier = Modifier.paneRow(model, "bundle_${bundle.id}").alpha(if (enabled && available == 0 && !building) 0.5f else 1f),
                ) { model.toggleBundle(bundle.id) }
            }
            if (missingCount > 0) {
                LinkRow(
                    "WHY ARE SOME CHANNELS MISSING?", "$missingCount CH",
                    Modifier.paneRow(model, "channels_missing").padding(top = u(12)),
                ) { model.openChannelsPage("missing") }
            }
        }
    }
}

// ── FRANCHISES and MY COLLECTIONS (ChannelsFranchisesPage, ChannelsCollectionsPage) ──

/** Server collections filed as franchises that no franchise row already covers. */
private fun franchiseCollections(model: AppModel) =
    model.lineup?.franchises?.candidates?.filter { it.category == CollectionCategory.FRANCHISES && it.foldedInto == null } ?: emptyList()

/** Every collection that isn't a franchise, for MY COLLECTIONS. */
private fun otherCollections(model: AppModel) =
    model.lineup?.franchises?.candidates?.filter { it.category != CollectionCategory.FRANCHISES && it.foldedInto == null } ?: emptyList()

/** What the Channels list shows for FRANCHISES: everything on that is on air. */
private fun franchiseOnCount(model: AppModel): Int {
    val on = Lineup.FRANCHISES_BUNDLE in model.enabledBundles
    val rows = if (on) model.lineup?.franchises?.rows?.count { it.enabled } ?: 0 else 0
    return FranchisesPageGate.onCount(on, rows, franchiseCollections(model).count { it.enabled })
}

/** "N% already on CH X" or "Exists: CH X": a collection mostly on another channel (duplicateWarning). */
private fun collectionWarning(c: Collections.Candidate) = Collections.duplicateWarning(c)

/**
 * FRANCHISES: the package's switch heads the page; while it is on, ADD ALL / REMOVE ALL and one
 * A to Z list of the classics, the found franchises and the franchise collections (COLLECTION).
 * The collections stay listed while it is off, as on the Apple TV: the switch gates their channels.
 */
@Composable
private fun FranchisesPage(model: AppModel) {
    model.franchiseTick
    val f = model.lineup?.franchises
    val on = Lineup.FRANCHISES_BUNDLE in model.enabledBundles
    val collections = franchiseCollections(model)
    class Entry(val key: String, val name: String, val isOn: Boolean, val row: FranchiseLineup.Row?, val collection: Collections.Candidate?)
    val entries = ((if (on) f?.rows?.map { Entry("franchise_${it.id}", it.name, it.enabled, it, null) } ?: emptyList() else emptyList()) +
        collections.map { Entry("collection_${it.id}", it.title, it.enabled, null, it) })
        .sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
    Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
        val building = on && Lineup.FRANCHISES_BUNDLE in model.buildingBundles
        ToggleRow(
            title = "FRANCHISES",
            subtitle = if (building) "Finding your franchises" else "The classics and the series in your library",
            on = on,
            loading = if (building) "BUILDING" else null,
            modifier = Modifier.paneRow(model, "franchises_master").padding(bottom = u(8)),
        ) { model.toggleBundle(Lineup.FRANCHISES_BUNDLE) }
        if (on && entries.isEmpty()) {
            Text(
                if (model.demoMode) "Demo mode has no library to search. Connect a server to find your franchises."
                else "Franchises you own show up here once your library has been enriched.",
                style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2), modifier = Modifier.padding(vertical = u(12)),
            )
        }
        if (entries.isNotEmpty()) {
            // Off: the collections stay listed but none airs, so one line says why (FranchisesPageGate).
            if (!on) {
                Text(
                    FranchisesPageGate.OFF_NOTE,
                    style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2), modifier = Modifier.padding(bottom = u(8)),
                )
            }
            // Only when the franchise block (CH 311-399) is full. Found franchises and franchise collections share it.
            val over = if (on) (f?.overCapFound ?: 0) + (f?.overCapFranchises ?: 0) else 0
            if (over > 0) CapNote("Up to ${Collections.FRANCHISE_CAPACITY} franchise channels fit in the guide. $over more are on but not shown.")
            if (on) {
                val allOn = entries.all { it.isOn }
                val allOff = entries.none { it.isOn }
                Row(horizontalArrangement = Arrangement.spacedBy(u(12)), modifier = Modifier.padding(bottom = u(4))) {
                    ToggleRow(
                        title = "ADD ALL", subtitle = if (allOn) "Every franchise is on" else "Turn on all ${entries.size}",
                        on = false, showToggle = false,
                        modifier = Modifier.weight(1f).paneRow(model, "franchise_add_all").alpha(if (allOn) 0.5f else 1f),
                    ) { if (!allOn) model.setAllFranchises(true) }
                    ToggleRow(
                        title = "REMOVE ALL", subtitle = if (allOff) "None are on" else "Take them all out of the guide",
                        on = false, showToggle = false,
                        modifier = Modifier.weight(1f).paneRow(model, "franchise_remove_all").alpha(if (allOff) 0.5f else 1f),
                    ) { if (!allOff) model.setAllFranchises(false) }
                }
            }
            for (e in entries) {
                val row = e.row
                val c = e.collection
                if (row != null) {
                    ToggleRow(
                        title = row.name, subtitle = row.countLabel.ifEmpty { null }, detail = row.channelNumber?.let { "CH $it" },
                        on = row.enabled, modifier = Modifier.paneRow(model, e.key),
                    ) { model.toggleFranchiseRow(row) }
                } else if (c != null) {
                    val warning = collectionWarning(c)
                    // Off: listed, but greyed out and never focused, so it can't be switched (the Apple TV's
                    // .disabled and .opacity(0.45)). Its own choice is kept for when FRANCHISES is on again.
                    val selectable = FranchisesPageGate.collectionSelectable(on)
                    ToggleRow(
                        title = c.title, subtitle = warning ?: Collections.memberSummary(c), detail = "COLLECTION",
                        on = FranchisesPageGate.collectionReadsOn(c.enabled, on),
                        selectable = selectable,
                        modifier = (if (selectable) Modifier.paneRow(model, e.key) else Modifier)
                            .alpha(if (!selectable) 0.45f else if (warning != null && !c.enabled) 0.7f else 1f),
                    ) { model.toggleCollection(c.id) }
                }
            }
        }
    }
}

/** MY COLLECTIONS: the server's collections that aren't franchises, as channels from CH 400. */
@Composable
private fun CollectionsPage(model: AppModel) {
    model.franchiseTick
    val f = model.lineup?.franchises
    val rows = otherCollections(model)
    Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
        SectionHeader("MY COLLECTIONS", "Turn your server's collections into channels")
        val all = f?.candidates ?: emptyList()
        when {
            all.isEmpty() -> Text(
                "Franchise collections go under FRANCHISES; the rest show up here after a scan.",
                style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2), modifier = Modifier.paneRow(model, "collections_none").focusable(),
            )
            rows.isEmpty() -> Text(
                "All ${all.size} of your ${if (all.size == 1) "collection is a franchise" else "collections are franchises"}, under FRANCHISES.",
                style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2), modifier = Modifier.paneRow(model, "collections_none").focusable(),
            )
            else -> Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
                Row(horizontalArrangement = Arrangement.spacedBy(u(12)), verticalAlignment = Alignment.Bottom) {
                    Subheader("OTHER COLLECTIONS")
                    Text("${rows.count { it.enabled }}/${rows.size} ON", style = font(VT323, DesignTokens.CompactSize.TAG, Tokens.Text2))
                }
                val over = f?.overCapCustom ?: 0
                if (over > 0) CapNote("Up to 100 of these fit in the guide. $over more are on but not shown.")
                for (c in rows) {
                    val warning = collectionWarning(c)
                    ToggleRow(
                        title = c.title, subtitle = warning ?: Collections.memberSummary(c), on = c.enabled,
                        modifier = Modifier.paneRow(model, "collection_${c.id}").alpha(if (warning != null && !c.enabled) 0.7f else 1f),
                    ) { model.toggleCollection(c.id) }
                }
            }
        }
    }
}

@Composable
private fun CapNote(text: String) = Text(text, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2), modifier = Modifier.padding(vertical = u(6)))

/** MISSING CHANNELS: each channel's rules in plain words, and how many titles match. Read-only. */
@Composable
private fun MissingPage(model: AppModel) {
    val groups = missingGroups(model)
    Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
        SectionHeader("MISSING CHANNELS", "A channel goes on air once your library has enough titles that fit it")
        if (groups.isEmpty()) {
            var focused by remember { mutableStateOf(false) }
            Text(
                "Every channel in your bundles is on air.",
                style = font(DMMono, DesignTokens.Size.CAPTION, if (focused) Tokens.Text else Tokens.Text2),
                modifier = Modifier.paneRow(model, "missing_none").onFocusChanged { focused = it.isFocused }.focusable(),
            )
        }
        for ((bundle, channels) in groups) {
            Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
                Subheader(bundle.name)
                for (o in channels) RequirementCard(o, Modifier.paneRow(model, "missing_card_${o.def.id}"))
            }
        }
    }
}

// ── SERVERS & ACCOUNTS ──

@Composable
private fun ServerRows(model: AppModel) {
    // The coverage line is counted when this page opens, and again when the lineup changes.
    LaunchedEffect(model.lineup) { model.ensureLibraryCoverage() }
    Column(verticalArrangement = Arrangement.spacedBy(u(12))) {
        // At the top, where the Apple TV puts its iCloud row. Off by default and per TV: on, this TV's settings (never a server, a token
        // or the library) are held for Android's backup and come back on a new TV signed in to the same Google account.
        ToggleRow(
            title = "SYNC WITH MY OTHER ANDROID TVS",
            subtitle = if (model.settingsBackup) "This Android TV's settings are saved to your Google account through Android backup."
                else "Turn on to bring your settings to your other Android TVs through Android backup. Servers and sign-in stay on each TV.",
            on = model.settingsBackup,
            modifier = Modifier.paneRow(model, "backup_sync"),
        ) { model.toggleSettingsBackup() }
        Subheader("SERVERS")
        val selected = model.selectedServers
        for (server in model.serversForSettings) {
            val included = selected.any { it.machineIdentifier == server.machineIdentifier }
            val isLast = included && selected.size <= 1
            ToggleRow(
                title = server.name.uppercase(),
                subtitle = if (isLast) "Your server · only connected server" else if (server.owned) "Your server" else "Shared with you",
                detail = if (included) "INCLUDED" else "OFF",
                on = included,
                // No switch on the only server: it can't be removed.
                showToggle = !isLast,
                modifier = Modifier.paneRow(model, "server_${server.machineIdentifier}"),
            ) { model.toggleServer(server) }
        }
        // One row per library on the servers in use; one switched off is never scanned.
        // The last one on has no switch, as the last server.
        if (model.availableSections.isNotEmpty()) {
            Subheader("LIBRARIES")
            val multiServer = model.availableSections.map { it.serverId }.toSet().size > 1
            for (section in model.availableSections) {
                val on = model.isSectionOn(section)
                val isLast = on && model.enabledSectionCount <= 1
                ToggleRow(
                    title = section.title.uppercase(),
                    subtitle = if (isLast) "${section.typeLabel} · only enabled library" else section.subtitle(multiServer),
                    detail = if (on) "INCLUDED" else "OFF",
                    on = on,
                    showToggle = !isLast,
                    modifier = Modifier.paneRow(model, "section_${section.id}"),
                ) { model.toggleLibrarySection(section) }
            }
        }
        val updated = model.libraryUpdatedMs?.let {
            DateUtils.getRelativeTimeSpanString(it, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString().lowercase()
        } ?: "never"
        ToggleRow(
            title = "RESCAN LIBRARY",
            // The Apple TV's lines: what is held, where it lands, when it was read, and the last
            // time playback was given up on (SettingsServersView).
            subtitle = model.librarySummary() +
                (LibraryDiagnostics.coverageLine(model.libraryCoverage, model.skippedNoRuntime)?.let { "\n$it" } ?: "") +
                "\nLast updated $updated. Pull a fresh copy of your ${model.backendName} library after adding content" +
                (model.lastPlaybackFailure?.let { "\nLast playback failure: $it" } ?: ""),
            on = true,
            showToggle = false,
            loading = if (model.refreshing) "Updating…" else null,
            // Every line of its counts: the summary alone wraps onto two (SettingsServersView, de710a11).
            subtitleLines = Int.MAX_VALUE,
            modifier = Modifier.paneRow(model, "rescan").padding(top = u(8)),
        ) { model.rescanLibrary() }
        ToggleRow(
            title = "DISCONNECT FROM ${model.backendName.uppercase()}",
            subtitle = "Clears saved ${model.backendName} access. Use when switching servers",
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "disconnect"),
        ) { model.signOut() }
    }
}

// ── ABOUT ──

@Composable
private fun AboutRows(model: AppModel) {
    Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
        // Focusable so the remote has somewhere to land; OK does nothing.
        ToggleRow(
            title = "VERSION",
            subtitle = "The build number tells two builds of one version apart",
            detail = model.versionLabel.removePrefix("VERSION "),
            prominentDetail = true,
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "about_version"),
        ) {}
        // RATE, as the Apple TV's Settings tile: opens the Play listing, and says thanks once pressed (the banner never shows again).
        ToggleRow(
            title = "RATE NOSTALGEX",
            subtitle = if (model.hasTappedRate) "Thank you. A star rating helps other people find it." else "A star rating helps other people find it",
            detail = if (model.hasTappedRate) "THANKS" else "RATE",
            on = true,
            showToggle = false,
            modifier = Modifier.paneRow(model, "about_rate"),
        ) { model.rate() }
        Box(Modifier.padding(top = u(24))) { SectionHeader("WEATHER CREDITS", "The LOCAL WEATHER channel, CH ${Weather.CHANNEL_NUMBER}") }
        // Read on the TV, not opened: each is a row so the remote can walk down them.
        for ((i, c) in WEATHER_CREDITS.withIndex()) {
            ToggleRow(
                title = c.title,
                subtitle = c.line,
                detail = c.detail,
                prominentDetail = true,
                on = true,
                showToggle = false,
                subtitleLines = 4,
                modifier = Modifier.paneRow(model, "about_weather_$i"),
            ) {}
        }
        Box(Modifier.padding(top = u(24))) { SectionHeader("LINKS", null) }
        // AboutLinks.all, as the Apple TV's SettingsAboutView: a line to read and open on a phone or
        // computer, not a button that opens anything.
        for (link in AboutLinks.all) {
            ToggleRow(
                title = link.title,
                subtitle = link.subtitle,
                detail = link.address,
                prominentDetail = true,
                on = true,
                showToggle = false,
                modifier = Modifier.paneRow(model, link.rowId),
            ) {}
        }
    }
}

/** The weather channel's credits (THIRD-PARTY-LICENSES.md, the web tuner's Settings): what each source asks for, in its own words where it asks. */
private class WeatherCredit(val title: String, val line: String, val detail: String)
private val WEATHER_CREDITS = listOf(
    WeatherCredit("FORECAST", "Weather data from MET Norway (api.met.no), CC BY 4.0, rearranged for display. The place you pick is sent, rounded to about a kilometre, to nostalgex.app and on to MET Norway.", "MET NORWAY"),
    WeatherCredit("PLACE NAMES", "Place names from GeoNames (geonames.org), CC BY 4.0. The place list is on this TV, so a search sends nothing.", "GEONAMES"),
    WeatherCredit("RADAR", "US National Weather Service. Data Source: Environment and Climate Change Canada. Datenbasis: Deutscher Wetterdienst, Rasterdaten bildlich wiedergegeben (CC BY 4.0). Recolored to five bands.", "NOAA ECCC DWD"),
    WeatherCredit("MAP OUTLINES", "Coastlines, lakes and borders from Natural Earth, public domain.", "NATURAL EARTH"),
    WeatherCredit("MUSIC", "An original loop, played with the FluidR3_GM sound set (MIT).", "ORIGINAL"),
)

@Composable
private fun SectionHeader(title: String, subtitle: String?) {
    // Rows sit 10 apart (#269); a section heading keeps a little more above it.
    Column(Modifier.padding(top = u(14)), verticalArrangement = Arrangement.spacedBy(u(6))) {
        Text(title, style = font(DMMonoMedium, DesignTokens.CompactSize.HEADING, Tokens.Text))
        if (subtitle != null) Text(subtitle, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2))
    }
}

@Composable
private fun Subheader(text: String) = Text(text, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2), modifier = Modifier.padding(top = u(4)))

/** SettingsLinkRow: a title, its value on the right in cyan when focused, and a chevron. */
@Composable
private fun LinkRow(title: String, value: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(u(10))
    Row(
        modifier
            .fillMaxWidth()
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .onKeyEvent { e ->
                if (e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_DPAD_CENTER && e.key.nativeKeyCode != AndroidKeyEvent.KEYCODE_ENTER) return@onKeyEvent false
                if (e.type == KeyEventType.KeyUp) onClick()
                true
            }
            .settingsRow(focused, shape)
            .padding(horizontal = u(20), vertical = u(20)),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(u(16)),
    ) {
        Text(title, style = font(DMMonoMedium, DesignTokens.CompactSize.BODY, Tokens.Text), modifier = Modifier.weight(1f))
        Text(value, style = font(DMMonoMedium, DesignTokens.CompactSize.BODY, if (focused) Tokens.Cyan else Tokens.Text2))
        Text("›", style = font(DMMonoMedium, DesignTokens.CompactSize.HEADING, if (focused) Tokens.Cyan else Tokens.Text2))
    }
}

/** AlertCountBadge: a small amber count, such as channels still short of content. */
@Composable
private fun AlertBadge(count: Int) {
    Box(
        Modifier.defaultMinSize(u(34), u(34)).clip(RoundedCornerShape(50)).background(Amber).padding(horizontal = u(if (count > 9) 9 else 0)),
        contentAlignment = Alignment.Center,
    ) {
        Text(if (count > 99) "99+" else count.toString(), style = font(DMMonoMedium, 20, Color(0xFF0A0A1A)))
    }
}

/** SettingsToggleRow: title, subtitle, an amber warning, a faint detail and the switch. */
@Composable
private fun ToggleRow(
    title: String,
    subtitle: String?,
    on: Boolean,
    modifier: Modifier = Modifier,
    detail: String? = null,
    /** The detail in white at 22 rather than the faint VT323, for a value worth reading (VERSION). */
    prominentDetail: Boolean = false,
    warning: String? = null,
    /** A small amber count beside the detail. */
    badge: Int? = null,
    loading: String? = null,
    showToggle: Boolean = true,
    /** How many lines the subtitle may take (subtitleLineLimit); RESCAN LIBRARY takes every one. */
    subtitleLines: Int = 3,
    /** False for a row that only informs while it is off: not focusable, so it cannot be pressed. */
    selectable: Boolean = true,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(u(10))
    Row(
        modifier
            .fillMaxWidth()
            .onFocusChanged { focused = it.isFocused }
            .focusable(enabled = selectable)
            .onKeyEvent { e ->
                when (e.key.nativeKeyCode) {
                    AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> {
                        // On release, so the press that opened Settings can't also choose here.
                        if (e.type == KeyEventType.KeyUp && selectable) onClick()
                        true
                    }
                    else -> false
                }
            }
            .settingsRow(focused, shape)
            .padding(horizontal = u(20), vertical = u(16)),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(u(16)),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(u(4))) {
            Text(title, style = font(DMMonoMedium, DesignTokens.CompactSize.BODY, if (on) Tokens.Text else Tokens.Text2))
            if (subtitle != null) Text(subtitle, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2), maxLines = subtitleLines)
            if (warning != null) Text(warning, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Amber), maxLines = 2)
        }
        if (loading != null) {
            Text(loading, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Cyan))
        } else {
            if (badge != null) AlertBadge(badge)
            if (detail != null) {
                Text(detail, style = if (prominentDetail) font(DMMonoMedium, DesignTokens.CompactSize.BODY, Tokens.Text2) else font(VT323, DesignTokens.CompactSize.TAG, Tokens.Text2))
            }
        }
        if (loading == null && showToggle) ToggleSwitch(on)
    }
}

/** ChannelRequirementCard: the channel, how many titles it needs against how many match, and its rules. Takes focus, so the list can be read row by row. */
@Composable
private fun RequirementCard(o: Lineup.OffAir, modifier: Modifier = Modifier) {
    val need = o.def.minItems
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(u(8))
    Column(
        modifier
            .fillMaxWidth()
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .settingsRow(focused, shape)
            .padding(horizontal = u(20), vertical = u(14)),
        verticalArrangement = Arrangement.spacedBy(u(8)),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(u(10))) {
            Box(Modifier.size(u(4), u(18)).background(hex(o.def.colorHex)))
            Text(o.def.name.uppercase(), style = font(DMMonoMedium, DesignTokens.CompactSize.BODY, Tokens.Text))
        }
        Text("Needs $need matching title${if (need == 1) "" else "s"}. You have ${o.matched}.", style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Amber))
        Column(verticalArrangement = Arrangement.spacedBy(u(4))) {
            for (line in ChannelRequirements.plainLanguage(o.def.rules)) {
                Text("\u2022 $line", style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2))
            }
        }
    }
}

@Composable
private fun ToggleSwitch(on: Boolean) {
    Box(
        Modifier
            .size(u(44), u(26))
            .clip(CircleShape)
            // ON is cyan, OFF the chosen-neutral track (#269).
            .background(if (on) Tokens.Cyan else Tokens.ChosenNeutral)
            .border(u(1), if (on) Tokens.Cyan else Tokens.RestingOutline, CircleShape)
            .padding(u(3)),
        contentAlignment = if (on) Alignment.CenterEnd else Alignment.CenterStart,
    ) {
        Box(Modifier.size(u(20)).clip(CircleShape).background(if (on) Tokens.OnCyan else Tokens.Text2))
    }
}

/** LanguagePickerSheet and StreamQualityPickerSheet: a page of choices, the one in effect marked ACTIVE. */
@Composable
private fun PickerPage(title: String, subtitle: String, options: List<Triple<String, String, String?>>, selected: String, onPick: (String) -> Unit) {
    val current = remember { FocusRequester() }
    Column(
        Modifier
            .fillMaxSize()
            .background(Brush.linearGradient(listOf(PageTop, PageBottom)))
            .verticalScroll(rememberScrollState())
            .padding(horizontal = u(80), vertical = u(60)),
        verticalArrangement = Arrangement.spacedBy(u(20)),
    ) {
        Text(title, style = font(DMMonoMedium, DesignTokens.CompactSize.HEADING, Tokens.Text))
        Text(subtitle, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2))
        Column(verticalArrangement = Arrangement.spacedBy(u(10))) {
            for ((code, label, note) in options) {
                val isSel = code == selected
                var focused by remember { mutableStateOf(false) }
                val shape = RoundedCornerShape(u(10))
                Row(
                    (if (isSel) Modifier.focusRequester(current) else Modifier)
                        .fillMaxWidth()
                        .onFocusChanged { focused = it.isFocused }
                        .focusable()
                        .onKeyEvent { e ->
                            when (e.key.nativeKeyCode) {
                                AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> {
                                    if (e.type == KeyEventType.KeyUp) onPick(code)
                                    true
                                }
                                else -> false
                            }
                        }
                        .settingsRow(focused, shape)
                        .padding(horizontal = u(20), vertical = u(16)),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(u(4))) {
                        Text(label, style = font(DMMonoMedium, DesignTokens.CompactSize.BODY, if (isSel) Tokens.Cyan else Tokens.Text))
                        if (note != null) Text(note, style = font(DMMono, DesignTokens.Size.CAPTION, Tokens.Text2))
                    }
                    if (isSel) Text("ACTIVE", style = font(VT323, 20, Cyan.copy(alpha = 0.7f)))
                }
            }
        }
    }
    LaunchedEffect(Unit) { runCatching { current.requestFocus() } }
}


/** The shared lift (#267): the row under the cursor grows by 3%. */
private fun Modifier.settingsLift(focused: Boolean): Modifier =
    graphicsLayer { val k = if (focused) DesignTokens.Row.LIFT else 1f; scaleX = k; scaleY = k }

/**
 * A Settings row in the shared state (#267, #269): a resting row with a 1.5 pt outline; under the
 * cursor, the selected-row fill, a 3 pt cyan outline, a cyan glow and a 3% lift.
 */
@Composable
private fun Modifier.settingsRow(focused: Boolean, shape: androidx.compose.ui.graphics.Shape): Modifier =
    this.settingsLift(focused)
        .then(if (focused) Modifier.cyanGlow() else Modifier)
        .clip(shape)
        .background(if (focused) Tokens.SelectedRow else Tokens.Row)
        .border(u(if (focused) DesignTokens.Row.SELECTED_OUTLINE.toFloat() else DesignTokens.Row.RESTING_OUTLINE), if (focused) Tokens.Cyan else Tokens.RestingOutline, shape)
