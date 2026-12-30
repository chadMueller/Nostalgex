package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.EveryLibraryFailed
import kotlinx.coroutines.CancellationException
import java.io.IOException

/**
 * A saved server address that has stopped working (#393): the address a server was found on at sign-in is kept for good, so a TV
 * that signed in while its network could only reach the server's public address went on using it after the network was fixed, and
 * every refresh failed. Neither the Apple TV nor the web tuner asks again; this does: when a read finds the saved address
 * unreachable, the server is looked up again at plex.tv, and if it now answers on another address that one is saved and used.
 */
object AddressRecovery {
    /**
     * Whether a failed read says the address does not answer, as against the server answering with an error of its own: nothing
     * connected (refused, timed out, a name that no longer resolves), or a gateway in front of the server with nothing behind it
     * (408, 502, 503, 504). A 401, 403, 404 or 500 is the server talking, so another address would not change it.
     */
    fun looksUnreachable(e: Throwable): Boolean {
        val cause = (e as? EveryLibraryFailed)?.cause ?: e
        return when (cause) {
            is PlexHttpException -> cause.code in GATEWAY
            is PlexClient.PlexUnauthorizedException, is PlexClient.NotPlexException -> false
            is IOException -> true
            else -> false
        }
    }

    private val GATEWAY = setOf(408, 502, 503, 504)

    /**
     * The server as plex.tv lists it now, when it is the same server (same machine id) on a different address; null otherwise. The plain
     * home address and the secure name of the same machine and port are different addresses here: a router that starts blocking the name
     * leaves the saved name dead and the plain address at the same place the one that answers (and the other way round, once it stops).
     */
    fun movedTo(saved: PlexServer, discovered: List<PlexServer>): PlexServer? =
        discovered.firstOrNull {
            it.machineIdentifier == saved.machineIdentifier && (!sameAddress(it.url, saved.url) || it.plain != saved.plain)
        }?.copy(owned = saved.owned)

    /**
     * Whether two written addresses reach the same place: the host and port, with a plex.direct name (`192-168-1-5.<hash>.plex.direct`)
     * read as the IP it spells. The scheme and the case do not matter. The same server found as plex.direct once and as its raw IP
     * another time has not moved.
     */
    fun sameAddress(a: String, b: String): Boolean {
        val x = hostAndPort(a) ?: return a.trim().trimEnd('/').equals(b.trim().trimEnd('/'), ignoreCase = true)
        val y = hostAndPort(b) ?: return false
        return x == y
    }

    private val PLEX_DIRECT = Regex("^(\\d{1,3})-(\\d{1,3})-(\\d{1,3})-(\\d{1,3})\\.[^.]+\\.plex\\.direct$", RegexOption.IGNORE_CASE)

    private fun hostAndPort(url: String): Pair<String, Int>? {
        val uri = runCatching { java.net.URI(url.trim()) }.getOrNull() ?: return null
        val host = uri.host?.lowercase() ?: return null
        val direct = PLEX_DIRECT.matchEntire(host)
        val name = if (direct != null) direct.groupValues.drop(1).joinToString(".") else host
        // No port written is the scheme's own; Plex's own port is what an address without one means in practice.
        val port = if (uri.port != -1) uri.port else 32400
        return name to port
    }

    /** `servers` with the moved server's entry replaced in place, so the order and the selection stay. */
    fun replaced(servers: List<PlexServer>, moved: PlexServer): List<PlexServer> =
        servers.map { if (it.machineIdentifier == moved.machineIdentifier) moved else it }

    /**
     * Runs [read] on the server; if it fails with [looksUnreachable], asks [find] for the server's address now and, when that is another
     * address, runs [read] once more on it, whose failure is then the failure. Any other failure, or an address that has not moved, is
     * the original error. `onMoved(from, to)` is told when the address changed, whether or not the second read worked. Nothing is
     * saved here: the caller saves the new address together with the library it read (a read cut short leaves the saved guide
     * where it is found; the saved guide is told by the server's id, so it is the same server at either address).
     */
    suspend fun <T> readWithRecovery(
        server: PlexServer,
        find: suspend (PlexServer) -> PlexServer?,
        onMoved: (from: PlexServer, to: PlexServer) -> Unit = { _, _ -> },
        unreachable: (Throwable) -> Boolean = ::looksUnreachable,
        read: suspend (PlexServer) -> T,
    ): T {
        try {
            return read(server)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (!unreachable(e)) throw e
            val moved = find(server) ?: throw e
            onMoved(server, moved)
            return read(moved)
        }
    }
}
