' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' SCAN GAPS (I-162, #393): what a scan could not read is no longer read as "nothing there".
'  - the pure parts (source/schedule/ScanGaps.brs): the header's words, what a failed part keeps from the saved library, the ledger
'    that decides how long it is kept, and the registry text;
'  - the scans (Plex and Jellyfin/Emby): an answer that is not a success, or a success with no list in it, is a failed read; a
'    failed show or library, and a list that ended short of the server's own total, are recorded as gaps with how many did come.
' The two Apple TV rules and the Android one are here: a short read counts as whole twice over only when something came; a
' list that reports N and sends 0 goes through the normal 3 reads and 24 hours and then counts as missing; a short read with a
' different count each time is held for 3 reads and 24 hours too, and is never missing when something came.
' Returns the failure count.

function NxRunScanGapTests() as Integer
    r = { pass: 0, fail: 0 }
    NxGapLineCases(r)
    NxGapMissingCases(r)
    NxGapMergeCases(r)
    NxGapLedgerCases(r)
    NxGapStoreCases(r)
    NxGapLedgerFileCases(r)
    NxGapCarryRuleCases(r)
    NxGapEmptyReadCases(r)
    NxGapSnapshotCases(r)
    NxGapMbScanCases(r)
    NxGapPlexScanCases(r)
    NxGapChoiceCases(r)
    NxGapCollectionCases(r)
    print "scan gaps: "; r.pass; " passed, "; r.fail; " failed"
    return r.fail
end function

' ── The header's words ──

sub NxGapLineCases(r as Object)
    NxCheck(r, "line: nothing missing is the plain line", NxMissingLine(36, NxMissingNone()), "GUIDE READY: 36 TITLES")
    NxCheck(r, "line: no count at all is the plain line", NxMissingLine(36, invalid), "GUIDE READY: 36 TITLES")
    NxCheck(r, "line: 2 shows", NxMissingLine(36, { shows: 2, libraries: 0, servers: 0 }), "GUIDE READY: 36 TITLES, 2 SHOWS MISSING")
    NxCheck(r, "line: 1 show", NxMissingLine(36, { shows: 1, libraries: 0, servers: 0 }), "GUIDE READY: 36 TITLES, 1 SHOW MISSING")
    NxCheck(r, "line: 1 library", NxMissingLine(36, { shows: 0, libraries: 1, servers: 0 }), "GUIDE READY: 36 TITLES, 1 LIBRARY MISSING")
    NxCheck(r, "line: 2 libraries", NxMissingLine(36, { shows: 0, libraries: 2, servers: 0 }), "GUIDE READY: 36 TITLES, 2 LIBRARIES MISSING")
    NxCheck(r, "line: 1 server", NxMissingLine(36, { shows: 0, libraries: 0, servers: 1 }), "GUIDE READY: 36 TITLES, 1 SERVER MISSING")
    NxCheck(r, "line: 12 shows and 1 library", NxMissingLine(36, { shows: 12, libraries: 1, servers: 0 }), "GUIDE READY: 36 TITLES, 12 SHOWS AND 1 LIBRARY MISSING")
    NxCheck(r, "line: all three", NxMissingLine(36, { shows: 2, libraries: 1, servers: 1 }), "GUIDE READY: 36 TITLES, 2 SHOWS, 1 LIBRARY AND 1 SERVER MISSING")
    NxCheck(r, "line: thousands are grouped", NxMissingLine(21093, { shows: 1200, libraries: 0, servers: 0 }), "GUIDE READY: 21,093 TITLES, 1,200 SHOWS MISSING")
    NxCheck(r, "line: shown 4 seconds when whole", NxReadyShowSecFor(NxMissingNone()).ToStr(), "4")
    NxCheck(r, "line: shown 10 seconds when something is missing", NxReadyShowSecFor({ shows: 1, libraries: 0, servers: 0 }).ToStr(), "10")
    NxCheck(r, "line: the header shows it", NxHeaderNote("", false, 5, 36, 36, 100&, 50&, { shows: 2, libraries: 0, servers: 0 }), "GUIDE READY: 36 TITLES, 2 SHOWS MISSING")
    NxCheck(r, "line: a short line stays on one line", NxHeaderNoteBroken("GUIDE READY: 36 TITLES, 2 SHOWS MISSING"), "GUIDE READY: 36 TITLES, 2 SHOWS MISSING")
    NxCheck(r, "line: a long one breaks after the comma", NxHeaderNoteBroken("GUIDE READY: 3,015 TITLES, 3 SHOWS AND 1 LIBRARY MISSING"), "GUIDE READY: 3,015 TITLES," + Chr(10) + "3 SHOWS AND 1 LIBRARY MISSING")
    NxCheck(r, "line: the longest one breaks too", NxHeaderNoteBroken("GUIDE READY: 21,093 TITLES, 1,200 SHOWS, 12 LIBRARIES AND 2 SERVERS MISSING"), "GUIDE READY: 21,093 TITLES," + Chr(10) + "1,200 SHOWS, 12 LIBRARIES AND 2 SERVERS MISSING")
    NxCheck(r, "line: the updating line is not broken", NxHeaderNoteBroken("UPDATING LIBRARY: 21,093 TITLES READ"), "UPDATING LIBRARY: 21,093 TITLES READ")
    ' How wide the lines are against the label: DM Mono Medium's advance is 600 of 1,000 units (its hmtx table, the same for every
    ' glyph the line uses), so 12 px at the label's 20 px, and the label is 640 px wide, 53 characters. The stick's screenshot of the
    ' longest realistic line measured the same 12 px a character.
    worst = NxHeaderNoteBroken(NxMissingLine(999999, { shows: 999999, libraries: 999, servers: 99 }))
    wl = worst.Split(Chr(10))
    NxCheck(r, "width: even an absurd count breaks in two lines", NxToStr(wl.Count()), "2")
    NxCheck(r, "width: and each line fits the 640 px label (12 px a character)", (Len(wl[0]) * 12 <= 640).ToStr() + " " + (Len(wl[1]) * 12 <= 640).ToStr(), "true true")
    real = NxHeaderNoteBroken(NxMissingLine(21093, { shows: 1200, libraries: 12, servers: 2 })).Split(Chr(10))
    NxCheck(r, "width: the longest line the guide really shows fits with room", (Len(real[1]) * 12 <= 600).ToStr(), "true")
    NxCheck(r, "width: a line kept whole ends before SETTINGS (x 1012) from the label at x 440", (440 + 44 * 12 <= 1012).ToStr(), "true")
    NxCheck(r, "width: 44 characters is the most it keeps whole, 45 breaks", (Instr(1, NxHeaderNoteBroken("GUIDE READY: 21,093 TITLES, 12 SHOWS MISSING"), Chr(10)) = 0).ToStr() + " " + (Instr(1, NxHeaderNoteBroken("GUIDE READY: 121,093 TITLES, 12 SHOWS MISSING"), Chr(10)) > 0).ToStr(), "true true")
    NxCheck(r, "line: and plain without it", NxHeaderNote("", false, 5, 36, 36, 100&, 50&), "GUIDE READY: 36 TITLES")
end sub

' ── What is counted as missing ──

sub NxGapMissingCases(r as Object)
    gaps = NxGapsNew()
    gaps.shows.Push({ serverKey: "a", showKey: "1", title: "A", loaded: 0, short: invalid })
    gaps.shows.Push({ serverKey: "a", showKey: "2", title: "B", loaded: 40, short: NxShortRead(40, 52) })
    gaps.libraries.Push({ serverKey: "a", key: "9", title: "Films", source: "movie", loaded: 0, short: invalid })
    gaps.libraries.Push({ serverKey: "a", key: "8", title: "More", source: "movie", loaded: 5, short: NxShortRead(5, 9) })
    NxGapsAddServer(gaps, "b")
    NxGapsAddServer(gaps, "b")
    miss = NxGapsMissing(gaps)
    NxCheck(r, "missing: only what sent nothing is counted", NxToStr(miss.shows) + " " + NxToStr(miss.libraries) + " " + NxToStr(miss.servers), "1 1 1")
    NxCheck(r, "missing: no gaps is empty", NxGapsIsEmpty(NxGapsNew()).ToStr(), "true")
    NxCheck(r, "missing: with gaps it is not", NxGapsIsEmpty(gaps).ToStr(), "false")
    sum = NxMissingSum(miss, miss)
    NxCheck(r, "missing: sum", NxToStr(sum.shows) + NxToStr(sum.servers), "22")
    NxCheck(r, "missing: none", NxMissingIsNone(NxMissingNone()).ToStr() + NxMissingIsNone(miss).ToStr() + NxMissingIsNone(invalid).ToStr(), "truefalsetrue")
    NxCheck(r, "short: the same pair", NxShortSame(NxShortRead(3, 9), NxShortRead(3, 9)).ToStr() + NxShortSame(NxShortRead(3, 9), NxShortRead(4, 9)).ToStr() + NxShortSame(invalid, NxShortRead(3, 9)).ToStr(), "truefalsefalse")
end sub

' ── What a failed part keeps from the saved library ──

function NxGapMovie(key as String) as Object
    return { ratingKey: key, type: "movie", librarySource: "movie", title: "Film " + key }
end function

function NxGapEp(key as String, show as String) as Object
    return { ratingKey: key, type: "episode", librarySource: "tv", showKey: show, title: "Show " + show }
end function

function NxGapKeys(items as Object) as String
    out = []
    for each it in items
        out.Push(NxToStr(it.ratingKey))
    end for
    return out.Join(",")
end function

sub NxGapMergeCases(r as Object)
    saved = [NxGapMovie("m1"), NxGapMovie("m2"), NxGapEp("e1", "A"), NxGapEp("e2", "A"), NxGapEp("e3", "B"), NxGapEp("e4", "B"), NxGapEp("e5", "C")]
    read = [NxGapMovie("m1"), NxGapMovie("m2"), NxGapEp("e1", "A"), NxGapEp("e2", "A")]

    ' A failed show keeps its saved episodes where they were; a show that is gone from the server is not a gap, so it goes.
    gaps = NxGapsNew()
    gaps.shows.Push({ serverKey: "s", showKey: "B", title: "B", loaded: 0, short: invalid })
    got = NxScanCarryMerge(saved, read, gaps)
    NxCheck(r, "merge: a failed show's saved episodes come back, a vanished show's do not", NxGapKeys(got.items), "m1,m2,e1,e2,e3,e4")
    NxCheck(r, "merge: it is not missing, the guide has it", NxToStr(NxGapsMissing(got.missing).shows), "0")

    ' Order: a kept title goes after the saved title before it that the read has.
    read2 = [NxGapMovie("m1"), NxGapEp("e1", "A"), NxGapEp("e2", "A"), NxGapEp("e5", "C")]
    saved2 = [NxGapMovie("m1"), NxGapEp("e1", "A"), NxGapEp("e3", "B"), NxGapEp("e2", "A"), NxGapEp("e5", "C")]
    got = NxScanCarryMerge(saved2, read2, gaps)
    NxCheck(r, "merge: a kept title keeps its place", NxGapKeys(got.items), "m1,e1,e3,e2,e5")
    saved3 = [NxGapEp("e3", "B"), NxGapMovie("m1")]
    got = NxScanCarryMerge(saved3, [NxGapMovie("m1")], gaps)
    NxCheck(r, "merge: one that was first stays first", NxGapKeys(got.items), "e3,m1")

    ' Nothing saved of a failed show: it is missing.
    got = NxScanCarryMerge([NxGapMovie("m1")], [NxGapMovie("m1")], gaps)
    NxCheck(r, "merge: nothing saved of it, it is missing", NxToStr(NxGapsMissing(got.missing).shows) + " " + NxGapKeys(got.items), "1 m1")

    ' A failed library keeps its saved items by the source they carry.
    gl = NxGapsNew()
    gl.libraries.Push({ serverKey: "s", key: "1", title: "Films", source: "movie", loaded: 0, short: invalid })
    got = NxScanCarryMerge(saved, [NxGapEp("e1", "A"), NxGapEp("e2", "A")], gl)
    NxCheck(r, "merge: a failed film library keeps the saved films", NxGapKeys(got.items), "m1,m2,e1,e2")
    NxCheck(r, "merge: and is not missing", NxToStr(NxGapsMissing(got.missing).libraries), "0")

    ' Two film libraries, one failing: a film deleted from the healthy one is not kept by mistake (matched by library key).
    k1 = NxGapMovie("m1")
    k1.libraryKey = "L1"
    k2 = NxGapMovie("m2")
    k2.libraryKey = "L2"
    k3 = NxGapMovie("m3")
    k3.libraryKey = "L2"
    gk = NxGapsNew()
    gk.libraries.Push({ serverKey: "s", key: "L1", title: "Films A", source: "movie", loaded: 0, short: invalid })
    got = NxScanCarryMerge([k1, k2, k3], [k2], gk)
    NxCheck(r, "merge: a failed library keeps its own saved items, not a healthy library's of the same source", NxGapKeys(got.items), "m1,m2")
    NxCheck(r, "merge: and is not missing", NxToStr(NxGapsMissing(got.missing).libraries), "0")
    ' A saved copy from before the key was stamped falls back to the source.
    got = NxScanCarryMerge([NxGapMovie("o1"), k2, k3], [k2], gk)
    NxCheck(r, "merge: an old saved item with no library key falls back to its source", NxGapKeys(got.items), "o1,m2")
    ' A failed library whose key matches nothing saved, with no old items: missing.
    gk2 = NxGapsNew()
    gk2.libraries.Push({ serverKey: "s", key: "L9", title: "Films Z", source: "movie", loaded: 0, short: invalid })
    got = NxScanCarryMerge([k1, k2], [k2], gk2)
    NxCheck(r, "merge: nothing saved of the failed library, it is missing", NxGapKeys(got.items) + " " + NxToStr(NxGapsMissing(got.missing).libraries), "m2 1")

    ' A down server keeps all it had.
    gs = NxGapsNew()
    NxGapsAddServer(gs, "s")
    got = NxScanCarryMerge(saved, [], gs)
    NxCheck(r, "merge: a server that could not be read keeps everything", NxGapKeys(got.items), "m1,m2,e1,e2,e3,e4,e5")
    NxCheck(r, "merge: and is not missing", NxToStr(NxGapsMissing(got.missing).servers), "0")
    got = NxScanCarryMerge([], [], gs)
    NxCheck(r, "merge: a down server with nothing saved is missing", NxToStr(NxGapsMissing(got.missing).servers), "1")

    ' Keys are case sensitive.
    gc = NxGapsNew()
    gc.shows.Push({ serverKey: "s", showKey: "b", title: "b", loaded: 0, short: invalid })
    got = NxScanCarryMerge([NxGapEp("x1", "B"), NxGapEp("x2", "b")], [], gc)
    NxCheck(r, "merge: show keys that differ in case are two shows", NxGapKeys(got.items), "x2")
end sub

' ── How long a gap is kept ──

function NxGapShowGap(key as String, loaded as Integer, short as Dynamic) as Object
    g = NxGapsNew()
    g.shows.Push({ serverKey: "s1", showKey: key, title: "Show " + key, loaded: loaded, short: short })
    return g
end function

function NxGapLibGap(key as String, loaded as Integer, short as Dynamic) as Object
    g = NxGapsNew()
    g.libraries.Push({ serverKey: "s1", key: key, title: "Lib " + key, source: "movie", loaded: loaded, short: short })
    return g
end function

sub NxGapLedgerCases(r as Object)
    t0 = 1800000000&
    hour = 3600&
    day = 86400&
    none = NxGapsNew()

    ' A show that fails three launches within minutes is still held (3 reads is not enough alone).
    s = NxLedgerCount(NxLedgerNew(), NxGapShowGap("1", 0, invalid), ["s1"], t0)
    NxCheck(r, "ledger: first failure is held", NxToStr(s.carried.shows.Count()) + NxToStr(s.capped.shows.Count()), "10")
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, invalid), ["s1"], t0 + 300&)
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, invalid), ["s1"], t0 + 600&)
    NxCheck(r, "ledger: three reads in ten minutes are still held", NxToStr(s.carried.shows.Count()) + NxToStr(s.capped.shows.Count()), "10")
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, invalid), ["s1"], t0 + 2 * hour)
    NxCheck(r, "ledger: four reads in two hours are still held", NxToStr(s.carried.shows.Count()) + NxToStr(s.capped.shows.Count()), "10")
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, invalid), ["s1"], t0 + day)
    NxCheck(r, "ledger: after 3 reads and 24 hours it is let go", NxToStr(s.carried.shows.Count()) + NxToStr(s.capped.shows.Count()), "01")
    NxCheck(r, "ledger: and counts as missing, it sent nothing", NxToStr(NxGapsMissing(s.capped).shows), "1")

    ' A day alone is not enough: two reads two days apart.
    s = NxLedgerCount(NxLedgerNew(), NxGapShowGap("1", 0, invalid), ["s1"], t0)
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, invalid), ["s1"], t0 + 2 * day)
    NxCheck(r, "ledger: two reads two days apart are still held", NxToStr(s.carried.shows.Count()), "1")

    ' A read that gets it leaves the ledger; a read of another server leaves it as it was.
    first = NxLedgerCount(NxLedgerNew(), NxGapShowGap("1", 0, invalid), ["s1"], t0)
    s = NxLedgerCount(first.ledger, none, ["s1"], t0 + hour)
    NxCheck(r, "ledger: a whole read of the server clears it", NxToStr(s.ledger.entries.Count()), "0")
    s = NxLedgerCount(first.ledger, none, ["s2"], t0 + hour)
    NxCheck(r, "ledger: a read of another server leaves it", NxToStr(s.ledger.entries.Count()), "1")
    ' A clock that went back does not count a day from the future.
    s = NxLedgerCount(first.ledger, NxGapShowGap("1", 0, invalid), ["s1"], t0 - 5 * day)
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, invalid), ["s1"], t0 - 5 * day + hour)
    NxCheck(r, "ledger: a clock set back starts the day again", NxToStr(s.carried.shows.Count()), "1")

    ' A down server counts in its own entry.
    gs = NxGapsNew()
    NxGapsAddServer(gs, "s1")
    s = NxLedgerCount(NxLedgerNew(), gs, ["s1"], t0)
    s = NxLedgerCount(s.ledger, gs, ["s1"], t0 + hour)
    s = NxLedgerCount(s.ledger, gs, ["s1"], t0 + 2 * hour)
    NxCheck(r, "ledger: a server down for 3 reads in 2 hours is still held", NxToStr(s.carried.servers.Count()), "1")
    s = NxLedgerCount(s.ledger, gs, ["s1"], t0 + day + hour)
    NxCheck(r, "ledger: a server down for a day and 3 reads is let go and missing", NxToStr(s.capped.servers.Count()) + NxToStr(NxGapsMissing(s.capped).servers), "11")

    ' Rule 1 (Apple TV): the same short read twice is whole only when something came.
    s = NxLedgerCount(NxLedgerNew(), NxGapShowGap("1", 40, NxShortRead(40, 52)), ["s1"], t0)
    NxCheck(r, "short: the first short read is held", NxToStr(s.carried.shows.Count()) + NxToStr(s.settled.shows.Count()), "10")
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 40, NxShortRead(40, 52)), ["s1"], t0 + hour)
    NxCheck(r, "short: the same again, with titles, is whole", NxToStr(s.carried.shows.Count()) + NxToStr(s.settled.shows.Count()), "01")
    s = NxLedgerCount(NxLedgerNew(), NxGapLibGap("9", 300, NxShortRead(300, 400)), ["s1"], t0)
    s = NxLedgerCount(s.ledger, NxGapLibGap("9", 300, NxShortRead(300, 400)), ["s1"], t0 + hour)
    NxCheck(r, "short: the same for a library", NxToStr(s.carried.libraries.Count()) + NxToStr(s.settled.libraries.Count()), "01")

    ' A show that reports N and sends none, the same way twice, is no whole read: 3 reads and 24 hours, then missing.
    s = NxLedgerCount(NxLedgerNew(), NxGapShowGap("1", 0, NxShortRead(0, 12)), ["s1"], t0)
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, NxShortRead(0, 12)), ["s1"], t0 + hour)
    NxCheck(r, "short: N reported and 0 sent twice is not settled, still held", NxToStr(s.carried.shows.Count()) + NxToStr(s.settled.shows.Count()) + NxToStr(s.capped.shows.Count()), "100")
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, NxShortRead(0, 12)), ["s1"], t0 + 2 * hour)
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 0, NxShortRead(0, 12)), ["s1"], t0 + day + hour)
    NxCheck(r, "short: a show, after 3 reads and 24 hours, is let go", NxToStr(s.carried.shows.Count()) + NxToStr(s.settled.shows.Count()) + NxToStr(s.capped.shows.Count()), "001")
    NxCheck(r, "short: and counts as missing", NxToStr(NxGapsMissing(s.capped).shows), "1")
    s = NxLedgerCount(NxLedgerNew(), NxGapLibGap("9", 0, NxShortRead(0, 120)), ["s1"], t0)
    s = NxLedgerCount(s.ledger, NxGapLibGap("9", 0, NxShortRead(0, 120)), ["s1"], t0 + hour)
    NxCheck(r, "short: a library that reports N and sends 0 twice is not settled", NxToStr(s.carried.libraries.Count()) + NxToStr(s.settled.libraries.Count()), "10")
    s = NxLedgerCount(s.ledger, NxGapLibGap("9", 0, NxShortRead(0, 120)), ["s1"], t0 + 2 * hour)
    s = NxLedgerCount(s.ledger, NxGapLibGap("9", 0, NxShortRead(0, 120)), ["s1"], t0 + day + hour)
    NxCheck(r, "short: a library, after 3 reads and 24 hours, is let go and missing", NxToStr(s.capped.libraries.Count()) + NxToStr(NxGapsMissing(s.capped).libraries), "11")

    ' Android's rule: a different count each time is held 3 reads and 24 hours, then taken as whole, never missing.
    s = NxLedgerCount(NxLedgerNew(), NxGapShowGap("1", 10, NxShortRead(10, 52)), ["s1"], t0)
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 11, NxShortRead(11, 52)), ["s1"], t0 + hour)
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 12, NxShortRead(12, 52)), ["s1"], t0 + 2 * hour)
    NxCheck(r, "short: a count that moves is held, not settled", NxToStr(s.carried.shows.Count()) + NxToStr(s.settled.shows.Count()), "10")
    s = NxLedgerCount(s.ledger, NxGapShowGap("1", 13, NxShortRead(13, 52)), ["s1"], t0 + day + hour)
    NxCheck(r, "short: after 3 reads and 24 hours it stops being held", NxToStr(s.carried.shows.Count()) + NxToStr(s.capped.shows.Count()), "01")
    NxCheck(r, "short: and is never called missing, titles came", NxToStr(NxGapsMissing(s.capped).shows), "0")
    s = NxLedgerCount(NxLedgerNew(), NxGapLibGap("9", 100, NxShortRead(100, 300)), ["s1"], t0)
    s = NxLedgerCount(s.ledger, NxGapLibGap("9", 120, NxShortRead(120, 300)), ["s1"], t0 + hour)
    s = NxLedgerCount(s.ledger, NxGapLibGap("9", 150, NxShortRead(150, 300)), ["s1"], t0 + day + hour)
    NxCheck(r, "short: a library with a moving count ends the same way", NxToStr(s.capped.libraries.Count()) + NxToStr(NxGapsMissing(s.capped).libraries), "10")
