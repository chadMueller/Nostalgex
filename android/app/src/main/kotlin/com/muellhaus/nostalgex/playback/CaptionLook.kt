package com.muellhaus.nostalgex.playback

import android.content.Context
import android.graphics.Color
import android.view.accessibility.CaptioningManager
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView

/**
 * How subtitles and closed captions look (I-111). Media3's default is white text on a black box,
 * which Plex's look, white text with an outline and nothing behind it, is cleaner than.
 *
 * The look is one thing, with no Nostalgex setting: white text, no background, no window, a black
 * outline, the default typeface and the system's text size. The exception is a viewer who turned
 * captions on in Android's accessibility settings (Settings, Accessibility, Captions): then their
 * own style and size are used, as Media3 does by default.
 *
 * Android allows one edge type, so the outline is used alone. A drop shadow would have to replace
 * it, and the outline is what keeps white text readable over a bright scene.
 */
@OptIn(UnstableApi::class)
object CaptionLook {
    /** White text, transparent background, transparent window, a black outline, the default typeface. */
    val STYLE = CaptionStyleCompat(
        Color.WHITE,
        Color.TRANSPARENT,
        Color.TRANSPARENT,
        CaptionStyleCompat.EDGE_TYPE_OUTLINE,
        Color.BLACK,
        null,
    )

    /** Whether the viewer's own caption style applies: captions are switched on in the system's accessibility settings. */
    fun viewerStyleApplies(captioningEnabled: Boolean): Boolean = captioningEnabled

    /** The style to show, or null when the viewer's own applies. */
    fun styleFor(captioningEnabled: Boolean): CaptionStyleCompat? = if (viewerStyleApplies(captioningEnabled)) null else STYLE

    /** Sets the look on a player's subtitle view (the full screen's and the guide's box). The size is the system's either way. */
    fun apply(view: SubtitleView?, context: Context) {
        view ?: return
        val enabled = (context.getSystemService(Context.CAPTIONING_SERVICE) as? CaptioningManager)?.isEnabled == true
        val style = styleFor(enabled)
        if (style == null) view.setUserDefaultStyle() else view.setStyle(style)
        view.setUserDefaultTextSize()
    }
}
