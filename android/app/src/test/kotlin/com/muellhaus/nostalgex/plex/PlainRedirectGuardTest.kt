package com.muellhaus.nostalgex.plex

import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A request that carries the Plex token to a plain home address is never sent on by a redirect (#399). */
class PlainRedirectGuardTest {
    private fun request(url: String, token: Boolean = true, asQuery: Boolean = false): Request {
        val u = if (token && asQuery) "$url?X-Plex-Token=secret" else url
        return Request.Builder().url(u).apply { if (token && !asQuery) header("X-Plex-Token", "secret") }.build()
    }
    private fun response(r: Request, code: Int) = Response.Builder().request(r).protocol(Protocol.HTTP_1_1).code(code).message("x")
        .apply { if (code in 300..399) header("Location", "http://198.51.100.9/") }.build()

    @Test fun everyRedirectFromAPlainAddressWithATokenIsRefused() {
        for (code in listOf(301, 302, 303, 307, 308)) {
            val header = request("http://192.168.1.5:32400/library/sections")
            val query = request("http://192.168.1.5:32400/video/part", asQuery = true)
            assertTrue("header, $code", PlainRedirectGuard.refuses(header, response(header, code)))
            assertTrue("query, $code", PlainRedirectGuard.refuses(query, response(query, code)))
        }
    }

    @Test fun theRestIsLeftAlone() {
        val ok = request("http://192.168.1.5:32400/identity")
        assertFalse("an answer is not a redirect", PlainRedirectGuard.refuses(ok, response(ok, 200)))
        val secure = request("https://192-168-1-5.abc.plex.direct:32400/library/sections")
        assertFalse("a secure address redirects as it always did", PlainRedirectGuard.refuses(secure, response(secure, 302)))
        val tokenless = request("http://192.168.1.5:32400/identity", token = false)
        assertFalse("nothing to protect: a local server with no sign-in", PlainRedirectGuard.refuses(tokenless, response(tokenless, 302)))
        val publicAddress = request("http://203.0.113.9:32400/library/sections")
        assertFalse("not a plain home address", PlainRedirectGuard.refuses(publicAddress, response(publicAddress, 302)))
    }
}