end sub

' ── The ledger's text, the hour between reads, and what a saved read with gaps is ──

sub NxGapStoreCases(r as Object)
    t0 = 1800000000&
    gaps = NxGapShowGap("1", 0, NxShortRead(0, 12))
    s = NxLedgerCount(NxLedgerNew(), gaps, ["s1"], t0)
    text = NxLedgerEncode(s.ledger)
    NxCheck(r, "store: a ledger with something in it has text", NxIsString(text).ToStr(), "true")
    back = NxLedgerDecode(text)
    NxCheck(r, "store: it reads back as it was", NxToStr(back.entries.Count()) + NxToStr(back.shorts.Count()), "11")
    NxCheck(r, "store: and counts on from it", NxToStr(NxLedgerCount(back, gaps, ["s1"], t0 + 3600&).carried.shows.Count()), "1")
    NxCheck(r, "store: nothing to keep is no text", NxToStr(NxLedgerEncode(NxLedgerNew()) = invalid), "true")
    NxCheck(r, "store: rubbish reads as empty", NxToStr(NxLedgerDecode("not json").entries.Count()) + NxToStr(NxLedgerDecode(invalid).entries.Count()) + NxToStr(NxLedgerDecode("{""entries"":5}").entries.Count()), "000")
    NxCheck(r, "store: an entry with a bad count is dropped", NxToStr(NxLedgerDecode("{""entries"":{""a"":{""count"":""x"",""firstSeen"":1}}}").entries.Count()), "0")
    NxCheck(r, "store: no file is an empty ledger", NxToStr(NxLedgerLoad("tmp:/nx-no-such-ledger.json").entries.Count()), "0")
    NxCheck(r, "hash: 8 hex digits of a whole 32 bits", NxHex8(4294967295&) + " " + NxHex8(255&) + " " + NxHex8(0&) + " " + NxHex8(305419896&), "ffffffff 000000ff 00000000 12345678")
    NxCheck(r, "hash: 16 digits, the same text the same, another text another", NxToStr(Len(NxHashText("S|a|1"))) + " " + (NxHashText("S|a|1") = NxHashText("S|a|1")).ToStr() + " " + (NxHashText("S|a|1") <> NxHashText("S|a|2")).ToStr(), "16 true true")
    ' The hour between reads of a server whose last read had gaps.
    NxCheck(r, "reread: a server with no gaps may be read at once", NxMayReadAgain({ savedAt: t0 }, t0 + 60&).ToStr(), "true")
    NxCheck(r, "reread: not within the hour of a read with gaps", NxMayReadAgain({ savedAt: t0, gapAt: t0 }, t0 + 3599&).ToStr(), "false")
    NxCheck(r, "reread: after the hour", NxMayReadAgain({ savedAt: t0, gapAt: t0 }, t0 + 3600&).ToStr(), "true")
    NxCheck(r, "reread: a clock set back does not hold it off", NxMayReadAgain({ savedAt: t0, gapAt: t0 }, t0 - 100&).ToStr(), "true")
    NxCheck(r, "reread: nothing saved", NxMayReadAgain(invalid, t0).ToStr(), "true")
    ' A saved read with gaps is not a whole saved library: it has no signature, so it is read again, except for the hour (and only
    ' where the server's library has not changed since: its signature then is the one saved beside the gap).
    sig = "plex:1=u1/c1"
    NxCheck(r, "fresh: a whole save under a day is fresh", NxSnapshotFresh({ signature: sig, savedAt: t0 }, sig, t0 + 600&).ToStr(), "true")
    gapEntry = { signature: invalid, gapSignature: sig, gapAt: t0, savedAt: t0 }
    NxCheck(r, "fresh: a save with gaps is fresh within the hour", NxSnapshotFresh(gapEntry, sig, t0 + 600&).ToStr(), "true")
    NxCheck(r, "fresh: and not after it", NxSnapshotFresh(gapEntry, sig, t0 + 3700&).ToStr(), "false")
    NxCheck(r, "fresh: nor when the server's library has changed", NxSnapshotFresh(gapEntry, "plex:1=u2/c2", t0 + 600&).ToStr(), "false")
    NxCheck(r, "fresh: a server with no signature (Jellyfin, Emby) is read at every load", NxSnapshotFresh(gapEntry, invalid, t0 + 600&).ToStr(), "false")
    NxCheck(r, "fresh: a save with no signature and no gap time is never fresh", NxSnapshotFresh({ signature: invalid, savedAt: t0 }, sig, t0 + 60&).ToStr(), "false")
