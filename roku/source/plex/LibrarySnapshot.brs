' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' The saved library, after the Apple TV app's LibrarySnapshotStore.swift: each
' server's scanned items and collections, kept on the TV so that switching a
' package, franchise, collection or server rebuilds the channels from it
' instead of reading every server again (Discussion #8, item 7: 3.5 minutes on
' the maintainer's stick).
'
' As on the Apple TV, the items go in chunk files and a small meta file says
' which are live. A save writes a new generation's chunks first and the meta
' last, so a save cut off part way leaves the previous generation readable.
' Kept per server, keyed by machine identifier, so turning a second server on
' reads only that one.
'
' A relaunch reuses a server's saved items while its library signature
' (LibraryChangeSignature.swift) is unchanged and they are under a day old,
' as the Apple TV app's refreshLibraryIfChanged does; otherwise it scans.
'
' Items are saved as the scan made them, less what only a build adds (the
' filter cache, the enrichment record) and the artwork paths, which nothing
' after the scan reads. Titles and schedules only, nothing secret.

function NxSnapshotDir() as String
    return NxCacheRoot() + "/nostalgex-library"
end function

' Bump when a saved item would no longer read the same; an old meta is ignored.
' 3: items carry videoProfile and audioChannels (source/util/DirectPlay.brs).
' 4: Jellyfin and Emby items carry bitrate (NxMbVideoQuery).
' 5: and audioTracks, when a file has more than one (NxMbAudioTracks).
' 6: and videoWidth and videoHeight, for the no-picture deadline (NxPictureDeadline).
' 7: and forcedSubs, a file's forced text subtitle tracks (NxMbForcedSubs).
' 8: a Jellyfin or Emby item's bitrate is in kbps, not bits per second (NxMbBitrateKbps).
' 9: and fullSubs, a file's other text subtitle tracks, one per language (NxMbFullSubs).
' 10: and exactDurationSeconds, the file's real runtime in seconds, which a programme's slot is (NxSlotSeconds, #315).
' 11: and an episode's showKey and parentRatingKey on Jellyfin and Emby, for the poster (#312).
' Plex items gained bitrate (STREAM QUALITY's remote ceiling) with no bump:
' one saved before has none, which direct plays as it did, until its server
' is next scanned, as a save over a day old always is (NxSnapshotFresh).
function NxSnapshotFormat() as Integer
    return 11
end function

' Items per chunk file: about 1 MB of JSON, so a read or write never holds
' much more than that as one string.
function NxSnapshotChunkSize() as Integer
    return 2000
end function

' Past this age a server is scanned even when its signature is unchanged, since
' section stamps don't move for everything a guide reads (watch counts).
function NxSnapshotMaxAgeSec() as Integer
    return 86400
end function

' Whether a saved server can stand in for a scan: the signature matches and
' it is under a day old (LibraryChangeSignature.shouldSkipRefresh).
function NxSnapshotFresh(entry as Dynamic, signature as Dynamic, nowSec as LongInteger) as Boolean
    if type(entry) <> "roAssociativeArray" or signature = invalid then return false
    if not NxIsNumber(entry.savedAt) then return false
    ' A read with gaps (I-162) has no signature of its own: it stands in for a scan only for the hour after it, while the
    ' server's library is as it was (the signature saved beside the gap), so a show that always fails does not make every
    ' launch a full read.
    if NxIsNumber(entry.gapAt) then
        if not NxMayReadAgain(entry, nowSec) then return nowSec - entry.savedAt < NxSnapshotMaxAgeSec() and entry.gapSignature = signature
        return false
    end if
    if entry.signature = invalid then return false
    if nowSec - entry.savedAt >= NxSnapshotMaxAgeSec() then return false
    return entry.signature = signature
end function

