' Copyright (c) 2026 nostalgex-roku contributors, MIT License.

sub init()
    m.top.functionName = "loadLibrary"
    ' The seed text last written (saveSeed).
    m.savedSeed = ""
    ' The id of the channel the last saveSeed was for (followSeed).
    m.seedChannelId = ""
end sub

' The saved guide: the last build's output, shown at launch while it is for
' the same local day, packages, choices and servers on, from this build or
' another (NxSavedKeyShowable in source/util/SavedKey.brs). The full build
' runs behind it either way.
' It holds titles and schedules, nothing secret.
function NxGuideCachePath() as String
    return NxCacheRoot() + "/nostalgex-guide.json"
end function

' watershed: the switch the guide is (or would be) scheduled with
' (NxGuideKeyRest).
function NxGuideCacheKey(nowSec as LongInteger, bundles as Object, watershed as Boolean, order = "classic" as String) as String
    return NxSavedKey(NxBuildKey(), NxGuideKeyRest(NxLocalDay(nowSec).dayKey, bundles, NxChoicesKey(), watershed, order))
end function

' Which build this is, for the cache keys: the app version and the hash of
' the zip's files that scripts/deploy.sh writes into the manifest
' (`nx_build`). A sideload keeps
' the version, and its channel data and filter may still have changed.
function NxBuildKey() as String
    info = CreateObject("roAppInfo")
    ' And the live channels.json and franchises.json in use, so a new copy rebuilds the saved guide and pools.
    return info.GetVersion() + "+" + info.GetValue("nx_build") + NxLiveChannelsKeyPart(NxRegSection("livechannels")) + NxLiveFranchisesKeyPart(NxRegSection("livefranchises"))
end function

'' The viewer's franchise, collection and server switches, as part of a cache key.
function NxChoicesKey() as String
    return FormatJson(NxFranchiseChoiceLists(NxSavedFranchiseChoices())) + "|" + FormatJson(NxCollectionKeyList(NxSavedCollectionKeys())) + "|" + NxSavedServersOnKey()
end function

' The servers on (source/plex/ServerChoice.brs), as the cache keys hold them.
function NxSavedServersOnKey() as String
    reg = NxPlexRegistry()
    servers = ParseJson(reg.Read("servers"))
    if type(servers) <> "roArray" then return ""
    return NxServersOnKey(servers, NxSavedServerChoices())
end function

' The saved pools: each guide channel's pool as the last build filtered it,
' with the items they hold. Filtering is most of a build (over a minute on a
' TV), and a pool rarely changes from one day to the next, so when the saved
' guide is a day old these are scheduled for today instead, in seconds, and the full build still runs
' behind them. Shown while the month and which packages are in season
' (NxSeasonKey: the guide's lead, and the year the filter reads), packages,
' franchise and collection choices and servers on are the same, from any
' build; their filter results are reused only by the same build.
function NxPoolCachePath() as String
    return NxCacheRoot() + "/nostalgex-pools.json"
end function

' The display's Dolby Vision answer counts too (#69): a stick moved to a TV
' that answers otherwise builds its channel lists again.
function NxPoolCacheKey(season as String, bundles as Object) as String
    return NxSavedKey(NxBuildKey(), season + "|" + FormatJson(bundles) + "|" + NxChoicesKey() + "|dv" + FormatJson(NxDisplayShowsDolbyVision()))
end function

' Written in pieces: one FormatJson of every pooled item, on top of the
' library itself, ran a Roku Stick Plus out of memory with 45 channels on
' (EXIT_CHANNEL_MEM_LIMIT_FG, Discussion #8). Each item is copied only for
' as long as it takes to format it, without what only the build reads: the
' filter cache, the enrichment record and the artwork paths. Every episode of
' a show shares one enrichment record in memory but would get its own copy
' in the file.
'
' Besides the guide's pools, every built channel's filter result (built:
' buildGuide's channels, those too small for the guide included), so a
' launch with an unchanged library reuses them (NxSavedFiltered).
'
' The channel summaries and the filtered map are one FormatJson each here
' too (I-065), on top of a library large enough to need the per-server
' filter split above: with several large servers' worth of channels and
' their filter results, that was a second place a single call formatted
' everything at once. Each channel (and each filtered entry) is its own
' small FormatJson call instead, in the same pieces-of-500 as the items.
sub NxSavePools(ordered as Object, guide as Object, now as Object, built as Object)
    path = NxPoolCachePath()
    WriteAsciiFile(path, "{""key"":" + FormatJson(NxPoolCacheKey(NxSeasonKey(guide.bundles, now), guide.enabledBundles)) + ",""items"":[")
    st = { index: {}, count: 0, parts: [], path: path }
    chans = []
    for each ch in ordered
        saved = {}
        ' Keys come back lowercased from an AA's iteration, so they're compared
        ' that way: a `k <> "basePool"` never matched, and every channel's pool
        ' was written out in full a second time (20 MB of a 23 MB file).
        for each k in ch
            lk = LCase(k)
            if lk <> "pool" and lk <> "filtered" and lk <> "nxmemo" then saved[k] = ch[k]
        end for
        saved.poolIdx = NxPoolItemIndexes(ch.pool, st)
        chans.Push(saved)
    end for
    filtered = []
    for each ch in built
        if ch.filtered <> invalid then filtered.Push({ id: ch.id.ToStr(), idx: NxPoolItemIndexes(ch.filtered, st) })
    end for
    ' The items array above is only safe to close once both loops are done
    ' reading pools into it (a filtered set can hold an item no channel's
    ' own pool does), so the channels and filtered pieces come after.
    st.parts.Push("],""channels"":[")
    for i = 0 to chans.Count() - 1
        text = FormatJson(chans[i])
        if i > 0 then text = "," + text
        st.parts.Push(text)
        if st.parts.Count() >= 500 then NxAppendText(st.path, st.parts)
    end for
    st.parts.Push("],""filtered"":{")
    for i = 0 to filtered.Count() - 1
        f = filtered[i]
        text = FormatJson(f.id) + ":" + FormatJson(f.idx)
        if i > 0 then text = "," + text
        st.parts.Push(text)
        if st.parts.Count() >= 500 then NxAppendText(st.path, st.parts)
    end for
    st.parts.Push("}")
    st.parts.Push(",""libraryItems"":" + FormatJson(guide.items))
    st.parts.Push(",""bundles"":" + FormatJson(guide.bundles))
    st.parts.Push(",""franchises"":" + FormatJson(guide.franchises))
    st.parts.Push(",""collections"":" + FormatJson(guide.collections))
    st.parts.Push(",""fingerprint"":" + FormatJson(NxToStr(guide.poolsFingerprint)) + "}")
    NxAppendText(path, st.parts)
end sub

' Each item's place in the file's item list, writing the items not yet in it.
function NxPoolItemIndexes(list as Object, st as Object) as Object
    idx = []
    for each it in list
        id = NxToStr(it.ratingKey) + "@" + NxToStr(it.serverIndex)
        n = st.index[id]
        if n = invalid then
            n = st.count
            st.count = st.count + 1
            st.index[id] = n
            copy = {}
            for each k in it
                lk = LCase(k)
                if lk <> "nxfilter" and lk <> "enrichment" and lk <> "thumb" and lk <> "art" then copy[k] = it[k]
            end for
            text = FormatJson(copy)
            if n > 0 then text = "," + text
            st.parts.Push(text)
            if st.parts.Count() >= 500 then NxAppendText(st.path, st.parts)
        end if
        idx.Push(n)
    end for
    return idx
end function

' The last build's filter results, for a launch whose library is the one it
' was built from (every server from its save, nothing new from enrichment):
' { <channel id>: [items] } over this run's items, as buildGuide's reuse.
' A channel whose rules read the clock to the day or finer (PREMIERES'
' addedWithinDays, releasedWithinMonths) is left out, so it's filtered
' again; the rest read only the year, which the key holds. Invalid
' when there is no match for these packages and choices, or an item isn't in
' the library.
function NxSavedFiltered(items as Object, config as Object, now as Object, bundles as Object) as Dynamic
    if not CreateObject("roFileSystem").Exists(NxPoolCachePath()) then return invalid
    saved = ParseJson(NxReadBigFile(NxPoolCachePath()))
    if type(saved) <> "roAssociativeArray" then return invalid
    if saved.key <> NxPoolCacheKey(NxSeasonKey(config.bundles, now), bundles) or type(saved.filtered) <> "roAssociativeArray" or type(saved.items) <> "roArray" then return invalid
    m.savedPoolsKey = saved.key
    m.savedPoolsFingerprint = NxToStr(saved.fingerprint)
    byKey = {}
    for each it in items
        byKey[NxToStr(it.ratingKey) + "@" + NxToStr(it.serverIndex)] = it
    end for
    mapped = []
    for each it in saved.items
        x = byKey[NxToStr(it.ratingKey) + "@" + NxToStr(it.serverIndex)]
        if x = invalid then return invalid
        mapped.Push(x)
    end for
    clocked = {}
    for each def in config.channels
        r = def.rules
        if type(r) = "roAssociativeArray" then
            if NxIsNumber(r.addedWithinDays) or NxIsNumber(r.releasedWithinMonths) then clocked[def.id.ToStr()] = true
        end if
    end for
    reuse = {}
    for each id in saved.filtered
        if not clocked.DoesExist(id) then
            list = []
            for each n in saved.filtered[id]
                list.Push(mapped[n])
            end for
            reuse[id] = list
        end if
    end for
    return reuse
end function

function NxFileKB(path as String) as Integer
    st = CreateObject("roFileSystem").Stat(path)
    if st = invalid or st.size = invalid then return -1
    return st.size \ 1024
end function

' Appends the pieces to the file, UTF-8, and empties the list.
sub NxAppendText(path as String, parts as Object)
    bytes = CreateObject("roByteArray")
    bytes.FromAsciiString(parts.Join(""))
    bytes.AppendFile(path)
    parts.Clear()
end sub

