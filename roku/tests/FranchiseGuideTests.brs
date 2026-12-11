' Runs source/guide/Franchises.brs, the franchise step of the library load,
' over cases transcribed from upstream's FranchiseSettingsTests.swift and
' FranchiseNumberingTests.swift (at the commit in data/UPSTREAM). Stock
' channels are built from their real channels.json rules through the filter,
' as the library load builds them. The server-collection fold cases are in
' tests/CollectionTests.brs. Returns the failure count.

function NxRunFranchiseGuideTests(configPath as String, dictionaryPath as String) as Integer
    config = ParseJson(ReadAsciiFile(configPath))
    defs = NxFranchiseDefinitions(ParseJson(ReadAsciiFile(dictionaryPath)))
    if config = invalid or defs.Count() = 0 then
        print "FAIL cannot read "; configPath; " or "; dictionaryPath
        return 1
    end if
    r = { pass: 0, fail: 0 }
    t = { config: config, defs: defs }

    ' testFoundFranchiseDefaultsOffAndItsSwitchPersistsAcrossRelaunch
    items = NxFgFilms(NxFgWick())
    s = NxFgStep(t, items, NxFranchiseChoices([], []))
    NxCheck(r, "found franchise listed", NxFgFoundNames(s), "JOHN WICK")
    NxCheck(r, "found franchise id", s.found[0].id, "dict:JOHN WICK")
    NxCheck(r, "found franchise count", NxFgRow(s, "JOHN WICK").countLabel, "3 movies")
    NxCheck(r, "found franchises default off", NxFgBool(s.found[0].enabled), "false")
    NxCheck(r, "no channel while off", s.channels.Count().ToStr(), "0")
    choices = NxFranchiseChoices([], [])
    NxFranchiseRecordChoice(choices, "dict:JOHN WICK", true)
    NxCheck(r, "choice saved as a plain list", NxFranchiseChoiceLists(choices).enabled.Join(","), "dict:JOHN WICK")
    s = NxFgStep(t, NxFgFilms(NxFgWick()), choices)
    NxCheck(r, "switched on: one channel", NxFgChannelNames(s), "JOHN WICK")
    NxFranchiseRecordChoice(choices, "dict:JOHN WICK", false)
    NxCheck(r, "switched off: enabled list empties", NxFranchiseChoiceLists(choices).enabled.Join(","), "")
    s = NxFgStep(t, NxFgFilms(NxFgWick()), choices)
    NxCheck(r, "switched off: channel leaves", s.channels.Count().ToStr(), "0")

    ' testAddAllThenRemoveAllRebuildTheLineup
    items = NxFgFilms(NxFgWick())
    items.Append(NxFgFilms(NxFgHunger()))
    items.Append(NxFgFilms(NxFgSpyKids()))
    s = NxFgStep(t, items, NxFranchiseChoices([], []))
    NxCheck(r, "found in builder order", NxFgFoundNames(s), "JOHN WICK,SPY KIDS,THE HUNGER GAMES")
    choices = NxFranchiseChoices([], [])
    for each f in s.found
        NxFranchiseRecordChoice(choices, f.id, true)
    end for
    NxCheck(r, "add all: saved ids", NxFranchiseChoiceLists(choices).enabled.Join(","), "dict:JOHN WICK,dict:THE HUNGER GAMES,tmdb:99999")
    s = NxFgStep(t, items, choices)
    NxCheck(r, "add all: channels", NxFgChannelNames(s), "JOHN WICK,SPY KIDS,THE HUNGER GAMES")
    nums = []
    ids = []
    for each ch in s.channels
        nums.Push(ch.number.ToStr())
        ids.Push(ch.id.ToStr())
    end for
    NxCheck(r, "add all: numbers from 311", nums.Join(","), "311,312,313")
    NxCheck(r, "add all: runtime ids", ids.Join(","), "1000000,1000001,1000002")
    for each f in s.found
        NxFranchiseRecordChoice(choices, f.id, false)
    end for
    s = NxFgStep(t, items, choices)
    NxCheck(r, "remove all: no channels", s.channels.Count().ToStr(), "0")

    ' testTVJoinShowsInTheCountLabel
    items = NxFgFilms(NxFgWick())
    items.Push(NxFgEpisode("e1", "The Continental: From the World of John Wick"))
    items.Push(NxFgEpisode("e2", "The Continental: From the World of John Wick"))
    s = NxFgStep(t, items, NxFranchiseChoices(["dict:JOHN WICK"], []))
    NxCheck(r, "tv join count label", NxFgRow(s, "JOHN WICK").countLabel, "3 movies, 1 show")
    NxCheck(r, "tv join pool", s.channels[0].pool.Count().ToStr(), "5")

    ' testStarWarsPoolMixesTheFilmsAndTheMandalorian
    items = NxFgFilms(NxFgStarWars())
    items.Push(NxFgEpisode("m1", "The Mandalorian"))
    items.Push(NxFgEpisode("m2", "The Mandalorian"))
    s = NxFgStep(t, items, NxFranchiseChoices([], []))
    NxCheck(r, "star wars pool: films and the show", NxFgPool(s, 100), "m1,m2,sw1,sw2,sw3")
    NxCheck(r, "star wars row", NxFgRow(s, "STAR WARS").countLabel, "3 movies, 1 show")

    ' testMarvelFilmsStayStudioRuledAndItsShowsJoinCH101
    items = NxFgFilms(NxFgStarWars())
    items.Append(NxFgMarvel())
    items.Push(NxFgMovie("echoFilm", "Echo"))
    items.Push(NxFgEpisode("loki1", "Loki"))
    items.Push(NxFgEpisode("loki2", "Loki"))
    items.Push(NxFgEpisode("wi1", "What If...?"))
    items.Push(NxFgEpisode("echo1", "Echo"))
    items.Push(NxFgEpisode("ep1", "Echo Park"))
    s = NxFgStep(t, items, NxFranchiseChoices([], []))
    NxCheck(r, "marvel pool", NxFgPool(s, 101), "echo1,loki1,loki2,mv1,mv2,mv3,wi1")
    marvel = invalid
    for each f in s.found
        if f.coveredByChannelID = 101 then marvel = f
    end for
    if marvel = invalid then
        NxCheck(r, "marvel covered by CH 101", "none", "MARVEL")
    else
        NxCheck(r, "marvel covered by CH 101", marvel.name, "MARVEL")
        NxCheck(r, "marvel films stay with the studio rule", marvel.movies.Count().ToStr(), "0")
    end if
    NxCheck(r, "a stock fold has no channel of its own", s.channels.Count().ToStr(), "0")

    ' testItemLockedToAnotherChannelIsNotTaken
    items = NxFgFilms(NxFgStarWars())
    items.Push(NxFgEpisode("m1", "The Mandalorian"))
    items.Push(NxFgEpisode("m2", "The Mandalorian"))
    items.Push(NxFgEpisode("a1", "Andor"))
    items.Push(NxFgEpisode("a2", "Andor"))
    rules = NxFilterExclusiveRules([{ channelIDs: [130], genres: [], titleContains: [], editorialTitles: ["The Mandalorian"], manifestExclusive: false }])
    manifest = { items: { "tv:a2": { channels: [60], exclusive: 60 } } }
    s = NxFgStepWith(t, items, NxFranchiseChoices([], []), manifest, rules)
    NxCheck(r, "locked items stay where they are", NxFgPool(s, 100), "a1,sw1,sw2,sw3")

    ' testListIsAlphabeticalStockAndFoundTogetherWithChannelNumbers
    s = NxFgListState(t, NxFranchiseChoices([], []))
    names = []
    for each row in s.rows
        names.Push(row.name)
    end for
    NxCheck(r, "list: alphabetical, stock and found", names.Join(","), "HARRY POTTER,JASON BOURNE,JOHN WICK,JURASSIC PARK,LORD OF THE RINGS,MARVEL,MISSION IMPOSSIBLE,STAR WARS,THE HUNGER GAMES")
    NxCheck(r, "list: star wars number", NxToStr(NxFgRow(s, "STAR WARS").channelNumber), NxFgLiveNumber(t.config, 100))
    ' Every stock classic's row shows its channel's number, in the library or
    ' not: a classic cut for too few films has no built channel, and its row
    ' must not fall back to the channel's id (100 to 106 are CH 103 to 109).
    for each row in s.rows
        if row.stockChannelID <> invalid then NxCheck(r, "list: " + row.name + " row number is its channel's", NxToStr(row.channelNumber), NxFgLiveNumber(t.config, row.stockChannelID))
    end for
    NxCheck(r, "list: stock classics default on", NxFgBool(NxFgRow(s, "STAR WARS").enabled), "true")
    NxCheck(r, "list: star wars count", NxFgRow(s, "STAR WARS").countLabel, "3 movies")
    NxCheck(r, "list: found has no number", NxToStr(NxFgRow(s, "JOHN WICK").channelNumber), "")
    NxCheck(r, "list: found defaults off", NxFgBool(NxFgRow(s, "JOHN WICK").enabled), "false")
    NxCheck(r, "list: classic not in the library", NxFgRow(s, "HARRY POTTER").countLabel, "None in your library yet")

    ' testMarvelIsListedWithItsFilmsAndMCUShows
    row = NxFgRow(s, "MARVEL")
    NxCheck(r, "list: marvel id", row.id, "dict:MARVEL")
    NxCheck(r, "list: marvel stock channel", NxToStr(row.stockChannelID), "101")
    NxCheck(r, "list: marvel count", row.countLabel, "3 movies, 1 show")

    ' testSwitchingAStockClassicOffTakesItsChannelOutAndPersists
    NxCheck(r, "star wars shown by default", NxFgBool(NxFgChannel(s, 100).enabled), "true")
    choices = NxFranchiseChoices([], [])
    NxFranchiseRecordChoice(choices, "dict:STAR WARS", false)
    NxCheck(r, "stock off: saved", NxFranchiseChoiceLists(choices).disabled.Join(","), "dict:STAR WARS")
    s = NxFgListState(t, choices)
    NxCheck(r, "stock off: CH 100 leaves the guide", NxFgBool(NxFgChannel(s, 100).enabled), "false")
    NxCheck(r, "stock off: the other classics stay", NxFgBool(NxFgChannel(s, 101).enabled), "true")
    NxCheck(r, "stock off: row shows off", NxFgBool(NxFgRow(s, "STAR WARS").enabled), "false")
    NxFranchiseRecordChoice(choices, "dict:STAR WARS", true)
    s = NxFgListState(t, choices)
    NxCheck(r, "stock back on", NxFgBool(NxFgChannel(s, 100).enabled), "true")
    NxCheck(r, "stock back on: disabled list empties", NxFranchiseChoiceLists(choices).disabled.Join(","), "")

    ' Chad, 2026-12-09: a stock classic the library cannot fill for 12 hours stays in the list, switched
    ' off, "N movies · under 12 hours" and no number; it airs, at its stock number, only when the viewer
    ' switched it on. The old default is not a choice.
    shortItems = NxFgFilms(NxFgStarWars())
    for each it in shortItems
        it.duration = 90
    end for
    s = NxFgStep(t, shortItems, NxFranchiseChoices([], []))
    row = NxFgRow(s, "STAR WARS")
    NxCheck(r, "short stock: listed, off", NxFgBool(row.enabled), "false")
    NxCheck(r, "short stock: count and the 12 hours", row.countLabel, "3 movies · under 12 hours")
    NxCheck(r, "short stock: the row says it is short, with its channel's number", NxFgBool(row.short) + " " + NxToStr(row.channelNumber), "true " + NxFgLiveNumber(t.config, 100))
    NxCheck(r, "short stock: not in the guide", NxFgBool(NxFgChannel(s, 100).enabled), "false")
    NxCheck(r, "short stock: kept off the guide", NxFgShortIDs(s), "100")
    mixed = NxFgFilms(NxFgStarWars())
    for each it in mixed
        it.duration = 90
    end for
    mixed.Push(NxFgEpisode("mando1", "The Mandalorian"))
    NxCheck(r, "short stock: a mixed pool reads the count label then the 12 hours", NxFgRow(NxFgStep(t, mixed, NxFranchiseChoices([], [])), "STAR WARS").countLabel, "3 movies, 1 show · under 12 hours")
    NxCheck(r, "short stock: a classic cut for too few films reads as it always did", NxFgRow(s, "HARRY POTTER").countLabel + "|" + NxFgBool(NxFgRow(s, "HARRY POTTER").enabled) + "|" + NxFgBool(NxFgRow(s, "HARRY POTTER").short), "None in your library yet|true|false")
    choices = NxFranchiseChoices([], [])
    NxFranchiseRecordChoice(choices, "dict:STAR WARS", true)
    s = NxFgStep(t, shortItems, choices)
    NxCheck(r, "short stock switched on: airs", NxFgBool(NxFgChannel(s, 100).enabled), "true")
    NxCheck(r, "short stock switched on: its number is its channel's", NxFgLiveNumber(t.config, 100), NxToStr(NxFgChannel(s, 100).number))
    NxCheck(r, "short stock switched on: the row reads on", NxFgBool(NxFgRow(s, "STAR WARS").enabled), "true")
    NxCheck(r, "short stock switched on: no longer kept off the guide", "[" + NxFgShortIDs(s) + "]", "[]")
    NxFranchiseRecordChoice(choices, "dict:STAR WARS", false)
    s = NxFgStep(t, shortItems, choices)
    NxCheck(r, "short stock switched on, then off: off", NxFgBool(NxFgChannel(s, 100).enabled) + NxFgBool(NxFgRow(s, "STAR WARS").enabled), "falsefalse")
    ' Only the stored choice counts: the 12 hour library is on without one, as before.
    s = NxFgStep(t, NxFgFilms(NxFgStarWars()), NxFranchiseChoices([], []))
    NxCheck(r, "12 hours of it: not short", NxFgBool(NxFgRow(s, "STAR WARS").short) + "|" + NxFgRow(s, "STAR WARS").countLabel, "false|3 movies")
    NxCheck(r, "12 hours of it: on without a stored choice", NxFgBool(NxFgChannel(s, 100).enabled) + NxFgBool(NxFgRow(s, "STAR WARS").enabled), "truetrue")
    ' The one-time freeze writes the three old defaults as on and records that it wrote them.
    reg = NxFgFakeReg()
    NxMigrateFranchiseDefaultsIn(reg, true)
    frozenChoices = NxFranchiseChoicesIn(reg)
    NxCheck(r, "freeze: the three are written as on", NxFranchiseChoiceLists(frozenChoices).enabled.Join(","), "dict:FAST & FURIOUS,dict:JASON BOURNE,dict:STAR TREK")
    NxCheck(r, "freeze: and recorded as the freeze's", NxFranchiseChoiceLists(frozenChoices).frozen.Join(","), "dict:FAST & FURIOUS,dict:JASON BOURNE,dict:STAR TREK")
    reg = NxFgFakeReg()
    reg.data["franchisesOn"] = FormatJson(["dict:JASON BOURNE"])
    NxMigrateFranchiseDefaultsIn(reg, true)
    NxCheck(r, "freeze: a classic the viewer already had on is not the freeze's", NxFranchiseChoiceLists(NxFranchiseChoicesIn(reg)).frozen.Join(","), "dict:FAST & FURIOUS,dict:STAR TREK")
    reg = NxFgFakeReg()
    reg.data["franchisesOff"] = FormatJson(["dict:STAR TREK"])
    NxMigrateFranchiseDefaultsIn(reg, true)
    NxCheck(r, "freeze: one the viewer switched off stays off and unrecorded", NxFranchiseChoiceLists(NxFranchiseChoicesIn(reg)).enabled.Join(",") + "|" + NxFranchiseChoiceLists(NxFranchiseChoicesIn(reg)).frozen.Join(","), "dict:FAST & FURIOUS,dict:JASON BOURNE|dict:FAST & FURIOUS,dict:JASON BOURNE")
    reg = NxFgFakeReg()
    NxMigrateFranchiseDefaultsIn(reg, false)
    NxCheck(r, "freeze: a new install writes nothing", NxFranchiseChoiceLists(NxFranchiseChoicesIn(reg)).enabled.Join(",") + "|" + reg.Read("franchiseMigrated"), "|1")
    ' After the update, a long JASON BOURNE (stock, CH 106) stays on as before; a short one is off until the viewer toggles it.
    bourne = []
    for each title in ["The Bourne Identity", "The Bourne Supremacy", "The Bourne Ultimatum"]
        bourne.Push(NxFgMovie("b" + bourne.Count().ToStr(), title))
    end for
    s = NxFgStep(t, bourne, frozenChoices)
    NxCheck(r, "after the freeze, a long JASON BOURNE (12 hours) stays on", NxFgBool(NxFgChannel(s, 106).enabled) + NxFgBool(NxFgRow(s, "JASON BOURNE").enabled) + NxFgBool(NxFgRow(s, "JASON BOURNE").short), "truetruefalse")
    for each it in bourne
        it.duration = 90
    end for
    s = NxFgStep(t, bourne, frozenChoices)
    NxCheck(r, "after the freeze, a short JASON BOURNE is off", NxFgBool(NxFgChannel(s, 106).enabled) + NxFgBool(NxFgRow(s, "JASON BOURNE").enabled) + NxFgBool(NxFgRow(s, "JASON BOURNE").short), "falsefalsetrue")
    reg = NxFgFakeReg()
    NxMigrateFranchiseDefaultsIn(reg, true)
    toggled = NxFranchiseChoicesIn(reg)
    NxFranchiseRecordChoice(toggled, "dict:JASON BOURNE", true)
    NxCheck(r, "a viewer toggle takes it out of the freeze's record", NxFranchiseChoiceLists(toggled).frozen.Join(","), "dict:FAST & FURIOUS,dict:STAR TREK")
    s = NxFgStep(t, bourne, toggled)
    NxCheck(r, "...and the short JASON BOURNE then airs", NxFgBool(NxFgChannel(s, 106).enabled) + NxFgBool(NxFgRow(s, "JASON BOURNE").enabled), "truetrue")
    ' A long STAR TREK (a found franchise on this channels.json) stays on after the update, through the saved choices.
    trek = []
    for each title in ["Star Trek: The Motion Picture", "Star Trek II: The Wrath of Khan", "Star Trek III: The Search for Spock"]
        it = NxFgMovie("e" + trek.Count().ToStr(), title)
        it.enrichment = { franchiseID: 151, franchiseName: "Star Trek: The Original Series Collection" }
        trek.Push(it)
    end for
    reg = NxFgFakeReg()
    NxMigrateFranchiseDefaultsIn(reg, true)
    s = NxFgStep(t, trek, NxFranchiseChoicesIn(reg))
    NxCheck(r, "after the update, a long STAR TREK stays on", NxFgChannelNames(s), "STAR TREK")

    ' testAddAllAndRemoveAllCoverTheWholeList
    s = NxFgListState(t, NxFranchiseChoices([], []))
    choices = NxFranchiseChoices([], [])
    for each row in s.rows
        NxFranchiseRecordChoice(choices, row.id, false)
    end for
    s = NxFgListState(t, choices)
    NxCheck(r, "remove all: classics leave", NxFgBool(NxFgChannel(s, 100).enabled or NxFgChannel(s, 101).enabled), "false")
    NxCheck(r, "remove all: no found channels", s.channels.Count().ToStr(), "0")
    for each row in s.rows
        NxFranchiseRecordChoice(choices, row.id, true)
    end for
    s = NxFgListState(t, choices)
    NxCheck(r, "add all: classics back", NxFgBool(NxFgChannel(s, 100).enabled and NxFgChannel(s, 101).enabled), "true")
    NxCheck(r, "add all: found channels", NxFgChannelNames(s), "JOHN WICK,THE HUNGER GAMES")

    ' testMCUSpiderManFilmsCountOnSpiderManNotAlsoOnMarvel
    items = NxFgFilms(NxFgStarWars())
    mcu = { sm1: "Spider-Man: Homecoming", sm2: "Spider-Man: Far From Home", sm3: "Spider-Man: No Way Home" }
    for each id in ["sm1", "sm2", "sm3"]
        it = NxFgMovie(id, mcu[id])
        it.studio = "Marvel Studios"
        it.enrichment = { franchiseID: 531241, franchiseName: "Spider-Man (MCU) Collection" }
        items.Push(it)
    end for
    mv1 = NxFgMovie("mv1", "The Avengers")
    mv1.studio = "Marvel Studios"
    mv2 = NxFgMovie("mv2", "Iron Man")
    mv2.studio = "Marvel Studios"
    raimi = NxFgMovie("r1", "Spider-Man (2002)")
    raimi.enrichment = { franchiseID: 556, franchiseName: "Spider-Man Collection" }
    items.Append([mv1, mv2, raimi])
    s = NxFgStep(t, items, NxFranchiseChoices([], []))
    NxCheck(r, "CH 101 still airs all five", NxFgChannel(s, 101).pool.Count().ToStr(), "5")
    NxCheck(r, "spider-man row", NxFgRow(s, "SPIDER-MAN").countLabel, "4 movies")
    NxCheck(r, "MCU spider-man counted once", NxFgRow(s, "MARVEL").countLabel, "2 movies")

    ' testMergedFoundFranchiseIsOneRow
    items = []
    for each pair in [["p1", "American Pie", 2806], ["p2", "American Pie 2", 2806], ["q1", "American Pie Presents: Band Camp", 298820], ["q2", "American Pie Presents: The Naked Mile", 298820]]
        it = NxFgMovie(pair[0], pair[1])
        name = "American Pie Collection"
        if pair[2] = 298820 then name = "American Pie (Spin-off) Collection"
        it.enrichment = { franchiseID: pair[2], franchiseName: name }
        items.Push(it)
    end for
    s = NxFgStep(t, items, NxFranchiseChoices([], []))
    NxCheck(r, "merged: one row", NxFgFoundNames(s), "AMERICAN PIE")
    NxCheck(r, "merged: id", s.found[0].id, "tmdb:2806")
    NxCheck(r, "merged: count", NxFgRow(s, "AMERICAN PIE").countLabel, "4 movies")

    ' FranchiseNumberingTests: nothing is on by default since 1.0.36, an install from before keeps
    ' the three it had on, and the 311-399 block.
    items = []
    for each title in ["Star Trek: The Motion Picture", "Star Trek II: The Wrath of Khan", "Star Trek III: The Search for Spock", "The Fast and the Furious", "2 Fast 2 Furious", "Fast Five"]
        it = NxFgMovie("d" + items.Count().ToStr(), title)
        if items.Count() < 3 then
            it.enrichment = { franchiseID: 151, franchiseName: "Star Trek: The Original Series Collection" }
        else
            it.enrichment = { franchiseID: 9485, franchiseName: "The Fast and the Furious Collection" }
        end if
        items.Push(it)
    end for
    items.Append(NxFgFilms(NxFgWick()))
    s = NxFgStep(t, items, NxFranchiseChoices([], []))
    NxCheck(r, "a new install starts with every franchise off", NxFgChannelNames(s), "")
    NxCheck(r, "...and lists them off", NxFgBool(NxFgRow(s, "STAR TREK").enabled) + NxFgBool(NxFgRow(s, "FAST & FURIOUS").enabled) + NxFgBool(NxFgRow(s, "JOHN WICK").enabled), "falsefalsefalse")
    kept = NxFranchiseFreezeFormerDefaults({}, {})
    choices = NxFranchiseChoices([], [])
    choices.enabled = kept
    s = NxFgStep(t, items, choices)
    NxCheck(r, "an install from before keeps STAR TREK and FAST & FURIOUS on", NxFgChannelNames(s), "FAST & FURIOUS,STAR TREK")
    NxFranchiseRecordChoice(choices, "dict:STAR TREK", false)
    s = NxFgStep(t, items, choices)
    NxCheck(r, "star trek switched off stays off", NxFgChannelNames(s), "FAST & FURIOUS")
    s = NxFgStep(t, NxFgFilms(NxFgHanks()), NxFranchiseChoices([], []))
    NxCheck(r, "no channel when the library has none", s.channels.Count().ToStr(), "0")

    ' FranchiseEnrichmentCatchUpTests (Apple TV e08430f1): a franchise found only through its TMDB
    ' collection (JAMES BOND) needs the enrichment rows. The Roku library load reads no saved franchise
    ' answer: every build runs the franchise step over the enrichment it holds, and the load builds again
    ' when the remote step adds rows (LibraryTask). So the catch-up is the second build, and what this holds
    ' to is the sticky number: the franchise that appears takes the next free one, nothing already on moves.
    fast = []
    for each title in ["The Fast and the Furious", "2 Fast 2 Furious", "Fast Five"]
        it = NxFgMovie("cf" + fast.Count().ToStr(), title)
        it.enrichment = { franchiseID: 9485, franchiseName: "The Fast and the Furious Collection" }
        fast.Push(it)
    end for
    wickFilms = []
    for each title in ["John Wick", "John Wick: Chapter 2", "John Wick: Chapter 3 - Parabellum"]
        it = NxFgMovie("cw" + wickFilms.Count().ToStr(), title)
        it.enrichment = { franchiseID: 404609, franchiseName: "John Wick Collection" }
        wickFilms.Push(it)
    end for
    bondFilms = []
    for each title in ["Dr. No", "Goldfinger", "Thunderball"]
        bondFilms.Push(NxFgMovie("cb" + bondFilms.Count().ToStr(), title))
    end for
    launch = []
    launch.Append(fast)
    launch.Append(wickFilms)
    launch.Append(bondFilms)
    catchChoices = NxFranchiseChoices([], [])
    for each id in ["dict:FAST & FURIOUS", "dict:JOHN WICK", "dict:JAMES BOND"]
        NxFranchiseRecordChoice(catchChoices, id, true)
    end for
    ' Launch: the rows for JAMES BOND are not there yet.
    fr1 = NxFranchiseStep({ channels: [], items: launch, defs: t.defs, choices: catchChoices, bundleChannelIDs: [], manifest: invalid, exclusiveRules: [], numberMap: {} })
    mz1 = NxCollectionsMaterialize([], fr1, {}, t.defs)
    NxCheck(r, "catch-up launch: found", NxFgCatchLine(mz1), "FAST & FURIOUS 311,JOHN WICK 312")
    ' The rows arrive.
    for each it in bondFilms
        it.enrichment = { franchiseID: 645, franchiseName: "James Bond Collection" }
    end for
    fr2 = NxFranchiseStep({ channels: [], items: launch, defs: t.defs, choices: catchChoices, bundleChannelIDs: [], manifest: invalid, exclusiveRules: [], numberMap: mz1.numberMap })
    mz2 = NxCollectionsMaterialize([], fr2, mz1.numberMap, t.defs)
    NxCheck(r, "catch-up: JAMES BOND takes the next free number, nothing moves", NxFgCatchLine(mz2), "FAST & FURIOUS 311,JOHN WICK 312,JAMES BOND 313")
    NxCheck(r, "catch-up: the map holds it", NxToStr(mz2.numberMap["f:dict:JAMES BOND"]), "313")
    ' A third build over the same rows moves nothing.
    fr3 = NxFranchiseStep({ channels: [], items: launch, defs: t.defs, choices: catchChoices, bundleChannelIDs: [], manifest: invalid, exclusiveRules: [], numberMap: mz2.numberMap })
    mz3 = NxCollectionsMaterialize([], fr3, mz2.numberMap, t.defs)
    NxCheck(r, "catch-up: caught up, a third build changes nothing", NxFgCatchLine(mz3), "FAST & FURIOUS 311,JOHN WICK 312,JAMES BOND 313")

    ' Freeze only from a build that has its enrichment (Bugbot on #360). An install from before waits
    ' for its number freeze; a first build that ran before the TMDB collection rows arrived must not end
    ' the wait, or the rebuild after the rows holds the 12 hour gate against a short franchise found only
    ' through TMDB that the viewer has on, and it leaves their guide. FAST & FURIOUS is long, JOHN WICK is
    ' short and found from the titles, JAMES BOND is short and found only through its TMDB rows.
    fz = []
    for each pair in [["fz", "The Fast and the Furious", 9485, "The Fast and the Furious Collection", 240], ["fz", "2 Fast 2 Furious", 9485, "The Fast and the Furious Collection", 240], ["fz", "Fast Five", 9485, "The Fast and the Furious Collection", 240], ["wk", "John Wick", 404609, "John Wick Collection", 100], ["wk", "John Wick: Chapter 2", 404609, "John Wick Collection", 100], ["wk", "John Wick: Chapter 3 - Parabellum", 404609, "John Wick Collection", 100]]
        it = NxFgMovie(pair[0] + fz.Count().ToStr(), pair[1])
        it.duration = pair[4]
        it.enrichment = { franchiseID: pair[2], franchiseName: pair[3] }
        fz.Push(it)
    end for
    shortBond = []
    for each title in ["Dr. No", "Goldfinger", "Thunderball"]
        it = NxFgMovie("bd" + shortBond.Count().ToStr(), title)
        it.duration = 100
        shortBond.Push(it)
        fz.Push(it)
    end for
    fzLines = "FAST & FURIOUS 311,JOHN WICK 312"
    fzAll = "FAST & FURIOUS 311,JAMES BOND 312,JOHN WICK 313"
    st = { await: true, numberMap: {} }
    NxCheck(r, "freeze: the first build, before the TMDB rows, finds the two it can and keeps waiting", NxFgFreezeLoad(t, fz, catchChoices, st, false), fzLines + "|wait")
    NxCheck(r, "freeze: nothing is frozen yet", NxToStr(st.await) + "," + st.numberMap.Count().ToStr(), "true,0")
    for each it in shortBond
        it.enrichment = { franchiseID: 645, franchiseName: "James Bond Collection" }
    end for
    NxCheck(r, "freeze: the rebuild with the rows keeps the short TMDB franchise and freezes", NxFgFreezeLoad(t, fz, catchChoices, st, true), fzAll + "|freeze")
    NxCheck(r, "freeze: frozen with JAMES BOND in the map", NxToStr(st.await) + "," + NxToStr(st.numberMap["f:dict:JAMES BOND"]), "false,312")
    NxCheck(r, "freeze: the next build keeps all three under the 12 hour rule", NxFgFreezeLoad(t, fz, catchChoices, st, true), fzAll + "|none")
    ' Nothing to fetch (the caches had every row, or there is no relay to ask): the one build freezes.
    st = { await: true, numberMap: {} }
    NxCheck(r, "freeze: one build with its rows freezes at once", NxFgFreezeLoad(t, fz, catchChoices, st, true), fzAll + "|freeze")
    ' The rows never arrive (relay down, offline): every load keeps the channels it can find and waits.
    for each it in shortBond
        it.enrichment = invalid
    end for
    st = { await: true, numberMap: {} }
    NxCheck(r, "freeze: no rows, first load keeps its channels", NxFgFreezeLoad(t, fz, catchChoices, st, false), fzLines + "|wait")
    NxCheck(r, "freeze: no rows, a later load keeps them and still waits", NxFgFreezeLoad(t, fz, catchChoices, st, false), fzLines + "|wait")
    for each it in shortBond
        it.enrichment = { franchiseID: 645, franchiseName: "James Bond Collection" }
    end for
    NxCheck(r, "freeze: the rows arrive on a later load, the freeze happens then", NxFgFreezeLoad(t, fz, catchChoices, st, true), fzAll + "|freeze")
    NxCheck(r, "freeze: an install with nothing to wait for saves a changed number only", NxFranchiseNumbersAction(false, true, 10, false, true) + "," + NxFranchiseNumbersAction(false, true, 10, false, false), "save,none")
    NxCheck(r, "freeze: no franchises package or no items does not freeze", NxFranchiseNumbersAction(true, false, 10, true, true) + "," + NxFranchiseNumbersAction(true, true, 0, true, true), "none,none")

    ' Bot review on #363 (Apple TV 1.0.36 c0f7af36): the first build after the update keeps every franchise on
    ' the gate it was built under, and the freeze remembers the numbers of what it built. Up to 1.0.35 a franchise
    ' with no stock channel needed 3 films, so one Star Trek film and four Picard episodes (5 hours) never had a
    ' channel; the shows rule is new. The former-defaults freeze writes STAR TREK down as on, so that build must
    ' not give it a channel or its number would keep it for good.
    trekChoices = NxFranchiseChoices([], [])
    NxFranchiseRecordChoice(trekChoices, "dict:STAR TREK", true)
    trekSmall = []
    trekFilm = NxFgMovie("st1", "Star Trek: The Motion Picture")
    trekFilm.duration = 130
    trekFilm.enrichment = { franchiseID: 151, franchiseName: "Star Trek: The Original Series Collection" }
    trekSmall.Push(trekFilm)
    for i = 1 to 4
        trekSmall.Push(NxFgEpisode("pic" + i.ToStr(), "Star Trek: Picard"))
    end for
    st = { await: true, numberMap: {} }
    NxCheck(r, "small found: the first build after the update gives a 1 film, 1 show STAR TREK no channel", NxFgFreezeLoad(t, trekSmall, trekChoices, st, true), "|freeze")
    NxCheck(r, "small found: and no number to keep it for good", NxFgBool(st.numberMap.DoesExist("f:dict:STAR TREK")) + "," + st.numberMap.Count().ToStr(), "false,0")
    NxCheck(r, "small found: from then on the 12 hour rule keeps it off", NxFgFreezeLoad(t, trekSmall, trekChoices, st, true), "|none")
    ' The control: three Star Trek films had a channel on 1.0.35, so the first build keeps it, however short.
    trekHad = []
    for i = 1 to 3
        it = NxFgMovie("sth" + i.ToStr(), "Star Trek Film " + i.ToStr())
        it.duration = 110
        it.enrichment = { franchiseID: 151, franchiseName: "Star Trek: The Original Series Collection" }
        trekHad.Push(it)
    end for
    st = { await: true, numberMap: {} }
    NxCheck(r, "small found: three films had a channel, the first build keeps it", NxFgFreezeLoad(t, trekHad, trekChoices, st, true), "STAR TREK 311|freeze")
    NxCheck(r, "small found: and the next build still does", NxFgFreezeLoad(t, trekHad, trekChoices, st, true), "STAR TREK 311|none")
    ' A franchise the viewer already holds a number for is kept on the old gate in the first build too.
    st = { await: true, numberMap: { "f:dict:STAR TREK": 311 } }
    NxCheck(r, "small found: one the viewer already has a number for is kept", NxFgFreezeLoad(t, trekSmall, trekChoices, st, true), "STAR TREK 311|freeze")

    many = []
    for i = 0 to 249
        many.Push({ id: "tmdb:" + i.ToStr(), name: "F" + i.ToStr(), movies: [], tvItems: [], coveredByChannelID: invalid, fromDictionary: false, enabled: true })
    end for
    blk = NxFranchiseBlock(many)
    NxCheck(r, "the franchise step makes a channel for each one on", blk.channels.Count().ToStr(), "250")
    mz = NxCollectionsMaterialize([], { channels: blk.channels, kept: blk.kept })
    NxCheck(r, "range capped at 89 channels", mz.found.Count().ToStr(), "89")
    NxCheck(r, "range starts at 311", mz.found[0].number.ToStr(), "311")
    NxCheck(r, "range ends at 399", mz.found.Peek().number.ToStr(), "399")
    NxCheck(r, "the rest are counted past the block", mz.overCapFound.ToStr(), "161")
    NxCheck(r, "range colors cycle", mz.found[10].colorHex, mz.found[0].colorHex)

    NxCheck(r, "natural sort: digits as numbers", NxFgBool(NxFranchiseNaturalCompare("SAW 2", "SAW 10") < 0), "true")
    NxCheck(r, "natural sort: case-insensitive", NxFranchiseNaturalCompare("alien", "ALIEN").ToStr(), "0")

    print "franchise guide cases (upstream Swift tests): "; r.pass; " passed,"; r.fail; " failed"
    return r.fail
