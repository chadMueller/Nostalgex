' Jellyfin and Emby library loader, ported from Nostalgex's web tuner.
'
' Copyright (c) 2024 Chad Mueller / Muell Haus Inc. (Nostalgex), MIT License.
' Port copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' Source: plex-tuner.html fetchJellyfinLibraryFromServer, its fetchItems,
' tmdbFromProviderIds, unixSecondsFromISO and mediaInfo, and pickBestVersion
' with the Jellyfin getters. Items come out in upstream's order (library,
' then show, then episode, each as the server sorts them by SortName) and
' with upstream's fields and fallbacks, into the same shape as a Plex item
' (source/plex/PlexLibrary.brs). tests/vectors/mediabrowser.json is
' upstream's own function run over saved answers, and the port has to match it.
'
' Jellyfin and Emby answer the same calls here except the libraries list
' (NxMbViewsPath). Upstream quirks kept, since the schedule reads the items:
'   - A music-video library is read for Movie and MusicVideo items (Jellyfin and
'     Emby file its videos as MusicVideo; I-067), and its items get type
'     "movie". Every other flat library is read for Movie items only.
'   - Episodes take the show's genres, year, ratings, studio and TMDB id, and
'     the show's name ("Unknown" without one), never the episode's SeriesName.
'   - viewCount is UserData.PlayCount, so a title marked played with no count
'     reads 0.
'
' Differences, none of which reach the filter or schedule:
'   - Items carry `serverIndex`, not a server address or token.
'   - `meta` is built by the guide, and `subtitles` aren't kept (the player
'     reads the stream's own tracks).
'   - Episodes also carry seasonNumber and episodeNumber for the info panel.
'   - A request that fails gets three tries (NxMbFetcher), and a server that
'     rejects the token, or whose libraries list fails, fails the scan
'     (invalid) as a Plex server does. Upstream reads either as no libraries.

' The libraries list: /UserViews on Jellyfin; Emby (4.8 to 4.10) answers that
' with 404 and has /Users/{id}/Views (scripts/nostalgex-jellyfin-urls.js,
' userViewsPath). With includeHidden, Jellyfin is also asked for the
' libraries the user hides from the home screen (#231,
' source/mediabrowser/HiddenLibraries.brs); without it the request is the
' one it always was. Emby's is the same either way: it lists them regardless.
' The cases are the `views` of scripts/jellyfin-library-golden.json.
function NxMbViewsPath(kind as String, userId as String, includeHidden = false as Boolean) as String
    if kind = "emby" then return "/Users/" + NxUrlEncode(userId) + "/Views"
    path = "/UserViews?userId=" + NxUrlEncode(userId)
    if includeHidden then path = path + "&includeHidden=true"
    return path
end function

' One page of items under a parent, with the fields the channel rules read.
' CollapseBoxSetItems=false: with Jellyfin's "Group movies into collections" on, a recursive read answers a collection
' as one BoxSet row in place of its films, and NxMbAskedOnly drops that row, so every film in a collection went
' missing (I-148). Emby has no such setting and ignores it.
function NxMbItemsPath(userId as String, parentId as String, types as String, start as Integer) as String
    return "/Items?userId=" + NxUrlEncode(userId) + "&ParentId=" + NxUrlEncode(parentId) + "&Recursive=true" + "&IncludeItemTypes=" + types + "&Fields=ProviderIds,Overview,Genres,Studios,MediaSources,ProductionYear,PremiereDate,DateCreated,UserData,OfficialRating,CommunityRating,ProductionLocations" + "&StartIndex=" + start.ToStr() + "&Limit=200&SortBy=SortName" + "&CollapseBoxSetItems=false"
end function

' A library's CollectionType, as the server sends it, as the kind of section
' the scan branches on: "show", "musicvideo", "movie", or "other", a library
' with no videos in it (Playlists, Music, Collections, Photos and the like),
' which the scan never asks for items. Jellyfin's PlaylistsFolder answers any
' request with its playlists, whatever IncludeItemTypes says, so asking the
' Playlists library for films aired a playlist of songs as a film (#205).
' No CollectionType, or one not listed, is mixed content, read as films. As
' upstream's NostalgexJellyfinUrls.sectionType (scripts/nostalgex-jellyfin-urls.js,
' point 12); scripts/jellyfin-library-golden.json's `sections` pin both.
function NxMbSectionType(collectionType as Dynamic) as String
    ct = LCase(NxToStr(collectionType))
    if ct = "tvshows" then return "show"
    if ct = "musicvideos" then return "musicvideo"
    nonVideo = { music: true, playlists: true, boxsets: true, books: true, audiobooks: true, photos: true, homevideos: true, livetv: true, trailers: true, folders: true, channels: true }
    if nonVideo.DoesExist(ct) then return "other"
    return "movie"
end function

' What a section is asked for (IncludeItemTypes), or invalid for "other",
' which is not asked. Jellyfin and Emby file the videos in a Music Videos
' library as MusicVideo, so asking it for Movie alone came back empty and HIGH
' ROTATION never filled (I-067). Movie stays in its list for a clip someone
' filed there as a film. A film library is asked for films only, so a stray
' music video in a Movies library stays off the film channels. As upstream's
' NostalgexJellyfinUrls.itemTypes.
function NxMbItemTypes(section as String) as Dynamic
    if section = "show" then return "Series"
    if section = "musicvideo" then return "Movie,MusicVideo"
    if section = "movie" then return "Movie"
    return invalid
end function

' What a library is asked for, by its CollectionType: NxMbItemTypes of its
' NxMbSectionType.
function NxMbItemTypesFor(collectionType as Dynamic) as Dynamic
    return NxMbItemTypes(NxMbSectionType(collectionType))
end function

' False for a row whose Type is not among the types that were asked for
' (`includeItemTypes`, a comma list). A row with no Type is kept: every
' Jellyfin and Emby answer carries one, and a test double may not. As
' upstream's NostalgexJellyfinUrls.hasAskedType; the golden file's `types`
' pin it.
function NxMbHasAskedType(item as Dynamic, includeItemTypes as Dynamic) as Boolean
    if type(item) <> "roAssociativeArray" then return true
    t = LCase(NxToStr(item.Type))
    if t = "" then return true
    for each want in LCase(NxToStr(includeItemTypes)).Split(",")
        if want = t then return true
    end for
    return false
end function

' The rows of the types asked for. A server may answer with more (the
' Playlists library always answers with playlists), and a playlist or a song
' is not a programme. Paging counts the rows the server sent
' (NxMbMorePages), so this runs after it, as upstream's fetchItems filters.
function NxMbAskedOnly(rows as Object, includeItemTypes as Dynamic) as Object
    out = []
    for each row in rows
        if NxMbHasAskedType(row, includeItemTypes) then out.Push(row)
    end for
    return out
end function

' Items per page, as upstream's Limit=200.
function NxMbPageSize() as Integer
    return 200
end function

' The TMDB id from ProviderIds, whatever the key's case, as a string.
function NxMbTmdb(ids as Dynamic) as Dynamic
    if type(ids) <> "roAssociativeArray" then return invalid
    for each k in ids
        if LCase(k) = "tmdb" then return NxToStr(ids[k])
    end for
    return invalid
end function

' Seconds since 1970 from an ISO 8601 DateCreated ("2023-08-15T07:19:45.0000000Z"),
' 0 when it doesn't parse, as upstream's Date.parse floored to seconds. A
' time without a zone reads as UTC here (Date.parse would take local time);
' Jellyfin and Emby always send one.
function NxMbUnixSeconds(iso as Dynamic) as Integer
    if not NxIsString(iso) then return 0
    ' One regex per thread, not one per call: a scan calls this for every
    ' film and episode (#155).
    g = GetGlobalAA()
    if g.nxMbIsoRegex = invalid then g.nxMbIsoRegex = CreateObject("roRegex", "^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?(Z|[+-]\d{2}:\d{2})?$", "")
    hit = g.nxMbIsoRegex.Match(iso)
    if hit.Count() = 0 then return 0
    y = hit[1].ToInt()
    mo = hit[2].ToInt()
    d = hit[3].ToInt()
    if mo < 1 or mo > 12 or d < 1 or d > 31 then return 0
    ' Days from civil (Howard Hinnant's algorithm), in whole numbers.
    if mo <= 2 then y = y - 1
    era = Int(y / 400)
    yoe = y - era * 400
    mp = (mo + 9) mod 12
    doy = Int((153 * mp + 2) / 5) + d - 1
    doe = yoe * 365 + Int(yoe / 4) - Int(yoe / 100) + doy
    days = era * 146097 + doe - 719468
    ' A LongInteger, not a Double: Int() takes a Float on a Roku, which
    ' rounded these to float32 (up to 64 s off; Discussion #8).
    secs& = days * 86400&
    if hit.Count() > 4 and hit[4] <> "" then secs& = secs& + hit[4].ToInt() * 3600 + hit[5].ToInt() * 60
    if hit.Count() > 6 and hit[6] <> "" then secs& = secs& + hit[6].ToInt()
    if hit.Count() > 7 and hit[7] <> "" and hit[7] <> "Z" then
        sign = 1
        if Left(hit[7], 1) = "-" then sign = -1
        secs& = secs& - sign * (Mid(hit[7], 2, 2).ToInt() * 3600 + Mid(hit[7], 5, 2).ToInt() * 60)
    end if
    return secs&
end function

' RunTimeTicks (100 ns) to whole minutes, truncated as
' JellyfinAPIService.minutes(fromTicks:) and minutesFromTicks do.
function NxMbMinutes(ticks as Dynamic) as Integer
    if not NxTruthy(ticks) or not NxIsNumber(ticks) then return 0
    if ticks <= 0 then return 0
    return NxFloorDouble(ticks / 600000000#)
end function

' RunTimeTicks (100 ns) in seconds with the fraction kept, or invalid when
' there is none: the schedule's slot is this rounded up (NxSlotSeconds, #315),
' where `duration` is floored to minutes.
function NxMbRuntimeSec(ticks as Dynamic) as Dynamic
    if not NxTruthy(ticks) or not NxIsNumber(ticks) then return invalid
    if ticks <= 0 then return invalid
    return ticks / 10000000#
end function

' The first stream of a type in a source's MediaStreams, or invalid.
function NxMbStream(source as Object, streamType as String) as Dynamic
    for each s in NxList(source.MediaStreams)
        if type(s) = "roAssociativeArray" then
            if s.Type = streamType then return s
        end if
    end for
    return invalid
end function

' The highest-bitrate source, ties to the taller picture; the first when none
' reports a bitrate. pickBestVersion with Bitrate and the video stream's Height.
function NxMbBestSource(sources as Dynamic) as Dynamic
    list = NxList(sources)
    if list.Count() = 0 then return invalid
    anyBitrate = false
    for each s in list
        if type(s) = "roAssociativeArray" then
            if s.Bitrate <> invalid then anyBitrate = true
        end if
    end for
    if not anyBitrate then return list[0]
    best = list[0]
    for i = 1 to list.Count() - 1
        s = list[i]
        bb = -1
        if best.Bitrate <> invalid then bb = best.Bitrate
        bs = -1
        if s.Bitrate <> invalid then bs = s.Bitrate
        if bs <> bb then
            if bs > bb then best = s
        else if NxMbHeight(s) > NxMbHeight(best) then
            best = s
        end if
    end for
    return best
end function

function NxMbHeight(source as Object) as Dynamic
    v = NxMbStream(source, "Video")
    if v = invalid or not NxIsNumber(v.Height) then return 0
    return v.Height
end function

' A source's Bitrate (bits per second, as the server gives it) in kilobits per
' second, rounded as the web tuner's `Math.round(src.Bitrate / 1000)` and the
' Apple TV do; 0 when it has none. Item bitrates are kbps on every surface
' (the web's mediaInfo, scripts/stream-quality-golden.json).
'
' The rounding sum is done in LongInteger, and a whole number never goes
' through Int(). On a real TV (55" TCL, Roku OS 15.3.4, GitHub PR #130)
' Int() and Fix() go through a Float: Int(19269499) is 19269500, so
' `(Int(bps) + 500) \ 1000` gave 19270 instead of 19269, with or without
' LongInteger around it. `tests/run.sh`'s off-device brs interpreter doesn't
' reproduce it, so only the on-TV run (`scripts/deploy.sh --test`) catches
' it. So only a Double or a Float is floored: a Double through NxFloorDouble
' (source/util/Values.brs), which never calls Int() on the whole value, and a
' Float through Int(), since a Float can't hold 19269499 anyway. Every other
' number (Integer, LongInteger, roInt, boxed or not) is taken as it is.
' ParseJson reads a whole-number Bitrate as an Integer.
function NxMbBitrateKbps(bps as Dynamic) as Integer
    if not NxIsNumber(bps) then return 0
    if bps <= 0 then return 0
    if bps >= 2000000000 then return Int(bps / 1000)
    t = type(bps)
    if t = "Double" or t = "roDouble" then
        whole& = NxFloorDouble(bps)
    else if t = "Float" or t = "roFloat" then
        whole& = Int(bps)
    else
        whole& = bps
    end if
    return (whole& + 500&) \ 1000&
end function

' mediaInfo: the best source's id, container, and first video and audio
' codecs, with the video's profile and the audio's channel count for the
' direct-play decision (source/util/DirectPlay.brs), the source's bitrate
' in kbps for the server stream's (NxMbVideoQuery), its audio tracks when it has
' more than one, for the pick at tune (NxMbPreferredAudioIndex), and its
' forced text subtitle tracks, drawn by the app at tune (NxMbForcedSubUrl).
function NxMbMediaInfo(item as Object) as Object
    src = NxMbBestSource(item.MediaSources)
    out = { msid: invalid, container: invalid, videoCodec: invalid, audioCodec: invalid, videoProfile: invalid, audioChannels: invalid, doviProfile: invalid, bitrate: 0, videoWidth: invalid, videoHeight: invalid, audioTracks: invalid, forcedSubs: invalid, fullSubs: invalid }
    if src = invalid then return out
    out.msid = src.Id
    if NxTruthy(src.Container) then out.container = src.Container
    out.bitrate = NxMbBitrateKbps(src.Bitrate)
    ' The first video and the first audio stream in one walk, as NxMbStream
    ' finds each.
    v = invalid
    a = invalid
    for each st in NxList(src.MediaStreams)
        if type(st) = "roAssociativeArray" then
            if v = invalid and st.Type = "Video" then v = st
            if a = invalid and st.Type = "Audio" then a = st
            if v <> invalid and a <> invalid then exit for
        end if
    end for
    if v <> invalid then
        if NxTruthy(v.Codec) then out.videoCodec = LCase(NxToStr(v.Codec))
        if NxTruthy(v.Profile) then out.videoProfile = LCase(NxToStr(v.Profile))
        if NxIsNumber(v.Width) then out.videoWidth = v.Width
        if NxIsNumber(v.Height) then out.videoHeight = v.Height
        ' Emby names the profile in ExtendedVideoSubType: a profile 5 file
        ' goes on no channel (NxIsLeftOffChannels). Jellyfin has DvProfile
        ' (10.10.7: 5 for profile 5, 8 for 8.1), which only a display that
        ' can't show Dolby Vision reads (#69, NxLeftOffForDisplay).
        out.doviProfile = NxMbDoviProfile(v.ExtendedVideoSubType)
        if out.doviProfile = invalid and NxIsNumber(v.DvProfile) then out.doviProfile = v.DvProfile
    end if
    if a <> invalid then
        if NxTruthy(a.Codec) then out.audioCodec = LCase(NxToStr(a.Codec))
        if NxIsNumber(a.Channels) then out.audioChannels = a.Channels
    end if
    out.audioTracks = NxMbAudioTracks(src)
    out.forcedSubs = NxMbForcedSubs(src)
    out.fullSubs = NxMbFullSubs(src)
    return out
end function

' A source's subtitle tracks flagged forced, as { index, language }, in the
' file's order, or invalid when it has none. Text tracks only (upstream's
' isTextSubtitle): the server makes those into an SRT file, which is how a
' Roku shows them. It doesn't list a forced track inside the file (two
' films on a TCL 55R617), and an image track comes back empty as SRT.
function NxMbForcedSubs(src as Object) as Dynamic
    tracks = []
    for each s in NxList(src.MediaStreams)
        if type(s) = "roAssociativeArray" then
            if s.Type = "Subtitle" and s.IsForced = true and NxIsNumber(s.Index) and NxMbIsTextSub(s) then
                t = { index: s.Index, language: invalid }
                if NxTruthy(s.Language) then t.language = LCase(NxToStr(s.Language))
                tracks.Push(t)
            end if
        end if
    end for
    if tracks.Count() = 0 then return invalid
    return tracks
end function

' A source's text subtitle tracks that aren't forced, as { index,
' language }, the first in each language, in the file's order, or invalid
' when it has none with a language. A server stream carries no subtitles
' (Emby lists none in its playlist), so with SUBTITLES on ALWAYS the one
' in SUBTITLE LANGUAGE comes as a sidecar, the server's SRT beside the
' stream (issue #120); a forced one the app fetches and draws itself
' (#237). Only the first per language, as only the first is picked
' (pickLegibleOption), so a film with 28 tracks keeps a few.
function NxMbFullSubs(src as Object) as Dynamic
    tracks = []
    seen = {}
    for each s in NxList(src.MediaStreams)
        if type(s) = "roAssociativeArray" then
            if s.Type = "Subtitle" and s.IsForced <> true and NxIsNumber(s.Index) and NxMbIsTextSub(s) and NxTruthy(s.Language) then
                lang = LCase(NxToStr(s.Language))
                if not seen.DoesExist(lang) then
                    seen[lang] = true
                    tracks.Push({ index: s.Index, language: lang })
                end if
            end if
        end if
    end for
    if tracks.Count() = 0 then return invalid
    return tracks
end function

' Whether a subtitle stream is text (upstream's isTextSubtitle).
' Compared in place rather than through a list made on every call: a scan
' runs it for each subtitle track, twice per item, and a file can have dozens
' (#155).
function NxMbIsTextSub(s as Object) as Boolean
    c = LCase(NxToStr(s.Codec))
    return c = "srt" or c = "subrip" or c = "ass" or c = "ssa" or c = "vtt" or c = "webvtt" or c = "mov_text" or c = "ttml" or c = "sub" or c = "smi" or c = "sami"
end function

' A source's audio tracks as { index, language, channels, codec, isDefault },
' in the file's order, or invalid with fewer than two: one track is no
' choice, and most files have one, so they keep nothing extra. A track the
' server titles a commentary also carries commentary: true (#236,
' NxIsCommentaryTitle): its Title, or the DisplayTitle the server builds from
' it ("Commentary 1 - English - AAC - Stereo").
function NxMbAudioTracks(src as Object) as Dynamic
    tracks = []
    for each s in NxList(src.MediaStreams)
        if type(s) = "roAssociativeArray" then
            if s.Type = "Audio" and NxIsNumber(s.Index) then
                t = { index: s.Index, language: invalid, channels: invalid, codec: invalid, isDefault: NxTruthy(s.IsDefault) }
                if NxTruthy(s.Language) then t.language = LCase(NxToStr(s.Language))
                if NxIsNumber(s.Channels) then t.channels = s.Channels
                if NxTruthy(s.Codec) then t.codec = LCase(NxToStr(s.Codec))
                if NxIsCommentaryTitle(s.Title) or NxIsCommentaryTitle(s.DisplayTitle) then t.commentary = true
                tracks.Push(t)
            end if
        end if
    end for
    if tracks.Count() < 2 then return invalid
    return tracks
end function

' Mirrors embyDoviProfile (upstream scripts/nostalgex-jellyfin-urls.js): Emby
' names a file's Dolby Vision profile in ExtendedVideoSubType, "DoviProfile50"
' for profile 5 and "DoviProfile81" for 8.1, the last digit the base layer's
' compatibility id. Anything else is invalid, an unknown profile.
function NxMbDoviProfile(subType as Dynamic) as Dynamic
    if not NxIsString(subType) then return invalid
    ' Emby sends "None" for most files (5,530 of 5,559 on the test server):
    ' only a DoviProfile name gets a regex.
    if LCase(Left(subType, 11)) <> "doviprofile" then return invalid
    hit = CreateObject("roRegex", "^doviprofile(\d{2,})$", "i").Match(subType)
    if hit.Count() <> 2 then return invalid
    digits = hit[1]
    return Left(digits, digits.Len() - 1).ToInt()
end function

' An episode's first-aired date as upstream keeps it: the episode's
' PremiereDate, else the show's, date part only; invalid with neither.
function NxMbAirDate(ep as Object, show as Object) as Dynamic
    d = ep.PremiereDate
    if not NxTruthy(d) then d = show.PremiereDate
    if not NxTruthy(d) then return invalid
    return Left(NxToStr(d), 10)
end function

' The names in an item's ProductionLocations (the list itself, so a show's episodes share it); [] when it has none.
function NxMbCountryNames(item as Object) as Object
    return NxList(item.ProductionLocations)
end function

function NxMbStudio(item as Object) as String
    list = NxList(item.Studios)
    if list.Count() = 0 or type(list[0]) <> "roAssociativeArray" then return ""
    return NxToStr(NxOr(list[0].Name, ""))
end function

function NxMbPlayCount(item as Object) as Dynamic
    if type(item.UserData) <> "roAssociativeArray" then return 0
    return NxOr(item.UserData.PlayCount, 0)
end function

' A movie-type library's item, or invalid when it has no running time.
function NxMbMovieItem(jf as Object, isMusicVideoSection as Boolean, musicGenre as Object) as Dynamic
    genres = NxList(jf.Genres)
    hasMusicGenre = false
    for each g in genres
        if musicGenre.IsMatch(NxToStr(g)) then hasMusicGenre = true
    end for
    if isMusicVideoSection and not hasMusicGenre then
        genres.Push("Music Video")
        hasMusicGenre = true
    end if
    durationMin = NxMbMinutes(jf.RunTimeTicks)
    ' Counted for Settings' SKIPPED (NO RUNTIME) (#207, NxScanSkipAdd).
    if durationMin <= 0 then
        NxScanSkipAdd()
        return invalid
    end if
    ' A music-video library, or a short item tagged with a Music genre (the
    ' 10-minute cap keeps musicals and biopics out).
    isMusicVideo = isMusicVideoSection or (durationMin <= 10 and hasMusicGenre)
    mi = NxMbMediaInfo(jf)
    displayTitle = NxOr(jf.Name, "Unknown")
    artist = invalid
    if isMusicVideo then
        parsed = NxParseMusicVideoFromPlex(jf, displayTitle)
        displayTitle = parsed.title
        artist = parsed.artist
    end if
    librarySource = "movie"
    if isMusicVideo then librarySource = "musicVideo"
    it = {
        title: displayTitle,
        artist: artist,
        summary: NxOr(jf.Overview, ""),
        year: NxOr(jf.ProductionYear, ""),
        contentRating: NxOr(jf.OfficialRating, ""),
        duration: durationMin,
        exactDurationSeconds: NxMbRuntimeSec(jf.RunTimeTicks),
        ratingKey: jf.Id,
        partKey: mi.msid,
        container: mi.container,
        videoCodec: mi.videoCodec,
        audioCodec: mi.audioCodec,
        videoProfile: mi.videoProfile,
        audioChannels: mi.audioChannels,
        bitrate: mi.bitrate,
        audioTracks: mi.audioTracks,
        forcedSubs: mi.forcedSubs,
        fullSubs: mi.fullSubs,
        genres: genres,
        rating: NxOr(jf.CommunityRating, 0),
        userRating: 0,
        type: "movie",
        thumb: invalid,
        art: invalid,
        viewCount: NxMbPlayCount(jf),
        addedAt: NxMbUnixSeconds(jf.DateCreated),
        studio: NxMbStudio(jf),
        librarySource: librarySource,
        tmdbID: NxMbTmdb(jf.ProviderIds),
        doviProfile: mi.doviProfile,
        videoWidth: mi.videoWidth,
        videoHeight: mi.videoHeight
    }
    ' ProductionLocations, as the server names the countries: the `countries` rule reads them.
    countries = NxMbCountryNames(jf)
    if countries.Count() > 0 then it.countries = countries
    return it
end function

' An episode, with its show's fields; invalid when it has no running time.
function NxMbEpisodeItem(ep as Object, show as Object, showGenres as Object, showTmdb as Dynamic, isMusicVideoSection as Boolean) as Dynamic
    durationMin = NxMbMinutes(ep.RunTimeTicks)
    ' Counted for Settings' SKIPPED (NO RUNTIME) (#207, NxScanSkipAdd).
    if durationMin <= 0 then
        NxScanSkipAdd()
        return invalid
    end if
    mi = NxMbMediaInfo(ep)
    librarySource = "tv"
    if isMusicVideoSection then librarySource = "musicVideo"
    it = {
        title: NxOr(show.Name, "Unknown"),
        episodeTitle: NxOr(ep.Name, ""),
        summary: NxOr(ep.Overview, NxOr(show.Overview, "")),
        year: NxOr(show.ProductionYear, ""),
        originallyAvailableAt: NxMbAirDate(ep, show),
        contentRating: NxOr(show.OfficialRating, NxOr(ep.OfficialRating, "")),
        duration: durationMin,
        exactDurationSeconds: NxMbRuntimeSec(ep.RunTimeTicks),
        ratingKey: ep.Id,
        ' The episode's season (SeasonId), whose Primary image is its poster
        ' before the series' (#312), as the Plex items keep parentRatingKey;
        ' showKey, below, is the series'.
        parentRatingKey: NxMbSeasonKey(ep),
        partKey: mi.msid,
        container: mi.container,
        videoCodec: mi.videoCodec,
        audioCodec: mi.audioCodec,
        videoProfile: mi.videoProfile,
        audioChannels: mi.audioChannels,
        bitrate: mi.bitrate,
        audioTracks: mi.audioTracks,
        forcedSubs: mi.forcedSubs,
        fullSubs: mi.fullSubs,
        genres: showGenres,
        rating: NxOr(show.CommunityRating, 0),
        userRating: 0,
        type: "episode",
        ' The series id, which a collection of shows lists in place of its
        ' episodes, and whose Primary image is the poster after the season's.
        showKey: NxToStr(show.Id),
        thumb: invalid,
        art: invalid,
        viewCount: NxMbPlayCount(ep),
        addedAt: NxMbUnixSeconds(ep.DateCreated),
        studio: NxMbStudio(show),
        librarySource: librarySource,
        tmdbID: showTmdb,
        seasonNumber: ep.ParentIndexNumber,
        episodeNumber: ep.IndexNumber,
        doviProfile: mi.doviProfile,
        videoWidth: mi.videoWidth,
        videoHeight: mi.videoHeight
    }
    ' The series' ProductionLocations: the one list of the show, held by each of its episodes.
    countries = NxMbCountryNames(show)
    if countries.Count() > 0 then it.countries = countries
    return it
end function

' How many items of these types a parent holds, from a request for none
' (the answer's TotalRecordCount), or 0 when the server won't say.
function NxMbTotalOf(fetcher as Object, userId as String, parentId as String, types as String) as Integer
    answer = fetcher.getJSON(NxMbItemsPath(userId, parentId, types, 0).Replace("&Limit=200", "&Limit=0"))
    if type(answer) = "roAssociativeArray" and NxIsNumber(answer.TotalRecordCount) then return answer.TotalRecordCount
    return 0
end function

' A scan that stopped for a full memory says how far it got and how many titles
' the server holds: what it has read, `leftHere` more in the library it stopped
' in, and every library after it (I-091).
sub NxMbNoteCut(fetcher as Object, userId as String, views as Object, at as Integer, out as Object, leftHere as Integer)
    total = out.Count() + leftHere
    for v = at + 1 to views.Count() - 1
        if type(views[v]) = "roAssociativeArray" then
            section = NxMbSectionType(views[v].CollectionType)
            if section = "show" then
                total = total + NxMbTotalOf(fetcher, userId, NxToStr(views[v].Id), "Episode")
            else if section <> "" and section <> "other" then
                total = total + NxMbTotalOf(fetcher, userId, NxToStr(views[v].Id), NxMbItemTypes(section))
            end if
        end if
    end for
    NxScanCapSet(out.Count(), total)
    print "mediabrowser: memory is at "; NxScanMemoryCeiling(); "% of the limit, stopped at "; out.Count(); " of "; total; " titles"
end sub

' The rest of a parent's items once its first page is in, page by page as
' fetchItems: it stops at TotalRecordCount, an empty page, or a page that
' failed (keeping what came before, as upstream's does).
function NxMbMorePages(fetcher as Object, userId as String, parentId as String, types as String, first as Dynamic) as Object
    return NxMbPagesRead(fetcher, userId, parentId, types, first).items
end function

' The same, and how it ended (I-162): { items, failed, later, short }. `failed`: the first answer was not there, or had no
' list in it (a success with no list is a failed read, not an empty library); `later`: a later page failed or had no list
' (the earlier pages are kept); `short`: the list ended, on an empty page, before the server's own total (NxShortRead), else
' invalid. A real empty list (`Items: []`, total 0) is none of these.
function NxMbPagesRead(fetcher as Object, userId as String, parentId as String, types as String, first as Dynamic) as Object
    all = []
    out = { items: all, failed: false, later: false, short: invalid }
    page = first
    firstPage = true
    while true
        if page = invalid or type(page) <> "roAssociativeArray" or type(page.Items) <> "roArray" then
            if firstPage then out.failed = true else out.later = true
            exit while
        end if
        firstPage = false
        items = page.Items
        all.Append(items)
        total = all.Count()
        if NxIsNumber(page.TotalRecordCount) then total = page.TotalRecordCount
        if items.Count() = 0 or all.Count() >= total then
            if items.Count() = 0 and all.Count() < total then out.short = NxShortRead(all.Count(), total)
            exit while
        end if
        page = fetcher.getJSON(NxMbItemsPath(userId, parentId, types, all.Count()))
    end while
    return out
end function

' All of a server's playable items. `fetcher` reads the server
' (NxMbFetcher, or a test's): getJSON(path) gives the parsed answer or
' invalid, getMany(paths) one per path, and auth is set once the server
' rejected the token. `progress`, if given, gets `progress`, `bar` and
' `barCaption` as NxPlexScanServer's does. Returns invalid when the token
' was rejected or the libraries list failed. A scan told to stop waiting
' (NxLoadStopped) returns what it has read, as NxPlexScanServer's does.
' Jellyfin is always asked twice for the libraries, as the web tuner and Android
' do (N-016): the plain list, then the list with includeHidden=true; a library
' only the second has is one the viewer hides from the Jellyfin home screen. It
' is listed (sections()) and read only once the viewer switched it on (`included`,
' source/util/LibrarySections.brs). If the second ask fails the plain list
' stands and nothing is hidden. Emby has no such list: one ask.
' `includeHidden` is the old single switch (INCLUDE LIBRARIES HIDDEN ON JELLYFIN)
' while it is not yet carried over: a hidden library not switched off is read.
' `deselected` is the set of libraries switched off, by serverId::Id; none of
' those is asked for items.
function NxMbScanServer(fetcher as Object, kind as String, userId as String, serverIndex as Integer, progress = invalid as Dynamic, includeHidden = false as Boolean, deselected = invalid as Dynamic, serverId = "" as String, included = invalid as Dynamic) as Dynamic
    viewsAnswer = fetcher.getJSON(NxMbViewsPath(kind, userId, false))
    if viewsAnswer = invalid then return invalid
    ' A success with no list of libraries in it (an error body that came with a 2xx, or one that is not a list) is a failed
    ' read, not a server with no libraries (I-162). A real empty list is `Items: []`.
    if type(viewsAnswer) <> "roAssociativeArray" then return invalid
    if type(viewsAnswer.Items) <> "roArray" then
        print "mediabrowser: the library list answered with no list in it; reading it as failed"
        return invalid
    end if
    serverKey = serverId
    if serverKey = "" then serverKey = "s" + serverIndex.ToStr()
    allAnswer = invalid
    if kind = "jellyfin" then allAnswer = fetcher.getJSON(NxMbViewsPath(kind, userId, true))
    allItems = invalid
    if allAnswer <> invalid then
        if type(allAnswer.Items) = "roArray" then allItems = allAnswer.Items
    end if
    ' The libraries, hidden ones marked (the golden's mediaBrowserListing).
    listed = NxMbMergedViews(NxList(viewsAnswer.Items), allItems)
    NxScanSectionsAdd(NxMbSectionRefs({ machineIdentifier: serverId, name: serverId }, listed.views, listed.hidden))
    ' The libraries the viewer turned off are never read (I-092), nor a hidden one not switched on.
    views = []
    for each v in listed.views
        keep = true
        if type(v) = "roAssociativeArray" then
            if listed.hidden[NxToStr(v.Id)] = true then
                keep = false
                if type(included) = "roAssociativeArray" and included[NxSectionKey(serverId, v.Id)] = true then keep = true
                if includeHidden then keep = NxSectionKept(deselected, serverId, v.Id)
            else
                keep = NxSectionKept(deselected, serverId, v.Id)
            end if
        end if
        if keep then views.Push(v)
    end for
    musicGenre = CreateObject("roRegex", "music", "i")
    out = []
    for viewAt = 0 to views.Count() - 1
        view = views[viewAt]
        ' A full memory ends the scan: no library after the one it stopped in (I-091).
        if NxScanCapped() > 0 then exit for
        ' A last page that took memory past the ceiling ends its library without a check (the check is between
        ' pages), so the next library would be started: it is the cut here, the libraries left counted (N-090).
        if viewAt > 0 then
            if NxScanMemoryFull(fetcher, out.Count()) then
                NxMbNoteCut(fetcher, userId, views, viewAt - 1, out, 0)
                exit for
            end if
        end if
        section = ""
        if type(view) = "roAssociativeArray" then section = NxMbSectionType(view.CollectionType)
        ' A library with no videos in it is never asked for items (#205).
        if section <> "" and section <> "other" then
            name = NxToStr(NxOr(view.Name, "Library"))
            isMusicVideoSection = section = "musicvideo"
            parentId = NxToStr(view.Id)
            libStart = out.Count()
            NxScanReport(progress, out.Count(), name)
            ' What the library's items carry as librarySource, for a gap that is carried from the saved library, and how its
            ' list ended (I-162).
            source = "movie"
            if section = "show" then source = "tv"
            if isMusicVideoSection then source = "musicVideo"
            listFailed = false
            listShort = invalid
            if section = "show" then
                seriesRead = NxMbPagesRead(fetcher, userId, parentId, "Series", fetcher.getJSON(NxMbItemsPath(userId, parentId, "Series", 0)))
                listFailed = seriesRead.failed or seriesRead.later
                listShort = seriesRead.short
                if seriesRead.failed and not NxLoadStopped() then NxScanGapLibrary(serverKey, parentId, name, source, 0, invalid)
                series = NxMbAskedOnly(seriesRead.items, "Series")
                ' Five shows at a time, as upstream's BATCH_SIZE, kept in
                ' show order as its Promise.all keeps them.
                batch = 5
                for b = 0 to series.Count() - 1 step batch
                    shows = []
                    paths = []
                    for s = b to NxMinInt(b + batch, series.Count()) - 1
                        shows.Push(series[s])
                        paths.Push(NxMbItemsPath(userId, NxToStr(series[s].Id), "Episode", 0))
                    end for
                    answers = fetcher.getMany(paths)
                    for s = 0 to shows.Count() - 1
                        show = shows[s]
                        showGenres = NxList(show.Genres)
                        showTmdb = NxMbTmdb(show.ProviderIds)
                        epRead = NxMbPagesRead(fetcher, userId, NxToStr(show.Id), "Episode", answers[s])
                        for each ep in NxMbAskedOnly(epRead.items, "Episode")
                            if type(ep) = "roAssociativeArray" then
                                it = NxMbEpisodeItem(ep, show, showGenres, showTmdb, isMusicVideoSection)
                                if it <> invalid then
                                    it.serverIndex = serverIndex
                                    out.Push(it)
                                end if
                            end if
                        end for
                        ' A show whose episodes did not all come (I-162): nothing, a first page that never came, a later one that
                        ' did not, or a list that ended short; what came is kept, and the rest is carried from the saved library.
                        if (epRead.failed or epRead.later or epRead.short <> invalid) and not NxLoadStopped() then
                            NxScanGapShow(serverKey, NxToStr(show.Id), NxToStr(show.Name), epRead.items.Count(), epRead.short)
                        end if
                    end for
                    answers = invalid
                    NxScanReport(progress, out.Count(), name, NxMinInt(b + batch, series.Count()), series.Count())
                    if progress <> invalid then
                        done = NxMinInt(b + batch, series.Count())
                        progress.progress = name + ": " + done.ToStr() + " of " + series.Count().ToStr() + " shows"
                        progress.bar = done / series.Count()
                        progress.barCaption = done.ToStr() + " of " + series.Count().ToStr() + " shows"
                    end if
                    if NxLoadStopped() then exit for
                    if NxScanMemoryFull(fetcher, out.Count()) and b + batch < series.Count() then
                        leftHere = NxMbTotalOf(fetcher, userId, parentId, "Episode") - (out.Count() - libStart)
                        if leftHere < 0 then leftHere = 0
                        NxMbNoteCut(fetcher, userId, views, viewAt, out, leftHere)
                        exit for
                    end if
                end for
            else
                types = NxMbItemTypes(section)
                ' Page by page, each page made into records and dropped (a whole
                ' library of raw answers held at once is most of a big scan's
                ' peak), stopping at TotalRecordCount, an empty page, a page
                ' that failed (keeping what came before) or a full memory.
                page = fetcher.getJSON(NxMbItemsPath(userId, parentId, types, 0))
                seen = 0
                firstPage = true
                while true
                    ' A page that failed, or came with no list in it (a success with no list is a failed read, I-162): the
                    ' pages before it are kept.
                    if page = invalid or type(page) <> "roAssociativeArray" or type(page.Items) <> "roArray" then
                        listFailed = true
                        if firstPage and not NxLoadStopped() then NxScanGapLibrary(serverKey, parentId, name, source, 0, invalid)
                        exit while
                    end if
                    firstPage = false
                    rows = page.Items
                    for each raw in NxMbAskedOnly(rows, types)
                        if type(raw) = "roAssociativeArray" then
                            it = NxMbMovieItem(raw, isMusicVideoSection, musicGenre)
                            if it <> invalid then
                                it.serverIndex = serverIndex
                                out.Push(it)
                            end if
                        end if
                    end for
                    seen = seen + rows.Count()
                    total = seen
                    if NxIsNumber(page.TotalRecordCount) then total = page.TotalRecordCount
                    ' How far through this library, when the server said.
                    if NxIsNumber(page.TotalRecordCount) then
                        NxScanReport(progress, out.Count(), name, NxMinInt(seen, total), total)
                    else
                        NxScanReport(progress, out.Count(), name)
                    end if
                    if rows.Count() = 0 or seen >= total then
                        ' The list ended on an empty page before the server's own total: some of it did not come.
                        if rows.Count() = 0 and seen < total then listShort = NxShortRead(seen, total)
                        exit while
                    end if
                    if NxScanMemoryFull(fetcher, out.Count()) then
                        NxMbNoteCut(fetcher, userId, views, viewAt, out, total - seen)
                        exit while
                    end if
                    page = fetcher.getJSON(NxMbItemsPath(userId, parentId, types, seen))
                end while
                if progress <> invalid then
                    progress.progress = name + ": " + seen.ToStr() + " items"
                    progress.bar = -1
                end if
            end if
        end if
        if fetcher.auth then return invalid
        if section <> "" and section <> "other" then NxScanLibraryRange(parentId, libStart, out.Count())
        ' A library whose list ended short, or lost a later page: a gap with how many came (a library that gave nothing was
        ' recorded above).
        if section <> "" and section <> "other" and not NxLoadStopped() and NxScanCapped() = 0 then
            loadedHere = out.Count() - libStart
            if listShort <> invalid then
                NxScanGapLibrary(serverKey, parentId, name, source, loadedHere, listShort)
            else if listFailed and loadedHere > 0 then
                NxScanGapLibrary(serverKey, parentId, name, source, loadedHere, invalid)
            end if
        end if
        if NxLoadStopped() then exit for
    end for
    return out
end function

' ── By kind of server (source/mediabrowser/ServerKind.brs) ──

' The library's change signature now, or invalid. Jellyfin and Emby keep
' none (their libraries carry no updatedAt), so they are scanned each load,
' as upstream does.
function NxServerSignatureFor(server as Object) as Dynamic
    if NxServerKind(server) <> "plex" then return invalid
    return NxPlexServerSignature(server)
end function

' A server's items (NxPlexScanServer or NxMbScanServer), or invalid.
function NxScanServerFor(server as Object, serverIndex as Integer, progress as Dynamic, info as Object) as Dynamic
    kind = NxServerKind(server)
    if kind = "plex" then return NxPlexScanServer(server, serverIndex, progress, info, NxDeselectedSections(NxPlexRegistry()))
    info.signature = invalid
    return NxMbScanServer(NxMbFetcher(server), kind, NxToStr(server.userId), serverIndex, progress, NxScanIncludesHidden(), NxDeselectedSections(NxPlexRegistry()), NxToStr(server.machineIdentifier), NxIncludedHiddenSections(NxPlexRegistry()))
end function

' The plain list and the includeHidden=true list of one Jellyfin user as the
' scan reads them: { views, hidden } with `hidden` the ids only the second list
' has. The second list's order first, then any the plain list alone has; the
' plain list alone when the second was not answered.
function NxMbMergedViews(shown as Object, all as Dynamic) as Object
    hidden = {}
    if all = invalid then return { views: shown, hidden: hidden }
    shownIds = {}
    for each v in shown
        if type(v) = "roAssociativeArray" then shownIds[NxToStr(v.Id)] = true
    end for
    views = []
    seen = {}
    for each v in all
        if type(v) = "roAssociativeArray" then
            seen[NxToStr(v.Id)] = true
            views.Push(v)
            if shownIds[NxToStr(v.Id)] <> true then hidden[NxToStr(v.Id)] = true
        end if
    end for
    for each v in shown
        if type(v) = "roAssociativeArray" then
            if seen[NxToStr(v.Id)] <> true then views.Push(v)
        end if
    end for
    return { views: views, hidden: hidden }
end function

' The Jellyfin or Emby libraries that hold videos (the scan's own test:
' NxMbSectionType), `hiddenIds` the ids the plain list leaves out.
function NxMbSectionRefs(server as Object, views as Dynamic, hiddenIds as Dynamic) as Object
    out = []
    for each v in NxList(views)
        if type(v) = "roAssociativeArray" then
            kind = NxMbSectionType(v.CollectionType)
            if kind <> "" and kind <> "other" then
                hidden = false
                if type(hiddenIds) = "roAssociativeArray" then hidden = hiddenIds[NxToStr(v.Id)] = true
                out.Push({ serverId: NxToStr(server.machineIdentifier), serverName: NxToStr(server.name), key: NxToStr(v.Id), title: NxToStr(v.Name), type: kind, hidden: hidden })
            end if
        end if
    end for
    return out
end function

' One Jellyfin or Emby user's views as sections (the golden's mediaBrowserListing).
' `shown` is the plain /UserViews list (Emby's /Views), `all` the
' includeHidden=true list (invalid when it was not asked or failed). A view only
' in `all` is hidden; one only in `shown` is kept, after the others; a view that
' holds no videos is never listed. `server` is { machineIdentifier, name }.
function NxMbListSections(server as Object, shown as Dynamic, all as Dynamic) as Object
    first = NxList(shown)
    shownIds = {}
    for each v in first
        if type(v) = "roAssociativeArray" then shownIds[NxToStr(v.Id)] = true
    end for
    views = first
    hidden = {}
    if all <> invalid then
        views = []
        seen = {}
        for each v in NxList(all)
            if type(v) = "roAssociativeArray" then
                seen[NxToStr(v.Id)] = true
                views.Push(v)
                if shown <> invalid and shownIds[NxToStr(v.Id)] <> true then hidden[NxToStr(v.Id)] = true
            end if
        end for
        for each v in first
            if type(v) = "roAssociativeArray" then
                if seen[NxToStr(v.Id)] <> true then views.Push(v)
            end if
        end for
    end if
    return NxMbSectionRefs(server, views, hidden)
end function

' Whether the old single switch (INCLUDE LIBRARIES HIDDEN ON JELLYFIN) is still
' on and not yet carried over into the included list: then the scan reads the
' hidden libraries not switched off. The scan itself always asks for the hidden list.
function NxScanIncludesHidden() as Boolean
    NxCarryOverHiddenSwitch(NxPlexRegistry(), NxHiddenLibrariesRegistry())
    return NxIncludeHidden(NxHiddenLibrariesRegistry())
end function

' The episode's season id when the server names one, else invalid.
function NxMbSeasonKey(ep as Object) as Dynamic
    key = NxToStr(ep.SeasonId)
    if key = "" or key = "invalid" then return invalid
    return key
end function
