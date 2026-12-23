' Turns a guide airing into something Roku's Video node can play, joined at
' `offsetSec` so the channel plays like live TV.
'
' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' Direct play when this TV decodes the file as stored (the lists below, then
' source/util/DirectPlay.brs asking the TV); otherwise Plex's HLS
' transcode, as upstream's web tuner falls back to (plex-tuner.html
' playCurrentItem). Upstream decides for a browser, this decides for a Roku,
' so the direct-play list differs; what airs when doesn't.
'
' Security: the token goes in a request header, never in the URL, so it can't
' leak through a logged URL. Video uses the server's home-network address when
' one answered as that server (private addresses only, see
' source/plex/ServerResolve.brs), else
' HTTPS with certificates checked. Nothing here
' reports playback back to Plex: that is SHOW NOW PLAYING and MARK WATCHED,
' off unless the viewer turns them on (source/guide/PlaybackReport.brs).

' Video nodes take headers through their own ifHttpAgent; a ContentNode's
' HttpHeaders field alone left this TV buffering with no request reaching Plex.
sub NxPlexApplyAuth(video as Object, token as String)
    video.SetCertificatesFile("common:/certs/ca-bundle.crt")
    video.SetHeaders({ "X-Plex-Token": token })
end sub

' Returns { content, stopUrl, route, rung } (stopUrl "" for direct play), or
' invalid. rung "auto" plays direct when it can; "server" and "capped" never
' do, "capped" being upstream's 1080p compatibility stream (NxFallbackNext).
function NxPlexStreamContent(b as Object, offsetSec as LongInteger, rung = "auto" as String) as Dynamic
    servers = ParseJson(NxPlexRegistry().Read("servers"))
    if type(servers) <> "roArray" or b.serverIndex = invalid then return invalid
    if b.serverIndex >= servers.Count() then return invalid
    s = servers[b.serverIndex]
    base = NxToStr(s.uri)
    if LCase(Left(base, 8)) <> "https://" then return invalid
    lan = NxToStr(s.lanUri)
    if lan <> "" and LCase(Left(lan, 7)) = "http://" then
        host = Mid(lan, 8)
        colon = Instr(1, host, ":")
        if colon > 0 then host = Left(host, colon - 1)
        if NxIsPrivateHost(host) then base = lan
    end if
    route = "HTTPS"
    if base <> NxToStr(s.uri) then route = "home network"
    if offsetSec < 0 then offsetSec = 0

    content = CreateObject("roSGNode", "ContentNode")
    content.title = b.line
    content.HttpCertificatesFile = "common:/certs/ca-bundle.crt"
    content.HttpHeaders = ["X-Plex-Token:" + NxToStr(s.accessToken)]

    container = LCase(NxToStr(b.container))
    vcodec = LCase(NxToStr(b.videoCodec))
    acodec = LCase(NxToStr(b.audioCodec))
    direct = NxTruthy(b.partKey)
    ' Upstream's direct-play containers. MKV goes through Plex too: joining an
    ' MKV mid-file made this TV crawl (13% buffered after a minute) on a link
    ' that moves ~300 Mbit/s, while Plex can remux it and start at the offset.
    direct = direct and NxHasValue(["mp4", "mov", "m4v"], container)
    direct = direct and NxHasValue(["h264", "hevc"], vcodec)
    direct = direct and NxHasValue(["aac", "ac3", "eac3", "mp3"], acodec)
    ' And only what this TV decodes, profile and channels included.
    if direct then direct = NxDeviceDecodes(b)
    ' STREAM QUALITY's remote ceiling: away from home, a file over it plays
    ' through the server, which can bring it down (NxSqDirectPlayAllowed).
    quality = NxSqCurrent()
    if direct then direct = NxSqDirectPlayAllowed("plex", quality, b.bitrate, NxSqIsLocalHost(NxUrlHost(base)))
    if rung <> "auto" then direct = false
    ' What the server stream asked Plex for, "auto" or "none"; invalid on a direct play.
    subtitles = invalid

    if direct then
        rung = "direct"
        stopUrl = ""
        content.url = base + NxToStr(b.partKey)
        content.streamFormat = "mp4"
        content.PlayStart = offsetSec
    else
        session = CreateObject("roDeviceInfo").GetRandomUUID()
        q = "path=" + NxUrlEncode("/library/metadata/" + NxToStr(b.ratingKey))
        q = q + "&mediaIndex=0&partIndex=0&protocol=hls&directStream=1&fastSeek=1"
        q = q + "&offset=" + offsetSec.ToStr()
        ' Plex's Roku profile re-encodes HEVC to H.264 unless told otherwise.
        ' On a TV that decodes HEVC, let it copy the video instead: no work on
        ' the server and the original picture.
        profile = "h264"
        if NxCanDecodeHevc() and rung <> "capped" then profile = "hevc"
        ' Text subtitles come as a WebVTT track the TV shows or hides, as
        ' upstream's tvOS app asks (subtitles=auto). Without the target, Plex
        ' burns in a file's default subtitles and re-encodes the video to do it.
        ' Plex offers the one track that this Plex account has selected for the
        ' file; image subtitles (PGS, VobSub) and ASS are still burned in. With
        ' SUBTITLES off the app asks for none (NxPlexSubtitlesParam).
        extra = "add-transcode-target(type=subtitleProfile&context=streaming&protocol=hls&container=webvtt&subtitleCodec=webvtt)"
        if profile = "hevc" then
            extra = extra + "+add-transcode-target-codec(type=videoProfile&context=streaming&protocol=hls&videoCodec=hevc)"
        end if
        ' Dolby audio the TV or its receiver decodes is copied, or made, as
        ' 5.1 (#68); else Plex sends stereo.
        info = CreateObject("roDeviceInfo")
        ac3 = NxDecodeAnswer(info.CanDecodeAudio({ Codec: "ac3" }))
        eac3 = NxDecodeAnswer(info.CanDecodeAudio({ Codec: "eac3" }))
        extra = extra + NxPlexAudioExtra(ac3, eac3)
        subtitles = NxPlexSubtitlesParam(NxSubtitleSettings())
        q = q + "&subtitles=" + subtitles
        if rung <> "capped" then rung = "server"
        q = q + NxPlexRungQuery(rung)
        ' The level's ceiling; the 1080p rung keeps its own (NxSqPlexQuery).
        if rung <> "capped" then q = q + NxSqPlexQuery(quality)
        q = q + "&session=" + session + "&X-Plex-Session-Identifier=" + NxPlexPlaybackSessionId(profile + "-vtt" + NxPlexAudioKey(ac3, eac3) + NxSqSessionKey(quality, rung))
        q = q + "&X-Plex-Client-Identifier=" + NxPlexClientId()
        q = q + "&X-Plex-Product=nostalgex-roku&X-Plex-Platform=Roku&X-Plex-Device=Roku"
        q = q + "&X-Plex-Client-Profile-Extra=" + NxUrlEncode(extra)
        content.url = base + "/video/:/transcode/universal/start.m3u8?" + q
        content.streamFormat = "hls"
        ' Plex's playlist spans the whole file from 0:00 whatever the offset
        ' (checked 2026-10-16: offset=1800 gave 5758 one-second segments for
        ' a 96-minute film), so the player is started at the offset as well;
        ' without it, playback starts at 0:00.
        content.PlayStart = offsetSec
        stopUrl = base + "/video/:/transcode/universal/stop?session=" + session
    end if
    return { content: content, stopUrl: stopUrl, route: route, rung: rung, subtitles: subtitles }
end function

' The `subtitles` a Plex server stream asks for (#382): "none" when SUBTITLES
' is off (neither ALWAYS nor FOREIGN AUDIO), else "auto". `subs` is
' NxSubtitleSettings(). With "auto" Plex sends the track this Plex account has
' selected for the file, and burns into the picture one it can't send as text,
' which the app then can't hide. Measured on a Plex 1.43.6 server (2026-12-20):
' an episode with English ASS tracks and an account set to always show
' subtitles got a burn-in and a video re-encode at 0.7x real time with "auto",
' and its video copied with "none". FOREIGN AUDIO asks for "auto": whether the
' audio is foreign is known only once the player lists the tracks, because a
' Plex scan's lists carry no streams (allLeaves never does, and a movie page
' with includeElements=Stream was twice the bytes and 5x the time).
function NxPlexSubtitlesParam(subs as Object) as String
    if subs.always or subs.foreign then return "auto"
    return "none"
end function

' A server stream's address (NxPlexStreamContent) as the same request to
' Plex's /decision, which makes a new decision for the session without
' starting a transcode (resubtitle).
function NxPlexDecisionUrl(startUrl as String) as String
    return startUrl.Replace("/video/:/transcode/universal/start.m3u8?", "/video/:/transcode/universal/decision?")
end function

' The server stream's audio, as upstream's Plex client profile keeps AC3 and
' E-AC-3 (PlexAPIService.clientProfileExtra, CodecSupport
' .transcodeAudioCodecs) with E-AC-3 capped at 6 channels (eac3ChannelCap),
' but each only when this TV or its receiver decodes it (CanDecodeAudio), as
' the Jellyfin/Emby request does (NxMbAudioQuery): a Dolby track copied to a
' TV that can't decode it plays silent. Measured on a Plex 1.43.5 server
' (2026-10-25) for the Roku's request: with both, AC3 and E-AC-3 5.1 are
' copied, and DTS and 5.1 AAC made into AC3 5.1; with AC3 alone, E-AC-3 is
' made into AC3 5.1; with neither, everything comes as stereo MP3, as before.
' Plex ignores the same hint for AAC, so the "AAC otherwise" of the Apple TV
' is MP3 here.
function NxPlexAudioExtra(ac3 as Boolean, eac3 as Boolean) as String
    x = ""
    if ac3 then x = x + "+add-transcode-target-audio-codec(type=videoProfile&context=streaming&protocol=hls&audioCodec=ac3)"
    if eac3 then
        x = x + "+add-transcode-target-audio-codec(type=videoProfile&context=streaming&protocol=hls&audioCodec=eac3)"
        x = x + "+add-limitation(scope=videoAudioCodec&scopeName=eac3&type=upperBound&name=audio.channels&value=6)"
    end if
    return x
end function

' Plex fixes a session's decision the first time it sees it, so the session
' is per audio offer too.
function NxPlexAudioKey(ac3 as Boolean, eac3 as Boolean) as String
    k = ""
    if ac3 then k = k + "-ac3"
    if eac3 then k = k + "-eac3"
    return k
end function

' What the "capped" rung adds to the request: upstream's cappedTranscodeURL,
' 1080p at 12 Mb/s and no HEVC (above), which makes Plex re-encode what the
' first stream copied. Nothing for "server".
function NxPlexRungQuery(rung as String) as String
    if rung = "capped" then return "&maxVideoBitrate=12000&videoQuality=90&videoResolution=1920x1080"
    return ""
end function

function NxCanDecodeHevc() as Boolean
    res = CreateObject("roDeviceInfo").CanDecodeVideo({ Codec: "hevc" })
    return res <> invalid and res.Result = true
end function