end function

' ── Fixtures, as FranchiseSettingsTests.swift has them ──────────────────────

function NxFgWick() as Object
    return { w1: "John Wick", w2: "John Wick: Chapter 2", w3: "John Wick: Chapter 3 - Parabellum" }
end function

function NxFgHunger() as Object
    return { h1: "The Hunger Games", h2: "The Hunger Games: Catching Fire", h3: "The Hunger Games: Mockingjay - Part 1" }
end function

function NxFgSpyKids() as Object
    return { s1: "Spy Kids", s2: "Spy Kids 2", s3: "Spy Kids 3" }
end function

function NxFgStarWars() as Object
    return { sw1: "Star Wars: Episode IV - A New Hope", sw2: "Star Wars: Episode V - The Empire Strikes Back", sw3: "Star Wars: Episode VI - Return of the Jedi" }
end function

function NxFgHanks() as Object
    return { t1: "Big", t2: "Cast Away", t3: "Forrest Gump" }
end function

function NxFgMarvel() as Object
    out = []
    for each pair in [["mv1", "The Avengers"], ["mv2", "Iron Man"], ["mv3", "Thor"]]
        it = NxFgMovie(pair[0], pair[1])
        it.studio = "Marvel Studios"
        out.Push(it)
    end for
    return out
end function