end sub

' ── The ledger in a file, with a lot of failing shows ──

sub NxGapLedgerFileCases(r as Object)
    t0 = 1800000000&
    hour = 3600&
    day = 86400&
    path = NxLedgerPath("tmp:")
    DeleteFile(path)
    NxCheck(r, "file: the ledger is a file in cachefs, not a registry key", NxLedgerPath("cachefs:"), "cachefs:/nostalgex-scan-ledger.json")
    ' A thousand shows that never load: every read counts them, the file stays small, and they are let go after 3 reads and a day.
    gaps = NxGapsNew()
    for n = 1 to 1000
        gaps.shows.Push({ serverKey: "s1", showKey: "show" + n.ToStr(), title: "Show " + n.ToStr(), loaded: 0, short: invalid })
    end for
    times = [t0, t0 + hour, t0 + 2 * hour]
    carriedEach = ""
    for each t in times
        c = NxLedgerCount(NxLedgerLoad(path), gaps, ["s1"], t)
        carriedEach = carriedEach + NxToStr(c.carried.shows.Count()) + " "
        NxCheck(r, "file: a read is saved", NxLedgerSave(path, c.ledger).ToStr(), "true")
    end for
    NxCheck(r, "file: 1,000 failing shows are carried on each of the first 3 reads", carriedEach, "1000 1000 1000 ")
    size = Len(NxSnapshotReadFile(path))
    NxCheck(r, "file: and the file holds all of them in under 100 KB", (size > 0 and size < 100000).ToStr(), "true")
    c = NxLedgerCount(NxLedgerLoad(path), gaps, ["s1"], t0 + day + hour)
    NxCheck(r, "file: after a day and 3 reads they are let go (counted as missing, none carried)", NxToStr(c.carried.shows.Count()) + " " + NxToStr(c.capped.shows.Count()) + " " + NxToStr(NxGapsMissing(c.capped).shows), "0 1000 1000")
    NxCheck(r, "file: the ledger count grew across the saves", NxToStr(NxLedgerLoad(path).entries.Count()), "1000")
    ' The file lost (the system emptied cachefs): the count starts again, and nothing is let go for it.
    DeleteFile(path)
    c = NxLedgerCount(NxLedgerLoad(path), gaps, ["s1"], t0 + day + 2 * hour)
    NxCheck(r, "file: with the file gone every failing show is carried again, none dropped", NxToStr(c.carried.shows.Count()) + " " + NxToStr(c.capped.shows.Count()), "1000 0")
    ' A file that cannot be written: said, not thrown, and the load goes on with the count starting again.
    NxCheck(r, "file: a write that fails is reported", NxLedgerSave("tmp:/nx-no-such-dir/ledger.json", c.ledger).ToStr(), "false")
    ' Entries of servers the account no longer has go (they are the oldest and would crowd the cap); a server that is only switched
    ' off now is still in the account's list and keeps them.
    mixed = NxLedgerNew()
    for n = 1 to NxLedgerMaxEntries()
        mixed.entries["gone" + n.ToStr()] = { count: 1, firstSeen: 1000 + n, s: NxLedgerServerTag("oldserver") }
    end for
    mixed.shorts["goneshort"] = { count: 1, total: 2, s: NxLedgerServerTag("oldserver") }
    c = NxLedgerCount(mixed, gaps, ["s1"], t0 + 4 * hour)
    NxLedgerForgetServers(c.ledger, ["s1", "s2off"])
    NxCheck(r, "forget: a removed server's entries and short pairs go, the failing shows stay", NxToStr(c.ledger.entries.Count()) + " " + NxToStr(c.ledger.shorts.Count()), "1000 0")
    keepOff = NxLedgerNew()
    keepOff.entries["off1"] = { count: 2, firstSeen: t0, s: NxLedgerServerTag("s2off") }
    keepOff.shorts["off2"] = { count: 1, total: 4, s: NxLedgerServerTag("s2off") }
    keepOff.entries["gone1"] = { count: 2, firstSeen: t0, s: NxLedgerServerTag("oldserver") }
    NxLedgerForgetServers(keepOff, ["s1", "s2off"])
    NxCheck(r, "forget: a server switched off now keeps its entries", NxToStr(keepOff.entries.Count()) + " " + (keepOff.entries["off1"] <> invalid).ToStr() + " " + NxToStr(keepOff.shorts.Count()), "1 true 1")
    ' So new failing shows reach 3 reads and a day although 3,000 old entries were there.
    reads = NxLedgerNew()
    for n = 1 to NxLedgerMaxEntries()
        reads.entries["gone" + n.ToStr()] = { count: 1, firstSeen: 1000 + n, s: NxLedgerServerTag("oldserver") }
    end for
    for each t in [t0, t0 + hour, t0 + 2 * hour]
        c = NxLedgerCount(reads, gaps, ["s1"], t)
        NxLedgerForgetServers(c.ledger, ["s1"])
        NxLedgerSave(path, c.ledger)
        reads = NxLedgerLoad(path)
    end for
    c = NxLedgerCount(reads, gaps, ["s1"], t0 + day + hour)
    NxCheck(r, "forget: new failing shows reach their 3 reads past 3,000 old entries", NxToStr(c.capped.shows.Count()) + " " + NxToStr(c.carried.shows.Count()), "1000 0")
    NxLedgerSave(path, NxLedgerNew())
    ' A ledger past its cap keeps the oldest sightings (nearest to being let go); the rest start again.
    big = NxLedgerNew()
    for n = 1 to NxLedgerMaxEntries() + 500
        big.entries["h" + n.ToStr()] = { count: 1, firstSeen: 1000 + n, s: "t" }
    end for
    NxCheck(r, "file: past the cap a save keeps the cap", NxLedgerSave(path, big).ToStr() + " " + NxToStr(NxLedgerLoad(path).entries.Count()), "true " + NxToStr(NxLedgerMaxEntries()))
    back = NxLedgerLoad(path)
    NxCheck(r, "file: and they are the oldest", (back.entries["h1"] <> invalid).ToStr() + " " + (back.entries["h" + NxToStr(NxLedgerMaxEntries() + 500)] = invalid).ToStr(), "true true")
    ' Nothing left to count removes the file.
    NxLedgerSave(path, NxLedgerNew())
    NxCheck(r, "file: an empty ledger is no file", NxSnapshotReadFile(path), "")
    NxLedgerSave(path, c.ledger)
    NxClearScanLedger("tmp:")
    NxCheck(r, "file: signing out clears it", NxSnapshotReadFile(path), "")
