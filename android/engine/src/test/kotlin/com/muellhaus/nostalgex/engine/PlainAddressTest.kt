package com.muellhaus.nostalgex.engine

import com.muellhaus.nostalgex.engine.PlainAddress.Link
import com.muellhaus.nostalgex.engine.PlainAddress.Listed
import com.muellhaus.nostalgex.engine.ServerResolve.Conn
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The plain home address (#399): which addresses may be tried at all, and where they sit among the others. */
class PlainAddressTest {
    private val home = listOf(Link("192.168.1.50", 24))

    // ── Which addresses ─────────────────────────────────────────────────────────

    @Test fun onlyTheThreePrivateRangesAreHomeAddresses() {
        for (ok in listOf("10.0.0.5", "10.255.255.255", "172.16.0.1", "172.31.255.254", "192.168.0.1", "192.168.255.1")) assertTrue(ok, PlainAddress.isPrivate(ok))
        for (no in listOf(
            "8.8.8.8", "203.0.113.9", "172.15.0.1", "172.32.0.1", "192.167.1.1", "100.64.0.1", "169.254.1.1", "127.0.0.1", "0.0.0.0",
            "192.168.1", "192.168.1.1.1", "192.168.01.1", "192.168.1.256", "plex.local", "my-server", "fe80::1", "", "192.168.1.x",
        )) assertFalse(no, PlainAddress.isPrivate(no))
        assertFalse(PlainAddress.isPrivate(null))
    }

    @Test fun anAddressIsOnLinkOnlyInsideTheSubnetOfOneOfTheTvsOwnAddresses() {
        assertTrue(PlainAddress.onLink("192.168.1.5", home))
        assertTrue(PlainAddress.onLink("192.168.1.254", home))
        assertFalse("the next /24 is another network", PlainAddress.onLink("192.168.2.5", home))
        assertFalse("another private range", PlainAddress.onLink("10.0.0.5", home))
        assertTrue("a /16 covers the whole range", PlainAddress.onLink("192.168.200.5", listOf(Link("192.168.1.50", 16))))
        assertTrue("any one of several addresses", PlainAddress.onLink("10.0.0.5", home + Link("10.0.0.20", 8)))
        assertFalse("no network, no link", PlainAddress.onLink("192.168.1.5", emptyList()))
        assertFalse("a prefix that says nothing is no link", PlainAddress.onLink("192.168.1.5", listOf(Link("192.168.1.50", 0))))
        assertTrue("/32 is itself", PlainAddress.onLink("192.168.1.50", listOf(Link("192.168.1.50", 32))))
        assertFalse(PlainAddress.onLink("not an address", home))
    }

    @Test fun onlyTheNetworkTheRequestGoesOutOnIsUsed() {
        val ethernet = PlainAddress.Net(vpn = false, links = listOf(Link("192.168.1.50", 24)))
        val wifi = PlainAddress.Net(vpn = false, links = listOf(Link("10.0.0.20", 24)))
        assertEquals(ethernet.links, PlainAddress.linksToUse(ethernet, listOf(ethernet, wifi)))
        assertEquals("the other network's range is not where the request goes", wifi.links, PlainAddress.linksToUse(wifi, listOf(ethernet, wifi)))
        assertFalse(PlainAddress.onLink("10.0.0.5", PlainAddress.linksToUse(ethernet, listOf(ethernet, wifi))))
    }

    @Test fun aVpnOnAnyNetworkOrNoWayToTellMeansNoPlainAddress() {
        val lan = PlainAddress.Net(vpn = false, links = listOf(Link("192.168.1.50", 24)))
        val vpn = PlainAddress.Net(vpn = true, links = listOf(Link("10.8.0.2", 24)))
        assertTrue("the VPN is the default network", PlainAddress.linksToUse(vpn, listOf(lan, vpn)).isEmpty())
        assertTrue("the VPN is up beside the default network", PlainAddress.linksToUse(lan, listOf(lan, vpn)).isEmpty())
        assertTrue("no default network", PlainAddress.linksToUse(null, listOf(lan)).isEmpty())
        assertTrue("nothing at all", PlainAddress.linksToUse(null, emptyList()).isEmpty())
        assertTrue("and so no candidate", PlainAddress.candidates(listOf(Listed("192.168.1.5", 32400, true, false)), false, PlainAddress.linksToUse(lan, listOf(lan, vpn))).isEmpty())
    }

    @Test fun aLocalPrivateConnectionOnTheTvsNetworkIsACandidate() {
        assertEquals("http://192.168.1.5:32400", PlainAddress.candidate(Listed("192.168.1.5", 32400, local = true, relay = false), home))
    }

    @Test fun anythingElseIsNot() {
        fun c(a: String?, p: Int? = 32400, local: Boolean = true, relay: Boolean = false) = PlainAddress.candidate(Listed(a, p, local, relay), home)
        assertNull("the relay, even on the LAN", c("192.168.1.5", relay = true))
        assertNull("a remote connection", c("192.168.1.5", local = false))
        assertNull("a public address over http, never", c("203.0.113.9"))
        assertNull("a private address on another network", c("192.168.2.5"))
        assertNull("no port", c("192.168.1.5", p = null))
        assertNull("port 0", c("192.168.1.5", p = 0))
        assertNull("port too big", c("192.168.1.5", p = 70000))
        assertNull("no address", c(null))
        assertNull("a host name", c("plex.local"))
    }

    @Test fun aServerThatRequiresSecureConnectionsGetsNone() {
        val listed = listOf(Listed("192.168.1.5", 32400, local = true, relay = false))
        assertEquals(listOf("http://192.168.1.5:32400"), PlainAddress.candidates(listed, httpsRequired = false, links = home))
        assertTrue(PlainAddress.candidates(listed, httpsRequired = true, links = home).isEmpty())
    }

    @Test fun noNetworkMeansNoCandidatesAndDuplicatesAreDropped() {
        val a = Listed("192.168.1.5", 32400, local = true, relay = false)
        assertTrue(PlainAddress.candidates(listOf(a), httpsRequired = false, links = emptyList()).isEmpty())
        assertEquals(listOf("http://192.168.1.5:32400"), PlainAddress.candidates(listOf(a, a.copy(), Listed("203.0.113.9", 32400, false, false)), false, home))
        assertEquals(listOf("http://192.168.1.5:32400", "http://192.168.1.6:32400"),
            PlainAddress.candidates(listOf(a, a.copy(address = "192.168.1.6")), false, home))
    }

    @Test fun aPlainUrlIsHttpAndAPrivateQuad() {
        assertTrue(PlainAddress.isPlainUrl("http://192.168.1.5:32400"))
        assertTrue(PlainAddress.isPlainUrl("HTTP://10.0.0.5:32400/library"))
        assertFalse(PlainAddress.isPlainUrl("https://192.168.1.5:32400"))
        assertFalse(PlainAddress.isPlainUrl("http://203.0.113.9:32400"))
        assertFalse(PlainAddress.isPlainUrl("https://192-168-1-5.abc.plex.direct:32400"))
        assertFalse(PlainAddress.isPlainUrl("http://plex.local:32400"))
        assertFalse(PlainAddress.isPlainUrl(null))
    }

    // ── Where it sits among the other addresses (the resolver, unchanged) ─────────

    private val localName = Conn("https://192-168-1-5.abc.plex.direct:32400", local = true, relay = false)
    private val publicName = Conn("https://203-0-113-9.abc.plex.direct:32400", local = false, relay = false)
    private val plain = Conn("http://192.168.1.5:32400", local = false, relay = false)
    private val relay = Conn("https://198-51-100-7.abc.plex.direct:8443", local = false, relay = true)

    private fun settle(vararg answers: Pair<Conn, Boolean?>): ServerResolve.Outcome {
        val r = ServerResolve.Resolver(listOf(localName, publicName, plain, relay))
        var out: ServerResolve.Outcome? = null
        for ((conn, ok) in answers) {
            val cand = r.candidates.first { it.conn == conn }
            if (ok != null) out = r.report(cand, ok, 100) ?: out
        }
        return out ?: r.expired(10_000)!!
    }

    @Test fun thePlainAddressSitsAfterEverySecureKindAndBeforeTheRelay() {
        assertEquals(listOf(localName, publicName, plain, relay), ServerResolve.candidates(listOf(relay, plain, publicName, localName)).map { it.conn })
        assertEquals(listOf(0, 1, 2, 3), ServerResolve.candidates(listOf(localName, publicName, plain, relay)).map { it.tier })
    }

    @Test fun whenTheNamesAreBlockedThePlainAddressBeatsTheRelay() {
        val out = settle(localName to false, publicName to false, relay to true, plain to true)
        assertEquals(plain, out.conn)
    }

    @Test fun theRelayAnsweringFirstDoesNotBeatAPlainAddressStillWaiting() {
        val r = ServerResolve.Resolver(listOf(localName, publicName, plain, relay))
        fun c(x: Conn) = r.candidates.first { it.conn == x }
        assertNull(r.report(c(localName), false, 10))
        assertNull(r.report(c(publicName), false, 20))
        assertNull("the relay is in, the plain address is not yet", r.report(c(relay), true, 30))
        assertEquals(plain, r.report(c(plain), true, 60)!!.conn)
    }

    @Test fun aSecureAddressThatAnswersAlwaysWins() {
        assertEquals(localName, settle(plain to true, relay to true, localName to true).conn)
        assertEquals(publicName, settle(localName to false, plain to true, relay to true, publicName to true).conn)
    }

    @Test fun whenThePlainAddressDoesNotAnswerTheRelayIsTaken() {
        assertEquals(relay, settle(localName to false, publicName to false, plain to false, relay to true).conn)
    }

    @Test fun noAnswerAnywhereIsNull() {
        val out = settle(localName to false, publicName to false, plain to false, relay to false)
        assertNull(out.conn)
    }
}