' fixtureLookup: real collection ids where the dictionary has them, an
' invented one for Spy Kids, none for the actor set.
function NxFgCollection(id as String) as Dynamic
    p = Left(id, 1)
    if Left(id, 2) = "sw" then return { franchiseID: 10, franchiseName: "Star Wars Collection" }
    if p = "w" then return { franchiseID: 404609, franchiseName: "John Wick Collection" }
    if p = "h" then return { franchiseID: 131635, franchiseName: "The Hunger Games Collection" }
    if p = "s" then return { franchiseID: 99999, franchiseName: "Spy Kids Collection" }
    return invalid
end function

' Films in id order, as films() sorts its keys.
function NxFgFilms(table as Object) as Object
    keys = []
    for each k in table
        keys.Push(k)
    end for
    keys.Sort()
    out = []
    for each k in keys
        it = NxFgMovie(k, table[k])
        it.enrichment = NxFgCollection(k)
        out.Push(it)
    end for
    return out
end function

function NxFgMovie(id as String, title as String) as Object
    return { ratingKey: id, serverIndex: 0, title: title, year: 2000, duration: 240, type: "movie", librarySource: "movie", genres: [], tmdbID: id }
end function

function NxFgEpisode(id as String, show as String) as Object
    return { ratingKey: id, serverIndex: 0, title: show, episodeTitle: "Pilot", year: 2020, duration: 45, type: "episode", librarySource: "tv", genres: [], tmdbID: id }
