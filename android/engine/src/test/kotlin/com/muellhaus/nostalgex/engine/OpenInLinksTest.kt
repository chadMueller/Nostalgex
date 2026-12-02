package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** N-102: the links OPEN IN PLEX and OPEN IN JELLYFIN send. */
class OpenInLinksTest {
    private val machine = "0a1b2c3d4e5f60718293a4b5c6d7e8f901234567"

    @Test fun plexNamesTheItemOnItsServerForAMovieOrAnEpisode() {
        // An episode and a movie are both just a rating key; the link is the item's own either way.
        assertEquals("server://$machine/com.plexapp.plugins.library/library/metadata/48213", OpenInPlex.serverUri(machine, "48213"))
        assertEquals("server://$machine/com.plexapp.plugins.library/library/metadata/7", OpenInPlex.serverUri(machine, "7"))
    }

    /** The link proven on the Google TV: Plex for Android TV 2026.23.1 started Aladdin (604) playing at once. */
    @Test fun theWatchLinkIsTheOneThatPlayedOnTheTV() {
        assertEquals(
            "plex://watch/video?uri=server%3A%2F%2F$machine%2Fcom.plexapp.plugins.library%2Flibrary%2Fmetadata%2F604&offset=0",
            OpenInPlex.watchLink(machine, "604"),
        )
    }

    @Test fun theWatchLinkCarriesTheOffsetInSecondsLikePlexsOwnRows() {
        assertEquals(
            "plex://watch/video?uri=server%3A%2F%2F$machine%2Fcom.plexapp.plugins.library%2Flibrary%2Fmetadata%2F48213&offset=2490",
            OpenInPlex.watchLink(machine, "48213", offsetSec = 2490),
        )
        assertEquals("a negative offset is the start", true, OpenInPlex.watchLink(machine, "48213", -5)!!.endsWith("&offset=0"))
    }

    @Test fun plexHasNoLinkWhenTheServerOrTheItemCantBeNamed() {
        assertNull("no machine identifier", OpenInPlex.watchLink(null, "48213"))
        assertNull("blank machine identifier", OpenInPlex.watchLink("", "48213"))
        assertNull("a machine identifier with a slash", OpenInPlex.watchLink("abc/../def12345", "48213"))
        assertNull("no key", OpenInPlex.watchLink(machine, null))
        assertNull("a key that is not a number", OpenInPlex.watchLink(machine, "48213/children"))
        assertNull("a Jellyfin id", OpenInPlex.watchLink(machine, "0a1b2c3d4e5f60718293a4b5c6d7e8f9"))
        assertNull(OpenInPlex.serverUri(machine, "48213/children"))
    }

    @Test fun thePreplayFallbackIsWhatItSentBefore() {
        assertEquals("plex://preplay/?metadataKey=%2Flibrary%2Fmetadata%2F48213&server=$machine", OpenInPlex.preplayLink(machine, "48213"))
        assertEquals("plex://preplay/?metadataKey=%2Flibrary%2Fmetadata%2F48213&server=", OpenInPlex.preplayLink(null, "48213"))
    }

    @Test fun plexConstants() {
        assertEquals("com.plexapp.android", OpenInPlex.PACKAGE)
    }

    @Test fun jellyfinGetsAUuidWithDashes() {
        assertEquals("0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9", OpenInJellyfin.itemId("0a1b2c3d4e5f60718293a4b5c6d7e8f9"))
        assertEquals("0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9", OpenInJellyfin.itemId("0A1B2C3D4E5F60718293A4B5C6D7E8F9"))
    }

    @Test fun jellyfinKeepsAnIdThatIsAlreadyDashedOrNotAnId() {
        assertEquals("0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9", OpenInJellyfin.itemId("0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9"))
        assertEquals("12345", OpenInJellyfin.itemId("12345"))
    }

    @Test fun jellyfinConstants() {
        assertEquals("org.jellyfin.androidtv", OpenInJellyfin.PACKAGE)
        assertEquals("ItemId", OpenInJellyfin.ITEM_ID_EXTRA)
    }
}