' A file's text, or "". ReadAsciiFile refuses a pools file this big ("file
' is too big", 70 channels on a TV), so the bytes are read and turned into
' text instead.
function NxReadBigFile(path as String) as String
    bytes = CreateObject("roByteArray")
    if not bytes.ReadFile(path) then return ""
    return bytes.ToAsciiString()
end function

' The guide from the saved pools, as { ordered, guide }, or invalid when
' there are none for this key.
' Only today is scheduled: the launch's guide goes up first, and the caller
' schedules tomorrow after.
' The season key comes from the file's own packages, as they were in the
' channels.json of the build that saved them.
function NxGuideFromSavedPools(nowSec as LongInteger, bundles as Object) as Dynamic
    if not CreateObject("roFileSystem").Exists(NxPoolCachePath()) then return invalid
    timer = CreateObject("roTimespan")
    text = NxReadBigFile(NxPoolCachePath())
    readMs = timer.TotalMilliseconds()
    timer.Mark()
    saved = ParseJson(text)
    text = ""
    print "library: saved pools read in "; readMs; " ms, parsed in "; timer.TotalMilliseconds(); " ms"
    if type(saved) <> "roAssociativeArray" then return invalid
    if type(saved.bundles) <> "roArray" or type(saved.channels) <> "roArray" or type(saved.items) <> "roArray" then return invalid
    if not NxSavedKeyShowable(saved.key, NxPoolCacheKey(NxSeasonKey(saved.bundles, NxFilterClock(nowSec)), bundles)) then return invalid
    ordered = []
    for each ch in saved.channels
        pool = []
        for each n in ch.poolIdx
            pool.Push(saved.items[n])
        end for
        ch.Delete("poolIdx")
        ch.pool = pool
        ordered.Push(ch)
    end for
    NxClearManifests()
    timer.Mark()
    setLineup(ordered)
    channels = NxScheduleGuide(ordered, nowSec, true)
    print "library: saved pools scheduled for today in "; timer.TotalMilliseconds(); " ms"
    guide = {
        channels: channels, builtAt: nowSec, watershed: NxWatershedSet(), episodeOrder: NxEpisodeOrder(), items: saved.libraryItems,
        bundles: saved.bundles, enabledBundles: bundles, franchises: saved.franchises,
        collections: saved.collections, poolsFingerprint: NxToStr(saved.fingerprint)
    }
    m.savedPoolsKey = saved.key
    m.savedPoolsFingerprint = NxToStr(saved.fingerprint)
    return { ordered: ordered, guide: guide }
end function

sub loadLibrary()
    NxMemTraceReset()
    ' A task of its own for the library sections on the servers, asked for before the
    ' first scan (I-092): mode "sections".
    if m.top.mode = "sections" then
        listSections()
        return
    end if
    ' The keys the saved guide and pools were last written or read under, and
    ' the pools' fingerprint, so a build that would write the same skips it.
    ' Which load this is (source/util/LoadEpoch.brs): sign-out, a switch or a
    ' newer load ends it, and then it saves and shows nothing more.
    m.epoch = NxLoadEpoch()
    m.savedGuideKey = ""
    m.savedPoolsKey = ""
    m.savedPoolsFingerprint = ""
    m.shownOtherBuild = false
    m.top.status = "loading"
    setPhase("preparing")
    timer = CreateObject("roTimespan")
    shown = false
    if m.top.useCache then
        clock0 = NxFilterClock()
        raw = ""
        if CreateObject("roFileSystem").Exists(NxGuideCachePath()) then raw = NxReadBigFile(NxGuideCachePath())
        if raw <> "" then
            saved = ParseJson(raw)
            if type(saved) = "roAssociativeArray" then
                guideKey = NxGuideCacheKey(clock0.nowSec, NxEnabledBundles(), NxWatershedOn(), NxSyncEpisodeOrder())
                if NxSavedKeyShowable(saved.key, guideKey) and type(saved.guide) = "roAssociativeArray" then
                    m.savedGuideKey = saved.key
                    ' Another build scheduled it, so its schedules don't
                    ' stand for this one's (buildGuide).
                    m.shownOtherBuild = saved.key <> guideKey
                    m.top.fromCache = true
                    m.top.guide = saved.guide
                    m.shownGuide = saved.guide
                    m.top.status = "ready"
                    shown = true
                    if m.shownOtherBuild then
                        print "library: showing the saved guide from another build after "; timer.TotalMilliseconds(); " ms; rebuilding in the background"
                    else
                        print "library: showing the saved guide after "; timer.TotalMilliseconds(); " ms; refreshing in the background"
                    end if
                end if
            end if
        end if
        if not shown then
            m.top.progress = "Scheduling your channels…"
            fromPools = NxGuideFromSavedPools(clock0.nowSec, NxEnabledBundles())
            if fromPools <> invalid then
                m.top.fromCache = true
                m.top.guide = fromPools.guide
                m.shownGuide = fromPools.guide
                m.top.status = "ready"
                shown = true
                print "library: showing the saved pools, scheduled for today, after "; timer.TotalMilliseconds(); " ms; refreshing in the background"
                ' Then tomorrow, so the guide can be read past midnight.
                t = CreateObject("roTimespan")
                setLineup(fromPools.ordered)
                fromPools.guide.channels = NxScheduleGuide(fromPools.ordered, clock0.nowSec)
                fromPools.guide.watershed = NxWatershedSet()
                fromPools.guide.episodeOrder = NxEpisodeOrder()
                m.top.guide = fromPools.guide
                m.shownGuide = fromPools.guide
                m.top.status = "ready"
                print "library: tomorrow scheduled and handed over in "; t.TotalMilliseconds(); " ms"
            end if
        end if
        ' Neither: cachefs: was cleared, as a power loss does. The seed's
        ' channel plays while the library loads as it would with nothing to
        ' show (#155). Not `shown`: the load is a first one, so it fails
        ' and stops as one would, and its guide is always handed over.
        if not shown then
            seed = NxSeedGuide(NxSeedRead(), clock0.nowSec, NxBuildKey(), NxEnabledBundles())
            if seed <> invalid then
                m.top.fromCache = true
                m.top.guide = seed
                m.top.status = "ready"
                print "library: playing the saved channel ("; seed.channels[0].blocks.Count(); " airings) while the library loads, after "; timer.TotalMilliseconds(); " ms"
            end if
        end if
    end if
    servers = ParseJson(NxPlexRegistry().Read("servers"))
    if type(servers) <> "roArray" or servers.Count() = 0 then
        fail("No " + NxKindName(NxSignedInKind()) + " server is set up on this TV. Press * to sign in again.")
        return
    end if

    ' The saved library (source/plex/LibrarySnapshot.brs): a rebuild after a
    ' switch in Settings takes each server from it, and so does any load while
    ' a server's library signature is unchanged and its save under a day old,
    ' as the Apple TV app's refreshLibraryIfChanged skips the scan. A server
    ' read this time is saved again once the guide is up.
    snapDir = NxSnapshotDir()
    snap = NxSnapshotReadMeta(snapDir)
    m.top.firstRun = type(snap.servers) <> "roAssociativeArray" or snap.servers.Count() = 0
    ' A first run after an earlier save: the OS cleared cachefs: (a restart
    ' does, as it lives in RAM). The registry outlasts that, not a sign-out.
    m.top.savedBefore = m.top.firstRun and NxPlexRegistry().Read("librarySaved") = "1"
    nowSec& = NxFilterClock().nowSec
    ' A library switch the guide has not caught up with (the mark, source/util/LibrarySections.brs). Until a read that began
    ' with it has finished and saved its own guide: what a cut read leaves (the saved guide, pools and library) still holds
    ' what was switched off, so a launch whose last try is an hour old reads again, as a rescan does. The guide on screen is
    ' not blanked meanwhile. Stopped or empty reads keep the guide and the mark; the rules are NxChoiceMayClear and the
    ' keepSavedGuide calls below. A saved library is never used as it was saved: its titles from a library that is off are taken
    ' out wherever it is loaded (below and in the carry), mark or no mark, so a copy that cannot be rewritten (a server that never
    ' answers, a copy kept for lack of room) cannot bring the library back, and does not hold the mark.
    choiceMark = NxLibraryChoiceMark(NxPlexRegistry())
    choiceMarked = choiceMark <> invalid
    choiceOwed = choiceMarked and NxLibraryChoiceOwed(choiceMark, nowSec&, NxLedgerRereadSeconds())
    choiceOff = NxScanOffSet(NxPlexRegistry())
    if choiceMarked and not m.top.rebuild and (choiceOwed or m.top.rescan) then NxNoteLibraryChoiceTried(NxPlexRegistry(), nowSec&)
    ' Every server keeps its index, on or off, since items carry it, and its
    ' machine identifier keys its collections and its save.
    keys = []
    collections = { raw: [], serverKeys: {}, failed: 0 }
    for i = 0 to servers.Count() - 1
        key = NxToStr(servers[i].machineIdentifier)
        if key = "" then key = "plex"
        keys.Push(key)
        collections.serverKeys[i.ToStr()] = key
    end for
    items = []
    scanned = []
    ' Set when a server's scan was stopped part way: its items are in, but
    ' not saved, so the next load reads it again, as upstream marks the
    ' library stale.
    partial = false
    ' Who stopped a scan that had read nothing: the load fails with that
    ' only if no server gave any items, as upstream counts its successes.
    emptyStop = ""
    ' Every server on, as NxSnapshotSaveServer takes it, so a save the OS
    ' has cleared from cachefs: can be written again from memory.
    saves = []
    ' Servers whose saved copy stays as it is this time (the carry had no room): their read is not saved over it.
    keepCopy = {}
    serversOn = NxServersOn(servers, NxSavedServerChoices())
    ' A background refresh (the launch's, under the saved guide): the only load whose empty result is not taken as it is.
    background = m.top.useCache and not m.top.rebuild and not m.top.rescan
    setPhase("library")
    m.top.progress = "Connecting to your servers…"
    missing = NxPlexResolveSaved(servers, serversOn)
    usable = 0
    for i = 0 to servers.Count() - 1
        if serversOn[i] and NxToStr(servers[i].uri) <> "" then usable = usable + 1
    end for
    if usable = 0 then
        if shown then
            print "library: background refresh reached no server; keeping the saved guide"
            keepSavedGuide()
            return
        end if
        if missing = invalid then
            m.top.problem = { kind: "plexTVUnreachable" }
            fail("Can't reach plex.tv to find your servers. Check the TV's internet connection, then press OK to try again.")
        else
            ' How many servers it tried and how many of those are the viewer's own decide
            ' which steps the screen gives (NxConnectHelp). Only the servers that are on:
            ' one switched off in Settings was never tried, as the Apple TV counts the
            ' servers it probed.
            tried = NxServersTried(servers, serversOn)
            m.top.problem = { kind: "plexUnreachable", totalServers: tried.total, ownedServers: tried.owned }
            fail("None of your Plex servers answered over a secure (HTTPS) connection. In Plex, set Settings > Network > Secure connections to Preferred. Press OK to try again.")
        end if
        return
    end if
    NxScanSectionsReset()
    ' Where the app's memory stands before this load reads anything (the guard's reference, NxMemFullFor).
    NxScanMemBaseSet()
    ' What this load could not read (I-162, source/schedule/ScanGaps.brs): every server's gaps, the servers that could not be
    ' read while another was, and what the servers served from their save already say they are missing.
    loadGaps = NxGapsNew()
    failedServers = []
    savedMissing = NxMissingNone()
    for i = 0 to servers.Count() - 1
        ' A server with no address is left out this time; it's tried again on
        ' the next load.
        if serversOn[i] and NxToStr(servers[i].uri) <> "" then
            saved = invalid
            if type(snap.servers[keys[i]]) = "roAssociativeArray" then
                fresh = m.top.rebuild
                if not fresh and not m.top.rescan then
                    m.top.progress = "Checking your library on " + NxToStr(servers[i].name) + "…"
                    fresh = NxSnapshotFresh(snap.servers[keys[i]], NxServerSignatureFor(servers[i]), nowSec&)
                end if
                ' A read owed for a library switch goes to the server, not to a saved copy that may hold what was switched off.
                if choiceOwed and not m.top.rebuild then fresh = false
                if fresh then saved = NxSnapshotLoadServer(snapDir, snap, keys[i], i)
            end if
            if saved <> invalid then
                ' Not used as it was saved: without the libraries that are off now.
                saved.items = NxFilterLibrariesOn(saved.items, keys[i], choiceOff)
                items.Append(saved.items)
                if saved.collections <> invalid then
                    collections.raw.Append(saved.collections)
                else
                    collections.failed = collections.failed + 1
                end if
                saves.Push({ index: i, key: keys[i], signature: saved.entry.signature, collections: saved.collections, savedAt: saved.entry.savedAt, skipped: NxNumberOr0(saved.entry.skipped), cutRead: NxNumberOr0(saved.entry.cutRead), cutOf: NxNumberOr0(saved.entry.cutOf), extra: NxGapExtraOf(saved.entry) })
                savedMissing = NxMissingSum(savedMissing, NxMissingOf(saved.entry.missing))
                print "library: "; saved.items.Count(); " items from the saved library, server "; i
            else
                m.top.progress = "Reading your library from " + NxToStr(servers[i].name) + "…"
                info = { signature: invalid }
                label = ""
                if usable > 1 then label = UCase(NxToStr(servers[i].name))
                NxScanBaseSet(items.Count(), label)
                NxScanSkipsReset()
                NxScanGapsReset()
                got = scanUnderWatch(servers[i], i, info)
                if loadStale() then return
                readFailed = false
                skipped = NxScanSkips()
                if got <> invalid then
                    if got.Count() > NxNumberOr0(GetGlobalAA().nxScanBiggest) then GetGlobalAA().nxScanBiggest = got.Count()
                end if
                cutRead = NxScanCapped()
                cutOf = NxScanCapTotal()
                if NxScanCapped() > 0 then m.top.incomplete = true
                if NxScanCapped() > 0 then print "library: "; NxToStr(servers[i].name); " was read only to "; NxScanCapped(); " titles, the app's memory is the limit (the scan stops at "; NxScanMemoryCeiling(); "% of it)"
                stopped = info.stopped
                if stopped <> "" then
                    m.top.incomplete = true
                    count = 0
                    if got <> invalid then count = got.Count()
                    print "library: stopped waiting on server "; i; " ("; stopped; ") with "; count; " items read"
                    ' A background refresh stopped part way is dropped, as
                    ' upstream's: its items are a subset of the guide on
                    ' screen.
                    if shown then
                        keepSavedGuide()
                        return
                    end if
                    if count = 0 then
                        emptyStop = stopped
                        got = []
                    end if
                    partial = true
                else if got = invalid then
                    ' With several servers a failed one is carried and counted in the header, which a load marked incomplete never
                    ' shows: only a failure that ends the load (one server) is "incomplete".
                    if NxFailedReadIncomplete(usable) then m.top.incomplete = true
                    if usable > 1 then
                        ' Another server may still be read: this one's saved titles stay for now (NxScanCarryMerge), and the
                        ' load fails or keeps the saved guide below only if no server could be read at all.
                        print "library: couldn't read the library on server "; i; "; the other servers are read first"
                        failedServers.Push(i)
                        readFailed = true
                        got = []
                    else
                        if shown then
                            print "library: background refresh couldn't read the library; keeping the saved guide"
                            keepSavedGuide()
                            return
                        end if
                        fail("Couldn't read the library on " + NxToStr(servers[i].name) + ". Press OK to try again.")
                        return
                    end if
                end if
                items.Append(got)
                if stopped = "" and not readFailed then
                    ' What this server could not give, under the key its save and its ledger use.
                    serverGaps = NxScanGapsNow()
                    NxStampLibraries(got, serverGaps.ranges)
                    for each gp in serverGaps.shows
                        gp.serverKey = keys[i]
                    end for
                    for each gp in serverGaps.libraries
                        gp.serverKey = keys[i]
                    end for
                    NxGapsAdd(loadGaps, serverGaps)
                end if
                if stopped = "" and not readFailed then
                    s = { index: i, key: keys[i], signature: info.signature, collections: invalid, savedAt: nowSec&, skipped: skipped, cutRead: cutRead, cutOf: cutOf }
                    scanned.Push(s)
                    saves.Push(s)
                end if
            end if
        end if
    end for
    ' No server could be read at all: as a load with one server that failed (a guide on screen stays; a first load fails).
    if failedServers.Count() > 0 and failedServers.Count() >= usable then
        if shown then
            print "library: background refresh couldn't read any server; keeping the saved guide"
            keepSavedGuide()
            return
        end if
        fail("Couldn't read the library on " + NxToStr(servers[failedServers[0]].name) + ". Press OK to try again.")
        return
    end if
    print "library: "; items.Count(); " items in "; timer.TotalMilliseconds(); " ms ("; scanned.Count(); " servers scanned)"
    NxMemTraceNote("SCAN", items.Count(), "TITLES")
    if items.Count() = 0 and emptyStop = "viewer" then
        fail("Stopped waiting. Nothing had come back from your server, so no channels were built. Press OK to try again when the connection looks better.")
        return
    else if items.Count() = 0 and emptyStop <> "" then
        fail("Your server stopped sending data partway through the scan and never resumed. Check that it is awake and reachable on this network, then press OK to try again.")
        return
    end if

    ' A background refresh that read no titles at all, over a saved library that had some, is dropped as one that failed; a
    ' rescan the viewer asked for, a rebuild and a first load take an empty library as it is (I-162).
    savedTitles = 0
    for each k in snap.servers
        savedTitles = savedTitles + NxNumberOr0(snap.servers[k].count)
    end for
    if shown and NxKeepSavedOnEmpty(m.top.useCache, m.top.rebuild, m.top.rescan, items.Count(), savedTitles) then
        print "library: background refresh read no titles; keeping the saved guide"
        ' It was read: noted on the saved copy, so a Plex server is not read again at every launch but at most once an hour.
        for each s in scanned
            if s.signature <> invalid then NxSnapshotMarkRead(snapDir, snap, s.key, s.signature, nowSec&)
        end for
        keepSavedGuide()
        return
    end if

    ' What the scans could not read: counted against the reads before (the ledger), kept from the saved library while it is
    ' held, and said in the header only when the guide has nothing of it (NxMissingLine).
    scannedKeys = []
    for each s in scanned
        scannedKeys.Push(s.key)
    end for
    for each fi in failedServers
        scannedKeys.Push(keys[fi])
        NxGapsAddServer(loadGaps, keys[fi])
    end for
    ledger = NxLedgerLoad(NxLedgerPath())
    counted = NxLedgerCount(ledger, loadGaps, scannedKeys, nowSec&)
    newLedger = counted.ledger
    ' Saved now, before the carry loads the saved titles beside the read: a load that ends there (the app past its memory) must
    ' still have counted this read, or the count would never grow. A cancelled load leaves the ledger as it was.
    if loadStale() then return
    ' Entries of servers the account no longer has are the oldest, and would crowd the new ones out of the cap. A server only
    ' switched off now is still in the list, and keeps its entries.
    NxLedgerForgetServers(newLedger, keys)
    NxLedgerSave(NxLedgerPath(), newLedger)
    carryOff = choiceOff
    missingTotal = NxMissingSum(savedMissing, NxGapsMissing(counted.capped))
    gapMissing = {}
    if not NxGapsIsEmpty(counted.carried) then
        merged = []
        for i = 0 to servers.Count() - 1
            block = []
            for each it in items
                if it.serverIndex = i then block.Push(it)
            end for
            mine = NxGapsNew()
            for each gp in counted.carried.shows
                if gp.serverKey = keys[i] then mine.shows.Push(gp)
            end for
            for each gp in counted.carried.libraries
                if gp.serverKey = keys[i] then mine.libraries.Push(gp)
            end for
            for each v in counted.carried.servers
                if v = keys[i] then NxGapsAddServer(mine, v)
            end for
            if not NxGapsIsEmpty(mine) then
                ' The saved titles are held next to the read for a moment: with the app's memory tight they are not loaded. A guide
                ' on screen stays as it is; a load with none builds from the read and counts the gap as missing.
                savedCount = 0
                if type(snap.servers[keys[i]]) = "roAssociativeArray" then savedCount = NxNumberOr0(snap.servers[keys[i]].count)
                carryPct = NxMemPercentSafe()
                if savedCount > 0 and not NxCarryRoomFor(carryPct, GetGlobalAA().nxScanMemBase, savedCount, NxNumberOr0(GetGlobalAA().nxScanBiggest)) then
                    print "library: no room to load the "; savedCount; " saved titles of server "; i; " beside the read: memory at "; carryPct; "%"
                    ' A read for a library switch that got titles still saves its own guide: the one on screen holds what was
                    ' switched off. The server's saved copy stays as it is (and is filtered whenever it is loaded).
                    if shown and not choiceMarked then
                        keepSavedGuide()
                        return
                    end if
                    left = NxGapsMissing(mine)
                    ' The guide builds from the read, but this server's saved copy keeps what the read lacks (NxSnapshotSaveScanned).
                    keepCopy[keys[i]] = true
                else
                    savedAll = NxSnapshotLoadServer(snapDir, snap, keys[i], i)
                    savedItems = []
                    if savedAll <> invalid then savedItems = savedAll.items
                    carryCtx = NxCarryContext(keys[i], carryOff, NxCarrySections(NxScanSections(), NxSavedSections(NxPlexRegistry()), keys[i]))
                    carriedGot = NxScanCarryMerge(savedItems, block, mine, carryCtx)
                    savedAll = invalid
                    savedItems = invalid
                    block = carriedGot.items
                    left = NxGapsMissing(carriedGot.missing)
                end if
                if block.Count() > NxNumberOr0(GetGlobalAA().nxScanBiggest) then GetGlobalAA().nxScanBiggest = block.Count()
                missingTotal = NxMissingSum(missingTotal, left)
                if keepCopy[keys[i]] <> true then gapMissing[keys[i]] = left
            end if
            merged.Append(block)
            block = invalid
        end for
        items = merged
        merged = invalid
        print "library: kept saved titles for what could not be read; "; NxToStr(missingTotal.shows); " shows, "; NxToStr(missingTotal.libraries); " libraries, "; NxToStr(missingTotal.servers); " servers missing"
        ' A server read with gaps is saved as it is: no change signature (so the next launch reads it again, after the hour),
        ' and what it is still missing beside it.
        for each s in saves
            if keepCopy[s.key] = true then
                NxMarkKeepCopy(s)
            else if gapMissing[s.key] <> invalid then
                s.extra = { gapAt: nowSec&, gapSignature: s.signature, missing: gapMissing[s.key] }
                s.signature = invalid
            end if
        end for
    end if
    m.top.missing = missingTotal
    ' Nothing came, and a server could not be read (the others sent no titles): not a guide with no channels and no word why.
    if NxReadFailedEmpty(items.Count(), failedServers.Count()) then
        if shown then
            print "library: no titles and a server could not be read; keeping the saved guide"
            keepSavedGuide()
            return
        end if
        fail("Couldn't read the library on " + NxToStr(servers[failedServers[0]].name) + ". Press OK to try again.")
        return
    end if

    ' Server collections (source/collections/Collections.brs), read after the
    ' library as the web tuner's scan runs after its load, for the servers
    ' just scanned. A server whose collections can't be read just has none
    ' this time.
    timer.Mark()
    setPhase("collections")
    if scanned.Count() > 0 then m.top.progress = "Reading your collections…"
    for each s in scanned
        ' Plex collections, or Jellyfin and Emby BoxSets.
        if NxServerKind(servers[s.index]) = "plex" then
            fetcher = NxPlexCollectionsFetcher(servers[s.index])
            got = NxCollectionsFetchPlex(s.key, fetcher, m.top, NxDeselectedSections(NxPlexRegistry()))
            ' A server that stopped answering part way (I-068): none of its
            ' collections this time, and no save that says it was read, so the
            ' next launch reads them again.
            if fetcher.dead then
                print "library: server "; s.index; " stopped answering for its collections; leaving them out this time"
                got = invalid
                s.signature = invalid
            end if
        else
            ' Only what the scan read can be a member: with every video library turned off there is
            ' nothing to ask, and a member from a library that is off is not kept (a BoxSet is not
            ' tied to a library, so the server lists them all).
            known = NxCollectionsKnownKeys(items, s.index)
            if known.Count() = 0 then
                got = []
            else
                got = NxCollectionsFetchBoxSets(s.key, NxToStr(servers[s.index].userId), NxMbFetcher(servers[s.index]), m.top, known)
            end if
            known = invalid
        end if
        if got = invalid then
            collections.failed = collections.failed + 1
        else
            collections.raw.Append(got)
            s.collections = got
        end if
    end for
    print "library: "; collections.raw.Count(); " server collections ("; collections.failed; " servers failed) in "; timer.TotalMilliseconds(); " ms"
    NxMemTraceNote("COLLECTIONS", collections.raw.Count(), "COLLECTIONS")
    config = NxChannelsConfig(NxCacheRoot(), "pkg:/data/channels.json").config
    manifest = ParseJson(ReadAsciiFile("pkg:/data/channels-memberships.json"))

    ' Enrichment, when this build has it (source/enrich/Enrichment.brs): the
    ' local and shared caches first. If the relay or OMDb has more to give, a
    ' guide built from the caches goes up first, unless the saved one is
    ' already showing, and the guide is rebuilt only if they added anything.
    opts = {
        config: NxEnrichmentConfig(), net: NxEnrichmentNet(),
        cache: NxEnrichFileCache(NxCacheRoot() + "/nostalgex-enrichment.json"),
        nowSec: NxFilterClock().nowSec, channels: config.channels,
        backoff: NxEnrichOMDbBackoff(NxEnrichRegistryStore()), progress: NxEnrichTopProgress(m.top)
    }
    timer.Mark()
    setPhase("metadata")
    m.top.progress = "Reading shared details…"
    state = NxEnrichFromCaches(items, opts)
    if not state.skipped then print "library: enrichment caches read in "; timer.TotalMilliseconds(); " ms"
    ' Every server from its save: the last build's filter results stand for
    ' all but the channels that read the clock (NxSavedFiltered).
    reuse = invalid
    if scanned.Count() = 0 and not partial then
        timer.Mark()
        reuse = NxSavedFiltered(items, config, NxFilterClock(), NxEnabledBundles())
        if reuse <> invalid then print "library: "; reuse.Count(); " channels' filter results from the last build, read in "; timer.TotalMilliseconds(); " ms"
    end if
    ' No room to build: the channel build takes about half again what the scan added, and a TV past its
    ' limit ends the app with no message (a Plex server has no scan guard at all). So the build is not
    ' started: a guide on screen stays as it is (the saved library is not replaced), a first load says why,
    ' and its next try asks which libraries to read (the library pick is owed again), so it cannot read
    ' the same too much again.
    roomPct = NxMemPercentSafe()
    if not NxBuildRoomFor(roomPct, GetGlobalAA().nxScanMemBase, NxNumberOr0(GetGlobalAA().nxScanBiggest)) then
        NxMemTraceNote("BUILD SKIPPED", items.Count(), "TITLES")
        print "library: no room to build the channels: memory at "; roomPct; "% after "; items.Count(); " titles"
        m.top.incomplete = true
        if shown then
            print "library: keeping the saved guide"
            keepSavedGuide()
            return
        end if
        NxOweLibraryPick(NxPlexRegistry())
        fail(NxBuildRoomLine(items.Count()))
        return
    end if
    built = invalid
    ' Whether the builds below hold the enrichment the franchises are found from. An install that
    ' awaits its franchise number freeze takes it only from such a build: one that ran before the
    ' TMDB collection rows arrived lacks the franchises found through them, and freezing then would
    ' hold the short ones to the 12 hour gate on the rebuild and take them from the viewer. With
    ' nothing to fetch (caches complete, no relay) the one build has it all and freezes.
    ' (Read back through NxTruthy: a Boolean kept in m comes back boxed on a TV, as roBoolean.)
    m.guideLacksRows = NxEnrichHasTMDBWork(state)
    if NxEnrichHasRemoteWork(state, opts) then
        if not shown then
            built = buildGuide(items, config, manifest, collections, false, reuse)
            shown = true
        end if
        timer.Mark()
        added = NxEnrichFromRemote(state, items, opts)
        print "library: enrichment remote step added "; added; " in "; timer.TotalMilliseconds(); " ms"
        m.guideLacksRows = not NxEnrichTMDBAnswered(state)
        ' The guide that went up first is the final one unless the step added rows, or it owes the
        ' number freeze and every request was answered: then the rows it lacked are known to be none.
        if added > 0 or (built <> invalid and NxTruthy(built.freezeWaits) and not NxTruthy(m.guideLacksRows)) then
            built = invalid
            reuse = invalid
        end if
    end if
    if built = invalid then built = buildGuide(items, config, manifest, collections, shown, reuse, background)
    ' A library the switched-on packages fill no channel from (a first run is
    ' NOSTALGEX only): every other package with content is switched on and
    ' kept as the viewer's choice, as upstream's autoEnableBundlesWithContent
    ' (#60), so the guide isn't empty.
    if NxList(built.guide.channels).Count() = 0 then
        enabled = NxEnabledBundles()
        extra = NxAutoEnableCandidates(config.bundles, enabled)
        if extra.Count() > 0 then
            trial = []
            trial.Append(enabled)
            trial.Append(extra)
            NxSaveEnabledBundles(trial)
            built = buildGuide(items, config, manifest, collections, shown, invalid, background)
            keep = NxBundlesWithContent(config.bundles, extra, built.channels)
            final = []
            final.Append(enabled)
            final.Append(keep)
            NxSaveEnabledBundles(final)
            print "library: no channel from the packages on; switched on "; FormatJson(keep)
            if keep.Count() < extra.Count() then built = buildGuide(items, config, manifest, collections, shown, invalid, background)
        end if
    end if
    ' A background refresh that built no channels under a guide that has some
    ' is dropped like one that read nothing: the guide on screen stays, and
    ' the saved library, guide and pools aren't replaced, so the next launch
    ' shows that guide too.
    if NxTruthy(built.stale) then return
    if NxTruthy(built.kept) then
        keepSavedGuide()
        return
    end if
    ' Ended while it read or built (sign-out, a switch): nothing it holds is saved.
    if loadStale() then return
    timer.Mark()
    ' A rebuild cut for a full memory never replaces a whole saved copy that holds more (NxSnapshotSaveScan): the guide shows
    ' what fit, the file keeps the library. Nor does a read whose carry had no room.
    NxSnapshotSaveScanned(snapDir, snap, scanned, items, nowSec&, keepCopy)
    ' The guide is saved (above) from a read that went to every server on: it matches the library choice.
    if choiceMarked and NxChoiceMayClear(scanned.Count(), usable, failedServers.Count(), items.Count(), m.top.incomplete or partial) then
        NxClearLibraryChoiceIf(NxPlexRegistry(), choiceMark.at)
        print "library: the guide matches the library choice now"
    else if choiceMarked then
        print "library: the guide was saved without what is switched off; the library choice is still owed a read of every server"
    end if
    NxSnapshotForgetServers(snapDir, snap, keys)
    ' What Settings' RESCAN LIBRARY row says the app holds, and since when.
    ' With the movies and episodes each server's last scan dropped for having
    ' no runtime, so the number survives a restart (#207).
    counts = NxLibraryCounts(items)
    counts.skipped = 0
    counts.cutRead = 0
    counts.cutOf = 0
    for each s in saves
        counts.skipped = counts.skipped + NxNumberOr0(s.skipped)
        counts.cutRead = counts.cutRead + NxNumberOr0(s.cutRead)
        counts.cutOf = counts.cutOf + NxNumberOr0(s.cutOf)
    end for
    NxSaveLibraryHeld(counts, nowSec&)
    reg = NxPlexRegistry()
    if scanned.Count() > 0 and NxScanSections().Count() > 0 then NxSaveSections(reg, NxMergeSections(NxNameSections(NxScanSections(), ParseJson(reg.Read("servers"))), NxSavedSections(reg)))
    if reg.Read("librarySaved") <> "1" and (scanned.Count() > 0 or not m.top.firstRun) then
        reg.Write("librarySaved", "1")
        reg.Flush()
    end if
    if scanned.Count() > 0 then print "library: saved the library in "; timer.TotalMilliseconds(); " ms; memory "; CreateObject("roAppMemoryMonitor").GetMemoryLimitPercent(); "% of the app's limit"
    if scanned.Count() > 0 then NxMemTraceNote("SAVED", items.Count(), "TITLES")
    ' Every item's filter cache goes; the library itself stays for package
    ' switches (rebuildForBundles). The pools hold most of it anyway, and
    ' reading it back from cachefs: for each switch kept two copies alive
    ' (reused pools held the old one) and failed when the OS had cleared it.
    for each it in items
        NxFilterForget(it)
    end for
    ' The enrichment cache too, which holds its rows once read, so a cleared
    ' cachefs: gets it back with the library (resaveClearedLibrary).
    lib = { items: items, collections: collections, saves: saves, serversOn: NxSavedServersOnKey(), enrichCache: opts.cache, heldAt: nowSec&, defs: config.channels, manifest: manifest, exclusive: NxFilterExclusiveRules(config.exclusiveRules) }
    items = invalid
    keepScheduling(built.ordered, built.guide, built.channels, lib)
end sub

' Builds the switched-on channels from the library, schedules them and hands
' the guide to the render thread, unless `shown` and it matches what is
' already on screen. Returns { ordered, guide, channels } for keepScheduling:
' channels is every channel built, those too small for the guide included.
' keepShown: a guide with no channels doesn't replace one on screen that has
' some, and isn't saved; the result then also carries kept: true.
function buildGuide(items as Object, config as Object, manifest as Object, collections as Object, shown as Boolean, reuse = invalid as Dynamic, keepShown = false as Boolean) as Object
    timer = CreateObject("roTimespan")
    m.top.titleCount = items.Count()
    ' A library load clears the day schedules, as the web tuner's does. A
    ' package switch (reuse) keeps them, as the Apple TV's
    ' rebuildLineupAfterBundleChange does: a channel whose pool is unchanged
    ' keeps today's schedule instead of being packed again.
    if reuse = invalid then NxClearManifests()
    ' The 1.0.36 defaults, once per install: an install from before has its former
    ' defaults written down here, before this build records the choices it reads,
    ' so the first load after the update does not see them change and build again.
    NxMigrateFranchiseDefaults(NxPlexRegistry().Read("librarySaved") = "1")
    ' The choices this build reads, for keepScheduling to compare.
    m.builtChoices = NxChoicesKey()
    exclusive = NxFilterExclusiveRules(config.exclusiveRules)
    clock = NxFilterClock()
    nowSec& = clock.nowSec
    ' Which server kind the items are from: an Emby Dolby Vision profile 5
    ' file goes on no channel.
    backend = NxSignedInKind()
    ' A display that can't show Dolby Vision leaves profile 5 off every
    ' channel, from any server (#69, source/guide/DolbyVision.brs).
    if not NxDisplayShowsDolbyVision() then
        before = items.Count()
        items = NxOnChannelsForDisplay(items, false)
        if items.Count() < before then print "library: this display doesn't show Dolby Vision: "; before - items.Count(); " profile 5 item(s) left off channels"
    end if
    ' What the franchise and collection steps read, as upstream's onChannels:
    ' the filter leaves those files out itself, and these must too.
    onChannels = items
    if backend = "emby" then
        onChannels = []
        for each it in items
            if not NxIsLeftOffChannels(it, backend) then onChannels.Push(it)
        end for
        print "library: Emby: "; items.Count() - onChannels.Count(); " Dolby Vision profile 5 item(s) left off channels"
    end if
    bundles = NxEnabledBundles()
    poolIds = NxPoolChannelIds(config, bundles)

    timer.Mark()
    setPhase("channels")
    ' Which pool channels still need a fresh filter pass: a reuse miss, or
    ' every pool channel when there is no saved build to reuse at all. Each
    ' gets its channel compiled once; NxFilterPoolsByServer then filters them
    ' one server's items at a time (I-065: several large servers combined
    ' into one array and filtered as one crashed a Streaming Stick 4K about
    ' 30 minutes in; one server of about 1,000 files worked), so no more of
    ' the filter's per-item cache is ever resident than the largest enabled
    ' server needs, instead of the sum of every enabled server's.
    fresh = []
    for each def in config.channels
        if poolIds.DoesExist(def.id.ToStr()) then
            matched = invalid
            if reuse <> invalid then matched = reuse[def.id.ToStr()]
            if matched = invalid then
                if reuse <> invalid then print "library: filtering channel "; def.id; " (no earlier result to reuse)"
                fresh.Push({ id: def.id.ToStr(), compiled: NxFilterChannel(def) })
            end if
        end if
    end for
    m.top.progress = "Building channels…"
    pools = NxFilterPoolsByServer(items, fresh, manifest, exclusive, clock, backend, NxFilterTopProgress(m.top))
    channels = []
    built = 0
    reused = 0
    for each def in config.channels
        ch = {
            id: def.id, number: def.number, name: NxToStr(def.name), colorHex: NxToStr(def.colorHex),
            minItems: def.minItems, isPremiereChannel: def.isPremiereChannel,
            timeRestrictions: def.timeRestrictions, enabled: true, built: false, pool: []
        }
        ' `enabled: def.enabled !== false`; comparing invalid to a Boolean is an error here.
        if type(def.enabled) = "Boolean" or type(def.enabled) = "roBoolean" then ch.enabled = def.enabled
        if poolIds.DoesExist(def.id.ToStr()) then
            built = built + 1
            matched = invalid
            if reuse <> invalid then matched = reuse[def.id.ToStr()]
            if matched = invalid then
                matched = pools[def.id.ToStr()]
                if matched = invalid then matched = []
            else
                reused = reused + 1
            end if
            ' The filter's own result, kept apart from what the franchise step
            ' adds, so a package switched on later reuses it (rebuildForBundles).
            ch.filtered = []
            ch.filtered.Append(matched)
            ch.pool = []
            ch.pool.Append(matched)
            ch.built = true
            minItems = 50
            if NxTruthy(def.minItems) then minItems = def.minItems
            ch.enabled = ch.pool.Count() >= minItems
        end if
        channels.Push(ch)
    end for
    m.top.bar = -1
    m.top.barCaption = ""
    print "library: built "; built; " channels ("; reused; " kept from the last build) in "; timer.TotalMilliseconds(); " ms"
    NxMemTraceNote("CHANNELS", built, "CHANNELS")
    setPhase("finishing")
    m.top.progress = ""

    ' FRANCHISES, as the Apple TV app has it (the web tuner doesn't call the
    ' builder): covered franchises join their classic's pool, and each found
    ' franchise switched on gets a channel from CH 310 that rides on the
    ' package's switch. The collections step below numbers them together with
    ' the franchise collections, so they join the lineup after it.
    franchiseRows = []
    franchiseOverCap = 0
    foundIDs = []
    franchiseBundleIDs = []
    fr = invalid
    defs = []
    for each bdl in NxList(config.bundles)
        if bdl.id = NxFranchisesBundleID() then franchiseBundleIDs = NxList(bdl.channelIDs)
    end for
    ' The static numbers: an install from before keeps every franchise channel it has
    ' until the numbers are frozen below (the defaults were written at the top of this
    ' build; source/guide/FranchiseChoices.brs).
    numberMap = NxSavedFranchiseNumbers()
    awaitFreeze = NxFranchiseAwaitFreeze()
    freezeWaits = false
    if NxHasValue(bundles, NxFranchisesBundleID()) then
        timer.Mark()
        m.top.progress = "Finding franchises…"
        defs = NxFranchiseDefinitions(NxFranchisesConfig(NxCacheRoot(), "pkg:/data/franchises.json").config)
        fr = NxFranchiseStep({
            channels: channels, items: onChannels, defs: defs,
            choices: NxSavedFranchiseChoices(), bundleChannelIDs: franchiseBundleIDs,
            manifest: manifest, exclusiveRules: exclusive, numberMap: numberMap, keepAll: awaitFreeze
        })
        franchiseRows = fr.rows
        franchiseOverCap = fr.overCap
        print "library: franchises: "; fr.found.Count(); " found, "; fr.channels.Count(); " switched on, "; fr.shortStock.Count(); " classics under 12 hours, in "; timer.TotalMilliseconds(); " ms"
    end if

    ' MY COLLECTIONS, read as the web tuner reads them and split as the Apple
    ' TV app splits them: a collection switched on airs outside every package,
    ' a movie series under FRANCHISES (CH 310-399, one pool with the found
    ' franchises, A to Z) and the rest under OTHER COLLECTIONS (CH 400-499). One that is a
    ' franchise the package already carries folds into it instead.
    timer.Mark()
    cl = NxCollectionsStep({
        channels: channels, raw: collections.raw, items: onChannels, serverKeys: collections.serverKeys,
        manifest: manifest, enabledKeys: NxSavedCollectionKeys(), numberMap: numberMap,
        franchise: fr, franchiseBundleIDs: franchiseBundleIDs, defs: defs
    })
    ' The numbers the pool now holds are remembered: a channel keeps its number when another
    ' comes or goes. An install from before 1.0.36 freezes today's numbers once, at the first
    ' build that has its franchises (the package on), never from a build that is dropped.
    if not loadStale() then
        enriched = not NxTruthy(m.guideLacksRows)
        action = NxFranchiseNumbersAction(awaitFreeze, fr <> invalid, items.Count(), enriched, FormatJson(NxFranchiseEncodeNumberMap(cl.numberMap)) <> FormatJson(NxFranchiseEncodeNumberMap(numberMap)))
        if awaitFreeze then print "library: the franchise numbers await their freeze; this build has its TMDB rows: "; enriched; ", so "; action
        if action = "freeze" then
            NxSaveFranchiseNumbers(cl.numberMap)
            NxFranchiseFreezeDone()
            print "library: froze "; cl.numberMap.Count(); " franchise numbers"
        else if action = "save" then
            NxSaveFranchiseNumbers(cl.numberMap)
        else if action = "wait" then
            freezeWaits = true
            print "library: the franchise numbers wait for the TMDB rows"
        end if
    end if
    for each ch in cl.found
        channels.Push(ch)
        foundIDs.Push(ch.id)
    end for
    franchiseOverCap = franchiseOverCap + cl.overCapFound
    collectionIDs = []
    franchiseCollectionIDs = []
    customCollectionIDs = []
    for each ch in cl.channels
        channels.Push(ch)
        collectionIDs.Push(ch.id)
        if NxToStr(ch.category) = "franchises" then franchiseCollectionIDs.Push(ch.id) else customCollectionIDs.Push(ch.id)
    end for
    print "library: collections: "; cl.rows.Count(); " listed, "; cl.folded.Count(); " folded into franchises, "; collectionIDs.Count(); " channels, "; cl.overCapFranchises; " franchise collections past CH 399, "; cl.overCapCustom; " others past CH 499, in "; timer.TotalMilliseconds(); " ms"
    for each f in cl.folded
        print "library: collection "; f.title; " ("; f.items; " items) folds into "; f.into; " by "; f.why
    end for
    timer.Mark()

    ' Found franchises and franchise collections show while the package is
    ' on, each by its own switch, and go with it when it is off, as on the
    ' Apple TV; its own channel list stays the seven classics, as upstream's
    ' Settings row reads.
    guideConfig = { bundles: [] }
    for each bdl in NxList(config.bundles)
        if bdl.id = NxFranchisesBundleID() and foundIDs.Count() + franchiseCollectionIDs.Count() > 0 then
            ids = []
            ids.Append(NxList(bdl.channelIDs))
            ids.Append(foundIDs)
            ids.Append(franchiseCollectionIDs)
            guideConfig.bundles.Push({ id: bdl.id, channelIDs: ids, activeMonths: bdl.activeMonths, seasonStart: bdl.seasonStart })
        else
            guideConfig.bundles.Push(bdl)
        end if
    end for
    ' Collection channels belong to no package; the web tuner shows them
    ' whenever they are built. Here they ride on a package that is always on.
    guideBundles = []
    guideBundles.Append(bundles)
    if customCollectionIDs.Count() > 0 then
        guideConfig.bundles.Push({ id: "nx-collections", channelIDs: customCollectionIDs })
        guideBundles.Push("nx-collections")
    end if
    ordered = NxGuideOrder(guideConfig, channels, guideBundles, clock)
    print "library: ordered in "; timer.TotalMilliseconds(); " ms"
    fingerprint = NxPoolsFingerprint(ordered)
    print "library: pools fingerprint "; fingerprint; " ("; ordered.Count(); " channels)"
    timer.Mark()
    ' Pools the same as the guide on screen's, on the same local day: its
    ' schedules are what scheduling would give, so they stand. A launch matching its saved guide scheduled both days again,
    ' 13 to 14 s at 123 channels on a Streaming Stick Plus (Discussion #8).
    ' The schedule keeps the time it was made, so a new hour since is
    ' re-checked by keepScheduling as ever.
    old = m.shownGuide
    sameSchedule = false
    NxSetWatershed(NxWatershedOn())
    NxSyncEpisodeOrder()
    builtAt& = nowSec&
    if shown and old <> invalid and not m.shownOtherBuild then
        if NxToStr(old.poolsFingerprint) = fingerprint and type(old.channels) = "roArray" and NxIsNumber(old.builtAt) then
            oldAt& = old.builtAt
            ' Scheduled with the WATERSHED switch as it is now, too.
            sameSchedule = NxLocalDay(oldAt&).dayKey = NxLocalDay(nowSec&).dayKey and (old.watershed = true) = NxWatershedSet()
            ' And with the EPISODE ORDER as it is now: a day packed under the other order is packed again.
            if sameSchedule and NxGuideEpisodeOrder(old) <> NxEpisodeOrder() then sameSchedule = false
        end if
    end if
    builtWatershed = NxWatershedSet()
    if sameSchedule then
        out = old.channels
        builtAt& = oldAt&
        print "library: pools match the guide on screen; its schedules stand"
    else
        setLineup(ordered)
        out = NxScheduleGuide(ordered, nowSec&)
        print "library: scheduled in "; timer.TotalMilliseconds(); " ms"
    end if
    NxMemTraceNote("SCHEDULE", out.Count(), "CHANNELS")
    ' The sidebar (NxGuideJumpTargets) jumps to the first channel shown of each
    ' package. FRANCHISES covers the classics, the found franchises and the
    ' franchise collections; the other collections get an entry of their own.
    bundleList = []
    for each bdl in NxList(config.bundles)
        entry = { id: bdl.id, name: NxToStr(bdl.name), channelIDs: NxList(bdl.channelIDs), activeMonths: bdl.activeMonths, seasonStart: bdl.seasonStart }
        if bdl.id = NxFranchisesBundleID() then
            jump = []
            jump.Append(entry.channelIDs)
            jump.Append(foundIDs)
            jump.Append(franchiseCollectionIDs)
            entry.jumpIDs = jump
        end if
        bundleList.Push(entry)
    end for
    ' Entries no package switch owns: collection channels ride on no package.
    jumps = []
    if customCollectionIDs.Count() > 0 then jumps.Push({ name: "MY COLLECTIONS", ids: customCollectionIDs })
    guide = {
        channels: out, builtAt: builtAt&, watershed: builtWatershed, episodeOrder: NxEpisodeOrder(), poolsFingerprint: fingerprint, items: items.Count(), bundles: bundleList, enabledBundles: bundles, jumps: jumps,
        franchises: franchiseRows, franchiseOverCap: franchiseOverCap, franchiseCapacity: NxFranchiseCapacity(),
        collections: { rows: cl.rows, overCap: cl.overCap, overCapFranchises: cl.overCapFranchises, overCapCustom: cl.overCapCustom,
            capacityFranchises: NxCollectionFranchiseCapacity(), capacityCustom: NxCollectionsCapacity(), scanned: collections.raw.Count(), failed: collections.failed }
    }
    ' Only hand over a refresh that differs, so an unchanged library leaves the
    ' screen alone. Before the saves, so a first run's guide doesn't wait on
    ' them.
    ' The package list counts too: a new package that is off changes no
    ' channel, but Settings has to show it.
    ' Compared with the task's own copy: each read of m.top.guide copies the
    ' whole guide out of the node.
    timer.Mark()
    matched = false
    if shown and old <> invalid and FormatJson(guide.channels) = FormatJson(old.channels) and FormatJson(guide.bundles) = FormatJson(old.bundles) and FormatJson(guide.franchises) = FormatJson(old.franchises) and FormatJson(guide.collections) = FormatJson(old.collections) then
        matched = true
        print "library: background refresh matches the saved guide"
    else if keepShown and shown and old <> invalid and NxList(guide.channels).Count() = 0 and NxList(old.channels).Count() > 0 then
        ' No channels under a guide that has some: the guide on screen
        ' stays, as when no server answers (loadLibrary).
        print "library: background refresh built no channels; the guide on screen stays"
        return { ordered: ordered, guide: guide, channels: channels, kept: true }
    else if loadStale() then
        print "library: this load was ended; its guide is not handed over"
        return { ordered: ordered, guide: guide, channels: channels, stale: true }
    else
        m.top.fromCache = false
        m.top.guide = guide
        m.shownGuide = guide
        m.top.status = "ready"
    end if
    if loadStale() then return { ordered: ordered, guide: guide, channels: channels, stale: true }
    print "library: compared and handed over in "; timer.TotalMilliseconds(); " ms"
    ' The saves, unless the file already holds this: a guide that matched the
    ' one on screen (so its packages, franchise and collection lists too) and
    ' kept its schedules, under the same key; for the pools, also from a build
    ' that filtered nothing new (the clock-read channels it did filter are
    ' never reused from the file). cachefs: can lose a file, so it must be there.
    fs = CreateObject("roFileSystem")
    timer.Mark()
    guideKey = NxGuideCacheKey(nowSec&, bundles, guide.watershed = true, NxGuideEpisodeOrder(guide))
    if matched and sameSchedule and m.savedGuideKey = guideKey and fs.Exists(NxGuideCachePath()) then
        print "library: the saved guide is this one; not saved again"
    else
        WriteAsciiFile(NxGuideCachePath(), FormatJson({ key: guideKey, guide: guide }))
        m.savedGuideKey = guideKey
        print "library: saved the guide in "; timer.TotalMilliseconds(); " ms"
    end if
    saveSeed(guide.channels)
    timer.Mark()
    poolsKey = NxPoolCacheKey(NxSeasonKey(guide.bundles, clock), guide.enabledBundles)
    if matched and sameSchedule and reuse <> invalid and m.savedPoolsKey = poolsKey and m.savedPoolsFingerprint = fingerprint and fs.Exists(NxPoolCachePath()) then
        print "library: the saved pools are these; not saved again"
    else
        NxSavePools(ordered, guide, clock, channels)
        m.savedPoolsKey = poolsKey
        m.savedPoolsFingerprint = fingerprint
        print "library: saved the pools in "; timer.TotalMilliseconds(); " ms; memory "; CreateObject("roAppMemoryMonitor").GetMemoryLimitPercent(); "% of the app's limit; "; NxFileKB(NxPoolCachePath()); " KB"
    end if
    return { ordered: ordered, guide: guide, channels: channels, freezeWaits: freezeWaits }
end function

' Stay up with the pools, re-checking schedules whenever asked (MainScene asks
' every 30 s, as upstream's rebuildAllSchedules runs): a time restriction
' lifting at 9 PM, or a new day, re-packs exactly as it would upstream.
sub keepScheduling(ordered as Object, guide as Object, builtChannels as Object, lib as Object)
    if loadStale() then return
    m.top.refreshed = true
    port = CreateObject("roMessagePort")
    m.top.ObserveField("reschedule", port)
    m.top.ObserveField("bundleRequest", port)
    ' A switch saved while this load was still running (a package, or a
    ' franchise or collection on the way out of Settings) was missed by the
    ' observer above: build for it now. Either way Settings hears which
    ' packages the guide holds.
    built = FormatJson(guide.enabledBundles)
    if FormatJson(NxEnabledBundles()) <> built or NxChoicesKey() <> m.builtChoices then
        got = rebuildForBundles(builtChannels, lib)
        if got <> invalid then
            ordered = got.ordered
            guide = got.guide
            builtChannels = got.channels
            built = FormatJson(guide.enabledBundles)
        else
            built = "rebuild"
        end if
    end if
    m.top.bundleBuilt = built
    last = FormatJson(guide.channels)
    ' What a schedule depends on besides the pools: the local day and hour
    ' (time restrictions go by the hour). The re-check skips while neither
    ' has moved; scheduling about 120 channels took a core for 9 to 10 s.
    lastHour = guideHourKey(guide)
    coverage = startCoverage(lib, builtChannels)
    while true
        ' Ended (sign-out, a switch, a newer load): nothing more is handed over.
        if loadStale() then return
        if coverage <> invalid and not coverage.reported then
            ' The count goes on between messages, a step at a time.
            msg = port.GetMessage()
            if msg = invalid then
                if NxCoverageStep(coverage.job, 100) then reportCoverage(coverage, lib, ordered, builtChannels)
            end if
        else
            msg = Wait(0, port)
        end if
        if msg = invalid then
            ' Nothing was waiting; the count took a step.
        else if type(msg) = "roSGNodeEvent" and msg.GetField() = "bundleRequest" then
            ' Several switches while one builds: the saved packages are read
            ' afresh each time, so one build covers every request queued
            ' behind it, and a request the guide already answers builds
            ' nothing. Eleven presses in a minute were eleven builds, the last
            ' six of them no-ops of 8 s each (Discussion #8).
            dropped = NxDrainBundleRequests(port)
            if FormatJson(NxEnabledBundles()) = FormatJson(guide.enabledBundles) and NxChoicesKey() = m.builtChoices then
                print "library: package change requested; the guide already has it ("; dropped; " more queued)"
                m.top.bundleBuilt = FormatJson(guide.enabledBundles)
            else
                print "library: package change requested ("; dropped; " more queued)"
                got = rebuildForBundles(builtChannels, lib)
                if got <> invalid then
                    ordered = got.ordered
                    guide = got.guide
                    builtChannels = got.channels
                    last = FormatJson(guide.channels)
                    lastHour = guideHourKey(guide)
                    m.top.bundleBuilt = FormatJson(guide.enabledBundles)
                    ' A franchise or collection channel switched on or off
                    ' moves the count; a package alone doesn't.
                    if coverage <> invalid and coverage.reported then reportCoverage(coverage, lib, ordered, builtChannels)
                else
                    m.top.bundleBuilt = "rebuild"
                end if
            end if
        else if type(msg) = "roSGNodeEvent" and hourKeyNow() <> lastHour then
            nowSec& = CreateObject("roDateTime").AsSeconds()
            lastHour = NxScheduleHourKey(nowSec&, NxWatershedSet(), NxEpisodeOrder())
            t = CreateObject("roTimespan")
            setLineup(ordered)
            channels = NxScheduleGuide(ordered, nowSec&)
            guide.watershed = NxWatershedSet()
            guide.episodeOrder = NxEpisodeOrder()
            ' What the re-check costs: about 120 channels took a core for 9 to 10 s.
            print "library: rescheduled "; channels.Count(); " channels in "; t.TotalMilliseconds(); " ms; memory "; NxMemoryLine()
            now = FormatJson(channels)
            if now <> last then
                last = now
                guide.channels = channels
                m.top.guide = guide
                m.top.status = "ready"
                print "library: schedules changed (new day or time restriction)"
            end if
            ' Each hour, so the seed keeps its budget for hours still to come
            ' on a TV left on, not ones that have aired.
            saveSeed(guide.channels)
        else if type(msg) = "roSGNodeEvent" and msg.GetField() = "reschedule" then
            followSeed(guide.channels)
        end if
    end while
end sub

' Sets the lineup for NxScheduleGuide, and the WATERSHED switch from the
' registry, so every schedule is built with the switch as it is now.
sub setLineup(ordered as Object)
    NxSetWatershed(NxWatershedOn())
    NxSyncEpisodeOrder()
    NxSetLineup(ordered)
end sub

' The re-check's key for a guide: its hour and the switch it was built with.
function guideHourKey(guide as Object) as String
    return NxScheduleHourKey(guide.builtAt, guide.watershed = true, NxGuideEpisodeOrder(guide))
end function

' The key now, with the switch and the EPISODE ORDER read afresh: a change in Settings reschedules
' on the next re-check, as a new hour does.
function hourKeyNow() as String
    NxSetWatershed(NxWatershedOn())
    return NxScheduleHourKey(CreateObject("roDateTime").AsSeconds(), NxWatershedSet(), NxSyncEpisodeOrder())
end function

' The coverage count for Settings' library line (#207,
' source/util/LibraryCoverage.brs), started once the guide is handed over;
' invalid for a library over NxCoverageMaxTitles, as on the Apple TV.
function startCoverage(lib as Object, builtChannels as Object) as Dynamic
    if lib.items.Count() = 0 then
        m.top.matchCounts = { state: "none" }
        return invalid
    end if
    if lib.items.Count() > NxCoverageMaxTitles() then
        print "library: coverage not counted: "; lib.items.Count(); " titles is over "; NxCoverageMaxTitles()
        m.top.matchCounts = { state: "none" }
        return invalid
    end if
    m.top.matchCounts = { state: "counting" }
    timer = CreateObject("roTimespan")
    f = { manifest: lib.manifest, exclusive: lib.exclusive, clock: NxFilterClock(), backend: NxSignedInKind(), dv: NxDisplayShowsDolbyVision() }
    job = NxCoverageStart(lib.items, lib.defs, builtChannels, f)
    return { job: job, timer: timer, reported: false, line: "" }
end function

' Saves the count for Settings and prints the COVERAGE line, when it differs
' from the last one reported.
sub reportCoverage(coverage as Object, lib as Object, ordered as Object, builtChannels as Object)
    defIds = {}
    for each def in lib.defs
        defIds[NxToStr(def.id)] = true
    end for
    dynamicPools = []
    for each ch in builtChannels
        if not defIds.DoesExist(NxToStr(ch.id)) then dynamicPools.Push(NxList(ch.pool))
    end for
    tally = CreateObject("roTimespan")
    cov = NxCoverageTally(coverage.job, dynamicPools)
    tallyMs = tally.TotalMilliseconds()
    ' Each channel's count is the library's, so a later report (a franchise or
    ' collection switched) leaves it as it is.
    if not coverage.reported then m.top.matchCounts = { state: "counted", byId: coverage.job.counts }
    onAir = {}
    onAir.SetModeCaseSensitive()
    for each ch in ordered
        for each it in NxList(ch.pool)
            onAir[NxCoverageKey(it)] = true
        end for
    end for
    line = NxCoverageReport(cov, onAir.Count())
    if line = coverage.line then return
    coverage.line = line
    first = not coverage.reported
    coverage.reported = true
    heldAt& = lib.heldAt
    NxSaveLibraryCoverage(cov, heldAt&)
    if first then
        print "library: coverage counted in "; coverage.timer.TotalMilliseconds(); " ms ("; coverage.job.reused; " channels' filter results reused, "; coverage.job.filtered; " filtered; "; coverage.job.steps; " steps, the longest "; coverage.job.longestMs; " ms; tallied in "; tallyMs; " ms); memory "; NxMemoryLine()
    end if
    print line
end sub

' The cold-boot seed (source/guide/ColdBootSeed.brs) for the channel a launch
' opens on, written when it changed: a registry write is a flash write, and
' an unchanged hour gives the same text.
sub saveSeed(channels as Object)
    ch = NxSeedChannel(channels, NxChannelToOpen(NxLastChannelRegistry(), channels))
    if ch <> invalid then m.seedChannelId = NxToStr(ch.id)
    text = NxSeedFrom(ch, CreateObject("roDateTime").AsSeconds(), NxBuildKey(), NxSeedBudget())
    ' Each launch starts a task, so the first save compares with the registry.
    if m.savedSeed = "" then m.savedSeed = NxSeedRead()
    if text = "" or text = m.savedSeed then return
    if NxSeedWrite(text) then
        m.savedSeed = text
        print "library: saved channel "; m.seedChannelId; "'s next airings for a cold start ("; NxUtf8Bytes(text); " bytes)"
    end if
end sub

' On a re-check inside the same hour: the seed again only when the channel a
' launch opens on is another one (the viewer tuned a channel, or switched
' OPEN ON LAST CHANNEL, #230), so a cold start plays the channel a launch
' opens. MainScene asks every 30 s, so the seed follows within that.
sub followSeed(channels as Object)
    ch = NxSeedChannel(channels, NxChannelToOpen(NxLastChannelRegistry(), channels))
    if ch = invalid or NxToStr(ch.id) = m.seedChannelId then return
    saveSeed(channels)
end sub

' Takes the bundleRequest events waiting on the port, and returns how many.
' Anything else waiting there is a 30 s re-check, which the next one repeats.
function NxDrainBundleRequests(port as Object) as Integer
    n = 0
    msg = port.GetMessage()
    while msg <> invalid
        if type(msg) = "roSGNodeEvent" and msg.GetField() = "bundleRequest" then n = n + 1
        msg = port.GetMessage()
    end while
    return n
end function

' keepScheduling for a saved guide the background refresh couldn't follow
' with a library (no server reached, or its scan failed). The task stays up,
' so Settings and the 30 s re-check still have someone listening: a package
' switch needs the library, so it is answered "rebuild", and a new hour or
' day schedules from the saved pools, read the first time one is needed.
sub keepSavedGuide()
    if loadStale() then return
    m.top.refreshed = true
    m.top.matchCounts = { state: "none" }
    port = CreateObject("roMessagePort")
    m.top.ObserveField("reschedule", port)
    m.top.ObserveField("bundleRequest", port)
    guide = m.shownGuide
    if FormatJson(NxEnabledBundles()) <> FormatJson(guide.enabledBundles) then
        m.top.bundleBuilt = "rebuild"
    else
        m.top.bundleBuilt = FormatJson(guide.enabledBundles)
    end if
    ordered = invalid
    lastHour = guideHourKey(guide)
    while true
        msg = Wait(0, port)
        if type(msg) = "roSGNodeEvent" and msg.GetField() = "bundleRequest" then
            print "library: package change needs a full rebuild: the background refresh has no library"
            m.top.bundleBuilt = "rebuild"
        else if type(msg) = "roSGNodeEvent" and hourKeyNow() <> lastHour then
            nowSec& = CreateObject("roDateTime").AsSeconds()
            lastHour = NxScheduleHourKey(nowSec&, NxWatershedSet(), NxEpisodeOrder())
            if ordered = invalid then
                clock = NxFilterClock(nowSec&)
                fromPools = NxGuideFromSavedPools(nowSec&, guide.enabledBundles)
                if fromPools <> invalid then
                    ordered = fromPools.ordered
                    guide = fromPools.guide
                end if
            end if
            if ordered = invalid then
                print "library: no saved pools to schedule the new hour from; the guide stays as it is"
            else
                setLineup(ordered)
                guide.channels = NxScheduleGuide(ordered, nowSec&)
                guide.watershed = NxWatershedSet()
                guide.episodeOrder = NxEpisodeOrder()
                m.top.guide = guide
                m.top.status = "ready"
                print "library: saved guide rescheduled from the saved pools (new day or time restriction)"
            end if
            saveSeed(guide.channels)
        else if type(msg) = "roSGNodeEvent" and msg.GetField() = "reschedule" then
            followSeed(guide.channels)
        end if
    end while
end sub

' A package switched on or off in Settings, as upstream's
' rebuildLineupAfterBundleChange: only channels that weren't built last time
' (prev: buildGuide's channels, the guide's and those too small for it) are
' filtered, from the library the load kept in memory (lib); every other
' channel keeps its filtered pool. The franchise, collection, order and
' schedule steps run as in a full build. Returns buildGuide's result, or
' invalid when the servers on have changed since the load (Settings then
' rebuilds the whole guide).
function rebuildForBundles(prev as Object, lib as Object) as Dynamic
    timer = CreateObject("roTimespan")
    if lib.serversOn <> NxSavedServersOnKey() then
        print "library: package change needs a full rebuild: the servers on changed"
        return invalid
    end if
    config = NxChannelsConfig(NxCacheRoot(), "pkg:/data/channels.json").config
    manifest = ParseJson(ReadAsciiFile("pkg:/data/channels-memberships.json"))
    reuse = {}
    for each ch in prev
        if ch.filtered <> invalid then reuse[ch.id.ToStr()] = ch.filtered
    end for
    print "library: package change: "; lib.items.Count(); " items in memory; memory "; NxMemoryLine()
    built = buildGuide(lib.items, config, manifest, lib.collections, true, reuse)
    for each it in lib.items
        NxFilterForget(it)
    end for
    print "library: package change built in "; timer.TotalMilliseconds(); " ms; memory "; NxMemoryLine()
    resaveClearedLibrary(lib)
    return built
end function

' cachefs: lives in RAM, and the OS takes it back when it needs the space
' (twice in 25 minutes on a Streaming Stick Plus, Discussion #8): a server
' whose saved library has gone is saved again from memory, so the next
' launch doesn't have to read the whole server, and so is the enrichment
' cache, or the next launch asks Supabase for every TMDB id again (1,928 ids,
' 16.8 s on a Streaming Stick Plus). The guide and pools are written by every
' build anyway.
sub resaveClearedLibrary(lib as Object)
    c = lib.enrichCache
    if c <> invalid then
        if c.loaded and type(c.rows) = "roAssociativeArray" then
            if c.rows.Count() > 0 and not CreateObject("roFileSystem").Exists(c.path) then
                t = CreateObject("roTimespan")
                WriteAsciiFile(c.path, FormatJson(c.rows))
                print "library: the enrichment cache was gone; saved "; c.rows.Count(); " records again in "; t.TotalMilliseconds(); " ms"
            end if
        end if
    end if
    snapDir = NxSnapshotDir()
    snap = NxSnapshotReadMeta(snapDir)
    for each s in lib.saves
        if type(snap.servers[s.key]) <> "roAssociativeArray" then
            t = CreateObject("roTimespan")
            fs = CreateObject("roFileSystem")
            print "library: server "; s.index; "'s saved library is gone (dir has "; ListDir(snapDir).Count(); " files, saved guide "; fs.Exists(NxGuideCachePath()); ", pools "; fs.Exists(NxPoolCachePath()); ", enrichment cache "; fs.Exists(NxCacheRoot() + "/nostalgex-enrichment.json"); "); saving it again"
            ' Its first save time, so it still ages out a day after the scan.
            ' From JSON it may be an Integer or a Double.
            savedAt& = s.savedAt
            NxSnapshotSaveServer(snapDir, snap, s.key, lib.items, s.index, s.collections, s.signature, savedAt&, NxNumberOr0(s.skipped), NxNumberOr0(s.cutRead), NxNumberOr0(s.cutOf))
            print "library: saved server "; s.index; "'s library again in "; t.TotalMilliseconds(); " ms"
        end if
    end for
end sub

' The app's memory use, for the package-change log: percent of its limit and
' KB still available to it.
function NxMemoryLine() as String
    mon = CreateObject("roAppMemoryMonitor")
    return mon.GetMemoryLimitPercent().ToStr() + "%, " + mon.GetChannelAvailableMemory().ToStr() + " KB free"
end function

' SHA-1 of each guide channel's id and its pool's items, in library order,
' first 12 hex digits: a package built on its own must match a full build of
' the same packages. Item keys only; no titles or addresses.
function NxPoolsFingerprint(ordered as Object) as String
    d = CreateObject("roEVPDigest")
    d.Setup("sha1")
    for each ch in ordered
        keys = [NxToStr(ch.id)]
        for each it in ch.pool
            keys.Push(NxToStr(it.ratingKey) + "@" + NxToStr(it.serverIndex))
        end for
        b = CreateObject("roByteArray")
        b.FromAsciiString(keys.Join(",") + Chr(10))
        d.Update(b)
    end for
    return Left(d.Final(), 12)
end function

' NxScanServerFor under the stall watch: MainScene watches scanning and
' scanAnswers, and the server requests (NxServerWait) end early once it
' sets stopWaiting. info.stopped gets who stopped it ("viewer" or "stall"),
' or "". MainScene sets stopWaiting only while scanning is true.
function scanUnderWatch(server as Object, index as Integer, info as Object) as Dynamic
    m.top.stopWaiting = ""
    m.top.scanAnswers = 0
    m.nxLoadWatch = m.top
    m.top.scanning = true
    got = NxScanServerFor(server, index, m.top, info)
    info.stopped = m.top.stopWaiting
    m.nxLoadWatch = invalid
    m.top.scanning = false
    m.top.stopWaiting = ""
    return got
end function

' Progress on the loading screen while NxFilterPoolsByServer works through
' the enabled servers: one tick per server done, since I-065's fix moved the
' heavy per-item work there instead of once per channel.
function NxFilterTopProgress(top as Object) as Object
    return {
        top: top,
        report: sub(done as Integer, total as Integer)
            m.top.progress = "Building channels: server " + done.ToStr() + " of " + total.ToStr()
            if total > 0 then
                m.top.bar = done / total
                m.top.barCaption = "Server " + done.ToStr() + " of " + total.ToStr()
            end if
        end sub
    }
end function

' A new step on the loading screen's rail; the last step's bar goes with it.
sub setPhase(phase as String)
    m.top.bar = -1
    m.top.barCaption = ""
    m.top.phase = phase
    ' The block's line under the count says which step follows the read.
    stepName = NxLoadStepName(phase)
    if stepName <> "" then m.top.loadInfo = { titles: NxScanTitlesRead(), name: stepName, done: -1, total: 0 }
end sub

sub fail(message as String)
    m.top.message = message
    m.top.status = "error"
    print "library: "; message
end sub

' The library sections on the signed-in servers, for the picker shown before the
' first scan (LibraryPickerView, I-092). Never fails the sign-in: any trouble gives
' an empty list, and the scan starts without the picker. A Plex server is checked
' first, as the load does, and Jellyfin is asked twice, plain and with the hidden
' libraries, so the ones the viewer hides on the server are marked (Emby once).
sub listSections()
    reg = NxPlexRegistry()
    servers = ParseJson(reg.Read("servers"))
    out = []
    if type(servers) = "roArray" and servers.Count() > 0 then
        on = NxServersOn(servers, NxSavedServerChoices())
        if NxSignedInKind() = "plex" then NxPlexResolveSaved(servers, on)
        for i = 0 to servers.Count() - 1
            s = servers[i]
            if on[i] and NxToStr(s.uri) <> "" then
                kind = NxServerKind(s)
                if kind = "plex" then
                    err = { auth: false }
                    mc = NxPlexGetContainer(s, "/library/sections", err)
                    if mc <> invalid then out.Append(NxPlexSectionRefs(s, mc.Directory))
                else
                    userId = NxToStr(s.userId)
                    fetcher = NxMbFetcher(s)
                    plain = fetcher.getJSON(NxMbViewsPath(kind, userId, false))
                    ' Emby has no includeHidden and no hidden libraries: one ask.
                    all = invalid
                    if kind <> "emby" then all = fetcher.getJSON(NxMbViewsPath(kind, userId, true))
                    shown = invalid
                    if plain <> invalid then shown = plain.Items
                    hiddenList = invalid
                    if all <> invalid then hiddenList = all.Items
                    if shown <> invalid or hiddenList <> invalid then out.Append(NxMbListSections(s, shown, hiddenList))
                end if
            end if
        end for
    end if
    print "sections: "; out.Count(); " library sections listed on "; NxPlexRegistry().Read("kind")
    m.top.sections = out
    m.top.status = "done"
end sub

' True when this load was ended (source/util/LoadEpoch.brs).
function loadStale() as Boolean
    return NxLoadStale(m.epoch)
end function
