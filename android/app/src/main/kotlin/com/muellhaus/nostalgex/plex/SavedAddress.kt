package com.muellhaus.nostalgex.plex

import com.muellhaus.nostalgex.engine.PlainAddress
import com.muellhaus.nostalgex.engine.PlaybackFailure
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.withLock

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
     * Whether a saved address is plex.tv's relay, the last resort: saved so by this build ([PlexServer.relay]), or by an earlier one that
     * did not say, which a relay's port gives away (plex.tv's relay always answers on 8443 under a plex.direct name).
     */
    fun isRelay(server: PlexServer): Boolean {
        if (server.relay) return true
        val uri = runCatching { java.net.URI(server.url.trim()) }.getOrNull() ?: return false
        return uri.port == 8443 && uri.host?.endsWith(".plex.direct", ignoreCase = true) == true
    }

    /**
     * `server` at the address a read moved it to, with that address's token. Whether the new address is the relay is worked out from the
     * address, not carried over: a server moved off the relay must not stay marked as one (plex.tv would be asked at every launch).
     */
    fun movedTo(server: PlexServer, url: String, token: String): PlexServer {
        val plain = PlainAddress.isPlainUrl(url)
        // A server moved onto its plain address keeps, as the address to save, the one it was saved at (never the plain one).
        val saved = if (plain) (if (server.plain) server.fallbackUrl else server.url) else null
        val there = server.copy(url = url, token = token, relay = false, plain = plain, fallbackUrl = saved)
        return there.copy(relay = isRelay(there))
    }

    /**
     * How far down the list an address is: 0 a secure address, 1 the plain home address, 2 the relay. A server saved anywhere but at 0 is
     * not settled by answering: a better one is asked for at every launch and after a failed play, and the server moves back as soon as
     * one is found (the plain address and the relay are fallbacks, never a place to stay).
     */
    fun rank(server: PlexServer): Int = when {
        isRelay(server) -> 2
        server.plain -> 1
        else -> 0
    }

    /**
     * Whether `server` answers where it is saved ([probe] throws when it does not) and, when it does not, where else it is ([find] is
     * the plex.tv lookup: null when the server has not moved or cannot be found). A saved relay or plain home address is not settled by answering: a relay answers
     * because it always does, and a direct address that works now (the network was fixed, the router stopped blocking the name) is
     * better, so [find] is asked for one and the server moves when it has one that is not the relay. A cancelled check is cancelled,
     * not a verdict.
     */
    suspend fun check(server: PlexServer, probe: suspend (PlexServer) -> Unit, find: suspend (PlexServer) -> PlexServer?): Outcome {
        try {
            probe(server)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (!unreachable(e)) return Outcome.NotTheAddress(e)
            val moved = find(server) ?: return Outcome.Dead(e)
            return Outcome.Moved(moved)
        }
        if (rank(server) > 0) {
            val better = try { find(server) } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
            if (better != null && rank(better) < rank(server)) return Outcome.Moved(better)
        }
        return Outcome.Alive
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
     * goes no round again. It is spent only when a look-up really starts ([spend]); asking ([canLook]) costs nothing. A server whose address
     * was mended starts fresh ([moved]), and everything is forgotten on sign-out and when the library in use changes ([reset]).
     */
    class Limiter(private val cooldownMs: Long = COOLDOWN_MS, private val now: () -> Long = System::currentTimeMillis) {
        private val last = HashMap<String, Long>()

        /** Whether `serverKey` has not been looked up in the last [cooldownMs]. Nothing is noted. */
        @Synchronized fun canLook(serverKey: String): Boolean {
            val before = last[serverKey] ?: return true
            return now() - before !in 0 until cooldownMs
        }

        /** A look-up of `serverKey` starts now. */
        @Synchronized fun spend(serverKey: String) { last[serverKey] = now() }

        /** [canLook] then [spend], for a caller that starts the look-up on the spot. */
        @Synchronized fun allow(serverKey: String): Boolean {
            if (!canLook(serverKey)) return false
            spend(serverKey)
            return true
        }

        /** The server is on a new address now: a failure on that one may look it up again. */
        @Synchronized fun moved(serverKey: String) { last.remove(serverKey) }

        @Synchronized fun reset() = last.clear()
    }

    /**
     * A look-up's answer, kept for [ttlMs] so the launch check, the refresh's own recovery (AddressRecovery.readWithRecovery) and a
     * programme that fails a moment later do not ask plex.tv about the same dead server one after the other. A null answer (no other
     * address) is an answer too. One look-up at a time per server: a second caller waits for the first and takes its answer.
     */
    class Lookups(private val ttlMs: Long = LOOKUP_TTL_MS, private val now: () -> Long = System::currentTimeMillis) {
        private class Entry(val at: Long, val answer: PlexServer?)
        private val done = HashMap<String, Entry>()
        private val locks = HashMap<String, kotlinx.coroutines.sync.Mutex>()

        suspend fun find(server: PlexServer, key: String, ask: suspend (PlexServer) -> PlexServer?): PlexServer? {
            val lock = synchronized(this) { locks.getOrPut(key) { kotlinx.coroutines.sync.Mutex() } }
            return lock.withLock {
                val kept = synchronized(this) { done[key] }
                if (kept != null && now() - kept.at in 0 until ttlMs) return@withLock kept.answer
                val answer = ask(server)
                synchronized(this) { done[key] = Entry(now(), answer) }
                answer
            }
        }

        /** The server is on a new address now, or the library in use changed: what was learned is forgotten. */
        @Synchronized fun forget(key: String) { done.remove(key) }
        @Synchronized fun reset() = done.clear()
    }

    const val COOLDOWN_MS = 10L * 60 * 1000
    const val LOOKUP_TTL_MS = 60L * 1000

    /** The failures on which a Plex server's address is looked up again: the server could not be reached, was too slow, or the cause is not known. */
    fun worthALook(failure: PlaybackFailure): Boolean = when (failure) {
        is PlaybackFailure.ServerUnreachable,
        is PlaybackFailure.ServerTooSlow,
        is PlaybackFailure.Unknown -> true
        else -> false
    }

    /** What the launch check does to the app, one effect at a time, so the order and the guards are testable without a device. */
    interface LaunchEffects {
        suspend fun check(server: PlexServer): Outcome
        /** The moved servers are saved, the items restamped, the lineup rebuilt on them. */
        suspend fun adopt(mended: Mended)
        /** The refresh behind the guide, reading from these servers. */
        fun refresh(readFrom: List<PlexServer>)
        fun note(line: String, e: Throwable? = null) {}
    }

    /**
     * The launch check (#399): every saved address is asked beside the saved guide, a moved one is adopted, and then the refresh reads from
     * where the servers are now. [current] says whether the library it began on is still the one in use; a check that outlived it adopts
     * nothing and starts no refresh (sign-out, another server or backend, a new load).
     */
    class LaunchMend(private val current: () -> Boolean, private val fx: LaunchEffects) {
        suspend fun run(servers: List<PlexServer>) {
            var readFrom = servers
            try {
                val mended = mend(servers) { fx.check(it) }
                if (current() && mended.changed) {
                    readFrom = mended.servers
                    fx.adopt(mended)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                fx.note("SERVER ADDRESS check failed; reading from the saved addresses", e)
            }
            if (current()) fx.refresh(readFrom)
        }
    }

    /** What the look-up after a failed play does to the app. */
    interface RecoveryEffects {
        /** The channel on now. */
        val channelId: Int?
        /** The failure card is still up: nothing else has started playing since. */
        val failureShown: Boolean
        suspend fun check(server: PlexServer): Outcome
        /** A moved server is saved at its new address, the items restamped, the lineup rebuilt with the channel kept. */
        suspend fun adopt(mended: Mended)
        /** The programme that failed plays again, now on the new address. */
        fun replay()
        /** What a failed programme leads to without a new address: the card, then the next programme (or the channel stops after a run). */
        fun afterFailure()
    }

    /**
     * A programme failed in a way an unreachable address would cause (#399): the server is asked, and a moved address is adopted for every
     * channel, whichever one the viewer is on by the time it answers: the answer is about the server, not about the programme. Only the
     * replay and the failure's usual aftermath belong to the channel that failed, and only while its card is still up. A look-up that
     * outlived its library ([current] false) does nothing at all.
     */
    class FailedPlayRecovery(private val current: () -> Boolean, private val fx: RecoveryEffects) {
        suspend fun run(server: PlexServer, failedChannel: Int) {
            val outcome = try {
                fx.check(server)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Outcome.Dead(e)
            }
            if (!current()) return
            if (outcome is Outcome.Moved) {
                fx.adopt(Mended(listOf(outcome.to), listOf(server to outcome.to)))
                if (!current()) return
                if (fx.channelId == failedChannel && fx.failureShown) fx.replay()
                return
            }
            if (fx.channelId == failedChannel && fx.failureShown) fx.afterFailure()
        }
    }
}
