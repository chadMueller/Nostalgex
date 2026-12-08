' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' The decisions behind the connect screens (components/ConnectView.brs), after
' upstream's Views/SignInFlow.swift from the Apple TV sign-in redesign: what
' the network search leads to, which way in a server gets first, what an
' address says about itself before anyone types, where focus starts, and the
' screens' words. Pure where it can be, so tests/SignInFlowTests.brs holds it
' to SignInFlowTests.swift's cases.
'
' Sign-in itself is unchanged: NxMbSignIn and the Quick Connect calls in
' MediaBrowserApi.brs, given the address this check found.

' ── Discovery ───────────────────────────────────────────────────────────────
' One reply is read by NxMbDiscoveryReply (MediaBrowserApi.brs).

' The first server heard for each Id, in arrival order: one server answering
' on two interfaces, or to both probes, is still one server.
function NxSignInDedupe(servers as Object) as Object
    seen = {}
    seen.SetModeCaseSensitive()
    out = []
    for each s in servers
        if not seen.DoesExist(s.id) then
            seen[s.id] = true
            out.Push(s)
        end if
    end for
    return out
end function

' { kind, servers }: kind "none" (offer the typed address), "single" (go
' straight to it, no pick) or "several" (list them). SignInFlow.outcome.
function NxSignInOutcome(servers as Object) as Object
    unique = NxSignInDedupe(servers)
    kind = "several"
    if unique.Count() = 0 then
        kind = "none"
    else if unique.Count() = 1 then
        kind = "single"
    end if
    return { kind: kind, servers: unique }
end function

' A fixed answer for the sign-in tour (tests/signin), as upstream's
' -uiTestDiscovery: "none" or "several", so the screens one test network
' never produces can still be looked at. invalid otherwise: search for real.
function NxSignInDiscoveryFixture(fixture as String) as Dynamic
    if fixture = "none" then return []
    if fixture = "several" then
        return [
            { name: "Living Room", address: "http://192.0.2.10:8096", id: "fixture-1" },
            { name: "Basement NAS", address: "http://192.0.2.11:8096", id: "fixture-2" }
        ]
    end if
    return invalid
end function

' ── Which way in ────────────────────────────────────────────────────────────

function NxSignInIsBool(v as Dynamic) as Boolean
    return type(v) = "Boolean" or type(v) = "roBoolean"
end function

' Quick Connect first on a Jellyfin server that says it is switched on: no
' typing, the viewer approves a code on their phone. Emby has none.
' quickConnect is true, false, or invalid when the server wouldn't say.
function NxSignInPreferredMethod(kind as String, quickConnect as Dynamic) as String
    if kind = "jellyfin" and NxSignInIsBool(quickConnect) then
        if quickConnect then return "quickConnect"
    end if
    return "password"
end function

' Whether the password screen offers Quick Connect as the other way in.
' Hidden only when the server said it is off, so an older server that can't
' say still gets it (and starting it explains itself if it fails).
function NxSignInOffersQuickConnect(kind as String, quickConnect as Dynamic) as Boolean
    if kind <> "jellyfin" then return false
    if NxSignInIsBool(quickConnect) then return quickConnect
    return true
end function

' ── What the server says about itself ───────────────────────────────────────

' /System/Info/Public as { id, name, kind }, or invalid. Jellyfin names itself
' in ProductName; Emby 4.x leaves it out. A page without an Id (a router, a
' web UI) is not a server.
function NxSignInPublicInfo(j as Dynamic) as Dynamic
    if type(j) <> "roAssociativeArray" or not NxIsString(j.Id) then return invalid
    id = j.Id.Trim()
    if id = "" then return invalid
    kind = "emby"
    if NxIsString(j.ProductName) then
        if Instr(1, LCase(j.ProductName), "jellyfin") > 0 then kind = "jellyfin"
    end if
    name = ""
    if NxIsString(j.ServerName) then name = j.ServerName.Trim()
    if name = "" then name = NxKindName(kind)
    return { id: id, name: name, kind: kind }
end function

' /QuickConnect/Enabled answers a bare JSON true or false. Anything else (404
' on servers that predate it, a web page) is "can't say": invalid.
function NxSignInQuickConnectEnabled(code as Integer, text as String) as Dynamic
    if code < 200 or code > 299 then return invalid
    t = LCase(text.Trim())
    if t = "true" then return true
    if t = "false" then return false
    return invalid
