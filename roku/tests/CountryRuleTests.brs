' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' The `countries` channel rule (docs/COUNTRY-RULE.md) and the add-on guard for the live channels.json.
'
'   - The golden file the Apple TV, the web engine and Android run (scripts/country-golden.json, copied by
'     gen-vectors.mjs): the embedded name table equals its `table`, each `names` entry reads as its code, and
'     each of its cases gives its verdict, through NxCountriesMatch and through NxItemPasses.
'   - What only this port has: the gate before the manifest, the lower-case keys of a saved library, how the
'     Plex, Jellyfin and Emby readers keep a title's countries, and how enrichment keeps TMDB's origin.
'   - The guard: an add-on is merged only when this build reads every key it requires, whole or not at all.
'     What the released apps do with an add-on is not run here: it is checked on the released trees (1.0.16,
'     1.0.17) by tests/tools/AddOnsReleasedProof.brs, and the result is in docs/DEVLOG.md.
'
' Returns the failure count.

function NxRunCountryRuleTests(goldenPath as String) as Integer
    r = { pass: 0, fail: 0 }
    golden = ParseJson(ReadAsciiFile(goldenPath))
    if golden = invalid then
        print "FAIL cannot read "; goldenPath
        return 1
    end if

    ' ── The shared file ──
    NxCheck(r, "the embedded table is the golden table", NxCountryTableText(), golden.table)
    for each raw in golden.names
        want = golden.names[raw]
        got = NxCountryCode(raw)
        NxCheck(r, "name " + FormatJson(raw), FormatJson(got), FormatJson(want))
    end for
    for each c in golden.cases
        item = { type: c.type, title: "T", genres: ["Drama"], enrichment: { originCountries: c.tmdbOrigin } }
        if c.server.Count() > 0 then item.countries = c.server
        verdict = NxCountriesMatch(item, NxFilterItem(item), NxCountryRuleSet(c.rule))
        NxCheck(r, c.name, FormatJson(verdict), FormatJson(c.expect))
        ch = NxFilterChannel({ id: 9001, rules: { type: c.type, countries: c.rule } })
        via = NxItemPasses(item, ch, invalid, [], NxFilterClock())
        NxCheck(r, c.name + " (NxItemPasses)", FormatJson(via <> ""), FormatJson(c.expect))
    end for
    ' A channel without the rule has no gate.
    plain = NxFilterChannel({ id: 9002, rules: { type: "movie" } })
    NxCheck(r, "no rule, no gate", NxItemPasses({ type: "movie", title: "T", genres: [] }, plain, invalid, [], NxFilterClock()), "rules")
    NxCheck(r, "a list of blanks is no gate", FormatJson(NxFilterChannel({ id: 9003, rules: { countries: [" ", ""] } }).hasCountryRule), "false")

    ' ── The gate sits before every way onto a channel ──
    clock = NxFilterClock()
    gb = { type: "episode", title: "Britcom", genres: ["Comedy"], countries: ["United Kingdom"], tmdbID: "1", ratingKey: "a" }
    us = { type: "episode", title: "Sitcom", genres: ["Comedy"], countries: ["United States of America"], tmdbID: "2", ratingKey: "b" }
    none = { type: "episode", title: "Nowhere", genres: ["Comedy"], tmdbID: "3", ratingKey: "c" }
    comedy = NxFilterChannel({ id: 9004, rules: { genres: { include: ["Comedy"] }, countries: ["GB"] } })
    NxCheck(r, "genre and country: GB comedy", NxItemPasses(gb, comedy, invalid, [], clock), "rules")
    NxCheck(r, "genre and country: US comedy", NxItemPasses(us, comedy, invalid, [], clock), "")
    NxCheck(r, "genre and country: a comedy with no country", NxItemPasses(none, comedy, invalid, [], clock), "")
    drama = { type: "episode", title: "Drama", genres: ["Drama"], countries: ["United Kingdom"], tmdbID: "4", ratingKey: "d" }
    NxCheck(r, "genre and country: GB drama is not a comedy", NxItemPasses(drama, comedy, invalid, [], clock), "")
    manifest = { items: { "tv:2": { channels: [9004] }, "tv:1": { channels: [9004] } } }
    NxCheck(r, "the manifest claims a US title for the channel: the country gate still says no", NxItemPasses(us, comedy, manifest, [], clock), "")
    NxCheck(r, "the manifest claims a GB title: it comes in by the manifest", NxItemPasses(gb, comedy, manifest, [], clock), "manifest")
    editorial = NxFilterChannel({ id: 9005, rules: { editorialOverrides: ["Sitcom"], countries: ["GB"] } })
    NxCheck(r, "an editorial override does not get round the gate", NxItemPasses(us, editorial, invalid, [], clock), "")
    ' A saved library holds a record's keys in lower case on a TV (NxEnriched reads both).
    saved = { type: "episode", title: "Saved", genres: ["Comedy"], enrichment: { "origincountries": ["GB"] } }
    NxCheck(r, "TMDB origin from a saved library's lower case key", NxItemPasses(saved, comedy, invalid, [], clock), "rules")
    ' A film: TMDB's origin first, every one in the list.
    film = { type: "movie", title: "Film", genres: ["Comedy"], countries: ["United Kingdom"], enrichment: { originCountries: ["GB", "US"] } }
    NxCheck(r, "a film with origin GB and US is not British", NxItemPasses(film, comedy, invalid, [], clock), "")

    ' ── How the readers keep a title's countries ──
    mg = CreateObject("roRegex", "music", "i")
    raw = { ratingKey: "9", title: "Film", duration: 6000000, Genre: [{ tag: "Drama" }], Country: [{ tag: "United Kingdom" }, { tag: "France" }, { tag: "" }, "x"] }
    mv = NxPlexMovieItem(raw, { key: "1", type: "movie" }, false, mg)
    NxCheck(r, "Plex film: the Country tags, as names", FormatJson(mv.countries), "[""United Kingdom"",""France""]")
    bare = NxPlexMovieItem({ ratingKey: "10", title: "Bare", duration: 6000000 }, { key: "1", type: "movie" }, false, mg)
    NxCheck(r, "Plex film with no Country tag: no key", FormatJson(bare.DoesExist("countries")), "false")
    show = { title: "Show", ratingKey: "s", Country: [{ tag: "Australia" }] }
    e1 = NxPlexEpisodeItem({ ratingKey: "e1", title: "One", duration: 1500000 }, show, [], invalid, false)
    e2 = NxPlexEpisodeItem({ ratingKey: "e2", title: "Two", duration: 1500000 }, show, [], invalid, false)
    NxCheck(r, "Plex episodes take the show's countries", FormatJson(e1.countries) + FormatJson(e2.countries), "[""Australia""][""Australia""]")
    NxCheck(r, "Plex show with no Country tag: its episodes have no key", FormatJson(NxPlexEpisodeItem({ ratingKey: "e3", title: "Three", duration: 1500000 }, { title: "S", ratingKey: "t" }, [], invalid, false).DoesExist("countries")), "false")
    jf = { Id: "j1", Name: "Film", RunTimeTicks: 36000000000&, ProductionLocations: ["New Zealand", "United States of America"] }
    NxCheck(r, "Jellyfin film: ProductionLocations", FormatJson(NxMbMovieItem(jf, false, mg).countries), "[""New Zealand"",""United States of America""]")
    series = { Id: "sr", Name: "Series", ProductionLocations: ["Ireland"] }
    ep = { Id: "ep1", Name: "Ep", RunTimeTicks: 18000000000& }
    NxCheck(r, "Jellyfin episode: its series' ProductionLocations", FormatJson(NxMbEpisodeItem(ep, series, [], invalid, false).countries), "[""Ireland""]")
    NxCheck(r, "Jellyfin film with none: no key", FormatJson(NxMbMovieItem({ Id: "j2", Name: "F", RunTimeTicks: 36000000000& }, false, mg).DoesExist("countries")), "false")

    ' ── Enrichment keeps TMDB's origin ──
    tv = ParseJson("{""origin_country"":[""gb"",""US""],""production_countries"":[{""iso_3166_1"":""FR""}]}")
    NxCheck(r, "TV: origin_country as upper case codes, in order", FormatJson(NxEnrichOriginCountries(tv, "tv")), "[""GB"",""US""]")
    NxCheck(r, "film with origin_country: it, not production_countries", FormatJson(NxEnrichOriginCountries(tv, "movie")), "[""GB"",""US""]")
    prod = ParseJson("{""origin_country"":[],""production_countries"":[{""iso_3166_1"":""nz"",""name"":""New Zealand""},{""iso_3166_1"":""US""}]}")
    NxCheck(r, "film with no origin_country: production_countries codes", FormatJson(NxEnrichOriginCountries(prod, "movie")), "[""NZ"",""US""]")
    NxCheck(r, "TV with no origin_country: none (production_countries are a film's)", FormatJson(NxEnrichOriginCountries(prod, "tv")), "[]")
    NxCheck(r, "an answer with neither key adds nothing", FormatJson(NxEnrichOriginCountries(ParseJson("{""keywords"":{}}"), "movie")), "null")
    NxCheck(r, "an answer with empty lists gives []", FormatJson(NxEnrichOriginCountries(ParseJson("{""origin_country"":[],""production_countries"":[]}"), "movie")), "[]")
    rec = NxParseTMDBResponse(tv, "5", invalid, "tv", "2026-01-01T00:00:00.000Z")
    NxCheck(r, "the record the shared vectors hold stays as it was", FormatJson(rec.DoesExist("originCountries")), "false")
    row = NxEnrichFromSupabaseRow({ tmdb_id: 7, media_type: "movie", origin_countries: ["GB", "IE"] }, 1760000000&)
    NxCheck(r, "a Supabase row's origin_countries", FormatJson(row.originCountries), "[""GB"",""IE""]")
    NxCheck(r, "a row without the column has no key", FormatJson(NxEnrichFromSupabaseRow({ tmdb_id: 8, media_type: "movie" }, 1760000000&).DoesExist("originCountries")), "false")
    withOrigin = NxEnrichFromSupabaseRow({ tmdb_id: 7, media_type: "movie", origin_countries: [] }, 1760000000&)
    without = NxEnrichFromSupabaseRow({ tmdb_id: 8, media_type: "movie" }, 1760000000&)
    groups = NxEnrichUpsertGroups([withOrigin, without], false)
    NxCheck(r, "an upsert never mixes rows with and without origin_countries", groups.Count().ToStr() + " " + FormatJson(groups[0].columns.Count() = groups[1].columns.Count() + 1) + " " + FormatJson(groups[0].rows.Count() + groups[1].rows.Count()), "2 true 2")

    ' ── The guard: add-ons ──
    NxCheck(r, "this build reads the countries key", NxSupportedAddOnKeys().Join(","), "countries")
    base = NxCountryDoc()
    ok = NxCountryAddOn("the-telly", ["countries"], 426)
    doc = NxApplyAddOns(NxCountryDoc(ok))
    NxCheck(r, "an add-on that requires only known keys is merged", NxCountryShape(doc), "3 channels [1,2,426] 2 bundles [a,telly] 1 rules")
    doc = NxApplyAddOns(NxCountryDoc(NxCountryAddOn("later", ["countries", "futureKey"], 427)))
    NxCheck(r, "one that needs a key this build lacks is left out whole", NxCountryShape(doc), "2 channels [1,2] 1 bundles [a] 0 rules")
    doc = NxApplyAddOns(NxCountryDoc(NxCountryAddOn("none", [], 428)))
    NxCheck(r, "an empty requires list: left out whole", NxCountryShape(doc), "2 channels [1,2] 1 bundles [a] 0 rules")
    noReq = NxCountryAddOn("noreq", ["countries"], 429)
    noReq.Delete("requires")
    NxCheck(r, "no requires list: left out", NxCountryShape(NxApplyAddOns(NxCountryDoc(noReq))), "2 channels [1,2] 1 bundles [a] 0 rules")
    clash = NxCountryAddOn("clash", ["countries"], 2)
    NxCheck(r, "a channel id the file already has: left out whole", NxCountryShape(NxApplyAddOns(NxCountryDoc(clash))), "2 channels [1,2] 1 bundles [a] 0 rules")
    badBundle = NxCountryAddOn("dupe", ["countries"], 430)
    badBundle.bundles = [{ id: "a", name: "A", channelIDs: [430] }]
    NxCheck(r, "a bundle id the file already has: left out whole", NxCountryShape(NxApplyAddOns(NxCountryDoc(badBundle))), "2 channels [1,2] 1 bundles [a] 0 rules")
    badReq = NxCountryAddOn("badreq", ["countries"], 436)
    badReq.requires = "countries"
    NxCheck(r, "a requires that is not a list: left out whole", NxCountryShape(NxApplyAddOns(NxCountryDoc(badReq))), "2 channels [1,2] 1 bundles [a] 0 rules")
    noName = NxCountryAddOn("noname", ["countries"], 431)
    noName.channels[0].Delete("name")
    NxCheck(r, "a channel with no name: left out whole", NxCountryShape(NxApplyAddOns(NxCountryDoc(noName))), "2 channels [1,2] 1 bundles [a] 0 rules")
    NxCheck(r, "an add-on that is not an object: left out", NxCountryShape(NxApplyAddOns(NxCountryDoc("x"))), "2 channels [1,2] 1 bundles [a] 0 rules")
    both = NxCountryDoc(NxCountryAddOn("one", ["countries"], 432))
    both.addOns.Push(NxCountryAddOn("two", ["countries", "futureKey"], 433))
    both.addOns.Push(NxCountryAddOn("three", ["countries"], 434))
    NxCheck(r, "each add-on stands or falls alone, in file order", NxCountryShape(NxApplyAddOns(both)), "4 channels [1,2,432,434] 3 bundles [a,one,three] 2 rules")
    NxCheck(r, "a file without add-ons is unchanged", NxCountryShape(NxApplyAddOns(NxCountryDoc())), "2 channels [1,2] 1 bundles [a] 0 rules")
    NxCheck(r, "an addOns that is not a list is ignored", NxCountryShape(NxApplyAddOns({ version: 5, addOns: "x", channels: [], bundles: [], exclusiveRules: [] })), "0 channels [] 0 bundles [] 0 rules")
    ' The live file takes an add-on without a new formatVersion, and the config a guide build reads has it merged.
    text = NxCountryText(NxCountryDoc(ok))
    NxCheck(r, "a file with add-ons is accepted at format 1", FormatJson(NxLiveChannelsAccept(text, 5).ok), "true")
    dir = "tmp:/nx-country-rule-test"
    CreateDirectory(dir)
    CreateDirectory(dir + "/root")
    bpath = dir + "/channels.json"
    older = NxCountryDoc()
    older.version = 5
    NxLiveWriteFile(bpath, NxCountryText(older))
    NxLiveChannelsStore(text, dir + "/root", NxFakeRegistry(), 1800000000&, 5)
    got = NxChannelsConfig(dir + "/root", bpath)
    NxCheck(r, "the saved copy's config has the add-on merged", got.source + " " + NxCountryShape(got.config), "cache 3 channels [1,2,426] 2 bundles [a,telly] 1 rules")
    older = NxCountryDoc(NxCountryAddOn("pkg", ["countries"], 440))
    older.version = 5
    NxLiveWriteFile(bpath, NxCountryText(older))
    DeleteFile(NxLiveChannelsPath(dir + "/root"))
    got = NxChannelsConfig(dir + "/root", bpath)
    NxCheck(r, "so does the bundled copy's", got.source + " " + NxCountryShape(got.config), "bundled 3 channels [1,2,440] 2 bundles [a,pkg] 1 rules")
    DeleteFile(bpath)
    DeleteDirectory(dir + "/root")
    DeleteDirectory(dir)
    ' And the merged channel airs only what the rule lets in: THE TELLY's shape end to end through the pools.
    merged = NxApplyAddOns(NxCountryDoc(ok))
    telly = invalid
    for each c in merged.channels
        if c.id = 426 then telly = c
    end for
    tc = NxFilterChannel(telly)
    NxCheck(r, "the merged channel takes a British comedy", NxItemPasses(gb, tc, invalid, [], clock), "rules")
    NxCheck(r, "and not a US one", NxItemPasses(us, tc, invalid, [], clock), "")

    print "country rule: "; r.pass; " passed, "; r.fail; " failed"
    return r.fail
