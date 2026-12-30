' Plex library loader, ported from Nostalgex's web tuner.
'
' Copyright (c) 2024 Chad Mueller / Muell Haus Inc. (Nostalgex), MIT License.
' Port copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' Source: plex-tuner.html scanOnePlexServer, fetchPlexSectionPaged,
' pickBestVersion and resolutionHeight, and parseMusicVideoFromPlex from
' scripts/nostalgex-music-brainz.js. Items come out in upstream's order
' (section, then show, then episode), because the schedule starts from that
' order (the pools stay in library order, as the Apple TV's loaders build
' them), and with upstream's fields and fallbacks.
'
' Differences, none of which reach the filter or schedule:
'   - Items carry `serverIndex`, not upstream's serverUrl and serverToken: the
'     token stays in the registry, never on an item.
'   - `meta` (a display string) is built by the guide, not here.
'   - Items also carry the chosen version's videoCodec, audioCodec,
'     videoProfile and audioChannels, for the player's direct-play decision
'     (source/util/DirectPlay.brs), and episodes their season and episode
'     numbers, for the info panel. No rule reads them.
'   - Shows' episodes are fetched five at a time, as upstream's are, and kept
'     in show order as its Promise.all keeps them; other requests run one at
'     a time. A failed fetch gets three tries here.
'   - MusicBrainz/Deezer enrichment of music videos is not ported yet.
'   - Items don't carry upstream's `serverID`. Its server collections key
'     items by server through it; here they use `serverIndex`
'     (source/collections/Collections.brs).