end function

' /Users/Public: the users a server shows on its own login screen, as
' [{ id, name, hasPassword }]. Picking one saves typing the name on a TV
' keyboard; one with no password signs in on the spot.
function NxSignInPublicUsers(j as Dynamic) as Object
    out = []
    if type(j) <> "roArray" then return out
    for each e in j
        if type(e) = "roAssociativeArray" and NxIsString(e.Id) and NxIsString(e.Name) then
            name = e.Name.Trim()
            if e.Id <> "" and name <> "" then
                hasPassword = true
                if NxSignInIsBool(e.HasPassword) then hasPassword = e.HasPassword
                out.Push({ id: e.Id, name: name, hasPassword: hasPassword })
            end if
        end if
    end for
    return out
end function

' Asks an address who it is before anyone types (SignInFlow.check): a wrong
' address fails on the address screen, a Jellyfin server opens on Quick
' Connect, an Emby server shows its users. A bare address tries :8096 first,
' as sign-in does (NxMbAddressCandidates).
'
' send.fetch(url, timeoutMs) does one GET with Accept: application/json and
' returns { code, text }: code 0 when NxServerTransfer refuses the URL, a
' negative curl code when nothing answered (-28 past timeoutMs).
' send.elapsedMs() is the time since the check began. Each request gets 8 s
' and the whole check 12 s, as the spec: what would start past 12 s is not
' asked (Quick Connect and the users are then left as "can't say" and none).
' NxSignInLiveSend is the real one; the tests pass a fake.
'
' Returns { server, reason, code }: server { kind, url, name, id,
' quickConnect, users } on success, else invalid with reason "notAServer",
' "refused" or "unreachable" (and the curl code) for NxSignInCheckMessage.
function NxSignInCheck(address as String, send as Object) as Object
    cands = NxMbAddressCandidates(address)
    if cands.Count() = 0 then return { server: invalid, reason: "notAServer", code: 0 }
    info = invalid
    base = ""
    refused = 0
    for i = 0 to cands.Count() - 1
        last = i = cands.Count() - 1
        left = NxSignInTimeLeft(send)
        if left <= 0 then return { server: invalid, reason: "unreachable", code: -28 }
        res = send.fetch(cands[i] + "/System/Info/Public", left)
        if res.code = 0 then
            refused = refused + 1
        else
            if res.code >= 200 and res.code <= 299 then info = NxSignInPublicInfo(NxParseJsonBody(res.text))
            if info <> invalid then
                base = cands[i]
                exit for
            end if
            if res.code > 0 then
                ' Something answered, but not as a server: the next address,
                ' or on the last, not a server.
                if last then return { server: invalid, reason: "notAServer", code: res.code }
            else if res.code <> -7 or last then
                ' -7 is curl's "couldn't connect": nothing on this port, so
                ' the next address. Anything else is the network's answer.
                return { server: invalid, reason: "unreachable", code: res.code }
            end if
        end if
    end for
    if info = invalid then
        if refused > 0 then return { server: invalid, reason: "refused", code: 0 }
        return { server: invalid, reason: "notAServer", code: 0 }
    end if

    ' The time left is read once per request: read twice, the clock could pass
    ' 12 s in between and hand the request 0 ms.
    quickConnect = invalid
    left = NxSignInTimeLeft(send)
    if info.kind = "jellyfin" and left > 0 then
        res = send.fetch(base + "/QuickConnect/Enabled", left)
        quickConnect = NxSignInQuickConnectEnabled(res.code, res.text)
    end if
    users = []
    left = NxSignInTimeLeft(send)
    if left > 0 then
        res = send.fetch(base + "/Users/Public", left)
        if res.code >= 200 and res.code <= 299 then users = NxSignInPublicUsers(NxParseJsonBody(res.text))
    end if
    server = { kind: info.kind, url: base, name: info.name, id: info.id, users: users }
    ' A node field drops an invalid value, so "can't say" is simply absent.
    if quickConnect <> invalid then server.quickConnect = quickConnect
    return { server: server, reason: "", code: 0 }
end function

