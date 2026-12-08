' Runs source/mediabrowser/SignInFlow.brs and NxMbDiscoveryReply: the
' decisions behind the connect screens, held to upstream's
' NostalgexTests/SignInFlowTests.swift case by case (what discovery leads to,
' which way in a server gets first, what the address check reads before
' anyone types), plus the port's own: the reply parser, the curl-code
' messages, Quick Connect polling and where focus starts. Fields are compared
' one by one: FormatJson of an AA literal lowercases its keys on a TV.
' Returns the failure count.

function NxRunSignInFlowTests() as Integer
    r = { pass: 0, fail: 0 }

    ' ── Discovery outcome ──
    a = NxSignInTestServer("a", "http://192.168.1.10:8096")
    b = NxSignInTestServer("b", "http://192.168.1.11:8096")
    out = NxSignInOutcome([a])
    NxCheck(r, "one server answering goes straight to it", out.kind + " " + NxSignInTestIds(out.servers), "single a")
    wifi = NxSignInTestServer("a", "http://192.0.2.45:8096")
    ethernet = NxSignInTestServer("a", "http://192.0.2.49:8096")
    out = NxSignInOutcome([wifi, ethernet])
    NxCheck(r, "the same server twice is still one", out.kind + " " + out.servers[0].address, "single http://192.0.2.45:8096")
    out = NxSignInOutcome([a, b])
    NxCheck(r, "two servers are listed", out.kind + " " + NxSignInTestIds(out.servers), "several a,b")
    NxCheck(r, "nothing answering offers the typed address", NxSignInOutcome([]).kind, "none")
    NxCheck(r, "stand-in only when asked", NxToStr(NxSignInDiscoveryFixture("") = invalid), "true")
    NxCheck(r, "stand-in none", NxSignInDiscoveryFixture("none").Count().ToStr(), "0")
    several = NxSignInDiscoveryFixture("several")
    NxCheck(r, "stand-in several is a pick", several.Count().ToStr() + " " + NxSignInOutcome(several).kind, "2 several")

    ' ── The reply to the broadcast (LANServerDiscovery.parseReply) ──
    reply = NxMbDiscoveryReply("{""Address"":"" http://192.0.2.79:8096 "",""Id"":""a7c1"",""Name"":""Den Server""}")
    NxCheck(r, "reply read", reply.name + " " + reply.address + " " + reply.id, "Den Server http://192.0.2.79:8096 a7c1")
    reply = NxMbDiscoveryReply("{""Address"":""http://10.0.0.2:8096"",""Id"":""x"",""Name"":""""}")
    NxCheck(r, "reply with no name is named by its address", reply.name, "http://10.0.0.2:8096")
    NxCheck(r, "reply with no Id is not a server", NxToStr(NxMbDiscoveryReply("{""Address"":""http://10.0.0.2:8096""}") = invalid), "true")
    NxCheck(r, "reply that isn't JSON", NxToStr(NxMbDiscoveryReply("who is JellyfinServer?") = invalid), "true")

    ' ── Which way in ──
    NxCheck(r, "Quick Connect when Jellyfin says it is on", NxSignInPreferredMethod("jellyfin", true), "quickConnect")
    NxCheck(r, "password when Jellyfin says off", NxSignInPreferredMethod("jellyfin", false), "password")
    NxCheck(r, "password when Jellyfin can't say", NxSignInPreferredMethod("jellyfin", invalid), "password")
    for each answer in [true, false, invalid]
        label = "Emby with " + FormatJson(answer)
        NxCheck(r, label + ": password", NxSignInPreferredMethod("emby", answer), "password")
        NxCheck(r, label + ": no Quick Connect", NxToStr(NxSignInOffersQuickConnect("emby", answer)), "false")
    end for
    NxCheck(r, "Quick Connect offered when on", NxToStr(NxSignInOffersQuickConnect("jellyfin", true)), "true")
    NxCheck(r, "Quick Connect offered when it can't say", NxToStr(NxSignInOffersQuickConnect("jellyfin", invalid)), "true")
    NxCheck(r, "Quick Connect hidden only when off", NxToStr(NxSignInOffersQuickConnect("jellyfin", false)), "false")

    ' ── Parsing ──
    NxCheck(r, "enabled true", FormatJson(NxSignInQuickConnectEnabled(200, "true")), "true")
    NxCheck(r, "enabled false", FormatJson(NxSignInQuickConnectEnabled(200, " false" + Chr(10))), "false")
    NxCheck(r, "enabled 404 (Emby 4.10)", FormatJson(NxSignInQuickConnectEnabled(404, "The file '/QuickConnect/Enabled' could not be found.")), "null")
    NxCheck(r, "enabled web page", FormatJson(NxSignInQuickConnectEnabled(200, "<html></html>")), "null")
    ' Shaped as Jellyfin 12.2.0 and Emby 4.10.1.0 answer, with made-up names and Ids.
    jf = NxSignInPublicInfo(ParseJson("{""LocalAddress"":""http://127.0.0.1:8096"",""ServerName"":""Living Room"",""Version"":""12.2.0"",""ProductName"":""Jellyfin Server"",""OperatingSystem"":"""",""Id"":""0f1e2d3c"",""StartupWizardCompleted"":true}"))
    NxCheck(r, "public info Jellyfin", jf.id + " " + jf.name + " " + jf.kind, "0f1e2d3c Living Room jellyfin")
    em = NxSignInPublicInfo(ParseJson("{""LocalAddresses"":[],""RemoteAddresses"":[],""ServerName"":""Den Server"",""Version"":""4.10.1.0"",""Id"":""9a8b7c6d""}"))
    NxCheck(r, "public info Emby", em.id + " " + em.name + " " + em.kind, "9a8b7c6d Den Server emby")
    NxCheck(r, "no Id is not a server", NxToStr(NxSignInPublicInfo(ParseJson("{""ServerName"":""router""}")) = invalid), "true")
    NxCheck(r, "a web page is not a server", NxToStr(NxSignInPublicInfo(NxParseJsonBody("<!doctype html>")) = invalid), "true")
    users = NxSignInPublicUsers(ParseJson("[{""Name"":""avsync"",""Id"":""u1"",""HasPassword"":true},{""Name"":""kids"",""Id"":""u2"",""HasPassword"":false},{""Name"":"""",""Id"":""u3""},{""Name"":""no id""}]"))
    NxCheck(r, "public users", NxSignInTestUsers(users), "u1 avsync true|u2 kids false")
    NxCheck(r, "public users none", NxSignInPublicUsers(ParseJson("[]")).Count().ToStr(), "0")
    NxCheck(r, "public users not JSON", NxSignInPublicUsers(NxParseJsonBody("nope")).Count().ToStr(), "0")
    users = NxSignInPublicUsers(ParseJson("[{""Name"":""old"",""Id"":""u9""}]"))
    NxCheck(r, "no HasPassword means a password", NxSignInTestUsers(users), "u9 old true")

    ' ── The address check ──
    jellyfinInfo = "{""ServerName"":""Living Room"",""ProductName"":""Jellyfin Server"",""Id"":""jf1""}"
    embyInfo = "{""ServerName"":""Den"",""Id"":""em1""}"

    fake = NxSignInFake({
        "http://192.168.1.10:8096/System/Info/Public": { code: 200, text: jellyfinInfo },
        "http://192.168.1.10:8096/QuickConnect/Enabled": { code: 200, text: "true" },
        "http://192.168.1.10:8096/Users/Public": { code: 200, text: "[]" }
    }, [])
    got = NxSignInCheck("192.168.1.10", fake)
    s = got.server
    NxCheck(r, "bare address finds Jellyfin on 8096", s.kind + " " + s.url + " " + s.name + " " + FormatJson(s.quickConnect) + " " + s.users.Count().ToStr(), "jellyfin http://192.168.1.10:8096 Living Room true 0")
    NxCheck(r, "and opens on Quick Connect", NxSignInPreferredMethod(s.kind, s.quickConnect), "quickConnect")

    fake = NxSignInFake({
        "http://jf.local:8096/System/Info/Public": { code: 200, text: jellyfinInfo },
        "http://jf.local:8096/QuickConnect/Enabled": { code: 200, text: "false" }
    }, [])
    s = NxSignInCheck("http://jf.local:8096", fake).server
    NxCheck(r, "Quick Connect off opens on password", NxSignInPreferredMethod(s.kind, s.quickConnect) + " " + NxToStr(NxSignInOffersQuickConnect(s.kind, s.quickConnect)), "password false")

    fake = NxSignInFake({
        "http://192.168.1.20:8096/System/Info/Public": { code: 200, text: embyInfo },
        "http://192.168.1.20:8096/Users/Public": { code: 200, text: "[{""Name"":""dad"",""Id"":""d"",""HasPassword"":false}]" }
    }, [])
    s = NxSignInCheck("http://192.168.1.20:8096", fake).server
    NxCheck(r, "Emby shows its users", s.kind + " " + FormatJson(s.quickConnect) + " " + NxSignInTestUsers(s.users), "emby null d dad false")
    askedQC = false
    for each u in fake.asked
        if Instr(1, u, "QuickConnect") > 0 then askedQC = true
    end for
    NxCheck(r, "Emby is never asked about Quick Connect", NxToStr(askedQC), "false")

    fake = NxSignInFake({ "http://10.0.0.5/System/Info/Public": { code: 200, text: embyInfo } }, ["http://10.0.0.5:8096"])
    NxCheck(r, "nothing on 8096 tries the address as typed", NxSignInCheck("10.0.0.5", fake).server.url, "http://10.0.0.5")

    fake = NxSignInFake({
        "http://192.168.1.1:8096/System/Info/Public": { code: 200, text: "<html>router</html>" },
        "http://192.168.1.1/System/Info/Public": { code: 200, text: "<html>router</html>" }
    }, [])
    NxCheck(r, "a web page is not a server", NxSignInCheck("192.168.1.1", fake).reason, "notAServer")

    fake = NxSignInFake({}, ["http://192.168.1.99"])
    got = NxSignInCheck("192.168.1.99", fake)
    NxCheck(r, "a refused connection is the network's answer", got.reason + " " + got.code.ToStr(), "unreachable -7")
    NxCheck(r, "and says nothing answered", NxToStr(Instr(1, NxSignInCheckMessage(got.reason, got.code, "emby"), "Nothing answered") = 1), "true")

    fake = NxSignInFake({
        "http://192.168.1.10:8096/System/Info/Public": { code: 200, text: jellyfinInfo },
        "http://192.168.1.10:8096/QuickConnect/Enabled": { code: 200, text: "true" }
    }, [])
    s = NxSignInCheck("192.168.1.10:8096", fake).server
    NxCheck(r, "the server says which kind it is", s.kind + " " + NxSignInPreferredMethod(s.kind, s.quickConnect), "jellyfin quickConnect")

    ' The port's own: NxServerTransfer refusing plain HTTP to a public
    ' address answers code 0; a timeout is the network's answer at once.
    fake = NxSignInFake({}, [])
    fake.zero = true
    NxCheck(r, "plain HTTP off the home network is refused", NxSignInCheck("http://203.0.113.5:8096", fake).reason, "refused")
    fake = NxSignInFake({}, [])
    fake.timeout = "http://10.0.0.7:8096"
    got = NxSignInCheck("10.0.0.7", fake)
    NxCheck(r, "a timeout stops the check", got.reason + " " + got.code.ToStr() + " " + fake.asked.Count().ToStr(), "unreachable -28 1")
    NxCheck(r, "not an address", NxSignInCheck("   ", NxSignInFake({}, [])).reason, "notAServer")

    ' The whole check stops at 12 s, each request at 8 s (the spec).
    fake = NxSignInFake({
        "http://192.0.2.5/System/Info/Public": { code: 200, text: embyInfo },
        "http://192.0.2.5/Users/Public": { code: 200, text: "[{""Name"":""dad"",""Id"":""d"",""HasPassword"":false}]" }
    }, ["http://192.0.2.5:8096"])
    fake.delays = { "http://192.0.2.5:8096": 7000, "http://192.0.2.5/System": 4000, "http://192.0.2.5/Users": 2000 }
    got = NxSignInCheck("192.0.2.5", fake)
    NxCheck(r, "12 s: found at 11 s, no time left for the users", got.server.url + " " + got.server.users.Count().ToStr() + " " + fake.clock.ToStr(), "http://192.0.2.5 0 12000")
    fake = NxSignInFake({ "http://192.0.2.6/System/Info/Public": { code: 200, text: embyInfo } }, ["http://192.0.2.6:8096"])
    fake.delays = { "http://192.0.2.6:8096": 8000, "http://192.0.2.6/System": 5000 }
    got = NxSignInCheck("192.0.2.6", fake)
    NxCheck(r, "12 s: the second address runs out of time", got.reason + " " + got.code.ToStr() + " " + fake.clock.ToStr(), "unreachable -28 12000")
    fake = NxSignInFake({}, [])
    fake.delays = { "http://192.0.2.7:8096": 20000 }
    got = NxSignInCheck("http://192.0.2.7:8096", fake)
    NxCheck(r, "8 s: one request", got.reason + " " + got.code.ToStr() + " " + fake.clock.ToStr(), "unreachable -28 8000")
    ' A clock that moves on each reading: the check found the server at
    ' 11,999 ms, and reading the time left twice would hand Quick Connect's
    ' request 0 ms (Wait(0) waits forever on a Roku). Every request gets 1 ms
    ' or more.
    fake = NxSignInFake({
        "http://192.0.2.8/System/Info/Public": { code: 200, text: jellyfinInfo },
        "http://192.0.2.8/QuickConnect/Enabled": { code: 200, text: "true" }
    }, ["http://192.0.2.8:8096"])
    ' Readings at 0 and 8,000 ms (each moves the clock 1 ms), answers after
    ' 7,999 and 3,998: Quick Connect's time left is read at 11,999.
    fake.delays = { "http://192.0.2.8:8096": 7999, "http://192.0.2.8/System": 3998 }
    fake.tick = 1
    got = NxSignInCheck("192.0.2.8", fake)
    shortest = 99999
    for each t in fake.timeouts
        if t < shortest then shortest = t
    end for
    NxCheck(r, "no request gets 0 ms", NxToStr(shortest >= 1) + " " + got.server.kind + " " + FormatJson(got.server.quickConnect), "true jellyfin true")
    NxCheck(r, "Wait never gets 0", NxSignInWaitMs(0).ToStr() + " " + NxSignInWaitMs(-40).ToStr() + " " + NxSignInWaitMs(8000).ToStr(), "1 1 8000")

    ' ── Finishing a sign-in, and the tour's dry run ──
    saver = { calls: 0, save: NxSignInTestSave }
    NxCheck(r, "finish: saved for real", NxSignInFinish(false, { token: "t", userId: "u" }, saver) + " " + saver.calls.ToStr(), "signedIn 1")
    saver = { calls: 0, save: NxSignInTestSave }
    NxCheck(r, "finish: a dry run saves nothing", NxSignInFinish(true, { token: "t", userId: "u" }, saver) + " " + saver.calls.ToStr(), "signedIn 0")
    NxCheck(r, "finish: the dry run's stand-in", NxSignInFinish(true, NxSignInDryRunAuth(), saver) + " " + saver.calls.ToStr(), "signedIn 0")
    NxCheck(r, "finish: refused", NxSignInFinish(false, "", saver) + " " + saver.calls.ToStr(), "refused 0")
    NxCheck(r, "finish: not reached", NxSignInFinish(false, invalid, saver) + " " + saver.calls.ToStr(), "unreached 0")
    g = GetGlobalAA()
    g.nxDryRunClientId = "dry-run-test"
    NxCheck(r, "a dry run's install id is its own", NxPlexClientId(), "dry-run-test")
    ' On a TV, the dry run leaves the registry as it was, compared by a hash
    ' of every section, key and value (none is printed). A saver that would
    ' write if it were called stands in for the real one.
    if NxTestRuntime() = "device" then
        before = NxSignInRegistryDigest()
        tripwire = { calls: 0, save: NxSignInTripwireSave }
        NxSignInFinish(true, NxSignInDryRunAuth(), tripwire)
        NxPlexClientId()
        after = NxSignInRegistryDigest()
        if tripwire.calls > 0 then CreateObject("roRegistry").Delete("nxSignInTripwire")
        NxCheck(r, "a dry run never writes the registry", NxToStr(after = before) + " " + tripwire.calls.ToStr(), "true 0")
    else
        print "  skip the registry check: this interpreter has no registry"
    end if
    g.Delete("nxDryRunClientId")

    ' ── What the viewer reads ──
    NxCheck(r, "msg not a server", NxSignInCheckMessage("notAServer", 0, "jellyfin"), NxSignInCopy().notAServer)
    NxCheck(r, "msg host", NxSignInCheckMessage("unreachable", -6, "jellyfin"), "Could not find that host. Check the address.")
    localHint = "Could not find that host. A Roku can't look up .local names, so type the server's IP address."
    NxCheck(r, "msg host .local", NxSignInCheckMessage("unreachable", -6, "jellyfin", "nas.local"), localHint)
    NxCheck(r, "msg host .local with scheme and port", NxSignInCheckMessage("unreachable", -6, "emby", "http://NAS.Local.:8096/web"), localHint)
    NxCheck(r, "msg host one word", NxSignInCheckMessage("unreachable", -6, "jellyfin", "nas"), "Could not find that host. Check the address.")
    NxCheck(r, "msg host .localhost is not .local", NxSignInCheckMessage("unreachable", -6, "jellyfin", "nas.localhost"), "Could not find that host. Check the address.")
    NxCheck(r, "msg .local, other error", NxSignInCheckMessage("unreachable", -7, "jellyfin", "nas.local"), "Nothing answered at that address and port. Check the port (Jellyfin and Emby default to 8096).")
    NxCheck(r, "msg timeout", NxSignInCheckMessage("unreachable", -28, "emby"), "The Emby server took too long to answer. Check the address, or that the Roku can reach it.")
    NxCheck(r, "msg certificate", NxSignInCheckMessage("unreachable", -60, "jellyfin"), "The server's HTTPS certificate is not trusted by the Roku (error -60).")
    NxCheck(r, "msg other", NxSignInCheckMessage("unreachable", -3, "jellyfin"), "Could not reach the Jellyfin server (error -3). Check the address.")
    NxCheck(r, "msg no code (a sign-in answered, not 401)", NxSignInCheckMessage("unreachable", 0, "emby"), "Could not reach the Emby server. Check the address.")

    ' ── plex.tv, on the first screen (SIGNIN-FLOW.md, Errors) ──
    NxCheck(r, "plex 429", NxSignInPlexMessage(429), "plex.tv is rate-limiting sign-in requests from this device. Wait a minute, then press CONNECT TO PLEX again.")
    NxCheck(r, "plex offline", NxSignInPlexMessage(-6), "No internet connection. Check the Roku's Wi-Fi or Ethernet, then press CONNECT TO PLEX again.")
    NxCheck(r, "plex timeout", NxSignInPlexMessage(-28), "plex.tv took too long to respond. Check your connection, then press CONNECT TO PLEX again.")
    NxCheck(r, "plex other network error", NxSignInPlexMessage(-35), "Could not reach plex.tv (error -35). Check your connection, then press CONNECT TO PLEX again.")
    NxCheck(r, "plex HTTP error", NxSignInPlexMessage(503), "plex.tv returned an error (HTTP 503). Try again in a moment.")
    NxCheck(r, "plex no detail", NxSignInPlexMessage(0), "Could not reach plex.tv. Check your connection, then press CONNECT TO PLEX again.")
    NxCheck(r, "plex answered but no PIN", NxSignInPlexMessage(201), "Could not reach plex.tv. Check your connection, then press CONNECT TO PLEX again.")
    c = NxSignInCopy()
    NxCheck(r, "plex code expired", c.plexCodeExpired, "The code expired. Press CONNECT TO PLEX for a new one.")
    NxCheck(r, "Quick Connect code expired", c.codeExpired, "The code expired. Press USE QUICK CONNECT for a new one, or sign in with your password.")
    NxCheck(r, "msg refused", Left(NxSignInCheckMessage("refused", 0, "emby"), 40), "Nostalgex reaches a server over HTTPS, o")

    ' ── The plex.tv/link code's wait (#240), against a faked plex.tv ──
    NxCheck(r, "plex wait: as long as plex.tv keeps the code", NxPlexPinWaitSeconds(900).ToStr(), "900")
    NxCheck(r, "plex wait: 300 s when plex.tv doesn't say", NxPlexPinWaitSeconds(invalid).ToStr(), "300")
    NxCheck(r, "plex wait: 300 s for a nonsense answer", NxPlexPinWaitSeconds(0).ToStr() + " " + NxPlexPinWaitSeconds(-5).ToStr() + " " + NxPlexPinWaitSeconds("900").ToStr(), "300 300 300")
    NxCheck(r, "plex wait: never more than 1,800 s", NxPlexPinWaitSeconds(86400).ToStr(), "1800")
    NxCheck(r, "plex wait: a fraction of a second is dropped", NxPlexPinWaitSeconds(899.6).ToStr(), "899")
    NxCheck(r, "plex step: still waiting", NxPlexPinStep(10, 900, ""), "waiting")
    NxCheck(r, "plex step: a token", NxPlexPinStep(10, 900, "tok"), "approved")
    NxCheck(r, "plex step: a 404 ends it at once", NxPlexPinStep(2, 900, invalid), "expired")
    NxCheck(r, "plex step: the time is up", NxPlexPinStep(900, 900, ""), "expired")
    NxCheck(r, "plex step: a token on the last poll still counts", NxPlexPinStep(900, 900, "tok"), "approved")
    ' The code entered 10 minutes in: 150 polls would have given up at 5.
    w = NxFakePlexRun(900, 600, -1, 0)
    NxCheck(r, "faked plex.tv: a code entered after 10 minutes signs in", w.token + " " + w.elapsed.ToStr() + " " + w.polls.ToStr(), "tok-7 600 300")
    ' Never entered: the wait ends when plex.tv's 15 minutes have passed.
    w = NxFakePlexRun(900, -1, -1, 0)
    NxCheck(r, "faked plex.tv: a code never entered expires at 15 minutes", "[" + w.token + "] " + w.elapsed.ToStr() + " " + w.polls.ToStr(), "[] 900 450")
    ' plex.tv drops the PIN (404, error 1020) 40 s in: the wait stops on that poll.
    w = NxFakePlexRun(900, -1, 40, 0)
    NxCheck(r, "faked plex.tv: a dropped PIN stops the wait at once", "[" + w.token + "] " + w.elapsed.ToStr() + " " + w.polls.ToStr(), "[] 40 20")
    NxCheck(r, "faked plex.tv: nothing is asked after the 404", w.asked.ToStr(), "20")
    ' plex.tv doesn't say how long: the old 5 minutes.
    w = NxFakePlexRun(invalid, -1, -1, 0)
    NxCheck(r, "faked plex.tv: no expiresIn waits 5 minutes", "[" + w.token + "] " + w.elapsed.ToStr(), "[] 300")
    ' A day-long expiresIn is capped at 30 minutes.
    w = NxFakePlexRun(86400, -1, -1, 0)
    NxCheck(r, "faked plex.tv: a long expiresIn stops at 30 minutes", "[" + w.token + "] " + w.elapsed.ToStr(), "[] 1800")
    ' The time goes by the clock, not the count: polls that each take 10 s
    ' (a slow network) still end at 15 minutes, after far fewer polls.
    w = NxFakePlexRun(900, -1, -1, 8)
    NxCheck(r, "faked plex.tv: slow polls end by the clock", "[" + w.token + "] " + w.elapsed.ToStr() + " " + w.polls.ToStr(), "[] 900 90")

    ' ── Quick Connect polling ──
    NxCheck(r, "approved", NxSignInQuickConnectStep(1, true), "approved")
    NxCheck(r, "not yet", NxSignInQuickConnectStep(1, false), "waiting")
    NxCheck(r, "a failed poll waits on", NxSignInQuickConnectStep(7, invalid), "waiting")
    NxCheck(r, "the last poll", NxSignInQuickConnectStep(150, true), "approved")
    NxCheck(r, "expired after 150", NxSignInQuickConnectStep(151, true), "expired")

    ' ── Where focus starts (defaultFocusID) ──
    f = { screen: "picker", auth: "", discovery: "idle", picked: false, users: 0, typingName: false }
    NxCheck(r, "focus picker", NxSignInDefaultFocus(f), "plex")
    f.screen = "find"
    NxCheck(r, "focus find, searching", NxSignInDefaultFocus(f), "find")
    f.discovery = "several"
    NxCheck(r, "focus find, several", NxSignInDefaultFocus(f), "found-0")
    f.discovery = "none"
    NxCheck(r, "focus find, none", NxSignInDefaultFocus(f), "type")
    f.screen = "type"
    NxCheck(r, "focus typed address", NxSignInDefaultFocus(f), "address")
    f.screen = "plexCreds"
    NxCheck(r, "focus plex credentials", NxSignInDefaultFocus(f), "plexEmail")
    f.screen = "signin"
    NxCheck(r, "focus sign-in, no users", NxSignInDefaultFocus(f), "username")
    f.users = 2
    NxCheck(r, "focus sign-in, users", NxSignInDefaultFocus(f), "user-0")
    f.typingName = true
    NxCheck(r, "focus sign-in, someone else", NxSignInDefaultFocus(f), "username")
    f.picked = true
    NxCheck(r, "focus sign-in, user picked", NxSignInDefaultFocus(f), "password")
    f.auth = "quick"
    NxCheck(r, "focus Quick Connect code", NxSignInDefaultFocus(f), "usePassword")
    for each auth in ["checking", "signing", "plex"]
        f.auth = auth
        NxCheck(r, "focus " + auth, NxSignInDefaultFocus(f), "cancel")
    end for

    f.auth = ""
    f.help = true
    NxCheck(r, "focus the can't-reach screen: TRY AGAIN first", NxSignInDefaultFocus(f), "tryAgain")
    f.auth = "checking"
    NxCheck(r, "focus a retry that is checking: CANCEL", NxSignInDefaultFocus(f), "cancel")

    ' ── The "can't reach your server" screen (upstream's ConnectHelpTests) ──
    NxCheck(r, "help: no server on the account", NxConnectHelpPlexProblem(0, 0).kind, "plexNoServer")
    p = NxConnectHelpPlexProblem(2, 0)
    NxCheck(r, "help: shared servers only", p.kind + " " + p.found.ToStr(), "plexSharedUnreachable 2")
    p = NxConnectHelpPlexProblem(1, 1)
    NxCheck(r, "help: your own server", p.kind + " " + p.found.ToStr(), "plexServerUnreachable 1")
    p = NxConnectHelpPlexProblem(3, 1)
    NxCheck(r, "help: yours and shared ones is still yours", p.kind + " " + p.found.ToStr(), "plexServerUnreachable 3")
    ' What a load that reached nothing reports, as the screen reads it.
    NxCheck(r, "help: a load's counts pick the same problem", NxConnectHelp({ kind: "plexUnreachable", totalServers: 2, ownedServers: 0 }).title, "CAN'T REACH THE SHARED PLEX SERVER")
    NxCheck(r, "help: a load with none on the account", NxConnectHelp({ kind: "plexUnreachable", totalServers: 0, ownedServers: 0 }).title, "NO PLEX SERVER ON THIS ACCOUNT")
    ' BACK signs out only a sign-in made just now; a returning viewer's saved
    ' sign-in that failed to load is never signed out (their sign-in and saved
    ' library would go with it).
    load = { kind: "plexUnreachable", totalServers: 1, ownedServers: 1 }
    NxCheck(r, "help back: a fresh sign-in signs out", NxConnectHelpBackAction(NxConnectHelpMark(load, true)), "signOut")
    NxCheck(r, "help back: a saved sign-in that failed to load leaves it alone", NxConnectHelpBackAction(NxConnectHelpMark(load, false)), "leave")
    NxCheck(r, "help back: a saved sign-in that found no servers leaves it alone", NxConnectHelpBackAction(NxConnectHelpMark({ kind: "plexNoServer" }, false)), "leave")
    NxCheck(r, "help back: plex.tv down on a saved sign-in leaves it alone", NxConnectHelpBackAction(NxConnectHelpMark({ kind: "plexTVUnreachable" }, false)), "leave")
    NxCheck(r, "help back: a problem with no mark is fresh (password screen, tour)", NxConnectHelpBackAction({ kind: "plexNoServer" }), "signOut")
    NxCheck(r, "help back: nothing to read signs out only as before", NxConnectHelpBackAction(invalid), "signOut")
    ' The screen reads the problem back out of a node field (ConnectView's `help`),
    ' and a node field hands a Boolean back boxed: type() says "roBoolean", not
    ' "Boolean" (a Roku TV, 2026-12-08; the cases above call the functions
    ' directly, which is how a type() test on the plain word got through). The
    ' boxed value is made by hand here, so it is read the same off the TV.
    boxed = NxConnectHelpMark(load, false)
    boxed.fresh = CreateObject("roBoolean")
    boxed.fresh.SetBoolean(false)
    NxCheck(r, "help back: a boxed false (what a node field returns) leaves a saved sign-in alone", type(boxed.fresh) + " " + NxConnectHelpBackAction(boxed), "roBoolean leave")
    boxed.fresh = CreateObject("roBoolean")
    boxed.fresh.SetBoolean(true)
    NxCheck(r, "help back: a boxed true signs out", type(boxed.fresh) + " " + NxConnectHelpBackAction(boxed), "roBoolean signOut")
    ' And through a real node field, as ConnectView gets it: on a TV the value
    ' comes back boxed, here (the interpreter doesn't box) it comes back plain.
    node = CreateObject("roSGNode", "Node")
    if type(node) = "roSGNode" then
        node.addField("help", "assocarray", false)
        node.help = NxConnectHelpMark(load, false)
        NxCheck(r, "help back: through a node field, a saved sign-in is left alone", NxConnectHelpBackAction(node.help), "leave")
        node.help = NxConnectHelpMark(load, true)
        NxCheck(r, "help back: through a node field, a fresh sign-in signs out", NxConnectHelpBackAction(node.help), "signOut")
        node.help = NxConnectHelpMark({ kind: "plexNoServer" }, false)
        NxCheck(r, "help back: through a node field, no server on a saved sign-in", NxConnectHelpBackAction(node.help), "leave")
    end if
    ' What a load that reached nothing reports: the servers it tried, not every
    ' one on the account, as the Apple TV counts the servers it probed.
    three = [{ owned: true }, { owned: false }, { owned: false }]
    tried = NxServersTried(three, [true, true, true])
    NxCheck(r, "help tried: every server on", tried.total.ToStr() + " " + tried.owned.ToStr(), "3 1")
    tried = NxServersTried(three, [false, true, true])
    NxCheck(r, "help tried: own server switched off", tried.total.ToStr() + " " + tried.owned.ToStr(), "2 0")
    tried = NxServersTried(three, [true, false, false])
    NxCheck(r, "help tried: only the own server on", tried.total.ToStr() + " " + tried.owned.ToStr(), "1 1")
    tried = NxServersTried(three, [false, false, false])
    NxCheck(r, "help tried: none on", tried.total.ToStr() + " " + tried.owned.ToStr(), "0 0")
    tried = NxServersTried(three, [false, true, true])
    NxCheck(r, "help tried: a shared server that is on reads as shared, not as the viewer's own", NxConnectHelp({ kind: "plexUnreachable", totalServers: tried.total, ownedServers: tried.owned }).title, "CAN'T REACH THE SHARED PLEX SERVER")
    marked = NxConnectHelpMark(load, false)
    NxCheck(r, "help mark: keeps the problem's own fields", NxToStr(marked.kind) + " " + NxToStr(marked.totalServers) + " " + NxToStr(marked.ownedServers), "plexUnreachable 1 1")
    NxCheck(r, "help mark: leaves the problem it was given as it was", NxToStr(load.DoesExist("fresh")), "false")
    NxCheck(r, "help mark: the screen reads the same either way", NxConnectHelp(NxConnectHelpMark(load, false)).title, NxConnectHelp(NxConnectHelpMark(load, true)).title)
    NxCheck(r, "help: a problem needs a kind", NxToStr(NxConnectHelpIsProblem({})) + " " + NxToStr(NxConnectHelpIsProblem(invalid)) + " " + NxToStr(NxConnectHelpIsProblem({ kind: "plexNoServer" })), "false false true")

    helps = []
    for each p in [
        { kind: "plexUnreachable", totalServers: 1, ownedServers: 1 },
        { kind: "plexUnreachable", totalServers: 3, ownedServers: 1 },
        { kind: "plexUnreachable", totalServers: 1, ownedServers: 0 },
        { kind: "plexUnreachable", totalServers: 2, ownedServers: 0 },
        { kind: "plexNoServer" },
        { kind: "plexTVUnreachable" },
        { kind: "serverUnreachable", backend: "jellyfin", reason: "Nothing answered.", address: "192.168.1.10:8096" },
        { kind: "serverUnreachable", backend: "emby", reason: "Nothing answered.", address: "http://192.0.2.10:8096" }
    ]
        helps.Push(NxConnectHelp(p))
    end for
    ' The same shape for every backend: a capitalised title, a lead, two to four
    ' steps, and a footer that names TRY AGAIN.
    shape = []
    for each h in helps
        if h.title <> UCase(h.title) then shape.Push("title " + h.title)
        if h.lead = "" then shape.Push("lead " + h.title)
        if h.steps.Count() < 2 or h.steps.Count() > 4 then shape.Push("steps " + h.title)
        if Instr(1, h.footer, "TRY AGAIN") = 0 then shape.Push("footer " + h.title)
    end for
    NxCheck(r, "help: every case has the same shape", shape.Join(" | "), "")
    ' Plex's fix is Remote Access and the network, never Jellyfin's port.
    plexText = NxConnectHelp({ kind: "plexUnreachable", totalServers: 1, ownedServers: 1 }).steps.Join(" ")
    NxCheck(r, "help: Plex steps say Remote Access and the same network", NxToStr(Instr(1, plexText, "Remote Access") > 0 and Instr(1, plexText, "same network") > 0) + " " + NxToStr(Instr(1, plexText, "8096") > 0), "true false")
    NxCheck(r, "help: a shared server's steps ask the owner", NxToStr(Instr(1, NxConnectHelp({ kind: "plexUnreachable", totalServers: 1, ownedServers: 0 }).steps.Join(" "), "Ask") > 0), "true")
    NxCheck(r, "help: one Plex server", NxConnectHelp({ kind: "plexUnreachable", totalServers: 1, ownedServers: 1 }).lead, "Plex found your server, but it didn't answer.")
    NxCheck(r, "help: several Plex servers", NxConnectHelp({ kind: "plexUnreachable", totalServers: 3, ownedServers: 1 }).lead, "Plex found 3 servers, but none answered.")
    NxCheck(r, "help: one shared server", NxConnectHelp({ kind: "plexUnreachable", totalServers: 1, ownedServers: 0 }).lead, "The server shared with you didn't answer.")
    NxCheck(r, "help: several shared servers", NxConnectHelp({ kind: "plexUnreachable", totalServers: 3, ownedServers: 0 }).lead, "None of the 3 servers shared with you answered.")
    NxCheck(r, "help: Plex steps, in order", NxConnectHelp({ kind: "plexUnreachable", totalServers: 1, ownedServers: 1 }).steps.Join(" | "), "Check that Plex Media Server is running. | Put this Roku on the same network as the server. | Not at home? Turn on Remote Access in Plex settings. | Still stuck? In Plex settings, set Network, then Secure connections, to Preferred.")
    ' The Secure connections step is the Roku's own, for the viewer's own server only.
    for each p in [{ kind: "plexUnreachable", totalServers: 1, ownedServers: 0 }, { kind: "plexNoServer" }, { kind: "plexTVUnreachable" }]
        NxCheck(r, "help: no Secure connections step on " + p.kind + " " + NxToStr(p.ownedServers), NxToStr(Instr(1, NxConnectHelp(p).steps.Join(" "), "Secure connections") > 0), "false")
    end for
    NxCheck(r, "help: no server steps", NxConnectHelp({ kind: "plexNoServer" }).steps.Join(" | "), "Wrong account? Press BACK and sign in with the one your server uses. | New server? Check it's running and signed in to this account.")
    NxCheck(r, "help: plex.tv steps", NxConnectHelp({ kind: "plexTVUnreachable" }).steps.Join(" | "), "Check that this Roku is online. | Wait a minute. plex.tv may be busy.")
    NxCheck(r, "help: Plex footer", NxConnectHelp({ kind: "plexTVUnreachable" }).footer, "Then press TRY AGAIN.")
    ' Jellyfin and Emby: the address, the port, http or https. They name their
    ' own server, never Plex, and keep the reason and the address that was tried.
    for each backend in ["jellyfin", "emby"]
        h = NxConnectHelp({ kind: "serverUnreachable", backend: backend, reason: "Timed out.", address: "10.0.0.5:8096" })
        text = [h.title, h.lead, h.footer].Join(" ") + " " + h.steps.Join(" ")
        NxCheck(r, "help: " + backend + " title", h.title, "CAN'T REACH YOUR " + UCase(NxKindName(backend)) + " SERVER")
        NxCheck(r, "help: " + backend + " is about the address", NxToStr(Instr(1, text, "8096") > 0 and Instr(1, text, "http://") > 0 and Instr(1, text, "same network") > 0) + " " + NxToStr(Instr(1, text, "Plex") > 0), "true false")
        NxCheck(r, "help: " + backend + " keeps the reason and the address", h.lead + " / " + h.address, "Timed out. / 10.0.0.5:8096")
        NxCheck(r, "help: " + backend + " footer", h.footer, "Then press TRY AGAIN, or BACK to fix the address.")
        NxCheck(r, "help: " + backend + " first step names it", h.steps[0], "Check that " + NxKindName(backend) + " is running.")
    end for
    NxCheck(r, "help: Plex shows no address", NxConnectHelp({ kind: "plexNoServer" }).address, "")
    ' The tour's made-up problems all read as problems.
    names = []
    for each name in ["owned", "owned3", "shared", "shared3", "none", "plextv", "jellyfin", "emby"]
        if not NxConnectHelpIsProblem(NxConnectHelpFixture(name)) then names.Push(name)
    end for
    NxCheck(r, "help: every tour fixture is a problem", names.Join(" "), "")
    NxCheck(r, "help: no fixture unless asked", NxToStr(NxConnectHelpFixture("") = invalid), "true")
    ' Plain words, as the rest of the copy: no em dash, no emoji, no "tap", no
    ' "URL" (a viewer's word is address), no promise about the future.
    lines = [NxConnectHelpCopy().tryAgain]
    for each h in helps
        lines.Push(h.title)
        lines.Push(h.lead)
        lines.Push(h.footer)
        lines.Append(h.steps)
    end for
    lines.Push(NxConnectHelp({ kind: "plexUnreachable", totalServers: 3, ownedServers: 0 }).lead)
    lines.Push(NxConnectHelp({ kind: "plexUnreachable", totalServers: 3, ownedServers: 0 }).title)
    bad = []
    promise = CreateObject("roRegex", "\b(soon|forever|always|guarantee|tap|url)\b", "i")
    for each text in lines
        if text = "" then bad.Push("(empty)")
        for i = 1 to Len(text)
            if Asc(Mid(text, i, 1)) > 126 then
                bad.Push(text)
                exit for
            end if
        end for
        if promise.IsMatch(text) then bad.Push(text)
    end for
    NxCheck(r, "help: copy is plain (" + lines.Count().ToStr() + " lines)", bad.Join(" | "), "")

    ' ── Copy ──
    c = NxSignInCopy()
    NxCheck(r, "FIND MY SERVER is the button's name", c.findButton, "FIND MY SERVER")
    all = []
    for each k in c
        all.Push(c[k])
    end for
    for each kind in ["jellyfin", "emby"]
        all.Push(NxSignInConnectTitle(kind))
        all.Push(NxSignInFindIntro(kind))
        all.Push(NxSignInSwitchedKind(kind))
        all.Push(NxSignInCheckMessage("unreachable", -28, kind))
        all.Push(NxSignInCheckMessage("unreachable", 0, kind))
    end for
    for each code in [429, -6, -28, -35, 503, 0]
        all.Push(NxSignInPlexMessage(code))
    end for
    all.Push(NxSignInConnecting("server"))
    bad = []
    for each text in all
        if text = "" then bad.Push("(empty)")
        for i = 1 to Len(text)
            if Asc(Mid(text, i, 1)) > 126 then
                bad.Push(text)
                exit for
            end if
        end for
    end for
    NxCheck(r, "copy is plain text: no em dash, no emoji (" + all.Count().ToStr() + " lines)", bad.Join(" | "), "")
    ' The remote has no touch: a line names a button by its label and says
    ' press, never tap (the spec's rule for ports).
    tap = CreateObject("roRegex", "\btap\b", "i")
    taps = []
    for each text in all
        if tap.IsMatch(text) then taps.Push(text)
    end for
    NxCheck(r, "no line says tap", taps.Join(" | "), "")

    ' ── Plex, on-device email and password (NxPlexPasswordAuthResult; the
    ' request itself, like NxPlexAccount and NxPlexCreatePin, is network-only
    ' and isn't tested off-device) ──
    ok = NxPlexPasswordAuthResult(201, ParseJson("{""user"":{""authToken"":""tok123"",""username"":""chad""}}"))
    NxCheck(r, "password sign-in: success, token nested under user", ok.status + " " + ok.token + " " + ok.name, "ok tok123 chad")
    ok = NxPlexPasswordAuthResult(200, ParseJson("{""user"":{""authToken"":""tok456"",""title"":""Chad Mueller""}}"))
    NxCheck(r, "password sign-in: 200 counts, name falls back to title", ok.status + " " + ok.token + " " + ok.name, "ok tok456 Chad Mueller")
    ok = NxPlexPasswordAuthResult(201, ParseJson("{""authToken"":""tok789"",""username"":""flat""}"))
    NxCheck(r, "password sign-in: a flat response (no user key) still reads", ok.status + " " + ok.token + " " + ok.name, "ok tok789 flat")
    ok = NxPlexPasswordAuthResult(201, ParseJson("{""user"":{""authenticationToken"":""tokOld"",""username"":""legacy""}}"))
    NxCheck(r, "password sign-in: the older field name also reads", ok.status + " " + ok.token, "ok tokOld")
    bad = NxPlexPasswordAuthResult(401, ParseJson("{""error"":""Invalid email, username, or password.""}"))
    NxCheck(r, "password sign-in: 401 is wrong credentials, or an SSO-only account; the UI can't tell which", bad.status + " " + bad.token, "invalid ")
    err = NxPlexPasswordAuthResult(0, invalid)
    NxCheck(r, "password sign-in: no connection", err.status + " " + err.token, "error ")
    err = NxPlexPasswordAuthResult(500, invalid)
    NxCheck(r, "password sign-in: plex.tv's own error", err.status + " " + err.token, "error ")
    err = NxPlexPasswordAuthResult(201, ParseJson("{""user"":{""username"":""chad""}}"))
    NxCheck(r, "password sign-in: 2xx with no token is still an error", err.status, "error")
    ' No field the response carried crosses into what's returned except
    ' status, token and name: a password echoed back by a crafted response
    ' never reaches the caller, which is as close as an off-device test can
    ' get to proving the password is never logged (the print guard,
    ' tests/tools/check-guards.sh, covers the rest).
    leak = NxPlexPasswordAuthResult(201, ParseJson("{""user"":{""authToken"":""tok999"",""password"":""should-never-appear""}}"))
    NxCheck(r, "password sign-in: only status, token and name come back", leak.status + " " + leak.token + " " + leak.name + " " + NxToStr(leak.DoesExist("password")), "ok tok999 Plex false")

    ' ── Roku's Request for Information (getUserData): what the answer holds ──
    ' The port's own, with no Swift twin: Roku's certification rule, not
    ' Apple TV behaviour. The ChannelStore node itself only runs on a TV;
    ' these are the parts around it.
    NxCheck(r, "RFI: shared email is read", NxRfiEmail({ email: "viewer@example.com" }), "viewer@example.com")
    NxCheck(r, "RFI: surrounding space is trimmed", NxRfiEmail({ email: "  viewer@example.com " }), "viewer@example.com")
    NxCheck(r, "RFI: phone only (a sign-in can return either) is no email", NxRfiEmail({ phone: "5555550100" }), "")
    NxCheck(r, "RFI: declined (userData invalid) is no email", NxRfiEmail(invalid), "")
    NxCheck(r, "RFI: the text ""invalid"" is no email", NxRfiEmail("invalid"), "")
    NxCheck(r, "RFI: an empty email is no email", NxRfiEmail({ email: "" }), "")
    NxCheck(r, "RFI: a number in the email field is no email", NxRfiEmail({ email: 5 }), "")
    NxCheck(r, "RFI: an invalid email field is no email", NxRfiEmail({ email: invalid }), "")
    NxCheck(r, "RFI: no @ is no email", NxRfiEmail({ email: "viewer.example.com" }), "")
    NxCheck(r, "RFI: nothing before the @ is no email", NxRfiEmail({ email: "@example.com" }), "")
    NxCheck(r, "RFI: nothing after the @ is no email", NxRfiEmail({ email: "viewer@" }), "")
    NxCheck(r, "RFI: a space inside is no email", NxRfiEmail({ email: "view er@example.com" }), "")
    NxCheck(r, "RFI: 255 characters is no email", NxRfiEmail({ email: String(250, "a") + "@b.co" }), "")
    NxCheck(r, "RFI: 254 characters is still read", Len(NxRfiEmail({ email: String(249, "a") + "@b.co" })).ToStr(), "254")
    NxCheck(r, "RFI: an array is no email", NxRfiEmail([ "viewer@example.com" ]), "")
    NxCheck(r, "RFI: a typed email is kept over the shared one", NxRfiPrefill("typed@example.com", "viewer@example.com"), "typed@example.com")
    NxCheck(r, "RFI: an empty field starts with the shared email", NxRfiPrefill("", "viewer@example.com"), "viewer@example.com")
    NxCheck(r, "RFI: a blank field starts with the shared email", NxRfiPrefill("   ", "viewer@example.com"), "viewer@example.com")
    NxCheck(r, "RFI: declined leaves the field as it was", NxRfiPrefill("", ""), "")
    NxCheck(r, "RFI: declined leaves a typed email as it was", NxRfiPrefill("typed@example.com", ""), "typed@example.com")
    NxCheck(r, "RFI: the button reads USE MY ROKU EMAIL", NxRfiButtonLabel(false), "USE MY ROKU EMAIL")
    NxCheck(r, "RFI: the button reads WAITING FOR ROKU... while Roku has not answered", NxRfiButtonLabel(true), "WAITING FOR ROKU...")

    ' The keyboard over an address Roku shared opens empty, so typing replaces it.
    NxCheck(r, "RFI keyboard: over the shared address it opens empty", NxRfiKeyboardStart("roku@example.com", "roku@example.com"), "")
    NxCheck(r, "RFI keyboard: over an edited address it opens with the text", NxRfiKeyboardStart("typed@example.com", "roku@example.com"), "typed@example.com")
    NxCheck(r, "RFI keyboard: over an empty field it opens empty", NxRfiKeyboardStart("", "roku@example.com"), "")
    NxCheck(r, "RFI keyboard: nothing shared, a typed address is kept", NxRfiKeyboardStart("typed@example.com", ""), "typed@example.com")
    NxCheck(r, "RFI keyboard: nothing shared, nothing typed", NxRfiKeyboardStart("", ""), "")
    NxCheck(r, "RFI keyboard: closed with nothing typed keeps the shared address", NxRfiKeyboardKeep("", "roku@example.com", "roku@example.com"), "roku@example.com")
    NxCheck(r, "RFI keyboard: closed with only spaces keeps the shared address", NxRfiKeyboardKeep("   ", "roku@example.com", "roku@example.com"), "roku@example.com")
    NxCheck(r, "RFI keyboard: typing over the shared address replaces it", NxRfiKeyboardKeep("login@example.com", "roku@example.com", "roku@example.com"), "login@example.com")
    NxCheck(r, "RFI keyboard: a viewer who cleared their own text gets an empty field", NxRfiKeyboardKeep("", "typed@example.com", "roku@example.com"), "")
    NxCheck(r, "RFI keyboard: nothing shared, empty stays empty", NxRfiKeyboardKeep("", "", ""), "")
    NxCheck(r, "RFI keyboard: a script's text over a shared address is the whole field", NxRfiKeyboardKeep("script-login", "roku@example.com", "roku@example.com"), "script-login")

    print "sign-in flow cases (upstream SignInFlowTests):"; r.pass; " passed,"; r.fail; " failed"
    return r.fail
end function

function NxSignInTestServer(id as String, address as String) as Object
    return { name: "Server " + id, address: address, id: id }
end function

function NxSignInTestIds(servers as Object) as String
    ids = []
    for each s in servers
        ids.Push(s.id)
    end for
    return ids.Join(",")
end function

function NxSignInTestUsers(users as Object) as String
    out = []
    for each u in users
        out.Push(u.id + " " + u.name + " " + NxToStr(u.hasPassword))
    end for
    return out.Join("|")
end function

' A server answering from a table, as the Swift tests' FakeServer: routes by
' URL ({ code, text }), refused prefixes answer curl's -7, anything else 404.
' zero: every request refused by NxServerTransfer (code 0). timeout: a URL
' prefix that times out (-28). asked: every URL requested.
function NxSignInFake(routes as Object, refused as Object) as Object
    return { routes: routes, refused: refused, asked: [], timeouts: [], zero: false, timeout: "", delays: {}, clock: 0, tick: 0, fetch: NxSignInFakeFetch, elapsedMs: NxSignInFakeElapsed }
end function

' tick: ms the fake clock moves on each reading, as a real one does between
' two readings.
function NxSignInFakeElapsed() as Integer
    v = m.clock
    m.clock = m.clock + m.tick
    return v
end function

' delays: URL prefix to the ms an answer takes on the fake clock; one that
' takes longer than the request may answers -28 when its time is up.
function NxSignInFakeFetch(url as String, timeoutMs = 8000 as Integer) as Object
    m.asked.Push(url)
    m.timeouts.Push(timeoutMs)
    delay = 0
    ' Case-blind: on a TV an AA literal's keys come back lowercased.
    for each prefix in m.delays
        if LCase(Left(url, Len(prefix))) = LCase(prefix) then delay = m.delays[prefix]
    end for
    if delay > timeoutMs then
        m.clock = m.clock + timeoutMs
        return { code: -28, text: "" }
    end if
    m.clock = m.clock + delay
    if m.zero then return { code: 0, text: "" }
    if m.timeout <> "" and Left(url, Len(m.timeout)) = m.timeout then return { code: -28, text: "" }
    for each prefix in m.refused
        if Left(url, Len(prefix)) = prefix then return { code: -7, text: "" }
    end for
    if m.routes.DoesExist(url) then return m.routes[url]
    return { code: 404, text: "not found" }
end function

sub NxSignInTestSave(auth as Object)
    m.calls = m.calls + 1
end sub

' Writes a section of its own if it is ever called, so a dry run that saved
' would show in the registry's hash; the test deletes it again.
sub NxSignInTripwireSave(auth as Object)
    m.calls = m.calls + 1
    sec = CreateObject("roRegistrySection", "nxSignInTripwire")
    sec.Write("called", "1")
    sec.Flush()
end sub

' A SHA-1 of every registry section, key and value, so two can be compared
' without printing a value (the registry holds sign-in tokens).
function NxSignInRegistryDigest() as String
    d = CreateObject("roEVPDigest")
    d.Setup("sha1")
    ba = CreateObject("roByteArray")
    for each name in CreateObject("roRegistry").GetSectionList()
        sec = CreateObject("roRegistrySection", name)
        keys = sec.GetKeyList()
        values = sec.ReadMulti(keys)
        for each k in keys
            ba.FromAsciiString(name + Chr(10) + k + Chr(10) + NxToStr(values[k]) + Chr(10))
            d.Update(ba)
        end for
    end for
    return d.Final()
end function

' A stand-in for plex.tv's PIN check (#240), read against `clock`'s time: ""
' until `approveAt` seconds, then the token; invalid (the 404) from `goneAt`
' seconds. -1 for never. `asked` counts the requests.
function NxFakePlexTv(approveAt as Integer, goneAt as Integer) as Object
    return {
        approveAt: approveAt, goneAt: goneAt, asked: 0, clock: invalid,
        checkPin: function(id as Dynamic) as Dynamic
            m.asked = m.asked + 1
            now = m.clock.seconds()
            if m.goneAt >= 0 and now >= m.goneAt then return invalid
            if m.approveAt >= 0 and now >= m.approveAt then return "tok-" + NxToStr(id)
            return ""
        end function
    }
end function

' NxPlexPinWait for PIN 7 against a faked plex.tv and clock that share their
' time: its answer, plus `asked`, the requests plex.tv got.
function NxFakePlexRun(expiresIn as Dynamic, approveAt as Integer, goneAt as Integer, perPoll as Integer) as Object
    clock = NxFakeClock()
    clock.perPoll = perPoll
    fake = NxFakePlexTv(approveAt, goneAt)
    fake.clock = clock
    w = NxPlexPinWait({ id: 7, expiresIn: expiresIn }, fake, clock)
    w.asked = fake.asked
    return w
end function

' A clock that only moves when slept on, plus `perPoll` seconds for each
' reading (a request's own time).
function NxFakeClock() as Object
    return {
        ms: 0, perPoll: 0,
        seconds: function() as Integer
            return Int(m.ms / 1000)
        end function,
        sleep: sub(ms as Integer)
            m.ms = m.ms + ms + m.perPoll * 1000
        end sub
    }
end function