end sub

' ── The carry: what is turned on now, memory, and a load that ends there ──

sub NxGapCarryRuleCases(r as Object)
    ' A title of a library turned off now is not carried, for a failed show, a failed library or a server that could not be read.
    a1 = NxGapMovie("a1")
    a1.libraryKey = "1"
    b1 = NxGapMovie("b1")
    b1.libraryKey = "2"
    off = { "srv::2": true }
    ctx = NxCarryContext("srv", off, [{ serverId: "srv", key: "1", type: "movie" }, { serverId: "srv", key: "2", type: "movie" }])
    gs = NxGapsNew()
    NxGapsAddServer(gs, "srv")
    got = NxScanCarryMerge([a1, b1], [], gs, ctx)
    NxCheck(r, "carry: a server that could not be read gives back only the libraries that are on", NxGapKeys(got.items), "a1")
    gl = NxGapsNew()
    gl.libraries.Push({ serverKey: "srv", key: "2", title: "Off", source: "movie", loaded: 0, short: invalid })
    got = NxScanCarryMerge([a1, b1], [a1], gl, ctx)
    NxCheck(r, "carry: a failed library that is off now keeps nothing", NxGapKeys(got.items), "a1")

    ' A title saved before the key was stamped cannot be placed in a library: with one off on the server it stands in for no server.
    old1 = NxGapMovie("o1")
    got = NxScanCarryMerge([old1, a1], [], gs, ctx)
    NxCheck(r, "carry: an old title (no key) is not carried for a server when a library of it is off", NxGapKeys(got.items), "a1")
    ctxNone = NxCarryContext("srv", {}, [{ serverId: "srv", key: "1", type: "movie" }])
    got = NxScanCarryMerge([old1, a1], [], gs, ctxNone)
    NxCheck(r, "carry: and is carried when nothing is off", NxGapKeys(got.items), "o1,a1")
    NxCheck(r, "carry: another server's libraries off do not count", NxToStr(NxCarryContext("srv", { "other::2": true }, []).anyOff), "false")

    ' Old music videos saved as movies must not stand in for a failed film library: with two movie libraries on the server
    ' (Plex files a Music Videos library as a movie one) an old title cannot be told from a film.
    oldMv = NxGapMovie("v1")
    gf = NxGapsNew()
    gf.libraries.Push({ serverKey: "srv", key: "1", title: "Films", source: "movie", loaded: 0, short: invalid })
    two = NxCarryContext("srv", {}, [{ serverId: "srv", key: "1", type: "movie" }, { serverId: "srv", key: "3", type: "movie" }])
    got = NxScanCarryMerge([old1, oldMv], [], gf, two)
    NxCheck(r, "carry: with two movie libraries an old title does not stand in for the failed one, which is missing", NxGapKeys(got.items) + " " + NxToStr(NxGapsMissing(got.missing).libraries), " 1")
    one = NxCarryContext("srv", {}, [{ serverId: "srv", key: "1", type: "movie" }])
    got = NxScanCarryMerge([old1], [], gf, one)
    NxCheck(r, "carry: with one movie library it does", NxGapKeys(got.items), "o1")
    mvOnly = NxGapMovie("v2")
    mvOnly.librarySource = "musicVideo"
    got = NxScanCarryMerge([mvOnly, old1], [], gf, one)
    NxCheck(r, "carry: a music video never stands in for a film library", NxGapKeys(got.items), "o1")
    tvTwo = NxCarryContext("srv", {}, [{ serverId: "srv", key: "5", type: "show" }, { serverId: "srv", key: "6", type: "show" }])
    gt = NxGapsNew()
    gt.libraries.Push({ serverKey: "srv", key: "5", title: "TV", source: "tv", loaded: 0, short: invalid })
    got = NxScanCarryMerge([NxGapEp("e1", "A")], [], gt, tvTwo)
    NxCheck(r, "carry: the same for two show libraries", NxGapKeys(got.items) + " " + NxToStr(NxGapsMissing(got.missing).libraries), " 1")
    ' A failed show keeps its old episodes whatever else is off (it was listed this time, so its library is on).
    gsh = NxGapsNew()
    gsh.shows.Push({ serverKey: "srv", showKey: "A", title: "A", loaded: 0, short: invalid })
    got = NxScanCarryMerge([NxGapEp("e1", "A")], [], gsh, ctx)
    NxCheck(r, "carry: a failed show's old episodes are kept", NxGapKeys(got.items), "e1")
    NxCheck(r, "carry: the libraries to count are the scan's, else the saved list", NxToStr(NxCarrySections([{ serverId: "x" }], [{ serverId: "y" }], "y").Count()) + NxToStr(NxCarrySections([{ serverId: "y", key: "1" }, { serverId: "x" }], [], "y").Count()), "12")

    ' Memory: the saved titles are loaded only where there is room beside the read.
    g = GetGlobalAA()
    g.nxMemLimitTest = 501760
    NxCheck(r, "memory: no reading lets it through", NxCarryRoomFor(-1, 20, 20000, 0).ToStr(), "true")
    NxCheck(r, "memory: room at 20% for 3,000 saved titles", NxCarryRoomFor(20, 20, 3000, 3000).ToStr(), "true")
    NxCheck(r, "memory: none at 76% for 20,000", NxCarryRoomFor(76, 20, 20000, 20000).ToStr(), "false")
    NxCheck(r, "memory: a small count at a high reading still has none", NxCarryRoomFor(93, 20, 100, 100).ToStr(), "false")
    g.nxMemLimitTest = invalid

    ' A failed server of several is carried and counted, so the load is not "incomplete" and the header line shows; a failure of the
    ' only server ends the load.
    NxCheck(r, "line: one of two servers failing does not make the load incomplete", NxFailedReadIncomplete(2).ToStr() + " " + NxFailedReadIncomplete(1).ToStr(), "false true")
    NxCheck(r, "line: so 1 SERVER MISSING can show", NxHeaderNote("", false, 5, 36, 36, 100&, 50&, { shows: 0, libraries: 0, servers: 1 }), "GUIDE READY: 36 TITLES, 1 SERVER MISSING")
    ' Nothing came and a server could not be read: a failed load, not an empty guide.
    NxCheck(r, "empty: no titles and a failed server is a failed load", NxReadFailedEmpty(0, 1).ToStr() + NxReadFailedEmpty(5, 1).ToStr() + NxReadFailedEmpty(0, 0).ToStr(), "truefalsefalse")
