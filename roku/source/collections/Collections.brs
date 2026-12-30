' Server collections as channels (movie series in the franchise block, CH
' 311-399, with the found franchises; the rest CH 400-499), and the fold that keeps a collection which is really a
' franchise from airing twice.
'
' Copyright (c) 2024 Chad Mueller / Muell Haus Inc. (Nostalgex), MIT License.
' Port copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' Source: scripts/nostalgex-collections.js (the web tuner's port of
' AppState+Channels.swift scanCollections and materializeDynamicChannels,
' and CollectionMemberIndex.swift), at the commit in data/UPSTREAM. Checked
' against tests/vectors/collections.json, made by that module.
'
' The fold follows Services/FranchiseCollectionFold.swift, not the web
' tuner's foldTarget, because franchises here follow the Apple TV app
' (docs/PORTING.md): its targets are the stock franchise channels and the
' found franchises (CH 310 up), and it adds the dictionary signals the web
' tuner leaves out. Given only stock channels and no dictionary it answers as
' foldTarget, which the vectors check; the rest is checked by cases from
' CollectionShowsTests.swift and FranchiseSettingsTests.swift
' (tests/CollectionTests.brs).
'
' Not ported:
'   - Jellyfin and Emby BoxSets (fetchBoxSetCollections). The port reads
'     Plex only.
'   - The Apple TV app's FRANCHISES / OTHER COLLECTIONS split
'     (CollectionClassifier). The web tuner doesn't have it either; every
'     collection channel is in CH 400-499.
'
' Differences that don't change which channels air:
'   - Requests run one at a time; upstream asks for four collections'
'     children at once. Its results keep list order, so they are the same.
'   - Text is lowercased with NxFranchiseLower (JS toLowerCase), upper-cased
'     as Swift's uppercased() (NxFranchiseUpper) and sorted by code point, where upstream sorts by UTF-16
'     code unit. The two orders differ only between characters past U+FFFF
'     and those from U+E000 to U+FFFF. JS trim() also removes Unicode spaces
'     that Trim() keeps.
'   - An item's identity is its server and ratingKey (NxFranchiseItemKey).

' Collection channel ids: ChannelIDSpace.dynamicBase + 2 * categoryStride.
function NxCollectionsIDBase() as Integer
    return 1020000
end function

function NxCollectionsNumberBase() as Integer
    return 400
end function

' CH 400-499: anything switched on past the 100th is not built.
function NxCollectionsCapacity() as Integer
    return 100
end function

' DynamicChannelBlock.collectionFranchises: the Apple TV's FRANCHISES
' collections, ids from 1,010,000 (ChannelIDSpace.dynamicBase + 1 *
' categoryStride, once NOTABLE STARS'), numbered in the franchise block, CH
' 311-399, together with the found franchises (one pool, each with its
' static number, NxFranchiseAssignNumbers).
function NxCollectionFranchiseIDBase() as Integer
    return 1010000
end function

function NxCollectionFranchiseNumberBase() as Integer
    return NxFranchiseNumberBase()
end function

function NxCollectionFranchiseCapacity() as Integer
    return NxFranchiseCapacity()
end function

' A collection needs this many playable items, films plus episodes.
function NxCollectionsMinItems() as Integer
    return 3
end function

function NxCollectionsOverlapThreshold() as Integer
    return 60
end function

' ── Static franchise numbers (FranchiseNumbering.swift) ─────────────────────

' Static numbers for the franchise pool (Chad, 2026-12-08), the port of
' assignStickyNumbers in scripts/nostalgex-collections.js and
' FranchiseNumbering.assign: a remembered number stays; a gap stays a gap; a
' new entry takes the lowest free number, several new ones A to Z (so an empty
' map gives the old A to Z numbering, the migration); a curated franchise
' takes over the number of the first former found collection in `inherits`
' that had one; numbers remembered for entries that are not on are given back
' only when the block is full, lowest first; past that the most films stay.
'
' entries: [{ key, name, films, inherits (optional list of keys) }].
' storedMap: { key: number } or invalid. Returns { numbers: { key: number },
' map (what to remember: { key: number }), skipped }.
function NxFranchiseAssignNumbers(entries as Object, storedMap as Dynamic, base as Integer, capacity as Integer) as Object
    finish = base + capacity
    map = {}
    map.SetModeCaseSensitive()
    if type(storedMap) = "roAssociativeArray" then
        for each k in storedMap
            n = storedMap[k]
            if NxIsNumber(n) then
                if n = Int(n) and n >= base and n < finish then map[k] = Int(n)
            end if
        end for
    end if
    ordered = NxFranchiseNumberingOrder(entries, false)
    poolKeys = {}
    poolKeys.SetModeCaseSensitive()
    for each e in entries
        poolKeys[e.key] = true
    end for

    ' A curated franchise takes over the number of a collection it replaces.
    for each e in ordered
        inherits = NxList(e.inherits)
        if not map.DoesExist(e.key) and inherits.Count() > 0 then
            from = invalid
            for each k in inherits
                if from = invalid and map.DoesExist(k) then from = k
            end for
            if from <> invalid then map[e.key] = map[from]
            for each k in inherits
                if not poolKeys.DoesExist(k) then map.Delete(k)
            end for
        end if
    end for

    numbers = {}
    numbers.SetModeCaseSensitive()
    taken = {}
    fresh = []
    for each e in ordered
        n = map[e.key]
        if n <> invalid and not taken.DoesExist(n.ToStr()) then
            numbers[e.key] = n
            taken[n.ToStr()] = true
        else
            map.Delete(e.key)
            fresh.Push(e)
        end if
    end for

    held = {}
    for each k in map
        held[map[k].ToStr()] = true
    end for
    free = []
    for n = base to finish - 1
        if not taken.DoesExist(n.ToStr()) and not held.DoesExist(n.ToStr()) then free.Push(n)
    end for
    if fresh.Count() > free.Count() then
        ' Numbers remembered for entries that are not on go back, lowest first.
        reclaimable = []
        for each k in map
            if not poolKeys.DoesExist(k) then reclaimable.Push({ key: k, n: map[k] })
        end for
        reclaimable = NxFranchiseSortByNumber(reclaimable)
        need = fresh.Count() - free.Count()
        for i = 0 to need - 1
            if i < reclaimable.Count() then
                map.Delete(reclaimable[i].key)
                free.Push(reclaimable[i].n)
            end if
        end for
        free.Sort()
    end if
    chosen = fresh
    if fresh.Count() > free.Count() then
        ' Still more than fit: the ones with the most films stay.
        picked = NxFranchiseNumberingOrder(fresh, true)
        chosen = []
        for i = 0 to free.Count() - 1
            chosen.Push(picked[i])
        end for
        chosen = NxFranchiseNumberingOrder(chosen, false)
    end if
    for i = 0 to chosen.Count() - 1
        numbers[chosen[i].key] = free[i]
        map[chosen[i].key] = free[i]
    end for
    return { numbers: numbers, map: map, skipped: fresh.Count() - chosen.Count() }
