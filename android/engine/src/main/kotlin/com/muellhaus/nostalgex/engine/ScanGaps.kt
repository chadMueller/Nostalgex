package com.muellhaus.nostalgex.engine

/**
 * What a scan could not read (I-151, #393): a show whose episodes never came back, a library that failed or came back short.
 * The scan goes on without them, as before, but it now says so: a library with gaps is not read in full, so it is not recorded
 * as such (no kept section, no change stamp, the next check reads it again), a refresh keeps what was saved of what failed
 * ([ScanCarry]), and the header says something was missing.
 *
 * Written from the scan's own coroutine, read after it; every method is synchronized for the scans that run on more than one.
 */
class ScanGaps {
    /** A library that failed, or came back short of the total the server gave. `type` is the library's own (`movie`, `show`). */
    data class Section(val serverUrl: String, val key: String, val title: String, val type: String)

    /** A show whose episodes could not be read, even after the second try. `showKey` is what its episodes carry. */
    data class Show(val serverUrl: String, val showKey: String, val title: String)

    private val failed = ArrayList<Section>()
    private val shows = ArrayList<Show>()
    /** A server that was not read at all while another was (a refresh keeps what the guide had of it). */
    private val servers = LinkedHashSet<String>()
    /** A server whose address changed during the scan: old address to the one in use now. */
    private val moves = HashMap<String, Move>()

    class Move(val url: String, val token: String)

    @Synchronized fun section(serverUrl: String, key: String, title: String, type: String) { failed += Section(serverUrl, key, title, type) }

    @Synchronized fun show(serverUrl: String, showKey: String, title: String) { shows += Show(serverUrl, showKey, title) }

    @Synchronized fun server(serverUrl: String) { servers += serverUrl }

    /** What another scan's gaps hold, added: one server's attempt is kept apart until it is known to count. */
    @Synchronized fun addAll(other: ScanGaps) {
        failed += other.sections(); shows += other.missedShows(); servers += other.missedServers()
        other.moveList().forEach { (from, move) -> moves[from] = move }
    }

    /** The server at `from` is now read at `to`: items saved under the old address are carried under the new one. */
    @Synchronized fun moved(from: String, to: String, token: String) { moves[from] = Move(to, token) }

    /** The same moves and nothing lost: a read that is no longer held to be partial (see [GapStreak]) still moves the saved address. */
    @Synchronized fun movesOnly(): ScanGaps = ScanGaps().also { copy -> moves.forEach { (from, m) -> copy.moved(from, m.url, m.token) } }

    val isEmpty: Boolean @Synchronized get() = failed.isEmpty() && shows.isEmpty() && servers.isEmpty()

    val missingSections: Int @Synchronized get() = failed.size
    val missingShows: Int @Synchronized get() = shows.size
    val missingServers: Int @Synchronized get() = servers.size

    @Synchronized fun sections(): List<Section> = failed.toList()
    @Synchronized fun missedShows(): List<Show> = shows.toList()
    @Synchronized fun missedServers(): Set<String> = servers.toSet()
    @Synchronized fun moveList(): List<Pair<String, Move>> = moves.entries.map { it.key to it.value }
    @Synchronized fun moveOf(url: String?): Move? = url?.let(moves::get)

    companion object {
        /** A scan with nothing missing, for a read that has no gaps to report. */
        val NONE: ScanGaps get() = ScanGaps()
    }
}

/**
 * A refresh that lost part of the library keeps what the guide already had of that part (I-159): a smaller read never replaces a
 * good saved guide for the part that failed. Only what the gaps name is carried: a failed show's saved episodes (exact, by the
 * show's key) and, for a library that failed, the saved items of that kind from that server that the read did not return.
 * The kind is as exact as the item says (`movie` or `episode`): two libraries of one kind on one server are not told apart, so
 * a title removed from the library that did read stays until the next read in full, or until [GapStreak] leaves a failing library
 * to the server.
 *
 * The carried items go where they were: after the saved item that came before them and is in the read, so the running order the
 * schedule reads does not move.
 */
object ScanCarry {
    /** The guide after a read with gaps, and what of the gaps is still missing from it (what the saved guide had of a gap is not). */
    class Merged(val items: List<MediaItem>, val missing: ScanGaps)

    fun merge(saved: List<MediaItem>, read: List<MediaItem>, gaps: ScanGaps): List<MediaItem> = mergeWithMissing(saved, read, gaps).items

