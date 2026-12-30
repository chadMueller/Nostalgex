package com.muellhaus.nostalgex.engine

/**
 * What a scan could not read (I-151, #393): a show whose episodes never came back, a library that failed or came back short.
 * The scan goes on without them, as before, but it now says so: a library with gaps is not read in full, so it is not recorded
 * as such (no kept section, no change stamp, the next check reads it again), a refresh keeps what was saved of what failed
 * ([ScanCarry]), and the header says something was missing.
 *
 * Written from the scan's own coroutine, read after it; every method is synchronized for the scans that run on more than one.
 */
class ScanGaps(
    /** What each library or show came back short by on the last read that counted (see [GapStreak.decodeShorts]); the same short again is the server's own count. */
    private val previousShorts: Map<String, ShortRead> = emptyMap(),
) {
    /**
     * A library that failed, or came back short of the total the server gave. A server is named by its key ([MediaItem.serverKey]: its id,
     * its address when it gave none), so a server that moved or that is reached on another address is still the same one. `source` is what
     * the library's own items carry as [MediaItem.librarySource] (`movie`, `tv`, `musicVideo`), which is how its saved items are told from
     * those of another library of the same server. `partial`: it came back short but with items, so it is not missing: its saved titles
     * the read did not bring back are carried, it is never counted as a missing library and never left to the server by the cap.
     */
    data class Section(val serverKey: String, val key: String, val title: String, val source: String, val partial: Boolean = false)

    /**
     * A show whose episodes could not be read, even after the second try, or came back short. `showKey` is what its episodes carry.
     * `partial`: the episode list ended short but with episodes, so the show is in the guide: its saved episodes the read did not bring
     * back are carried, and it is never counted as a missing show, and never left to the server by the cap.
     */
    data class Show(val serverKey: String, val showKey: String, val title: String, val partial: Boolean = false)

    /** How many items a list gave and how many the server said it had. */
    data class ShortRead(val loaded: Int, val total: Int)

    private val failed = ArrayList<Section>()
    private val shows = ArrayList<Show>()
    /** A server that was not read at all while another was (a refresh keeps what the guide had of it). */
    private val servers = LinkedHashSet<String>()
    /** A server whose address changed during the scan: its key to the address and token in use now. */
    private val moves = HashMap<String, Move>()
    /** Every list that came back short in this read, by [GapStreak]'s hash: kept for the next read, which compares with it. */
    private val shorts = LinkedHashMap<String, ShortRead>()

    class Move(val url: String, val token: String)

    @Synchronized fun section(serverKey: String, key: String, title: String, source: String, partial: Boolean = false) { failed += Section(serverKey, key, title, source, partial) }

    @Synchronized fun show(serverKey: String, showKey: String, title: String, partial: Boolean = false) { shows += Show(serverKey, showKey, title, partial) }

    @Synchronized fun server(serverKey: String) { servers += serverKey }

    /**
     * A list that ended before the total the server gave (a library of `kind` L, a show's episodes S). Whether it is a gap: only when it
     * came back with something different from the last short read of that list. A server that always counts higher than it returns is
     * the same short every time, and that read is the whole list (it would otherwise be read again, keep deleted titles for a day and
     * end as MISSING for good). Notes the read for the next one either way, except one that sent nothing.
     */
    @Synchronized fun isNewShort(kind: Char, serverKey: String, key: String, loaded: Int, total: Int): Boolean {
        // Said N and sent none is no short read, whatever the last one was: it is a failure, new every time, and it is never noted, so it
        // is never the whole list. It goes through the cap (three reads and a day) and then counts as missing.
        if (loaded <= 0) return true
        val id = GapStreak.hashOf("$kind|$serverKey|$key")
        val now = ShortRead(loaded, total)
        shorts[id] = now
        return previousShorts[id] != now
    }

    /** What another scan's gaps hold, added: one server's attempt is kept apart until it is known to count. */
    @Synchronized fun addAll(other: ScanGaps) {
        failed += other.sections(); shows += other.missedShows(); servers += other.missedServers()
        other.moveList().forEach { (from, move) -> moves[from] = move }
        shorts.putAll(other.shortsSeen())
    }

    /** The server with this key is now read at `url`: items saved under it are carried to the new address. */
    @Synchronized fun moved(serverKey: String, url: String, token: String) { moves[serverKey] = Move(url, token) }

    /** The same moves and nothing lost: a read that is no longer held to be partial (see [GapStreak]) still moves the saved address. */
    @Synchronized fun movesOnly(): ScanGaps = ScanGaps().also { copy -> moves.forEach { (from, m) -> copy.moved(from, m.url, m.token) } }

    /** Something did not come back whole (a partial library counts: it is carried and read again). */
    val isEmpty: Boolean @Synchronized get() = failed.isEmpty() && shows.isEmpty() && servers.isEmpty()

    /** What the header says is missing: a library or a show that came back short with items is not one. */
    val missingSections: Int @Synchronized get() = failed.count { !it.partial }
    val missingShows: Int @Synchronized get() = shows.count { !it.partial }
    val missingServers: Int @Synchronized get() = servers.size

    @Synchronized fun sections(): List<Section> = failed.toList()
    @Synchronized fun missedShows(): List<Show> = shows.toList()
    @Synchronized fun missedServers(): Set<String> = servers.toSet()
    @Synchronized fun moveList(): List<Pair<String, Move>> = moves.entries.map { it.key to it.value }
    @Synchronized fun moveOf(serverKey: String?): Move? = serverKey?.let(moves::get)
    @Synchronized fun shortsSeen(): Map<String, ShortRead> = LinkedHashMap(shorts)

    companion object {
        /** A scan with nothing missing, for a read that has no gaps to report. */
        val NONE: ScanGaps get() = ScanGaps()
    }
}