end function

' entries by name, then key (the A to Z order, as NxBlockKept sorts), or by
' films first when byFilms.
function NxFranchiseNumberingOrder(entries as Object, byFilms as Boolean) as Object
    wrapped = []
    for each e in entries
        wrapped.Push({ key: NxBlockNameKey(NxToStr(e.name)), id: e.key, films: NxNumberOr0(e.films), value: e })
    end for
    out = []
    for each w in NxBlockSort(wrapped, byFilms)
        out.Push(w.value)
    end for
    return out
end function

' [{ key, n }] by n, lowest first; equal ones keep their order.
function NxFranchiseSortByNumber(list as Object) as Object
    out = []
    for each x in list
        i = out.Count()
        out.Push(x)
        while i > 0 and out[i - 1].n > x.n
            out[i] = out[i - 1]
            i = i - 1
        end while
        out[i] = x
    end for
    return out
end function

' FranchiseNumbering.merge: incoming wins a shared key; a local-only key stays
' unless its number is taken.
function NxFranchiseMergeNumberMaps(incoming as Dynamic, local as Dynamic) as Object
    out = {}
    out.SetModeCaseSensitive()
    used = {}
    if type(incoming) = "roAssociativeArray" then
        for each k in incoming
            out[k] = incoming[k]
            used[NxToStr(incoming[k])] = true
        end for
    end if
    if type(local) = "roAssociativeArray" then
        for each k in local
            if not out.DoesExist(k) and not used.DoesExist(NxToStr(local[k])) then out[k] = local[k]
        end for
    end if
    return out
end function

' ── Duplicate detection ─────────────────────────────────────────────────────

' cleanTitle: lowercased, "collection" removed, "'s" to "s", trimmed.
function NxCollectionsCleanTitle(title as Dynamic) as String
    s = NxFranchiseLower(NxToStr(title))
    s = s.Replace(" collection", "")
    s = s.Replace("collection", "")
    s = s.Replace("'s", "s")
    s = s.Replace(Chr(8217) + "s", "s")
    return s.Trim()
end function

' decadeNormalized: "2000s" -> "00s", "80s" -> "80s", else invalid. Only
' ASCII digits count.
function NxCollectionsDecade(clean as String) as Dynamic
    digits = ""
    for i = 1 to Len(clean)
        ch = Mid(clean, i, 1)
        if ch >= "0" and ch <= "9" and Len(ch) = 1 then digits = digits + ch
    end for
    if Len(digits) = 4 then
        n = digits.ToInt() mod 100
        if n < 10 then return "0" + n.ToStr() + "s"
        return n.ToStr() + "s"
    end if
    if Len(digits) = 2 then return digits + "s"
    return invalid
end function

' channelLabel: "CH 12 ACTION ADVENTURE".
function NxCollectionsChannelLabel(ch as Object) as String
    n = ch.number
    if n = invalid then n = ch.id
    return "CH " + NxToStr(n) + " " + NxToStr(ch.name)
end function

' True when `part` occurs in `whole`; the empty string occurs in everything.
function NxCollectionsIncludes(whole as String, part as String) as Boolean
    if part = "" then return true
    return Instr(1, whole, part) > 0
end function

' matchStaticChannel: the first stock channel whose name holds the cleaned
' title, or is held by it, or holds its decade. Its label, or invalid.
function NxCollectionsMatchStatic(title as Dynamic, staticChannels as Object) as Dynamic
    clean = NxCollectionsCleanTitle(title)
    if clean = "" then return invalid
    decade = NxCollectionsDecade(clean)
    for each ch in staticChannels
        name = NxFranchiseLower(NxToStr(ch.name))
        if NxCollectionsIncludes(name, clean) or NxCollectionsIncludes(clean, name) then return NxCollectionsChannelLabel(ch)
        if decade <> invalid then
            if NxCollectionsIncludes(name, decade) then return NxCollectionsChannelLabel(ch)
        end if
    end for
    return invalid
end function

' True when every member is a music video. The stock channels are films and
' shows, so a name match means nothing for one (isMusicVideoSet upstream).
function NxCollectionsIsMusicVideoSet(items as Object) as Boolean
    if items = invalid or items.Count() = 0 then return false
    for each it in items
        if it = invalid then return false
        if NxToStr(it.librarySource) <> "musicVideo" then return false
    end for
    return true
end function

