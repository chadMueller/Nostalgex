package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

/**
 * #399: what the resolver does when the local `plex.direct` name does not resolve and the public address is dead, given a candidate list
 * that has a raw LAN address in it. Not one of the shared vectors: the resolver's rules are the web's, this only pins that case.
 *
 * What it proves: the resolver takes the raw LAN address over the relay when the names fail. What it does NOT prove: that plex.tv ever
 * gives the app such a candidate. The app asks plex.tv for `includeHttps=1`, and read on a real account that answer lists only
 * `plex.direct` names (local, public and relay), no raw http address; the raw ones appear only with `includeHttps=0`, which the app does
 * not ask. So for a network that blocks the name, today's reachable fallback is the relay. This test passes on the code before #399 as
 * well: the resolver was not changed.
 */
class ServerResolveBlockedNameTest {
    private val plexDirect = ServerResolve.Conn("https://192-168-1-5.abcdef0123456789.plex.direct:32400", local = true, relay = false)
    private val lanIp = ServerResolve.Conn("http://192.168.1.5:32400", local = true, relay = false)
    private val publicDirect = ServerResolve.Conn("https://203-0-113-9.abcdef0123456789.plex.direct:32400", local = false, relay = false)
    private val relay = ServerResolve.Conn("https://relay.example.plex.services:8443", local = false, relay = true)

    private fun candidate(r: ServerResolve.Resolver, c: ServerResolve.Conn) = r.candidates.first { it.conn == c }

    @Test fun theRawLanAddressAnswersWhenTheLocalNameDoesNotResolveAndThePublicAddressIsDead() {
        val r = ServerResolve.Resolver(listOf(plexDirect, lanIp, publicDirect, relay))
        // The name fails at once (no such host), the public address times out, the raw LAN address answers.
        assertEquals(null, r.report(candidate(r, plexDirect), false, 20))
        val out = r.report(candidate(r, lanIp), true, 40)
        assertNotNull(out)
        assertEquals("http://192.168.1.5:32400", out!!.conn?.uri)
        assertEquals("local", out.kind)
    }

    @Test fun withNoLanAddressAnsweringThePublicOneIsUsedAndARelayIsTheLastResort() {
        val r = ServerResolve.Resolver(listOf(plexDirect, lanIp, publicDirect, relay))
        r.report(candidate(r, plexDirect), false, 20)
        r.report(candidate(r, lanIp), false, 30)
        r.report(candidate(r, publicDirect), false, 200)
        val out = r.report(candidate(r, relay), true, 400)
        assertEquals(relay.uri, out!!.conn?.uri)
        assertEquals("relay", out.kind)
    }
}
