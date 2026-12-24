' Copyright (c) 2026 nostalgex-roku contributors, MIT License.

sub init()
    m.top.functionName = "stopTranscode"
end sub

sub stopTranscode()
    code = NxStopStream(m.top.stopUrl, m.top.serverIndex)
    print "player: stopped the previous transcode ("; code; ")"
    ' A restart for new subtitles: Plex decides again before the start (#382).
    if m.top.decisionUrl <> "" then
        s = NxStreamServer({ serverIndex: m.top.serverIndex })
        if s <> invalid then
            code = NxPlexVideoRequest(m.top.decisionUrl, NxToStr(s.accessToken), 15000)
            print "player: asked Plex to decide again ("; code; ")"
        end if
    end if
end sub
