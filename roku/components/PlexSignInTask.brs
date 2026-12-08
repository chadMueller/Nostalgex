' Copyright (c) 2026 nostalgex-roku contributors, MIT License.

sub init()
    m.top.functionName = "runSignIn"
end sub

sub runSignIn()
    if m.top.mode = "password" then
        runPasswordSignIn()
    else
        runLinkSignIn()
    end if
end sub

' On-device email and password, straight to plex.tv: Roku certification
' rule 2.2 requires a way to sign in without a second device, and Plex's
' own Roku app dropped a link-code-only sign-in at version 7.6.0/7.6.1 over
' this same rule. The link code (runLinkSignIn) stays as the other, easier
' way in; this is additional, not a replacement. m.top.password is cleared
' at once: only the token NxPlexSignInWithPassword's answer carries goes on
' to NxPlexSaveToken, through finishSignIn below, the same as the link
' code's token.
sub runPasswordSignIn()
    print "plex: password sign-in started"
    email = m.top.email
    pw = m.top.password
    m.top.password = ""
    m.top.status = "checking"
    result = NxPlexSignInWithPassword(email, pw)
    if result.status = "invalid" then
        fail(NxSignInCopy().plexIncorrectPassword)
        return
    end if
    if result.status <> "ok" or result.token = "" then
        fail(NxSignInCopy().plexCredsUnreachable)
        return
    end if
    ' Always a fresh sign-in: ConnectView only offers this screen before the
    ' TV is signed in, so a different account's caches are cleared, as a
    ' first sign-in's are.
    finishSignIn(result.token, invalid, true)
end sub

sub runLinkSignIn()
    print "plex: sign-in task started"
    ' A sideload's seed (nx_plex_seed_url): signed in from the page, no plex.tv, as a stand-in server is read.
    if NxPlexSeedUrl() <> "" and (NxPlexLoadToken() = "" or NxPlexDevSeeded()) then
        reg = NxPlexRegistry()
        if NxPlexDevSeeded() then
            m.top.account = reg.Read("devSeedAccount")
        else
            m.top.status = "checking"
            res = NxServerRequest("GET", NxPlexSeedUrl(), {}, "", 15000)
            name = NxPlexApplySeed(reg, res.json)
            if name = "" then
                fail("The sideload's seed at " + NxPlexSeedUrl() + " could not be read.")
                return
            end if
            if NxClaimAccountCaches("seed:" + name, true) then print "plex: cleared the saved library left by another account, or by none recorded"
            m.top.account = name
        end if
        m.top.message = "Signed in as " + m.top.account + "."
        m.top.status = "ready"
        print "plex: signed in from the sideload's seed; plex.tv is not asked"
        return
    end if
    token = NxPlexLoadToken()
    ' No saved sign-in: a first run, or the app deleted and installed again.
    fresh = token = ""
    rejected = false
    account = invalid
    if token <> "" then
        m.top.status = "checking"
        account = NxPlexAccount(token)
        if account = invalid then
            ' TRY AGAIN on the "can't reach" screen with plex.tv still down: the
            ' same screen, its plex.tv case, not CONNECT TO PLEX. A plain launch
            ' keeps its one error line (a saved guide stays up through a blip).
            if m.top.afterHelp then m.top.problem = { kind: "plexTVUnreachable" }
            fail("Can't reach plex.tv. Check the TV's internet connection, then press OK to try again.")
            return
        end if
        if type(account) <> "roAssociativeArray" then
            ' plex.tv rejected the saved token (revoked or expired): start over.
            NxPlexClearAuth()
            token = ""
            fresh = true
            rejected = true
        end if
    end if

    if token = "" then
        print "plex: requesting a link code"
        out = {}
        pin = NxPlexCreatePin(out)
        if pin = invalid then
            if rejected then
                ' At launch, after plex.tv refused the saved sign-in: MainScene's
                ' own screen, where OK tries again; CONNECT TO PLEX isn't there.
                fail("Can't reach plex.tv. Check the TV's internet connection, then press OK to try again.")
            else
                ' On the first screen (MainScene), where CONNECT TO PLEX is.
                fail(NxSignInPlexMessage(NxNumberOr0(out.code)))
            end if
            return
        end if
        m.top.code = pin.code
        m.top.status = "code"
        ' Poll every 2 s, as upstream does, for as long as plex.tv keeps the
        ' code (its expiresIn, 15 minutes; #240), not a count of polls. When
        ' that has passed, or at once when plex.tv says the PIN is gone, the
        ' code has expired: back to the first screen, where CONNECT TO PLEX
        ' makes a new one.
        print "plex: waiting up to "; NxPlexPinWaitSeconds(pin.expiresIn); " s for the code (plex.tv keeps it "; NxToStr(pin.expiresIn); " s)"
        timer = CreateObject("roTimespan")
        waited = NxPlexPinWait(pin, {
            checkPin: function(id as Dynamic) as Dynamic
                return NxPlexCheckPin(id)
            end function
        }, {
            timer: timer,
            seconds: function() as Integer
                return m.timer.TotalSeconds()
            end function,
            sleep: sub(ms as Integer)
                Sleep(ms)
            end sub
        })
        token = waited.token
        if token = "" then
            print "plex: the code expired after "; waited.elapsed; " s ("; waited.polls; " polls)"
            fail(NxSignInCopy().plexCodeExpired)
            return
        end if
    end if
    finishSignIn(token, account, fresh)