/**
 * A refresh that lost part of the library keeps what the guide already had of that part (I-159): a smaller read never replaces a
 * good saved guide for the part that failed. Only what the gaps name is carried: a failed show's saved episodes (exact, by the
 * show's key) and, for a library that failed, the saved items of that library's source (`movie`, `tv`, `musicVideo`: what
 * [MediaItem.librarySource] says) from that server that the read did not return. A failing music video library holds on to
 * saved music videos only, never to movies. Two libraries of one source on one server are not told apart (the saved guide holds no
 * library per item), so a title removed from the library that did read stays until the next read in full, or until [GapStreak]
 * leaves a failing library to the server.
 *
 * A server is its key ([MediaItem.serverKey]), not its address: a server that was reached on another address since the guide was
 * saved still has its saved items carried, and two servers that number their titles alike are never mixed. A server that moved
 * during the scan has its carried items given the address and token it answers on now.
 *
 * The carried items go where they were: after the saved item that came before them and is in the read, so the running order the
 * schedule reads does not move.
 */
object ScanCarry {
    /** The guide after a read with gaps, and what of the gaps is still missing from it (what the saved guide had of a gap is not). */
    class Merged(val items: List<MediaItem>, val missing: ScanGaps)

    fun merge(saved: List<MediaItem>, read: List<MediaItem>, gaps: ScanGaps): List<MediaItem> = mergeWithMissing(saved, read, gaps).items

    /** The kinds a saved item stands for in a failed library's gap: its own source, and for a short music-tagged film also the film library it may sit in. */
    private fun kinds(item: MediaItem): List<String> {
        val k = item.serverKey
        return if (item.librarySource == "musicVideo" && item.type == "movie") listOf("$k|musicVideo", "$k|movie") else listOf("$k|${item.librarySource}")
    }