' Math.round((count / total) * 100), in Doubles as JS has it: 23 of 40 is
' 57.49999999999999 there, so 57. Int() of a Double is exact here.
function NxCollectionsPercent(count as Integer, total as Integer) as Integer
    c# = count
    t# = total
    p# = (c# / t#) * 100#
    f = Int(p#)
    if p# - f >= 0.5# then f = f + 1
    return f
end function

' contentOverlap: the channel the membership manifest claims the most of these
' items for, when that is `threshold` percent or more of them, as
' { channelID, channelName, overlapCount, totalCount, percent }, else invalid.
' channelsByID is keyed by the channel id as a string.
function NxCollectionsContentOverlap(items as Object, manifest as Dynamic, channelsByID as Object, threshold = 60 as Integer) as Dynamic
    total = items.Count()
    if total = 0 or type(manifest) <> "roAssociativeArray" then return invalid
    if type(manifest.items) <> "roAssociativeArray" then return invalid
    counts = {}
    order = []
    for each it in items
        if it.tmdbID <> invalid then
            mediaType = "movie"
            if it.type = "episode" then mediaType = "tv"
            entry = manifest.items[mediaType + ":" + NxToStr(it.tmdbID)]
            if type(entry) = "roAssociativeArray" then
                for each cid in NxList(entry.channels)
                    k = NxToStr(cid)
                    if counts[k] = invalid then
                        counts[k] = 0
                        order.Push(cid)
                    end if
                    counts[k] = counts[k] + 1
                end for
            end if
        end if
    end for
    best = invalid
    bestCount = 0
    for each cid in order
        n = counts[NxToStr(cid)]
        if best = invalid or n > bestCount then
            best = cid
            bestCount = n
        end if
    end for
    if best = invalid then return invalid
    percent = NxCollectionsPercent(bestCount, total)
    if percent < threshold then return invalid
    ch = channelsByID[NxToStr(best)]
    label = "CH " + NxToStr(best)
    if ch <> invalid then label = NxCollectionsChannelLabel(ch)
    return { channelID: best, channelName: label, overlapCount: bestCount, totalCount: total, percent: percent }
end function

' ── Members (CollectionMemberIndex.swift) ───────────────────────────────────

' Which show an episode belongs to: its show key, else its show title.
function NxCollectionsShowIdentity(it as Object) as String
    if NxIsString(it.showKey) then
        if it.showKey <> "" then return "key:" + it.showKey
    else if it.showKey <> invalid then
        return "key:" + NxToStr(it.showKey)
    end if
    return "title:" + NxToStr(it.title)
end function

' indexLibrary: per server, every item by ratingKey and episodes grouped by
' their show key, as { serverKey: { byKey, byShow } }. An item's server key
' is serverKeys[its serverIndex], else the serverIndex itself.
function NxCollectionsIndexLibrary(items as Object, serverKeys as Object) as Object
    out = {}
    out.SetModeCaseSensitive()
    for each it in items
        if it <> invalid then
            si = NxToStr(it.serverIndex)
            sk = serverKeys[si]
            if sk = invalid then sk = si
            idx = out[sk]
            if idx = invalid then
                idx = { byKey: {}, byShow: {} }
                idx.byKey.SetModeCaseSensitive()
                idx.byShow.SetModeCaseSensitive()
                out[sk] = idx
            end if
            key = NxToStr(it.ratingKey)
            if not idx.byKey.DoesExist(key) then idx.byKey[key] = it
            if it.type = "episode" and it.showKey <> invalid then
                show = NxToStr(it.showKey)
                if show <> "" then
                    if idx.byShow[show] = invalid then idx.byShow[show] = []
                    list = idx.byShow[show]
                    list.Push(it)
                end if
            end if
        end if
    end for
    return out
end function

' resolveMembers: child keys to library items, each once, in child order. A
' film or episode key is that item; a show key is all its episodes.
function NxCollectionsResolve(childKeys as Dynamic, index as Dynamic) as Object
    items = []
    if index = invalid then return items
    seen = {}
    seen.SetModeCaseSensitive()
    for each k in NxList(childKeys)
        key = NxToStr(k)
        it = index.byKey[key]
        if it <> invalid then
            NxCollectionsAddOnce(items, seen, it)
        else if index.byShow.DoesExist(key) then
            for each ep in index.byShow[key]
                NxCollectionsAddOnce(items, seen, ep)
            end for
        end if
    end for
    return items
end function

sub NxCollectionsAddOnce(items as Object, seen as Object, it as Object)
    id = NxToStr(it.ratingKey)
    if not seen.DoesExist(id) then
        seen[id] = true
        items.Push(it)
    end if
end sub

' countMembers: { movies, shows, episodes }.
function NxCollectionsCountMembers(items as Object) as Object
    movies = 0
    shows = {}
    shows.SetModeCaseSensitive()
    for each it in items
        if it.type = "episode" then
            shows[NxCollectionsShowIdentity(it)] = true
        else
            movies = movies + 1
        end if
    end for
    return { movies: movies, shows: shows.Count(), episodes: items.Count() - movies }
end function

' titleRepresentatives: films plus the first episode of each show.
function NxCollectionsRepresentatives(items as Object) as Object
    seen = {}
    seen.SetModeCaseSensitive()
    out = []
    for each it in items
        if it.type <> "episode" then
            out.Push(it)
        else
            show = NxCollectionsShowIdentity(it)
            if not seen.DoesExist(show) then
                seen[show] = true
                out.Push(it)
            end if
        end if
    end for
    return out
end function

function NxCollectionsPlural(n as Integer, one as String, many as String) as String
    if n = 1 then return n.ToStr() + " " + one
    return n.ToStr() + " " + many
end function

' memberSummary: "12 movies", "3 shows · 47 episodes", "2 movies · 1 show".
function NxCollectionsMemberSummary(c as Object) as String
    dot = " " + Chr(183) + " "
    if c.showCount = 0 then return c.movieCount.ToStr() + " movies"
    if c.movieCount = 0 then return NxCollectionsPlural(c.showCount, "show", "shows") + dot + NxCollectionsPlural(c.episodeCount, "episode", "episodes")
    return NxCollectionsPlural(c.movieCount, "movie", "movies") + dot + NxCollectionsPlural(c.showCount, "show", "shows")
end function

' duplicateWarning, without the glyph: the overlap, else the name match.
function NxCollectionsDuplicateWarning(c as Object) as Dynamic
    if c.contentOverlap <> invalid then return c.contentOverlap.percent.ToStr() + "% already on " + c.contentOverlap.channelName
    if c.matchedChannel <> invalid then return "Exists: " + c.matchedChannel
    return invalid
end function

' ── Candidates and channels ─────────────────────────────────────────────────

' buildCandidates. raw: [{ id, title, childKeys, serverKey }].
' indexByServer: NxCollectionsIndexLibrary's result. ctx: staticChannels
' (the stock channels the lineup carries), channelsByID (every channel,
' keyed by id string; defaults to the static ones), manifest, enabledKeys (a
' set of collection ids), and for the fold foldTargets
' (NxCollectionFoldTarget) and defs (NxFranchiseDefinitions; [] for none).
' Returns the candidates in the order the list shows them: upper-cased
' title, stable.
function NxCollectionsBuildCandidates(raw as Object, indexByServer as Object, ctx as Object) as Object
    staticChannels = NxList(ctx.staticChannels)
    channelsByID = ctx.channelsByID
    if channelsByID = invalid then
        channelsByID = {}
        for each ch in staticChannels
            channelsByID[NxToStr(ch.id)] = ch
        end for
    end if
    enabledKeys = ctx.enabledKeys
    if enabledKeys = invalid then enabledKeys = {}
    targets = NxList(ctx.foldTargets)
    defs = NxList(ctx.defs)
    out = []
    for each c in raw
        items = NxCollectionsResolve(c.childKeys, indexByServer[NxToStr(c.serverKey)])
        if items.Count() >= NxCollectionsMinItems() then
            counts = NxCollectionsCountMembers(items)
            title = NxToStr(c.title)
            if title = "" then title = "Untitled"
            candidate = {
                id: NxToStr(c.id), title: NxFranchiseUpper(title), serverTitle: title,
                movieCount: counts.movies, showCount: counts.shows, episodeCount: counts.episodes,
                items: items, enabled: enabledKeys.DoesExist(NxToStr(c.id)),
                matchedChannel: invalid,
                ' One entry per show, so a long show does not outweigh the rest.
                contentOverlap: NxCollectionsContentOverlap(NxCollectionsRepresentatives(items), ctx.manifest, channelsByID),
                foldedInto: invalid
            }
            ' A set of music videos is not a copy of a film channel: "80's" is not 80S SITCOMS.
            if not NxCollectionsIsMusicVideoSet(items) then candidate.matchedChannel = NxCollectionsMatchStatic(c.title, staticChannels)
            candidate.foldedInto = NxCollectionFold(candidate, targets, defs)
            ' Stable insertion by title, code-point order.
            i = out.Count()
            out.Push(candidate)
            while i > 0 and NxFranchiseCompare(candidate.title, out[i - 1].title) < 0
                out[i] = out[i - 1]
                i = i - 1
            end while
            out[i] = candidate
        end if
    end for
    return out
end function

' materialize: switched-on, unfolded candidates (materializeDynamicChannels).
' FRANCHISES ("franchises") share CH 310-399 with the found franchises: one
' pool, filled by NxBlockKept, so when more are on than fit the ones with the
' most films stay, whatever their kind, and the kept ones are numbered by
' name, then a stable id that carries the kind ("f:" or "c:"). OTHER
' COLLECTIONS ("custom", and any candidate the classifier hasn't seen, as the
' web tuner's all are) take CH 400-499, the first 100 in list order, as on
' the web. Anything switched on past its block is not built.
' franchise: NxFranchiseStep's result or invalid (the package off); its
' channels get their number here, and lose a place to a bigger collection.
' Returns { channels (collections), found (the found franchise channels kept,
' renumbered), overCap (all collections past their block), overCapFranchises,
' overCapCustom, overCapFound }. The channels have the shape the library
' load builds; their pool is the collection, unshuffled, as the web tuner
' airs it.
function NxCollectionsMaterialize(candidates as Object, franchise = invalid as Dynamic, numberMap = invalid as Dynamic, defs = invalid as Dynamic) as Object
    pool = []
    custom = []
    inherited = {}
    inherited.SetModeCaseSensitive()
    if franchise <> invalid then
        foundChannels = NxList(franchise.channels)
        foundKept = NxList(franchise.kept)
        for i = 0 to foundChannels.Count() - 1
            f = foundKept[i]
            pool.Push({ name: NxToStr(f.name), id: "f:" + NxToStr(f.id), films: NxList(f.movies).Count(), value: { found: foundChannels[i] } })
            ' The found ids a curated franchise took over (upstream's inheritsFor).
            if defs <> invalid then
                inherits = []
                for each x in NxFranchiseInheritedIDs(NxToStr(f.id), defs)
                    inherits.Push("f:" + x)
                end for
                inherited["f:" + NxToStr(f.id)] = inherits
            end if
        end for
    end if
    franchiseCount = 0
    for each c in candidates
        if c.enabled and c.foldedInto = invalid then
            if NxToStr(c.category) = "franchises" then
                pool.Push({ name: NxToStr(c.title), id: "c:" + NxToStr(c.id), films: NxNumberOr0(c.movieCount), value: { collection: c } })
                franchiseCount = franchiseCount + 1
            else
                custom.Push(c)
            end if
        end if
    end for
    channels = []
    found = []
    ' Static numbers: each entry keeps the number it was first given.
    entries = []
    byKey = {}
    byKey.SetModeCaseSensitive()
    for each e in pool
        entry = { key: e.id, name: e.name, films: e.films, inherits: inherited[e.id] }
        entries.Push(entry)
        byKey[e.id] = e
    end for
    numbering = NxFranchiseAssignNumbers(entries, numberMap, NxFranchiseNumberBase(), NxFranchiseCapacity())
    numbered = []
    for each e in pool
        if numbering.numbers.DoesExist(e.id) then numbered.Push({ key: e.id, n: numbering.numbers[e.id] })
    end for
    numbered = NxFranchiseSortByNumber(numbered)
    colors = NxFranchiseColors()
    keptCollections = 0
    for each nk in numbered
        v = byKey[nk.key].value
        number = nk.n
        slot = number - NxFranchiseNumberBase()
        if v.found <> invalid then
            ch = v.found
            ch.id = NxFranchiseIDBase() + found.Count()
            ch.number = number
            ch.colorHex = colors[slot mod colors.Count()]
            found.Push(ch)
        else
            channels.Push(NxCollectionsChannel(v.collection, "franchises", NxCollectionFranchiseIDBase() + keptCollections, number, slot))
            keptCollections = keptCollections + 1
        end if
    end for
    overFranchises = franchiseCount - keptCollections
    overFound = 0
    if franchise <> invalid then overFound = NxList(franchise.channels).Count() - found.Count()
    overCustom = 0
    for slot = 0 to custom.Count() - 1
        if slot < NxCollectionsCapacity() then
            channels.Push(NxCollectionsChannel(custom[slot], "custom", NxCollectionsIDBase() + slot, NxCollectionsNumberBase() + slot, slot))
        else
            overCustom = overCustom + 1
        end if
    end for
    return { channels: channels, found: found, numberMap: numbering.map, overCap: overFranchises + overCustom, overCapFranchises: overFranchises, overCapCustom: overCustom, overCapFound: overFound }
