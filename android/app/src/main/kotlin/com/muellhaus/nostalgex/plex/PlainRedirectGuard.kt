package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.PlainAddress
import okhttp3.Interceptor
import okhttp3.Request
import okhttp3.Response
import java.io.IOException

/**
 * A request to a plain home address (`http://192.168.1.5:32400`, [PlainAddress]) that carries the Plex token is never sent on to wherever
 * the answer says: a redirect is a failure. Added as a network interceptor, so it sees each hop before OkHttp follows it, and the token
 * (a header here, a query parameter on the media and artwork URLs) never reaches a second address. Requests with no token (a local server
 * with no plex.tv sign-in, the identity probe) are left alone.
 */
internal object PlainRedirectGuard : Interceptor {
    class Refused : IOException("a redirect from the plain home address is refused")

    internal fun carriesToken(r: Request): Boolean =
        r.header("X-Plex-Token") != null || r.url.queryParameter("X-Plex-Token") != null

    /** Whether [response] to [request] is a redirect that must not be followed. */
    internal fun refuses(request: Request, response: Response): Boolean =
        response.isRedirect && PlainAddress.isPlainUrl(request.url.toString()) && carriesToken(request)

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val response = chain.proceed(request)
        if (refuses(request, response)) {
            response.close()
            throw Refused()
        }
        return response
    }
}
