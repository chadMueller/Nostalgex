' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' What a scan could not read (I-162, #393), after the Apple TV's ScanGaps.swift and Android's ScanGaps.kt: a show whose
' episodes never came back, a library that failed or came back short of the server's own total, a server that could not be
' read while another was. The scan goes on without them, as before, but it now says so, instead of reading a failed show as
' a show with no episodes:
'
'  - a refresh keeps what the saved library already had of what failed (NxScanCarryMerge), until it has failed long enough
'    (the ledger, NxLedgerCount);
'  - a read with gaps is not saved as whole: no change signature, and it is read again, at most once an hour;
'  - the header says what is missing (NxMissingLine, source/guide/LoadState.brs).
'
' A gap is { serverKey, ... }: a server is its key (Plex's machine identifier, the Jellyfin or Emby server id), never its
' address. Everything here is pure, except the one place that holds the scan's gaps while it runs (NxScanGaps*) and the
' file of the ledger (NxLedgerLoad, NxLedgerSave).

' ── The gaps of one scan ────────────────────────────────────────────────────

function NxGapsNew() as Object
    return { shows: [], libraries: [], servers: [] }
end function

function NxGapsIsEmpty(gaps as Object) as Boolean
    return gaps.shows.Count() = 0 and gaps.libraries.Count() = 0 and gaps.servers.Count() = 0
end function

' A list that ended before the server's own total: how many came, and the total the server gave.
function NxShortRead(count as Integer, total as Integer) as Object
    return { count: count, total: total }
end function

function NxShortSame(a as Dynamic, b as Dynamic) as Boolean
    if type(a) <> "roAssociativeArray" or type(b) <> "roAssociativeArray" then return false
    return a.count = b.count and a.total = b.total
end function

' The gaps one scan has recorded so far (a server's scan, reset before it starts).
sub NxScanGapsReset()
    gaps = NxGapsNew()
    gaps.ranges = []
    GetGlobalAA().nxScanGaps = gaps
end sub

function NxScanGapsNow() as Object
    g = GetGlobalAA()
    if g.nxScanGaps = invalid then NxScanGapsReset()
    return g.nxScanGaps
end function

' A show whose episodes could not all be read. `loaded` is how many episodes did come (a list that ended short, or lost a
' later page, keeps them); `short` is the list's count and the server's total when it ended short, invalid otherwise.
sub NxScanGapShow(serverKey as String, showKey as String, title as String, loaded as Integer, short as Dynamic)
    gaps = NxScanGapsNow()
    gaps.shows.Push({ serverKey: serverKey, showKey: showKey, title: title, loaded: loaded, short: short })
end sub

' A library that failed, or came back short. `source` is what its items carry as librarySource.
sub NxScanGapLibrary(serverKey as String, key as String, title as String, source as String, loaded as Integer, short as Dynamic)
    gaps = NxScanGapsNow()
    gaps.libraries.Push({ serverKey: serverKey, key: key, title: title, source: source, loaded: loaded, short: short })
end sub

' A server that could not be read at all while another was.
sub NxGapsAddServer(gaps as Object, serverKey as String)
    for each s in gaps.servers
        if s = serverKey then return
    end for
    gaps.servers.Push(serverKey)
end sub

sub NxGapsAdd(into as Object, other as Object)
    into.shows.Append(other.shows)
    into.libraries.Append(other.libraries)
    for each s in other.servers
        NxGapsAddServer(into, s)
    end for
end sub

' What the header counts: { shows, libraries, servers }. A show or library that sent anything is in the guide, so it is never
' counted as missing, even when its list ended short.
function NxGapsMissing(gaps as Object) as Object
    n = { shows: 0, libraries: 0, servers: gaps.servers.Count() }
    for each s in gaps.shows
        if s.loaded = 0 then n.shows = n.shows + 1
    end for
    for each l in gaps.libraries
        if l.loaded = 0 then n.libraries = n.libraries + 1
    end for
    return n
end function

function NxMissingSum(a as Object, b as Object) as Object
    return { shows: a.shows + b.shows, libraries: a.libraries + b.libraries, servers: a.servers + b.servers }
end function

function NxMissingNone() as Object
    return { shows: 0, libraries: 0, servers: 0 }
end function

function NxMissingIsNone(n as Dynamic) as Boolean
    if type(n) <> "roAssociativeArray" then return true
    return NxNumberOr0(n.shows) = 0 and NxNumberOr0(n.libraries) = 0 and NxNumberOr0(n.servers) = 0
