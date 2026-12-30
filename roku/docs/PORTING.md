# Porting from Nostalgex

Upstream: [chadMueller/Nostalgex](https://github.com/chadMueller/Nostalgex)
(MIT). Its tvOS app and web tuner share one channel config and one schedule
algorithm. This port is a third consumer of both.

## What comes from where

Upstream keeps its schedule and filter engines in two standalone JS modules,
which it holds identical to the Swift with golden vectors made by the real
Swift. Those modules are the port's source. They are small, self-contained
and already pinned to the Apple TV.

| Upstream | Here | State |
|----------|------|-------|
| `channels.json`, `channels-memberships.json` | `data/`, unchanged | symlinks to the repo root; `scripts/stage.sh` copies the files into the package |
| `scripts/nostalgex-daily-manifest.js` (Swift: `SchedulePoolOrdering.swift`, `DailyManifestScheduler.swift`) | `source/schedule/DailyManifest.brs`, `source/guide/Lineup.brs` | ported, passing on device; each day is packed across the whole lineup so one title is not on two channels at once (below). FILM ROTATION and the SAME-DAY RULE (I-158, `FilmRotation.swift`) are in `source/schedule/FilmRotation.brs` ([below](#film-rotation-and-the-same-day-rule)) |
| `scripts/nostalgex-channel-filter.cjs` (Swift: `AppState+Channels.swift` `filterItems`) | `source/filter/ChannelFilter.brs` | ported, passing on device |
| `plex-tuner.html`: `getTimeFilteredPool`, bundles, `minItems` | BrightScript | with the guide |
| What airs, after the Apple TV (web tuner 1.0.7, `f9b5562`): pools in library order, minutes truncated (`minutesFromPlexMs`, `minutesFromTicks`); the guide's 24-hour window (`ChannelScheduleBuilder.buildSchedule`); one title on two channels kept by the lowest channel id (`resolveConflicts`); the next pick (`AppState.advanceToNextItem`: `findConflict`, `advancePick`) | `source/plex/PlexLibrary.brs`, `source/mediabrowser/MediaBrowserLibrary.brs`, `source/guide/Advance.brs`, `components/GuideView.brs` | ported; upstream's `scripts/schedule-parity-golden.json`, from the Apple TV's own code, passing off-device and on the 55R617 (`tests/ScheduleParityGoldenTests.brs`, 314 checks), and matched live against upstream (below). As on the web, the guide shows a title given way unmarked rather than the next programme as on now |
| `plex-tuner.html` PIN sign-in and server discovery | `source/plex/PlexApi.brs` | ported; HTTPS only (below) |
| `QRCodeView` beside the PIN (`SettingsView.swift`): the plex.tv/link address with the code, 200 px, "SCAN TO CONNECT" | `source/util/QrCode.brs`, `addQr` in `components/ConnectView.brs` | ported; encoded on the TV (level M, as Core Image's), since a QR service would see the code. Every mask's matrix matches a reference encoder (`tests/gen-qr.mjs`, `tests/vectors/qr.json`). Upstream scanned it off a Streaming Stick Plus and signed in with a phone (Discussion #8, 2026-10-20) |
| `ServerPickerView` (`Plex90App.swift`): CHOOSE YOUR LIBRARIES after sign-in when the account lists more than one server; owned servers on, all of them when none is owned | `components/ServerPickerView.*`, `source/plex/ServerChoice.brs`, Settings › SERVERS & ACCOUNTS | ported; cases in `tests/ServerChoiceTests.brs`. Not yet seen on a TV (one-server account). Unlike upstream, no server is checked before it, as the maintainer asked |
| `PlexAPIService.bestReachableURI`: one verified address per server, best of local, remote, relay | `source/plex/ServerResolve.brs` | ported for the servers on, every address at once, an answer counting only if `/identity` names that server; saved, not re-checked on later launches. Cases in `tests/ServerResolveTests.brs` |
| `LoadingView`, `LibraryLoadStepRail`, `LibraryLoadPhase` (`Plex90App.swift`) | `components/LoadingView.*`, phases from `components/LibraryTask.brs` | ported; Collections is always a step, as every scan reads them |
| `LibraryLoadStallWatch.swift` (`LibraryLoadStallDetector`, `withLibraryLoadStallWatch`), `stallBlock` (`Plex90App.swift`) | `source/util/LoadStall.brs`, the watch in `components/MainScene.brs`, `NxServerWait` in `source/plex/PlexApi.brs` | ported (issue #61; differences in [When the server goes quiet](#when-the-server-goes-quiet)); cases in `tests/StallTests.brs`; measured on a 43S45 against Emby; the screensaver held off while loading and a paused app's time left out (not in upstream's watch) |
| `LaunchGuard.swift` (unfinished loads), `startOverButton` and `UnfinishedLoadsView` (`Plex90App.swift`), `AppState.startOver()` (#150) | `source/util/LaunchGuard.brs`, START OVER in `components/LoadingView.*`, LOADING DIDN'T FINISH and the keys in `components/MainScene.brs` | ported; the reinstall check isn't needed, since deleting the channel cleared its registry on a TV (differences in [A way out of a load](#a-way-out-of-a-load)); cases in `tests/LaunchGuardTests.brs`; pressed on a 43S45 against Emby |
| Settings as a rail and a detail pane (N-028, `Views/Settings/`: `SettingsRailView`, `SettingsContainerView`, `SettingsCategory`, the five tabs' views); `toggleBundle`, `rebuildLineupAfterBundleChange` (`AppState+Channels.swift`) | `components/SettingsView.*`, `source/guide/SettingsRail.brs`, `rebuildForBundles` in `components/LibraryTask.brs` | ported ([Settings as a rail and a pane](#settings-as-a-rail-and-a-pane)); no rating or tips, the QR card instead. SUBTITLE LANGUAGE and AUDIO LANGUAGE (#62) open their list in place, as MY COLLECTIONS does, where upstream opens a picker sheet. A package switch builds only its own channels, behind Settings; its pools matched a full rebuild's on the 43S45 |
| RESCAN LIBRARY under SERVERS & ACCOUNTS (`Views/Settings/SettingsServersView.swift`), `rescanLibrary` (`AppState+Auth.swift`), `LibraryDiagnostics.summary`, `PlaybackDiagnostics` (issue #66) | `components/SettingsView.*`, `onRescanRequest` in `components/MainScene.brs`, `source/util/RescanInfo.brs`, `source/util/PlaybackVerdict.brs` | ported; the row reads every server again behind the guide, as the launch refresh does, so the guide changes only if the pools did (upstream also clears its day schedules). The summary counts are taken when a load ends and kept with the sign-in; the last verdict is a given-up programme's only (upstream also logs its fallbacks). Cases in `tests/RescanTests.brs`, passing on device; pressed on a Streaming Stick Plus against Emby. **The library line (#207)**, `LibraryDiagnostics.coverage` and `coverageLine` on `appletv/library-coverage-counts`, `scripts/nostalgex-library-coverage.js` on the web: `source/util/LibraryCoverage.brs` counts it behind the guide (`startCoverage` and `reportCoverage` in `components/LibraryTask.brs`), `NxCoverageLine` in `source/util/RescanInfo.brs` words it, and the loaders count what their runtime guards drop (`NxScanSkipAdd`). The guide build filters only the switched-on packages' channels, so the count reuses those results and filters the rest itself, in steps between the task's messages; the Apple TV runs it off the main thread. Over 30,000 titles it isn't counted, as there. The count is saved with the library counts, so it shows after a restart until the next load's own is ready; the skipped number is also saved per server with the snapshot, so a Plex server read from its save keeps it. The console has the one COVERAGE line, titles included: the Roku keeps no separate device log. Cases in `tests/CoverageTests.brs` (parity vectors from `tests/gen-coverage.mjs`); pressed on a 43" TCL against Jellyfin |
| `PlayerView`, `MiniChannelStrip`, `NowPlayingPanel`, `SleepGracePrompt`, `SleepTimerLogic` | `components/GuideView.brs`, `components/MiniStripView.*`, `components/NowPlayingView.*`, `source/guide/SleepTimer.brs` | ported (differences below); sleep-timer cases in `tests/SleepTimerTests.brs` |
| The Now Playing panel's poster: `posterURL(for:)` (`AppState+Playback.swift`), `PlexAPIService.thumbnailURL` (issue #76) | `source/plex/PlexPoster.brs`, `components/PosterTask.*`, `components/NowPlayingView.*` | ported, Plex only as upstream: 150 by 225 left of the info zone, from the server's thumbnail transcode at 300 wide. The request goes through `NxPlexTransfer`, so it follows every Plex request's address rule (HTTPS, or plain HTTP to a home-network address), with the token in a header, not the URL; the file goes in `tmp:`; the saved library still keeps no artwork, so an item read back from it asks for its own `/thumb`. Cases in `tests/PosterTests.brs`, passing on device. On a stick signed in to Emby the panel shows no poster, as upstream; a Plex poster hasn't been seen on a TV yet |
| `plex-tuner.html` `scanOnePlexServer` and helpers; `parseMusicVideoFromPlex` | `source/plex/PlexLibrary.brs` | ported; checked live against upstream (below) |
| `PlexUTF8Repair` (`PlexResponseDecoding.swift`), `scripts/nostalgex-utf8-repair.js` (issue #121) | `NxPlexUtf8Repair` in `source/plex/PlexApi.brs` | ported for every Plex server answer, plex.tv's resources and the watch-state reads (`components/ReportTask.brs`), as upstream: a byte that isn't UTF-8 (a Latin-1 file name Plex copied into a title) is read as Windows-1252. Unrepaired, the Roku kept the byte and a label drew a box that swallowed the letters after it. `roRegex` finds the answers that need it (7 ms a megabyte on a TV), and only the items that fail it go through the byte loop, split at `},{`: a 1 MB page with one bad title took 22 ms where the whole page took 3.8 s. A valid answer goes through untouched but for one leading byte order mark, which `ParseJson` fails on. Cases: upstream's `utf8-repair-golden.json` (`tests/Utf8RepairTests.brs`) |
| The connect screens after the Apple TV sign-in redesign (upstream `signin-redesign`, `03f4cd3`): `SettingsView.swift`, `SignInFlow.swift`, `OnboardingStyle.swift` | `components/ConnectView.*`, `source/mediabrowser/SignInFlow.brs`, `components/MediaBrowserSignInTask.*`, `images/look/ob_*.9.png` | ported; `SignInFlowTests.swift`'s cases in `tests/SignInFlowTests.brs`, passing on device; walked and press-counted on a stick with `scripts/deploy.sh --tour`. Differences in [The connect screens](#the-connect-screens) |
| `plex-tuner.html` `fetchJellyfinLibraryFromServer`; sign-in, playback and stop after `JellyfinAPIService.swift`, `EmbyAPIService.swift` and the web connect page | `source/mediabrowser/`, `components/ConnectView.*`, `components/MediaBrowserSignInTask.*` | ported; the scan held to upstream's own function (`tests/vectors/mediabrowser.json`); BoxSets not yet. Differences and the TV results in [JELLYFIN-EMBY.md](JELLYFIN-EMBY.md) |
| MusicBrainz/Deezer music-video enrichment | — | not yet; affects music videos only |
| `scripts/nostalgex-enrichment.js` (Swift: `EnrichmentService.swift`): TMDB/OMDb enrichment through upstream's shared cache and relay (web, since 43f6ee7) | `source/enrich/` | ported; in a build only when `.env` turns it on (below) |
| `scripts/nostalgex-franchise-builder.js` and `franchises.json` (Swift: `FranchiseChannelBuilder.swift`): a channel per film series (since 43f6ee7) | `source/franchise/FranchiseBuilder.brs`, `data/franchises.json` unchanged | ported, passing on device |
| `AppState+Franchises.swift`, `materializeDynamicChannels` and `applyBundleFilter` (`AppState+Channels.swift`): franchise channels in the guide, and the franchise list under FRANCHISES in Settings | `source/guide/Franchises.brs`, `source/guide/FranchiseChoices.brs`, `components/` | ported, after the Apple TV app (below); cases transcribed from `FranchiseSettingsTests.swift` and `FranchiseNumberingTests.swift` |
| `scripts/nostalgex-collections.js`: server collections as channels from CH 500 (web, since 43f6ee7), collections of shows included (4b37674); MY COLLECTIONS in Settings (`plex-tuner.html` `renderCollectionList`) | `source/collections/Collections.brs`, `components/` | ported, Jellyfin and Emby BoxSets included (`fetchBoxSetCollections`, issue #70); checked live against upstream (below). On both TVs (2026-10-16) the load reads 67 collections and lists 26; a CH 500 channel hasn't been seen |
| `CollectionClassifier.swift`, `CollectionCategory` and `DynamicChannelBlock` (`Models/Channel.swift`) and the MY COLLECTIONS accordions (`Views/Settings/SettingsChannelsView.swift`): FRANCHISES in CH 310-399 with the found franchises, OTHER COLLECTIONS in CH 400-499 (issue #71) | `source/collections/CollectionClassifier.brs`, `Collections.brs`, `components/SettingsView.brs` | ported; cases transcribed from `CollectionClassifierTests.swift`, `CollectionShowsTests.swift` and `FranchiseNumberingTests.swift` in `tests/CollectionTests.brs`. The web tuner has no classifier |
| `FranchiseCollectionFold.swift` (`applyFranchiseFolds`, `AppState+Franchises.swift`): a collection that is a franchise the package carries folds into it | `source/collections/Collections.brs` | ported, after the Apple TV app (below); cases transcribed from `CollectionShowsTests.swift` and `FranchiseSettingsTests.swift` |
| Playback | BrightScript | Roku's Video node over Plex, Jellyfin or Emby; with the guide |
| The fallback ladder in `AppState+Playback.swift` (`fallbackToTranscode`, `retryLoad`, `handleWatchdogNoPicture`, `handleStarvation`), `PlaybackWatchdog`, `PlaybackStarvation`, `ChannelFailureRun`, `PlaybackFailure`, `PlaybackFailureCard`, `StreamFailureProbe` | `source/guide/Fallback.brs`, `components/GuideView.*`, `components/StreamProbeTask.*` | ported (issues #57 and #59; differences in [When a programme won't play](#when-a-programme-wont-play)); cases in `tests/FallbackTests.brs`; measured on a 43S45 against Emby |
| Guide remote: the vertical wrap in `ChannelGuideView.swift` (`66033f6`) | `source/guide/GuideNav.brs` | ported: Down off the last channel wraps to channel one, Up off channel one does not; cases in `tests/GuideNavTests.brs`. Not yet pressed on a TV |
| `SubtitleSelectionLogic.swift`; the SUBTITLES setting (`Views/Settings/SettingsPlaybackView.swift`) and CC toggle (`NowPlayingPanel.swift`) | `source/subtitles/`, `components/` | ported; cases transcribed from `SubtitleSelectionLogicTests.swift`. SUBTITLES reads FOREIGN AUDIO until chosen, as upstream's default (#64), and only a setting that changed is saved. CC is the ★ key in fullscreen, and a row of the Now Playing panel. SUBTITLE LANGUAGE and AUDIO LANGUAGE (#62) take upstream's presets, with MATCH ROKU LANGUAGE, compared by language alone, since Roku hands tracks over without a region. AUDIO LANGUAGE picks the Jellyfin/Emby track (below) and, on any other stream, the first track in it the player lists, set only when the player isn't already on it; with none, the player's choice stays, where upstream takes the first track. FOREIGN AUDIO compares with AUDIO LANGUAGE. Plex still sends the subtitle track the Plex account has selected (below). A Jellyfin or Emby file's forced text track in SUBTITLE LANGUAGE comes as the server's SRT, where upstream burns it in (#63, `JELLYFIN-EMBY.md`) |
| Guide look: the Apple TV app's TunerView, InfoPanelView, ChannelGuideView, CRTOverlayView, StaticScreenView, PlayerView's ChannelOSD (upstream f51e72b) | `components/GuideView.*`, `images/look/` from `scripts/look-images.py` | recreated to its measurements (below); DM Mono and VT323 bundled (`THIRD-PARTY-LICENSES.md`). The logo, home-screen icons and splash are the nostalgex.app wordmark from upstream's `logo/png/` (`scripts/icons.sh`), as the maintainer asked ([Discussion #8](https://github.com/chadMueller/Nostalgex/discussions/8#discussioncomment-19003344)); the Apple TV app itself still shows its earlier lightning-bolt logo |
| RETRO MODE (`AppState.retroMode`, on by default; `Views/Settings/SettingsPlaybackView.swift`) | `source/guide/RetroMode.brs`, Settings › RETRO MODE | ported: the guide's video cropped to 4:3 under the CRT overlay, full screen under it too, at upstream's `RetroLook` values (e48cdc1: scanlines 0.18, a darker vignette, more flicker); the tracking (drift) line is not drawn, as on the Apple TV (removed 2026-11-09). With it off, a slow tune shows the plain dim TUNING card, no snow (`tuningOverlay`, #75) |
| WATERSHED (#190): `Channel.filteredPool`'s global pass and `isWatershedHold` (`Models/Channel.swift`), `AppState.watershedEnabled` (key `nostalgex_watershed`), the Settings row in `SettingsChannelsView`, the guide row in `ChannelGuideView` (its placeholder's colour on a focused row from `GuideRowContrast.secondaryText(on:)`, on the branch for its next build, not main, #301), `WatershedCard`; the web tuner's `getTimeFilteredPool`, `isWatershedHold` and `watershedChanged` | `source/guide/Lineup.brs` (`NxTimeFilteredPool`, `NxIsWatershedHold`), `source/guide/Watershed.brs`, `source/guide/GuideSchedule.brs`, Settings › WATERSHED | ported: off unless switched on, saved per TV in the registry (`player`, `watershed`) and sent nowhere. With it on, before 9 PM a channel without its own `blockRatings` drops R, NC-17 and TV-MA (GB-15 and GB-18 through their US label), with no fallback; VHS VAULT is untouched. Held to upstream's `scripts/watershed-golden.json` (`tests/WatershedGoldenTests.brs`). The re-check's key and each channel's pool memo carry the gate, so the switch, 9 PM and midnight reschedule and a schedule built under the other setting is never reused. A channel the gate emptied shows BROADCASTS RESUME AT 9 PM in its row, in `text2`, brightened on the focused row only as far as 4.5:1 needs (#301, `NxGuideFocusHeldText`), and the Apple TV's card when tuned, counting no failure; a programme playing when the gate moves finishes first. The row ends the CHANNELS & BUNDLES list, after its three links, as on the Apple TV. Pressed on the 43S45 against the lab Jellyfin (2026-11-05, `docs/DEVLOG.md`); on Emby no title is rated until its scan asks for `OfficialRating` (#204) |
| Nothing upstream: GUIDE TEXT SIZE (I-060), a Roku-only display choice | `source/guide/GuideText.brs`, Settings › GUIDE TEXT SIZE | NORMAL is the Apple TV 1.0.32's sizes (#263: 22 px titles, numbers and names, 25 px times and CHANNEL heading); LARGE draws all of those at 29 px in the same 64 px rows. The panel above the grid keeps its sizes. Two built-in sizes, no choice of fonts |
| `GuideTimeout.swift` (GUIDE TIMEOUT, t3chnaztea #234); `scripts/nostalgex-guide-timeout.js` | `source/guide/GuideTimeout.brs`, `components/GuideView.brs` (`onTick`, `guideTimeoutDue`), Settings > PLAYBACK & PICTURE | ported (#274). OFF, 5 MIN, 15 MIN; 5 MIN until chosen; kept per TV in the `player` registry section (`guideTimeout`), sent nowhere. After that long with no remote press on the guide, the playing channel goes full screen as the play key does; only while the guide is in front and a channel is playing (not Settings, a dialog, the sleep prompt, the loading screen or an empty guide); any key, and coming back from full screen or Settings, restarts the clock. The rule is held to the web module through `tests/vectors/guide-timeout.json`. A dev build reads `nx_guide_timeout_seconds` from the manifest in place of 5 or 15 minutes (the Apple TV's `-uiTestGuideTimeoutSeconds`) |
| `GuideTimeCursor.swift` (I-089); `GuideInfoPanelTimeTests` | `source/guide/GuideTimeCursor.brs`, `components/GuideView.brs` (`renderInfo`, Right and Left) | ported (#275). Right and Left step the window 30 minutes with focus staying on the row; moved later than now, the info panel shows the focused channel's programme covering the window's left edge (title, episode, description, year, rating), its time range in place of the progress bar, and the programme after it as UP NEXT; changing row updates it; at the start (or a cursor not later than now) it is what is on now; a gap shows no programme. Read from the schedule the guide already holds, so it works offline |
| `GuideStripes.swift` (bundle stripes, 1.0.31); `stripeHex` in `plex-tuner.html` | `source/guide/GuideStripes.brs`, `components/GuideView.brs` (`renderRow`, `drawStripeNames`, `enterStripe`, `stripeKey`) | ported (#276). A 20 px stripe in its own slot at the guide's left edge (the channel number and name move right by it), one run per bundle in guide order in a colour picked from the name (FNV-1a, ten channel colours, the same on every launch and TV), a plain one for channels in no bundle, the bundle's name written up it (black or white, 4.5:1 or better) and kept in the part of the run on screen. Left from the rows with the window at its start focuses the stripe (cyan outline and glow, a lifted colour); Up and Down jump to the previous and next bundle with its first channel at the top, Right returns to the rows on that channel, OK or Left opens the BUNDLES list, Back returns to the rows. With no bundle on screen Left opens the list as before. The stripe is never where first focus or the return from full screen lands. Nothing is stored |
| `scripts/nostalgex-season.js` (Swift: `ChannelBundle.swift` `isInSeason`, `SeasonalPrompt.swift`, `GuideChannelOrder.swift` `seasonalLeadIDs`); `SeasonalInviteRow` | `source/guide/SeasonalPrompt.brs`, the row above channel one, the guide's lead, Settings' SPOTLIGHTED note | ported, `seasonStart` included (TIS THE SEASON from a week before US Thanksgiving); upstream's `scripts/season-golden.json` vendored and passing, plus cases transcribed from `SeasonalPromptTests.swift`. A switched-on seasonal package builds in every month, as upstream's `staticChannelIDsForPoolBuild` (8160f04) |
| A library that fills no channel: `autoEnableBundlesWithContent` (`AppState+Channels.swift`) and the NO CHANNELS FOUND screen with OPEN SETTINGS (`Plex90App.swift`) (issue #60) | `components/LibraryTask.brs`, `source/guide/BundleChoices.brs`, `components/GuideView.brs` | ported: when the packages on build no channel, every other package that isn't seasonal or a collection one is tried and the ones with content stay on, saved as the viewer's choice. If none has content, the guide says NO CHANNELS FOUND and OK opens Settings. Cases in `tests/SmallLibraryTests.brs`. A background refresh that builds no channels under a guide that has some is dropped and that guide stays; the Apple TV shows NO CHANNELS FOUND then |
| SHOW NOW PLAYING and MARK WATCHED (issue #72): `PlaybackReportingPreferences.swift`, `PlaybackTracker.swift`, `WatchStateGuard.swift`, `MediaServerPlaybackReport`, `PlexAPIService.heartbeatRequest`; `scripts/nostalgex-watch-state.js` | `source/guide/PlaybackReport.brs` (the choices and the watch clock), `source/guide/ReportExecutor.brs` (what is sent), `components/ReportTask.*`, Settings > PLAYBACK & PICTURE > WATCH HISTORY | ported, both off by default. The 15% / 75% gate, position-free Plex reports, the Jellyfin/Emby reading and restore, the stop capped at 89%, the pulse backoff and the epochs that revoke queued work. Cleanup plans and backoff held to `scripts/watch-cleanup-golden.json` and `nostalgex-watch-state.js` (`tests/gen-watch.mjs`); the rest in `tests/ReportTests.brs` on a fake clock and transport. Not ported: iCloud sync and the legacy single switch (the Roku had neither) and backgrounding (a Roku app that leaves exits; Back waits up to 4 s for the stop and cleanup). A choice changed in Settings applies when Settings closes |

Start-up follows upstream's cached-library path. The last build's guide is
saved on the TV and shown at once while it is for the same local day,
packages, choices and servers on, and the same saved format
(`source/util/SavedKey.brs`), whichever build saved it. The library is then
refreshed in the background, the guide built in full, and swapped only if it
changed. Showing another build's guide is what keeps the first launch after
an update inside certification's 15 s (#115): on a 43S45 with 5,383 Emby
items a launch took 36.4 s to `AppLaunchComplete` when no saved guide could
be shown, and 2.0 s showing another build's (1.9 s across a library format
bump). The saved filter results are still reused
only by the same build. A build is the app version and a hash of the zip's
files that `scripts/deploy.sh` writes into the manifest (`nx_build`), since a
sideload keeps the version: installed over another build, one with new
channel data or filter rules would otherwise have kept the old one's results.
The saved format has its own number, bumped only when a saved file would
read differently, as when an item field changes what it means (the
library's format 8 did, a bitrate in kilobits, not bits). A new item field
needs none: the shown guide lacks it until the rebuilt one replaces it, and
every reader treats a missing one as a file without it. The first launch
after installing still builds in full.

The library itself is saved too, after the Apple TV app's
`LibrarySnapshotStore.swift` (`source/plex/LibrarySnapshot.brs`): each
server's items and collections in 2,000-item chunk files under
`cachefs:/nostalgex-library/`, with the meta file written last so a save cut
off part way leaves the last one readable. The build task keeps the library
it loaded in memory, and a package switched in Settings is built from that at
once, behind Settings, reusing every pool already in the guide; a franchise
or collection switch is built the same way on leaving Settings. Only a server
switch rebuilds the channels from the saved library, reading only a server it
doesn't have (Discussion #8, item 7). When the OS has cleared a server's save,
the next switch writes it again from memory, the enrichment cache with it.
Switches queued behind a build are answered by one more build, or none when
the guide already has them. A build whose pools match the guide on screen
on the same day keeps its schedules, and writes the saved guide and pools
only when they would change. A launch's background
refresh asks each server for its section list first and skips the scan while
the library signature (`LibraryChangeSignature.swift`: each section's
`updatedAt` and `contentChangedAt`) is unchanged and the save is under a day
old, as the Apple TV app's `refreshLibraryIfChanged` does. Saved items drop
the filter cache, the enrichment record and the artwork paths, which nothing
after the scan reads. Sign-out deletes them with the rest. The build task stays running with the
pools and is asked to re-check schedules every 30 seconds, as upstream's
`rebuildAllSchedules` runs, so time restrictions and day changes re-pack as
they would upstream; it schedules again only when the local hour or day has
moved, or the WATERSHED switch has, the only inputs besides the pools.

Plex's collection lists are read in windows (`NxPlexPaged`, upstream's
`fetchPlexPaged`, #189): the section list and each section's collections 300
at a time, each collection's children 120 at a time. Plex 1.43.5 logs a
warning for a `/collections` or `/children` read with no size, and for a
`/children` size over 120, saying both will fail with status 400 in the
future. A sized `/children`
answer is slower, about 4 s instead of 2 s for 69 collections on the 55R617.

A launch whose servers all come from their saves reuses the last build's
filter results (kept in the saved pools file), as a package switch does,
except for channels whose rules read the clock to the day
(`addedWithinDays`, `releasedWithinMonths`); the file's key holds the month,
which is all the rest read.

A day is packed for the whole lineup at once (`89a2f5c` and `faede9b`, Apple TV
and web), so one title is not on two channels at once. `NxPackDay` takes the
lineup's occupancy (`NxOccupancy`, `NxPickCandidate`, `NxSequelMark`,
`NxWaitsForEarlierPart`) and whether the channel is time-gated. `NxManifestBlocks`
packs the registered lineup's day on a cache miss (`NxPackLineupDay`): channels
in priority order, time-gated ones last and then by id, each in its own order
except that a programme another channel has on in the same slot waits for a later
one (the next 8 are looked at). A time-gated channel gives way to the others, never
to another time-gated one. Yesterday's overruns and the days already stored are
fixed. A channel off the lineup packs after it and adds nothing to it.
LibraryTask registers the lineup (`NxSetLineup`) before every `NxScheduleGuide`,
and a library load clears it. Where this differs from the JS, with the same
answer: no memo of the lineup's day for a channel off the guide (the TV never asks
for one), and the lineup's pools are read at the hour the guide's own are
(`NxTimeFilteredPool`). The loops over the lineup go by index: a nested `for each`
over the guide's own array stopped the outer loop after one channel on a TV (the
interpreter doesn't). Held to `schedule-parity-golden.json` (its crowded lineup
with two time-gated channels and one off the guide), `tests/CrossChannelTests.brs`
and `tests/bench/BenchLineup.brs` (a made-up 142-channel lineup, off-device or on a
TV).

Not ported from the schedule module: its manifest cache (`localStorage`).
The caller keeps a day's blocks in memory instead (`NxManifestCache`),
cleared on a library load as the web tuner's is and kept through a package
switch as the Apple TV's `DailyManifestStore` is.

A day starts at local midnight as `setHours(0, 0, 0, 0)` has it, also on the
days the clocks change, when the clock's time since midnight is an hour off
the real one (`NxLocalDay`). `lineup.json`'s `dst` cases hold the port to
upstream in America/New_York either side of each change. A day runs to the
next local midnight, the start of the day 36 hours after its start
(`NxStartOfNextLocalDaySec`), and yesterday is the day 12 hours before its
midnight (`NxPreviousLocalDayKey`), as upstream has had since `901a99a`: a
25-hour day has no empty last hour, a 23-hour day doesn't run into tomorrow,
and the day after one reads the right yesterday. Upstream's
`scripts/schedule-dst-golden.json`, vendored unchanged and read by
`tests/ScheduleDSTGoldenTests.brs` as `nostalgex-schedule-dst-smoke.mjs`
reads it, holds the port to that in ten zones, with each zone's offsets from
the tz database (`tests/gen-dst.mjs`).

Not ported from the filter module: `filterPool`'s `shows` summary and the
animation flags on its rows, which only devtools read. Two changes don't
affect results:

- The clock is an argument. Upstream reads `new Date()` for the current year
  and the `releasedWithinMonths` cutoff. The port takes the local date and
  time from `NxFilterClock`, so tests can pin it. JS's month arithmetic,
  where Mar 31 minus one month is Mar 3, is reproduced with day serials.
- Rule lists are lowercased and title patterns compiled once per channel
  (`NxFilterChannel`), and item fields once per item (`NxFilterItem`).
  Upstream redoes both on every call.

Franchise channels follow the Apple TV app, not the web tuner. The web tuner
doesn't call the franchise builder yet (upstream `docs/DEVLOG.md`: wiring waits
on its enrichment work), and the maintainer asked for the Roku to follow the
Apple TV app ([Discussion #8](https://github.com/chadMueller/Nostalgex/discussions/8#discussioncomment-18953180)). While the FRANCHISES package is on,
a film series the dictionary gives a classic (CH 300-306) joins that channel's
pool, The Mandalorian on STAR WARS for example, unless another channel owns the
item. Every other series the library has gets a switch in Settings under
FRANCHISES and, when on, a channel from CH 310 up to 399. STAR TREK and FAST
& FURIOUS start on and the rest start off, as upstream's do. Each classic has
a switch too.

Runtime channels number as on the Apple TV (its `DynamicChannelBlock`): every
franchise channel is in the 300s. The stock FRANCHISES package is CH 300-306;
found franchises (ids from 1,000,000) and franchise collections (ids from
1,010,000) share CH 310-399 as one pool, numbered A to Z
(`NxCollectionsMaterialize`). Other collections own CH 400-499 (ids from
1,020,000, as on the web) and HIGH ROTATION 500-519. Found franchises take a
number only while the FRANCHISES package is on, and the package's switch is
every franchise channel's: off, no classic, found franchise or franchise
collection airs; on, each follows its own switch. Until 1.0.29 the runtime
blocks were 300-449, 450-499 and 500-699. Ids stay per kind; a channel's
number moves only when a franchise before it by name comes or goes. When more
are switched on than the franchise block holds, the ones with the most films
stay, whatever their kind, ties by name then id (the id carries the kind, f:
or c:), and the ones kept are numbered by name then id
(`NxBlockKept`), with Swift's case-sensitive `<`, not the natural order the
Settings list uses: SAW 10 numbers before SAW 2. As in Swift, a precomposed
letter and the same letter with a combining accent are one name: names
compare composed (`NxFranchiseCompose`, from Unicode's canonical pairs; marks
out of canonical order aren't reordered first, as full NFC would). Collection
titles and found franchise names are upper-cased as Swift's `uppercased()`
(`NxFranchiseUpper`: é to É, ß to SS), not with `UCase`. The tables are
generated by `tests/tools/gen-unicode.py` into
`source/franchise/FranchiseUnicode.brs`. Other collections keep the
web's rule, the first 100 in list order. A full block says so in Settings, in
upstream's words ("Up to 90 franchise channels fit in the guide. N more are
switched on but not shown."; "Up to 100 of these fit in the guide. ...").

The packages sidebar (Left on the live slot) follows the Apple TV's
`bundleJumpTargets` (`NxGuideJumpTargets`): one entry per package with a channel
on screen, in guide order, so a seasonal package leading the guide leads the
list and HIGH ROTATION comes last. FRANCHISES is one entry for the classics, the
found franchises and the franchise collections; the other collections get OTHER
COLLECTIONS.

Server collections follow the web tuner's `nostalgex-collections.js`, and
`tests/vectors/collections.json` holds the port to it. The library load reads
each Plex server's collections from its movie and TV sections, and each
Jellyfin or Emby server's BoxSets (`fetchBoxSetCollections`). A collection
with 3 or more films or episodes gets a row under MY COLLECTIONS in Settings.
A collection of shows counts every episode of each show the library has.
Every row starts off. A collection channel belongs to no package, as on the
web, and airs its collection in the collection's order, as every pool airs
in library order.

The rows split as the Apple TV app's do, which the web tuner's don't:
`source/collections/CollectionClassifier.brs` ports `CollectionClassifier`,
with the cases of its Swift tests in `tests/CollectionTests.brs`. FRANCHISES
(movie series) and OTHER COLLECTIONS (the rest). A FRANCHISES row switched on
airs in CH 310-399 and an OTHER COLLECTIONS row in CH 400-499 (the blocks
above). A row already mostly on another channel says so ("N% already on CH X")
and is dimmed while off.

What makes a collection a franchise (Apple TV, 2026-12-28, ported as is): the
shared-TMDB-id, own-name-in-titles and stock-franchise fold tests each need 2
or more films that are also at least 60 percent of the collection's films
(`NxClassifyIsMost`: count * 5 >= total * 3). Two films of one series in a big
mixed list ("4K", a decade, a studio) leave it under MY COLLECTIONS and no
longer fold it away. A holiday list (the name is only holiday and filler words,
`NxClassifyIsHolidayList`) is MY COLLECTIONS, checked after the enriched test.
"marvel" and "mcu" are known names. Switches are saved by collection id, so one
that is on stays on when the collection changes group, and new rows start off.
Differences: an item with no type counts as a film in the stock fold (the
golden files' items carry none), and a name's number words are ASCII digits.
A collection whose members are all music videos never gets the "Exists: CH N"
name match (`NxCollectionsIsMusicVideoSet`): "80's" is not 80S SITCOMS.

Settings lists them as the Apple TV's 1.0.29 CHANNELS & BUNDLES does (N-028),
as one list under that tab until its link rows and pages are ported (#188's
second PR; the rail itself is [below](#settings-as-a-rail-and-a-pane)). The
franchise collections are in the FRANCHISES section, not under MY COLLECTIONS:
- The FRANCHISES switch heads the section and is no longer one of the CHANNEL
  PACKAGES. While it is on, ADD ALL / REMOVE ALL and one A to Z list follow: the
  classics and the found franchises (`NxFranchiseListRows`) and the franchise
  collections, tagged COLLECTION (`NxFranchisePageEntries`). The sort ignores
  case and compares digits as characters, as the Apple TV's merged list does
  (`localizedCaseInsensitiveCompare`, which is locale-aware where this is not: an
  accented first letter sorts after Z here), where the franchise rows alone keep their
  natural order. ADD ALL and REMOVE ALL cover all three kinds. One "Up to 90"
  note counts the found franchises and the franchise collections past the block.
- The collections stay listed while the switch is off, as there, where the
  switch gates their channels (`FranchisesPageGate`, #273): under "None of
  these are on the air while FRANCHISES is off.", faded to 0.45, reading OFF,
  with no channel number, and out of focus's way, so none can be switched.
  Each keeps its own saved switch, so FRANCHISES on again brings back what was
  set. The channel number is the Roku's own: the Apple TV's row shows none.
- MY COLLECTIONS holds OTHER COLLECTIONS only (still one accordion), with a line
  for how many collections sit under FRANCHISES.
- A package that is on shows how many of its channels are on air ("14/15
  CHANNELS") and an amber count of the rest (`NxPackageBadge`, the Apple TV's
  `AlertCountBadge`). Not for a package switched on during the visit (the guide
  has none of its channels yet) and not for one with none on air, where the Apple
  TV says "Not enough content to build this package" and dims it, which isn't
  ported. The Roku has had no "N need more content" line to replace.

WHY ARE SOME CHANNELS MISSING? (I-004, #227) is the page the amber count points
to, `ChannelsMissingPage` as the Apple TV has it (`source/guide/ChannelsMissing.brs`,
cases in `tests/ChannelsMissingTests.brs`): a link row after the packages on
CHANNEL BUNDLES, reading "n CH" and shown only while a channel is missing, opens
MISSING CHANNELS one level down, where Back returns to the link row. The page
lists, under each package's name, the channels of every package that is on,
built and not building that aren't on air, each as a card: its colour and name,
"Needs n matching titles. You have m.", and its rules as `plainLanguageRequirements`
words them (the same fields, order and text; the Swift tests' cases are ported
one for one, and since #280 every channel's lines are held to
`scripts/channel-requirements-golden.json`, with the amber line held to the web module's
`needsLine`, so a change to a channel's rules turns the suite red until the Roku follows). With none missing it says "Every channel in your bundles is on
air." Differences:

- **When the count is made.** The Apple TV filters the library for the page's
  channels when the page opens. The Roku keeps each channel's count from the
  coverage count it already runs after a load (#207, `NxCoverageStart`'s
  `counts`: the same filter pass, reusing the guide build's result for a channel
  it built), so until that is done a card says "Counting yours…", as the Apple
  TV's does while it counts.
- **No count at all for some libraries.** The coverage count doesn't run for a
  library over 30,000 titles or a saved guide with no library behind it, so
  there the line stops at what the channel needs, with no "You have m"; the
  Apple TV counts at any size.
- The cards' lines wrap by characters (the type is monospaced), so each card's
  height is known before it is drawn; the 12 pt gap above the link row isn't
  ported.

`scripts/deploy.sh --settings-tour` shows SettingsView alone over made-up
packages, franchises, collections and match counts (`tests/settings`), in the
test data space, for looking at these rows with no library and no video.

## Settings as a rail and a pane

Settings is the Apple TV's 1.0.29 rail and detail pane (N-028, `Views/Settings/`),
where it was one long list under one title (#188). `source/guide/SettingsRail.brs`
holds the rules, with cases in `tests/SettingsRailTests.brs`; `components/SettingsView.brs`
draws them.

- **The rail** (`SettingsRailView`): SETTINGS at the top, SUPPORT NOSTALGEX pinned
  above a divider, then PLAYBACK & PICTURE, CHANNELS & BUNDLES, SERVERS & ACCOUNTS
  and ABOUT, at its sizes (420 wide, rows 64 high, since #265; 25 px text, 29 px headings, the tag 31). A row's bar is 4 wide, 6 on
  the selected tab, 8 on the focused one; the focused row has a 22% tint and a
  3 px border, and the selected one keeps a 6% white fill while focus is in the
  rows. NOSTALGEX PRO and the DISCORD and RATE rows are off there
  (`SettingsFeatures`) and aren't here.
- **The pane** (`SettingsContainerView`): the tab's 16x16 pixel icon at 96 px
  (the Apple TV's own files, `images/look/settings_hero_*.png`, drawn 1:1 since
  both UIs are FHD), its title at 34 and its one line at 20, pinned at the top;
  a divider; the rows scroll under it. The lines are the Apple TV's word for
  word, except SUPPORT NOSTALGEX, whose tab there is a star rating and tip tiles
  a Roku can't do: the Roku keeps its QR card and its own line.
- **Keys** (`NxSettingsKeyAction`): Settings opens on the rail at SUPPORT
  NOSTALGEX. Up and Down on the rail swap the hero and rows at once, with no
  press; Right or OK goes into the tab's first row (a tab with none, SUPPORT
  NOSTALGEX, leaves focus on the rail); Left or Back from a row goes to the
  rail, an open language or quality list folding first, as it did; Back on the
  rail leaves Settings. Moving between tabs saves and rebuilds nothing: the
  server, franchise and collection choices are saved once on the way out, as
  before, and a package switch still builds behind Settings. A package still
  building reads BUILDING when its tab is opened again; each tab opens scrolled
  to the top.
- **CHANNELS & BUNDLES** (`SettingsChannelsView`): a list of three link rows,
  CHANNEL BUNDLES, FRANCHISES and MY COLLECTIONS, each with its value on the
  right (`NxChannelsLinkValue` in `source/guide/SettingsChannels.brs`: "n ON",
  and FRANCHISES OFF while its switch is off), then WATERSHED. OK on a link
  opens its page in the pane, scrolled to the top on its first row, under the
  tab's hero. Back inside a page steps up to the list, onto the row that opened
  it; Left goes to the rail and leaves the page on show, so Right comes back
  into it; picking another tab puts the tab back on its list. The values count
  this visit's switches, as the Apple TV's list reads its live state. A page
  holds its section's rows from when the tab was one scroll, headings and
  notes included: CHANNEL BUNDLES every bundle but FRANCHISES, with the amber
  counts; FRANCHISES the switch, its notes, ADD ALL / REMOVE ALL and the one A
  to Z list; MY COLLECTIONS its note and the OTHER COLLECTIONS fold-out. Before
  any collection is read MY COLLECTIONS has only its note, so focus has no row
  there and Back or Left leaves it; the Apple TV's page always has its SCAN MY
  COLLECTIONS button, which the Roku doesn't have (collections are read with
  the library). The Apple TV's SCANNING value doesn't apply for the same
  reason.
- **Where each row went:** PLAYBACK & PICTURE has RETRO MODE, GUIDE TEXT SIZE,
  STREAM QUALITY, SUBTITLES, the two languages, then WATCH HISTORY with SHOW NOW
  PLAYING and MARK WATCHED (from CONNECTION, as on the Apple TV). CHANNELS &
  BUNDLES has the link rows and pages above. SERVERS &
  ACCOUNTS has the servers, RESCAN LIBRARY and SIGN OUT (still two presses;
  the Apple TV's DISCONNECT is one). ABOUT has VERSION as a row and LINKS with
  the Apple TV's five lines (`source/guide/AboutLinks.brs`: DISCORD, WEBSITE, WEB TUNER, ROKU, GITHUB, each an address to read),
  all focusable with nothing to press, as there (#282). The CONNECTION heading
  and the footer line are gone. The accent is Settings' cyan (BrandCyan,
  `0x00D4FF`), not the Roku's yellow.
- **Sound.** The playing channel is muted while Settings is open, as there
  (`GuideView.openSettings`).
- **Left out:** the rail's SF Symbol icons (the rows are a bar and a title), the
  glow and scanline texture behind the rail, the fade where rows slide under
  the hero, the rounded corners, and the cross-fade between tabs and pages. A
  link row's chevron is a ">" after its value. LIBRARIES and the iCloud sync
  row have their own parity rows.

While the FRANCHISES package is on, a collection that is a franchise the
package already carries folds into it. It leaves the list and never gets a
channel. This follows the Apple TV app's `FranchiseCollectionFold`, since
franchises here do. The web tuner's `foldTarget` takes the stock classics
only, with the name match, the manifest overlap and 60% of the collection
already in the pool. The Apple TV app adds the found franchises (CH 310 up,
switched on or not) and the dictionary: enrichment's TMDB collection ids
first, then the collection's title. A collection that holds shows folds only
into a franchise that already airs an episode of each show. Given the stock
classics and no dictionary, the port answers as `foldTarget`, which the
vectors check. With the package off, nothing folds.

In a build without enrichment a film has no TMDB collection id, so only the
dictionary's film titles and name tokens place films, and no franchise is
found that the dictionary doesn't list. Text is walked by code point with letter ranges
written out, where upstream uses grapheme clusters and `\p{Alphabetic}` (the
file header has the details). No result in the golden file or the generated
edge cases differs.

Enrichment follows the web tuner's `nostalgex-enrichment.js`: the
local cache, then upstream's shared Supabase cache, then TMDB and OMDb
through upstream's relay, asked as `X-Nostalgex-Client: roku`, which the
maintainer agreed to ([Discussion #8](https://github.com/chadMueller/Nostalgex/discussions/8#discussioncomment-18953180)). Records attach as
`item.enrichment`, which the filter and the franchise builder already read.
The library load builds the guide from the caches first and rebuilds only if
the relay or OMDb added anything. Where it differs from upstream, and why, is
in the header of `source/enrich/Enrichment.brs`.

It is in a build only when `.env` sets `NOSTALGEX_ENRICHMENT=on` with
`NOSTALGEX_SUPABASE_URL` and `NOSTALGEX_SUPABASE_ANON_KEY`. `scripts/deploy.sh`
then writes them to `data/enrichment.json` in the zip, never in the repo.
Builds use the web tuner's Supabase project
([Discussion #8](https://github.com/chadMueller/Nostalgex/discussions/8#discussioncomment-18982798)),
and the relay is asked only on a cache miss, since OMDb's free tier is 1,000
requests a day across every client
([the same thread](https://github.com/chadMueller/Nostalgex/discussions/8#discussioncomment-18961197)).
Without that, rules that need enrichment behave as on an Apple TV with no
record: keyword and network matches don't fire, production companies match on
Plex's studio alone, and the IMDb gates leave FOREIGN FILMS and CULT CLASSICS
empty.

First run on a TV, 2026-10-15, with the Supabase project from the live web
tuner's meta tags: of 894 TMDB ids, 880 came from the shared cache and 14
through the relay as `roku`, none failed, and the remote step took 1.7 s.
FOREIGN FILMS appeared on screen. CULT CLASSICS stayed hidden, which is
`minItems` at work if fewer than three cult-keyword films have 30,000 IMDb votes.
OMDb found 0 candidates for its 2 gated channels, so the relay's `omdb/`
route is still untried. On a first launch the console prints `ReadAsciiFile:
file open for read failed` from `NxEnrichFileCache`. That is the firmware
noting the local cache file doesn't exist yet, and the code treats it as
empty.

**Cost on device:** about 0.16 ms per item-channel check (186,144 in 29.7 s on
a TCL 55R617). A 5,000-item library across 131 channels is roughly 100 s, so
the app filters in a Task node, and keeps the last build's guide and pools
between launches (`components/LibraryTask.brs`): a day-old guide is
rescheduled from the saved pools in seconds while the full build runs behind.

## When a programme won't play

After upstream's ladder (issue #57). A start that errors, or shows no
picture by its deadline (15 s direct play, 20 s a server stream, 40 s for a
4K one), moves down a rung at the same point in the airing: direct play to
the server stream; a server stream that errors gets one retry, unless
direct play came first; a server stream with no picture goes to the 1080p
stream (Plex 12 Mb/s with no HEVC, Jellyfin and Emby 8 Mb/s at 1920 wide).
When nothing is left, a card says why for five seconds, amber for the
server and red for the file or the TV, and the next programme starts. The
fifth failure in a row on a channel stops it with "Nothing on this channel
will play right now" until the viewer tunes; OK on it tries again.

Where it differs:
- A picture is the Video node reaching `playing`. Roku reports no decoded
  frames, so a stream that plays sound over black counts as a picture.
  Upstream's 4 s `play()` nudge isn't ported.
- The retry waits 3 s, not 300 ms, as the port's one retry always has.
- Roku's player gives no HTTP status (an HTTP error read `errcode` 2) and,
  with the server stopped, no error at all: it buffered until each deadline.
  So the server is asked, as upstream's `StreamFailureProbe` does, before a
  no-picture step and before the card: a refusal or no answer ends the
  ladder there, with that as the reason. An error steps down at once, so a
  refusal that lasts a moment still gets its retry.
- A server stream Emby couldn't make (its file gone) ended as `finished`,
  which the guide otherwise takes for a join past the end of a short file.
  It is asked about first, and hands over only if the server answers.
- Starvation after a picture: below.

Measured on the 43S45 against the lab Emby (2026-10-23), with 10-minute
clips, on this build:
- Emby stopped mid-programme: the programme already playing errored (-5,
  the connection cut mid-file), and its server stream ended unplayed with a
  probe answering -7 (couldn't connect). On the build before the rebase
  onto #80 it never errored, and buffered until its slot ended (a stall
  after the picture, issue #59); two runs on earlier builds errored as this
  one did. Either way each later start gave up after its 15 s deadline and
  a -7 probe, card "Can't reach your server", and the fifth stopped the
  channel. While stopped it tuned and probed nothing in 20 s; with Emby
  back, OK showed a picture in 0.8 s (0.9 s before the rebase). A build
  without the probe took about a minute a programme on the same test,
  through the 1080p stream, and blamed a slow server.
- A file taken off the disk: direct play errored (-1), the server stream
  ended unplayed, and the probe walked master 200, variant 200, segment
  500: card "Your server wouldn't start this one", then the next programme.
  Emby answers 500, not 404, for the missing file.
- The 1080p rung's request, sent to Emby for a 4K H.264 file, came back
  re-encoded to 1920x1080 4:2:0 with stereo AAC; a 4:4:4 file, on an
  earlier build, came back 4:2:0 as well. On the TV it wasn't reached by
  codec: the 43S45's player ran 4K 10-bit H.264, 4K AV1 and 4K 4:4:4 H.264
  as stored, position advancing (the screen wasn't seen).
- Not exercised on a TV: the retry (no first server stream errored), the
  40 s 4K deadline, and Plex or Jellyfin.
- Once, on the build without the probe and with Emby stopped, the render
  thread stalled for about ten minutes during a 1080p start (the guide's
  clock stopped; no BrightScript was running). It came back after Emby was
  started again, and didn't recur in the later runs.

A server stream whose retry errors too (issue #184, 2026-11-04). After the
retry's error the server is asked (`failAttempt`), and Roku's player says
`finished` right after. That `finished` used to hand over to the next
airing, a fresh start with its own retry, so the answer was dropped and a
stream the server answers for but the player can't play went from
programme to programme with no card. A `finished` while the server is
asked after an error (`probingAfterError`) is now ignored, as one after the
card is. Measured on the 43S45 against Plex (5,470 items), with a scratch
launch switch that broke the player's copy of channel 2's server stream
and left the probe's: main, in 40 s, 21 tunes, 10 hand-overs, no card; this
build, in 40 s, 9 tunes and four cards, each "1 in a row" up to 4, and the
fifth at 42 s stopped the channel with its card up, nothing tried in the
next 29 s. Jellyfin and Emby go another way (the stream ends unplayed, and
the server's answer is read as a short file's end), not changed here.
An end the server answers for after the start failed (issue #184's
Jellyfin and Emby way, 2026-11-04). Their server stream can end unplayed,
so the server is asked; the player then ends again (an error), which
`failAttempt` couldn't act on with the probe under way, and the server's
200 was read as a short file's end, so the next airing started fresh.
`failAttempt` now marks the probe (`failedWhileAsking`), and
`NxProbeAnswerAction` makes such an answer a failed start: the next rung,
or the card. Measured on the 43S45 against the lab Emby as `nxlab`, with
a scratch launch switch that broke the player's copy of every stream of
channel 7 and left the probe's: main, in 40 s, 106 tunes and 53
hand-overs, no card, 26 of them this way and 27 the Plex way (#199). This
change alone: every end the server answered went on down the ladder
instead, and the 1080p stream's failure then handed over the Plex way (41
in 40 s). With #199 as well, on Emby: 12 tunes and five cards, the fifth
at 31 s, then nothing tuned in the next 10 s. The cards said "Your server
wouldn't start this one": the 1080p stream's first segment answered 500.
On the lab Jellyfin: five cards in 41 s.

**A stream that starves after its picture** (issue #59, after upstream's
`PlaybackStarvation` and `handleStarvation`). Once a start has played, the
playhead is read once a second: under 0.25 s of progress for 3 s is a stall,
and three stalls in 120 s, or one of 20 s, is starving (not in the first
second of progress, nor in an item's last 5 s). Direct play then moves to
the server stream and a server stream to the 1080p one, from where it got
to; the 1080p stream starving too gets "Your server couldn't keep up" with
no probe, upstream's first-ranked card. Each start gets a new monitor. As
upstream, the playhead decides, not `bufferingStatus`.

Measured on the 43S45 against the lab Emby (2026-10-23), on this build,
with Emby limited to one CPU through its cgroup's `cpu.max`, and a 10-minute
4K H.264 clip at 23.8 Mb/s with Opus audio swapped into the Lab, so it went
through the server re-encoded at 3840:
- Re-encoding that clip on one CPU, measured off the TV, ran at 0.63x real
  time at 4K and 0.67x at 1080p (two CPUs: 1.12x and 1.24x). Decoding the
  4K source is most of the work, so the 1080p rung barely helps on it.
- Started under the limit: the 4K stream starved at 105 s (2 stalls, the
  longest 20 s), the 1080p stream took over from 105 s and starved at
  235 s, card "Your server couldn't keep up", then the next programme.
- The limit lifted as the 1080p stream started (from 39 s, after the 4K
  one starved there): Emby re-encoded at 1920x1080, `-maxrate` 8 Mb/s, and
  it played on with no further stall for 3 minutes, position advancing.
- A programme already playing when the limit came on didn't starve: Emby
  had re-encoded the rest of it at full speed before the limit.
- Not exercised: a slow network (no root on the test box to slow it), so
  direct play starving, and Plex or Jellyfin.

Home leaves a server stream running until the next launch stops it (the
stop address is kept in the registry). An exit hook in `source/main.brs`
was tried and sent nothing, on Home or on Back: the app is gone before
the screen-closed event is acted on.

## When the server goes quiet

After upstream's stall watch (issue #61). While a server's library is
read, nothing coming back for 60 s puts "Still waiting on your server"
and STOP WAITING on the loading screen; 210 s stops the scan. A stop ends
the request waiting within a quarter second and the guide builds from the
items already read; with none, the load fails with upstream's message.
Under a guide already on screen nothing shows, and a refresh stopped part
way is dropped, as upstream's.

Where it differs:
- Progress is any change in the loading screen's step, detail line or bar,
  or any server answer (2xx) during the scan. Upstream's sample is its
  phase, section and item counters and detail line.
- A server stopped part way isn't saved, so the next load reads it again,
  where upstream marks the library stale for its refresh. The Roku reads
  the library only at launch, so "finishes the rest later" means the next
  launch. That server's collections aren't read that time.
- Upstream's "Retry" is "press OK to try again", the Roku's error screen.
- A Roku request gives up on its own, three tries at a 15 or 30 s
  timeout, so one stuck request ends within 90 s and the scan goes on
  without it, as before. 210 s takes several in a row with nothing
  answering, such as a TV library's episodes.

Measured on the 43S45 (2026-10-23), through a proxy in front of the lab
Emby that held chosen requests. In the first two runs the TV library was
the proxy's own, ten shows whose episode requests never answered, added to
the Lab library's 16 films:
- STOP WAITING was on screen 72 s after the last answer (not yet at 63 s;
  the watch looks every 2 s). Pressed, the guide was up about a second
  later, built from the 16 films.
- Left alone, the scan stopped 210 s after the last answer and the guide
  came up with the 16 films; under a saved guide the same stop left that
  guide on screen. After either stop the proxy saw one request, sent at
  the moment of the stop, and none after.
- With the libraries list held, STOP WAITING gave upstream's "Stopped
  waiting. Nothing had come back from your server…" error.
- Pages answering 25 s apart, 100 s in all (the proxy asked Emby for 5
  items a page): no STOP WAITING in screenshots every 6 s.
- Not exercised on a TV: Plex, Jellyfin, a stop between two servers, and
  the 210 s stop with nothing loaded.

Under the screensaver (2026-11-04). The Roku pauses the whole app while
its screensaver runs: no requests, no timers, no output. Its clock keeps
counting. On the 43S45 (wait 10 min) a slowed Jellyfin load sat paused
39 min, and the first look after a button woke the TV read it as 210 s
of quiet and stopped the scan with 4 items read: NO CHANNELS FOUND. So:
- The loading screen holds the screensaver off with a hidden `Video`
  node's `disableScreenSaver` (`LoadingView.xml`). The same slowed load
  then ran 23.8 min, 25.5 min without a key and no screensaver, and
  finished with every item.
- `NxStallSkipPause` (`source/util/LoadStall.brs`): a look 20 s or more
  after the last one is a pause, and the gap isn't counted as quiet.
  Upstream's watch compares wall-clock `Date()`s and has no such check.
  Cases only; no pause has happened on a TV since the hold.

## A way out of a load

After upstream's #150. START OVER is under every load the viewer waits on,
quiet, and asks first: the first * shows "START OVER?" with upstream's
line, a second * signs out (stopping the load) and the connect screen comes
up; OK or Back keeps loading. A registry marker (section `launch`) is set
when such a load starts and cleared when the app lives to see it end: the
guide up, an error, a sign-out. Still set at the next launch means the app
closed inside the load, crashed or sent Home. Two in a row, and the launch
shows LOADING DIDN'T FINISH instead of a third load: OK tries again with the
count reset, * starts over. A refresh behind a guide on screen carries no
marker; a saved guide shown first, or a load the app stops (a rejected Plex
sign-in drops it), clears it without resetting the count. The channel played
from the cold-boot seed (below) is no guide: its load keeps the marker.

Where it differs:
- The Roku has no focusable button on the loading screen (MainScene holds
  the focus and OK is STOP WAITING), so START OVER is the * key, as on the
  sign-in and error screens, and the confirm is the second press, as
  Settings' SIGN OUT. * already signed out during a load before this, with
  its hint hidden under the loading screen; now it asks.
- LOADING DIDN'T FINISH is the error screen's prompt and hint, OK and *,
  not two buttons.
- It names the kind of server (Plex, Jellyfin or Emby), as the sign-out
  hint does, not the server's own name.
- The count resets when a load behind a saved guide finishes too
  (`refreshed`), where upstream resets it only after a load it tracked.
- Not ported, and not needed: the reinstall check. tvOS keeps keychain
  items after an app is deleted. A Roku's registry belongs to the developer
  key, and deleting the only channel with that key cleared it.
  On the 55R617 (OS 15.3.4, 2026-11-02), a test-data 1.0.10 build signed in
  to Emby kept its sign-in when installed over the top, and after a delete
  through the developer installer and a fresh sideload it opened on CONNECT
  YOUR SERVER. That was a sideload; the store app wasn't tried.

Pressed on the 43S45 (OS 16.0.4, 2026-11-02), a test-data build (this work on
main `54cb410`) signed in to the lab Emby, with a scratch 40 s hold in the library step and saved guides
off so each launch waited on its load:
- `* START OVER` under the step rail; * showed the confirm, OK and then Back
  each put the line back with the load still running.
- Home during the hold, relaunch: `1 in a row`. Again: `2 in a row`, and that
  launch showed LOADING DIDN'T FINISH and started no load.
- A load that finished just before Home counted nothing.
- OK there loaded again; ** during that load signed out to CONNECT YOUR
  SERVER with no error after it, and the next launch read 0 in a row.
- Before one review change: a load the app stops (`releaseLibrary`) clears
  the marker too. None of the steps above stopped a load that way except
  START OVER, whose sign-out clears it anyway.

## After a power loss

The Roku's own (#155); the Apple TV app has nothing like it to port. The
saved guide, pools and library live in `cachefs:`, which is RAM, so a TV that
lost power came back to a full scan behind the loading screen. Each build,
and each new hour on a TV left on, also writes the next airings of the
channel a launch opens on to the registry: the first in the guide, or with
OPEN ON LAST CHANNEL on (#230, below) the channel the viewer last tuned while
it is still in the guide. A channel change or the switch moves the seed at the
library task's next 30 s re-check (`LibraryTask.followSeed`); a remembered
channel with no airing to save (a WATERSHED hold) leaves the seed it had
(`source/guide/ColdBootSeed.brs`, section `seed`): as many whole airings as
fit in 10 KB from the one on now, each the guide block less its summary.
It is written only when it changed, and keyed to the build, as the saved
filter results are.

A launch with no saved guide and no saved pools, on the build that wrote the
seed, shows a guide of that one channel and plays it while the library loads
as a first load would: its errors and stops are a first load's, and the
LaunchGuard marker stays. When that load's guide goes up, the tuned airing
carries on if the guide airs the same programme on the channel
(`GuideView.onGuide`'s refresh check) and is retuned otherwise. Until then SETTINGS and the sidebar say
STILL LOADING YOUR LIBRARY, since the seed has no packages to list, and a
launch deep link waits for the full guide as before. So does a deep link that
arrives while the seed's guide is up and names any channel but the seed's own
(#203, `NxDeepLinkWaits`): MainScene keeps it and hands it to the full guide
when that replaces the seed's. A link for the seed's own channel goes to the
seed's guide at once. When the seed's last
airing ends first, the loading screen comes back; a load that fails takes
the seed's guide down and shows its error. Sign-out clears the seed with the
other caches.

**OPEN ON LAST CHANNEL (#230)**, as `LaunchChannelMemory.swift` and
`scripts/nostalgex-last-channel.js`: `source/guide/LastChannel.brs`. On unless
switched off (PLAYBACK & PICTURE, after AUDIO LANGUAGE), per TV, in the
registry's `player` section (`openLastChannel`, and `lastChannel` as the
channel's id and name), sent nowhere. `GuideView.viewerTune` saves the channel
on a tune the viewer makes: OK in the guide, Left and Right in full screen and
a pick in the mini strip, whether the switch is on or off. The first channel
after a load, a rebuild's resume, a deep link (the Apple TV has none) and a
hand-over are the app's tunes and are not saved. The first guide of a launch
opens on it after a launch deep link and a rebuild's resume, and only when a
channel in the guide has the same id and the same name; otherwise channel one,
as before. Sign-out, and a fresh sign-in over another account's saved library, clear the channel
with the caches (`NxClearAccountCaches`) and leave the switch. The Roku has no
demo mode, so the Apple TV's demo cases have nothing to port.
Pressed on the 55R617 (OS 15.3.4, 2026-11-09), a test-data build of `3690863`
with a scratch wipe switch like #155's, on the lab Emby: a relaunch opened on the
channel tuned before it (CH 6, not the first, CH 3); a launch with the
`cachefs:` files wiped tuned CH 6 from the seed 1.1 s after the app started; with
the switch off the seed went back to CH 3 and the launch opened there. The
save on a tune took 31 to 41 ms on the render thread (four tunes).

Pressed on the 43S45 (OS 16.0.4, 2026-11-03), a test-data build of this work
on main `84bac18` signed in to the lab Emby (5,509 items, 30 channels), with a
scratch launch switch that deleted the `cachefs:` files a power loss takes
and kept the registry:
- A full load saved 10,195 bytes for CH 3, the first channel; the wiped
  launch found 18 of its airings still to come.
- After the wipe, CH 3 tuned 1.0 s after the launch, at its place in the
  airing. The load took about 25 s more, and its guide went up with no
  second tune: the same film went on playing.
- With the seed cut to one airing joined near its file's end and the load
  held for 120 to 150 s by a scratch switch, the file finished and the
  loading screen came back, then the full guide when the load ended (three
  runs; on the first, two screenshots came back black while the node tree
  held the loading screen, and both later runs' screenshots showed it).
- With the load failing 15 s after the seed went up, the error screen
  replaced the seed's guide and the player closed.
- OK on SETTINGS showed STILL LOADING YOUR LIBRARY.

Deep links on the seed's guide (#203), pressed on the 43S45 (OS 16.0.4,
2026-11-05) with this work on main `2b71559`, signed in to the lab Jellyfin
(17 channels, the seed CH 3), with the same wipe switch. Times from the
launch:
- A link for CH 14 sent at 2.3 s and again, on a second launch, at 16.0 s:
  "waiting for the full guide", CH 3 stayed tuned, and CH 14 tuned 0.5 s after
  the full guide went up (24.4 s and 24.7 s).
- A link for CH 7 after the full guide was up tuned it 0.2 s later.
- A launch link for CH 14: the loading screen, no CH 3, and CH 14 at 24.3 s.
- A link for CH 3, the seed's own, went to the seed's guide at once, with no
  wait and no retune.

Not tried: a real power cut, which also brings the network up from cold; a
Plex sign-in; the hourly re-save on a TV left on; Left for the sidebar, and a
launch deep link, on the seed's guide.

Registry room (2026-11-04, the 43S45). Registry space is charged at far
less than a value's length, as if stored compressed. A throwaway build filled
its own sections with a heavy setup (5 Plex servers and the picker's copy,
40 bundles, 100 franchises on and 100 off, 300 collections on: 15,001 bytes
of ids, which took 1,656). From 32,273 bytes free, the setup took 3,593 and
a 10,211-byte seed of random hex text 2,864, leaving 25,816. With the seed in place, 3,000 collections
still wrote. Stored uncompressed, a 10 KB seed would still leave about 18 KB
on that setup, so the seed writes without a reserve check.

## The connect screens

Ported from upstream's sign-in redesign: the same screens, order, focus
defaults, words and colours, and the same number of presses or fewer
(measured on a Streaming Stick Plus, 2026-10-21, typing counted as 2 presses,
open and close, as upstream counts):

| Path | Apple TV | Roku |
|---|---|---|
| Plex (code entered at plex.tv/link) | 1 | 1 |
| Jellyfin, Quick Connect | 2 | 2 |
| Jellyfin, password | 8 | 8 |
| Emby, server found on the network | 7 (4 with no password) | 7 (4) |
| Emby, typed address | 11 (8) | 10 (7) |

The Roku counts in brackets, for a user with no password, follow from the code
(the tile press signs in); the test server had no such user.

Where the Roku does it differently:
- **Text fields.** The field is drawn as upstream's (a dark well with a cyan
  frame and glow when focused, a dim well with a grey edge when not); OK on it
  opens the TV's own keyboard (`StandardKeyboardDialog`), as a Roku channel
  can't take text any other way. Closing the keyboard moves on as on the
  Apple TV: its OK is upstream's Done (on the password it signs in), Back
  keeps what was typed and moves to the next control. Long text is cut at the
  end, not the start.
- **Shapes.** Rounded corners and glows are nine-patch art
  (`scripts/look-images.py`), tinted on the TV. Focus moves at once: the
  slab's growth isn't animated. Labels have no letter spacing on Roku, so
  captions and buttons sit a little tighter; the sign-in codes are spaced
  digit by digit.
- **The search.** One limited broadcast to 255.255.255.255:7359, for 3 s.
  Upstream also sends a directed broadcast to each interface's subnet. Roku
  has no Local Network prompt, so there is no second search after one.
- **No demo mode.** The store's test credentials stand in for it.
- **The logo** is the port's own wordmark.
- **The Plex library picker** starts on CONTINUE and has the connect screens'
  look, as upstream's now does. It shows five rows; with more, a faded arrow
  above or below them says the list goes on (#381).
- **Words** say Roku where upstream's say Apple TV, and "Wi-Fi" has a plain hyphen.
- **plex.tv unreachable at launch.** With a saved sign-in and the guide up, the
  launch check keeps its own line ("then press OK to try again"): that screen
  isn't the connect screen, and OK is its retry. Every Plex error during
  sign-in shows on the first screen, as upstream.

## The guide's look

The guide follows the Apple TV app's views at upstream f51e72b, measured at
1920x1080, where both draw 1:1. Since c2f32e6 upstream changed nothing on
that screen except its App Store rating banner, which a Roku has no use for.
What SceneGraph can't draw is an image from `scripts/look-images.py`: the
rounded outlines and their glow, tinted per channel with `blendColor`, the
badges' rounded frames, the CRT scanlines and vignette, the
tuning snow and the OSD's gradient. The bolt, gear and star are drawn there
too, since SF Symbols can't be bundled and no bundled font has a star.
SwiftUI's letter spacing (`.tracking`) is a Label per character, which works
because both fonts are monospace.

RETRO MODE's 4:3 crop: Roku's Video only letterboxes, so in the guide it is
sized 16:9 at the box's height, centred on the box, with the panel drawn over
its left overflow and the right running off the screen. A 4:3 file fills the
box exactly.

Full screen keeps the whole picture: a 4:3 file has bars at its sides, where
`PlayerView`'s `.resizeAspectFill` fills the Apple TV's screen and crops the
top and bottom. The guide's trick didn't carry over: with the Video
overflowing the screen above and below (1920 x 1440 at y = -180), the whole
screen shook and glitched on a 4:3 episode, on a 43S45, Roku OS 16.0.4, on
2026-10-24.

Three differences are on purpose:

- On the Apple TV the grid's header overflows (220 + 12 + 4 x (425 + 14) =
  1988 px), which centres the rows about 30 px right of where
  ChannelGuideView's comments put them. The port keeps rows and header lined
  up at the 220 px column.
- Full screen follows PlayerView's remote: Left and Right change channel,
  Up opens the mini channel strip, Down the Now Playing panel, Back closes
  either, then returns to the guide. The panel has CC, then SUBTITLE
  LANGUAGE and auto subtitles when the film has subtitles, the audio tracks,
  then AUDIO LANGUAGE when there are two or more, RETRO MODE, STREAM
  QUALITY, the sleep timer and playback information, in upstream's
  `programRows` order (`source/guide/NowPlayingLayout.brs`). A language row
  opens upstream's two-column list, and a choice applies to the film playing
  (#118); a STREAM QUALITY level is saved for the next programme (#65). It
  leaves out OPEN IN PLEX, which has nothing to act on here. OK flashes the
  OSD rather than leaving.
- STREAM QUALITY, in Settings and the panel, is upstream's
  `StreamQuality.swift`, its five levels held to
  `scripts/stream-quality-golden.json` (`source/util/StreamQuality.brs`,
  `tests/StreamQualityTests.brs`). High, Medium and Low cap the server
  stream on every server and, on Jellyfin and Emby, direct play too; Auto
  and Maximum ask as the port always has, as the web tuner keeps its own.
  Away from home (upstream's `isLikelyLocalServer`), direct play stays
  under the level's remote ceiling, 20 Mbps on Auto and none on Maximum.
- An airing hands over as `advanceToNextItem` does: when its file ends,
  the next one starts from its beginning, so an episode running past its
  whole-minute slot plays to the end (`source/guide/Advance.brs`, cases in
  `tests/AdvanceTests.brs`). Unlike upstream, the clock takes over anyway
  five minutes past the slot, so a stream that never reports finishing
  can't hold the channel. For that clock, a pick that skips a title another
  channel has on, and lands on an airing already over (the entry after the
  title's first in the window), airs as from now for its slot's length;
  upstream has no clock to confuse.

## Parity is proven, not eyeballed

When someone built a Fire TV fork, upstream checked its ordering and day-packing
against the JS "byte for byte". Its channel filter diverged on 22 channels, and
upstream asked for filter golden vectors before deciding where the fork would
live (upstream `docs/DEVLOG.md`, 2026-10). This port does the same from the start:

- `tests/gen-vectors.mjs` runs upstream's own engine from the repo the port
  lives in (`roku/..`; `$NOSTALGEX_DIR` overrides it) and writes
  `tests/vectors/schedule.json`. It carries upstream's Swift-made vectors
  verbatim, refusing to run if the JS no longer agrees with them, and adds
  its own: the RNG on its own, premiere slots (non-ASCII keys included), every
  ordering stage on a pool built to reach each branch, and twelve whole days
  through `packDay`, filler loop and both seams included. `tests/gen-filter.mjs`
  writes `tests/vectors/filter.json`: every real channel, plus synthetic ones
  from upstream's filter smoke test, over a library built from the channels'
  own rules (a match, a near miss and real manifest claims for each), under
  two pinned clocks, the second as an Emby library (Dolby Vision profile 5
  goes on no channel there). It reaches every reachable line of upstream's
  filter.
- Reaching a line is not telling two rules apart: at 805c33e the generated
  filter vectors passed with the old substring locks as well as the
  whole-word, own-title ones. Upstream's `scripts/filter-golden.json`,
  vendored unchanged as `tests/vectors/filter-golden.json` and read by
  `tests/FilterGoldenTests.brs` as `nostalgex-filter-golden-smoke.mjs`
  reads it, does: the old locks fail two of its cases (Santana on HIGH
  ROTATION, "Holidays (2016)" on FRIGHT NIGHT).
- Franchises are checked against upstream's own golden file,
  `scripts/franchise-golden.json`, copied unchanged by `gen-vectors.mjs` to
  `tests/vectors/franchise-golden.json` and read as upstream's
  `nostalgex-franchise-smoke.mjs` reads it. `tests/gen-franchise.mjs` adds
  `tests/vectors/franchise.json` from upstream's builder: non-ASCII titles and
  tokens, combining marks, full-width digits, case mapping across Latin,
  Greek, Cyrillic, Armenian and full-width scripts, and found names that only
  sort and upper-case right by code point.
- `tests/gen-enrichment.mjs` writes `tests/vectors/enrichment.json` from
  upstream's enrichment module: TMDB, OMDb and Supabase parsing over odd
  documents, work items, the OMDb gates from the real channels and the UTC
  quota clock. `tests/EnrichmentTests.brs` adds the cases of upstream's
  `nostalgex-enrichment-smoke.mjs` (batching, the caches and TTLs, the OMDb
  budget and backoff, end to end) over a stub network.
- `tests/gen-mediabrowser.mjs` lifts `fetchJellyfinLibraryFromServer` out
  of the repo's `plex-tuner.html` and runs it with `fetch` stubbed over the
  saved server answers in `tests/fixtures/mediabrowser-server.json`, writing
  `tests/vectors/mediabrowser.json`: the requests and items the port's scan
  must match.
- What airs, and when, is checked against upstream's
  `scripts/schedule-parity-golden.json`, which
  `NostalgexTests/ScheduleParityTests.swift` makes from the Apple TV's own
  scheduler, guide, conflict rule, tune and advance code, and which
  `npm run test:schedule-parity` holds the web tuner to. Copied unchanged to
  `tests/vectors/`, it is read by `tests/ScheduleParityGoldenTests.brs` in
  the same walk as upstream's `scripts/schedule-parity-dump.mjs`, with every
  fixture item through the port's own loader: Plex, Jellyfin and Emby items,
  New York's 25-hour day, London's 23-hour one and Santiago's day that starts
  at 1 AM. Two Apple TV rules it pinned down that a block-by-block reading
  misses: a day's last programme can run past midnight, and from midnight
  the window reads the new day only, so its first programme is the one on;
  and on a day that starts at 1 AM the window stops at the next midnight.
  Rounding minutes, the highest channel id keeping a title, a next pick that
  ignores other channels, or a window that runs past that midnight each fail
  it (21 to 120 of its 314 checks).
- `tests/run.sh` runs upstream's franchise, filter-golden, collections and
  season smoke tests, regenerates every vector from the same tree as
  `data/`, then runs them in the off-device interpreter. Nothing is pinned: a
  change to the engine or the data that the port doesn't follow fails the
  run, and the `roku` CI job. `tests/tools/check-includes.py` fails it when a
  component calls an `Nx` function none of its scripts load, which
  BrightScript only finds when the call runs.
- `scripts/deploy.sh --test` runs the same suite on each TV in `ROKU_HOSTS`.
  **The TV run is the one that counts**, for the reason below.
- A divergence is a bug here, never a fix to the vectors. The vectors are
  never edited or committed; they always come from upstream's code.

## Checked live, against the real server

Vectors prove the logic. They can't prove that the TV reads Plex the way the
web tuner does, so `tests/live/` checks that against a real server:

- `tests/live/plex-link.mjs` links this computer to Plex by plex.tv/link code
  and keeps the token in `.env` (git-ignored, mode 600).
- `scripts/deploy.sh --live` puts `tests/live/LiveMain.brs` on the TV. It
  loads the signed-in library and prints fingerprints: a SHA-1 prefix per
  item, and one per channel for its pool and today's schedule. It prints no
  token, URL or metadata.
- `tests/live/compare.mjs` runs upstream's own loader, lifted unchanged from
  `plex-tuner.html`, against the same server, then upstream's filter and
  schedule at the TV's clock, and diffs the two.

The loader differs from upstream only where no result depends on it. Items
carry a server index, not the server's token, and no `serverID`: server
collections key items by the index instead. The display string `meta` is
built by the guide. Shows' episodes are fetched five at a time, as
upstream's are, and kept in show order; other requests run one at a time. Like upstream, it asks
Plex for `includeGuids=1`, which is what gives items a TMDB id for the
membership manifest, and episodes take their show's id.

`compare.mjs` runs upstream from the repo the port lives in (`roku/..`), the
same tree `data/` links to.

`tests/live/collections.mjs` checks server collections without a TV. It loads
the library with upstream's loader and reads the collections with upstream's
module, recording every response. It builds the list and channels as the web
tuner does, with every collection switched on. Then it replays the responses
through the port in the off-device interpreter (`tests/live/LiveCollections.brs`)
and diffs the two line for line. The recording goes to
`out/live-collections.json`. It checks how the port reads the responses and
the port's collection logic. It does not check the TV's own requests.

First run, 2026-10-16: 67 collections on one server, all in the movie
library, none holding shows. 26 had 3 or more films. 11 of those folded into
a classic, and 15 became channels from CH 500. The port matched line for
line. Collections of shows are checked only by the vectors and the transcribed
cases until a server has one.

The maintainer's device report (Discussion #8) was checked on both TVs on
2026-10-16, at `f237f6c`. With 70 channels built from 5,363 items, saving the
pools used 16% of the app's memory limit, and 35% while the saved guide was also
showing. The pools file was 30 MB, too big for `ReadAsciiFile`, because
`k <> "basePool"` never matched an iterated key (they come back lowercased)
and every pool was written twice. Fixed, it is 3.5 MB (1.6 MB with 39
channels), and restoring a day's guide from it took 5.6 s at 34% of the limit. Deep links sent over ECP for channels 1 to 8 tuned seven of them fullscreen; the one for 5 tuned nothing (most likely no CH 5 in that guide: see the deep-link check below). A
transcoded film joined 70 minutes in had Plex's transcode window at minutes
70 to 81, not at 0:00. Still unseen: the SERVER rows (both TVs reach one
server, so the rows don't show) and the sign-in code changing after 5 minutes.
`*` in the guide was pressed on a TV and did nothing, as intended.

Deep links and Back (#116), on the 43S45 (Roku OS 16.0.4) and the 55R617
(Roku OS 15.3.4), 2026-10-28 at `ba56e54`, a test build signed in to the test
Emby's full library (5,383 items, 23 channels: 3, 4, 6-9, 11-19, 137-144). On
each TV, a link for each of the 139 channel numbers in `channels.json`, sent
while the app ran, tuned each channel in the guide fullscreen within 1.2 s,
all but 141 (below); every other number left the guide as it was. Each guide
channel's link sent at launch from the home screen did the same in 1.8 to
3.5 s on the 43S45 and 2.8 to 3.8 s on the 55R617. No CH 5 was in that guide, and on the
real Plex library 90S SITCOMS gets 0 of the 10 items it needs today, so the 5 that
tuned nothing above most likely named a channel the guide didn't have. One
link opened the wrong channel: 141 (SLASHER) opened CH 138 (FRIGHT NIGHT),
whose id is 141, as `NxDeepLinkChannel` tries ids before numbers; 44 numbers
in `channels.json` are another channel's id. The maintainer kept that order
([#139](https://github.com/chadMueller/Nostalgex/pull/139#issuecomment-6482426337)):
ids don't change, and the links listed on the dashboard are the ones
certification tests. `item:` links for a film and an
episode played fullscreen, at launch and while running. Back went fullscreen
to guide, then from another row to the live row, then out of the app: on a
direct play within 0.5 s (43S45) and 1.2 s (55R617), on a server stream once
its stop was answered, 1.2 s and 1.8 s.
`sca.sh` is clean.

Deep links, Back and the launch-cache fix reconfirmed on a Streaming Stick,
2026-10-30, `nx_build` `1496a6502e4e`/`acce19bd7ded`, against a Plex test library of
about 12,000 items. Channel 5 tunes fullscreen (996 s into the airing,
picture in 1.652 s); Back exits in 2 presses from a deep-linked live channel.
First launch after an update: `AppLaunchComplete` at 927 ms via the
saved-guide-from-another-build path ([#142](https://github.com/chadMueller/Nostalgex/pull/142)).

[The Channel Store bar](https://github.com/chadMueller/Nostalgex/discussions/8#discussioncomment-18982978), on the 43S45 (Roku OS 16.0.4), 2026-10-16
at `6f05937` with 5,363 items on one server:

- **No rescan on a switch:** with the saved library there, a package switch
  read it in 0.9 s and asked the server nothing (a full read is 11 s, plus
  6 s of collections). A relaunch read it in 2.8 s after one section-list
  request. Once, the saved library and the enrichment cache were both gone
  between a relaunch and a switch, so that switch scanned: Roku may empty
  `cachefs:` whenever it wants the space. Six transcoded channels had been
  tuned in between.
- **Every package on:** 133 channels built in 123 s, franchises 13.6 s;
  saving the pools peaked at 22% of the app's memory limit (3.7 MB file). No
  crash.
- **Converted channels, joined mid-programme:** picture 1.8, 3.0, 3.5, 6.5,
  9.4 and 13.2 s after the press. The 13.2 s one spent 12.75 s in Roku's own
  VODStart, waiting for Plex's segments, not in the app.
- **First run, the default lineup (NOSTALGEX only, 19 channels):** guide on
  screen 37.7 s after a plex.tv/link sign-in, at `8974f6e`: library read 7.7 s
  (5,363 items), collections 4.7 s, channels built 16.8 s. A larger lineup,
  70 channels with FRANCHISES on, took 131.3 s on the 55R617.
- **Channel build, at `3c1e79f`:** the same 39-channel lineup built in 35.3 s
  before and 11.4 s after, from the saved library on the 43S45. Off-device,
  `tests/bench/` over the same 5,363 items built all 131 channels 3.7x faster,
  every pool identical. The franchise step (about 15 s) is now the larger part.
- **Franchise step:** off-device, `tests/bench/run.sh franchise` over the same
  library ran it 24x faster (189.3 s to 7.7 s), all 27 franchises, their
  movies and shows, and every stock pool identical. On the 55R617 it took
  0.7 s, down from about 15 s.
- **First run, FRANCHISES on (61 channels), at `5a0cead`:** guide on screen
  102.6 s after sign-in on the 55R617, down from 131.3 s: library read 57.7 s
  (one request timed out and was retried), collections 4.0 s, 61 channels
  built 26.7 s, franchises 0.7 s.
- **Server check, at `db64ce2`, on the 43S45:** 51 ms after a plex.tv/link
  sign-in, guide on screen 24.2 s after it; the library was still saved, so
  not a first run.
- **Package switch, at `fb27b56`, on the 43S45:** an 8-channel package built
  in 9.4 s on and 4.7 s off, behind Settings, its pools fingerprint equal to a
  full rebuild's both ways.
- **This round, at `a18a256`, on the 43S45 (2026-10-19), 5,367 items:**
  - Launch: the saved pools up in 0.9 s (AppLaunchComplete 1.9 s), tomorrow
    added 0.7 s later. A relaunch reused all 19 channels' filter results:
    built in 18 ms against 6.2 s, fingerprint `41ca239378f2` both ways.
  - Six packages on, one at a time (19 to 82 channels): 6.4 to 12.0 s each,
    scheduling 0.7 to 1.9 s. ADVENTURELAND off and on three times: memory 36
    to 39%, off 5.7 s (built in 48 ms), on 9.3 s.
  - A franchise switched on in Settings built in place in 6.1 s on Back, the
    guide still on CH 2. Seven switches in a row built once.
  - Every test passed on the TV.
- **The Apple TV's schedule, on the 55R617 (2026-10-23), 5,278 items:**
  every test passed on the TV at `53e04d4`, the schedule-parity golden's 314
  checks included. At `d45f4c7` (`--live`), `compare.mjs` found every item
  identical, fields and order, and all 139 channels identical in pool and in
  what airs today.
- **Collections step, on the 55R617:** 457 s at `d2e276d`, where the progress
  screen rebuilt itself on each of three updates per collection (25 collections'
  updates took 66 s, then 136 s, against a 1.1 s fetch); 10.3 s once a change
  that keeps the layout only updates the detail line and bar.

## A read that lost shows (I-162, #393)

Ported from the Apple TV's `ScanGaps.swift` and Android's `ScanGaps.kt`, in `source/schedule/ScanGaps.brs`. The scan records what it could not read (a show, a library, a server, a list that ended short of the server's total, with how many did come); a gap that is held is filled from the saved library; the header says what the guide has nothing of. Same words on every platform: `GUIDE READY: 36 TITLES, 2 SHOWS MISSING`. A success with no list in it is a failed read (Plex's empty section, show or server says `size` 0). Each title carries the library it came from (`libraryKey`, stamped after the scan so the goldens' items are unchanged); a saved copy from before has none and falls back to the source, and only where the server has one library of that type. The ledger of failing shows is a file in cachefs (the registry loses writes of 32 KB or more without an error), capped, saved before the saved titles are loaded for the carry; losing it only restarts the count.

## BrightScript notes

- **64-bit math.** The RNG and premiere hash are unsigned 64-bit in Swift.
  BrightScript's `LongInteger` is signed, has no XOR, and its `<<` / `>>` gave
  wrong answers in the off-device interpreter (`>> 30` of a negative value
  returned `1`; `<< 13` truncated to 32 bits). The port relies only on wrapping
  multiply and add, `and` / `or` / `not`, and integer division, and builds the
  logical shifts and XOR from those (`NxShl`, `NxShr`, `NxXor`). The stock
  `brs` package is worse: it misparses `&h…&` literals and doesn't wrap. Use
  `@rokucommunity/brs`.
- `m` is the implicit `this` object, so a variable or parameter named `m`
  is an AA, not what was assigned to it. `pos` is a reserved word.
- Regex patterns must mean the same in PCRE (device) and JS (interpreter):
  no `\z`, so "absolute end" is `(?![\s\S])`.
- `ParseJson` keeps key case on the TV, so Plex's `guid` (a string) and
  `Guid` (a list) stay two keys; read them by exact key (`raw["Guid"]`). The
  off-device interpreter folds them into one, so its run skips the vectors
  that hold both, and the TV run checks them.
- AAs ignore key case unless `SetModeCaseSensitive()` is called. Swift groups
  shows case-sensitively ("The Wire" and "the wire" are two groups), so every
  AA keyed on titles or ratingKeys sets it.
- Key case in AAs you build: the TV stores an unquoted literal key lowercase
  (`{ imdbRating: x }` holds `imdbrating`), and the off-device interpreter
  does the same for a key first set with a dot. Lookups ignore case either
  way, but `FormatJson`, `Keys()` and `for each k in aa` show it, so where
  case reaches JSON the port quotes the key (`{ "imdbRating": x }`) or sets
  `aa["imdbRating"]`, and a loop compares `LCase(k)` (`k <> "basePool"` never
  matched, and doubled the saved pools file).
- `ReadAsciiFile` returns "" with "file is too big" for a 30 MB file;
  `roByteArray.ReadFile` then `ToAsciiString` read it in under a second.
- The off-device interpreter's `CSng()` truncates to a whole number. On the
  TV, a modulus done in Doubles through `Int()` gave wrong values where the
  same in `LongInteger` was right; keep exact integer arithmetic in
  `LongInteger`.
- `Abs()` returns a Float. Array indexes must be `Integer`, not `LongInteger`.
- A `for each` nested inside a `for each` over the same array shares its
  place on a TV, so the outer loop ends when the inner one does. The
  interpreter keeps them apart. Loop the inner one by index (`b9543c7`).
- The TV's compiler rejects a statement that calls a method on a function's
  result, `F(x).list.Push(y)` (compile error `&h02`, and the app drops back to
  the home screen). The off-device interpreter accepts it, so assign the
  result first: `b = F(x)`, then `b.list.Push(y)`.
- Every Task node already has a `state` field (`init`/`run`/`stop`/`done`).
  An interface field of the same name never reaches its observer, so use
  another name (`status`).
- `main.brs` watches a scene field only if `ObserveField(field, port)` comes
  after `screen.Show()`. Set up before it, the field changed on the scene
  (the guide's `leave`, logged as set) and no event reached the port; after
  it, the app closed about 0.1 s after Emby logged the stop (43S45,
  2026-10-23).
- `LongInteger / Integer` divides as integers, so a fraction comes out 0;
  convert to a Float first. Node fields such as `translation` reject a Double,
  so use `!` (Float) variables for anything a node receives.
- Plex: send one `X-Plex-Session-Identifier` per install with every stream.
  With a new one per stream, Plex refuses to restart a file for 2-4 minutes
  after stopping it (HTTP 400), which breaks flipping back to a channel. It
  also refuses a second stream from a device while one runs, so the app stops
  the last stream (and remembers it across launches) before starting the next.
- Leaving the app: Roku doesn't pass Home to the app, and once the screen
  closes a stop sent from `main.brs` never reaches the server (#81), so an
  encode left by Home runs until the next launch stops it. Back on the live
  channel can be caught: when the server is encoding the stream, the guide
  sends the stop and closes the app itself once it answers (`NxGuideBack`,
  the scene's `leave` field). A second Back leaves at once.
- Plex's transcode playlist (`start.m3u8?offset=N`) spans the whole file
  from 0:00 whatever the offset: offset=1800 gave 5758 one-second segments
  for a 96-minute film (2026-10-16). Transcoded streams need `PlayStart`
  set to the offset, as direct play does, or they start from 0:00.
- Plex also fixes its transcode decision for a playback session the first
  time it sees it, so the session ID is per decoding profile. On a TV that
  decodes HEVC, `X-Plex-Client-Profile-Extra` with
  `add-transcode-target-codec(...videoCodec=hevc)` makes Plex copy HEVC rather
  than re-encode it. An equivalent hint for AAC audio was ignored, so audio
  still converts to stereo MP3, which costs little. The same hint for AC3 and
  E-AC-3 is taken (#68, measured on a Plex 1.43.5 server, 2026-10-25): on a TV
  or receiver that decodes them, AC3 and E-AC-3 5.1 are copied and DTS and
  5.1 AAC made into AC3 5.1, with E-AC-3 capped at 6 channels as upstream's
  `eac3ChannelCap`. Playback information has an AUDIO row with what arrives.
- Plex subtitles: `subtitles=auto` with
  `add-transcode-target(type=subtitleProfile&…&container=webvtt&subtitleCodec=webvtt)`
  sends text subtitles as a WebVTT rendition rather than burning them in.
  Plex offers only the track the Plex account has selected for the file. It
  ignores `subtitleStreamID` on the request, and choosing a track is a PUT to
  `/library/parts` that changes the account's selection, so the app doesn't.
  Image subtitles (PGS, VobSub) are still burned in, and so is ASS on Plex
  1.43.6, with the video re-encoded (0.7x real time on a NAS, #382). So with
  SUBTITLES off (neither ALWAYS nor FOREIGN AUDIO) the app asks for
  `subtitles=none`. A change between off and on restarts the airing where
  it was. Plex keeps a session's stream choices across a restart, and
  refuses a new session for a file it has just stopped (400), so the app asks
  `/video/:/transcode/universal/decision` with the new request between the
  stop and the start, which Plex then follows.
  FOREIGN AUDIO still asks for `auto`: a scan's lists carry no audio language.
  `/library/streams/<id>` serves external subtitle files only (501 for
  embedded ones), and direct-played files get no subtitles.
- Roku draws subtitles only while the TV-wide caption mode is On. The app
  turns it on while they show and puts it back after, saving the old value
  (`captionModeBefore`) so a launch after leaving with Home restores it.
  Not for a Jellyfin or Emby forced track since #237: the app draws that
  itself (`docs/JELLYFIN-EMBY.md`), and the mode is left alone.
- `LCase` on the TV isn't JS `toLowerCase` beyond ASCII. It leaves
  full-width letters (`Ｓ`) and Roman numerals (`Ⅻ`) alone, maps `Έ` to `ҽ`,
  and never gives a final `ς`. The off-device interpreter uses JS's, so it
  hides this. Text that has to match upstream goes through
  `NxFranchiseLower`, and upper-cased text through `NxFranchiseUpper`, since
  `UCase` is taken to be the same (not yet measured on a TV).
- `step` and `tab` are reserved words, like `pos` (`tab` as a variable
  stopped every component parsing, 2026-11-04). `run` passes the off-device
  interpreter but not a TV, which takes it for the builtin `Run()`: a
  parameter of that name stopped a 43S45 compiling the app ("Builtin
  function call expected"). `tests/run.sh` fails on it.
- `cachefs:` is a cache: on a 43S45 it was emptied between two runs of the
  app, saved library and enrichment cache together, and on a Streaming Stick
  Plus twice in 25 minutes while the app ran. Roku keeps it in RAM unless
  there is an SD card, so a restart empties it too. Everything kept there
  must be rebuildable.
- `Int()` takes a Float: a Double past 2^24 is rounded to float32 first
  (Jellyfin dates 47 s off on a stick). `NxFloorDouble` floors exactly.
- `roUrlTransfer` is task-only on Roku OS 16: created on the render thread
  it is `invalid` (OS 15 allowed it), so `NxUrlEncode` encodes by hand.
- System fonts go on a Label's `font` attribute. A `<Font uri="font:…">`
  child draws nothing: the label goes blank with no error.

## Alternatives considered

- **[Tunarr](https://github.com/chrisbenincasa/tunarr):** builds channels server-side and shows
  them through Plex's own Live TV guide. It works on any Plex client with no
  app, but it has Plex's look, not Nostalgex's. That look is the reason this
  port exists.

## Film rotation and the same-day rule

I-158. `source/schedule/FilmRotation.brs` and the changes in `NxPickCandidate`, `NxPickNext` and `NxPackDay`
(`source/schedule/DailyManifest.brs`) port the rules written above `rotationHash` in `scripts/nostalgex-daily-manifest.js`.
`tests/FilmRotationTests.brs` runs `scripts/film-rotation-golden.json` (the Apple TV's answers: the hash, the stories and
five pools), and the three film-rotation cases of `schedule-parity-golden.json` run the whole day.

- A film-only channel (2 or more items, every item with a runtime a movie, music videos included) cuts its films into slices of
  about a day and offers one slice a day. On such a channel a film that another channel has on the same day is passed over
  while there is a choice, and the look-ahead window never reaches a film due two or more days on. Mixed and show channels pack
  as before. Nothing is stored: a Roku guide is built in memory, so there is no schema to move.
- Text is read as UTF-8 bytes (`roByteArray`) and decoded to code points by hand. The device counts a string in code points and
  the interpreter in UTF-16 units, so `Len`, `Mid` and `Asc` are not used on a title. The hash runs over UTF-16 units (a code
  point above U+FFFF counts twice) in LongInteger.
- The sequel mark is parsed from the end of the title by hand (`NxParseSequelMark`), not by `roRegex`: the device's regex is PCRE,
  and `\s`, `.` and `$` are not JavaScript's. It also replaced the regex in `NxGroupSequelParts`, so the two agree.
- Lower case is `NxLowerCodePoint`'s table, not `LCase`: Latin-1, Latin Extended-A and Additional, Greek (with the final sigma),
  Cyrillic (with the Supplement), Armenian, fullwidth Latin, Romanian S and T with comma, Vietnamese O and U with horn, Kelvin, Angstrom, Ohm, U+0130. Not covered, and returned unchanged: the rest of Latin Extended-B, C and D,
  Georgian, Cherokee, Glagolitic, Coptic, Deseret and the other small cased scripts. A film whose story text is in one of those
  would be grouped with the other case of itself on the web and apart from it here.
- Stories are keyed on their UTF-16 code units, so a composed and a decomposed "e acute" are two stories.
- A film's slice is looked up by its server and key (`NxSliceKey`), so two films that two servers number alike stay two entries. The
  hash text of a film is "<channel>|<key>", with no server in it.
- The slices are kept per channel on the pool's memo (`NxRotationSlices`), so a pool is cut once, not at every pack.
- The switches (`NxSetFilmRotation`, `NxSetSameDayRule`, both on) are for the tests and for measuring; they sit in
  `source/guide/EpisodeOrder.brs` with the fingerprint suffix, so a day packed with one off is packed again.

Not done:
- The first launch of a new local day has no saved guide (its key holds the day), so it cuts the day from the saved pools. That is
  about 0.84 s more than before on a 3,000-film, 64-channel library (guide on screen after 2.64 s, was 1.80 s), behind the
  "Scheduling your channels" screen. Chad accepted it. A cleaner way, later: while the app sits idle in the evening, prepare and
  save tomorrow's guide, so the first launch of the day finds it ready. Do not schedule that launch without the cut and swap the
  guide afterwards: the guide would change under the viewer and differ from the other platforms.
- A film's slice looks up by server and key, but the rest of the guide still keys by the bare ratingKey (separate branch,
  `roku/server-ids`).

