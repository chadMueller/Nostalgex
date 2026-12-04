package com.muellhaus.nostalgex.engine

/**
 * How Retro mode lays the picture out (I-118, Apple TV 1.0.35 `f8be01a6`): it fills its frame (the screen in full screen, the 4:3
 * box in the guide) and is scaled a little past it, the way a CRT's overscan hid the edges of the picture. A viewer's photos of
 * 4K files in full screen Retro showed the picture's last row or column smeared across the bottom or right of the screen, never
 * with Retro off; the overscan keeps a file's edge rows and columns off the screen. The subtitles are drawn outside the scaled
 * view (I-116) and do not move.
 */
object RetroPicture {
    /** 3% past the frame: 1.5% off each edge. */
    const val OVERSCAN = 0.03f

    const val OVERSCAN_SCALE = 1f + OVERSCAN

    /** The share of the picture that is off screen on one axis at this overscan (about 2.9%, 1.5% per edge). */
    fun hiddenShare(scale: Float = OVERSCAN_SCALE): Float = 1f - 1f / scale
}
