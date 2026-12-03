package com.muellhaus.nostalgex.engine

import kotlin.math.roundToInt

/**
 * The holiday invite's type (N-103, the Apple TV's SeasonalInviteRow `f8be01a6` and the Roku's `NxSeasonalInviteSizes`
 * `0359260f`; Chad, 2026-12-01: "tis the season call out is huge"). Its headline and its pill are both the size of a channel
 * name at the GUIDE TEXT SIZE step, in the grid's own face, and the band is one guide row tall, so the invite is part of the
 * grid at every step. They were 22 and 14 units at every step. All sizes are guide units (1920 x 1080 points).
 */
object SeasonalInviteSize {
    /** The headline's and the pill's text size: the channel name's at this step (17, 20 or 29 at SMALLER, DEFAULT and LARGER). */
    fun textSize(text: GuideTextMetrics): Int = text.name

    /** The pill's padding grows with the text: 0.3 of it above and below, 0.6 on each side, rounded (6 and 12 at DEFAULT). */
    fun padV(size: Int): Int = (size * 0.3).roundToInt()
    fun padH(size: Int): Int = (size * 0.6).roundToInt()

    /** The band's margin on each side, and the gap between the headline and the pill. */
    const val MARGIN = 20
    const val GAP = 14

    /**
     * Whether the headline and the pill share one line: the headline's width, the gap and the pill's width inside the band
     * less its margin on each side. When they do not, the headline (the lead sentence) goes and the pill stays; the text
     * never shrinks below the rows' size.
     */
    fun fits(headlineWidth: Double, pillWidth: Double, bandWidth: Double): Boolean =
        MARGIN + headlineWidth + GAP + pillWidth + MARGIN <= bandWidth
}