' What the viewer reads when the check fails. The unreachable lines are
' upstream's AppState.serverUnreachableMessage, by curl code in place of
' URLError, with the Roku named where it names the Apple TV. `address` is
' what was typed: a .local name that can't be found says why and points at
' the IP, as a Roku doesn't look up .local names (NxIsPrivateHost).
function NxSignInCheckMessage(reason as String, code as Integer, kind as String, address = "" as String) as String
    name = NxKindName(kind)
    if reason = "notAServer" then return NxSignInCopy().notAServer
    if reason = "refused" then return "Nostalgex reaches a server over HTTPS, or over plain HTTP only on your home network. Use the server's home-network address, or an https:// one."
    if code = -6 then
        if NxSignInIsLocalName(address) then return "Could not find that host. A Roku can't look up .local names, so type the server's IP address."
        return "Could not find that host. Check the address."
    end if
    if code = -7 then return "Nothing answered at that address and port. Check the port (Jellyfin and Emby default to 8096)."
    if code = -28 then return "The " + name + " server took too long to answer. Check the address, or that the Roku can reach it."
    if code = -35 or code = -51 or code = -53 or code = -58 or code = -59 or code = -60 or code = -77 or code = -83 then
        return "The server's HTTPS certificate is not trusted by the Roku (error " + code.ToStr() + ")."
    end if
    if code = 0 then return "Could not reach the " + name + " server. Check the address."
    return "Could not reach the " + name + " server (error " + code.ToStr() + "). Check the address."
end function

' True when the typed address's host is a .local name.
function NxSignInIsLocalName(address as String) as Boolean
    cands = NxMbAddressCandidates(address)
    if cands.Count() = 0 then return false
    h = LCase(NxUrlHost(cands[0]))
    if Right(h, 1) = "." then h = Left(h, Len(h) - 1)
    return Len(h) > 6 and Right(h, 6) = ".local"
end function

' A plex.tv/link code that couldn't be had, by the request's code: an HTTP
' status, a negative curl code, or 0 with no detail. The spec's plex.tv lines
' (SIGNIN-FLOW.md, Errors); they show on the first screen, where CONNECT TO
' PLEX is focused, so each names it. curl -6 (no DNS) stands in for "no
' internet connection".
function NxSignInPlexMessage(code as Integer) as String
    if code = 429 then return "plex.tv is rate-limiting sign-in requests from this device. Wait a minute, then press CONNECT TO PLEX again."
    if code = -6 then return "No internet connection. Check the Roku's Wi-Fi or Ethernet, then press CONNECT TO PLEX again."
    if code = -28 then return "plex.tv took too long to respond. Check your connection, then press CONNECT TO PLEX again."
    if code < 0 then return "Could not reach plex.tv (error " + code.ToStr() + "). Check your connection, then press CONNECT TO PLEX again."
    if code > 0 and (code < 200 or code > 299) then return "plex.tv returned an error (HTTP " + code.ToStr() + "). Try again in a moment."
    return "Could not reach plex.tv. Check your connection, then press CONNECT TO PLEX again."
end function

' The time a request may take now: 8 s, or what is left of the check's 12 s.
function NxSignInTimeLeft(send as Object) as Integer
    left = 12000 - send.elapsedMs()
    if left > 8000 then left = 8000
    return left
end function

' A request's timeout as Wait takes it: at least 1 ms, since Wait(0) on a
' Roku waits forever.
function NxSignInWaitMs(timeoutMs as Integer) as Integer
    if timeoutMs < 1 then return 1
    return timeoutMs
end function

' The real send: GETs through NxServerTransfer (HTTPS, or plain HTTP to a
' private address only). Its clock starts when it is made, at the check.
function NxSignInLiveSend() as Object
    return { clock: CreateObject("roTimespan"), fetch: NxSignInLiveFetch, elapsedMs: NxSignInLiveElapsed }
end function

function NxSignInLiveElapsed() as Integer
    return m.clock.TotalMilliseconds()
end function

function NxSignInLiveFetch(url as String, timeoutMs = 8000 as Integer) as Object
    xfer = NxServerTransfer(url, { "Accept": "application/json" })
    if xfer = invalid then return { code: 0, text: "" }
    port = CreateObject("roMessagePort")
    xfer.SetMessagePort(port)
    if not xfer.AsyncGetToString() then return { code: -1, text: "" }
    msg = Wait(NxSignInWaitMs(timeoutMs), port)
    if type(msg) <> "roUrlEvent" then
        xfer.AsyncCancel()
        return { code: -28, text: "" }
    end if
    return { code: msg.GetResponseCode(), text: msg.GetString() }