end sub

' ── Empty reads ──

sub NxGapEmptyReadCases(r as Object)
    ' A background refresh that finds nothing keeps a saved guide that has titles; a failed read always does; a rescan the viewer
    ' asked for, a switch of server and a change of libraries take an empty result as it is.
    NxCheck(r, "empty: a background read of nothing keeps the saved guide", NxKeepSavedOnEmpty(true, false, false, 0, 120).ToStr(), "true")
    NxCheck(r, "empty: a background read with titles replaces it", NxKeepSavedOnEmpty(true, false, false, 5, 120).ToStr(), "false")
    NxCheck(r, "empty: nothing saved, nothing to keep", NxKeepSavedOnEmpty(true, false, false, 0, 0).ToStr(), "false")
    NxCheck(r, "empty: a rescan takes the empty library", NxKeepSavedOnEmpty(true, false, true, 0, 120).ToStr(), "false")
    NxCheck(r, "empty: a rebuild (libraries turned off, server switched) takes it", NxKeepSavedOnEmpty(true, true, false, 0, 120).ToStr(), "false")
    NxCheck(r, "empty: a load that showed no saved guide takes it", NxKeepSavedOnEmpty(false, false, false, 0, 120).ToStr(), "false")
end sub

' ── Jellyfin and Emby ──

function NxGapFilm(id as String) as Object
    return { Id: id, Name: "Film " + id, Type: "Movie", RunTimeTicks: 36000000000&, ProductionYear: 1990, Genres: ["Drama"] }
end function

function NxGapSeries(id as String) as Object
    return { Id: id, Name: "Show " + id, Type: "Series", Genres: ["Comedy"] }
end function

function NxGapEpisode(id as String) as Object
    return { Id: id, Name: "Ep " + id, Type: "Episode", RunTimeTicks: 18000000000&, ParentIndexNumber: 1, IndexNumber: 1 }
end function

' A fetcher over a table of answers: `answers[parentId + ":" + start]` (the views under "views"); a key that is not there is a
' request that failed.
function NxGapFetcher(answers as Object) as Object
    return {
        answers: answers, auth: false,
        getJSON: function(path as String) as Dynamic
            if Instr(1, path, "/Views") > 0 or Instr(1, path, "/UserViews") > 0 then return m.answers["views"]
            parent = NxGapParam(path, "ParentId=")
            start = NxGapParam(path, "StartIndex=")
            return m.answers[parent + ":" + start]
        end function,
        getMany: function(paths as Object) as Object
            out = []
            for each p in paths
                out.Push(m.getJSON(p))
            end for
            return out
        end function
    }
end function

function NxGapParam(path as String, name as String) as String
    at = Instr(1, path, name)
    if at = 0 then return ""
    at = at + Len(name)
    out = ""
    while at <= Len(path) and Mid(path, at, 1) <> "&"
        out = out + Mid(path, at, 1)
        at = at + 1
    end while
    return out
end function

function NxGapPage(rows as Object, total as Integer) as Object
    return { Items: rows, TotalRecordCount: total }
end function

function NxGapViews(views as Object) as Object
    return { Items: views, TotalRecordCount: views.Count() }
end function

' The answers of one test server: two films, two shows (two episodes, one).
function NxGapAnswers() as Object
    ans = {}
    ans["views"] = NxGapViews([{ Id: "L1", Name: "Films", CollectionType: "movies" }, { Id: "L2", Name: "Shows", CollectionType: "tvshows" }])
    ans["L1:0"] = NxGapPage([NxGapFilm("f1"), NxGapFilm("f2")], 2)
    ans["L2:0"] = NxGapPage([NxGapSeries("s1"), NxGapSeries("s2")], 2)
    ans["s1:0"] = NxGapPage([NxGapEpisode("a1"), NxGapEpisode("a2")], 2)
    ans["s2:0"] = NxGapPage([NxGapEpisode("b1")], 1)
    return ans
end function

' The scan of `ans`, with the gaps it recorded: { items, gaps }.
function NxGapScanMb(ans as Object, serverId = "srv" as String, serverIndex = 0 as Integer) as Object
    NxScanGapsReset()
    items = NxMbScanServer(NxGapFetcher(ans), "emby", "u1", serverIndex, invalid, false, invalid, serverId)
    return { items: items, gaps: NxScanGapsNow() }
end function

sub NxGapMbScanCases(r as Object)
    NxScanSkipsReset()
    NxScanCapSet(0)

    ' The library list: a JSON error answer (a 500 as a proxy or an old server sends it), a success with no list in it, and one
    ' that is not a list are failed reads. A real, empty list is a server with no libraries.
    NxCheck(r, "mb views: an error body is a failed read", NxToStr(NxMbScanServer(NxGapFetcher({ views: { error: "Internal Server Error", status: 500 } }), "emby", "u1", 0) = invalid), "true")
    NxCheck(r, "mb views: a body that is not a list is a failed read", NxToStr(NxMbScanServer(NxGapFetcher({ views: { Items: "none" } }), "emby", "u1", 0) = invalid), "true")
    NxCheck(r, "mb views: a request that failed is a failed read", NxToStr(NxMbScanServer(NxGapFetcher({ views: invalid }), "emby", "u1", 0) = invalid), "true")
    got = NxMbScanServer(NxGapFetcher({ views: NxGapViews([]) }), "emby", "u1", 0)
    NxCheck(r, "mb views: an empty list is a server with no libraries", NxToStr(type(got)) + NxToStr(got.Count()), "roArray0")

    ' A whole read has no gaps.
    s = NxGapScanMb(NxGapAnswers())
    NxCheck(r, "mb: a whole read has all its titles and no gap", NxToStr(s.items.Count()) + " " + NxToStr(NxGapsIsEmpty(s.gaps)), "5 true")
    NxCheck(r, "mb: the scan notes where each library's titles are, and leaves the titles as they are", NxToStr(s.gaps.ranges.Count()) + " " + s.gaps.ranges[0].key + NxToStr(s.gaps.ranges[0].start) + NxToStr(s.gaps.ranges[0].finish) + " " + s.gaps.ranges[1].key + NxToStr(s.gaps.ranges[1].start) + NxToStr(s.gaps.ranges[1].finish) + " " + NxToStr(s.items[0].libraryKey = invalid), "2 L102 L225 true")
    NxStampLibraries(s.items, s.gaps.ranges)
    NxCheck(r, "mb: every title then says which library it came from", s.items[0].libraryKey + " " + s.items[4].libraryKey, "L1 L2")

    ' A show whose episode list never came: a show gap, the others read.
    ans = NxGapAnswers()
    ans.Delete("s2:0")
    s = NxGapScanMb(ans)
    NxCheck(r, "mb show: the others are read", NxToStr(s.items.Count()), "4")
    NxCheck(r, "mb show: a failed show is a gap with nothing loaded", NxToStr(s.gaps.shows.Count()) + " " + NxToStr(s.gaps.shows[0].showKey) + " " + NxToStr(s.gaps.shows[0].loaded) + " " + NxToStr(s.gaps.shows[0].serverKey), "1 s2 0 srv")
    ans["s2:0"] = { error: "boom" }
    s = NxGapScanMb(ans)
    NxCheck(r, "mb show: an answer with no list is a failed show, not a show with no episodes", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.shows.Count()), "4 1")
    ' A show that is really empty is not a gap.
    ans["s2:0"] = NxGapPage([], 0)
    s = NxGapScanMb(ans)
    NxCheck(r, "mb show: a show with no episodes is no gap", NxToStr(s.items.Count()) + " " + NxToStr(NxGapsIsEmpty(s.gaps)), "4 true")
    ' A show whose list ends short of its total: a gap with what came.
    ans["s2:0"] = NxGapPage([NxGapEpisode("b1")], 3)
    ans["s2:1"] = NxGapPage([], 3)
    s = NxGapScanMb(ans)
    NxCheck(r, "mb show: a short list keeps what came and says how short", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.shows.Count()) + " " + NxToStr(s.gaps.shows[0].loaded) + " " + NxToStr(s.gaps.shows[0].short.count) + "/" + NxToStr(s.gaps.shows[0].short.total), "5 1 1 1/3")
    NxCheck(r, "mb show: it is not missing, something came", NxToStr(NxGapsMissing(s.gaps).shows), "0")
    ' Reports titles and sends none: a gap with 0 loaded.
    ans["s2:0"] = NxGapPage([], 3)
    s = NxGapScanMb(ans)
    NxCheck(r, "mb show: N reported and none sent is a gap with 0 loaded", NxToStr(s.gaps.shows.Count()) + " " + NxToStr(s.gaps.shows[0].loaded) + " " + NxToStr(s.gaps.shows[0].short.total), "1 0 3")
    NxCheck(r, "mb show: and it is missing", NxToStr(NxGapsMissing(s.gaps).shows), "1")
    ' A later page of the show's list that failed keeps the first.
    big = []
    for i = 1 to 200
        big.Push(NxGapEpisode("c" + i.ToStr()))
    end for
    ans["s2:0"] = NxGapPage(big, 250)
    s = NxGapScanMb(ans)
    NxCheck(r, "mb show: a later page that failed keeps the first", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.shows.Count()) + " " + NxToStr(s.gaps.shows[0].loaded), "204 1 200")

    ' The film library: a first page that failed, one with no list, an empty library, a short list, a later page that failed.
    ans = NxGapAnswers()
    ans.Delete("L1:0")
    s = NxGapScanMb(ans)
    NxCheck(r, "mb films: a failed first page is a library gap, the rest is read", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()) + " " + NxToStr(s.gaps.libraries[0].loaded) + " " + s.gaps.libraries[0].source + " " + s.gaps.libraries[0].key, "3 1 0 movie L1")
    ans["L1:0"] = { error: "boom" }
    s = NxGapScanMb(ans)
    NxCheck(r, "mb films: an answer with no list is a failed library", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()), "3 1")
    ans["L1:0"] = NxGapPage([], 0)
    s = NxGapScanMb(ans)
    NxCheck(r, "mb films: a library with no films is no gap", NxToStr(s.items.Count()) + " " + NxToStr(NxGapsIsEmpty(s.gaps)), "3 true")
    ans["L1:0"] = NxGapPage([NxGapFilm("f1"), NxGapFilm("f2")], 5)
    ans["L1:2"] = NxGapPage([], 5)
    s = NxGapScanMb(ans)
    NxCheck(r, "mb films: a list that ends short is a library gap with the count", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()) + " " + NxToStr(s.gaps.libraries[0].loaded) + " " + NxToStr(s.gaps.libraries[0].short.count) + "/" + NxToStr(s.gaps.libraries[0].short.total), "5 1 2 2/5")
    many = []
    for i = 1 to 200
        many.Push(NxGapFilm("g" + i.ToStr()))
    end for
    ans["L1:0"] = NxGapPage(many, 450)
    ans.Delete("L1:200")
    s = NxGapScanMb(ans)
    NxCheck(r, "mb films: a later page that failed keeps the first and is a gap", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()) + " " + NxToStr(s.gaps.libraries[0].loaded), "203 1 200")

    ' The show list itself failing: the library is a gap, the other library is read.
    ans = NxGapAnswers()
    ans.Delete("L2:0")
    s = NxGapScanMb(ans)
    NxCheck(r, "mb tv: a failed show list is a library gap with source tv", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()) + " " + s.gaps.libraries[0].source + " " + NxToStr(s.gaps.libraries[0].loaded), "2 1 tv 0")

    ' A server with no id still names its gaps.
    s = NxGapScanMb(ans, "", 3)
    NxCheck(r, "mb: a server with no id is named by its place", s.gaps.libraries[0].serverKey, "s3")