' One GET against a server: its home-network address when there is one,
' else HTTPS, with up to three tries, since a home network can drop a
' request. Two failures on the home-network address drop it for the rest of
' the load (on the server object only: the next load starts from the saved
' address again). Returns the MediaContainer, or invalid. Sets err.auth when the
' server rejected the token, and err.code to the last try's status (negative when
' nothing answered: -28 is a timeout).
function NxPlexGetContainer(server as Object, path as String, err = invalid as Dynamic, timeoutMs = 15000 as Integer) as Dynamic
    base = NxPlexBase(server)
    for attempt = 1 to 3
        res = NxPlexServerGet(base + path, NxToStr(server.accessToken), timeoutMs)
        ' A scan told to stop waiting keeps an answer that came, and tries
        ' nothing again.
        if NxLoadStopped() and (res.code < 200 or res.code > 299) then
            if err <> invalid then err.code = res.code
            return invalid
        end if
        if res.code = 401 or res.code = 403 or (res.code >= 200 and res.code <= 299) then exit for
        print "plex: a library request failed ("; res.code; "), try "; attempt; " of 3"
        if attempt = 2 and base <> NxToStr(server.uri) then
            ' The home-network address stays dropped for the rest of this load,
            ' so each later request doesn't spend two tries on it first.
            base = NxToStr(server.uri)
            server.lanUri = ""
            print "plex: the home-network address failed twice; using HTTPS for the rest of this load"
        end if
    end for
    if err <> invalid then err.code = res.code
    if res.code = 401 or res.code = 403 then
        if err <> invalid then err.auth = true
        return invalid
    end if
    return NxPlexContainerOf(res)
end function

' The server's home-network address when there is one, else its HTTPS one.
function NxPlexBase(server as Object) as String
    if NxTruthy(server.lanUri) then return server.lanUri
    return NxToStr(server.uri)
end function

' A response's MediaContainer, or invalid unless it answered 2xx with one.
function NxPlexContainerOf(res as Object) as Dynamic
    if res.code < 200 or res.code > 299 then return invalid
    if type(res.json) <> "roAssociativeArray" then return invalid
    if type(res.json.MediaContainer) <> "roAssociativeArray" then return invalid
    return res.json.MediaContainer
end function

function NxMinInt(a as Integer, b as Integer) as Integer
    if a < b then return a
    return b
end function

' Whether a MediaContainer says it holds nothing (size or totalSize 0): the one answer with no list in it that is a real answer.
' Plex leaves the list out of an empty section, show or server, so an answer with no list that does not say so is a failed read
' (I-162: a success with no list read as "no libraries" replaced a saved guide with an empty one).
function NxPlexSaysEmpty(mc as Object) as Boolean
    if NxIsNumber(mc.size) and mc.size = 0 then return true
    if NxIsNumber(mc.totalSize) and mc.totalSize = 0 then return true
    return false
end function

' Every item in a section, 300 at a time, as fetchPlexSectionPaged. invalid
' if a page fails or has no list in it (upstream throws and skips the section), except when the
' scan was told to stop waiting: then the pages read so far, as the Apple
' TV's fetchSectionItemsPaged keeps them. includeGuids=1 puts
' the `Guid` list (`tmdb://603`, ...) on each item; without it, a library on
' Plex's current agents has only `plex://` guids and no TMDB ids. `outcome`, if given, gets `short`
' ({ count, total }, NxShortRead) when the list ended before the server's own total.
function NxPlexSectionItems(server as Object, key as String, outcome = invalid as Dynamic) as Dynamic
    pageSize = 300
    all = []
    start = 0
    while true
        mc = NxPlexGetContainer(server, "/library/sections/" + key + "/all?includeGuids=1&X-Plex-Container-Start=" + start.ToStr() + "&X-Plex-Container-Size=" + pageSize.ToStr(), invalid, 30000)
        if mc = invalid then
            if NxLoadStopped() then return all
            return invalid
        end if
        if type(mc.Metadata) <> "roArray" and not NxPlexSaysEmpty(mc) then
            print "plex: a section answered with no list in it; reading it as failed"
            if NxLoadStopped() then return all
            return invalid
        end if
        page = NxList(mc.Metadata)
        all.Append(page)
        if page.Count() = 0 then
            if NxIsNumber(mc.totalSize) and outcome <> invalid and all.Count() < mc.totalSize then outcome.short = NxShortRead(all.Count(), mc.totalSize)
            exit while
        end if
        if NxIsNumber(mc.totalSize) then
            if all.Count() >= mc.totalSize then exit while
        else if page.Count() < pageSize then
            exit while
        end if
        start = start + pageSize
    end while
    return all
end function

' The memory guard's reading for a Plex scan: what NxMbFetcher answers for Jellyfin and Emby (-1, never
' full, where the TV gives none).
function NxPlexGuardFetcher() as Object
    return {
        memoryPercent: function() as Integer
            return NxMemPercentSafe()
        end function
    }
end function

' One film (or other non-show) section read a page at a time, each page made into records at once and
' dropped, stopping at totalSize, an empty page, a failed page (invalid: the section is skipped, as upstream
' skips it) or a full memory (I-091). Returns { seen, total, cut, short } (short: NxShortRead when the list ended before totalSize, else invalid) or invalid. A scan told to stop waiting
' keeps the pages read, as NxPlexSectionItems does.
function NxPlexScanPages(server as Object, section as Object, serverIndex as Integer, isMusicVideoSection as Boolean, musicGenre as Object, out as Object, guard as Object, progress as Dynamic) as Dynamic
    pageSize = 300
    start = 0
    seen = 0
    total = 0
    short = invalid
    title = NxToStr(section.title)
    while true
        mc = NxPlexGetContainer(server, "/library/sections/" + NxToStr(section.key) + "/all?includeGuids=1&X-Plex-Container-Start=" + start.ToStr() + "&X-Plex-Container-Size=" + pageSize.ToStr(), invalid, 30000)
        if mc = invalid then
            if NxLoadStopped() then return { seen: seen, total: seen, cut: false, short: invalid }
            return invalid
        end if
        ' A success with no list in it, that does not say the section is empty, is a failed read (I-162).
        if type(mc.Metadata) <> "roArray" and not NxPlexSaysEmpty(mc) then
            print "plex: a section answered with no list in it; reading it as failed"
            if NxLoadStopped() then return { seen: seen, total: seen, cut: false, short: invalid }
            return invalid
        end if
        rows = NxList(mc.Metadata)
        for each raw in rows
            it = NxPlexMovieItem(raw, section, isMusicVideoSection, musicGenre)
            if it <> invalid then
                it.serverIndex = serverIndex
                out.Push(it)
            end if
        end for
        seen = seen + rows.Count()
        total = seen
        if NxIsNumber(mc.totalSize) then total = mc.totalSize
        if NxIsNumber(mc.totalSize) then
            NxScanReport(progress, out.Count(), title, NxMinInt(seen, total), total)
        else
            NxScanReport(progress, out.Count(), title)
        end if
        if rows.Count() = 0 then
            ' The list ended before the server's own total: some of the section did not come (I-162).
            if NxIsNumber(mc.totalSize) and seen < mc.totalSize then short = NxShortRead(seen, mc.totalSize)
            exit while
        end if
        if NxIsNumber(mc.totalSize) then
            if seen >= mc.totalSize then exit while
        else if rows.Count() < pageSize then
            exit while
        end if
        if NxScanMemoryFull(guard, out.Count()) then return { seen: seen, total: total, cut: true, short: invalid }
        start = start + pageSize
    end while
    if progress <> invalid then
        progress.progress = title + ": " + seen.ToStr() + " items"
        progress.bar = -1
    end if
    return { seen: seen, total: total, cut: false, short: short }
end function

' How many titles a section holds, from a request for none (the answer's totalSize), or 0 when the server
' won't say. A show section counts its episodes (type 4), the titles the scan makes of it.
function NxPlexSectionTotal(server as Object, section as Object) as Integer
    kind = ""
    if section.type = "show" then kind = "type=4&"
    mc = NxPlexGetContainer(server, "/library/sections/" + NxToStr(section.key) + "/all?" + kind + "X-Plex-Container-Start=0&X-Plex-Container-Size=0")
    if type(mc) = "roAssociativeArray" then
        if NxIsNumber(mc.totalSize) then return mc.totalSize
    end if
    return 0
end function

' A scan that stopped for a full memory says how far it got and how many titles the server holds: what it
' has read, `leftHere` more in the section it stopped in, and every section after it (I-091, as the
' Jellyfin scan's NxMbNoteCut).
sub NxPlexNoteCut(server as Object, sections as Object, at as Integer, out as Object, leftHere as Integer)
    total = out.Count() + leftHere
    for v = at + 1 to sections.Count() - 1
        total = total + NxPlexSectionTotal(server, sections[v])
    end for
    NxScanCapSet(out.Count(), total)
    print "plex: memory is at "; NxScanMemoryCeiling(); "% of the limit, stopped at "; out.Count(); " of "; total; " titles"