end function

' A doc with two channels, one bundle, no exclusive rules, plus one add-on (an object, or anything else) when given.
' A doc as the live file reads: `version` first, in the head of the text (NxLiveVersionOf reads only that
' far), which FormatJson's sorted keys would not give.
function NxCountryText(doc as Object) as String
    v = doc.version
    doc.Delete("version")
    body = FormatJson(doc)
    doc.version = v
    return "{""version"":" + v.ToStr() + "," + Mid(body, 2)
end function

function NxCountryDoc(addOn = invalid as Dynamic) as Object
    doc = {
        version: 6,
        channels: [{ id: 1, name: "ONE", rules: {} }, { id: 2, name: "TWO", rules: {} }],
        bundles: [{ id: "a", name: "A", channelIDs: [1, 2] }],
        exclusiveRules: []
    }
    if addOn <> invalid then doc.addOns = [addOn]
    return doc
end function

function NxCountryAddOn(id as String, requires as Object, channelId as Integer) as Object
    return {
        id: id,
        requires: requires,
        bundles: [{ id: id.Replace("the-", ""), name: id, channelIDs: [channelId] }],
        channels: [{ id: channelId, number: 140, name: "BRITCOM", category: "telly", minItems: 3, rules: { genres: { include: ["Comedy"] }, countries: ["GB", "IE", "AU", "NZ"] } }],
        exclusiveRules: [{ channelIDs: [channelId], genres: ["x"] }]
    }
end function

' "<n> channels [ids] <n> bundles [ids] <n> rules": what a config holds, for one line of a check.
function NxCountryShape(doc as Object) as String
    ids = []
    for each c in doc.channels
        ids.Push(c.id.ToStr())
    end for
    bids = []
    for each b in doc.bundles
        bids.Push(b.id)
    end for
    return doc.channels.Count().ToStr() + " channels [" + ids.Join(",") + "] " + doc.bundles.Count().ToStr() + " bundles [" + bids.Join(",") + "] " + doc.exclusiveRules.Count().ToStr() + " rules"
end function