    fun mergeWithMissing(saved: List<MediaItem>, read: List<MediaItem>, gaps: ScanGaps): Merged {
        if (gaps.isEmpty || saved.isEmpty()) return Merged(read, gaps)
        val missedShows = HashSet<String>().apply { gaps.missedShows().forEach { add("${it.serverKey}|${it.showKey}") } }
        val failedKinds = HashSet<String>().apply { gaps.sections().forEach { add("${it.serverKey}|${it.source}") } }
        val missedServers = gaps.missedServers()
        // A key is a small object over the strings the items already hold, built only on this path (a read with gaps).
        data class K(val serverKey: String, val ratingKey: String)
        fun key(item: MediaItem) = K(item.serverKey, item.ratingKey)
        val readKeys = HashSet<K>(read.size * 2).apply { read.forEach { add(key(it)) } }
        // What carries: a failed show's episodes, or an item of a failed library's source that the read did not bring back.
        fun carries(item: MediaItem): Boolean {
            if (key(item) in readKeys) return false
            if (item.serverKey in missedServers) return true
            if (item.type == "episode" && item.showKey != null && "${item.serverKey}|${item.showKey}" in missedShows) return true
            return kinds(item).any { it in failedKinds }
        }
        val pending = HashMap<K?, ArrayList<MediaItem>>()
        var anchor: K? = null
        var carried = 0
        // What the carried items stand for, so the header counts only what is really missing from the guide.
        val carriedShows = HashSet<String>()
        val carriedKinds = HashSet<String>()
        val carriedServers = HashSet<String>()
        for (s in saved) {
            val k = key(s)
            if (k in readKeys) { anchor = k; continue }
            if (!carries(s)) continue
            val move = gaps.moveOf(s.serverKey)
            pending.getOrPut(anchor) { ArrayList() } += if (move == null) s else s.copy(serverUrl = move.url, serverToken = move.token)
            carried++
            if (s.type == "episode" && s.showKey != null) carriedShows += "${s.serverKey}|${s.showKey}"
            carriedKinds += kinds(s)
            carriedServers += s.serverKey
        }
        if (carried == 0) return Merged(read, gaps)
        val out = ArrayList<MediaItem>(read.size + carried)
        pending[null]?.let(out::addAll)
        for (r in read) {
            out += r
            pending[key(r)]?.let(out::addAll)
        }
        // A gap whose saved titles were carried is still in the guide: it is not missing.
        val stillMissing = ScanGaps().also { m ->
            gaps.moveList().forEach { (from, move) -> m.moved(from, move.url, move.token) }
            gaps.missedShows().filter { "${it.serverKey}|${it.showKey}" !in carriedShows }.forEach { m.show(it.serverKey, it.showKey, it.title, it.partial) }
            gaps.sections().filter { "${it.serverKey}|${it.source}" !in carriedKinds }.forEach { m.section(it.serverKey, it.key, it.title, it.source, it.partial) }
            gaps.missedServers().filter { it !in carriedServers }.forEach { m.server(it) }
        }
        return Merged(out, stillMissing)
    }
}

/**
 * A library, a show or a server that fails the same way refresh after refresh is not a hiccup. The saved guide's part of it is carried
 * ([ScanCarry]) and the read is read again at the next check, until both are true for that library, show or server on its own: it has
 * failed on at least [CARRY_REFRESHES] refreshes, and it was first seen failing at least [CARRY_MS] ago. Three launches within minutes
 * (a drive that is still waking, a server restarting) never end the carry. After it the guide follows what the server gives for that
 * library, show or server (its titles leave, nothing is carried), no re-read is forced for it, and the header goes on saying it is missing.
 *
 * Each failed library (by server and library key), each failed show (by server and show key) and each missed server is counted on its
 * own, so a connection that drops a different show every time cannot reset the count of a library that always fails, and a show that
 * fails every time cannot keep its saved episodes for ever. A library or show that reads again leaves the count at once. A server is
 * its key (its id, or its address when it gave none), so an address that changed does not restart a count.
 *
 * A library that came back short but with items ([ScanGaps.Section.partial]), or a show whose episode list did ([ScanGaps.Show.partial]),
 * is carried and read again, and counted in the same way, but it is never missing: at the cap its saved titles are no longer carried and
 * the read is taken as whole, with nothing said and nothing left to the server (the items it did give are in the guide). Without that a
 * list whose count changes on every read would hold deleted titles for ever. A list that comes back with the same short as the read before
 * is not a gap at all ([ScanGaps.isNewShort]); what it came back with is kept ([ShortRead] per list) to tell the same short from a new one.
 *
 * The carry matches saved items by the library's source, not by library (the saved guide holds no library per item), so this also
 * bounds how long a title removed from a working library of the same source can stay while another library keeps failing.
 *
 * The state is a small text for the preferences: a hash per entity (never a title or an address), its count and when it was first seen.
 */
object GapStreak {
    /** The refreshes a library, show or server must have failed on before it can be left to the server. */
    const val CARRY_REFRESHES = 3

    /** And how long ago it must have been first seen failing. */
    const val CARRY_MS = 24L * 3600 * 1000

    /** One failed library, show or server: how many refreshes it has failed on and when it was first seen failing (epoch ms). */
    data class Entry(val count: Int, val firstSeenMs: Long)

    /**
     * The state after this read, the gaps still carried (the moves, and every library, show and server not yet capped) and the
     * ones left to the server ([capped]: a library, show or server that has failed long enough), and the lists that came back short.
     */
    class Counted(val state: Map<String, Entry>, val carried: ScanGaps, val capped: ScanGaps, val shorts: Map<String, ScanGaps.ShortRead> = emptyMap()) {
        val leftToServer: Boolean get() = !capped.isEmpty
    }

    /** A read with these gaps and nothing counted: all carried. For a refresh that has no streak to keep. */
    fun uncounted(gaps: ScanGaps) = Counted(emptyMap(), gaps, ScanGaps())