end function

' ── The library load, cut down ──────────────────────────────────────────────

function NxFgStep(t as Object, items as Object, choices as Object) as Object
    return NxFgStepWith(t, items, choices, invalid, [])
end function

' Builds the FRANCHISES package's stock channels from channels.json through
' the filter, with LibraryTask's minItems cut, then runs the franchise step.
function NxFgStepWith(t as Object, items as Object, choices as Object, manifest as Dynamic, exclusiveRules as Object) as Object
    bundleIDs = []
    for each b in t.config.bundles
        if b.id = NxFranchisesBundleID() then bundleIDs = b.channelIDs
    end for
    clock = NxFilterClock(1760000000)
    channels = []
    for each def in t.config.channels
        if NxHasValue(bundleIDs, def.id) then
            pool = []
            for each row in NxFilterPool(items, NxFilterChannel(def), manifest, exclusiveRules, clock)
                pool.Push(row.item)
            end for
            channels.Push({ id: def.id, number: def.number, name: def.name, built: true, enabled: pool.Count() >= def.minItems, pool: pool })
        end if
    end for
    s = NxFranchiseStep({ channels: channels, items: items, defs: t.defs, choices: choices, bundleChannelIDs: bundleIDs, manifest: manifest, exclusiveRules: exclusiveRules })
    s.stock = channels
    return s
