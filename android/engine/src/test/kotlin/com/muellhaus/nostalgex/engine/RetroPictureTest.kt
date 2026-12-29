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

    // #375: the frame, on the 1920x1080 screen (1.778).
    private fun frame(aspect: Float?) = RetroPicture.fullScreenBox(1920f, 1080f, aspect)

    @Test fun aFourByThreePictureIsFittedToTheFullHeight() {
        val f = frame(4f / 3f)
        assertEquals(1080f, f.height, 0f)
        assertEquals(1440f, f.width, 0.5f)
    }

    @Test fun narrowerThanSixteenByNineGetsBarsAndWiderOrEqualFillsTheScreen() {
        assertEquals(1080f * 1.37f, frame(1.37f).width, 0.5f)
        assertEquals(1080f * 1.66f, frame(1.66f).width, 0.5f)
        for (wide in listOf(16f / 9f, 1.85f, 2.0f, 2.39f)) {
            val f = frame(wide)
            assertEquals("$wide fills", 1920f, f.width, 0f)
            assertEquals(1080f, f.height, 0f)
        }
    }

    @Test fun theToleranceIsTwoPercentBelowTheScreensShape() {
        // 1.778 * 0.98 = 1.742: a picture a hair under that is framed, a hair over it fills (a 1.76 film is not given bars).
        assertEquals(1920f, frame(1.76f).width, 0f)
        assertEquals(1080f * 1.74f, frame(1.74f).width, 0.5f)
    }

    @Test fun noSizeYetIsTheWholeScreen() {
        assertEquals(RetroPicture.Frame(1920f, 1080f), frame(null))
        assertEquals(RetroPicture.Frame(1920f, 1080f), frame(0f))
        assertEquals(RetroPicture.Frame(1920f, 1080f), frame(Float.NaN))
    }

    @Test fun theShapeIsTheDisplayOneWithThePixelShapeApplied() {
        // A DVD: 720x480 coded; a 32:27 pixel plays 16:9, an 8:9 pixel plays 4:3.
        assertEquals(16f / 9f, RetroPicture.displayAspect(720, 480, 32f / 27f)!!, 0.005f)
        assertEquals(4f / 3f, RetroPicture.displayAspect(720, 480, 8f / 9f)!!, 0.005f)
        assertEquals(1.5f, RetroPicture.displayAspect(720, 480, 1f)!!, 0f)
        // A missing pixel shape counts as square; no size is no answer.
        assertEquals(1.5f, RetroPicture.displayAspect(720, 480, 0f)!!, 0f)
        assertEquals(null, RetroPicture.displayAspect(0, 0, 1f))
    }

    @Test fun otherScreenShapesUseTheirOwnWidthOverHeight() {
        // A 4:3 picture on a 21:9 screen: still the full height, the bars are wider.
        val f = RetroPicture.fullScreenBox(2560f, 1080f, 4f / 3f)
        assertEquals(1440f, f.width, 0.5f)
        // 16:9 on a 16:10 screen is wider than the screen's shape: the whole screen, as before.
        assertEquals(RetroPicture.Frame(1920f, 1200f), RetroPicture.fullScreenBox(1920f, 1200f, 16f / 9f))
    }
}