' { format, servers: { <machine id>: entry } }, empty when there is none or
' it is from another format. An entry is { gen, chunks, count, savedAt,
' signature, collections, skipped }; skipped (#207) is missing, so 0, in one
' saved before it.
function NxSnapshotReadMeta(dir as String) as Object
    empty = { format: NxSnapshotFormat(), servers: {} }
    text = NxSnapshotReadFile(dir + "/meta.json")
    if text = "" then return empty
    meta = ParseJson(text)
    if type(meta) <> "roAssociativeArray" then return empty
    ' Another format: the saved library is ignored, and its chunk files, which no
    ' meta will ever name again, are deleted rather than left filling cachefs:
    ' (the format 11 bump left the format 10 files behind).
    if meta.format <> NxSnapshotFormat() then
        NxSnapshotClear(dir)
        return empty
    end if
    if type(meta.servers) <> "roAssociativeArray" then return empty
    return meta
end function

' A server's saved items, each given this run's serverIndex, and its
' collections, as { items, collections, entry }; invalid when it isn't saved
' or a chunk is missing.
function NxSnapshotLoadServer(dir as String, meta as Object, key as String, serverIndex as Integer) as Dynamic
    entry = meta.servers[key]
    if type(entry) <> "roAssociativeArray" or not NxIsNumber(entry.chunks) then return invalid
    items = []
    for c = 0 to entry.chunks - 1
        text = NxSnapshotReadFile(NxSnapshotChunkPath(dir, key, entry.gen, c))
        if text = "" then return invalid
        chunk = ParseJson(text)
        text = ""
        if type(chunk) <> "roArray" then return invalid
        for each it in chunk
            it.serverIndex = serverIndex
            items.Push(it)
        end for
    end for
    if NxIsNumber(entry.count) and items.Count() <> entry.count then return invalid
    collections = entry.collections
    if type(collections) <> "roArray" then collections = invalid
    return { items: items, collections: collections, entry: entry }
end function

' The saved item whose ratingKey is ratingKey, given its server's index (its
' place in keys, the servers' save keys), or invalid. One chunk at a time,
' so a lookup never holds a whole library.
function NxSnapshotFindItem(dir as String, meta as Object, keys as Object, ratingKey as String) as Dynamic
    if ratingKey = "" then return invalid
    for i = 0 to keys.Count() - 1
        entry = meta.servers[keys[i]]
        if type(entry) = "roAssociativeArray" and NxIsNumber(entry.chunks) then
            for c = 0 to entry.chunks - 1
                text = NxSnapshotReadFile(NxSnapshotChunkPath(dir, keys[i], entry.gen, c))
                chunk = invalid
                if text <> "" then chunk = ParseJson(text)
                text = ""
                if type(chunk) = "roArray" then
                    for each it in chunk
                        if type(it) = "roAssociativeArray" and NxToStr(it.ratingKey) = ratingKey then
                            it.serverIndex = i
                            return it
                        end if
                    end for
                end if
            end for
        end if
    end for
    return invalid
end function

' Whether a scan that was cut for a full memory (I-091) must not replace the
' saved copy: the copy is whole (no cut of its own) and holds more titles than
' this scan read. A rebuild runs with the guide's own memory held, so it is cut
' about 3,200 titles sooner than first setup was; saving it would shrink a
' library that fit, a little more every daily rebuild. `old` is the saved entry,
' `read` the titles this scan has for the server, `cutRead` the cut it made (0
' when it read everything).
function NxSnapshotKeepSaved(old as Dynamic, read as Integer, cutRead as Integer) as Boolean
    if cutRead <= 0 then return false
    if type(old) <> "roAssociativeArray" or not NxIsNumber(old.count) then return false
    if NxNumberOr0(old.cutRead) > 0 then return false
    return old.count > read
end function

' How many of `items` belong to the server with this index.
function NxSnapshotCountServer(items as Object, serverIndex as Integer) as Integer
    n = 0
    for each it in items
        if it.serverIndex = serverIndex then n = n + 1
    end for
    return n
end function