end sub

' ── Plex ──

' A Plex net: `routes` is a list of { has, answer } tried in order on the url; an answer is { code, json }.
function NxGapPlexNet(routes as Object) as Object
    return {
        routes: routes,
        get: function(url as String) as Object
            for each rt in m.routes
                if Instr(1, url, rt.has) > 0 then return rt.answer
            end for
            return { code: 404, json: invalid }
        end function
    }
end function

function NxGapPlexOk(mc as Object) as Object
    return { code: 200, json: { MediaContainer: mc } }
end function

function NxGapPlexFilm(i as Integer) as Object
    return { ratingKey: "m" + i.ToStr(), title: "Film " + i.ToStr(), duration: 6000000, year: 1990, Genre: [{ tag: "Drama" }], Media: [{ container: "mkv", videoCodec: "h264", audioCodec: "aac", Part: [{ key: "/p" }] }] }
end function

' The scan of a net, with the gaps it recorded: { items, gaps }.
function NxGapScanPlex(routes as Object) as Object
    g = GetGlobalAA()
    server = { machineIdentifier: "srv", uri: "http://fake", lanUri: "", accessToken: "t", name: "Fake" }
    g.nxPlexTestNet = NxGapPlexNet(routes)
    NxScanGapsReset()
    NxScanCapSet(0)
    items = NxPlexScanServer(server, 0)
    return { items: items, gaps: NxScanGapsNow() }
end function

sub NxGapPlexScanCases(r as Object)
    g = GetGlobalAA()
    sec1 = { key: "1", title: "Movies", type: "movie" }
    sec2 = { key: "2", title: "TV Shows", type: "show" }
    g.nxMemPercentTest = 10
    g.nxScanMemBase = invalid

    ' The section list.
    s = NxGapScanPlex([{ has: "/library/sections", answer: { code: 500, json: { error: "Internal Server Error" } } }])
    NxCheck(r, "plex sections: a 500 with a JSON body is a failed read", NxToStr(s.items = invalid), "true")
    s = NxGapScanPlex([{ has: "/library/sections", answer: NxGapPlexOk({ size: 3 }) }])
    NxCheck(r, "plex sections: a success with no list, when it says it holds some, is a failed read", NxToStr(s.items = invalid), "true")
    s = NxGapScanPlex([{ has: "/library/sections", answer: NxGapPlexOk({ foo: 1 }) }])
    NxCheck(r, "plex sections: a success with nothing in it at all is a failed read", NxToStr(s.items = invalid), "true")
    s = NxGapScanPlex([{ has: "/library/sections", answer: NxGapPlexOk({ size: 0 }) }])
    NxCheck(r, "plex sections: a server with no libraries says size 0, which is a real empty list", NxToStr(type(s.items)) + NxToStr(s.items.Count()), "roArray0")

    ' A film section: a first page that failed, one with no list, an empty section (size 0), a short list.
    films = []
    for i = 0 to 4
        films.Push(NxGapPlexFilm(i))
    end for
    listed = { has: "/library/sections", answer: NxGapPlexOk({ Directory: [sec1] }) }
    s = NxGapScanPlex([{ has: "/all?", answer: { code: 500, json: invalid } }, listed])
    NxCheck(r, "plex films: a failed section is a library gap with nothing loaded", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()) + " " + NxToStr(s.gaps.libraries[0].loaded) + " " + s.gaps.libraries[0].source + " " + s.gaps.libraries[0].serverKey, "0 1 0 movie srv")
    s = NxGapScanPlex([{ has: "/all?", answer: NxGapPlexOk({ size: 4, totalSize: 4 }) }, listed])
    NxCheck(r, "plex films: a page with no list when it says it holds some is a failed section", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()) + " " + NxToStr(s.gaps.libraries[0].loaded), "0 1 0")
    s = NxGapScanPlex([{ has: "/all?", answer: NxGapPlexOk({ size: 0, totalSize: 0 }) }, listed])
    NxCheck(r, "plex films: an empty section (size 0, no list) is no gap", NxToStr(s.items.Count()) + " " + NxToStr(NxGapsIsEmpty(s.gaps)), "0 true")
    s = NxGapScanPlex([{ has: "/all?", answer: NxGapPlexOk({ size: 5, totalSize: 5, Metadata: films }) }, listed])
    NxCheck(r, "plex films: a whole section has no gap", NxToStr(s.items.Count()) + " " + NxToStr(NxGapsIsEmpty(s.gaps)), "5 true")
    NxStampLibraries(s.items, s.gaps.ranges)
    NxCheck(r, "plex films: every title says which section it came from", s.items[0].libraryKey + " " + s.items[4].libraryKey, "1 1")
    s = NxGapScanPlex([{ has: "Container-Start=300", answer: NxGapPlexOk({ size: 0, totalSize: 9 }) }, { has: "/all?", answer: NxGapPlexOk({ size: 5, totalSize: 9, Metadata: films }) }, listed])
    NxCheck(r, "plex films: a list that ends short is kept and is a gap with the count", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()) + " " + NxToStr(s.gaps.libraries[0].loaded) + " " + NxToStr(s.gaps.libraries[0].short.count) + "/" + NxToStr(s.gaps.libraries[0].short.total), "5 1 5 5/9")

    ' A show section: a failed show (after its own tries), a show with no list in its answer, a show with size 0, the list failing.
    shows = [{ ratingKey: "s1", title: "Show 1", Genre: [{ tag: "Comedy" }] }, { ratingKey: "s2", title: "Show 2", Genre: [{ tag: "Comedy" }] }]
    eps1 = [{ ratingKey: "e1", title: "Ep 1", duration: 1500000, Media: [{ container: "mkv", videoCodec: "h264", audioCodec: "aac", Part: [{ key: "/p" }] }] }]
    one = { has: "/library/metadata/s1/allLeaves", answer: NxGapPlexOk({ size: 1, Metadata: eps1 }) }
    list = { has: "/library/sections/2/all?", answer: NxGapPlexOk({ size: 2, totalSize: 2, Metadata: shows }) }
    tv = { has: "/library/sections", answer: NxGapPlexOk({ Directory: [sec2] }) }
    s = NxGapScanPlex([one, { has: "/library/metadata/s2/allLeaves", answer: { code: 500, json: invalid } }, list, tv])
    NxCheck(r, "plex tv: a show that failed is a show gap, the other is read", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.shows.Count()) + " " + NxToStr(s.gaps.shows[0].showKey) + " " + NxToStr(s.gaps.shows[0].loaded) + " " + s.gaps.shows[0].serverKey, "1 1 s2 0 srv")
    s = NxGapScanPlex([one, { has: "/library/metadata/s2/allLeaves", answer: NxGapPlexOk({ size: 4 }) }, list, tv])
    NxCheck(r, "plex tv: an answer with no list for a show that has episodes is a failed show", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.shows.Count()), "1 1")
    s = NxGapScanPlex([one, { has: "/library/metadata/s2/allLeaves", answer: NxGapPlexOk({ size: 0 }) }, list, tv])
    NxCheck(r, "plex tv: a show with size 0 is a show with no episodes, no gap", NxToStr(s.items.Count()) + " " + NxToStr(NxGapsIsEmpty(s.gaps)), "1 true")
    s = NxGapScanPlex([{ has: "/library/sections/2/all?", answer: { code: 500, json: invalid } }, tv])
    NxCheck(r, "plex tv: a failed show list is a library gap with source tv", NxToStr(s.items.Count()) + " " + NxToStr(s.gaps.libraries.Count()) + " " + s.gaps.libraries[0].source, "0 1 tv")

    g.nxPlexTestNet = invalid
end sub

' ── The saved library through a read with gaps ──