end function

' ── What a failed part keeps from the saved library ─────────────────────────

' The saved items of one server, with what the read of it brought back (`read`) and the gaps that are still carried
' ({ shows, libraries, servers } of that server): a failed show's saved episodes (by its show key), a failed library's saved
' items (by the source its items carry) and, for a server that could not be read, all of its saved items. A show that is gone
' from the server's list is not a gap (it was not asked for), so its episodes go as before. Kept items go back where they
' were: after the saved item before them that is in the read, so the order the schedule reads does not move. A saved item's
' name is its ratingKey: a saved server's items all come from the one server. Returns { items, missing }, where `missing` is
' the gaps the guide still has nothing of (a show or library whose saved items were kept is not missing).
function NxScanCarryMerge(saved as Object, read as Object, gaps as Object, ctx = invalid as Dynamic) as Object
    if NxGapsIsEmpty(gaps) or saved.Count() = 0 then return { items: read, missing: gaps }
    missedShows = {}
    missedShows.SetModeCaseSensitive()
    for each s in gaps.shows
        missedShows[NxToStr(s.showKey)] = s
    end for
    ' A failed library is matched to its saved items by the library key each item carries (`libraryKey`); a saved copy from
    ' before the key was stamped has none, and falls back to the source its items carry (movie, tv, musicVideo).
    failedKinds = {}
    failedKinds.SetModeCaseSensitive()
    failedLibs = {}
    failedLibs.SetModeCaseSensitive()
    for each l in gaps.libraries
        failedKinds[NxToStr(l.source)] = true
        failedLibs[NxToStr(l.key)] = true
    end for
    carriedLibs = {}
    carriedLibs.SetModeCaseSensitive()
    wholeServer = gaps.servers.Count() > 0
    readKeys = {}
    readKeys.SetModeCaseSensitive()
    for each r in read
        readKeys[NxToStr(r.ratingKey)] = true
    end for
    pending = {}
    pending.SetModeCaseSensitive()
    ' Where a kept title goes: after the saved title before it that the read has ("k" and its key), or first ("start").
    anchor = "start"
    carried = 0
    carriedShows = {}
    carriedShows.SetModeCaseSensitive()
    carriedKinds = {}
    carriedKinds.SetModeCaseSensitive()
    for each s in saved
        k = NxToStr(s.ratingKey)
        if readKeys[k] = true then
            anchor = "k" + k
        else
            ' A title of a library turned off now is not what the failure took, and is not kept for it.
            allowed = NxCarryAllowed(s, ctx)
            keep = allowed and wholeServer and NxCarryWholeOk(s, ctx)
            if not keep and allowed and s.type = "episode" and s.showKey <> invalid then
                if missedShows[NxToStr(s.showKey)] <> invalid then
                    keep = true
                    carriedShows[NxToStr(s.showKey)] = true
                end if
            end if
            if not keep and allowed then
                if s.libraryKey <> invalid then
                    lk = NxToStr(s.libraryKey)
                    if failedLibs[lk] = true then
                        keep = true
                        carriedLibs[lk] = true
                    end if
                else
                    ' A title saved before the key was stamped: only what its source says, and only where the source is one library on
                    ' this server (NxCarryAllowed), so an old music video saved as a movie never stands in for a failed film library.
                    kind = NxToStr(s.librarySource)
                    if kind = "" then kind = "movie"
                    if failedKinds[kind] = true and NxCarrySourceOk(kind, ctx) then
                        keep = true
                        carriedKinds[kind] = true
                    end if
                end if
            end if
            if keep then
                if pending[anchor] = invalid then pending[anchor] = []
                pending[anchor].Push(s)
                carried = carried + 1
            end if
        end if
    end for
    if carried = 0 then return { items: read, missing: gaps }
    out = []
    if pending["start"] <> invalid then out.Append(pending["start"])
    for each r in read
        out.Push(r)
        after = pending["k" + NxToStr(r.ratingKey)]
        if after <> invalid then out.Append(after)
    end for
    missing = NxGapsNew()
    for each s in gaps.shows
        if carriedShows[NxToStr(s.showKey)] <> true then missing.shows.Push(s)
    end for
    for each l in gaps.libraries
        if carriedLibs[NxToStr(l.key)] <> true and carriedKinds[NxToStr(l.source)] <> true then missing.libraries.Push(l)
    end for
    if not wholeServer then
        missing.servers = gaps.servers
    end if
    print "scan: kept "; carried; " saved titles for "; gaps.shows.Count(); " shows, "; gaps.libraries.Count(); " libraries, "; gaps.servers.Count(); " servers that did not load"
    return { items: out, missing: missing }