end function

' ── Quick Connect ───────────────────────────────────────────────────────────

' Polling as upstream's startJellyfinQuickConnect: every 2 s, up to 150 polls
' (5 minutes). A poll that fails is not an answer, so it waits on; past the
' last poll the code has expired. attempt counts from 1; approved is true,
' false or invalid. Plex's plex.tv/link code waits by the clock instead
' (NxPlexPinWait, below).
function NxSignInQuickConnectStep(attempt as Integer, approved as Dynamic) as String
    if attempt > 150 then return "expired"
    if NxSignInIsBool(approved) then
        if approved then return "approved"
    end if
    return "waiting"
end function

' ── The plex.tv/link code's wait (#240) ─────────────────────────────────────

' How long a plex.tv/link code is waited for, in seconds: as long as plex.tv
' keeps it (the PIN's expiresIn, 900 on 2026-11-09), where a count of 150
' polls gave up after 5 minutes. 300 when plex.tv doesn't say, and never more
' than 1,800, as the Apple TV's wait.
function NxPlexPinWaitSeconds(expiresIn as Dynamic) as Integer
    if not NxIsNumber(expiresIn) then return 300
    if expiresIn <= 0 then return 300
    if expiresIn > 1800 then return 1800
    return Int(expiresIn)
end function

' One poll's answer, `elapsed` seconds after the code went up: `got` is
' NxPlexCheckPin's, a token, "" while plex.tv still waits (or couldn't be
' reached: not an answer, so it waits on), or invalid when plex.tv says the
' PIN is gone (404, error 1020), which ends the wait at once. A token counts
' even on the last poll.
function NxPlexPinStep(elapsed as Integer, waitSeconds as Integer, got as Dynamic) as String
    if got = invalid then return "expired"
    if NxIsString(got) then
        if got <> "" then return "approved"
    end if
    if elapsed >= waitSeconds then return "expired"
    return "waiting"
end function

' Waits for the code to be entered at plex.tv/link: a poll every 2 s, as
' upstream does, until NxPlexPinStep says otherwise. `plex` is what the wait
' reads the PIN through (checkPin(id)) and `clock` what it waits on
' (seconds(), sleep(ms)), so the tests run it against a faked plex.tv and a
' faked clock. Returns { token, polls, elapsed }; token is "" when the code
' expired.
function NxPlexPinWait(pin as Object, plex as Object, clock as Object) as Object
    waitSeconds = NxPlexPinWaitSeconds(pin.expiresIn)
    polls = 0
    while true
        clock.sleep(2000)
        polls = polls + 1
        got = plex.checkPin(pin.id)
        elapsed = clock.seconds()
        action = NxPlexPinStep(elapsed, waitSeconds, got)
        if action = "approved" then return { token: got, polls: polls, elapsed: elapsed }
        if action = "expired" then return { token: "", polls: polls, elapsed: elapsed }
    end while
    return { token: "", polls: polls, elapsed: 0 }
end function

' ── Finishing a sign-in ─────────────────────────────────────────────────────

' What a Jellyfin or Emby sign-in's answer comes to: "signedIn", "refused"
' (the server said no) or "unreached". The sign-in is saved through
' saver.save(auth) only for real. A dry run (the sign-in tour, deploy.sh
' --tour) reports signedIn and saves nothing: saving deletes the Plex
' sign-in, and a sideloaded build shares its saved data with the store
' build signed with the same key.
function NxSignInFinish(dryRun as Boolean, auth as Dynamic, saver as Object) as String
    if auth = invalid then return "unreached"
    if type(auth) <> "roAssociativeArray" then return "refused"
    if not dryRun then saver.save(auth)
    return "signedIn"
end function

' The answer a dry run stands in for a sign-in it never asks for: asking
' would start a session for this TV on the server, and Jellyfin ends a
' device's earlier session when it signs in again.
function NxSignInDryRunAuth() as Object
    return { token: "", userId: "dry-run", serverId: "" }
end function

' ── Focus ───────────────────────────────────────────────────────────────────

' The control a screen starts on (upstream's defaultFocusID), so the remote
' always starts somewhere visible. s: { screen, auth, discovery, picked,
' users, typingName }: screen "picker", "find", "type" or "signin"; auth ""
' or "checking", "quick", "signing", "plex"; discovery "idle", "searching",
' "several" or "none"; picked true when a user tile was picked; users the
' server's public user count; help true while the "can't reach" screen is up.
function NxSignInDefaultFocus(s as Object) as String
    if s.auth = "quick" then return "usePassword"
    if s.auth = "checking" or s.auth = "signing" or s.auth = "plex" then return "cancel"
    ' The "can't reach" screen starts on TRY AGAIN.
    if NxSignInIsBool(s.help) then
        if s.help then return "tryAgain"
    end if
    if s.screen = "find" then
        if s.discovery = "several" then return "found-0"
        if s.discovery = "none" then return "type"
        return "find"
    end if
    if s.screen = "type" then return "address"
    if s.screen = "plexCreds" then return "plexEmail"
    if s.screen = "signin" then
        if s.picked then return "password"
        if s.users > 0 and not s.typingName then return "user-0"
        return "username"
    end if
    return "plex"