end function

function NxCollectionsChannel(c as Object, category as String, id as Integer, number as Integer, slot as Integer) as Object
    colors = NxFranchiseColors()
    pool = []
    pool.Append(c.items)
    return {
        id: id, number: number,
        name: c.title, colorHex: colors[slot mod colors.Count()],
        minItems: NxCollectionsMinItems(), isPremiereChannel: false, timeRestrictions: invalid,
        enabled: c.items.Count() >= NxCollectionsMinItems(), built: true,
        collection: true, collectionID: c.id, category: category, pool: pool
    }
end function

' ── The franchise fold (FranchiseCollectionFold.swift) ──────────────────────

' A franchise a collection can fold into: one stock channel (label
' "CH 100 STAR WARS", stockChannelID set) or one found franchise (label its
' name, dictionaryName set when the dictionary made it). itemKeys is a set
' of NxFranchiseItemKey over what it already airs.
function NxCollectionFoldTarget(label as String, items as Object, dictionaryName as Dynamic, stockChannelID as Dynamic) as Object
    keys = {}
    keys.SetModeCaseSensitive()
    for each it in items
        keys[NxFranchiseItemKey(it)] = true
    end for
    return { label: label, itemKeys: keys, dictionaryName: dictionaryName, stockChannelID: stockChannelID }