end function

' What the carry needs to know of the libraries turned on now, for one server: { serverKey, off, anyOff, movies, shows }.
' `off` is the set of libraries the scan leaves alone (NxScanOffSet), `sections` the server's libraries as the scan listed them
' ({ serverId, key, type }), whose types are counted: a source that is more than one library cannot be told apart in a saved copy
' that has no library key.
function NxCarryContext(serverKey as String, off as Object, sections as Object) as Object
    ctx = { serverKey: serverKey, off: off, anyOff: false, movies: 0, shows: 0 }
    prefix = serverKey + "::"
    for each k in off
        if off[k] = true and Left(k, Len(prefix)) = prefix then ctx.anyOff = true
    end for
    for each sec in sections
        if type(sec) = "roAssociativeArray" then
            if NxToStr(sec.serverId) = serverKey then
                if sec.type = "movie" then ctx.movies = ctx.movies + 1
                if sec.type = "show" then ctx.shows = ctx.shows + 1
            end if
        end if
    end for
    return ctx
end function

' The libraries to count for one server: what this load's scans listed of it, else what the last load saved of it.
function NxCarrySections(scanned as Object, saved as Object, serverKey as String) as Object
    for each sec in scanned
        if type(sec) = "roAssociativeArray" then
            if NxToStr(sec.serverId) = serverKey then return scanned
        end if
    end for
    return saved
end function

' False for a saved title whose library (its key) is turned off now. A title with no key passes here: its checks are below.
function NxCarryAllowed(item as Object, ctx as Dynamic) as Boolean
    if type(ctx) <> "roAssociativeArray" then return true
    if item.libraryKey = invalid then return true
    return ctx.off[ctx.serverKey + "::" + NxToStr(item.libraryKey)] <> true
end function

' A saved title with no library key standing in for a whole server that could not be read: only when no library of the server is
' turned off, as it may be one of those. A title with a key was checked already.
function NxCarryWholeOk(item as Object, ctx as Dynamic) as Boolean
    if type(ctx) <> "roAssociativeArray" then return true
    if item.libraryKey <> invalid then return true
    return not ctx.anyOff
end function

' A saved title with no library key standing in for a failed library by its source: only when the source is one library on the
' server. Films are the Plex or Jellyfin libraries of type movie (a Plex music video library is one), shows the libraries of
' type show; a title saved as a movie that came from a music video library would otherwise stand in for the film library.
function NxCarrySourceOk(kind as String, ctx as Dynamic) as Boolean
    if type(ctx) <> "roAssociativeArray" then return true
    if kind = "movie" then return ctx.movies <= 1
    if kind = "tv" then return ctx.shows <= 1
    return true
end function

' Whether a load that read no titles at all, with a server that could not be read, is a failed one (not a guide with no channels
' and no word why): the others sent nothing, so there is nothing to build from.
function NxReadFailedEmpty(itemCount as Integer, failedServers as Integer) as Boolean
    return itemCount = 0 and failedServers > 0
end function

' Whether a failed read ends the load (one server only), so it is not a finished one: with several servers a failed one is
' carried and counted in the header, which a load marked incomplete never shows (the line is for loads that finished).
function NxFailedReadIncomplete(usable as Integer) as Boolean
    return usable <= 1
end function

' ── How long a gap is kept ──────────────────────────────────────────────────

' A show, library or server that fails refresh after refresh is not a hiccup. Its saved part is kept (NxScanCarryMerge) and the
' read is read again, until both are true for it: it has failed on at least 3 reads, and it was first seen failing at least 24
' hours ago. Three launches within minutes never end it. After that it is not kept (the guide follows the server, and the header
' counts it as missing if it sent nothing), and the read counts as whole for it. Anything that reads again leaves the ledger at once.
' A library or show that comes back short with items, with a different count each time, takes part in that count too: it is held
' and read again for 3 reads and 24 hours, then taken as whole, and never called missing because something loaded.
'
' A list that ended short is a gap only when its count and total differ from the last short read of the same show or library.
' The same pair again is a server whose total is always higher than what it sends: that read is taken as whole, so it never
' causes hourly reads or a missing library for good. But only when at least one title came: a list that reports N titles and
' sends none is the same failure every time, and goes through the 3 reads and 24 hours like any other, then counts as missing.
function NxLedgerCarryReads() as Integer
    return 3