end function

' ── Copy ────────────────────────────────────────────────────────────────────

' Every fixed line these screens put up, upstream's SignInFlow.Copy and
' LANServerDiscovery.Copy, with the Roku named where they name the Apple TV.
' tests/SignInFlowTests.brs checks them for em dashes.
function NxSignInCopy() as Object
    return {
        screenTitle: "CONNECT YOUR SERVER",
        screenBody: "Nostalgex builds a retro channel guide from your own library. Connect Plex, Jellyfin, or Emby to get started.",
        connectPlex: "CONNECT TO PLEX",
        useEmailPassword: "USE EMAIL AND PASSWORD",
        plexEmailLabel: "EMAIL",
        useRokuEmail: "USE MY ROKU EMAIL",
        waitingForRoku: "WAITING FOR ROKU...",
        plexCredsNote: "If this account signs in to Plex with Google or Apple, it has no Plex password. Use CONNECT TO PLEX instead.",
        plexIncorrectPassword: "Incorrect email or password.",
        plexCredsUnreachable: "Could not reach plex.tv. Check your connection, then try again.",
        orConnectWith: "OR CONNECT WITH",
        findButton: "FIND MY SERVER",
        searching: "SEARCHING...",
        searchAgain: "SEARCH AGAIN",
        noneFound: "No server answered. Check the Roku and the server are on the same network, or type its address.",
        typeAddress: "TYPE AN ADDRESS",
        pickServer: "PICK YOUR SERVER",
        addressTitle: "SERVER ADDRESS",
        addressHint: "The address and port, like 192.168.1.10:8096",
        addressPlaceholder: "192.168.1.10:8096",
        connect: "CONNECT",
        pressToType: "Press to type",
        signInTo: "SIGN IN TO",
        whoIsWatching: "WHO'S WATCHING?",
        someoneElse: "SOMEONE ELSE",
        username: "USERNAME",
        password: "PASSWORD",
        signIn: "SIGN IN",
        useQuickConnect: "USE QUICK CONNECT",
        usePassword: "SIGN IN WITH A PASSWORD",
        back: "BACK",
        cancel: "CANCEL",
        quickConnectTitle: "APPROVE THIS TV IN JELLYFIN",
        quickConnectSteps: "On your phone or computer, open Jellyfin, then your profile, then Quick Connect, and enter this code.",
        waitingForApproval: "WAITING FOR APPROVAL",
        signingIn: "SIGNING IN",
        notAServer: "That address answered, but it isn't a Jellyfin or Emby server. Check the port (both use 8096 unless you changed it).",
        codeExpired: "The code expired. Press USE QUICK CONNECT for a new one, or sign in with your password.",
        plexCodeExpired: "The code expired. Press CONNECT TO PLEX for a new one.",
        plexNoServers: "Signed in, but no Plex Media Server was found on your account. Set up Plex on a computer or NAS (with media), make sure it's running, then try again.",
        plexCantList: "Signed in, but couldn't reach plex.tv to find your servers. Check your connection and try again.",
        quickConnectOff: "Quick Connect is off on this server. Turn it on in Jellyfin (Dashboard, then General), or sign in with your password.",
        quickConnectFailed: "Could not start Quick Connect. Check the server address, or sign in with your password.",
        quickConnectNotJellyfin: "That address answered, but it isn't Jellyfin. Check the address and port (Jellyfin uses 8096).",
        incorrectPassword: "Incorrect username or password.",
        plexGoTo: "GO TO plex.tv/link AND ENTER:",
        plexScan: "SCAN TO CONNECT",
        plexConnecting: "CONNECTING TO PLEX.TV",
        plexWaiting: "WAITING FOR AUTHORIZATION",
        plexFinding: "FINDING YOUR SERVERS"
    }