end sub

' Port of LibraryChangeSignature.signature: each section's updatedAt and
' contentChangedAt (scannedAt is left out, since a scheduled scan bumps it
' when nothing changed). invalid when a section carries neither, so an
' unobservable library is never called unchanged.
function NxLibrarySignature(serverKey as String, sections as Object) as Dynamic
    parts = []
    for each s in sections
        if type(s) <> "roAssociativeArray" then return invalid
        if s.updatedAt = invalid and s.contentChangedAt = invalid then return invalid
        u = "0"
        if s.updatedAt <> invalid then u = NxToStr(s.updatedAt)
        c = "0"
        if s.contentChangedAt <> invalid then c = NxToStr(s.contentChangedAt)
        parts.Push(NxToStr(s.key) + "=u" + u + "/c" + c)
    end for
    if parts.Count() = 0 then return invalid
    parts.Sort()
    return serverKey + ":" + parts.Join(",")
end function

' The server's library signature now, from one small request; invalid when
' it can't be read or observed.
function NxPlexServerSignature(server as Object) as Dynamic
    mc = NxPlexGetContainer(server, "/library/sections")
    if mc = invalid then return invalid
    return NxLibrarySignature(NxToStr(server.machineIdentifier), NxList(mc.Directory))
end function

' All of a server's playable items. `progress`, if given, is a node whose
' `progress` string field shows how far the scan has got, and `bar` and
' `barCaption` how far through a section's shows. Returns invalid
' when the server rejected the token or its section list failed, as
' upstream's scan throws. `info`, if given, gets the library's `signature`
' as the scan found it (NxLibrarySignature). A scan told to stop waiting
' (NxLoadStopped) returns what it has read, as the Apple TV's
' LibraryScanInterrupted carries it.
function NxPlexScanServer(server as Object, serverIndex as Integer, progress = invalid as Dynamic, info = invalid as Dynamic, deselected = invalid as Dynamic) as Dynamic
    err = { auth: false }
    mc = NxPlexGetContainer(server, "/library/sections", err)
    if mc = invalid then return invalid
    ' A success with no list of libraries in it is a failed read, not a server with none (I-162), unless it says it holds none.
    if type(mc.Directory) <> "roArray" and not NxPlexSaysEmpty(mc) then
        print "plex: the library list answered with no list in it; reading it as failed"
        return invalid
    end if
    sections = NxList(mc.Directory)
    serverKey = NxToStr(server.machineIdentifier)
    if serverKey = "" then serverKey = "s" + serverIndex.ToStr()
    if info <> invalid then info.signature = NxLibrarySignature(NxToStr(server.machineIdentifier), sections)
    ' The libraries the viewer turned off are never read (I-092).
    NxScanSectionsAdd(NxPlexSectionRefs(server, sections))
    sections = NxSectionsKept(sections, deselected, server.machineIdentifier, "key")
    mvSection = CreateObject("roRegex", "music.?video|^music$|^mv[s]?$", "i")
    musicGenre = CreateObject("roRegex", "music", "i")

    out = []
    guard = NxPlexGuardFetcher()
    for sectionAt = 0 to sections.Count() - 1
        section = sections[sectionAt]
        ' A full memory ends the scan: no section after the one it stopped in (I-091, as the Jellyfin scan).
        if NxScanCapped() > 0 then exit for
        ' A last page that took memory past the ceiling ends its section without a check (it is made between pages):
        ' the cut is here, the sections left counted (N-090).
        if sectionAt > 0 and NxScanMemoryFull(guard, out.Count()) then
            NxPlexNoteCut(server, sections, sectionAt - 1, out, 0)
            exit for
        end if
        title = NxToStr(section.title)
        sectionStart = out.Count()
        NxScanReport(progress, out.Count(), title)
        isMusicVideoSection = mvSection.IsMatch(title.Trim())
        ' What the section's items carry as librarySource, for a gap that is carried from the saved library.
        source = "movie"
        if section.type = "show" then source = "tv"
        if isMusicVideoSection then source = "musicVideo"
        shortList = invalid
        if section.type = "show" then
            outcome = {}
            items = NxPlexSectionItems(server, NxToStr(section.key), outcome)
            shortList = outcome.short
        else
            ' Records are made a page at a time and the raw page dropped: a whole section of raw rows
            ' (6 to 10 KB each, with the Media and Stream lists) held beside its records was most of a big
            ' server's peak.
            read = NxPlexScanPages(server, section, serverIndex, isMusicVideoSection, musicGenre, out, guard, progress)
            if read = invalid then
                items = invalid
            else
                items = []
                shortList = read.short
                if read.cut then NxPlexNoteCut(server, sections, sectionAt, out, read.total - read.seen)
            end if
        end if
        if items = invalid then
            while out.Count() > sectionStart
                out.Pop()
            end while
            print "plex: skipped a section that failed to load"
            if not NxLoadStopped() then NxScanGapLibrary(serverKey, NxToStr(section.key), title, source, 0, invalid)
        else
            if section.type = "show" then
                ' Episodes are fetched five shows at a time, as upstream's
                ' BATCH_SIZE, and kept in show order. A show whose fetch
                ' failed gets the usual three tries on its own.
                batch = 25
                for b = 0 to items.Count() - 1 step batch
                    shows = []
                    urls = []
                    for s = b to NxMinInt(b + batch, items.Count()) - 1
                        shows.Push(items[s])
                        urls.Push(NxPlexBase(server) + "/library/metadata/" + NxToStr(items[s].ratingKey) + "/allLeaves")
                    end for
                    answers = NxPlexServerGetMany(urls, NxToStr(server.accessToken), 5)
                    for s = 0 to shows.Count() - 1
                        show = shows[s]
                        showGenres = NxTags(show.Genre)
                        ' Episodes take the show's TMDB id, as on tvOS: allLeaves
                        ' carries no show Guid list.
                        showTmdb = NxParseTmdbIdFromPlex(show, false)
                        leaves = NxPlexContainerOf(answers[s])
                        if leaves = invalid and not NxLoadStopped() then leaves = NxPlexGetContainer(server, "/library/metadata/" + NxToStr(show.ratingKey) + "/allLeaves")
                        ' A success with no list that does not say the show has no episodes is a failed read too (I-162).
                        if leaves <> invalid then
                            if type(leaves.Metadata) <> "roArray" and not NxPlexSaysEmpty(leaves) then leaves = invalid
                        end if
                        if leaves <> invalid then
                            episodes = NxList(leaves.Metadata)
                            for each ep in episodes
                                it = NxPlexEpisodeItem(ep, show, showGenres, showTmdb, isMusicVideoSection)
                                if it <> invalid then
                                    it.serverIndex = serverIndex
                                    out.Push(it)
                                end if
                            end for
                            if NxIsNumber(leaves.totalSize) and leaves.totalSize > episodes.Count() then
                                NxScanGapShow(serverKey, NxToStr(show.ratingKey), NxToStr(show.title), episodes.Count(), NxShortRead(episodes.Count(), leaves.totalSize))
                            end if
                        else if not NxLoadStopped() then
                            NxScanGapShow(serverKey, NxToStr(show.ratingKey), NxToStr(show.title), 0, invalid)
                        end if
                    end for
                    answers = invalid
                    NxScanReport(progress, out.Count(), title, NxMinInt(b + batch, items.Count()), items.Count())
                    if progress <> invalid then
                        progress.progress = title + ": " + NxMinInt(b + batch, items.Count()).ToStr() + " of " + items.Count().ToStr() + " shows"
                        progress.bar = NxMinInt(b + batch, items.Count()) / items.Count()
                        progress.barCaption = NxMinInt(b + batch, items.Count()).ToStr() + " of " + items.Count().ToStr() + " shows"
                    end if
                    if NxLoadStopped() then exit for
                    if NxScanMemoryFull(guard, out.Count()) and b + batch < items.Count() then
                        leftHere = NxPlexSectionTotal(server, section) - (out.Count() - sectionStart)
                        if leftHere < 0 then leftHere = 0
                        NxPlexNoteCut(server, sections, sectionAt, out, leftHere)
                        exit for
                    end if
                end for
            end if
            ' Every item says which library it came from, so a read that loses this library keeps exactly its items (I-162).
            NxScanLibraryRange(NxToStr(section.key), sectionStart, out.Count())
            ' A list that ended before the server's own total: some of this section did not come (I-162).
            if shortList <> invalid and not NxLoadStopped() then NxScanGapLibrary(serverKey, NxToStr(section.key), title, source, out.Count() - sectionStart, shortList)
            if not NxLoadStopped() then NxPlexStampDovi(out, sectionStart, NxToStr(section.key), NxToStr(section.type), NxDisplayShowsDolbyVision(), { server: server, get: function(key as String, kind as String) as Object
                return NxPlexDoviProfiles(m.server, key, kind)
            end function })
        end if
        if NxLoadStopped() then exit for
    end for
    return out
