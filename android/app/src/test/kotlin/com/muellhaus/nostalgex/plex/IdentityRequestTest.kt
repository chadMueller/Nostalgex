package com.muellhaus.nostalgex.plex

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Test

/**
 * The address probe asks "whose server is this" before the account's token goes anywhere: /identity answers without a token, and an
 * address from plex.tv's list can be another server's now. So the probe carries the client's name and id, and no token.
 */
class IdentityRequestTest {
    private val client = PlexClient("client-id", "1.0.0")

    @Test fun theProbeCarriesNoTokenInTheHeaderOrTheQuery() {
        val req = client.identityRequest("http://203-0-113-9.abc.plex.direct:32400")
        assertEquals("http://203-0-113-9.abc.plex.direct:32400/identity", req.url.toString())
        assertEquals(null, req.header("X-Plex-Token"))
        assertEquals(null, req.url.queryParameter("X-Plex-Token"))
        assertFalse("no token-shaped header at all", req.headers.names().any { it.contains("token", ignoreCase = true) })
    }

    @Test fun theProbeStillNamesTheClient() {
        val req = client.identityRequest("https://example.invalid:32400")
        assertEquals("client-id", req.header("X-Plex-Client-Identifier"))
        assertNotNull(req.header("X-Plex-Product"))
    }

    @Test fun aRequestForARealReadStillCarriesTheToken() {
        assertEquals("t", client.requestFor("https://example.invalid:32400/library/sections", "t").header("X-Plex-Token"))
    }
}