end function

' ── The "can't reach your server" screen ───────────────────────────────────
' Upstream's Views/ConnectHelp.swift, the words the Apple TV puts up where a
' single red line used to be, with "this Apple TV" changed to "this Roku". The
' same shape for every backend: a title, one lead line, numbered steps, a
' footer line that names the buttons, then TRY AGAIN (focused first) and BACK.
' Only the steps differ where the fix does: Plex is Remote Access and the
' network, Jellyfin and Emby are the address, the port and http or https.
'
' A problem is { kind, found, backend, reason, address }:
'   plexUnreachable (totalServers,  none of the servers on the account
'     ownedServers)                  answered: one of the three below, by the counts
'   plexServerUnreachable (found)  signed in, the servers on the account are
'                                  the viewer's, none answered
'   plexSharedUnreachable (found)  only servers shared by someone else, none answered
'   plexNoServer                   the account has no server
'   plexTVUnreachable              plex.tv's server list didn't come back
'   serverUnreachable              a Jellyfin or Emby address that didn't
'                                  answer: backend, reason (the line
'                                  NxSignInCheckMessage gives), address (what
'                                  was tried)

' Which Plex problem a set of servers that all stayed quiet is: the account's
' count of servers and how many of them are the viewer's own.
' ConnectHelp.plexProblem(totalServers:ownedServers:).
function NxConnectHelpPlexProblem(totalServers as Integer, ownedServers as Integer) as Object
    if totalServers = 0 then return { kind: "plexNoServer", found: 0 }
    if ownedServers = 0 then return { kind: "plexSharedUnreachable", found: totalServers }
    return { kind: "plexServerUnreachable", found: totalServers }
end function

' A made-up problem for the sign-in tour (tests/signin, ?help=NAME), so each
' version of the screen can be looked at without a server that is down:
' owned, owned3, shared, shared3, none, plextv, jellyfin, emby. invalid for
' any other name.
function NxConnectHelpFixture(name as String) as Dynamic
    if name = "owned" then return { kind: "plexUnreachable", totalServers: 1, ownedServers: 1 }
    if name = "owned3" then return { kind: "plexUnreachable", totalServers: 3, ownedServers: 1 }
    if name = "shared" then return { kind: "plexUnreachable", totalServers: 1, ownedServers: 0 }
    if name = "shared3" then return { kind: "plexUnreachable", totalServers: 3, ownedServers: 0 }
    if name = "none" then return { kind: "plexNoServer" }
    if name = "plextv" then return { kind: "plexTVUnreachable" }
    if name = "jellyfin" or name = "emby" then
        return { kind: "serverUnreachable", backend: name, reason: NxSignInCheckMessage("unreachable", -7, name), address: "192.168.1.10:8096" }
    end if
    return invalid
end function

function NxConnectHelpIsProblem(problem as Dynamic) as Boolean
    if type(problem) <> "roAssociativeArray" then return false
    if not NxIsString(problem.kind) then return false
    return problem.kind <> ""
end function

' Stamps a Plex problem with whether the viewer signed in just now (fresh) or
' is a returning one whose saved sign-in failed to load (a saved sign-in whose
' server was never reached, or whose plex.tv list didn't load). A server that
' has been reached before is not probed again, so its failure reads "Couldn't
' read the library", not this screen. The screen's BACK reads it:
' NxConnectHelpBackAction.
function NxConnectHelpMark(problem as Object, fresh as Boolean) as Object
    marked = {}
    for each key in problem
        marked[key] = problem[key]
    end for
    marked.fresh = fresh
    return marked
end function