end function

function NxLedgerCarrySeconds() as Integer
    return 86400
end function

function NxLedgerRereadSeconds() as Integer
    return 3600
end function

' { entries: { hash: { count, firstSeen, s } }, shorts: { hash: { count, total } } }. `s` is a short hash of the entry's server, so
' a read of some servers leaves the others' entries as they were.
function NxLedgerNew() as Object
    return { entries: {}, shorts: {} }
end function

function NxHashText(text as String) as String
    bytes = CreateObject("roByteArray")
    bytes.FromAsciiString(text)
    h1& = 5381
    h2& = 52711
    for each c in bytes
        h1& = (h1& * 33 + c) mod 4294967296&
        h2& = (h2& * 131 + c + 7) mod 4294967296&
    end for
    return NxHex8(h1&) + NxHex8(h2&)
end function

function NxHex8(v as LongInteger) as String
    digits = "0123456789abcdef"
    out = ""
    for i = 1 to 8
        d = v mod 16
        out = Mid(digits, d + 1, 1) + out
        v = (v - d) \ 16
    end for
    return out
end function

function NxLedgerShowKey(s as Object) as String
    return NxHashText("S|" + NxToStr(s.serverKey) + "|" + NxToStr(s.showKey))
end function

function NxLedgerLibraryKey(l as Object) as String
    return NxHashText("L|" + NxToStr(l.serverKey) + "|" + NxToStr(l.key))
end function

function NxLedgerServerKey(serverKey as String) as String
    return NxHashText("V|" + serverKey)
end function

function NxLedgerServerTag(serverKey as String) as String
    return Left(NxHashText("T|" + serverKey), 8)
end function

' The ledger after a read of `scannedServers` (their keys) with these gaps at `nowSec`. What is not failing now leaves it, for
' the servers that were read; the others' entries stay. Returns { ledger, carried, capped, settled }: the gaps still kept and read
' again, the gaps that have failed long enough (not kept; counted as missing if they sent nothing), and the lists that ended
' short the same way as last time (taken as whole).
function NxLedgerCount(ledger as Object, gaps as Object, scannedServers as Object, nowSec as LongInteger) as Object
    nextL = NxLedgerNew()
    ' What the servers that were not read left.
    tags = {}
    for each sk in scannedServers
        tags[NxLedgerServerTag(sk)] = true
    end for
    for each h in ledger.entries
        e = ledger.entries[h]
        if tags[NxToStr(e.s)] <> true then nextL.entries[h] = e
    end for
    for each h in ledger.shorts
        e = ledger.shorts[h]
        if tags[NxToStr(e.s)] <> true then nextL.shorts[h] = e
    end for
    carried = NxGapsNew()
    capped = NxGapsNew()
    settled = NxGapsNew()
    env = { ledger: ledger, nextL: nextL, nowSec: nowSec }
    for each s in gaps.shows
        key = NxLedgerShowKey(s)
        tag = NxLedgerServerTag(NxToStr(s.serverKey))
        if NxLedgerSettles(env, key, tag, s.short, s.loaded) then
            settled.shows.Push(s)
        else if NxLedgerSeen(env, key, tag) then
            capped.shows.Push(s)
        else
            carried.shows.Push(s)
        end if
    end for
    for each l in gaps.libraries
        key = NxLedgerLibraryKey(l)
        tag = NxLedgerServerTag(NxToStr(l.serverKey))
        if NxLedgerSettles(env, key, tag, l.short, l.loaded) then
            settled.libraries.Push(l)
        else if NxLedgerSeen(env, key, tag) then
            capped.libraries.Push(l)
        else
            carried.libraries.Push(l)
        end if
    end for
    for each v in gaps.servers
        if NxLedgerSeen(env, NxLedgerServerKey(v), NxLedgerServerTag(v)) then
            NxGapsAddServer(capped, v)
        else
            NxGapsAddServer(carried, v)
        end if
    end for
    return { ledger: nextL, carried: carried, capped: capped, settled: settled }
end function