sub NxGapSnapshotCases(r as Object)
    t0 = 1800000000&
    dir = "tmp:/nx-scan-gaps-test"
    NxSnapshotClear(dir)
    meta = NxSnapshotReadMeta(dir)
    saved = []
    for n = 1 to 6
        saved.Push({ title: "Ep " + n.ToStr(), ratingKey: "e" + n.ToStr(), type: "episode", librarySource: "tv", showKey: "B", serverIndex: 0 })
    end for
    saved.Push({ title: "Film", ratingKey: "m1", type: "movie", librarySource: "movie", serverIndex: 0 })
    NxSnapshotSaveServer(dir, meta, "srv", saved, 0, [], "sig", t0)
    NxCheck(r, "snapshot: a whole save has no gap marks", (meta.servers["srv"].gapAt = invalid).ToStr(), "true")

    ' A rescan that read the film but not show B: nothing is deleted before the save, and the save keeps B's saved episodes.
    meta = NxSnapshotReadMeta(dir)
    before = NxSnapshotLoadServer(dir, meta, "srv", 0)
    NxCheck(r, "snapshot: until a read is saved the old copy is all there", NxToStr(before.items.Count()), "7")
    gaps = NxGapsNew()
    gaps.shows.Push({ serverKey: "srv", showKey: "B", title: "B", loaded: 0, short: invalid })
    read = [{ title: "Film", ratingKey: "m1", type: "movie", librarySource: "movie", serverIndex: 0 }]
    merged = NxScanCarryMerge(before.items, read, gaps)
    extra = { gapAt: t0 + 100&, gapSignature: "sig", missing: NxGapsMissing(merged.missing) }
    rec = { index: 0, key: "srv", signature: invalid, collections: [], skipped: 0, cutRead: 0, cutOf: 0, extra: extra }
    NxCheck(r, "snapshot: saved", NxSnapshotSaveScan(dir, meta, rec, merged.items, t0 + 100&), "saved")
    after = NxSnapshotLoadServer(dir, NxSnapshotReadMeta(dir), "srv", 0)
    NxCheck(r, "snapshot: the carried episodes are saved with the read", NxToStr(after.items.Count()), "7")
    NxCheck(r, "snapshot: with no signature, the time of the read and what is missing", (after.entry.signature = invalid).ToStr() + " " + (after.entry.gapAt = t0 + 100&).ToStr() + " " + NxToStr(after.entry.missing.shows), "true true 0")
    carried = NxGapExtraOf(after.entry)
    NxCheck(r, "snapshot: a load from it carries the marks on", NxToStr(carried.gapSignature) + " " + NxToStr(NxMissingIsNone(NxMissingOf(carried.missing))), "sig true")
    NxCheck(r, "snapshot: and is used for the hour only", NxSnapshotFresh(after.entry, "sig", t0 + 200&).ToStr() + NxSnapshotFresh(after.entry, "sig", t0 + 100& + 3600&).ToStr(), "truefalse")
    ' A background read that found nothing leaves the saved copy but notes the read: Plex is then read again after the hour, not at
    ' every launch.
    NxSnapshotMarkRead(dir, NxSnapshotReadMeta(dir), "srv", "sig2", t0 + 5000&)
    marked = NxSnapshotReadMeta(dir).servers["srv"]
    NxCheck(r, "snapshot: a read that found nothing notes the time and signature on the saved copy", (marked.gapAt = t0 + 5000&).ToStr() + " " + marked.gapSignature, "true sig2")
    NxCheck(r, "snapshot: it is not read again within the hour", NxSnapshotFresh(marked, "sig2", t0 + 6000&).ToStr(), "true")
    NxCheck(r, "snapshot: but is after it", NxSnapshotFresh(marked, "sig2", t0 + 5000& + 3600&).ToStr(), "false")
    NxCheck(r, "snapshot: and the titles are all still there", NxToStr(NxSnapshotLoadServer(dir, NxSnapshotReadMeta(dir), "srv", 0).items.Count()), "7")
    NxSnapshotMarkRead(dir, NxSnapshotReadMeta(dir), "nobody", "x", t0)
    NxCheck(r, "snapshot: a server that is not saved is left alone", (NxSnapshotReadMeta(dir).servers["nobody"] = invalid).ToStr(), "true")
    ' The carry had no room (memory tight, no guide on screen): the guide builds from the read, but the saved copy is not written
    ' over, and is still read again after the hour.
    g = GetGlobalAA()
    g.nxMemLimitTest = 501760
    NxCheck(r, "keep: at 91% the carry of 7 saved titles has no room", NxCarryRoomFor(91, 20, 7, 7).ToStr(), "false")
    g.nxMemLimitTest = invalid
    NxSnapshotClear(dir)
    meta = NxSnapshotReadMeta(dir)
    NxSnapshotSaveServer(dir, meta, "srv", saved, 0, [], "sig", t0)
    lesser = [{ title: "Film", ratingKey: "m1", type: "movie", librarySource: "movie", serverIndex: 0 }]
    scan = [{ index: 0, key: "srv", signature: "sig", collections: [], skipped: 0, cutRead: 0, cutOf: 0, extra: invalid }]
    meta = NxSnapshotReadMeta(dir)
    NxSnapshotSaveScanned(dir, meta, scan, lesser, t0 + 100&, { srv: true })
    kept = NxSnapshotReadMeta(dir)
    NxCheck(r, "keep: the saved copy still has all its titles", NxToStr(NxSnapshotLoadServer(dir, kept, "srv", 0).items.Count()) + " " + NxToStr(kept.servers["srv"].count), "7 7")
    NxCheck(r, "keep: it is read again after the hour, not before", NxSnapshotFresh(kept.servers["srv"], "sig", t0 + 600&).ToStr() + NxSnapshotFresh(kept.servers["srv"], "sig", t0 + 100& + 3600&).ToStr(), "truefalse")
    NxCheck(r, "keep: two hours on it is not fresh either", NxSnapshotFresh(kept.servers["srv"], "sig", t0 + 100& + 7200&).ToStr(), "false")
    ' If the library is written back from memory later (cachefs emptied), a kept-copy server's record has no signature, so the
    ' copy without the failing show is not trusted: it is read again at the next launch. The real one only goes to the read note.
    rec2 = { index: 0, key: "srv", signature: "sig", collections: [], skipped: 0, cutRead: 0, cutOf: 0, extra: invalid }
    NxMarkKeepCopy(rec2)
    NxCheck(r, "keep: the record's own signature is cleared, the real one kept for the read note", (rec2.signature = invalid).ToStr() + " " + rec2.readSignature, "true sig")
    NxSnapshotClear(dir)
    meta = NxSnapshotReadMeta(dir)
    NxSnapshotSaveServer(dir, meta, rec2.key, lesser, 0, rec2.collections, rec2.signature, t0 + 100&)
    again = NxSnapshotReadMeta(dir).servers["srv"]
    NxCheck(r, "keep: a library written back from memory is not trusted for the day", NxSnapshotFresh(again, "sig", t0 + 200&).ToStr(), "false")
    NxSnapshotClear(dir)
    meta = NxSnapshotReadMeta(dir)
    NxSnapshotSaveServer(dir, meta, "srv", saved, 0, [], "sig", t0)
    meta = NxSnapshotReadMeta(dir)
    NxSnapshotSaveScanned(dir, meta, [rec2], lesser, t0 + 100&, { srv: true })
    NxCheck(r, "keep: the read note still carries the real signature", NxToStr(NxSnapshotReadMeta(dir).servers["srv"].gapSignature) + " " + NxSnapshotFresh(NxSnapshotReadMeta(dir).servers["srv"], "sig", t0 + 600&).ToStr(), "sig true")
    meta = NxSnapshotReadMeta(dir)
    NxSnapshotSaveScanned(dir, meta, scan, lesser, t0 + 100&, {})
    NxCheck(r, "keep: without it the lesser read is saved over the copy", NxToStr(NxSnapshotReadMeta(dir).servers["srv"].count), "1")
    NxSnapshotClear(dir)
end sub

' ── A library switch the guide has not caught up with ──
' The mark (source/util/LibrarySections.brs) and the rules a read follows (ScanGaps.brs). The rest of the rule is in
' LibraryTask.brs, where a stopped read, one that got nothing and one that failed whole keep the guide and the mark, and a
' read that got titles saves its own guide even with a library failing: checked on the stick (open).