' What BACK does on the "can't reach your Plex server" screen. "signOut" drops
' the sign-in just made: the first choices again, nothing signed in. "leave"
' touches nothing saved: a returning viewer's sign-in and saved library are
' never wiped by BACK, so it goes back to the screen the failed launch showed
' (OK tries again, * signs out, the remote's Back leaves the app). A problem
' with no mark (the password screen's own, the sign-in tour's) is fresh.
function NxConnectHelpBackAction(problem as Dynamic) as String
    ' Read through NxSignInIsBool: after the problem has been through a node field
    ' (ConnectView's `help`), type() says "roBoolean", not "Boolean".
    if type(problem) = "roAssociativeArray" and NxSignInIsBool(problem.fresh) then
        fresh = problem.fresh
        ' A boxed Boolean is unboxed, not compared with a plain one.
        if type(fresh) = "roBoolean" then fresh = fresh.GetBoolean()
        if fresh = false then return "leave"
    end if
    return "signOut"
end function

' Every fixed line the screen can show, as upstream's ConnectHelp.Copy.
function NxConnectHelpCopy() as Object
    return {
        tryAgain: "TRY AGAIN",
        plexTitle: "CAN'T REACH YOUR PLEX SERVER",
        plexSteps: [
            "Check that Plex Media Server is running.",
            "Put this Roku on the same network as the server.",
            "Not at home? Turn on Remote Access in Plex settings."
        ],
        ' Roku only, a fourth step after the Apple TV's three, for the viewer's own
        ' server: the Roku reads a Plex server over HTTPS (or plain HTTP on the home
        ' network, which is no use for a server that is not home), so a server whose
        ' Secure connections setting leaves it with no HTTPS address never counts as
        ' reachable here, however well it answers on an Apple TV. The old load error
        ' said this in its own words (LibraryTask).
        plexRokuStep: "Still stuck? In Plex settings, set Network, then Secure connections, to Preferred.",
        plexFooter: "Then press TRY AGAIN.",
        sharedTitle: "CAN'T REACH THE SHARED PLEX SERVER",
        sharedSteps: [
            "Ask the owner to check the server is running with Remote Access on.",
            "Check that this Roku is online."
        ],
        noServerTitle: "NO PLEX SERVER ON THIS ACCOUNT",
        noServerLead: "Nostalgex needs Plex Media Server running on a computer or NAS.",
        noServerSteps: [
            "Wrong account? Press BACK and sign in with the one your server uses.",
            "New server? Check it's running and signed in to this account."
        ],
        plexTVTitle: "CAN'T REACH PLEX.TV",
        plexTVLead: "Your server list didn't load.",
        plexTVSteps: [
            "Check that this Roku is online.",
            "Wait a minute. plex.tv may be busy."
        ],
        serverFooter: "Then press TRY AGAIN, or BACK to fix the address."
    }
end function

function NxConnectHelpPlexLead(found as Integer) as String
    if found = 1 then return "Plex found your server, but it didn't answer."
    return "Plex found " + found.ToStr() + " servers, but none answered."
end function

function NxConnectHelpSharedLead(found as Integer) as String
    if found = 1 then return "The server shared with you didn't answer."
    return "None of the " + found.ToStr() + " servers shared with you answered."
end function

function NxConnectHelpServerSteps(backend as String) as Object
    name = NxKindName(backend)
    return [
        "Check that " + name + " is running.",
        "Check the address and port. The usual port is 8096.",
        "Use http:// unless you set up HTTPS.",
        "Put this Roku on the same network as the server."
    ]
end function