end function

' Sets doviProfile on a section's items (out[start] onwards) from one more
' request (profiles.get(sectionKey, sectionType), NxPlexDoviProfiles). Only
' a display that can't show Dolby Vision reads the profile
' (NxLeftOffForDisplay), so one that can makes no request. Returns whether
' it asked.
function NxPlexStampDovi(out as Object, start as Integer, sectionKey as String, sectionType as String, displayDolbyVision as Boolean, profiles as Object) as Boolean
    if displayDolbyVision or out.Count() <= start then return false
    found = profiles.get(sectionKey, sectionType)
    if found.Count() > 0 then
        for i = start to out.Count() - 1
            p = found[NxToStr(out[i].ratingKey)]
            if p <> invalid then out[i].doviProfile = p
        end for
    end if
    return true
end function

' A section's Dolby Vision profiles, { ratingKey: profile } (#69). The
' listing carries no stream details, so one more request asks for just its
' Dolby Vision items (dovi=1) with their streams. Measured on Plex 1.43.5
' (2026-10-26): dovi=1 lists the profile 5 and 8 files, and type=4 the
' episodes of a show section (without it, a show section lists none).
function NxPlexDoviProfiles(server as Object, sectionKey as String, sectionType as String) as Object
    out = {}
    kind = "1"
    if sectionType = "show" then kind = "4"
    pageSize = 500
    start = 0
    while true
        mc = NxPlexGetContainer(server, "/library/sections/" + sectionKey + "/all?type=" + kind + "&dovi=1&includeElements=Stream&X-Plex-Container-Start=" + start.ToStr() + "&X-Plex-Container-Size=" + pageSize.ToStr(), invalid, 30000)
        if mc = invalid then exit while
        list = NxList(mc.Metadata)
        for each meta in list
            p = NxPlexDoviOf(meta)
            if p <> invalid then out[NxToStr(meta.ratingKey)] = p
        end for
        if list.Count() < pageSize or NxLoadStopped() then exit while
        start = start + pageSize
    end while
    return out
end function

' The Dolby Vision profile of an item's best version (NxPickBestVersion, as
' the item's codecs are taken), from its first part's video stream.
function NxPlexDoviOf(meta as Object) as Dynamic
    media = NxPickBestVersion(meta.Media)
    if media = invalid then return invalid
    parts = NxList(media.Part)
    if parts.Count() = 0 or type(parts[0]) <> "roAssociativeArray" then return invalid
    for each s in NxList(parts[0].Stream)
        if type(s) = "roAssociativeArray" then
            if s.streamType = 1 and NxIsNumber(s.DOVIProfile) then return s.DOVIProfile
        end if
    end for
    return invalid
end function

function NxPlexEpisodeItem(ep as Object, show as Object, showGenres as Object, showTmdb as Dynamic, isMusicVideoSection as Boolean) as Dynamic
    tmdbID = showTmdb
    if tmdbID = invalid then tmdbID = NxParseTmdbIdFromPlex(ep, true)
    durationMin = NxPlexMinutes(ep.duration)
    ' Counted for Settings' SKIPPED (NO RUNTIME) (#207, NxScanSkipAdd).
    if durationMin <= 0 then
        NxScanSkipAdd()
        return invalid
    end if
    media = NxPickBestVersion(ep.Media)
    partKey = invalid
    container = invalid
    codecs = { video: invalid, audio: invalid, videoProfile: invalid, audioChannels: invalid, width: invalid, height: invalid, bitrate: invalid }
    if media <> invalid then
        container = media.container
        codecs = { video: media.videoCodec, audio: media.audioCodec, videoProfile: media.videoProfile, audioChannels: media.audioChannels, width: media.width, height: media.height, bitrate: media.bitrate }
        parts = NxList(media.Part)
        if parts.Count() > 0 then
            if type(parts[0]) = "roAssociativeArray" then partKey = parts[0].key
        end if
    end if
    librarySource = "tv"
    if isMusicVideoSection then librarySource = "musicVideo"
    it = {
        title: NxOr(show.title, "Unknown"),
        episodeTitle: NxOr(ep.title, ""),
        summary: NxOr(ep.summary, NxOr(show.summary, "")),
        year: NxOr(show.year, ""),
        ' First aired, the episode's else the show's: the holiday TV channels
        ' read it (upstream 2d1e237).
        originallyAvailableAt: NxOr(ep.originallyAvailableAt, NxOr(show.originallyAvailableAt, invalid)),
        contentRating: NxOr(show.contentRating, NxOr(ep.contentRating, "")),
        duration: durationMin,
        exactDurationSeconds: NxPlexRuntimeSec(ep.duration),
        ratingKey: ep.ratingKey,
        partKey: partKey,
        container: container,
        genres: showGenres,
        rating: NxOr(show.rating, 0),
        userRating: NxOr(show.userRating, 0),
        type: "episode",
        thumb: NxOr(ep.thumb, show.thumb),
        art: show.art,
        viewCount: NxOr(ep.viewCount, 0),
        addedAt: NxOr(ep.addedAt, 0),
        studio: NxOr(show.studio, ""),
        librarySource: librarySource,
        tmdbID: tmdbID,
        artist: invalid,
        ' The show's key (the episode's grandparentRatingKey), which a
        ' collection of shows lists in place of its episodes.
        showKey: NxToStr(show.ratingKey),
        ' The episode's season (parentRatingKey), kept only when that season has
        ' a poster of its own, so the Now Playing poster (#312) never asks for
        ' one that is not there.
        parentRatingKey: NxPosterSeasonKey(ep),
        seasonNumber: ep.parentIndex,
        episodeNumber: ep.index,
        videoCodec: codecs.video,
        audioCodec: codecs.audio,
        videoProfile: codecs.videoProfile,
        audioChannels: codecs.audioChannels,
        videoWidth: codecs.width,
        videoHeight: codecs.height,
        ' In kbps, as Plex gives it: STREAM QUALITY's remote ceiling
        ' (NxSqDirectPlayAllowed).
        bitrate: codecs.bitrate
    }
    ' The show's countries, as the server names them: one list for all of its episodes.
    countries = NxShowCountryNames(show)
    if countries.Count() > 0 then it.countries = countries
    return it
end function

function NxPlexMovieItem(item as Object, section as Object, isMusicVideoSection as Boolean, musicGenre as Object) as Dynamic
    genres = NxTags(item.Genre)
    hasMusicGenre = false
    for each g in genres
        if musicGenre.IsMatch(g) then hasMusicGenre = true
    end for
    if isMusicVideoSection and not hasMusicGenre then genres.Push("Music Video")

    durationMin = NxPlexMinutes(item.duration)
    ' Counted for Settings' SKIPPED (NO RUNTIME) (#207, NxScanSkipAdd).
    if durationMin <= 0 then
        NxScanSkipAdd()
        return invalid
    end if

    ' A music-video library, or a short item tagged with a Music genre (the
    ' 10-minute cap keeps musicals and biopics out).
    isMusicVideo = isMusicVideoSection or (durationMin <= 10 and hasMusicGenre)

    media = NxPickBestVersion(item.Media)
    partKey = invalid
    container = invalid
    codecs = { video: invalid, audio: invalid, videoProfile: invalid, audioChannels: invalid, width: invalid, height: invalid, bitrate: invalid }
    if media <> invalid then
        container = media.container
        codecs = { video: media.videoCodec, audio: media.audioCodec, videoProfile: media.videoProfile, audioChannels: media.audioChannels, width: media.width, height: media.height, bitrate: media.bitrate }
        parts = NxList(media.Part)
        if parts.Count() > 0 then
            if type(parts[0]) = "roAssociativeArray" then partKey = parts[0].key
        end if
    end if

    sectionType = NxToStr(section.type)
    librarySource = sectionType
    if sectionType = "movie" then librarySource = "movie"
    if isMusicVideo then librarySource = "musicVideo"
    itemType = sectionType
    if sectionType = "show" then itemType = "episode"

    displayTitle = NxOr(item.title, "Unknown")
    artist = invalid
    if isMusicVideo then
        parsed = NxParseMusicVideoFromPlex(item, displayTitle)
        displayTitle = parsed.title
        artist = parsed.artist
    end if

    it = {
        title: displayTitle,
        artist: artist,
        summary: NxOr(item.summary, ""),
        year: NxOr(item.year, ""),
        contentRating: NxOr(item.contentRating, ""),
        duration: durationMin,
        exactDurationSeconds: NxPlexRuntimeSec(item.duration),
        ratingKey: item.ratingKey,
        partKey: partKey,
        container: container,
        genres: genres,
        rating: NxOr(item.rating, 0),
        userRating: NxOr(item.userRating, 0),
        type: itemType,
        thumb: item.thumb,
        art: item.art,
        viewCount: NxOr(item.viewCount, 0),
        addedAt: NxOr(item.addedAt, 0),
        studio: NxOr(item.studio, ""),
        librarySource: librarySource,
        tmdbID: NxParseTmdbIdFromPlex(item, false),
        videoCodec: codecs.video,
        audioCodec: codecs.audio,
        videoProfile: codecs.videoProfile,
        audioChannels: codecs.audioChannels,
        videoWidth: codecs.width,
        videoHeight: codecs.height,
        ' In kbps, as Plex gives it: STREAM QUALITY's remote ceiling
        ' (NxSqDirectPlayAllowed).
        bitrate: codecs.bitrate
    }
    ' The countries Plex lists for the title (Country tags), as names: the `countries` rule reads them.
    countries = NxCountryTagNames(item.Country)
    if countries.Count() > 0 then it.countries = countries
    return it
end function

' Plex milliseconds to whole minutes, truncated as PlexAPIService and
' minutesFromPlexMs do: the schedule follows the Apple TV's minute for minute.
function NxPlexMinutes(ms as Dynamic) as Integer
    if not NxTruthy(ms) or not NxIsNumber(ms) then return 0
    if ms <= 0 then return 0
    return NxFloorDouble(ms / 60000#)
end function

' A runtime in whole milliseconds as Plex gives it, in seconds with the
' milliseconds kept, or invalid when there is none: the schedule's slot is this
' rounded up (NxSlotSeconds, #315), where `duration` is floored to minutes.
function NxPlexRuntimeSec(ms as Dynamic) as Dynamic
    if not NxTruthy(ms) or not NxIsNumber(ms) then return invalid
    if ms <= 0 then return invalid
    return ms / 1000#
end function

function NxTags(list as Dynamic) as Object
    out = []
    for each t in NxList(list)
        if type(t) = "roAssociativeArray" then out.Push(t.tag) else out.Push(invalid)
    end for
    return out
end function

' The names in a Plex tag list ([{ tag: "United Kingdom" }]), strings only, none empty.
function NxCountryTagNames(list as Dynamic) as Object
    out = []
    for each t in NxList(list)
        if type(t) = "roAssociativeArray" then
            if NxIsString(t.tag) then
                if t.tag <> "" then out.Push(t.tag)
            end if
        end if
    end for
    return out
end function

' A show's country names, read from its Country tags once and kept on the raw show, so every episode of it
' holds the one list (as showGenres is shared).
function NxShowCountryNames(show as Object) as Object
    names = show.nxCountries
    if names = invalid then
        names = NxCountryTagNames(show.Country)
        show.nxCountries = names
    end if
    return names
end function

' The highest-bitrate version, ties to the taller picture; the first when none
' reports a bitrate. Mirrors pickBestVersion with Plex's getters.
function NxPickBestVersion(versions as Dynamic) as Dynamic
    list = NxList(versions)
    if list.Count() = 0 then return invalid
    anyBitrate = false
    for each v in list
        if type(v) = "roAssociativeArray" then
            if v.bitrate <> invalid then anyBitrate = true
        end if
    end for
    if not anyBitrate then return list[0]
    best = list[0]
    for i = 1 to list.Count() - 1
        v = list[i]
        bb = -1
        if best.bitrate <> invalid then bb = best.bitrate
        bv = -1
        if v.bitrate <> invalid then bv = v.bitrate
        if bv <> bb then
            if bv > bb then best = v
        else if NxResolutionHeight(v.videoResolution) > NxResolutionHeight(best.videoResolution) then
            best = v
        end if
    end for
    return best
end function

' Mirrors resolutionHeight, parseInt quirks included ("4k" is 4).
function NxResolutionHeight(res as Dynamic) as Integer
    if not NxTruthy(res) then return 0
    s = LCase(NxToStr(res))
    parts = s.Split("x")
    hit = CreateObject("roRegex", "^\s*([+-]?\d+)", "").Match(parts[parts.Count() - 1])
    if hit.Count() = 2 then return hit[1].ToInt()
    if Instr(1, s, "4k") > 0 then return 2160
    if Instr(1, s, "1080") > 0 then return 1080
    if Instr(1, s, "720") > 0 then return 720
    return 0
end function

' ── Music video titles (nostalgex-music-brainz.js) ──────────────────────────

function NxParseMusicVideoFromPlex(item as Object, rawTitle as String) as Object
    artistHint = invalid
    if NxTruthy(item.parentTitle) then
        artistHint = item.parentTitle
    else if NxTruthy(item.grandparentTitle) then
        artistHint = item.grandparentTitle
    end if
    parsed = NxParseMusicTitle(rawTitle)
    title = rawTitle
    if NxTruthy(parsed.song) then title = parsed.song
    artist = artistHint
    if artist = invalid and NxTruthy(parsed.artist) then artist = parsed.artist
    return { title: title, artist: artist }
end function

' Ripped filenames down to searchable text, as MusicTitleParser.clean. The nine steps are the
' web tuner's cleanTitle (scripts/nostalgex-music-brainz.js) and its cases are
' scripts/music-title-golden.json: 5 deletes a (..) group made only of noise words, 7 tidies the
' parentheses a word came out of ("Song (Official Video)" was "Song ( )", N-034).
function NxCleanMusicTitle(raw as String) as String
    noise = "official|music|video|audio|visualizer|lyrics?|remaster(?:ed)?|hd|hq|mv|4k|uhd|xvid|dvdrip|vgb|prv"
    t = raw.Replace("_", " ")
    t = CreateObject("roRegex", "\[[^\]]*\]|\{[^}]*\}", "").ReplaceAll(t, "")
    t = CreateObject("roRegex", "\s*\((?:19|20)\d\d\)\s*$", "").ReplaceAll(t, "")
    t = CreateObject("roRegex", "\([^)]*(?:19|20)\d\d[^)]*\)", "").ReplaceAll(t, "")
    t = CreateObject("roRegex", "\(\s*(?:" + noise + ")(?:[\s,&/+-]+(?:" + noise + "))*\s*\)", "i").ReplaceAll(t, "")
    t = CreateObject("roRegex", "\b(official|video|hd|hq|lyrics?|remaster(?:ed)?|mv|xvid|dvdrip|vgb|prv)\b!?", "i").ReplaceAll(t, "")
    t = CreateObject("roRegex", "\(\s*\)", "").ReplaceAll(t, "")
    t = CreateObject("roRegex", "\(\s+", "").ReplaceAll(t, "(")
    t = CreateObject("roRegex", "\s+\)", "").ReplaceAll(t, ")")
    t = CreateObject("roRegex", "\s+", "").ReplaceAll(t, " ")
    return CreateObject("roRegex", "^[\s\-!.]+|[\s\-!.]+$", "").ReplaceAll(t, "")
end function

function NxStripFeaturing(s as String, artistSide as Boolean) as String
    if artistSide then
        re = CreateObject("roRegex", "\s+(?:ft\.?|feat\.?|featuring|with|and the)\s+.*$", "i")
    else
        re = CreateObject("roRegex", "\s+(?:ft\.?|feat\.?|featuring)\s+.*$", "i")
    end if
    return CreateObject("roRegex", "^[\s,]+|[\s,]+$", "").ReplaceAll(re.Replace(s, ""), "")
end function

function NxParseMusicTitle(raw as String) as Object
    cleaned = NxCleanMusicTitle(raw)
    dash = Instr(1, cleaned, " - ") - 1
    if dash > 0 then
        artist = NxStripFeaturing(Left(cleaned, dash), true)
        song = Mid(cleaned, dash + 4).Trim()
        nextDash = Instr(1, song, " - ") - 1
        if nextDash > 0 then song = Left(song, nextDash)
        song = NxStripFeaturing(song, false)
        if artist <> "" and song <> "" then return { artist: artist, song: song }
    end if
    lower = LCase(cleaned)
    byIdx = -1
    at = Instr(1, lower, " by ")
    while at > 0
        byIdx = at - 1
        at = Instr(at + 1, lower, " by ")
    end while
    if byIdx > 0 then
        song = NxStripFeaturing(Left(cleaned, byIdx), false)
        artist = NxStripFeaturing(Mid(cleaned, byIdx + 5), true)
        if artist <> "" and song <> "" then return { artist: artist, song: song }
    end if
    lone = CreateObject("roRegex", "^(.{2,}?)-(.+)$", "").Match(cleaned)
    if lone.Count() = 3 then
        if Instr(1, lone[1], " - ") = 0 then
            artist = NxStripFeaturing(lone[1], true)
            song = NxStripFeaturing(lone[2], false)
            if artist.Len() >= 2 and song.Len() >= 2 then return { artist: artist, song: song }
        end if
    end if
    return { artist: invalid, song: NxStripFeaturing(cleaned, false) }
end function

' What NxCollectionsFetchPlex reads a server through: getJSON(path, window)
' gives { MediaContainer } or invalid, as upstream's getJSON gives the document
' or throws. The window ({ start, size }, or invalid) goes on the request as
' NxPlexWindowPath puts it.
'
' A server that answers the lists but never a collection's children (I-068: a
' first launch sat on DISCOVERING COLLECTIONS) cost three tries of 15 s for
' each of the 318 collections, about 4 hours, with no way out. So this gives up
' on the rest once NxCollectionsSilentLimit() one-at-a-time reads in a row got
' no answer at all (a timeout, not an error status, which costs nothing): the
' lists it still has to read answer invalid, and `dead` says so, so the caller
' drops this server's collections and reads them again on the next launch.
' The five-at-a-time first reads don't count: a server may time out under five
' smart collections at once and still answer them one by one.
'
' `net` is how it talks: many(urls, token) like NxPlexServerGetMany, and
' one(server, path, err) like NxPlexGetContainer, which sets err.code. Without
' one it is the real one; tests give a clock instead of a network.
function NxPlexCollectionsFetcher(server as Object, net = invalid as Dynamic) as Object
    if net = invalid then net = NxPlexCollectionsNet()
    return {
        server: server,
        net: net,
        silent: 0,
        dead: false,
        ' One read's outcome: an answer of any status clears the count, no
        ' answer adds to it.
        note: sub(code as Integer)
            if code < 0 then
                m.silent = m.silent + 1
                if m.silent >= NxCollectionsSilentLimit() then m.dead = true
            else
                m.silent = 0
            end if
        end sub,
        readOne: function(path as String) as Dynamic
            if m.dead then return invalid
            err = { code: 0 }
            mc = m.net.one(m.server, path, err)
            m.note(err.code)
            return mc
        end function,
        getJSON: function(path as String, win = invalid as Dynamic) as Dynamic
            mc = m.readOne(NxPlexWindowPath(path, win))
            if mc = invalid then return invalid
            return { MediaContainer: mc }
        end function,
        ' Five at a time, as the episodes are; one that failed gets the usual
        ' three tries on its own.
        getMany: function(paths as Object, win = invalid as Dynamic) as Object
            out = []
            if m.dead then
                for each path in paths
                    out.Push(invalid)
                end for
                return out
            end if
            urls = []
            for each path in paths
                urls.Push(NxPlexBase(m.server) + NxPlexWindowPath(path, win))
            end for
            answers = m.net.many(urls, NxToStr(m.server.accessToken), 5)
            for i = 0 to paths.Count() - 1
                ' An answer clears the count; no answer here doesn't add to it
                ' (see above), only the read on its own below does.
                if answers[i].code >= 0 then m.note(answers[i].code)
                mc = NxPlexContainerOf(answers[i])
                if mc = invalid then mc = m.readOne(NxPlexWindowPath(paths[i], win))
                if mc = invalid then out.Push(invalid) else out.Push({ MediaContainer: mc })
            end for
            return out
        end function
    }
end function

' Reads in a row with no answer before the rest of a server's collections are
' given up. Three, so a server that is only slow keeps going: it takes nine
' timeouts in a row (about 2 minutes) to stop.
function NxCollectionsSilentLimit() as Integer
    return 3
end function

' The real transport for NxPlexCollectionsFetcher.
function NxPlexCollectionsNet() as Object
    return {
        many: function(urls as Object, token as String, width as Integer) as Object
            return NxPlexServerGetMany(urls, token, width)
        end function,
        one: function(server as Object, path as String, err as Object) as Dynamic
            return NxPlexGetContainer(server, path, err)
        end function
    }
end function

' The Plex sections that hold videos, as the picker lists them: the scan reads
' movie and show sections (a photo or music one holds nothing the engine uses).
function NxPlexSectionRefs(server as Object, directories as Dynamic) as Object
    out = []
    for each d in NxList(directories)
        if type(d) = "roAssociativeArray" then
            kind = NxToStr(d.type)
            if kind = "movie" or kind = "show" then
                out.Push({ serverId: NxToStr(server.machineIdentifier), serverName: NxToStr(server.name), key: NxToStr(d.key), title: NxToStr(d.title), type: kind, hidden: false })
            end if
        end if
    end for
    return out
end function

' The season's key when the season has a poster, else invalid.
function NxPosterSeasonKey(ep as Object) as Dynamic
    if NxToStr(ep.parentThumb) = "" then return invalid
    key = NxToStr(ep.parentRatingKey)
    if key = "" then return invalid
    return key
end function