end function

' The label of the franchise this candidate folds into, or invalid. A
' folded collection is hidden and never built, so it folds only into a
' franchise that already airs an episode of each show it holds.
function NxCollectionFold(collection as Object, targets as Object, defs as Object, threshold = 60 as Integer) as Dynamic
    if targets.Count() = 0 then return invalid
    target = NxCollectionFoldPick(collection, targets, defs, threshold)
    if target = invalid then return invalid
    if not NxCollectionCarriesEveryShow(collection, target) then return invalid
    return target.label
end function

function NxCollectionCarriesEveryShow(collection as Object, target as Object) as Boolean
    covered = {}
    covered.SetModeCaseSensitive()
    for each it in collection.items
        if it.type = "episode" then
            show = NxCollectionsShowIdentity(it)
            ' Once one episode of a show is aired there, the show is covered.
            already = false
            if covered.DoesExist(show) then already = covered[show]
            if not already then covered[show] = target.itemKeys.DoesExist(NxFranchiseItemKey(it))
        end if
    end for
    for each show in covered
        if not covered[show] then return false
    end for
    return true
end function

function NxCollectionFoldPick(collection as Object, targets as Object, defs as Object, threshold as Integer) as Dynamic
    stockByID = {}
    available = []
    for each t in targets
        if t.stockChannelID <> invalid then
            stockByID[NxToStr(t.stockChannelID)] = t
            available.Push(t.stockChannelID)
        end if
    end for

    ' 1. Dictionary truth from enrichment: 2+ members share a franchise id
    '    the dictionary maps to a stock channel in the lineup.
    sid = NxFranchiseCollectionStockChannel(collection.items, defs, available)
    if sid <> invalid then
        t = stockByID[NxToStr(sid)]
        if t <> invalid then
            collection.foldWhy = "franchise id"
            return t
        end if
    end if

    ' 2. Dictionary by title: into the stock channel when there is one, else
    '    the found franchise the same entry made.
    def = NxFranchiseMatchFilm(collection.title, defs)
    if def <> invalid then
        collection.foldWhy = "title (" + NxToStr(def.canonicalName) + ")"
        if def.stockChannelID <> invalid then
            t = stockByID[NxToStr(def.stockChannelID)]
            if t <> invalid then return t
        end if
        for each t in targets
            if t.dictionaryName <> invalid then
                if t.dictionaryName = def.canonicalName then return t
            end if
        end for
    end if

    ' 3. The scan's own signals, when they point at a stock franchise channel.
    if collection.matchedChannel <> invalid then
        for each t in targets
            if t.stockChannelID <> invalid and t.label = collection.matchedChannel then
                collection.foldWhy = "name match"
                return t
            end if
        end for
    end if
    if collection.contentOverlap <> invalid then
        t = stockByID[NxToStr(collection.contentOverlap.channelID)]
        if t <> invalid then
            collection.foldWhy = "manifest overlap"
            return t
        end if
    end if

    ' 4. Plain item overlap: most of the collection already in one pool.
    total = collection.items.Count()
    if total = 0 then return invalid
    best = invalid
    bestCount = 0
    for each t in targets
        n = 0
        for each it in collection.items
            if t.itemKeys.DoesExist(NxFranchiseItemKey(it)) then n = n + 1
        end for
        if n > bestCount then
            best = t
            bestCount = n
        end if
    end for
    if best <> invalid then
        if NxCollectionsPercent(bestCount, total) >= threshold then
            collection.foldWhy = "item overlap " + bestCount.ToStr() + " of " + total.ToStr()
            return best
        end if
    end if
    return invalid
end function

' ── Plex ────────────────────────────────────────────────────────────────────

