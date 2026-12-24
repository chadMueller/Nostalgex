' Runs NxPlexSubtitlesParam and NxPlexDecisionUrl (source/plex/PlexPlayback.brs):
' what a Plex server stream asks for subtitles (#382). Hand-written cases.
' Returns the failure count.

function NxRunPlexSubtitlesTests() as Integer
    r = { pass: 0, fail: 0 }
    NxCheck(r, "off: none", NxPlexSubtitlesParam({ always: false, foreign: false }), "none")
    NxCheck(r, "ALWAYS: auto", NxPlexSubtitlesParam({ always: true, foreign: false }), "auto")
    NxCheck(r, "FOREIGN AUDIO (the default): auto", NxPlexSubtitlesParam(NxSubtitleSettingsFrom("", "")), "auto")
    NxCheck(r, "both: auto", NxPlexSubtitlesParam({ always: true, foreign: true }), "auto")
    NxCheck(r, "saved off: none", NxPlexSubtitlesParam(NxSubtitleSettingsFrom("0", "0")), "none")
    NxCheck(r, "decision address", NxPlexDecisionUrl("http://h:32400/video/:/transcode/universal/start.m3u8?path=%2Flibrary%2Fmetadata%2F1&subtitles=none"), "http://h:32400/video/:/transcode/universal/decision?path=%2Flibrary%2Fmetadata%2F1&subtitles=none")
    print "plex subtitles cases (#382): "; r.pass; " passed,"; r.fail; " failed"
    return r.fail
end function
