package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** N-103: the holiday invite is the channel name's size at each GUIDE TEXT SIZE, as the Apple TV 1.0.35 and the Roku 1.0.16. */
class SeasonalInviteSizeTest {
    @Test fun theTextIsTheChannelNamesSizeAtEveryStep() {
        for (step in GuideTextSize.entries) {
            val m = step.metrics
            assertEquals("$step", m.name, SeasonalInviteSize.textSize(m))
        }
    }

    @Test fun theRokusThreeSizesAreTheSame() {
        // Roku 1.0.16: 17, 20 and 29 px at the three steps.
        assertEquals(listOf(17, 20, 29), GuideTextSize.entries.map { SeasonalInviteSize.textSize(it.metrics) })
    }

    @Test fun thePillsPaddingGrowsWithTheText() {
        assertEquals(6, SeasonalInviteSize.padV(20))
        assertEquals(12, SeasonalInviteSize.padH(20))
        assertEquals(5, SeasonalInviteSize.padV(17))
        assertEquals(9, SeasonalInviteSize.padV(29))
        assertEquals(17, SeasonalInviteSize.padH(29))
    }

    @Test fun theHeadlineGoesBeforeAnythingWouldWrapAndThePillStays() {
        // 20 + headline + 14 + pill + 20 against the band.
        assertTrue(SeasonalInviteSize.fits(600.0, 500.0, 1200.0))
        assertTrue("exactly full still fits", SeasonalInviteSize.fits(600.0, 546.0, 1200.0))
        assertFalse(SeasonalInviteSize.fits(600.0, 547.0, 1200.0))
        assertFalse("a narrow band drops the lead sentence", SeasonalInviteSize.fits(700.0, 700.0, 1200.0))
    }
}
