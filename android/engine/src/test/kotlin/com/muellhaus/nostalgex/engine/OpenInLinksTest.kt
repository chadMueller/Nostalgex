package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** N-102: the links OPEN IN PLEX and OPEN IN JELLYFIN send. */
class OpenInLinksTest {
    private val machine = "0a1b2c3d4e5f60718293a4b5c6d7e8f901234567"

    @Test fun plexLinksTheItemOnItsServerForAMovieOrAnEpisode() {
        // An episode and a movie are both just a rating key; the link is the item's page either way.
        assertEquals("plex://server://$machine/com.plexapp.plugins.library/library/metadata/48213", OpenInPlex.itemLink(machine, "48213"))
        assertEquals("plex://server://$machine/com.plexapp.plugins.library/library/metadata/7", OpenInPlex.itemLink(machine, "7"))
    }

    @Test fun plexHasNoLinkWhenTheServerOrTheItemCantBeNamed() {
        assertNull("no machine identifier", OpenInPlex.itemLink(null, "48213"))
        assertNull("blank machine identifier", OpenInPlex.itemLink("", "48213"))
        assertNull("a machine identifier with a slash", OpenInPlex.itemLink("abc/../def12345", "48213"))
        assertNull("no key", OpenInPlex.itemLink(machine, null))
        assertNull("a key that is not a number", OpenInPlex.itemLink(machine, "48213/children"))
        assertNull("a Jellyfin id", OpenInPlex.itemLink(machine, "0a1b2c3d4e5f60718293a4b5c6d7e8f9"))
    }

    @Test fun thePreplayFallbackIsWhatItSentBefore() {
        assertEquals("plex://preplay/?metadataKey=%2Flibrary%2Fmetadata%2F48213&server=$machine", OpenInPlex.preplayLink(machine, "48213"))
        assertEquals("plex://preplay/?metadataKey=%2Flibrary%2Fmetadata%2F48213&server=", OpenInPlex.preplayLink(null, "48213"))
    }

    @Test fun plexConstants() {
        assertEquals("com.plexapp.android", OpenInPlex.PACKAGE)
        assertEquals("android.intent.extra.START_PLAYBACK", OpenInPlex.START_PLAYBACK_EXTRA)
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
