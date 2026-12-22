' What a build that predates the `countries` rule does with a live channels.json that carries it. Run on the
' tree of a released build, not on this branch's tests: it uses only functions that build already has
' (NxLiveChannelsAccept, NxFilterChannel, NxFilterPoolsByServer, NxPoolChannelIds, NxGuideOrder, NxAutoEnableCandidates,
' NxBundlesWithContent), so the same file runs on 1.0.16 and 1.0.17.
'
'   git worktree add --detach /tmp/nx-1016 roku-v1.0.16     # or roku/1.0.17-candidate
'   cd /tmp/nx-1016/roku
'   brs --root . /path/to/this/AddOnsReleasedProof.brs source/*/*.brs      (every source/ file but source/main.brs)
'
' Three shapes of the same eight channels (THE TELLY, ids 426-433, numbers 140-147; the rules are made up
' from the real ones' form):
'   A. in `channels` and `bundles`, with `countries` as an unknown rule key
'   B. the same with formatVersion 2
'   C. in a top-level `addOns` list (docs/COUNTRY-RULE.md section 6), outside both lists
' It prints what the build does with each. The off-device interpreter is the same BrightScript the Roku runs,
' but the guide's components do not run in it: what a viewer sees on a TV is read from this code, not seen.
'
' Copyright (c) 2026 nostalgex-roku contributors, MIT License.

function PxItem(i as Integer, title as String, kind as String, genres as Object, extra = {} as Object) as Object
    it = { title: title, type: kind, genres: genres, ratingKey: "k" + i.ToStr(), duration: 45, year: 2015, serverIndex: 0, librarySource: "movie", contentRating: "TV-14", viewCount: 0, rating: 7, userRating: 0, studio: "", summary: "" }
    if kind = "episode" then it.librarySource = "tv"
    it.Append(extra)
    return it
end function

function PxFixture() as Object
    items = []
    n = 0
    ' 4 US comedy shows, 4 GB comedy shows (the old build has no country field, so they read the same), 3 AU dramas
    for i = 1 to 4
        n = n + 1 : items.Push(PxItem(n, "US Sitcom " + i.ToStr(), "episode", ["Comedy"], { countryHint: "US" }))
    end for
    for i = 1 to 4
        n = n + 1 : items.Push(PxItem(n, "GB Sitcom " + i.ToStr(), "episode", ["Comedy"], { countryHint: "GB" }))
    end for
    for i = 1 to 3
        n = n + 1 : items.Push(PxItem(n, "AU Drama " + i.ToStr(), "episode", ["Drama"], { countryHint: "AU" }))
    end for
    for i = 1 to 3
        n = n + 1 : items.Push(PxItem(n, "US Crime " + i.ToStr(), "episode", ["Crime"], { countryHint: "US" }))
    end for
    for i = 1 to 3
        n = n + 1 : items.Push(PxItem(n, "US Film " + i.ToStr(), "movie", ["Action"], { countryHint: "US" }))
    end for
    for i = 1 to 3
        n = n + 1 : items.Push(PxItem(n, "GB Film " + i.ToStr(), "movie", ["Drama"], { countryHint: "GB" }))
    end for
    return items
end function

' THE TELLY as it would plausibly be written (channel ids 426-433, numbers 140-147); the real
' definitions are not written yet. Every rule other than `countries` is one the build knows.
function PxSet() as Object
    return ["GB", "IE", "AU", "NZ"]
end function

function PxTellyChannels() as Object
    mk = function(id, num, name, rules)
        return { id: id, number: num, name: name, colorHex: "#C8102E", category: "telly", minItems: 3, rules: rules }
    end function
    return [
        mk(426, 140, "BRITCOM", { source: "tv", genres: { include: ["Comedy"] }, countries: PxSet() }),
        mk(427, 141, "PANEL SHOWS", { source: "tv", keywords: ["panel show"], countries: PxSet() }),
        mk(428, 142, "TELLY DRAMA", { source: "tv", genres: { include: ["Drama"] }, countries: PxSet() }),
        mk(429, 143, "PROPER COPPERS", { source: "tv", genres: { include: ["Crime"] }, countries: PxSet() }),
        mk(430, 144, "PERIOD PIECE", { genres: { include: ["History"] }, countries: PxSet() }),
        mk(431, 145, "TELLY DOCS", { source: "tv", genres: { include: ["Documentary"] }, countries: PxSet() }),
        mk(432, 146, "AUSSIE TV", { countries: ["AU", "NZ"] }),
        mk(433, 147, "PICTURE HOUSE", { type: "movie", countries: PxSet() })
    ]
end function