' What a load does to a server's saved copy after a scan of it: saves what was read,
' or keeps the saved copy when this scan was cut for a full memory and the copy is
' whole and larger (NxSnapshotKeepSaved). `s` is the scan's record { key, index,
' collections, signature, skipped, cutRead, cutOf, extra }. Returns "saved" or "kept".
function NxSnapshotSaveScan(dir as String, meta as Object, s as Object, items as Object, nowSec as LongInteger) as String
    read = NxSnapshotCountServer(items, s.index)
    if NxSnapshotKeepSaved(meta.servers[s.key], read, NxNumberOr0(s.cutRead)) then return "kept"
    NxSnapshotSaveServer(dir, meta, s.key, items, s.index, s.collections, s.signature, nowSec, NxNumberOr0(s.skipped), NxNumberOr0(s.cutRead), NxNumberOr0(s.cutOf), s.extra)
    return "saved"
end function

' Saves one server's items (only those with this serverIndex) and
' collections under a new generation, then the meta, then drops the old
' generation's chunks. `collections` may be invalid when they couldn't be read.
sub NxSnapshotSaveServer(dir as String, meta as Object, key as String, items as Object, serverIndex as Integer, collections as Dynamic, signature as Dynamic, nowSec as LongInteger, skipped = 0 as Integer, cutRead = 0 as Integer, cutOf = 0 as Integer, extra = invalid as Dynamic)
    CreateDirectory(dir)
    old = meta.servers[key]
    gen = 1
    if type(old) = "roAssociativeArray" and NxIsNumber(old.gen) then gen = old.gen + 1
    size = NxSnapshotChunkSize()
    chunk = []
    chunks = 0
    count = 0
    for each it in items
        if it.serverIndex = serverIndex then
            copy = {}
            for each k in it
                lk = LCase(k)
                if lk <> "nxfilter" and lk <> "enrichment" and lk <> "thumb" and lk <> "art" and lk <> "serverindex" then copy[k] = it[k]
            end for
            chunk.Push(copy)
            count = count + 1
            if chunk.Count() >= size then
                NxSnapshotWriteFile(NxSnapshotChunkPath(dir, key, gen, chunks), FormatJson(chunk))
                chunks = chunks + 1
                chunk = []
            end if
        end if
    end for
    if chunk.Count() > 0 then
        NxSnapshotWriteFile(NxSnapshotChunkPath(dir, key, gen, chunks), FormatJson(chunk))
        chunks = chunks + 1
    end if
    meta.servers[key] = { gen: gen, chunks: chunks, count: count, savedAt: nowSec, signature: signature, collections: collections, skipped: skipped }
    ' A scan that stopped for a full memory (I-091): how far it got, and how many titles the server holds.
    if cutRead > 0 then
        meta.servers[key].cutRead = cutRead
        meta.servers[key].cutOf = cutOf
    end if
    ' A read with gaps (I-162): when, the signature it would have had, and what it is still missing (NxSnapshotFresh).
    if type(extra) = "roAssociativeArray" then
        for each k in extra
            meta.servers[key][k] = extra[k]
        end for
    end if
    NxSnapshotWriteMeta(dir, meta)
    if type(old) = "roAssociativeArray" and NxIsNumber(old.chunks) then
        for c = 0 to old.chunks - 1
            DeleteFile(NxSnapshotChunkPath(dir, key, old.gen, c))
        end for
    end if
end sub

' A server read that found nothing, over a saved copy that had titles, leaves the copy as it is (I-162). It was still read: the
' copy is noted as read now, so it is not read again at every launch but at most once an hour (NxSnapshotFresh, NxMayReadAgain).
' `signature` is what the read gave (the signature the next launch asks with when it checks the copy).
sub NxSnapshotMarkRead(dir as String, meta as Object, key as String, signature as Dynamic, nowSec as LongInteger)
    entry = meta.servers[key]
    if type(entry) <> "roAssociativeArray" then return
    entry.gapAt = nowSec
    entry.gapSignature = signature
    NxSnapshotWriteMeta(dir, meta)
end sub

' A server whose saved copy stays (see below) must not have its read saved with a valid signature if the library is ever written
' back from memory (after the system empties cachefs): that copy lacks the failing show and would be trusted all day. Its real
' signature goes to `readSignature`, for the note that it was read (NxSnapshotMarkRead); the record's own is cleared.
sub NxMarkKeepCopy(s as Object)
    s.readSignature = s.signature
    s.signature = invalid
end sub

' Saves the servers a load read. A server in `keepCopy` (its carry was skipped for memory, so the read lacks what its saved copy has)
' keeps its saved copy: the copy is noted as read now instead (NxSnapshotMarkRead), so the server is still read again after the hour.
sub NxSnapshotSaveScanned(dir as String, meta as Object, scanned as Object, items as Object, nowSec as LongInteger, keepCopy as Object)
    for each s in scanned
        if keepCopy[s.key] = true then
            sig = s.signature
            if s.DoesExist("readSignature") then sig = s.readSignature
            if sig = invalid and type(meta.servers[s.key]) = "roAssociativeArray" then sig = meta.servers[s.key].signature
            NxSnapshotMarkRead(dir, meta, s.key, sig, nowSec)
            print "library: server "; s.index; "'s saved copy is kept, the read had no room to carry what it lacks"
        else if NxSnapshotSaveScan(dir, meta, s, items, nowSec) = "kept" then
            print "library: server "; s.index; "'s rebuild was cut, the saved copy is kept"
        end if
    end for
end sub

' Drops saved servers the account no longer has.
sub NxSnapshotForgetServers(dir as String, meta as Object, keepKeys as Object)
    ' A key read back by `for each` may not keep its case on a TV, so the
    ' compare doesn't either: a kept server must never lose its save.
    keep = {}
    for each k in keepKeys
        keep[LCase(k)] = true
    end for
    gone = []
    for each key in meta.servers
        if keep[LCase(key)] <> true then gone.Push(key)
    end for
    if gone.Count() = 0 then return
    for each key in gone
        entry = meta.servers[key]
        meta.servers.Delete(key)
        if type(entry) = "roAssociativeArray" and NxIsNumber(entry.chunks) then
            for c = 0 to entry.chunks - 1
                DeleteFile(NxSnapshotChunkPath(dir, key, entry.gen, c))
            end for
        end if
    end for
    NxSnapshotWriteMeta(dir, meta)
end sub

sub NxSnapshotClear(dir as String)
    for each name in ListDir(dir)
        DeleteFile(dir + "/" + name)
    end for
    DeleteDirectory(dir)
end sub

' The saved library, guide, pools and enrichment cache (which TMDB ids the
' library has) are one account's library. They live in cachefs:, which
' outlasts deleting the app while the registry (the sign-in) does not, so a
' file beside them says whose they are: SHA-1 of the plex.tv account id.
' root is NxCacheRoot() (cachefs:, or a test build's own folder) except in
' the tests.
function NxCacheOwnerPath(root = "" as String) as String
    if root = "" then root = NxCacheRoot()
    return root + "/nostalgex-owner.txt"
