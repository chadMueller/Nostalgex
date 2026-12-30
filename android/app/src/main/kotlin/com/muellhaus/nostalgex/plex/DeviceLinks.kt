package com.muellhaus.nostalgex.plex

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import com.muellhaus.nostalgex.engine.PlainAddress
import java.net.Inet4Address

/**
 * The TV's own IPv4 addresses on the network its requests go out on, for [PlainAddress.onLink]: a private address is tried only if it is
 * inside one of them. Only the default network counts (an Ethernet cable and Wi-Fi at once: the one the system sends on), and nothing
 * counts while any VPN is up or when the system will not say ([PlainAddress.linksToUse]).
 */
internal fun deviceLinks(context: Context): List<PlainAddress.Link> = runCatching {
    val cm = context.getSystemService(ConnectivityManager::class.java) ?: return emptyList()
    fun net(n: Network): PlainAddress.Net? {
        val caps: NetworkCapabilities = cm.getNetworkCapabilities(n) ?: return null
        val props: LinkProperties = cm.getLinkProperties(n) ?: return null
        val links = props.linkAddresses.mapNotNull { a -> (a.address as? Inet4Address)?.hostAddress?.let { PlainAddress.Link(it, a.prefixLength) } }
        return PlainAddress.Net(caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN), links)
    }
    val active = cm.activeNetwork?.let(::net)
    // A network the system cannot describe is one that may be a VPN: it counts as one.
    val all = cm.allNetworks.map { n -> net(n) ?: PlainAddress.Net(vpn = true, links = emptyList()) }
    PlainAddress.linksToUse(active, all)
}.getOrDefault(emptyList())

/**
 * Which network the TV is on, as one string: the default network itself (a new one is a new handle even at the same address), its IPv4
 * addresses and whether any VPN is up. A change of it is a change of where the plain home address could be answered from (#399).
 */
internal fun networkSignature(context: Context): String = runCatching {
    val cm = context.getSystemService(ConnectivityManager::class.java) ?: return "none"
    val active = cm.activeNetwork?.toString() ?: "none"
    val vpn = cm.allNetworks.any { n -> cm.getNetworkCapabilities(n)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) != false }
    "$active|vpn=$vpn|" + deviceLinks(context).joinToString(",") { "${it.address}/${it.prefixLength}" }
}.getOrDefault("unknown")