end function

' listState: Star Wars and Marvel films, Loki, John Wick and The Hunger Games.
function NxFgListState(t as Object, choices as Object) as Object
    items = NxFgFilms(NxFgStarWars())
    items.Append(NxFgMarvel())
    items.Append(NxFgFilms(NxFgWick()))
    items.Append(NxFgFilms(NxFgHunger()))
    items.Push(NxFgEpisode("loki1", "Loki"))
    items.Push(NxFgEpisode("loki2", "Loki"))
    return NxFgStep(t, items, choices)
end function

function NxFgFoundNames(s as Object) as String
    out = []
    for each f in s.found
        if f.coveredByChannelID = invalid then out.Push(f.name)
    end for
    return out.Join(",")
end function

function NxFgChannelNames(s as Object) as String
    out = []
    for each ch in s.channels
        out.Push(ch.name)
    end for
    return out.Join(",")
end function

function NxFgRow(s as Object, name as String) as Object
    for each row in s.rows
        if row.name = name then return row
    end for
    return { id: "", countLabel: "(no row)", enabled: invalid, channelNumber: invalid, stockChannelID: invalid }
end function

' The number channels.json gives the channel with this id, as text. The Swift
' cases make their own channels (Channel(id: 100, number: 100)); these build
' the stock channels from the real channels.json, whose numbers are not its ids
' (the three 80s channels took CH 20 to 22 on 2026-10-29 and every later
' channel moved up by 3), so what a row should say is read from it too.
function NxFgLiveNumber(config as Object, id as Integer) as String
    for each c in config.channels
        if c.id = id then return NxToStr(c.number)
    end for
    return "no channel " + id.ToStr()
