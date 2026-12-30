' Test entry point. Replaces source/main.brs in the off-device run and in
' `scripts/deploy.sh --test`; never part of a normal build.
'
' On a TV every suite runs here in turn. tests/run.sh instead runs each
' NxTestWants("<name>") suite in its own interpreter, at once, with the two
' slowest (filter, qr) split across several (NxTestShard). It reads the suite
' names from this file, so a suite added here runs off the TV too.
sub Main(args = invalid as Dynamic)
    timer = CreateObject("roTimespan")
    failures = 0
    ' Every suite packs under CLASSIC RERUNS unless it says otherwise (the saved choice is a registry read, and a TV's
    ' own is not the test's to rely on).
    NxSetEpisodeOrder("classic")
    if NxTestWants("schedule") then
        failures = failures + NxRunScheduleTests("pkg:/tests/vectors/schedule.json")
        print "  schedule took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("filter") then
        failures = failures + NxRunFilterTests("pkg:/tests/vectors/filter.json", "pkg:/data/channels-memberships.json", NxTestShard())
        print "  filter took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("filter-golden") then failures = failures + NxRunFilterGoldenTests("pkg:/tests/vectors/filter-golden.json", "pkg:/data/channels.json", "pkg:/data/channels-memberships.json")
    if NxTestWants("rating-golden") then failures = failures + NxRunRatingGoldenTests("pkg:/tests/vectors/rating-golden.json")
    if NxTestWants("watershed-golden") then failures = failures + NxRunWatershedGoldenTests("pkg:/tests/vectors/watershed-golden.json")
    if NxTestWants("watershed-gate") then failures = failures + NxRunWatershedGateTests()
    if NxTestWants("audio-pick") then failures = failures + NxRunAudioPickGoldenTests("pkg:/tests/vectors/audio-pick-golden.json")
    if NxTestWants("guide-stripes") then failures = failures + NxRunGuideStripesTests("pkg:/data/channels.json", "pkg:/tests/vectors/guide-stripe-colours-golden.json")
    if NxTestWants("guide-time-cursor") then failures = failures + NxRunGuideTimeCursorTests()
    if NxTestWants("guide-timeout") then failures = failures + NxRunGuideTimeoutTests("pkg:/tests/vectors/guide-timeout.json")
    if NxTestWants("music-title") then failures = failures + NxRunMusicTitleGoldenTests("pkg:/tests/vectors/music-title-golden.json", "pkg:/tests/vectors/music-title.json")
    timer.Mark()
    if NxTestWants("lineup") then
        failures = failures + NxRunLineupTests("pkg:/tests/vectors/lineup.json")
        print "  lineup took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("schedule-dst") then
        failures = failures + NxRunScheduleDSTGoldenTests("pkg:/tests/vectors/schedule-dst-golden.json", "pkg:/tests/vectors/schedule-dst-zones.json")
        print "  schedule dst took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("schedule-parity") then
        failures = failures + NxRunScheduleParityGoldenTests("pkg:/tests/vectors/schedule-parity-golden.json", "pkg:/tests/vectors/schedule-parity-zones.json")
        print "  schedule parity took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("film-rotation") then
        failures = failures + NxRunFilmRotationTests("pkg:/tests/vectors/film-rotation-golden.json")
        print "  film rotation took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("episode-order") then
        failures = failures + NxRunEpisodeOrderTests("pkg:/tests/vectors/schedule.json")
        print "  episode order took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("episode-order-golden") then
        failures = failures + NxRunEpisodeOrderGoldenTests("pkg:/tests/vectors/episode-order-golden.json", "pkg:/tests/vectors/schedule-parity-zones.json")
        print "  episode order golden took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("franchise") then
        failures = failures + NxRunFranchiseTests("pkg:/tests/vectors/franchise-golden.json", "pkg:/tests/vectors/franchise.json", "pkg:/data/franchises.json")
        print "  franchise took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("franchise-guide") then
        failures = failures + NxRunFranchiseGuideTests("pkg:/data/channels.json", "pkg:/data/franchises.json")
        print "  franchise guide took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("enrichment") then
        failures = failures + NxRunEnrichmentTests("pkg:/tests/vectors/enrichment.json")
        print "  enrichment took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("collections") then
        failures = failures + NxRunCollectionTests("pkg:/tests/vectors/collections.json", "pkg:/data/channels.json", "pkg:/data/franchises.json")
        print "  collections took "; timer.TotalMilliseconds(); " ms"
    end if
    timer.Mark()
    if NxTestWants("franchise-lineup") then
        failures = failures + NxRunFranchiseLineupTests("pkg:/tests/vectors/franchise-lineup-golden.json", "pkg:/data/channels.json", "pkg:/data/franchises.json")
        print "  franchise lineup took "; timer.TotalMilliseconds(); " ms"
    end if
    if NxTestWants("subtitle") then failures = failures + NxRunSubtitleTests()
    if NxTestWants("srt") then failures = failures + NxRunSrtTests()
    if NxTestWants("guide-nav") then failures = failures + NxRunGuideNavTests()
    if NxTestWants("cold-boot-seed") then failures = failures + NxRunColdBootSeedTests()
    if NxTestWants("tune-queue") then failures = failures + NxRunTuneQueueTests()
    if NxTestWants("advance") then failures = failures + NxRunAdvanceTests()
    if NxTestWants("fallback") then failures = failures + NxRunFallbackTests()
    if NxTestWants("sleep-timer") then failures = failures + NxRunSleepTimerTests()
    if NxTestWants("deep-link") then failures = failures + NxRunDeepLinkTests()
    if NxTestWants("server-choice") then failures = failures + NxRunServerChoiceTests()
    if NxTestWants("server-resolve") then failures = failures + NxRunServerResolveTests()
    if NxTestWants("snapshot") then failures = failures + NxRunSnapshotTests()
    if NxTestWants("stall") then failures = failures + NxRunStallTests("pkg:/tests/fixtures/mediabrowser-server.json")
    if NxTestWants("seasonal") then failures = failures + NxRunSeasonalTests("pkg:/tests/vectors/season-golden.json", "pkg:/data/channels.json")
    if NxTestWants("mediabrowser") then failures = failures + NxRunMediaBrowserTests("pkg:/tests/vectors/mediabrowser.json", "pkg:/tests/fixtures/mediabrowser-server.json") + NxRunMusicVideoTypeTests("pkg:/tests/fixtures/mediabrowser-server.json", "pkg:/data/channels.json", "pkg:/data/channels-memberships.json")
    if NxTestWants("signin-flow") then failures = failures + NxRunSignInFlowTests()
    if NxTestWants("qr") then failures = failures + NxRunQrTests("pkg:/tests/vectors/qr.json", NxTestShard())
    if NxTestWants("version") then failures = failures + NxRunVersionTests()
    if NxTestWants("dolby-vision") then failures = failures + NxRunDolbyVisionTests("pkg:/tests/fixtures/dolby-vision.json")

    if NxTestWants("daily-refresh") then failures = failures + NxRunDailyRefreshTests()

    if NxTestWants("small-library") then failures = failures + NxRunSmallLibraryTests("pkg:/data/channels.json", "pkg:/data/channels-memberships.json")
    if NxTestWants("multi-server-filter") then failures = failures + NxRunMultiServerFilterTests("pkg:/data/channels.json", "pkg:/data/channels-memberships.json")
    if NxTestWants("filter-case") then failures = failures + NxRunFilterCaseTests("pkg:/data/channels.json", "pkg:/data/channels-memberships.json")
    if NxTestWants("plex-audio") then failures = failures + NxRunPlexAudioTests()
    if NxTestWants("plex-subtitles") then failures = failures + NxRunPlexSubtitlesTests()
    if NxTestWants("poster") then failures = failures + NxRunPosterTests()
    if NxTestWants("rescan") then failures = failures + NxRunRescanTests()
    if NxTestWants("coverage") then failures = failures + NxRunCoverageTests("pkg:/tests/vectors/coverage.json", "pkg:/data/channels-memberships.json", NxTestShard())
    if NxTestWants("launch-guard") then failures = failures + NxRunLaunchGuardTests()
    if NxTestWants("live-channels") then failures = failures + NxRunLiveChannelsTests("pkg:/data/channels.json")
    if NxTestWants("country-rule") then failures = failures + NxRunCountryRuleTests("pkg:/tests/vectors/country-golden.json")
    if NxTestWants("last-channel") then failures = failures + NxRunLastChannelTests("pkg:/data/channels.json")
    if NxTestWants("library-sections") then failures = failures + NxRunLibrarySectionsTests()
    if NxTestWants("load-state") then failures = failures + NxRunLoadStateTests()
    if NxTestWants("hidden-libraries") then failures = failures + NxRunHiddenLibrariesTests("pkg:/tests/fixtures/mediabrowser-server.json")
    if NxTestWants("memory-budget") then failures = failures + NxRunMemoryBudgetTests()
    if NxTestWants("weather") then failures = failures + NxRunWeatherTests("pkg:/tests/vectors/weather-golden.json")
    if NxTestWants("scan-gaps") then failures = failures + NxRunScanGapTests()
    if NxTestWants("library-picker") then failures = failures + NxRunLibraryPickerGoldenTests("pkg:/tests/vectors/library-picker-golden.json")
    if NxTestWants("report") then failures = failures + NxRunReportTests("pkg:/tests/vectors/watch.json", "pkg:/tests/vectors/watch-cleanup-golden.json")
    if NxTestWants("playback-info") then failures = failures + NxRunPlaybackInfoTests("pkg:/tests/vectors/playback-info.json")
    if NxTestWants("stream-quality") then failures = failures + NxRunStreamQualityTests("pkg:/tests/vectors/stream-quality-golden.json")
    if NxTestWants("bad-byte") then failures = failures + NxRunUtf8RepairTests("pkg:/tests/vectors/utf8-repair-golden.json")
    if NxTestWants("playlist-leak") then failures = failures + NxRunPlaylistLeakTests("pkg:/tests/vectors/jellyfin-library-golden.json", "pkg:/tests/fixtures/mediabrowser-server.json", "pkg:/data/channels.json", "pkg:/data/channels-memberships.json")
    if NxTestWants("cross-channel") then failures = failures + NxRunCrossChannelTests()
    if NxTestWants("settings-channels") then failures = failures + NxRunSettingsChannelsTests("pkg:/data/channels.json")
    if NxTestWants("settings-rail") then failures = failures + NxRunSettingsRailTests()
    if NxTestWants("channels-missing") then failures = failures + NxRunChannelsMissingTests("pkg:/data/channels.json", "pkg:/tests/vectors/channel-requirements-golden.json", "pkg:/tests/vectors/channel-needs.json")
    if NxTestWants("design-tokens") then failures = failures + NxRunDesignTokensTests()
    if NxTestWants("guide-look") then failures = failures + NxRunGuideLookTests("pkg:/data/channels.json")
    if failures = 0 then print "ALL TESTS PASSED" else print "TESTS FAILED"
end sub

' Whether this run includes the named suite: every suite when NxTestShard()
' is invalid (a TV), else only the one it names.
function NxTestWants(name as String) as Boolean
    shard = NxTestShard()
    return shard = invalid or shard.suite = name
end function
