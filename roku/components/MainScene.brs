' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' Start-up: when this TV is already signed in, the saved guide goes up at
' once (LibraryTask, useCache) while sign-in is rechecked and the library is
' re-read in the background, as upstream shows its cached library first.
' Otherwise: sign in, pick the libraries when the account has more than one
' server (ServerPickerView), then load.

sub init()
    m.libraryBusy = false
    ' The guide on screen is the cold-boot seed's one channel (#155).
    m.seeded = false
    m.unfinished = false
    ' True from a sign-in made on this screen until the library first loads: the
    ' "can't reach" screen's BACK signs out only then (see showHelp).
    m.freshSignIn = false
    ' Where the "can't reach" screen came from: "signin", "library", or "" for
    ' ConnectView's own (the email and password sign-in's).
    m.helpSource = ""
    m.helpMessage = ""
    m.prompt = m.top.FindNode("prompt")
    m.hint = m.top.FindNode("hint")
    m.top.SetFocus(true)
    ' Upstream's LaunchGuard: a load the app didn't live to finish counts, and
    ' after two in a row the next launch asks before loading again.
    NxLoadRecordLaunch(NxLaunchGuardRegistry())
    if NxSignedInToLoad() and NxLoadShouldAsk(NxLaunchGuardRegistry()) then
        showUnfinished()
        return
    end if
    launchLoad()
end sub

' Whether a launch would go straight into a library load: a saved sign-in
' with servers to read and no pick owed, as launchLoad's own checks.
function NxSignedInToLoad() as Boolean
    return NxLaunchReadsLibrary(NxPlexRegistry(), NxSignedInKind(), NxPlexLoadToken())
end function

' upstream's UnfinishedLoadsView: LOADING DIDN'T FINISH, TRY AGAIN (OK) or
' START OVER (*), in place of a third load. As the error screen, OK retries.
sub showUnfinished()
    m.unfinished = true
    m.prompt.text = "LOADING DIDN'T FINISH" + Chr(10) + Chr(10) + "The last two times, Nostalgex closed before your library finished loading."
    m.hint.text = "Press OK to try again, or * to start over: sign in again or pick a different server."
    print "launch: two loads in a row didn't finish; asking before a third"
    launchComplete()
end sub

' The launch as it runs when nothing needs asking first, and TRY AGAIN.
sub launchLoad()
    reg = NxPlexRegistry()
    kind = NxSignedInKind()
    if kind <> "plex" then
        ' Jellyfin or Emby: no account service to recheck; a rejected token
        ' shows up as the library failing to load.
        if reg.Read("servers") <> "" then
            m.prompt.text = "Connecting to " + NxKindName(kind) + "…"
            ' A library pick still owed (#331) is asked for again first.
            if NxLaunchReadsLibrary(reg, kind, "") then
                startLibrary(true)
            else
                afterSignIn()
            end if
            m.mbCheck = CreateObject("roSGNode", "MediaBrowserSignInTask")
            m.mbCheck.action = "check"
            m.mbCheck.ObserveField("status", "onMbCheck")
            m.mbCheck.control = "run"
        else
            showConnect()
        end if
        return
    end if
    if NxPlexLoadToken() = "" then
        ' A sideload with a seed signs in from it (NxPlexSeedUrl), not from the connect screen.
        if NxPlexSeedUrl() <> "" then
            startSignIn()
            return
        end if
        showConnect()
        return
    end if
    ' With a server or library pick still owed, nothing loads yet: the sign-in's
    ' "ready" shows the server picker, or asks for the libraries (onSignInState).
    if NxLaunchReadsLibrary(reg, kind, NxPlexLoadToken()) then startLibrary(true)
    startSignIn()
end sub

' The saved Jellyfin or Emby sign-in was refused: back to CONNECT YOUR
' LIBRARY, with the reason.
sub onMbCheck()
    if m.mbCheck = invalid or m.mbCheck.status <> "rejected" then return
    message = m.mbCheck.message
    signOut()
    if m.connect <> invalid then m.connect.notice = message
end sub

' CONNECT YOUR SERVER (ConnectView): Plex, Jellyfin or Emby, for a TV that
' isn't signed in. A login dialog for the launch beacons. Plex's plex.tv/link
' code shows there too (plexState, plexCode), as on the Apple TV.
sub showConnect()
    if m.connect <> invalid then return
    m.prompt.text = ""
    m.hint.text = ""
    m.connect = CreateObject("roSGNode", "ConnectView")
    m.connect.ObserveField("done", "onConnectDone")
    m.connect.ObserveField("plexCancel", "onPlexCancel")
    m.top.AppendChild(m.connect)
    m.connect.SetFocus(true)
    signInShown()
end sub

sub closeConnect()
    m.helpSource = ""
    if m.connect = invalid then return
    m.top.RemoveChild(m.connect)
    m.connect = invalid
    m.top.SetFocus(true)
end sub

' True when a task reported a problem for the "can't reach your server"
' screen: an associative array with its kind.
function hasProblem(problem as Dynamic) as Boolean
    if type(problem) <> "roAssociativeArray" then return false
    return NxToStr(problem.kind) <> ""
end function

' The "can't reach your server" screen (ConnectView's help field) over the
' connect screen, for a Plex sign-in or load that found no server it could
' use. source is what TRY AGAIN runs again: the sign-in's search for servers,
' or the library load. message is what the launch showed before this screen
' (the error line), which a returning viewer's BACK goes back to.
sub showHelp(problem as Object, source as String, message as String)
    if m.connect = invalid then return
    m.helpSource = source
    m.helpMessage = message
    m.prompt.text = ""
    m.hint.text = ""
    ' BACK signs out only a sign-in made just now, never a saved one that
    ' failed to load (signing out a returning viewer wipes their sign-in and
    ' saved library).
    m.connect.help = NxConnectHelpMark(problem, m.freshSignIn)
end sub

' BACK on the screen, for a returning viewer: nothing is signed out or
' cleared. The failed launch's own screen is back, as before the help screen
' existed: OK tries again, * signs out, the remote's Back leaves the app.
sub leaveHelp()
    source = m.helpSource
    message = m.helpMessage
    print "connect: BACK on the can't-reach screen; keeping the saved sign-in"
    closeConnect()
    m.prompt.text = message
    if source = "library" then
        m.hint.text = "Press OK to try again, or * to sign out of " + NxKindName(NxSignedInKind()) + " on this TV."
    else
        m.hint.text = signOutHint()
    end if
    launchComplete()
end sub

' TRY AGAIN. The library load runs again with the saved sign-in; the sign-in's
' search runs again from the token it already holds, so no new code at
' plex.tv/link (and no code on screen: ConnectView shows FINDING YOUR SERVERS).
sub retryAfterHelp()
    if m.helpSource = "library" then
        print "connect: TRY AGAIN on the can't-reach screen; loading the library again"
        closeConnect()
        startLibrary(true)
        return
    end if
    print "connect: TRY AGAIN on the can't-reach screen; looking for servers again"
    ' The screen ConnectView put up itself is the email and password sign-in's,
    ' made on this screen just now: still a fresh sign-in, so BACK on whatever
    ' screen the search ends on signs it out, as the first step there says.
    if m.helpSource = "" then m.freshSignIn = true
    m.connect.plexCode = ""
    m.connect.plexState = "finding"
    startSignIn(true)
end sub

sub onConnectDone()
    if m.connect = invalid then return
    done = m.connect.done
    if done = "helpRetry" then
        retryAfterHelp()
        return
    end if
    if done = "helpBack" then
        ' BACK on the "can't reach" screen drops a sign-in made just now: the
        ' first choices again, nothing signed in.
        print "connect: BACK on the can't-reach screen; signing out"
        signOut()
        return
    end if
    if done = "helpLeave" then
        leaveHelp()
        return
    end if
    if done = "plex" then
        m.freshSignIn = true
        ' The code shows on the connect screen; it closes once signed in.
        m.connect.plexCode = ""
        m.connect.plexState = "connecting"
        startSignIn()
        return
    end if
    if done = "plexSignedIn" then
        m.freshSignIn = true
        ' ConnectView's own PlexSignInTask (mode "password") already saved
        ' the token and the servers; pick up exactly where the link code's
        ' "ready" status does, below.
        closeConnect()
        signInDone()
        m.signedInClock = CreateObject("roTimespan")
        m.prompt.text = "Connecting to Plex…"
        m.hint.text = signOutHint()
        if NxPlexRegistry().Read("needsPick") <> "" then
            showPicker()
        else if m.library = invalid then
            afterSignIn()
        end if
        return
    end if
    closeConnect()
    ' Signed in to Jellyfin or Emby: the first run's clock starts here, as it
    ' does once a Plex code is entered.
    signInDone()
    m.signedInClock = CreateObject("roTimespan")
    m.prompt.text = "Connecting to " + NxKindName(done) + "…"
    m.hint.text = ""
    afterSignIn()
end sub

' CANCEL on the Plex code: the connect screen is back on its first choices,
' and the sign-in waiting on plex.tv stops.
sub onPlexCancel()
    if m.signIn <> invalid then
        m.signIn.UnobserveField("status")
        m.signIn.UnobserveField("code")
        m.signIn.control = "stop"
        m.signIn = invalid
    end if
    if m.connect <> invalid then m.connect.plexState = ""
end sub

' afterHelp: this is TRY AGAIN on the "can't reach" screen (PlexSignInTask).
sub startSignIn(afterHelp = false as Boolean)
    m.prompt.text = "Connecting to Plex…"
    m.hint.text = ""
    m.signIn = CreateObject("roSGNode", "PlexSignInTask")
    m.signIn.afterHelp = afterHelp
    m.signIn.ObserveField("status", "onSignInState")
    ' The code is watched on its own, apart from the status.
    m.signIn.ObserveField("code", "onSignInCode")
    m.signIn.control = "run"
end sub

sub onSignInState()
    if m.signIn = invalid then return
    state = m.signIn.status
    if state = "checking" then
        m.prompt.text = "Checking your Plex sign-in…"
        m.hint.text = ""
    else if state = "code" then
        ' The saved sign-in was rejected: nothing saved stays on screen.
        dropGuide()
        m.codeShown = true
        m.freshSignIn = true
        m.prompt.text = ""
        m.hint.text = ""
        showConnect()
        if m.connect = invalid then return
        m.connect.plexCode = m.signIn.code
        m.connect.plexState = "code"
        signInShown()
    else if state = "discovering" then
        if m.connect <> invalid then m.connect.plexState = "finding"
        m.prompt.text = "Signed in as " + m.signIn.account + ". Finding your Plex servers…"
        m.hint.text = ""
        ' The first run's clock, after a code was entered on a phone (a first
        ' launch or a sign-out): the maintainer's bar is the guide up within
        ' 2 minutes of signing in.
        if m.codeShown = true then
            m.codeShown = false
            m.signedInClock = CreateObject("roTimespan")
        end if
        signInDone()
    else if state = "ready" then
        closeConnect()
        m.prompt.text = m.signIn.message
        m.hint.text = signOutHint()
        if NxPlexRegistry().Read("needsPick") <> "" then
            showPicker()
        else if m.library = invalid then
            afterSignIn()
        end if
    else if state = "error" and hasProblem(m.signIn.problem) and m.guide = invalid then
        ' Signed in, but plex.tv listed no server or didn't answer: the "can't
        ' reach your server" screen, with TRY AGAIN. At a launch (a saved
        ' sign-in with no servers) the connect screen is not up yet.
        problem = m.signIn.problem
        message = m.signIn.message
        ' A sign-in made just now is done with; a saved one stays as it is, so
        ' OK on the screen BACK returns to tries it again.
        if m.freshSignIn then
            onPlexCancel()
        else if m.connect <> invalid then
            ' A saved sign-in's task stays (OK on the failed launch's screen tries it
            ' again), but the connect screen's search is over: without this a second
            ' TRY AGAIN would set "finding" again, which changes nothing, and the
            ' screen would show no sign of the search.
            m.connect.plexState = ""
        end if
        showConnect()
        showHelp(problem, "signin", message)
        launchComplete()
    else if state = "error" and m.connect <> invalid then
        ' From the Plex code: back to the first choices with the reason in
        ' red, as upstream; CONNECT TO PLEX tries again.
        message = m.signIn.message
        onPlexCancel()
        m.connect.notice = message
    else if state = "error" then
        ' A saved guide stays up through a network blip.
        m.prompt.text = m.signIn.message
        m.hint.text = signOutHint()
        launchComplete()
    end if
end sub

sub showPicker()
    if m.picker <> invalid then return
    servers = ParseJson(NxPlexRegistry().Read("servers"))
    if type(servers) <> "roArray" then servers = []
    list = []
    for each s in servers
        list.Push({ name: NxToStr(s.name), machineIdentifier: NxToStr(s.machineIdentifier), owned: NxTruthy(s.owned) })
    end for
    m.pickerClock = CreateObject("roTimespan")
    m.picker = CreateObject("roSGNode", "ServerPickerView")
    m.picker.ObserveField("choices", "onPicked")
    m.top.AppendChild(m.picker)
    m.picker.servers = list
    launchComplete()
end sub

' The choices are saved as Settings saves them, and only the servers picked
' are then checked and read.
sub onPicked()
    if m.picker = invalid then return
    reg = NxPlexRegistry()
    reg.Write("serverChoices", FormatJson(m.picker.choices))
    reg.Delete("needsPick")
    reg.Flush()
    closePicker()
    print "library: libraries picked after "; m.pickerClock.TotalMilliseconds(); " ms at the picker; the sign-in clock starts again here"
    if m.signedInClock <> invalid then m.signedInClock = CreateObject("roTimespan")
    m.prompt.text = "Connecting to your servers…"
    afterSignIn()
end sub

' Signed in, servers chosen: before the first scan, the library sections on
' them are asked for (LibrarySectionsTask), and when there is more than one
' the viewer picks which to read (LibraryPickerView, I-092). Never blocks the
' load: with nothing listed, or one section, the scan starts as before.
sub afterSignIn()
    if m.sectionsTask <> invalid or m.libPicker <> invalid then return
    m.prompt.text = "Finding your libraries…"
    m.sectionsTask = CreateObject("roSGNode", "LibraryTask")
    m.sectionsTask.mode = "sections"
    m.sectionsTask.ObserveField("status", "onSections")
    m.sectionsTask.control = "run"
end sub

sub onSections()
    if m.sectionsTask = invalid then return
    if m.sectionsTask.status <> "done" then return
    sections = m.sectionsTask.sections
    m.sectionsTask = invalid
    NxSaveSections(NxPlexRegistry(), sections)
    if NxPickerWanted(sections) then
        m.libPickerClock = CreateObject("roTimespan")
        m.libPicker = CreateObject("roSGNode", "LibraryPickerView")
        m.libPicker.ObserveField("choices", "onLibrariesPicked")
        m.top.AppendChild(m.libPicker)
        m.libPicker.sections = sections
        launchComplete()
    else
        print "library: "; sections.Count(); " library section(s), no picker"
        NxLibraryPickSettled(NxPlexRegistry())
        startLibrary(true)
    end if
end sub

' What was turned off, and the hidden Jellyfin libraries turned on, are saved as
' Settings saves them, and only what is left on is then read.
sub onLibrariesPicked()
    if m.libPicker = invalid then return
    choices = m.libPicker.choices
    NxSaveDeselectedSections(NxPlexRegistry(), choices.off)
    NxSaveIncludedHiddenSections(NxPlexRegistry(), choices.included)
    pickedAt& = CreateObject("roDateTime").AsSeconds()
    NxNoteLibraryChoiceChanged(NxPlexRegistry(), pickedAt&)
    NxLibraryPickSettled(NxPlexRegistry())
    print "library: libraries picked after "; m.libPickerClock.TotalMilliseconds(); " ms at the library picker, "; choices.off.Count(); " turned off, "; choices.included.Count(); " hidden turned on"
    closeLibPicker()
    if m.signedInClock <> invalid then m.signedInClock = CreateObject("roTimespan")
    m.prompt.text = "Connecting to your servers…"
    startLibrary(true)
end sub

sub closeLibPicker()
    if m.sectionsTask <> invalid then
        m.sectionsTask.UnobserveField("status")
        m.sectionsTask.control = "stop"
        m.sectionsTask = invalid
    end if
    if m.libPicker = invalid then return
    m.top.RemoveChild(m.libPicker)
    m.libPicker = invalid
    m.top.SetFocus(true)
end sub

sub closePicker()
    if m.picker = invalid then return
    m.top.RemoveChild(m.picker)
    m.picker = invalid
    m.top.SetFocus(true)
end sub

sub onSignInCode()
    if m.signIn = invalid then return
    if m.signIn.status = "code" and m.connect <> invalid then m.connect.plexCode = m.signIn.code
end sub

' Roku certification times each launch to the AppLaunchComplete beacon, sent
' once, when the guide or an error that OK retries is first on screen. A
' plex.tv/link sign-in before that is a login dialog: AppDialogInitiate when
' its code shows, AppDialogComplete when sign-in finishes, so the time spent
' at a phone isn't counted as launch time.
sub signInShown()
    if m.launched = true or m.inSignIn = true then return
    m.inSignIn = true
    m.top.signalBeacon("AppDialogInitiate")
end sub

sub signInDone()
    if m.inSignIn <> true then return
    m.inSignIn = false
    m.top.signalBeacon("AppDialogComplete")
end sub

sub launchComplete()
    if m.launched = true then return
    signInDone()
    m.launched = true
    m.top.signalBeacon("AppLaunchComplete")
end sub

sub startLibrary(useCache = false as Boolean, rebuild = false as Boolean, rescan = false as Boolean)
    releaseLibrary()
    if NxLoadTracked(m.guide <> invalid) then NxLoadStarted(NxLaunchGuardRegistry())
    m.library = CreateObject("roSGNode", "LibraryTask")
    m.library.ObserveField("bundleBuilt", "onBundleBuilt")
    m.library.ObserveField("matchCounts", "onMatchCounts")
    m.library.useCache = useCache
    m.library.rebuild = rebuild
    m.library.rescan = rescan
    m.library.ObserveField("refreshed", "onLibraryRefreshed")
    m.library.ObserveField("loadInfo", "onLoadInfo")
    setLibraryBusy(true)
    m.library.ObserveField("phase", "onLibraryPhase")
    m.library.ObserveField("status", "onLibraryStatus")
    m.library.ObserveField("scanning", "onScanning")
    m.library.control = "run"
end sub

' The stall watch over a server's scan (source/util/LoadStall.brs), as
' upstream's withLibraryLoadStallWatch: every 2 s while it runs, the scan's
' progress fields and answers count, compared with the last look (a long
' gap between looks is the app paused, and doesn't count). Quiet
' for 60 s, the loading screen offers STOP WAITING; for 210 s, the scan is
' stopped. A background refresh, under the guide, says nothing and is only
' stopped.
sub onScanning()
    if m.library = invalid then return
    if not m.library.scanning then
        stopStallWatch()
        return
    end if
    if m.stallTimer = invalid then
        m.stallTimer = CreateObject("roSGNode", "Timer")
        m.stallTimer.duration = 2
        m.stallTimer.repeat = true
        m.stallTimer.ObserveField("fire", "onStallTick")
    end if
    m.stallClock = CreateObject("roTimespan")
    m.stall = NxStallStart(stallSample(), 0)
    m.stallTimer.control = "start"
end sub

function stallSample() as String
    t = m.library
    return t.phase + "|" + t.progress + "|" + t.bar.ToStr() + "|" + t.barCaption + "|" + t.scanAnswers.ToStr()
end function

sub onStallTick()
    if m.library = invalid or not m.library.scanning or m.stall = invalid then
        stopStallWatch()
        return
    end if
    now = m.stallClock.TotalMilliseconds()
    paused = NxStallSkipPause(m.stall, now)
    if paused > 0 then print "library: the app was paused for "; paused \ 1000; " s (the screensaver?); not counted as quiet"
    verdict = NxStallVerdict(m.stall, stallSample(), now)
    if m.loading <> invalid then m.loading.stalling = verdict <> "progressing"
    if verdict = "stalled" then
        print "library: no scan progress for "; NxStallStopAfterMs() \ 1000; " s, abandoning this scan"
        stopWaiting("stall")
    end if
end sub

' Ends the scan running, with what it has read (LibraryTask.stopWaiting).
sub stopWaiting(reason as String)
    if m.library = invalid or not m.library.scanning then return
    if m.library.stopWaiting <> "" then return
    m.library.stopWaiting = reason
    stopStallWatch()
end sub

sub stopStallWatch()
    if m.stallTimer <> invalid then m.stallTimer.control = "stop"
    m.stall = invalid
    if m.loading <> invalid then m.loading.stalling = false
end sub

' The progress screen (LoadingView) goes up once the load is under way and
' there is no guide to show; the saved guide, when there is one, comes first.
sub onLibraryPhase()
    if m.library = invalid then return
    if m.guide <> invalid or m.loading <> invalid or m.library.phase = "" then return
    m.loading = CreateObject("roSGNode", "LoadingView")
    m.loading.scanHeadline = NxScanHeadline(NxSignedInKind())
    m.loading.serverName = NxKindName(NxSignedInKind())
    m.top.AppendChild(m.loading)
    m.loading.task = m.library
end sub

sub closeLoading()
    if m.loading = invalid then return
    m.top.RemoveChild(m.loading)
    m.loading = invalid
end sub

sub onLibraryStatus()
    if m.library = invalid then return
    status = m.library.status
    if status = "error" then
        NxLoadEnded(NxLaunchGuardRegistry())
        setLibraryBusy(false)
        ' A seed's channel isn't a guide to keep: the load was a first one,
        ' and its error is what to show.
        if m.guide <> invalid and not m.seeded then
            ' A switch left the guide with no rows: the reason goes in its block.
            m.guide.loadError = NxLoadErrorText(m.library.message)
            return
        end if
        if m.seeded then removeSeedGuide()
        closeLoading()
        m.signedInClock = invalid
        if hasProblem(m.library.problem) then
            ' No server it could use answered: the "can't reach your server" screen.
            showConnect()
            showHelp(m.library.problem, "library", m.library.message)
            launchComplete()
            return
        end if
        m.prompt.text = m.library.message
        m.hint.text = "Press OK to try again, or * to sign out of " + NxKindName(NxSignedInKind()) + " on this TV."
        launchComplete()
    else if status = "ready" then
        ' Read once: each read copies the whole guide out of the task.
        g = m.library.guide
        seed = NxTruthy(g.seed)
        ' The library loaded: a later failure is a returning viewer's. The cold-boot
        ' seed also reports ready, before any server is asked, and TRY AGAIN shows
        ' it while the load runs again: that proves nothing, so a sign-in made just
        ' now stays fresh until the real guide arrives.
        if not seed then m.freshSignIn = false
        ' A launch deep link names a channel the seed's one channel likely
        ' isn't, and the seed's guide would take the link: it waits for the
        ' real guide behind the loading screen, as before the seed.
        if seed and m.guide = invalid and m.pendingLink <> invalid then
            print "library: a deep link is waiting; not playing the saved channel"
            return
        end if
        ' A saved guide shown first proves nothing about the full load, which
        ' goes on behind it uncounted (onLibraryRefreshed ends it). The seed
        ' is no guide: its load is a first one, and stays counted until the
        ' guide it builds goes up.
        if not seed then NxLoadEnded(NxLaunchGuardRegistry(), not m.library.fromCache)
        closeLoading()
        m.prompt.text = ""
        m.hint.text = ""
        m.top.FindNode("title").visible = false
        first = m.guide = invalid
        if first and m.signedInClock <> invalid then
            print "library: guide on screen "; m.signedInClock.TotalMilliseconds(); " ms after sign-in"
            m.signedInClock = invalid
        end if
        if first then
            m.guide = CreateObject("roSGNode", "GuideView")
            m.guide.ObserveField("action", "onGuideAction")
            m.guide.ObserveField("bundleRequest", "onBundleRequest")
            m.guide.ObserveField("reschedule", "onScheduleTimer")
            m.guide.ObserveField("rescanRequest", "onRescanRequest")
            m.guide.ObserveField("seedEnded", "onSeedEnded")
            m.guide.libraryBusy = m.libraryBusy
            if m.library <> invalid and m.library.loadInfo <> invalid then m.guide.loadInfo = m.library.loadInfo
            if m.library <> invalid and m.library.matchCounts <> invalid then m.guide.matchCounts = m.library.matchCounts
            if m.pendingLink <> invalid then m.guide.deepLink = m.pendingLink
            m.pendingLink = invalid
            if m.resumeId <> invalid then m.guide.resumeId = m.resumeId
            m.resumeId = invalid
            m.top.AppendChild(m.guide)
        end if
        m.guide.guide = g
        ' A link that waited behind the seed's guide goes to the full one (#203).
        if not first and m.seeded and not seed and m.pendingLink <> invalid then
            print "deep link: the full guide is up; applying the link that waited"
            m.guide.deepLink = m.pendingLink
            m.pendingLink = invalid
        end if
        m.seeded = seed
        m.seedChannels = invalid
        if seed then m.seedChannels = g.channels
        if first then m.guide.SetFocus(true)
        launchComplete()
        if m.scheduleTimer = invalid then
            m.scheduleTimer = CreateObject("roSGNode", "Timer")
            m.scheduleTimer.duration = 30
            m.scheduleTimer.repeat = true
            m.scheduleTimer.ObserveField("fire", "onScheduleTimer")
            m.scheduleTimer.control = "start"
        end if
        startDailyRefresh()
        ' The live channels.json, once per launch, behind a guide that is up (N-074).
        if first and NxLiveChannelsDue(NxRegSection("livechannels"), CreateObject("roDateTime").AsSeconds()) then fetchLiveChannels()
    end if
end sub

' A newer channels.json from nostalgex.app into the cache, in its own task with
' its own time limit. Nothing on screen changes: a guide build reads the cache,
' so a copy that arrives now is applied at the next build, not to what is
' playing (source/util/LiveChannels.brs).
sub fetchLiveChannels()
    if m.liveChannels <> invalid and m.liveChannels.state = "run" then return
    m.liveChannels = CreateObject("roSGNode", "LiveChannelsTask")
    m.liveChannels.ObserveField("result", "onLiveChannels")
    m.liveChannels.control = "run"
end sub

' The live channels.json answered. A copy newer than the one in use waits for a safe moment and then the
' channels are built from the saved library, no server read: never while a channel is on full screen or
' Settings is open; at the next 15-minute check at the latest, or the next launch, which reads the cache.
sub onLiveChannels()
    r = m.liveChannels.result
    print "channels: live copy "; r
    if Left(r, 4) = "new " then
        m.liveChannelsPending = true
        applyLiveChannels()
    end if
end sub

sub applyLiveChannels()
    if m.liveChannelsPending <> true then return
    if m.guide = invalid or m.libraryBusy = true or m.seeded = true then return
    if not m.guide.callFunc("onGuideScreen", invalid) then return
    m.liveChannelsPending = false
    if m.library <> invalid then
        pct = NxMemPercentSafe()
        if not NxLiveRebuildNow(m.library.titleCount, pct, NxMemLimitKB()) then
            print "channels: a newer channels.json is cached; this library ("; m.library.titleCount; " titles, memory "; pct; "% of "; NxMemLimitKB(); " KB) is too big to rebuild behind the guide now, so the next launch uses it"
            return
        end if
    end if
    print "channels: a newer channels.json is cached; building the channels from the saved library"
    startLibrary(true, true)
end sub

' The seed's last airing ended before the library finished loading (#155):
' the loading screen comes back, as it is on a launch with nothing saved, and
' the guide goes up when the load ends.
sub onSeedEnded()
    if not m.seeded then return
    print "library: the saved channel ran out before the library finished; back to the loading screen"
    removeSeedGuide()
    onLibraryPhase()
end sub

' Takes the seed's guide down, leaving the library task running.
sub removeSeedGuide()
    m.top.RemoveChild(m.guide)
    m.guide = invalid
    m.seeded = false
    m.top.FindNode("title").visible = true
    m.top.SetFocus(true)
end sub

' The 15-minute check behind a TV left on (#67, source/util/DailyRefresh.brs).
sub startDailyRefresh()
    if m.dailyTimer <> invalid then return
    m.lastLibraryCheck = 0
    m.dailyTimer = CreateObject("roSGNode", "Timer")
    m.dailyTimer.duration = NxDailyRefreshCheckSec()
    m.dailyTimer.repeat = true
    m.dailyTimer.ObserveField("fire", "onDailyTick")
    m.dailyTimer.control = "start"
end sub

' The last load is the one RESCAN LIBRARY's row reports (NxLibraryHeld);
' none yet counts as now, as upstream sets lastLoadAtUnix when it's 0. Not
' while a load already runs, nor without a guide (signed out).
sub onDailyTick()
    if m.guide = invalid or m.libraryBusy = true then return
    now& = CreateObject("roDateTime").AsSeconds()
    ' A TV left on asks for the live channels.json again, at most once an hour (NxLiveChannelsIntervalSec).
    if NxLiveChannelsDue(NxRegSection("livechannels"), now&) then fetchLiveChannels()
    applyLiveChannels()
    last& = now&
    held = NxLibraryHeld()
    if held <> invalid then last& = held.at
    if not NxDailyRefreshDue(now&, last&, m.lastLibraryCheck) then return
    m.lastLibraryCheck = now&
    print "library: "; (now& - last&) \ 3600; " h since the last load; reading the library again behind the guide"
    startLibrary(true)
end sub

' A deep link goes to the guide, or waits for it while sign-in or the
' library load runs, or while the seed's one-channel guide is up and the link
' names another channel (#203, NxDeepLinkWaits).
sub onDeepLink()
    ' A link that wakes the app is a chance to ask for a newer channels.json too (at most hourly).
    if m.guide <> invalid and NxLiveChannelsDue(NxRegSection("livechannels"), CreateObject("roDateTime").AsSeconds()) then fetchLiveChannels()
    link = m.top.deepLink
    if m.guide <> invalid and NxDeepLinkWaits(m.seeded, m.seedChannels, link) then
        print "deep link: waiting for the full guide; the saved channel's guide hasn't the channel"
        m.pendingLink = link
    else if m.guide <> invalid then
        m.guide.deepLink = link
    else
        m.pendingLink = link
    end if
end sub

' A package switched in Settings: the running library task builds for it
' behind Settings and says when (LibraryTask.bundleRequest).
sub onBundleRequest()
    if m.guide = invalid then return
    ' A task that has ended (a refresh that failed outright) would never answer.
    if m.library = invalid or m.library.state <> "run" then
        print "library: package change needs a full rebuild: no library task running"
        m.guide.bundleBuilt = "rebuild"
        return
    end if
    m.library.bundleRequest = true
end sub

sub onBundleBuilt()
    if m.guide <> invalid and m.library <> invalid then m.guide.bundleBuilt = m.library.bundleBuilt
end sub

' Each channel's matching titles, for Settings' WHY ARE SOME CHANNELS MISSING?
sub onMatchCounts()
    if m.guide <> invalid and m.library <> invalid then m.guide.matchCounts = m.library.matchCounts
end sub

sub onScheduleTimer()
    if m.library <> invalid then m.library.reschedule = true
end sub

' Stops the library task and stops listening to it: a task told to stop can
' still report once more, and its handlers read m.library.
sub releaseLibrary()
    ' A load still running is over: it saves nothing and shows nothing more
    ' (source/util/LoadEpoch.brs), whether sign-out, a switch or a new load ends it.
    NxLoadEpochBump()
    if m.library = invalid then return
    m.library.UnobserveField("bundleBuilt")
    m.library.UnobserveField("matchCounts")
    m.library.UnobserveField("phase")
    m.library.UnobserveField("status")
    m.library.UnobserveField("scanning")
    m.library.UnobserveField("refreshed")
    m.library.UnobserveField("loadInfo")
    stopStallWatch()
    m.library.control = "stop"
    m.library = invalid
    m.libraryBusy = false
    ' The app saw this load end, so it isn't one that closed the app; a load
    ' stopped part way proves nothing about whether one can finish, so the
    ' count stays (a rejected Plex sign-in at launch drops it, for one).
    NxLoadEnded(NxLaunchGuardRegistry(), false)
end sub

sub dropGuide()
    releaseLibrary()
    closeLoading()
    m.seeded = false
    if m.guide <> invalid then
        m.top.RemoveChild(m.guide)
        m.guide = invalid
    end if
    m.top.FindNode("title").visible = true
    m.top.SetFocus(true)
end sub

' RESCAN LIBRARY (upstream's rescanLibrary): every server read again behind
' the guide, as the launch refresh is, and the guide swaps only if the pools
' changed. Not while a load is still running, as upstream's row does nothing
' while it says Updating.
sub onRescanRequest()
    if m.libraryBusy = true or m.guide = invalid then return
    print "library: rescan asked for in Settings"
    startLibrary(true, false, true)
end sub

sub onLibraryRefreshed()
    NxLoadEnded(NxLaunchGuardRegistry())
    setLibraryBusy(false)
    ' The load is done: GUIDE READY: n TITLES in the guide's header.
    ' Not after a read that was cut short or could not finish: that says nothing.
    if m.guide <> invalid and m.library <> invalid and not m.library.incomplete then
        m.guide.readyMissing = m.library.missing
        m.guide.readyTitles = m.library.titleCount
    end if
end sub

' How far the scan has read, for the loading block in the guide area.
sub onLoadInfo()
    if m.guide <> invalid and m.library <> invalid then m.guide.loadInfo = m.library.loadInfo
end sub

' Whether a library load is running, for the RESCAN LIBRARY row.
sub setLibraryBusy(busy as Boolean)
    m.libraryBusy = busy
    if m.guide <> invalid then m.guide.libraryBusy = busy
end sub

sub onGuideAction()
    if m.guide = invalid then return
    action = m.guide.action
    if action = "rebuild" then
        ' The guide stays where it is and says CHANNEL GUIDE IS CHANGING in its
        ' own empty area, with how far the new library has been read; the
        ' rebuilt guide opens on the same channel (enterChanging keeps it).
        m.guide.callFunc("enterChanging", invalid)
        startLibrary(true, true)
        return
    end if
    m.resumeId = m.guide.callFunc("tunedChannelId", invalid)
    dropGuide()
    if action = "signOut" then
        m.resumeId = ""
        signOut()
    end if
end sub

sub signOut()
    if m.signIn <> invalid then m.signIn.control = "stop"
    ' A launch check still running is for the sign-in going away: its late
    ' "rejected" must not sign out the next one.
    if m.mbCheck <> invalid then
        m.mbCheck.UnobserveField("status")
        m.mbCheck.control = "stop"
        m.mbCheck = invalid
    end if
    closePicker()
    closeLibPicker()
    dropGuide()
    closeConnect()
    NxPlexClearAuth()
    m.freshSignIn = false
    ' The saved library and the caches made from it go with the sign-in.
    NxClearAccountCaches()
    NxLoadEnded(NxLaunchGuardRegistry())
    m.unfinished = false
    m.prompt.text = ""
    m.hint.text = ""
    showConnect()
end sub

function signOutHint() as String
    return "Press * to sign out of " + NxKindName(NxSignedInKind()) + " on this TV."
end function

function onKeyEvent(key as String, press as Boolean) as Boolean
    if not press then return false
    ' START OVER on the loading screen, as upstream's, asks first: the first *
    ' arms it, a second signs out; OK or Back keeps loading.
    if m.loading <> invalid and m.loading.startOverArmed then
        if key = "options" then
            print "library: the viewer started over during the load"
            signOut()
        else if key = "OK" or key = "back" then
            m.loading.startOverArmed = false
        end if
        return true
    end if
    if key = "options" and m.loading <> invalid then
        m.loading.startOverArmed = true
        return true
    end if
    ' Sign out from the sign-in and error screens: stop any sign-in in
    ' progress and forget everything stored. With the guide up, * is the
    ' guide's own, and sign-out is in Settings, behind a second OK.
    if key = "options" and m.guide = invalid then
        signOut()
        return true
    end if
    ' TRY AGAIN on LOADING DIDN'T FINISH: the full allowance back, then the
    ' launch as usual.
    if key = "OK" and m.unfinished = true then
        m.unfinished = false
        NxLoadResetUnfinished(NxLaunchGuardRegistry())
        m.prompt.text = ""
        m.hint.text = ""
        launchLoad()
        return true
    end if
    if key = "OK" and m.signIn <> invalid and m.signIn.status = "error" then
        startSignIn()
        return true
    end if
    ' STOP WAITING, on a loading screen whose scan has gone quiet.
    if key = "OK" and m.loading <> invalid and m.loading.stalling then
        print "library: the viewer stopped waiting on the library scan"
        stopWaiting("viewer")
        return true
    end if
    if key = "OK" and m.library <> invalid and m.library.status = "error" then
        startLibrary(true)
        return true
    end if
    return false
end function