function PxDocWithTellyInMain() as Object
    doc = ParseJson(ReadAsciiFile("pkg:/data/channels.json"))
    ids = []
    for each ch in PxTellyChannels()
        doc.channels.Push(ch)
        ids.Push(ch.id)
    end for
    doc.bundles.Push({ id: "telly", name: "THE TELLY", description: "British, Irish, Australian and New Zealand TV", channelIDs: ids })
    doc.version = doc.version + 1
    return doc
end function

sub Main()
    print "=== build under test: "; ParseManifestBuild(); " ==="
    base = ParseJson(ReadAsciiFile("pkg:/data/channels.json"))
    bundledVersion = base.version
    print "bundled channels.json version "; bundledVersion; ", "; base.channels.Count(); " channels, "; base.bundles.Count(); " bundles"

    ' ── Shape A: THE TELLY in the main lists, `countries` as an unknown rule key ──
    docA = PxDocWithTellyInMain()
    textA = FormatJson(docA)
    resA = NxLiveChannelsAccept(textA, bundledVersion)
    print "A. TELLY in channels/bundles, unknown rule key `countries`: accepted="; resA.ok; " reason='"; resA.reason; "'"
    if resA.ok then
        config = resA.doc
        bundlesOn = ["nostalgex", "telly"]
        poolIds = NxPoolChannelIds(config, bundlesOn)
        defs = []
        for each def in config.channels
            if poolIds.DoesExist(def.id.ToStr()) and def.id >= 426 then defs.Push({ id: def.id.ToStr(), compiled: NxFilterChannel(def), def: def })
        end for
        items = PxFixture()
        pools = NxFilterPoolsByServer(items, defs, invalid, NxFilterExclusiveRules(config.exclusiveRules), NxFilterClock(), "plex")
        channels = []
        for each d in defs
            pool = pools[d.id]
            us = 0
            nonTelly = 0
            for each it in pool
                if it.countryHint = "US" then us = us + 1
            end for
            enabled = pool.Count() >= d.def.minItems
            print "   CH "; d.def.number; " "; d.def.name; ": pool "; pool.Count(); " of "; items.Count(); " items, "; us; " of them US-made, airs="; enabled
            channels.Push({ id: d.def.id, number: d.def.number, name: d.def.name, enabled: enabled, built: true })
        end for
        ' what a first run with no content does: autoEnableBundlesWithContent
        cand = NxAutoEnableCandidates(config.bundles, ["nostalgex"])
        withContent = NxBundlesWithContent(config.bundles, cand, channels)
        print "   bundles a first run with nothing on would switch on by itself (candidates with content): "; FormatJson(withContent)
        ordered = NxGuideOrder(config, channels, ["telly"], NxFilterClock())
        print "   guide with only the TELLY package on: "; ordered.Count(); " channels in the lineup"
    end if

    ' ── Shape B: formatVersion 2 ──
    docB = PxDocWithTellyInMain()
    docB.formatVersion = 2
    resB = NxLiveChannelsAccept(FormatJson(docB), bundledVersion)
    print "B. formatVersion 2: accepted="; resB.ok; " reason='"; resB.reason; "'"

    ' ── Shape C: nothing TELLY in channels/bundles; the add-on in a top-level `addOns` list ──
    docC = ParseJson(ReadAsciiFile("pkg:/data/channels.json"))
    docC.version = docC.version + 1
    docC.addOns = [{ id: "the-telly", requires: ["countries"], bundles: [{ id: "telly", name: "THE TELLY", description: "British, Irish, Australian and New Zealand TV", channelIDs: [426, 427, 428, 429, 430, 431, 432, 433] }], channels: PxTellyChannels() }]
    resC = NxLiveChannelsAccept(FormatJson(docC), bundledVersion)
    print "C. top-level `addOns`, formatVersion left at 1: accepted="; resC.ok; " reason='"; resC.reason; "'"
    if resC.ok then
        anyTelly = false
        for each ch in resC.doc.channels
            if ch.id >= 426 then anyTelly = true
        end for
        anyBundle = false
        for each b in resC.doc.bundles
            if b.id = "telly" then anyBundle = true
        end for
        print "   channels in the lineup config: "; resC.doc.channels.Count(); " (bundled "; base.channels.Count(); "), bundles "; resC.doc.bundles.Count(); " (bundled "; base.bundles.Count(); "), any TELLY channel in channels: "; anyTelly; ", TELLY in bundles: "; anyBundle
        ' The same pass through the pools as shape A, over the config as it stands: no TELLY channel, no pool.
        poolIds = NxPoolChannelIds(resC.doc, ["nostalgex", "telly"])
        built = 0
        for each id in poolIds
            if Val(id) >= 426 then built = built + 1
        end for
        print "   TELLY channel ids the pools would build with the package on: "; built
    end if
end sub


function ParseManifestBuild() as String
    for each line in ReadAsciiFile("pkg:/manifest").Split(Chr(10))
        if Left(line, 14) = "build_version=" then return Mid(line, 15)
    end for
    return "?"
end function