' Counts one failing entity; true when it has failed long enough to be let go.
function NxLedgerSeen(env as Object, key as String, tag as String) as Boolean
    before = env.ledger.entries[key]
    count = 1
    first = env.nowSec
    if type(before) = "roAssociativeArray" then
        count = NxNumberOr0(before.count) + 1
        ' A clock that went back: the first sighting starts again now, so the day never counts from the future.
        first = NxNumberOr0(before.firstSeen)
        if env.nowSec < first then first = env.nowSec
    end if
    env.nextL.entries[key] = { count: count, firstSeen: first, s: tag }
    return count >= NxLedgerCarryReads() and env.nowSec - first >= NxLedgerCarrySeconds()
end function

' True when this short list is the same as the last one and something came: taken as whole. A failed request keeps the last pair.
function NxLedgerSettles(env as Object, key as String, tag as String, short as Dynamic, loaded as Integer) as Boolean
    if type(short) <> "roAssociativeArray" then
        last = env.ledger.shorts[key]
        if type(last) = "roAssociativeArray" then env.nextL.shorts[key] = last
        return false
    end if
    env.nextL.shorts[key] = { count: short.count, total: short.total, s: tag }
    last = env.ledger.shorts[key]
    if type(last) <> "roAssociativeArray" then return false
    ' A list that reports titles and sends none, the same way twice, is no whole read.
    if loaded <= 0 then return false
    return last.count = short.count and last.total = short.total
end function

' The text of a ledger, and back. invalid when there is nothing to keep, so the key is removed.
function NxLedgerEncode(ledger as Object) as Dynamic
    if ledger.entries.Count() = 0 and ledger.shorts.Count() = 0 then return invalid
    return FormatJson(ledger)
end function

function NxLedgerDecode(text as Dynamic) as Object
    out = NxLedgerNew()
    if not NxIsString(text) then return out
    if Left(text.Trim(), 1) <> "{" then return out
    v = ParseJson(text)
    if type(v) <> "roAssociativeArray" then return out
    if type(v.entries) = "roAssociativeArray" then
        for each h in v.entries
            e = v.entries[h]
            if type(e) = "roAssociativeArray" and NxIsNumber(e.count) and NxIsNumber(e.firstSeen) and e.count > 0 and e.firstSeen >= 0 then
                out.entries[h] = { count: e.count, firstSeen: e.firstSeen, s: NxToStr(e.s) }
            end if
        end for
    end if
    if type(v.shorts) = "roAssociativeArray" then
        for each h in v.shorts
            e = v.shorts[h]
            if type(e) = "roAssociativeArray" and NxIsNumber(e.count) and NxIsNumber(e.total) then
                out.shorts[h] = { count: e.count, total: e.total, s: NxToStr(e.s) }
            end if
        end for
    end if
    return out
end function

' The most entries (and short pairs) the ledger holds. Past it the newest sightings are left out: they start their count again,
' and a gap with no count is carried, so nothing is dropped for the cap either.
function NxLedgerMaxEntries() as Integer
    return 3000
end function

