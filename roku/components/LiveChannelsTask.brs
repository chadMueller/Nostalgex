' Copyright (c) 2026 nostalgex-roku contributors, MIT License.

sub init()
    m.top.functionName = "fetchChannels"
end sub

' The live channels.json, then the live franchises.json (1.0.16), each one GET with a 12 second
' limit, in this task's thread: the guide never waits for it. The registry sections "livechannels"
' and "livefranchises" hold the time of the last try, the version and the ETag. The result is "new
' <version>" when either file is newer than the one in use, else the channels.json's answer.
sub fetchChannels()
    channels = fetchLive("channels")
    franchises = fetchLive("franchises")
    print "franchises: live copy "; franchises
    r = channels
    if Left(channels, 4) <> "new " and Left(franchises, 4) = "new " then r = franchises
    m.top.result = r
end sub

' One file: kind is "channels" or "franchises". Returns what happened as text.
function fetchLive(kind as String) as String
    url = NxLiveChannelsUrl()
    bundledPath = "pkg:/data/channels.json"
    section = "livechannels"
    if kind = "franchises" then
        url = NxLiveFranchisesUrl()
        bundledPath = "pkg:/data/franchises.json"
        section = "livefranchises"
    end if
    store = NxRegSection(section)
    now& = CreateObject("roDateTime").AsSeconds()
    bundled = NxLiveVersionOf(ReadAsciiFile(bundledPath))
    xfer = CreateObject("roUrlTransfer")
    port = CreateObject("roMessagePort")
    xfer.SetMessagePort(port)
    xfer.SetUrl(url)
    xfer.SetCertificatesFile("common:/certs/ca-bundle.crt")
    xfer.EnablePeerVerification(true)
    xfer.EnableHostVerification(true)
    xfer.EnableEncodings(true)
    xfer.AddHeader("Accept", "application/json")
    xfer.AddHeader("User-Agent", "Nostalgex/Roku " + kind)
    ' Conditional: the server answers 304 with no body while the file is the one already kept.
    etag = store.Read("etag")
    if etag <> "" then xfer.AddHeader("If-None-Match", etag)
    clock = CreateObject("roTimespan")
    if not xfer.AsyncGetToString() then
        store.Write("tried", now&.ToStr())
        store.Flush()
        return "failed: not started"
    end if
    msg = Wait(12000, port)
    if type(msg) <> "roUrlEvent" then
        xfer.AsyncCancel()
        store.Write("tried", now&.ToStr())
        store.Flush()
        return "failed: timeout"
    end if
    code = msg.GetResponseCode()
    print kind; ": the live file answered "; code; " in "; clock.TotalMilliseconds(); " ms"
    if code = 304 then
        store.Write("tried", now&.ToStr())
        store.Flush()
        return "unchanged"
    end if
    if code <> 200 then
        store.Write("tried", now&.ToStr())
        store.Flush()
        return "failed: HTTP " + code.ToStr()
    end if
    clock.Mark()
    previous = Val(store.Read("version")).ToStr().ToInt()
    if kind = "franchises" then
        res = NxLiveFranchisesStore(msg.GetString(), NxCacheRoot(), store, now&, bundled)
    else
        res = NxLiveChannelsStore(msg.GetString(), NxCacheRoot(), store, now&, bundled)
    end if
    print kind; ": checked and kept in "; clock.TotalMilliseconds(); " ms; memory "; CreateObject("roAppMemoryMonitor").GetMemoryLimitPercent(); "%"
    if res.stored and type(msg.GetResponseHeaders()) = "roAssociativeArray" then
        store.Write("etag", NxToStr(msg.GetResponseHeaders().etag))
        store.Flush()
    end if
    result = ""
    if res.stored and NxLiveChannelsIsNew(res.version, previous, bundled) then
        ' A copy newer than the one in use: the guide builds from it at a safe point (MainScene).
        result = "new " + res.version.ToStr()
    else if res.stored then
        result = "stored " + res.version.ToStr()
    else
        result = "rejected: " + res.reason
    end if
    if kind = "channels" then print "channels: live copy "; result
    return result
end function
