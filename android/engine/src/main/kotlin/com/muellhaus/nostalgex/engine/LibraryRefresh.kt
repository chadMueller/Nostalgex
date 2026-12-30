package com.muellhaus.nostalgex.engine

/** What a background refresh read: the items, whether the scan was cut short (STOP WAITING, a stall), and how long it took. */
class RefreshRead(val items: List<MediaItem>, val abandoned: Boolean, val tookMs: Long, val gaps: ScanGaps = ScanGaps()) {
    /** Some show or library could not be read (I-151): the read is not the library in full. */
    val incomplete: Boolean get() = !gaps.isEmpty
}

/** What a refresh does to the app, one effect at a time, so the order and the guards are testable without a device. */
interface RefreshEffects {
    /** What the app has saved, and the collections it holds: what the new read is compared with. */
    val savedItems: List<MediaItem>
    val heldCollections: List<ServerCollection>

    /** What the guide was built from, enrichment attached. */
    val currentItems: List<MediaItem>

    suspend fun scan(): RefreshRead
    suspend fun markLoaded(abandoned: Boolean)

    /**
     * A library was read: the read's own figures are noted. Unless the read had gaps (`read.incomplete`), the kept sections have
     * done their job and are cleared.
     */
    suspend fun readComplete(read: RefreshRead)

    suspend fun readCollections(): List<ServerCollection>

    /** Holds the new items and collections and writes the library store. */
    suspend fun save(items: List<MediaItem>, collections: List<ServerCollection>)

    suspend fun enrich(items: List<MediaItem>): List<MediaItem>

    /** Builds the lineup from [enriched] and swaps it in. */
    suspend fun adopt(enriched: List<MediaItem>)

    fun note(line: String)

    /** What of the read's gaps is still missing from the guide once what the saved guide had was carried: the header counts these only. */
    fun missing(gaps: ScanGaps) {}

    /**
     * Counts this read's gaps against the refreshes before it (GapStreak). Called once, for a refresh that counts: after the library in
     * use is confirmed and the read was not abandoned, never for one that was replaced or cut short. The default counts nothing.
     */
    fun countGaps(gaps: ScanGaps): GapStreak.Counted = GapStreak.uncounted(gaps)

    /**
     * The read was whole except for libraries or servers left to the server (GapStreak): marked loaded like a full read, but with no
     * signature to skip on, so the next check reads again and picks a library that came back up without waiting for the day's cap.
     */
    suspend fun markLoadedLeftToServer() = markLoaded(abandoned = false)
}

enum class RefreshResult {
    /** The library changed (signed out, another server, a new load) while the refresh ran: nothing it read was kept. */
    STALE,
    ABANDONED,
    UNCHANGED,
    ADOPTED,
}

/**
 * Reads every server again while the guide is up, then asks for the enrichment the local cache didn't have. The guide changes
 * only if the library or its enrichment did.
 *
 * The refresh takes minutes on a big library, and the viewer can sign out, switch server or backend, or load another library in that
 * time. [current] says whether the library it began on is still the one in use; it is asked before every write (the load clock, the
 * kept sections, the library store, the lineup), so a refresh that outlived its library writes nothing of it.
 */
class LibraryRefresh(
    private val current: () -> Boolean,
    private val fx: RefreshEffects,
    private val alwaysSave: Boolean = false,
    /** The viewer asked for this read (RESCAN LIBRARY): an empty answer is taken as it is, as the web tuner does. */
    private val emptyIsRight: Boolean = false,
) {
    suspend fun run(): RefreshResult {
        val read = fx.scan()
        if (!current()) return RefreshResult.STALE
        // An abandoned refresh is a subset of what is on screen: keep the guide (isLibraryStale).
        if (read.abandoned) {
            fx.note("REFRESH abandoned mid-scan; keeping the loaded lineup")
            fx.markLoaded(abandoned = true)
            return RefreshResult.ABANDONED
        }
        // The gaps are counted only now, for a refresh that counts (not a stale or an abandoned one). What a library has failed on for
        // long enough is left to the server: it is not carried and the read is not forced again for it (GapStreak).
        val counted = fx.countGaps(read.gaps)
        val effective = RefreshRead(read.items, read.abandoned, read.tookMs, counted.carried)
        // A read with gaps (a show or a library that failed) is not the library in full: what the guide had of the missing part
        // stays (I-159), and the read is marked like an abandoned one, so the next check reads it again (I-151).
        val merged = ScanCarry.mergeWithMissing(fx.savedItems, effective.items, effective.gaps)
        val items = merged.items
        // A read that came back with nothing, over a saved guide that has titles, is not a library that emptied: it is a server that
        // answered with something other than its libraries. The saved guide stays and the next check reads again. (The viewer turning
        // libraries off or switching server clears the saved guide first, so an empty result there is right and never reaches this;
        // `alwaysSave` is the same exception for a refresh over a store that was just cleared.)
        // A read the viewer asked for (RESCAN LIBRARY) takes an empty answer as it is, so a server that really has become empty can be
        // cleared; but only an answer every library gave: a read with a gap in it, or one that threw, is a failed read and keeps the guide.
        val askedAndWhole = emptyIsRight && read.gaps.isEmpty
        if (items.isEmpty() && fx.savedItems.isNotEmpty() && !alwaysSave && !askedAndWhole) {
            fx.note("REFRESH read no titles over a saved guide of ${fx.savedItems.size}; keeping the saved library")
            fx.markLoaded(abandoned = true)
            return RefreshResult.ABANDONED
        }
        if (!effective.gaps.isEmpty || counted.leftToServer) {
            // The header counts what the guide lacks: what was not carried, and what is left to the server.
            fx.missing(ScanGaps().also { it.addAll(merged.missing); it.addAll(counted.capped) })
        }
        if (effective.incomplete || !counted.leftToServer) fx.markLoaded(abandoned = effective.incomplete) else fx.markLoadedLeftToServer()
        if (!current()) return RefreshResult.STALE
        fx.readComplete(effective)
        val collections = fx.readCollections()
        if (!current()) return RefreshResult.STALE
        // Members in a new order (a smart collection after a play) are saved, so the next build follows the server's order, but
        // don't rebuild the guide: the stored day stays put either way.
        val collectionsChanged = !Collections.sameMembers(collections, fx.heldCollections)
        val reordered = !collectionsChanged && collections != fx.heldCollections
        val libraryChanged = items != fx.savedItems
        if (libraryChanged || collections != fx.heldCollections || alwaysSave) fx.save(items, collections)
        val enriched = fx.enrich(items)
        if (!current()) return RefreshResult.STALE
        if (enriched == fx.currentItems && !collectionsChanged) {
            fx.note("REFRESH ${items.size} items read in ${read.tookMs} ms; unchanged" +
                if (reordered) " (collection members in a new order, saved)" else "")
            return RefreshResult.UNCHANGED
        }
        val why = when {
            libraryChanged -> "library changed (was ${fx.savedItems.size})"
            collectionsChanged -> "collections changed"
            else -> "enrichment changed"
        }
        fx.note("REFRESH ${items.size} items read in ${read.tookMs} ms; $why, rebuilding")
        fx.adopt(enriched)
        return RefreshResult.ADOPTED
    }
}