' What the screen shows for a problem: { kind, title, lead, address, steps,
' footer }. address is "" except for Jellyfin and Emby, where it is the one
' that was tried. ConnectHelp.init(_:).
function NxConnectHelp(problem as Object) as Object
    c = NxConnectHelpCopy()
    kind = problem.kind
    ' A load that reached none of the servers on the account says only how many
    ' there are and how many are the viewer's own; which problem that is is
    ' decided here, as ConnectHelp.plexProblem does.
    if kind = "plexUnreachable" then
        return NxConnectHelp(NxConnectHelpPlexProblem(Int(NxNumberOr0(problem.totalServers)), Int(NxNumberOr0(problem.ownedServers))))
    end if
    found = Int(NxNumberOr0(problem.found))
    if kind = "plexSharedUnreachable" then
        return { kind: kind, title: c.sharedTitle, lead: NxConnectHelpSharedLead(found), address: "", steps: c.sharedSteps, footer: c.plexFooter }
    else if kind = "plexNoServer" then
        return { kind: kind, title: c.noServerTitle, lead: c.noServerLead, address: "", steps: c.noServerSteps, footer: c.plexFooter }
    else if kind = "plexTVUnreachable" then
        return { kind: kind, title: c.plexTVTitle, lead: c.plexTVLead, address: "", steps: c.plexTVSteps, footer: c.plexFooter }
    else if kind = "serverUnreachable" then
        backend = NxToStr(problem.backend)
        return {
            kind: kind, title: "CAN'T REACH YOUR " + UCase(NxKindName(backend)) + " SERVER",
            lead: NxToStr(problem.reason), address: NxToStr(problem.address),
            steps: NxConnectHelpServerSteps(backend), footer: c.serverFooter
        }
    end if
    steps = []
    steps.Append(c.plexSteps)
    steps.Push(c.plexRokuStep)
    return { kind: "plexServerUnreachable", title: c.plexTitle, lead: NxConnectHelpPlexLead(found), address: "", steps: steps, footer: c.plexFooter }
end function

function NxSignInConnectTitle(kind as String) as String
    return "CONNECT TO " + UCase(NxKindName(kind))
end function

function NxSignInFindIntro(kind as String) as String
    return "Nostalgex can look for your " + NxKindName(kind) + " server on this network. Or type its address."
end function

function NxSignInConnecting(label as String) as String
    return "CONNECTING TO " + UCase(label)
end function

function NxSignInSwitchedKind(kind as String) as String
    name = NxKindName(kind)
    return "That address is a " + name + " server, so this is a " + name + " sign-in."
end function

' ── Roku's Request for Information (getUserData) ────────────────────────────
' Roku's static analysis fails an authenticated app that never asks for the
' viewer's Roku account email during sign-in ("All authenticated channels must
' use the Request for Information (getUserData) API call to obtain a user's
' email address", RP 2.1 and RP 4.1). ConnectView sends the call through a
' ChannelStore node (context "signin", the email only); these two are the
' parts that run off a TV.

' The email a ChannelStore's userData holds, or "" when the viewer declined
' (userData is invalid), when it holds no email, or when what it holds can't
' be an address. The node is read with GetField; the associative array is
' what the tests pass.
function NxRfiEmail(userData as Dynamic) as String
    t = type(userData)
    email = invalid
    if t = "roSGNode" then
        email = userData.GetField("email")
    else if t = "roAssociativeArray" then
        email = userData.email
    end if
    if not NxIsString(email) then return ""
    email = email.Trim()
    at = Instr(1, email, "@")
    if at < 2 or at = Len(email) or Len(email) > 254 or Instr(1, email, " ") > 0 then return ""
    return email
end function

' The label of the button that asks Roku for the account email: its own text,
' or WAITING FOR ROKU... while the question is out. Roku can take anywhere
' from under a second to well over twenty to put its Sign in screen up, so the
' button says so rather than leaving the viewer guessing.
function NxRfiButtonLabel(waiting as Boolean) as String
    copy = NxSignInCopy()
    if waiting then return copy.waitingForRoku
    return copy.useRokuEmail
end function

' What the Plex EMAIL field starts with: whatever the viewer already typed,
' else the email Roku shared.
function NxRfiPrefill(typed as String, shared as String) as String
    if typed.Trim() <> "" then return typed
    return shared
end function

' What the EMAIL keyboard starts with. While the field holds only the address
' Roku shared, the keyboard opens empty, so what is typed (a person's, or a
' recorded sign-in script's) replaces it instead of being added to the end of
' it. Anything the viewer changed is kept as it is.
function NxRfiKeyboardStart(current as String, shared as String) as String
    if shared <> "" and current = shared then return ""
    return current
end function

' What EMAIL holds once the keyboard closes: what was typed, except that a
' keyboard closed with nothing typed leaves the address Roku shared in place.
function NxRfiKeyboardKeep(typed as String, current as String, shared as String) as String
    if typed.Trim() = "" and shared <> "" and current = shared then return current
    return typed
end function
