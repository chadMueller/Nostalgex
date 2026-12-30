package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** The server stream's request carries no subtitle burn-in (GitHub #382, I-146). */
class PlexServerStreamTest {
    private fun params(token: String? = "tok") =
        PlexServerStream.params("21503", 90, token, "sess", "client", true, StreamQuality.AUTO, "extra").toMap()

    @Test fun thePlatformIsLowerCaseSoPlexsAndroidProfileDoesNotForceTheBurnIn() =
        assertEquals("android", params()["X-Plex-Platform"])

    @Test fun subtitlesAreAskedForNone() = assertEquals("none", params()["subtitles"])

    @Test fun theRestOfTheRequestIsAsItWas() {
        val p = PlexServerStream.params("21503", 90, "tok", "sess", "client", true, StreamQuality.AUTO, "extra")
        assertEquals(
            listOf("path", "mediaIndex", "partIndex", "protocol", "offset", "copyts", "X-Plex-Token", "session", "X-Plex-Session-Identifier",
                "X-Plex-Client-Identifier", "X-Plex-Product", "X-Plex-Platform", "X-Plex-Device", "subtitles", "location", "maxVideoBitrate",
                "videoQuality", "videoResolution", "autoAdjustQuality", "directStream", "directStreamAudio", "X-Plex-Client-Profile-Extra"),
            p.map { it.first },
        )
        val m = p.toMap()
        assertEquals("/library/metadata/21503", m["path"]); assertEquals("90", m["offset"]); assertEquals("lan", m["location"])
        assertEquals("40000", m["maxVideoBitrate"]); assertEquals("3840x2160", m["videoResolution"]); assertEquals("extra", m["X-Plex-Client-Profile-Extra"])
        assertEquals("android", m["X-Plex-Platform"]); assertEquals("Android TV", m["X-Plex-Device"])
    }

    @Test fun aServerWithNoTokenSendsNone() = assertFalse("X-Plex-Token" in params(token = ""))
}
