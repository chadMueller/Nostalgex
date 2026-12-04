package com.muellhaus.nostalgex.playback

import android.graphics.Color
import androidx.media3.ui.CaptionStyleCompat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/** I-111: subtitles are white text with an outline and no box, unless the viewer set their own style in Android's accessibility settings. */
class CaptionLookTest {
    @Test fun theLookIsWhiteTextWithABlackOutlineAndNothingBehindIt() {
        val s = CaptionLook.STYLE
        assertEquals(Color.WHITE, s.foregroundColor)
        assertEquals("no box", Color.TRANSPARENT, s.backgroundColor)
        assertEquals("no window", Color.TRANSPARENT, s.windowColor)
        assertEquals(CaptionStyleCompat.EDGE_TYPE_OUTLINE, s.edgeType)
        assertEquals(Color.BLACK, s.edgeColor)
        assertNull("the default typeface", s.typeface)
    }

    @Test fun withSystemCaptionsOffTheLookIsOurs() {
        assertSame(CaptionLook.STYLE, CaptionLook.styleFor(captioningEnabled = false))
    }

    @Test fun withSystemCaptionsOnTheViewersStyleWins() {
        assertNull(CaptionLook.styleFor(captioningEnabled = true))
    }
}
