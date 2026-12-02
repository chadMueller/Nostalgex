package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** I-118: Retro keeps the picture's edge rows and columns off the screen. */
class RetroPictureTest {
    @Test fun threePercentPastTheFrame() {
        assertEquals(0.03f, RetroPicture.OVERSCAN, 0f)
        assertEquals(1.03f, RetroPicture.OVERSCAN_SCALE, 0.0001f)
    }

    @Test fun aboutOnePointFivePercentIsOffEachEdge() {
        val perEdge = RetroPicture.hiddenShare() / 2
        assertEquals(0.0146f, perEdge, 0.0005f)
        // 16 px of 1080 at the top and the bottom, 28 of 1920 at the sides.
        assertEquals(15.8f, perEdge * 1080, 0.5f)
        assertEquals(28.1f, perEdge * 1920, 0.6f)
        assertTrue("at least a pixel of a 4K file's edge goes", perEdge * 2160 >= 1f)
    }
}