end function

function NxCacheOwnerHash(accountID as String) as String
    bytes = CreateObject("roByteArray")
    bytes.FromAsciiString(accountID)
    d = CreateObject("roEVPDigest")
    d.Setup("sha1")
    return d.Process(bytes)
end function

sub NxClearAccountCaches(root = "" as String)
    if root = "" then root = NxCacheRoot()
    NxSnapshotClear(root + "/nostalgex-library")
    DeleteFile(root + "/nostalgex-guide.json")
    DeleteFile(root + "/nostalgex-pools.json")
    DeleteFile(root + "/nostalgex-enrichment.json")
    DeleteFile(NxCacheOwnerPath(root))
    NxClearPlaybackVerdicts()
    NxClearSeed()
    ' What the last reads could not get belongs to the account's servers (I-162).
    NxClearScanLedger(root)
    ' The channel OPEN ON LAST CHANNEL opens on was that lineup's (#230); the
    ' switch stays. Nothing to do in the off-TV interpreter, which has no registry.
    NxForgetLastChannel(NxLastChannelRegistry())
end sub

' The cold-boot seed (source/guide/ColdBootSeed.brs) is the account's
' schedule too, and it lives in the registry, which outlasts the files above.
sub NxClearSeed()
    reg = NxRegSection("seed")
    ' The off-TV interpreter has no registry.
    if reg = invalid then return
    reg.Delete("seed")
    reg.Flush()
end sub

' The last playback failures Settings shows under RESCAN LIBRARY
' (NxRecordPlaybackVerdict, source/util/RescanInfo.brs) were another
' server's after a sign-out or a sign-in elsewhere: Jellyfin's stayed on
' screen once signed in to Emby.
sub NxClearPlaybackVerdicts()
    reg = NxRegSection("player")
    ' The off-TV interpreter has no registry.
    if reg = invalid then return
    reg.Delete("verdicts")
    reg.Flush()
end sub

' After a sign-in: a fresh one (no saved token, as after reinstalling)
' clears caches another account left, or that no account was recorded for.
' A saved sign-in only records the owner, since the library may already be
' reading the caches. Returns true when it cleared them.
function NxClaimAccountCaches(accountID as String, fresh as Boolean, root = "" as String) as Boolean
    if root = "" then root = NxCacheRoot()
    owner = NxCacheOwnerHash(accountID)
    saved = ""
    if CreateObject("roFileSystem").Exists(NxCacheOwnerPath(root)) then saved = ReadAsciiFile(NxCacheOwnerPath(root))
    if saved = owner then return false
    ' Another account or server: its playback failures go, whether or not
    ' its caches do.
    NxClearPlaybackVerdicts()
    cleared = false
    if fresh then
        NxClearAccountCaches(root)
        cleared = true
    end if
    WriteAsciiFile(NxCacheOwnerPath(root), owner)
    return cleared
end function

sub NxSnapshotWriteMeta(dir as String, meta as Object)
    meta.format = NxSnapshotFormat()
    NxSnapshotWriteFile(dir + "/meta.json", FormatJson(meta))
end sub

' Machine identifiers are hex, but only letters and digits reach a file name.
function NxSnapshotChunkPath(dir as String, key as String, gen as Dynamic, index as Integer) as String
    safe = CreateObject("roRegex", "[^A-Za-z0-9]", "").ReplaceAll(key, "_")
    n = index.ToStr()
    while n.Len() < 4
        n = "0" + n
    end while
    return dir + "/" + safe + "-g" + NxToStr(gen) + "-" + n + ".json"
end function

' UTF-8 both ways, through bytes: ReadAsciiFile refuses big files.
sub NxSnapshotWriteFile(path as String, text as String)
    bytes = CreateObject("roByteArray")
    bytes.FromAsciiString(text)
    bytes.WriteFile(path)
end sub

function NxSnapshotReadFile(path as String) as String
    bytes = CreateObject("roByteArray")
    if not bytes.ReadFile(path) then return ""
    return bytes.ToAsciiString()
end function

' The ledger lives in a file in cachefs: beside the saved library, not in the registry. A registry section is small and is shared
' with the seed and the last channel, so a ledger that grew with the failing shows (a few hundred are enough) could make their
' writes fail; a file has room. The system can empty cachefs: whenever it likes: the ledger is then empty, which only restarts the
' count (a failing show is carried and read again, its saved titles kept), never drops a title.
function NxLedgerPath(root = "" as String) as String
    if root = "" then root = NxCacheRoot()
    return root + "/nostalgex-scan-ledger.json"
end function

' The ledger from its file; empty when there is none, it cannot be read or it is rubbish.
function NxLedgerLoad(path as String) as Object
    return NxLedgerDecode(NxSnapshotReadFile(path))
end function

' Writes the ledger (or removes the file when there is nothing to keep). Returns false when the write did not work: the ledger
' is then simply not there next time, and the count starts again.
function NxLedgerSave(path as String, ledger as Object) as Boolean
    NxLedgerCap(ledger)
    text = NxLedgerEncode(ledger)
    if text = invalid then
        DeleteFile(path)
        return true
    end if
    bytes = CreateObject("roByteArray")
    bytes.FromAsciiString(text)
    if bytes.WriteFile(path) then return true
    print "scan: the ledger of failing shows could not be written; the count starts again next time"
    DeleteFile(path)
    return false
end function

sub NxClearScanLedger(root = "" as String)
    DeleteFile(NxLedgerPath(root))
end sub