end sub

' The tail both sign-ins share once a token is in hand: save it, learn (or
' confirm) the account, clear another account's caches on a fresh sign-in,
' then the account's servers, saved or freshly listed.
sub finishSignIn(token as String, account as Dynamic, fresh as Boolean)
    NxPlexSaveToken(token)
    if type(account) <> "roAssociativeArray" then account = NxPlexAccount(token)
    ' Caches the deleted app left behind may be another account's library.
    if type(account) = "roAssociativeArray" and account.id <> "" then
        m.top.account = account.name
        if NxClaimAccountCaches(account.id, fresh) then print "plex: cleared the saved library left by another account, or by none recorded"
    else if fresh then
        NxClearAccountCaches()
        print "plex: cleared the saved library: couldn't tell whose it is"
    end if

    ' A TV that already has its servers keeps them: their addresses were
    ' checked when they were first used, and the Apple TV app doesn't probe
    ' again on later launches either.
    if NxPlexRegistry().Read("servers") <> "" then
        m.top.message = "Signed in as " + m.top.account + "."
        m.top.status = "ready"
        print "plex: signed in; using the saved servers"
        return
    end if

    m.top.status = "discovering"
    servers = NxPlexServers(token)
    if servers = invalid then
        m.top.problem = { kind: "plexTVUnreachable" }
        fail(NxSignInCopy().plexCantList)
        return
    end if
    if servers.Count() = 0 then
        m.top.problem = { kind: "plexNoServer" }
        fail(NxSignInCopy().plexNoServers)
        return
    end if

    ' Every server on the account, owned first, as upstream lists them. No
    ' address is checked here: only the servers picked go on to be checked,
    ' all at once (source/plex/ServerResolve.brs). The list goes in the
    ' registry, not on a node field, since it holds access tokens.
    found = []
    for each owned in [true, false]
        for each s in servers
            if s.owned = owned then found.Push({ name: s.name, machineIdentifier: s.machineIdentifier, owned: s.owned, accessToken: s.accessToken, uri: "", lanUri: "", checked: false })
        end for
    end for
    reg = NxPlexRegistry()
    reg.Write("servers", FormatJson(found))
    ' A new sign-in starts again: every library on, every hidden Jellyfin one off, and the
    ' old single hidden switch gone (I-092, N-016).
    NxResetLibraryChoices(reg, NxHiddenLibrariesRegistry())
    ' Owed until CHOOSE YOUR LIBRARIES is answered or isn't needed (#331).
    NxOweLibraryPick(reg)
    ' More than one: the viewer picks which first (MainScene, ServerPickerView).
    ' Kept until they do, so quitting at the picker brings it back.
    if found.Count() > 1 then reg.Write("needsPick", "1")
    reg.Flush()

    m.top.message = "Signed in as " + m.top.account + "."
    m.top.status = "ready"
    print "plex: signed in; servers on the account: "; found.Count()
end sub

sub fail(message as String)
    m.top.message = message
    m.top.status = "error"
    print "plex: "; message
end sub