' Plex list endpoints take their window as X-Plex-Container-Start and
' X-Plex-Container-Size. A request with no size makes Plex log "Missing
' X-Plex-Container-Size header. This will fail with status code 400 in the
' future" (#189, upstream N-038), and a size alone would cut a long list off at
' the first window, so every list here is read through NxPlexPaged, the port
' of fetchPlexPaged. The window travels beside the path, as getJSON(path,
' { start, size }), so `path` stays the bare endpoint the golden vectors
' record.
'
' Measured on Plex 1.43.5 (2026-11-05): /library/sections/<key>/collections
' takes a size up to 1000, and /library/collections/<key>/children up to 120;
' over that the server logs "X-Plex-Container-Size header exceeds limit".
' So the children are read 120 at a time where upstream reads 300.
function NxPlexPageSize() as Integer
    return 300
end function

function NxPlexChildrenPageSize() as Integer
    return 120
end function

' plexWindowPath: `path` with the window as query parameters; without one,
' the path as it was.
function NxPlexWindowPath(path as String, win as Dynamic) as String
    if win = invalid then return path
    sep = "?"
    if Instr(1, path, "?") > 0 then sep = "&"
    return path + sep + "X-Plex-Container-Start=" + NxToStr(win.start) + "&X-Plex-Container-Size=" + NxToStr(win.size)
end function

' fetchPlexPaged: every entry of one list endpoint, read in windows of
' pageSize, or invalid when a window fails (upstream throws), so a caller
' never holds half a list. The walk ends at totalSize, or at the first short
' page when the server sends no total. A later page drops what an earlier one
' gave, so a server that ignores the start adds nothing and ends the walk, and
' 200 windows end it too.
function NxPlexPaged(fetcher as Object, path as String, listKey as String, pageSize as Integer) as Dynamic
    return NxPlexPagedFrom(fetcher, path, listKey, pageSize, fetcher.getJSON(path, { start: 0, size: pageSize }))
end function

' The same walk when the first window is already read (first is its answer,
' invalid when it failed): the children's first windows come five at a time.
function NxPlexPagedFrom(fetcher as Object, path as String, listKey as String, pageSize as Integer, first as Dynamic) as Dynamic
    all = []
    earlier = {}
    earlier.SetModeCaseSensitive()
    start = 0
    data = first
    for n = 0 to 199
        if n > 0 then data = fetcher.getJSON(path, { start: start, size: pageSize })
        if type(data) <> "roAssociativeArray" then return invalid
        container = {}
        if type(data.MediaContainer) = "roAssociativeArray" then container = data.MediaContainer
        ' An answer with no list in it did not work (plexPageList on the web, I-162): not an empty list unless it says
        ' size or totalSize 0, as Plex does. A section's collections are then skipped, a collection's children drop it,
        ' and a section list that fails fails the read.
        if type(container[listKey]) <> "roArray" and not NxPlexPageSaysEmpty(container) then return invalid
        page = NxList(container[listKey])
        fresh = []
        for each entry in page
            id = NxPlexPagedId(entry)
            if n = 0 or id = invalid then
                fresh.Push(entry)
            else if not earlier.DoesExist(id) then
                fresh.Push(entry)
            end if
        end for
        for each entry in page
            id = NxPlexPagedId(entry)
            if id <> invalid then earlier[id] = true
        end for
        all.Append(fresh)
        if page.Count() = 0 or fresh.Count() = 0 then exit for
        if NxIsNumber(container.totalSize) then
            if start + page.Count() >= container.totalSize then exit for
        else if page.Count() < pageSize then
            exit for
        end if
        ' By what came back, not by what was asked: a server may cap the
        ' window below the size.
        start = start + page.Count()
    end for
    return all
end function

' Whether an answer with no list in it says the list is empty (size or totalSize 0).
function NxPlexPageSaysEmpty(container as Object) as Boolean
    if NxIsNumber(container.size) and container.size = 0 then return true
    if NxIsNumber(container.totalSize) and container.totalSize = 0 then return true
    return false
end function

' An entry's ratingKey, else its key, as text; invalid when it has neither.
function NxPlexPagedId(entry as Dynamic) as Dynamic
    if type(entry) <> "roAssociativeArray" then return invalid
    if entry.ratingKey <> invalid then return NxToStr(entry.ratingKey)
    if entry.key <> invalid then return NxToStr(entry.key)
    return invalid
end function

' fetchPlexCollections: every collection in the server's movie and TV
' sections, deduped by ratingKey, with its child keys, as
' [{ id: "<serverKey>:<ratingKey>", title, childKeys, serverKey }], or
' invalid when the section list fails (upstream throws). A section the viewer
' switched off (`deselected`, a set of "serverKey::sectionKey", as
' NxDeselectedSections reads it; N-016) is left alone, its collections never asked
' for, as its items are never read. A section whose
' collections fail is skipped, and a collection whose children fail is
' dropped. fetcher.getJSON(path, window) returns the parsed document or
' invalid; fetcher.getMany(paths, window), when it has one, returns them all
' in order, which lets the Plex fetcher keep several requests in flight.
function NxCollectionsFetchPlex(serverKey as String, fetcher as Object, progress = invalid as Dynamic, deselected = invalid as Dynamic) as Dynamic
    sections = NxPlexPaged(fetcher, "/library/sections", "Directory", NxPlexPageSize())
    if sections = invalid then return invalid
    list = []
    seen = {}
    seen.SetModeCaseSensitive()
    for each section in sections
        if type(section) = "roAssociativeArray" then
            if (section.type = "movie" or section.type = "show") and NxSectionKept(deselected, serverKey, section.key) then
                rows = NxPlexPaged(fetcher, "/library/sections/" + NxToStr(section.key) + "/collections", "Metadata", NxPlexPageSize())
                if rows <> invalid then
                    for each c in rows
                        if type(c) = "roAssociativeArray" then
                            if c.ratingKey <> invalid then
                                k = NxToStr(c.ratingKey)
                                if not seen.DoesExist(k) then
                                    seen[k] = true
                                    list.Push(c)
                                end if
                            end if
                        end if
                    end for
                end if
            end if
        end if
    end for
    out = []
    done = 0
    batch = 25
    docs = []
    kidsSize = NxPlexChildrenPageSize()
    firstWin = { start: 0, size: kidsSize }
    for i = 0 to list.Count() - 1
        c = list[i]
        if i mod batch = 0 then
            paths = []
            for j = i to i + batch - 1
                if j < list.Count() then paths.Push("/library/collections/" + NxToStr(list[j].ratingKey) + "/children")
            end for
            if fetcher.getMany <> invalid then
                docs = fetcher.getMany(paths, firstWin)
            else
                docs = []
                for each path in paths
                    docs.Push(fetcher.getJSON(path, firstWin))
                end for
            end if
        end if
        kids = NxPlexPagedFrom(fetcher, "/library/collections/" + NxToStr(c.ratingKey) + "/children", "Metadata", kidsSize, docs[i mod batch])
        done = done + 1
        if progress <> invalid then
            progress.progress = "Reading collections: " + done.ToStr() + " of " + list.Count().ToStr()
            progress.bar = done / list.Count()
            progress.barCaption = "Collection " + done.ToStr() + " of " + list.Count().ToStr()
        end if
        if kids <> invalid then
            childKeys = []
            for each row in kids
                if type(row) = "roAssociativeArray" then childKeys.Push(NxToStr(row.ratingKey)) else childKeys.Push("")
            end for
            title = NxToStr(c.title)
            if not NxTruthy(c.title) then title = "Untitled"
            out.Push({ id: serverKey + ":" + NxToStr(c.ratingKey), title: title, childKeys: childKeys, serverKey: serverKey })
        end if
    end for
    return out