    internal fun hashOf(text: String): String {
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(text.toByteArray())
        return digest.take(8).joinToString("") { "%02x".format(it) }
    }

    fun libraryKey(s: ScanGaps.Section) = hashOf("L|${s.serverKey}|${s.key}")
    fun showKey(s: ScanGaps.Show) = hashOf("S|${s.serverKey}|${s.showKey}")
    fun serverKey(serverKey: String) = hashOf("V|$serverKey")

    /** The streak after this read. Whatever is not failing now is dropped: a library or show that reads again starts at nothing. */
    fun count(previous: Map<String, Entry>, gaps: ScanGaps, nowMs: Long): Counted {
        val state = LinkedHashMap<String, Entry>()
        val carried = ScanGaps()
        val capped = ScanGaps()
        gaps.moveList().forEach { (from, m) -> carried.moved(from, m.url, m.token) }
        fun seen(key: String): Boolean {
            val before = previous[key]
            // A clock that went backwards: the first sighting is re-anchored to now, so the 24 hours never count from the future.
            val first = if (before == null || nowMs < before.firstSeenMs) nowMs else before.firstSeenMs
            val entry = Entry((before?.count ?: 0) + 1, first)
            state[key] = entry
            return entry.count >= CARRY_REFRESHES && nowMs - entry.firstSeenMs >= CARRY_MS
        }
        gaps.sections().forEach { s ->
            // A library that came back short with items is counted like a failed one, but at the cap it is not missing and not left to
            // the server: its items are in the guide, and what it no longer gives is let go (neither carried nor capped).
            val atCap = seen(libraryKey(s))
            if (s.partial) { if (!atCap) carried.section(s.serverKey, s.key, s.title, s.source, true) }
            else if (atCap) capped.section(s.serverKey, s.key, s.title, s.source) else carried.section(s.serverKey, s.key, s.title, s.source)
        }
        gaps.missedShows().forEach { sh ->
            val atCap = seen(showKey(sh))
            if (sh.partial) { if (!atCap) carried.show(sh.serverKey, sh.showKey, sh.title, true) }
            else if (atCap) capped.show(sh.serverKey, sh.showKey, sh.title) else carried.show(sh.serverKey, sh.showKey, sh.title)
        }
        gaps.missedServers().forEach { key ->
            if (seen(serverKey(key))) capped.server(key) else carried.server(key)
        }
        return Counted(state, carried, capped, gaps.shortsSeen())
    }

    /**
     * `hash,count,firstSeen` per line for what is failing, and `~hash,loaded,total` for each list that came back short (the next read
     * compares with it); null when there is neither, so the preference is removed.
     */
    fun encode(state: Map<String, Entry>, shorts: Map<String, ScanGaps.ShortRead> = emptyMap()): String? {
        if (state.isEmpty() && shorts.isEmpty()) return null
        val lines = state.entries.map { "${it.key},${it.value.count},${it.value.firstSeenMs}" } + shorts.entries.map { "~${it.key},${it.value.loaded},${it.value.total}" }
        return lines.joinToString("\n")
    }

    /** What [encode] wrote of the failing entities; a line that does not read is skipped, anything unreadable is no streak. */
    fun decode(text: String?): Map<String, Entry> {
        if (text.isNullOrEmpty()) return emptyMap()
        val out = LinkedHashMap<String, Entry>()
        for (line in text.lineSequence()) {
            val parts = line.split(',')
            if (parts.size != 3 || parts[0].length != 16) continue
            val count = parts[1].toIntOrNull()?.takeIf { it > 0 } ?: continue
            val first = parts[2].toLongOrNull()?.takeIf { it >= 0 } ?: continue
            out[parts[0]] = Entry(count, first)
        }
        return out
    }

    /** The short reads [encode] wrote. */
    fun decodeShorts(text: String?): Map<String, ScanGaps.ShortRead> {
        if (text.isNullOrEmpty()) return emptyMap()
        val out = LinkedHashMap<String, ScanGaps.ShortRead>()
        for (line in text.lineSequence()) {
            val parts = line.split(',')
            if (parts.size != 3 || parts[0].length != 17 || !parts[0].startsWith("~")) continue
            val loaded = parts[1].toIntOrNull()?.takeIf { it >= 0 } ?: continue
            val total = parts[2].toIntOrNull()?.takeIf { it >= 0 } ?: continue
            out[parts[0].substring(1)] = ScanGaps.ShortRead(loaded, total)
        }
        return out
    }
}
