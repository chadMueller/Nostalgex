package com.muellhaus.nostalgex.engine

/**
 * How Retro mode lays the picture out (I-118, Apple TV 1.0.35 `f8be01a6`): it fills its frame (the screen in full screen, the 4:3
 * box in the guide) and is scaled a little past it, the way a CRT's overscan hid the edges of the picture. A viewer's photos of
 * 4K files in full screen Retro showed the picture's last row or column smeared across the bottom or right of the screen, never
 * with Retro off; the overscan keeps a file's edge rows and columns off the screen. The subtitles are drawn outside the scaled
 * view (I-116) and do not move.
 *
 * #375 (Apple TV `RetroPicture.fullScreenBox`, `appletv/375-retro-43`): in full screen a picture narrower than the screen
 * (4:3, 1.37, 1.66) is fitted to the screen's full height and centred, with black bars at the sides, and the overscan, the scanlines,
 * the vignette and the flicker all belong to that frame, not to the screen; the guide's 4:3 box is not touched. A picture as wide
 * as the screen, or wider, fills it as before.
 */
object RetroPicture {
    /** 3% past the frame: 1.5% off each edge. */
    const val OVERSCAN = 0.03f

    const val OVERSCAN_SCALE = 1f + OVERSCAN

    /** The share of the picture that is off screen on one axis at this overscan (about 2.9%, 1.5% per edge). */
    fun hiddenShare(scale: Float = OVERSCAN_SCALE): Float = 1f - 1f / scale

    /** How much narrower than the screen a picture must be, as a share of the screen's width over height, to get the framed look. */
    const val FRAME_TOLERANCE = 0.02f

    /** A frame in the screen's units (pixels, dp), centred on the screen. */
    data class Frame(val width: Float, val height: Float)

    /**
     * The picture's shape as shown: its coded size with the pixel shape applied, so a DVD's 720x480 (a stretched pixel) is 4:3 or 16:9
     * as it plays, not 1.5. Null while there is no size yet (a new item before its first frame): the caller keeps the last it had.
     */
    fun displayAspect(width: Int, height: Int, pixelWidthHeightRatio: Float): Float? {
        if (width <= 0 || height <= 0) return null
        val shape = if (pixelWidthHeightRatio > 0f && pixelWidthHeightRatio.isFinite()) pixelWidthHeightRatio else 1f
        return width * shape / height
    }

    /**
     * The frame Retro draws full screen in: the whole screen unless the picture's display aspect is more than [FRAME_TOLERANCE] below
     * the screen's, then the screen's full height at the picture's shape. An unknown aspect is the whole screen.
     */
    fun fullScreenBox(screenWidth: Float, screenHeight: Float, pictureAspect: Float?): Frame {
        if (screenWidth <= 0f || screenHeight <= 0f || pictureAspect == null || pictureAspect <= 0f || !pictureAspect.isFinite()) return Frame(screenWidth, screenHeight)
        val screenAspect = screenWidth / screenHeight
        if (pictureAspect >= screenAspect * (1f - FRAME_TOLERANCE)) return Frame(screenWidth, screenHeight)
        return Frame(screenHeight * pictureAspect, screenHeight)
    }
}
