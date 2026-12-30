package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The panel's Up key, held to the Apple TV's NowPlayingPanelLayout.upClosesPanel (I-137: Up did nothing inside
 * an open list on the Google TV, so a saved option below the first row left the rows above it out of reach).
 */
class NowPlayingPanelKeysTest {
    @Test fun upClosesThePanelOnlyWhenItHadNowhereToGoAndNoListIsOpen() {
        assertTrue(NowPlayingPanelKeys.upClosesPanel(moveFailed = true, pickerOpen = false))
        assertFalse(NowPlayingPanelKeys.upClosesPanel(moveFailed = false, pickerOpen = false))
        assertFalse(NowPlayingPanelKeys.upClosesPanel(moveFailed = true, pickerOpen = true))
    }

    @Test fun anOpenListKeepsUpForItsOwnRows() {
        // The panel's key handler must not take Up while a list is open, or focus can never move above the saved row.
        assertFalse(NowPlayingPanelKeys.panelTakesUp(pickerOpen = true))
        assertTrue(NowPlayingPanelKeys.panelTakesUp(pickerOpen = false))
    }

    @Test fun aListOpensOnTheSavedOption() =
        assertEquals(2, NowPlayingPanelKeys.pickerFocusIndex(listOf("__system__", "en", "es", "fr"), "es"))

    @Test fun aSavedOptionTheListDoesNotOfferOpensOnTheFirstRow() {
        assertEquals(0, NowPlayingPanelKeys.pickerFocusIndex(listOf("__system__", "en", "es"), "pt"))
        assertEquals(0, NowPlayingPanelKeys.pickerFocusIndex(listOf("OFF", "15", "30"), null))
    }

    @Test fun anEmptyListHasNoRowToFocus() =
        assertEquals(-1, NowPlayingPanelKeys.pickerFocusIndex(emptyList(), "en"))
}
