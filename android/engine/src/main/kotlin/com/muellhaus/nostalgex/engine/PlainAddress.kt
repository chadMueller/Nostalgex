package com.muellhaus.nostalgex.engine

/**
 * The plain home address of a Plex server (#399): `http://192.168.1.5:32400`, the last try before plex.tv's relay when a router blocks
 * Plex's own `plex.direct` names (DNS rebinding protection drops every name that points at a private address, so the local names never
 * resolve while the relay's does).
 *
 * Android only: the Apple TV, the web tuner and Roku keep their own rules (Roku tries such an address next to the names and prefers it,
 * with no check that the TV is on that network). This is the narrowest form of it, and every rule here is one reason it cannot send the
 * Plex token somewhere it should not go:
 * - only a connection plex.tv lists as local and not relay, with a private IPv4 literal (10/8, 172.16/12, 192.168/16: not CGNAT 100.64/10,
 *   not link-local, not a host name, never a public address over http);
 * - only when the server does not require secure connections;
 * - only when the address is on a network the TV is on right now ([onLink]: inside the subnet of one of the TV's own addresses). A
 *   machine id is not a secret, so a stranger's server on another network with the same private range must not be reachable this way;
 * - it is tried after every secure address and before the relay, and a secure address that answers always wins ([ServerResolve] orders it
 *   as a "remote plain" address, which is where it sits between the two);
 * - nothing carries the token until the address has answered `/identity`, with no token, as this server ([ServerResolve.identityIsThisServer]).
 *
 * `publicAddressMatches` (plex.tv's own "this device and the server share a public address") was meant to be the same-network test and is
 * not used: read on a real account it was false for a server the same computer reached on its private address and whose machine id matched
 * (the two reach plex.tv by different routes), so it would have turned the fallback off in a home where it is needed.
 */
object PlainAddress {
    /** One of the TV's own IPv4 addresses on the network it is using, with its prefix length. */
    data class Link(val address: String, val prefixLength: Int)

    /** A network the TV is connected to: whether it is a VPN, and its own IPv4 addresses. */
    data class Net(val vpn: Boolean, val links: List<Link>)

    /**
     * The addresses a plain home address may be checked against: those of the network the request will really go out on (the default
     * one; the others are not where it goes, whatever their range), and none at all when that cannot be told (no default network, no
     * answer from the system) or a VPN is up on any network (a request may be sent through it, and its range says nothing about the room).
     */
    fun linksToUse(active: Net?, all: List<Net>): List<Link> {
        if (active == null) return emptyList()
        if (active.vpn || all.any { it.vpn }) return emptyList()
        return active.links
    }

    /** One connection as plex.tv lists it. */
    data class Listed(val address: String?, val port: Int?, val local: Boolean, val relay: Boolean)

    /** A dotted-quad IPv4 literal as four numbers, or null. A host name, an IPv6 address or a quad with a leading zero is not one. */
    fun ipv4(host: String?): IntArray? {
        val parts = (host ?: return null).trim().split('.')
        if (parts.size != 4) return null
        val out = IntArray(4)
        for ((i, p) in parts.withIndex()) {
            if (p.isEmpty() || p.length > 3 || !p.all { it in '0'..'9' }) return null
            if (p.length > 1 && p[0] == '0') return null
            val n = p.toInt()
            if (n > 255) return null
            out[i] = n
        }
        return out
    }

    /** 10/8, 172.16/12 and 192.168/16: a home or office network, and nothing else (no CGNAT, link-local, loopback or public address). */
    fun isPrivate(host: String?): Boolean {
        val q = ipv4(host) ?: return false
        return q[0] == 10 || (q[0] == 172 && q[1] in 16..31) || (q[0] == 192 && q[1] == 168)
    }

    private fun asInt(q: IntArray) = (q[0] shl 24) or (q[1] shl 16) or (q[2] shl 8) or q[3]

    /** Whether [address] is inside the subnet of one of [links]: a machine the TV can reach without a router in between. */
    fun onLink(address: String?, links: List<Link>): Boolean {
        val a = ipv4(address) ?: return false
        return links.any { l ->
            val mine = ipv4(l.address) ?: return@any false
            val bits = l.prefixLength
            if (bits !in 8..32) return@any false
            val mask = if (bits == 32) -1 else (-1 shl (32 - bits))
            (asInt(a) and mask) == (asInt(mine) and mask)
        }
    }

    /** `http://address:port` when the plain address may be tried for this connection, else null. */
    fun candidate(c: Listed, links: List<Link>): String? {
        if (!c.local || c.relay) return null
        val port = c.port ?: return null
        if (port !in 1..65535) return null
        val host = c.address?.trim() ?: return null
        if (!isPrivate(host) || !onLink(host, links)) return null
        return "http://$host:$port"
    }

    /**
     * The plain addresses to try for a server, in plex.tv's order, none when it requires secure connections or there is no network to
     * be on. Duplicates are dropped.
     */
    fun candidates(listed: List<Listed>, httpsRequired: Boolean, links: List<Link>): List<String> {
        if (httpsRequired || links.isEmpty()) return emptyList()
        return listed.mapNotNull { candidate(it, links) }.distinct()
    }

    /** Whether [url] is a plain home address as this builds it: http, and a private IPv4 literal. */
    fun isPlainUrl(url: String?): Boolean {
        val u = url?.trim() ?: return false
        if (!u.startsWith("http://", ignoreCase = true)) return false
        val host = u.substring(7).substringBefore('/').substringBefore('?').substringBefore(':')
        return isPrivate(host)
    }
}
