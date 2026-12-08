package com.muellhaus.nostalgex

import com.muellhaus.nostalgex.ConnectHelp.Problem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The "can't reach your server" screen (the Apple TV's ConnectHelpTests). A Plex sign-in that found no
 * server it could reach was the top connect failure; one error line became a few steps and TRY AGAIN.
 * Same shape for every backend, steps that differ only where the fix does.
 */
class ConnectHelpTest {
    private val everyCase = listOf(
        Problem.PlexServerUnreachable(1),
        Problem.PlexServerUnreachable(3),
        Problem.PlexSharedUnreachable(1),
        Problem.PlexSharedUnreachable(2),
        Problem.PlexNoServer,
        Problem.PlexTVUnreachable,
        Problem.ServerUnreachable("Jellyfin", "Nothing answered.", "192.168.1.10:8096"),
        Problem.ServerUnreachable("Emby", "Nothing answered.", "http://192.0.2.10:8096"),
    ).map(ConnectHelp::of)

    /** An empty discovery is one of three problems, each with a different fix. */
    @Test fun emptyPlexDiscoveryNamesTheRightProblem() {
        assertEquals(Problem.PlexNoServer, ConnectHelp.plexProblem(0, 0))
        assertEquals(Problem.PlexSharedUnreachable(2), ConnectHelp.plexProblem(2, 0))
        assertEquals(Problem.PlexServerUnreachable(1), ConnectHelp.plexProblem(1, 1))
        assertEquals(Problem.PlexServerUnreachable(3), ConnectHelp.plexProblem(3, 1))
    }

    /** Same screen for every backend: a capitalised title, a lead, two to four steps, and a footer that names the button. */
    @Test fun everyCaseHasTheSameShape() {
        for (help in everyCase) {
            assertEquals(help.title, help.title.uppercase())
            assertTrue(help.title, help.lead.isNotEmpty())
            assertTrue("${help.title}: ${help.steps.size} steps", help.steps.size in 2..4)
            assertTrue(help.footer, help.footer.contains(ConnectHelp.Copy.TRY_AGAIN))
        }
    }

    /** Plex's fix is Remote Access and the network; never Jellyfin's port. */
    @Test fun plexStepsSayWhereRemoteAccessIs() {
        val steps = ConnectHelp.of(Problem.PlexServerUnreachable(1)).steps.joinToString(" ")
        assertTrue(steps.contains("Remote Access"))
        assertTrue(steps.contains("same network"))
        assertFalse(steps.contains("8096"))
        // Only the owner can turn on Remote Access, so a shared server's steps ask them.
        assertTrue(ConnectHelp.of(Problem.PlexSharedUnreachable(1)).steps.joinToString("").contains("Ask"))
        // TRY AGAIN keeps the sign-in.
        assertTrue(ConnectHelp.Copy.PLEX_FOOTER.contains("TRY AGAIN"))
    }

    /** The lead counts the servers it found. */
    @Test fun leadsCountTheServers() {
        assertEquals("Plex found your server, but it didn't answer.", ConnectHelp.of(Problem.PlexServerUnreachable(1)).lead)
        assertEquals("Plex found 3 servers, but none answered.", ConnectHelp.of(Problem.PlexServerUnreachable(3)).lead)
        assertEquals("The server shared with you didn't answer.", ConnectHelp.of(Problem.PlexSharedUnreachable(1)).lead)
        assertEquals("None of the 2 servers shared with you answered.", ConnectHelp.of(Problem.PlexSharedUnreachable(2)).lead)
    }

    /** Jellyfin and Emby: the address, the port, http or https. They name their own server, never Plex, and keep the reason and the address tried. */
    @Test fun jellyfinAndEmbySayTheAddress() {
        for (backend in listOf("Jellyfin", "Emby")) {
            val help = ConnectHelp.of(Problem.ServerUnreachable(backend, "Timed out.", "10.0.0.5:8096"))
            val text = (listOf(help.title, help.lead, help.footer) + help.steps).joinToString(" ")
            assertTrue(help.title.contains(backend.uppercase()))
            assertTrue(text.contains("8096"))
            assertTrue(text.contains("http://"))
            assertTrue(text.contains("same network"))
            assertFalse(text, text.contains("Plex"))
            assertEquals("Timed out.", help.lead)
            assertEquals("10.0.0.5:8096", help.address)
        }
        assertNull(ConnectHelp.of(Problem.PlexServerUnreachable(1)).address)
    }

    /** The Apple TV's words, for this TV. */
    @Test fun saysThisTvNotThisAppleTv() {
        for (line in ConnectHelp.Copy.all) assertFalse(line, line.contains("Apple TV"))
        assertTrue(ConnectHelp.Copy.PLEX_STEPS.contains("Put this TV on the same network as the server."))
    }

    /** Plain words: no em dash, no touch words, no future promises. */
    @Test fun copyIsPlain() {
        for (line in ConnectHelp.Copy.all) {
            assertFalse("em dash in: $line", line.contains('—'))
            val words = line.lowercase().split(Regex("[^\\p{L}']+")).filter { it.isNotEmpty() }
            assertFalse(line, "tap" in words)
            assertFalse(line, "url" in words)
            for (promise in listOf("soon", "forever", "always", "guarantee")) assertFalse("$promise in: $line", promise in words)
        }
    }

    /** TRY AGAIN on a Jellyfin or Emby help screen, and the address answers as something else: back to the address screen, not find. */
    @Test fun notAServerAfterTryAgainShowsTheAddressScreen() {
        val help = ConnectStep.Help(ConnectHelp.of(Problem.ServerUnreachable("Jellyfin", "Nothing answered.", "10.0.0.5:8096")), "jellyfin", "10.0.0.5:8096")
        assertEquals(ConnectStep.TypeAddress("jellyfin"), ConnectStep.afterNotAServer(help, "jellyfin"))
        // From the address screen itself, and from find's own pick, as before.
        assertEquals(ConnectStep.TypeAddress("emby"), ConnectStep.afterNotAServer(ConnectStep.TypeAddress("emby"), "emby"))
        assertEquals(ConnectStep.Find("emby"), ConnectStep.afterNotAServer(ConnectStep.Find("emby"), "emby"))
    }
}
