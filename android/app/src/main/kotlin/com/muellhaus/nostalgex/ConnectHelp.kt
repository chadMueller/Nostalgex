package com.muellhaus.nostalgex

/**
 * The "can't reach your server" screen (ConnectHelp.swift): what happened, a few steps to check,
 * and TRY AGAIN. It replaces a single error line. The screen is the same for every backend:
 * title, one line about what happened, numbered steps, one line on what to press, TRY AGAIN,
 * BACK. Only the steps differ where the fix does: Plex is Remote Access and the network,
 * Jellyfin and Emby are the address, the port and http or https. Kept out of Compose so the
 * copy can be tested.
 */
data class ConnectHelp(
    val problem: Problem,
    val title: String,
    val lead: String,
    /** Shown small under the lead: the address that was tried (Jellyfin and Emby only). */
    val address: String?,
    val steps: List<String>,
    val footer: String,
) {
    sealed interface Problem {
        /** Signed in to Plex; servers the viewer owns are on the account, none answered. */
        data class PlexServerUnreachable(val found: Int) : Problem
        /** Signed in to Plex; only servers shared by someone else, none answered. */
        data class PlexSharedUnreachable(val found: Int) : Problem
        /** Signed in to Plex; the account has no server at all. */
        data object PlexNoServer : Problem
        /** Signed in to Plex, but the server list from plex.tv didn't come back. */
        data object PlexTVUnreachable : Problem
        /** A Jellyfin or Emby address that didn't answer: the backend's name, the specific reason and what was tried. */
        data class ServerUnreachable(val backend: String, val reason: String, val address: String) : Problem
    }

    companion object {
        fun of(problem: Problem): ConnectHelp = when (problem) {
            is Problem.PlexServerUnreachable ->
                ConnectHelp(problem, Copy.PLEX_TITLE, Copy.plexLead(problem.found), null, Copy.PLEX_STEPS, Copy.PLEX_FOOTER)
            is Problem.PlexSharedUnreachable ->
                ConnectHelp(problem, Copy.SHARED_TITLE, Copy.sharedLead(problem.found), null, Copy.SHARED_STEPS, Copy.PLEX_FOOTER)
            Problem.PlexNoServer ->
                ConnectHelp(problem, Copy.NO_SERVER_TITLE, Copy.NO_SERVER_LEAD, null, Copy.NO_SERVER_STEPS, Copy.PLEX_FOOTER)
            Problem.PlexTVUnreachable ->
                ConnectHelp(problem, Copy.PLEX_TV_TITLE, Copy.PLEX_TV_LEAD, null, Copy.PLEX_TV_STEPS, Copy.PLEX_FOOTER)
            is Problem.ServerUnreachable ->
                ConnectHelp(problem, Copy.serverTitle(problem.backend), problem.reason, problem.address, Copy.serverSteps(problem.backend), Copy.SERVER_FOOTER)
        }

        /** Which Plex problem an empty discovery is. Only for a discovery that reached nothing. */
        fun plexProblem(totalServers: Int, ownedServers: Int): Problem = when {
            totalServers == 0 -> Problem.PlexNoServer
            ownedServers == 0 -> Problem.PlexSharedUnreachable(totalServers)
            else -> Problem.PlexServerUnreachable(totalServers)
        }
    }

    /** Every string the screen can show, for the copy tests. */
    object Copy {
        const val TRY_AGAIN = "TRY AGAIN"

        // Plex, servers the viewer owns.
        const val PLEX_TITLE = "CAN'T REACH YOUR PLEX SERVER"
        fun plexLead(found: Int) =
            if (found == 1) "Plex found your server, but it didn't answer." else "Plex found $found servers, but none answered."
        val PLEX_STEPS = listOf(
            "Check that Plex Media Server is running.",
            "Put this TV on the same network as the server.",
            "Not at home? Turn on Remote Access in Plex settings.",
        )
        const val PLEX_FOOTER = "Then press TRY AGAIN."

        // Plex, shared servers only: the fix is the owner's.
        const val SHARED_TITLE = "CAN'T REACH THE SHARED PLEX SERVER"
        fun sharedLead(found: Int) =
            if (found == 1) "The server shared with you didn't answer." else "None of the $found servers shared with you answered."
        val SHARED_STEPS = listOf(
            "Ask the owner to check the server is running with Remote Access on.",
            "Check that this TV is online.",
        )

        // Plex, nothing on the account.
        const val NO_SERVER_TITLE = "NO PLEX SERVER ON THIS ACCOUNT"
        const val NO_SERVER_LEAD = "Nostalgex needs Plex Media Server running on a computer or NAS."
        val NO_SERVER_STEPS = listOf(
            "Wrong account? Press BACK and sign in with the one your server uses.",
            "New server? Check it's running and signed in to this account.",
        )

        // Plex, the server list didn't come back.
        const val PLEX_TV_TITLE = "CAN'T REACH PLEX.TV"
        const val PLEX_TV_LEAD = "Your server list didn't load."
        val PLEX_TV_STEPS = listOf(
            "Check that this TV is online.",
            "Wait a minute. plex.tv may be busy.",
        )

        // Jellyfin and Emby: the address.
        fun serverTitle(backend: String) = "CAN'T REACH YOUR ${backend.uppercase()} SERVER"
        fun serverSteps(backend: String) = listOf(
            "Check that $backend is running.",
            "Check the address and port. The usual port is 8096.",
            "Use http:// unless you set up HTTPS.",
            "Put this TV on the same network as the server.",
        )
        const val SERVER_FOOTER = "Then press TRY AGAIN, or BACK to fix the address."

        val all: List<String>
            get() = buildList {
                add(TRY_AGAIN)
                add(PLEX_TITLE); add(plexLead(1)); add(plexLead(2)); add(PLEX_FOOTER)
                add(SHARED_TITLE); add(sharedLead(1)); add(sharedLead(3))
                add(NO_SERVER_TITLE); add(NO_SERVER_LEAD); add(PLEX_TV_TITLE); add(PLEX_TV_LEAD); add(SERVER_FOOTER)
                addAll(PLEX_STEPS); addAll(SHARED_STEPS); addAll(NO_SERVER_STEPS); addAll(PLEX_TV_STEPS)
                for (backend in listOf("Jellyfin", "Emby")) {
                    add(serverTitle(backend))
                    addAll(serverSteps(backend))
                }
            }
    }
}