end function

function NxFgChannel(s as Object, id as Integer) as Object
    for each ch in s.stock
        if ch.id = id then return ch
    end for
    return { enabled: false, pool: [] }
end function

function NxFgPool(s as Object, id as Integer) as String
    keys = []
    for each it in NxFgChannel(s, id).pool
        keys.Push(NxToStr(it.ratingKey))
    end for
    keys.Sort()
    return keys.Join(",")
end function

function NxFgBool(b as Dynamic) as String
    if b = true then return "true"
    return "false"
end function

' "NAME number" for each found channel, in number order.
function NxFgCatchLine(mz as Object) as String
    out = []
    for each ch in mz.found
        out.Push(ch.name + " " + ch.number.ToStr())
    end for
    return out.Join(",")
end function

' The stock channel ids under 12 hours the step reported, as the check wants them.
function NxFgShortIDs(s as Object) as String
    out = []
    for each id in s.shortStock
        out.Push(id.ToStr())
    end for
    return out.Join(",")
end function

' A registry section stand-in: Read, Write, Delete and Flush over an AA.
function NxFgFakeReg() as Object
    return {
        data: {}
        Read: function(key as String) as String
            if m.data.DoesExist(key) then return m.data[key]
            return ""
        end function
        Write: function(key as String, value as String) as Boolean
            m.data[key] = value
            return true
        end function
        Delete: function(key as String) as Boolean
            m.data.Delete(key)
            return true
        end function
        Flush: function() as Boolean
            return true
        end function
    }
end function

' One build of the library load, cut down to the number step: the franchise step over the items, the
' numbers it holds, and what LibraryTask does with them (NxFranchiseNumbersAction). `st` is the install's
' saved state: { await, numberMap }. Returns "<found channels>|<action>".
function NxFgFreezeLoad(t as Object, items as Object, choices as Object, st as Object, enriched as Boolean) as String
    fr = NxFranchiseStep({ channels: [], items: items, defs: t.defs, choices: choices, bundleChannelIDs: [], manifest: invalid, exclusiveRules: [], numberMap: st.numberMap, keepAll: st.await })
    mz = NxCollectionsMaterialize([], fr, st.numberMap, t.defs)
    changed = FormatJson(NxFranchiseEncodeNumberMap(mz.numberMap)) <> FormatJson(NxFranchiseEncodeNumberMap(st.numberMap))
    action = NxFranchiseNumbersAction(st.await, true, items.Count(), enriched, changed)
    if action = "freeze" then
        st.numberMap = mz.numberMap
        st.await = false
    else if action = "save" then
        st.numberMap = mz.numberMap
    end if
    return NxFgCatchLine(mz) + "|" + action
end function