end function

' ── Jellyfin and Emby ───────────────────────────────────────────────────────

' fetchBoxSetCollections: every BoxSet the user can see, deduped by Id, with
' the ids of its films and shows, as [{ id: "<serverKey>:<Id>", title,
' childKeys, serverKey }], or invalid when the BoxSet list fails (upstream
' throws). A BoxSet whose members fail is dropped. Jellyfin lists a show by
' its series id, which the member index resolves to its episodes; Emby lists
' the show's episodes. fetcher is NxMbFetcher's shape: getJSON(path), and
' getMany(paths) when it has one.
'
' Upstream reads four BoxSets at a time, each one's pages in turn. This reads
' every BoxSet's first page 25 at a time through getMany, then any further
' pages one by one, so the requests are the same but not in the same order.
function NxCollectionsFetchBoxSets(serverKey as String, userId as String, fetcher as Object, progress = invalid as Dynamic, known = invalid as Dynamic) as Dynamic
    uid = NxUrlEncode(userId)
    ' The list of collections is paged, 500 a time (#318, as scripts/nostalgex-collections.js): a server with an
    ' auto-collections plugin can hold thousands. A page that fails fails the read, and a page that adds no
    ' collection not seen before ends it (a server that ignores StartIndex would answer the same page for ever).
    boxSets = []
    seen = {}
    seen.SetModeCaseSensitive()
    start = 0
    rowsRead = 0
    while true
        listing = fetcher.getJSON("/Items?userId=" + uid + "&IncludeItemTypes=BoxSet&Recursive=true&Fields=ChildCount&SortBy=SortName&StartIndex=" + start.ToStr() + "&Limit=500")
        if listing = invalid then return invalid
        rows = []
        if type(listing) = "roAssociativeArray" then rows = NxList(listing.Items)
        before = boxSets.Count()
        for each b in rows
            if type(b) = "roAssociativeArray" then
                if NxTruthy(b.Id) then
                    k = NxToStr(b.Id)
                    if not seen.DoesExist(k) then
                        seen[k] = true
                        boxSets.Push(b)
                    end if
                end if
            end if
        end for
        start = start + rows.Count()
        rowsRead = rowsRead + rows.Count()
        total = rowsRead
        if type(listing) = "roAssociativeArray" then
            if NxIsNumber(listing.TotalRecordCount) then total = listing.TotalRecordCount
        end if
        if rows.Count() = 0 or rowsRead >= total or boxSets.Count() = before then exit while
    end while
    out = []
    batch = 25
    firsts = []
    for i = 0 to boxSets.Count() - 1
        b = boxSets[i]
        if i mod batch = 0 then
            paths = []
            for j = i to i + batch - 1
                if j < boxSets.Count() then paths.Push(NxBoxSetPagePath(uid, boxSets[j].Id, 0))
            end for
            if fetcher.getMany <> invalid then
                firsts = fetcher.getMany(paths)
            else
                firsts = []
                for each path in paths
                    firsts.Push(fetcher.getJSON(path))
                end for
            end if
        end if
        childKeys = NxBoxSetMembers(fetcher, uid, b.Id, firsts[i mod batch])
        if progress <> invalid then
            done = i + 1
            progress.progress = "Reading collections: " + done.ToStr() + " of " + boxSets.Count().ToStr()
            progress.bar = done / boxSets.Count()
            progress.barCaption = "Collection " + done.ToStr() + " of " + boxSets.Count().ToStr()
        end if
        if childKeys <> invalid then
            ' `known`, when given, is what the scan read (NxCollectionsKnownKeys): a member from a library
            ' that is turned off, or never read, is not kept, and a BoxSet left with none is not kept (it
            ' would resolve to nothing). Roku only: the output after the member index resolves is the same.
            if known <> invalid then childKeys = NxCollectionsKeepKnown(childKeys, known)
            if known = invalid or childKeys.Count() > 0 then
                title = "Untitled"
                if NxTruthy(b.Name) then title = NxToStr(b.Name)
                out.Push({ id: serverKey + ":" + NxToStr(b.Id), title: title, childKeys: childKeys, serverKey: serverKey })
            end if
        end if
    end for
    return out
end function

' The keys a BoxSet member can resolve to for one server's scan: every item's ratingKey, and an
' episode's show key (Jellyfin lists a show by its series id, NxCollectionsResolve). An empty set
' means the scan read nothing from this server, so there is nothing for a collection to hold.
function NxCollectionsKnownKeys(items as Object, serverIndex as Integer) as Object
    known = {}
    known.SetModeCaseSensitive()
    for each it in items
        if it <> invalid then
            if it.serverIndex = serverIndex then
                known[NxToStr(it.ratingKey)] = true
                if it.type = "episode" and it.showKey <> invalid then
                    show = NxToStr(it.showKey)
                    if show <> "" then known[show] = true
                end if
            end if
        end if
    end for
    return known
