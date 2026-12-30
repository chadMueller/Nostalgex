package com.muellhaus.nostalgex.plex

/**
 * What is written to disk for a list of servers (#399). The plain home address (http, a private IPv4) is never written: it is only ever
 * held in memory, after it was found again with every rule ([com.muellhaus.nostalgex.engine.PlainAddress]) on the network the TV is on
 * now, and it is dropped when the network changes. A server that is on its plain address is saved at the address it had before, or when
 * it had none (a sign-in that found only the plain one) at the secure or relay address plex.tv lists for it, or with no address at all,
 * which makes the next launch look it up at plex.tv.
 */
internal object SavedServers {
    /** `servers` as they are saved; [before] is what was saved until now. */
    fun storable(servers: List<PlexServer>, before: List<PlexServer>): List<PlexServer> = servers.map { s ->
        if (!s.plain) return@map s
        val earlier = before.firstOrNull { it.machineIdentifier == s.machineIdentifier && !it.plain && it.url.isNotBlank() }
        val url = earlier?.url ?: s.fallbackUrl?.takeIf { it.isNotBlank() }
        val saved = s.copy(url = url ?: "", plain = false, fallbackUrl = null)
        saved.copy(relay = url == null || earlier?.relay ?: SavedAddress.isRelay(saved))
    }
}