    fun mergeWithMissing(saved: List<MediaItem>, read: List<MediaItem>, gaps: ScanGaps): Merged {
        if (gaps.isEmpty || saved.isEmpty()) return Merged(read, gaps)
        // `serverUrl` is the address now: a server that moved during the scan is named by its new one in every gap.
        fun urlOf(item: MediaItem): String? = gaps.moveOf(item.serverUrl)?.url ?: item.serverUrl
        fun kind(type: String) = if (type == "show") "episode" else type
        val missedShows = HashSet<String>().apply { gaps.missedShows().forEach { add("${it.serverUrl}|${it.showKey}") } }
        val failedKinds = HashSet<String>().apply { gaps.sections().forEach { add("${it.serverUrl}|${kind(it.type)}") } }
        val missedServers = gaps.missedServers()
        // A key is a small object over the strings the items already hold, built only on this path (a read with gaps).
        data class K(val url: String?, val ratingKey: String)
        fun key(item: MediaItem) = K(urlOf(item), item.ratingKey)
        val readKeys = HashSet<K>(read.size * 2).apply { read.forEach { add(key(it)) } }
        // What carries: a failed show's episodes, or an item of a failed library's kind that the read did not bring back.
        fun carries(item: MediaItem): Boolean {
            if (key(item) in readKeys) return false
            val url = urlOf(item)
            if (url in missedServers) return true
            if (item.type == "episode" && item.showKey != null && "$url|${item.showKey}" in missedShows) return true
            return "$url|${item.type}" in failedKinds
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
            val move = gaps.moveOf(s.serverUrl)
            pending.getOrPut(anchor) { ArrayList() } += if (move == null) s else s.copy(serverUrl = move.url, serverToken = move.token)
            carried++
            val url = urlOf(s)
            if (s.type == "episode" && s.showKey != null) carriedShows += "$url|${s.showKey}"
            carriedKinds += "$url|${s.type}"
            if (url != null) carriedServers += url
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
            gaps.missedShows().filter { "${it.serverUrl}|${it.showKey}" !in carriedShows }.forEach { m.show(it.serverUrl, it.showKey, it.title) }
            gaps.sections().filter { "${it.serverUrl}|${kind(it.type)}" !in carriedKinds }.forEach { m.section(it.serverUrl, it.key, it.title, it.type) }
            gaps.missedServers().filter { it !in carriedServers }.forEach { m.server(it) }
        }
        return Merged(out, stillMissing)
    }
}

/**
 * A library or server that fails the same way refresh after refresh is not a hiccup. The saved guide's part of it is carried
 * ([ScanCarry]) and the read is read again at the next check, until both are true for that library or server on its own: it has
 * failed on at least [CARRY_REFRESHES] refreshes, and it was first seen failing at least [CARRY_MS] ago. Three launches within minutes
 * (a drive that is still waking, a server restarting) never end the carry. After it the guide follows what the server gives for that
 * library (its titles leave, nothing is carried), no re-read is forced for it, and the header goes on saying it is missing.
 *
 * Each failed library (by server and library key) and each missed server is counted on its own, so a connection that drops a different
 * show every time cannot reset the count of a library that always fails. Shows are left out: their carry is exact by show key, and
 * a show that comes back is carried no longer than the next read that has it. A library that reads again leaves the count at once.
 *
 * The carry matches saved items by kind, not by library (the saved guide holds no library per item), so this also bounds how long a
 * title removed from a working library of the same kind can stay while another library keeps failing.
 *
 * The state is a small text for the preferences: a hash per entity (never a title or an address), its count and when it was first seen.
 */
object GapStreak {
    /** The refreshes a library or server must have failed on before it can be left to the server. */
    const val CARRY_REFRESHES = 3

    /** And how long ago it must have been first seen failing. */
    const val CARRY_MS = 24L * 3600 * 1000

    /** One failed library or server: how many refreshes it has failed on and when it was first seen failing (epoch ms). */
    data class Entry(val count: Int, val firstSeenMs: Long)

    /**
     * The state after this read, the gaps still carried (every show, the moves, the libraries and servers not yet capped) and the
     * ones left to the server ([capped]: a library or server that has failed long enough).
     */
    class Counted(val state: Map<String, Entry>, val carried: ScanGaps, val capped: ScanGaps) {
        val leftToServer: Boolean get() = !capped.isEmpty
    }

    /** A read with these gaps and nothing counted: all carried. For a refresh that has no streak to keep. */
    fun uncounted(gaps: ScanGaps) = Counted(emptyMap(), gaps, ScanGaps())

    private fun hash(text: String): String {
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(text.toByteArray())
        return digest.take(8).joinToString("") { "%02x".format(it) }
    }

    fun libraryKey(s: ScanGaps.Section) = hash("L|${s.serverUrl}|${s.key}")
    fun serverKey(url: String) = hash("V|$url")

    /** The streak after this read. Whatever is not failing now is dropped: a library that reads again starts at nothing. */
    fun count(previous: Map<String, Entry>, gaps: ScanGaps, nowMs: Long): Counted {
        val state = LinkedHashMap<String, Entry>()
        val carried = ScanGaps()
        val capped = ScanGaps()
        gaps.moveList().forEach { (from, m) -> carried.moved(from, m.url, m.token) }
        // Shows are carried exactly by their key and take no part in the cap.
        gaps.missedShows().forEach { carried.show(it.serverUrl, it.showKey, it.title) }
        fun seen(key: String): Boolean {
            val before = previous[key]
            // A clock that went backwards: the first sighting is re-anchored to now, so the 24 hours never count from the future.
            val first = if (before == null || nowMs < before.firstSeenMs) nowMs else before.firstSeenMs
            val entry = Entry((before?.count ?: 0) + 1, first)
            state[key] = entry
            return entry.count >= CARRY_REFRESHES && nowMs - entry.firstSeenMs >= CARRY_MS
        }
        gaps.sections().forEach { s ->
            if (seen(libraryKey(s))) capped.section(s.serverUrl, s.key, s.title, s.type) else carried.section(s.serverUrl, s.key, s.title, s.type)
        }
        gaps.missedServers().forEach { url ->
            if (seen(serverKey(url))) capped.server(url) else carried.server(url)
        }
        return Counted(state, carried, capped)
    }

    /** `hash,count,firstSeen` per line; null when nothing is failing, so the preference is removed. */
    fun encode(state: Map<String, Entry>): String? =
        if (state.isEmpty()) null else state.entries.joinToString("\n") { "${it.key},${it.value.count},${it.value.firstSeenMs}" }

    /** What [encode] wrote; a line that does not read is skipped, anything unreadable is no streak. */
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
}