end function

function NxCollectionsKeepKnown(childKeys as Object, known as Object) as Object
    kept = []
    for each k in childKeys
        if known.DoesExist(NxToStr(k)) then kept.Push(k)
    end for
    return kept
end function

function NxBoxSetPagePath(uid as String, boxSetID as Dynamic, start as Integer) as String
    return "/Items?userId=" + uid + "&ParentId=" + NxUrlEncode(NxToStr(boxSetID)) + "&Recursive=true&IncludeItemTypes=Movie,Series&StartIndex=" + start.ToStr() + "&Limit=200&SortBy=SortName"
end function

' One BoxSet's member ids, page by page from its first page: it stops at an
' empty page or once it has TotalRecordCount ids. invalid when a page fails.
function NxBoxSetMembers(fetcher as Object, uid as String, boxSetID as Dynamic, page as Dynamic) as Dynamic
    childKeys = []
    start = 0
    while true
        if page = invalid then return invalid
        items = []
        if type(page) = "roAssociativeArray" then items = NxList(page.Items)
        for each it in items
            if it = invalid then return invalid
            ' String(it.Id), as upstream reads a row with no Id.
            key = "undefined"
            if type(it) = "roAssociativeArray" then
                if it.Id <> invalid then
                    key = NxToStr(it.Id)
                else if it.DoesExist("Id") then
                    key = "null"
                end if
            end if
            childKeys.Push(key)
        end for
        start = start + items.Count()
        total = childKeys.Count()
        if type(page) = "roAssociativeArray" then
            if NxIsNumber(page.TotalRecordCount) then total = page.TotalRecordCount
        end if
        if items.Count() = 0 or childKeys.Count() >= total then return childKeys
        page = fetcher.getJSON(NxBoxSetPagePath(uid, boxSetID, start))
    end while
    return childKeys
end function

' ── The library load's collections step ─────────────────────────────────────

' refreshCollectionChannels, run after the stock pools and the franchise
' step are built. opts: channels (every channel built so far, channels.json
' entries as LibraryTask builds them plus found franchise channels), raw (the
' scanned collections), items (the library), serverKeys (serverIndex string
' to the collection id's server key), manifest, enabledKeys
' (NxSavedCollectionKeys), and, while the FRANCHISES package is on,
' franchise (NxFranchiseStep's result), franchiseBundleIDs and defs.
'
' Returns { channels (the collection channels to add), found (the found
' franchise channels to add, numbered in the shared franchise pool), rows
' (Settings: every collection that didn't fold, as { id, title, detail,
' enabled, channelNumber }), folded ([{ title, into }]), overCap,
' overCapFranchises, overCapCustom, overCapFound }.
function NxCollectionsStep(opts as Object) as Object
    ' What the scan compares against: every stock channel built with enough
    ' to air, its package on or not (the web tuner's staticChannels).
    staticChannels = []
    channelsByID = {}
    for each ch in opts.channels
        if ch.id < NxFranchiseIDBase() then
            channelsByID[NxToStr(ch.id)] = ch
            minItems = 50
            if NxTruthy(ch.minItems) then minItems = ch.minItems
            if ch.built = true and ch.pool.Count() >= minItems then staticChannels.Push(ch)
        end if
    end for

    ' Fold targets: the package's classics among them, then the found
    ' franchises no classic covers, switched on or not (applyFranchiseFolds).
    targets = []
    defs = NxList(opts.defs)
    if opts.franchise <> invalid then
        for each ch in staticChannels
            if NxHasValue(NxList(opts.franchiseBundleIDs), ch.id) then
                dictName = invalid
                for each d in defs
                    if d.stockChannelID <> invalid then
                        if d.stockChannelID = ch.id and dictName = invalid then dictName = d.canonicalName
                    end if
                end for
                targets.Push(NxCollectionFoldTarget(NxCollectionsChannelLabel(ch), ch.pool, dictName, ch.id))
            end if
        end for
        for each f in opts.franchise.found
            if f.coveredByChannelID = invalid then
                members = []
                members.Append(f.movies)
                members.Append(f.tvItems)
                dictName = invalid
                if f.fromDictionary then dictName = f.name
                targets.Push(NxCollectionFoldTarget(f.name, members, dictName, invalid))
            end if
        end for
    end if

    index = NxCollectionsIndexLibrary(opts.items, opts.serverKeys)
    candidates = NxCollectionsBuildCandidates(opts.raw, index, {
        staticChannels: staticChannels, channelsByID: channelsByID, manifest: opts.manifest,
        enabledKeys: opts.enabledKeys, foldTargets: targets, defs: defs
    })
    ' The Apple TV app's split (CollectionClassifier.swift), which the web
    ' tuner doesn't have: FRANCHISES numbered with the found franchises.
    for each c in candidates
        c.category = NxCollectionClassify(c.serverTitle, c.items)
    end for
    built = NxCollectionsMaterialize(candidates, opts.franchise, opts.numberMap, opts.defs)
    numberOf = {}
    numberOf.SetModeCaseSensitive()
    for each ch in built.channels
        numberOf[ch.collectionID] = ch.number
    end for
    rows = []
    folded = []
    for each c in candidates
        if c.foldedInto <> invalid then
            folded.Push({ title: c.title, into: c.foldedInto, why: NxToStr(c.foldWhy), items: c.items.Count() })
        else
            detail = NxCollectionsDuplicateWarning(c)
            warned = detail <> invalid
            if detail = invalid then detail = NxCollectionsMemberSummary(c)
            rows.Push({ id: c.id, title: c.title, detail: detail, warned: warned, category: c.category, enabled: c.enabled, channelNumber: numberOf[c.id] })
        end if
    end for
    return { channels: built.channels, found: built.found, numberMap: built.numberMap, rows: rows, folded: folded, overCap: built.overCap, overCapFranchises: built.overCapFranchises, overCapCustom: built.overCapCustom, overCapFound: built.overCapFound }
end function
