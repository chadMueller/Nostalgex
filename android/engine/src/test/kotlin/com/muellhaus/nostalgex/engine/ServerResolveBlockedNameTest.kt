package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

/**
 * #399: a router whose DNS blocks the local `plex.direct` name. plex.tv lists the server on its raw LAN address as well (a local connection
 * with the plain IP), so the lookup that mends a dead saved address finds it even where the name does not resolve. Not one of the shared
 * vectors: the resolver's rules are the web's, this only pins that case.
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