' Drops the entries of servers that are not in the account's list (`serverKeys`, every server on or off, as
' NxSnapshotForgetServers takes it). A server switched off for now is in the list and keeps its entries.
sub NxLedgerForgetServers(ledger as Object, serverKeys as Object)
    tags = {}
    for each k in serverKeys
        tags[NxLedgerServerTag(NxToStr(k))] = true
    end for
    gone = []
    for each h in ledger.entries
        if tags[NxToStr(ledger.entries[h].s)] <> true then gone.Push(h)
    end for
    for each h in gone
        ledger.entries.Delete(h)
    end for
    gone = []
    for each h in ledger.shorts
        if tags[NxToStr(ledger.shorts[h].s)] <> true then gone.Push(h)
    end for
    for each h in gone
        ledger.shorts.Delete(h)
    end for
end sub

sub NxLedgerCap(ledger as Object)
    cap = NxLedgerMaxEntries()
    if ledger.entries.Count() > cap then
        rows = []
        for each h in ledger.entries
            rows.Push({ h: h, f: NxNumberOr0(ledger.entries[h].firstSeen) })
        end for
        rows.SortBy("f")
        kept = {}
        for i = 0 to cap - 1
            kept[rows[i].h] = ledger.entries[rows[i].h]
        end for
        ledger.entries = kept
    end if
    if ledger.shorts.Count() > cap then
        kept = {}
        n = 0
        for each h in ledger.shorts
            if n < cap then kept[h] = ledger.shorts[h]
            n = n + 1
        end for
        ledger.shorts = kept
    end if
end sub

' False while a server's last read with gaps (saved with it: `gapAt`) is under an hour old, so a show that always fails cannot
' cause a full read at every launch.
function NxMayReadAgain(entry as Dynamic, nowSec as LongInteger) as Boolean
    if type(entry) <> "roAssociativeArray" then return true
    if not NxIsNumber(entry.gapAt) then return true
    ' A clock that went back does not hold the read off.
    if nowSec < entry.gapAt then return true
    return nowSec - entry.gapAt >= NxLedgerRereadSeconds()
end function

' ── Reads that found nothing ──

' Whether a read that found no titles leaves the saved guide as it is. A background refresh (the launch's, with the saved guide on
' screen) that finds nothing over a saved library that had titles is a read that failed, whatever the server said, so the guide
' stays. A rescan the viewer asked for, a rebuild (libraries turned off, a server switched) and a load with no saved guide shown
' take what they read, empty or not: it is what the viewer asked for. (A read that failed always keeps the saved guide.)
function NxKeepSavedOnEmpty(useCache as Boolean, rebuild as Boolean, rescan as Boolean, readTitles as Integer, savedTitles as Integer) as Boolean
    if not useCache or rebuild or rescan then return false
    return readTitles = 0 and savedTitles > 0
end function

' ── A library switch the guide has not caught up with (the mark: source/util/LibrarySections.brs) ──

' A server's saved titles without the ones from a library that is turned off now. A saved title with no library key (saved before
' the key was stamped) stays: nothing says where it came from, and the read that is owed replaces the copy.
function NxFilterLibrariesOn(items as Object, serverKey as String, off as Object) as Object
    ctx = NxCarryContext(serverKey, off, [])
    if not ctx.anyOff then return items
    out = []
    for each it in items
        if NxCarryAllowed(it, ctx) then out.Push(it)
    end for
    return out
end function

' Whether a load that began with the mark has caught the guide up, so the mark is cleared: every server that is on was sent to
' (read, or failed whole), at least one read, titles came, and it was not stopped part way (`stopped`). A read cut by the memory cap is not: it only reads the libraries that are on, so its guide matches the choice. A library or show that
' failed does not stop it, and neither does a server that never answers: the guide is saved without what was switched off (the
' carry and the saved library are both filtered by the libraries on, NxFilterLibrariesOn, NxCarryAllowed), and a saved copy that
' still holds it is filtered whenever it is loaded, so it cannot bring the library back and does not hold the mark. A server taken
' from its saved copy without a read does: a library switched on must be read once. No titles, or a read that was cut, keeps it.
function NxChoiceMayClear(serversRead as Integer, serversOn as Integer, serversFailed as Integer, titles as Integer, stopped as Boolean) as Boolean
    if stopped or titles <= 0 then return false
    if serversRead < 1 or serversOn <= 0 then return false
    return serversRead + serversFailed = serversOn
end function

' What a saved server entry says of its gaps, to be carried into the entry that is saved again from it: { gapAt, gapSignature,
' missing }, or invalid when it had none.
function NxGapExtraOf(entry as Dynamic) as Dynamic
    if type(entry) <> "roAssociativeArray" then return invalid
    if not NxIsNumber(entry.gapAt) then return invalid
    out = { gapAt: entry.gapAt, gapSignature: entry.gapSignature }
    if type(entry.missing) = "roAssociativeArray" then out.missing = entry.missing
    return out
end function

' A saved entry's `missing` as { shows, libraries, servers } of whole numbers (JSON hands back what was written).
function NxMissingOf(v as Dynamic) as Object
    if type(v) <> "roAssociativeArray" then return NxMissingNone()
    return { shows: NxNumberOr0(v.shows), libraries: NxNumberOr0(v.libraries), servers: NxNumberOr0(v.servers) }
end function

' Where each library's items are in the scan's own list (it starts empty for every server): the scans note it, and
' NxStampLibraries marks the items afterwards, so the scan's own items stay as the shared goldens have them.
sub NxScanLibraryRange(key as String, start as Integer, finish as Integer)
    gaps = NxScanGapsNow()
    gaps.ranges.Push({ key: key, start: start, finish: finish })
end sub

' Marks each library's items with the library they came from (the Plex section key, the Jellyfin or Emby library id), so a
' read that loses a library keeps exactly its items. One string shared by every item of the library.
sub NxStampLibraries(items as Object, ranges as Object)
    for each rg in ranges
        for i = rg.start to rg.finish - 1
            items[i].libraryKey = rg.key
        end for
    end for
end sub
