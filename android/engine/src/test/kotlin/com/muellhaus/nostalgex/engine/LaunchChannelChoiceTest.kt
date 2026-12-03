package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * OPEN ON WEATHER (N-100): which channel a launch tunes first. The order lives in
 * [LaunchChannelChoice]: a link's channel, then CH 299 (switch on, in the lineup, a place set),
 * then OPEN ON LAST CHANNEL's channel, then the first library channel. The Apple TV's
 * OpenOnWeatherTests, case for case.
 */
class LaunchChannelChoiceTest {
    private data class Ch(val id: Int, val name: String, val weather: Boolean = false)

    private val library = listOf(Ch(1, "ACTION"), Ch(2, "COMEDY"), Ch(401, "TOM HANKS"))
    private val weatherCh = Ch(Weather.CHANNEL_ID, Weather.CHANNEL_NAME, weather = true)
    private val withWeather = library + weatherCh

    private fun choose(
        channels: List<Ch>,
        weather: Boolean,
        place: Boolean = true,
        remembered: Ch? = null,
        link: Ch? = null,
        demo: Boolean = false,
    ) = LaunchChannelChoice.choose(channels, { it.weather }, link, weather, place, remembered, demo)?.channel?.id

    @Test fun theLineupUsedHereHasCH299() {
        assertTrue(withWeather.any { it.weather })
        assertFalse(library.any { it.weather })
    }

    // The order

    @Test fun weatherOnOpensCH299() {
        assertEquals(weatherCh.id, choose(withWeather, weather = true))
    }

    @Test fun weatherOnWinsOverOpenOnLastChannel() {
        assertEquals(weatherCh.id, choose(withWeather, weather = true, remembered = library[2]))
    }

    @Test fun weatherOffWithLastChannelOnOpensTheRememberedChannel() {
        assertEquals(401, choose(withWeather, weather = false, remembered = library[2]))
    }

    @Test fun weatherOffAndLastChannelOffOpensTheFirstLibraryChannel() {
        assertEquals("CH 299 is never the plain default", 1, choose(withWeather, weather = false))
        // Even when the guide lists CH 299 first.
        assertEquals(1, choose(listOf(weatherCh) + library, weather = false))
    }

    @Test fun weatherOnWithLastChannelOffStillOpensCH299() {
        assertEquals(weatherCh.id, choose(withWeather, weather = true, remembered = null))
    }

    @Test fun aRememberedWeatherChannelStillOpensWithOpenOnWeatherOff() {
        // OPEN ON LAST CHANNEL on, and CH 299 was the last channel watched: as it did before this switch.
        assertEquals(weatherCh.id, choose(withWeather, weather = false, remembered = weatherCh))
    }

    // A link

    @Test fun aLinkWinsOverWeatherAndTheRememberedChannel() {
        val r = LaunchChannelChoice.choose(withWeather, { it.weather }, library[1], true, true, library[2])!!
        assertEquals(2, r.channel.id)
        assertTrue("a link opens full screen", r.viaLink)
    }

    @Test fun aLinkToCH299OpensItWithTheSwitchOff() {
        val r = LaunchChannelChoice.choose(withWeather, { it.weather }, weatherCh, false, true, library[2])!!
        assertEquals(weatherCh.id, r.channel.id)
        assertTrue(r.viaLink)
    }

    @Test fun noLinkIsNotFullScreen() {
        assertFalse(LaunchChannelChoice.choose(withWeather, { it.weather }, null, true, true, null)!!.viaLink)
    }

    @Test fun aLinkThatNamedNoChannelFallsThrough() {
        // AppModel resolves the link with DeepLink.channelIndex first; a miss arrives here as null.
        assertEquals(weatherCh.id, choose(withWeather, weather = true, link = null))
        assertEquals(2, choose(withWeather, weather = false, remembered = library[1], link = null))
    }

    // Weather disabled

    @Test fun theWeatherChannelSwitchedOffOpensAsUsual() {
        // SHOW LOCAL WEATHER off: CH 299 is not in the lineup at all.
        assertEquals(401, choose(library, weather = true, remembered = library[2]))
        assertEquals(1, choose(library, weather = true))
    }

    @Test fun noPlaceSetOpensAsUsual() {
        assertEquals(401, choose(withWeather, weather = true, place = false, remembered = library[2]))
        assertEquals(1, choose(withWeather, weather = true, place = false))
    }

    // Demo mode and the edges

    @Test fun demoModeNeverOpensOnWeatherALinkOrTheMemory() {
        assertEquals(1, choose(withWeather, weather = true, remembered = library[2], link = library[1], demo = true))
    }

    @Test fun noChannelsOpensNothing() {
        assertNull(choose(emptyList(), weather = true))
    }

    @Test fun aLineupOfOnlyCH299OpensIt() {
        assertEquals(weatherCh.id, choose(listOf(weatherCh), weather = false))
    }

    // The switch

    @Test fun offByDefaultAndAStoredChoiceStands() {
        assertFalse("this pins what ships: off unless the viewer turns it on", OpenOnWeather.ENABLED_BY_DEFAULT)
        assertFalse("never chose", OpenOnWeather.isOn(null))
        assertTrue(OpenOnWeather.isOn(true))
        assertFalse(OpenOnWeather.isOn(false))
        assertEquals("nostalgex_open_on_weather", OpenOnWeather.ENABLED_KEY)
    }

    @Test fun theRowSaysWhyItIsUnavailable() {
        assertNull(OpenOnWeather.blocker(channelOn = true, hasPlace = true))
        assertEquals("CHANNEL OFF", OpenOnWeather.blocker(channelOn = false, hasPlace = true))
        assertEquals("CHANNEL OFF", OpenOnWeather.blocker(channelOn = false, hasPlace = false))
        assertEquals("NO LOCATION", OpenOnWeather.blocker(channelOn = true, hasPlace = false))
    }

    @Test fun perTVNeverSynced() {
        assertFalse(OpenOnWeather.ENABLED_KEY in SyncedPreferences.keys.map { it.name })
    }
}
