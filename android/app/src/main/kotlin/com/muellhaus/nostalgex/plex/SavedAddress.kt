package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.PlaybackFailure
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope

/**
 * The address a Plex server was saved with at sign-in, checked again (#399). The address that answered first is kept for good: a TV
 * whose router blocks the local `plex.direct` name signs in on the server's public address, and when that address later stops answering
 * every relaunch went on using it until the picture timed out. [AddressRecovery] already asks plex.tv again when a library read fails;
 * this is the same question asked early (at launch, beside the saved guide) and when a programme fails to play, so the saved address
 * is mended without the viewer opening Settings.
 *
 * The Apple TV does not do this: it asks plex.tv for a server's address at sign-in, in Settings and when the saved list is empty, and
 * otherwise tells the viewer to reconnect in Settings.
 */
object SavedAddress {
    sealed interface Outcome {
        /** The saved address answers. Nothing else was asked. */
        data object Alive : Outcome
        /** It did not answer, and plex.tv has the same server on an address that does. */
        data class Moved(val to: PlexServer) : Outcome
        /** It did not answer and no other address does (or plex.tv cannot be asked). */
        data class Dead(val error: Throwable) : Outcome
        /** The server answered with an error of its own (not signed in, a 500): another address would not change it. */
        data class NotTheAddress(val error: Throwable) : Outcome
    }

    /** An address that answers as another Plex server is as dead for this one as one that does not answer. */
    internal fun unreachable(e: Throwable): Boolean = e is PlexClient.AnotherServerException || AddressRecovery.looksUnreachable(e)

    /**
     * Whether `server` answers where it is saved ([probe] throws when it does not) and, when it does not, where else it is ([find] is
     * the plex.tv lookup: null when the server has not moved or cannot be found). A cancelled check is cancelled, not a verdict.
     */
    suspend fun check(server: PlexServer, probe: suspend (PlexServer) -> Unit, find: suspend (PlexServer) -> PlexServer?): Outcome {
        try {
            probe(server)
            return Outcome.Alive
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (!unreachable(e)) return Outcome.NotTheAddress(e)
            val moved = find(server) ?: return Outcome.Dead(e)
            return Outcome.Moved(moved)
        }
    }

    /** The servers as they are after every moved one is on its new address, in the same order; [moves] says which moved. */
    class Mended(val servers: List<PlexServer>, val moves: List<Pair<PlexServer, PlexServer>>) {
        val changed: Boolean get() = moves.isNotEmpty()
    }

    /** Checks every server at once (a slow one does not hold up the others) and puts the moved ones on their new address. */
    suspend fun mend(servers: List<PlexServer>, check: suspend (PlexServer) -> Outcome): Mended {
        val outcomes = coroutineScope { servers.map { s -> async { s to check(s) } }.awaitAll() }
        var now = servers
        val moves = ArrayList<Pair<PlexServer, PlexServer>>()
        for ((from, outcome) in outcomes) if (outcome is Outcome.Moved) {
            now = AddressRecovery.replaced(now, outcome.to)
            moves += from to outcome.to
        }
        return Mended(now, moves)
    }

    /**
     * Lets a server be looked up again once in [cooldownMs], however many programmes fail on it: a play that fails after the address was mended
     * goes no round again. A server whose address was mended starts fresh ([moved]).
     */
    class Limiter(private val cooldownMs: Long = COOLDOWN_MS, private val now: () -> Long = System::currentTimeMillis) {
        private val last = HashMap<String, Long>()

        /** True, and the attempt is noted, when `serverKey` has not been looked up in the last [cooldownMs]. */
        @Synchronized fun allow(serverKey: String): Boolean {
            val t = now()
            val before = last[serverKey]
            if (before != null && t - before in 0 until cooldownMs) return false
            last[serverKey] = t
            return true
        }

        /** The server is on a new address now: a failure on that one may look it up again. */
        @Synchronized fun moved(serverKey: String) { last.remove(serverKey) }

        @Synchronized fun reset() = last.clear()
    }

    const val COOLDOWN_MS = 10L * 60 * 1000

    /** The failures on which a Plex server's address is looked up again: the server could not be reached, was too slow, or the cause is not known. */
    fun worthALook(failure: PlaybackFailure): Boolean = when (failure) {
        is PlaybackFailure.ServerUnreachable,
        is PlaybackFailure.ServerTooSlow,
        is PlaybackFailure.Unknown -> true
        else -> false
    }
}