sub NxGapChoiceCases(r as Object)
    reg = NxFakeRegistry()
    t0 = 1800000000&
    NxCheck(r, "choice: no mark to begin with", NxToStr(NxLibraryChoiceMark(reg) <> invalid), "false")
    NxCheck(r, "choice: no mark is not owed", NxToStr(NxLibraryChoiceOwed(NxLibraryChoiceMark(reg), t0, 3600)), "false")
    NxNoteLibraryChoiceChanged(reg, t0)
    mark = NxLibraryChoiceMark(reg)
    NxCheck(r, "choice: a switch leaves a mark", NxToStr(mark.at) + "/" + NxToStr(mark.tried), "1800000000/0")
    NxCheck(r, "choice: owed at once, never tried", NxToStr(NxLibraryChoiceOwed(mark, t0, 3600)), "true")
    ' Survives what the registry does: text in, text out.
    NxCheck(r, "choice: kept as text", reg.Read("libraryChoiceOwed"), FormatJson({ at: t0, tried: 0 }))
    NxNoteLibraryChoiceTried(reg, t0 + 5&)
    mark = NxLibraryChoiceMark(reg)
    NxCheck(r, "choice: a try keeps when it was switched", NxToStr(mark.at) + "/" + NxToStr(mark.tried), "1800000000/1800000005")
    NxCheck(r, "choice: not owed right after a try", NxToStr(NxLibraryChoiceOwed(mark, t0 + 6&, 3600)), "false")
    NxCheck(r, "choice: not owed 59 minutes after", NxToStr(NxLibraryChoiceOwed(mark, t0 + 5& + 3599&, 3600)), "false")
    NxCheck(r, "choice: owed an hour after the try", NxToStr(NxLibraryChoiceOwed(mark, t0 + 5& + 3600&, 3600)), "true")
    ' A switch made while a read runs is not cleared by that read.
    NxNoteLibraryChoiceChanged(reg, t0 + 100&)
    NxClearLibraryChoiceIf(reg, t0)
    NxCheck(r, "choice: a newer switch stays when the read that began before it finishes", NxToStr(NxLibraryChoiceMark(reg) <> invalid), "true")
    NxCheck(r, "choice: and is owed again, never tried", NxToStr(NxLibraryChoiceOwed(NxLibraryChoiceMark(reg), t0 + 101&, 3600)), "true")
    NxClearLibraryChoiceIf(reg, t0 + 100&)
    NxCheck(r, "choice: the read that began with the mark clears it", NxToStr(NxLibraryChoiceMark(reg) <> invalid), "false")
    NxNoteLibraryChoiceTried(reg, t0)
    NxCheck(r, "choice: a try with no mark leaves none", reg.Read("libraryChoiceOwed"), "")
    reg.Write("libraryChoiceOwed", "not json")
    NxCheck(r, "choice: a damaged mark is no mark", NxToStr(NxLibraryChoiceMark(reg) <> invalid), "false")
    ' A sign-in starts again.
    NxNoteLibraryChoiceChanged(reg, t0)
    NxResetLibraryChoices(reg, invalid)
    NxCheck(r, "choice: a new sign-in forgets the mark", reg.Read("libraryChoiceOwed"), "")

    ' What a saved library gives while the mark is set: the libraries that are off taken out, by server.
    off = { "srv::7": true, "other::7": true }
    saved = [
        { ratingKey: "a", libraryKey: "7" },
        { ratingKey: "b", libraryKey: "8" },
        { ratingKey: "c" },
        { ratingKey: "d", libraryKey: "7" },
    ]
    kept = NxFilterLibrariesOn(saved, "srv", off)
    names = []
    for each it in kept
        names.Push(it.ratingKey)
    end for
    NxCheck(r, "filter: the library that is off goes, the others and a title with no key stay", names.Join(","), "b,c")
    NxCheck(r, "filter: nothing off for this server gives the list as it is", NxToStr(NxFilterLibrariesOn(saved, "third", off).Count()), "4")
    NxCheck(r, "filter: nothing off at all gives the list as it is", NxToStr(NxFilterLibrariesOn(saved, "srv", {}).Count()), "4")
    NxCheck(r, "filter: the saved list is not changed", NxToStr(saved.Count()), "4")

    ' When a read that began with the mark clears it: (servers read, servers on, failed whole, titles, cut short).
    NxCheck(r, "clear: every server on read, titles came", NxToStr(NxChoiceMayClear(2, 2, 0, 100, false)), "true")
    NxCheck(r, "clear: a failed library does not stop it (it is not a server)", NxToStr(NxChoiceMayClear(1, 1, 0, 40, false)), "true")
    NxCheck(r, "clear: a server that failed whole does not stop it", NxToStr(NxChoiceMayClear(1, 2, 1, 100, false)), "true")
    NxCheck(r, "clear: and neither does one that has failed for days (the same read, the same answer)", NxToStr(NxChoiceMayClear(1, 3, 2, 100, false)), "true")
    NxCheck(r, "clear: a server taken from its saved copy keeps the mark (a switched-on library is read once)", NxToStr(NxChoiceMayClear(1, 2, 0, 100, false)), "false")
    NxCheck(r, "clear: no server read, none got titles (the only server is down)", NxToStr(NxChoiceMayClear(0, 1, 1, 0, false)), "false")
    NxCheck(r, "clear: no titles keeps the mark", NxToStr(NxChoiceMayClear(1, 1, 0, 0, false)), "false")
    NxCheck(r, "clear: a read stopped or cut for memory keeps the mark", NxToStr(NxChoiceMayClear(1, 1, 0, 100, true)), "false")
    NxCheck(r, "clear: no server on keeps the mark", NxToStr(NxChoiceMayClear(0, 0, 0, 100, false)), "false")

    ' A server that never answers: its saved copy still holds the library that was switched off, on disk, for good. It is never
    ' used as saved (filtered where it is loaded), and the first read that got titles from the other server clears the mark.
    dir = "tmp:/nx-scan-gaps-choice-test"
    NxSnapshotClear(dir)
    meta = NxSnapshotReadMeta(dir)
    dead = [
        { title: "A film", ratingKey: "a1", type: "movie", librarySource: "movie", libraryKey: "7", serverIndex: 1 },
        { title: "Another", ratingKey: "a2", type: "movie", librarySource: "movie", libraryKey: "8", serverIndex: 1 },
    ]
    NxSnapshotSaveServer(dir, meta, "dead", dead, 1, [], "sig", t0)
    meta = NxSnapshotReadMeta(dir)
    loaded = NxSnapshotLoadServer(dir, meta, "dead", 1)
    shown = NxFilterLibrariesOn(loaded.items, "dead", { "dead::7": true })
    NxCheck(r, "dead server: the disk still holds both libraries", NxToStr(loaded.items.Count()), "2")
    NxCheck(r, "dead server: what is used is the library that is on", NxToStr(shown.Count()) + " " + shown[0].ratingKey, "1 a2")
    NxNoteLibraryChoiceChanged(reg, t0)
    started = NxLibraryChoiceMark(reg)
    NxNoteLibraryChoiceTried(reg, t0 + 1&)
    NxCheck(r, "dead server: the first read with titles from the other server clears the mark", NxToStr(NxChoiceMayClear(1, 2, 1, 100, false)), "true")
    NxClearLibraryChoiceIf(reg, started.at)
    NxCheck(r, "dead server: the mark is gone, nothing is owed in an hour", NxToStr(NxLibraryChoiceMark(reg) <> invalid), "false")
    NxSnapshotClear(dir)
end sub

' ── Plex collections: an answer with no list in it is a failed read, not an empty list (web plexPageList) ──

function NxGapCollectionFetcher(docs as Object) as Object
    return {
        docs: docs,
        getJSON: function(path as String, win as Dynamic) as Dynamic
            if type(win) = "roAssociativeArray" then
                windowed = m.docs[path + "@" + NxToStr(win.start)]
                if windowed <> invalid then return windowed
            end if
            return m.docs[path]
        end function
    }
end function

sub NxGapCollectionCases(r as Object)
    sections = { MediaContainer: { Directory: [{ key: "1", type: "movie" }, { key: "2", type: "show" }] } }
    ' Everything answers as it should.
    docs = {
        "/library/sections": sections,
        "/library/sections/1/collections": { MediaContainer: { Metadata: [{ ratingKey: "10", title: "Saga" }, { ratingKey: "11", title: "Empty" }] } },
        "/library/sections/2/collections": { MediaContainer: { size: 0 } },
        "/library/collections/10/children": { MediaContainer: { Metadata: [{ ratingKey: "100" }, { ratingKey: "101" }] } },
        "/library/collections/11/children": { MediaContainer: { size: 0 } },
    }
    out = NxCollectionsFetchPlex("srv", NxGapCollectionFetcher(docs), invalid, invalid)
    NxCheck(r, "collections: both read, the empty one kept with no children", NxToStr(out.Count()) + "/" + NxToStr(out[0].childKeys.Count()) + "/" + NxToStr(out[1].childKeys.Count()), "2/2/0")
    ' A section list with no list in it fails the read; one that says size 0 is a server with no libraries.
    docs["/library/sections"] = { MediaContainer: {} }
    NxCheck(r, "collections: a section list with no list in it is a failed read", NxToStr(NxCollectionsFetchPlex("srv", NxGapCollectionFetcher(docs), invalid, invalid) = invalid), "true")
    docs["/library/sections"] = { MediaContainer: { size: 0 } }
    NxCheck(r, "collections: a section list that says size 0 is no libraries", NxToStr(NxCollectionsFetchPlex("srv", NxGapCollectionFetcher(docs), invalid, invalid).Count()), "0")
    docs["/library/sections"] = { MediaContainer: { totalSize: 0 } }
    NxCheck(r, "collections: totalSize 0 is no libraries too", NxToStr(NxCollectionsFetchPlex("srv", NxGapCollectionFetcher(docs), invalid, invalid).Count()), "0")
    docs["/library/sections"] = sections
    ' A section whose collections come back with no list is skipped; the other sections stay.
    docs["/library/sections/1/collections"] = { MediaContainer: {} }
    docs["/library/sections/2/collections"] = { MediaContainer: { Metadata: [{ ratingKey: "20", title: "Shows" }] } }
    docs["/library/collections/20/children"] = { MediaContainer: { Metadata: [{ ratingKey: "200" }] } }
    out = NxCollectionsFetchPlex("srv", NxGapCollectionFetcher(docs), invalid, invalid)
    NxCheck(r, "collections: a section with no list is skipped, the others are read", NxToStr(out.Count()) + "/" + out[0].id, "1/srv:20")
    ' A collection whose children come back with no list is dropped, not kept empty.
    docs["/library/sections/1/collections"] = { MediaContainer: { Metadata: [{ ratingKey: "10", title: "Saga" }] } }
    docs["/library/collections/10/children"] = { MediaContainer: {} }
    out = NxCollectionsFetchPlex("srv", NxGapCollectionFetcher(docs), invalid, invalid)
    NxCheck(r, "collections: children with no list drop the collection", NxToStr(out.Count()) + "/" + out[0].id, "1/srv:20")
    ' A later window with no list fails the whole list, not half of it.
    kids = []
    for i = 1 to 120
        kids.Push({ ratingKey: "k" + i.ToStr() })
    end for
    paged = NxGapCollectionFetcher({ "/x": { MediaContainer: { Metadata: kids, totalSize: 240 } }, "/x@120": { MediaContainer: {} } })
    NxCheck(r, "collections: a second window with no list fails the list", NxToStr(NxPlexPaged(paged, "/x", "Metadata", 120) = invalid), "true")
    paged.docs["/x"] = { MediaContainer: { Metadata: kids, totalSize: 120 } }
    NxCheck(r, "collections: a whole list reads", NxToStr(NxPlexPaged(paged, "/x", "Metadata", 120).Count()), "120")
end sub
