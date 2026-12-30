import Foundation
import os
import Observation
import SwiftUI
import AVFoundation
import Combine
import UIKit

// Library loading, snapshot hydration and restore.
// Split out of AppState.swift; behavior unchanged.
extension AppState {
    // MARK: - Library loading

    private func markInitialLibraryLoadComplete() {
        AppDefaults.standard.set(true, forKey: Self.initialLoadCompleteKey)
    }

    // MARK: - Loading pattern (LoadNotice)

    /// A switch or RESCAN LIBRARY with a guide on screen: the guide stays up and its empty
    /// area says what is happening. With no guide yet the full-screen loading view stays.
    func beginLoadInPlace(_ kind: GuideLoadKind) {
        guard !channels.isEmpty else { return }
        guideLoadInPlace = kind
        guideLoadDetail = ""
        clearGuideReady()
    }

    /// The load has ended. GUIDE READY for a read that was not cut short (STOP WAITING, a stall), with what it left out
    /// (`missing`, I-162) on the same line.
    func endLoadInPlace(readWhole: Bool, missing: ScanMissing = .none) {
        guideLoadInPlace = nil
        guideLoadDetail = ""
        if readWhole, !isDemoMode { showGuideReady(allItems.count, missing: missing) } else { clearGuideReady() }
    }

    func showGuideReady(_ titles: Int, missing: ScanMissing = .none) {
        guideReadyTask?.cancel()
        guideReadyTitles = titles
        guideReadyMissing = missing
        // Something missing stays longer, so it can be read from the sofa.
        let seconds = missing.isEmpty ? LoadNotice.readySeconds : LoadNotice.incompleteSeconds
        guideReadyTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.guideReadyTitles == titles else { return }
            self.guideReadyTitles = nil
            self.guideReadyMissing = .none
        }
    }

    func clearGuideReady() {
        guideReadyTask?.cancel()
        guideReadyTask = nil
        guideReadyTitles = nil
        guideReadyMissing = .none
    }

    #if DEBUG
    /// Test-only: `-uiTestGuideLoadFixture <changing|loading|stalled|schedule|updating|ready|missing>` puts demo mode's guide in one
    /// state of the loading pattern for screenshots. Never set in a shipping run.
    func applyGuideLoadFixtureIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard isDemoMode, let i = args.firstIndex(of: "-uiTestGuideLoadFixture"), i + 1 < args.count else { return }
        switch args[i + 1] {
        case "changing", "loading", "stalled":
            guideLoadInPlace = args[i + 1] == "changing" ? .changing : .loading
            isLoading = true
            libraryLoadPhase = .scanningLibrary
            scanItemsFound = 4210
            guideLoadDetail = LoadNotice.libraryLine("TV shows", done: 1200, total: 1450)
            isLoadStalling = args[i + 1] == "stalled"
        case "schedule":
            guideLoadInPlace = .changing
            isLoading = true
            libraryLoadPhase = .finishing
            scanItemsFound = 4210
        case "updating":
            isBackgroundRefreshing = true
            scanItemsFound = 4210
        case "ready":
            guideReadyTitles = 4210   // held, not timed, so the screenshot can find it
        case "missing":
            // The longest GUIDE READY line (I-162), held for the screenshot that checks it fits the header.
            guideReadyTitles = 12345
            guideReadyMissing = ScanMissing(shows: 12, libraries: 2, servers: 1)
        default:
            break
        }
    }
    #endif

    /// The header's line between the wordmark and SETTINGS, if any.
    /// `short`: the same line without the title count, shown where `text` does not fit (nil when it has none).
    var headerLoadNotice: (text: String, isReady: Bool, short: String?)? {
        if isBackgroundRefreshing { return (LoadNotice.updatingLine(read: scanItemsFound), false, nil) }
        if let n = guideReadyTitles {
            return (LoadNotice.incompleteLine(n, missing: guideReadyMissing), true,
                    LoadNotice.incompleteLineWithoutTitles(missing: guideReadyMissing))
        }
        return nil
    }

    func setLibraryPhase(_ phase: LibraryLoadPhase, detail: String = "") {
        libraryLoadPhase = phase
        libraryLoadDetail = detail
        loadingMessage = phase.headline(detail: detail)
    }

    /// Lets SwiftUI paint each load phase before the next stretch of work (avoids steps appearing pre-checked).
    private func briefUILBeat() async {
        await Task.yield()
        try? await Task.sleep(nanoseconds: 220_000_000)
    }

    private func pulseLibraryPhase(_ phase: LibraryLoadPhase, detail: String = "") async {
        setLibraryPhase(phase, detail: detail)
        await briefUILBeat()
    }

    private static let musicBundleID = "high-rotation"

    private var isMusicBundleEnabled: Bool {
        enabledBundleIDs.contains(Self.musicBundleID)
    }

    /// Apply on-disk MusicBrainz rows only (no network).
    private func applyMusicCacheToLibrary() {
        musicEnrichmentService.loadDiskCache()
        allItems = musicEnrichmentService.itemsWithDisplayMetadata(allItems)
    }

    /// MusicBrainz is rate-limited (~1 req/s); don't block first tune-in unless user wants music channels.
    private func startDeferredMusicEnrichmentIfNeeded() {
        guard isMusicBundleEnabled else { return }
        let musicVideos = allItems.filter { ($0.librarySource ?? .movie) == .musicVideo }
        guard !musicVideos.isEmpty else { return }

        Task { [weak self] in
            guard let self else { return }
            print("[MusicEnrichment] Background pass for \(musicVideos.count) music videos (High Rotation bundle on)")
            await self.musicEnrichmentService.enrichMusicVideos(self.allItems)
            await MainActor.run {
                self.allItems = self.musicEnrichmentService.itemsWithDisplayMetadata(self.allItems)
                self.allChannels = self.musicEnrichmentService.refreshChannelPools(self.allChannels, from: self.allItems)
                self.applyBundleFilter()
                if let current = self.currentChannel {
                    self.selectChannel(current)
                }
                self.saveLibrarySnapshotIfNeeded()
            }
        }
    }

    private func refreshLibraryLoadStepRail(includesCollections: Bool, includesMusic: Bool) {
        libraryLoadVisibleSteps = LibraryLoadPhase.visibleSteps(
            includesCollections: includesCollections,
            includesMusic: includesMusic
        )
    }

    /// What the stall watch compares. These are the counters a live scan keeps moving, so a
    /// scan that is still finding items is never interrupted no matter how long it takes.
    private func libraryScanProgressSample() -> LibraryLoadProgressSample {
        LibraryLoadProgressSample(
            phase: libraryLoadPhase.rawValue,
            sectionIndex: scanSectionIndex,
            totalSections: scanTotalSections,
            itemsFound: scanItemsFound,
            detail: libraryLoadDetail
        )
    }

    func loadLibrary(background: Bool = false) async {
        guard hasCredentials else { return }
        // Demo mode is fully bundled — never hit the network
        if isDemoMode { return }
        // Cleared by the defer on every end this process lives to see. Still set at the
        // next launch means the app died inside this load (LaunchGuard). Only a load the
        // viewer is waiting on counts: tvOS ending a suspended app during a background
        // refresh says nothing about whether the library can load.
        let tracksLoad = LaunchGuard.tracksLoad(background: background, hasChannels: !channels.isEmpty)
        // A load runs its own enrichment pass; a refill still going from a restore would run
        // a second one beside it (a stale restore's refresh, RESCAN, the daily check).
        enrichmentRefillTask?.cancel()
        enrichmentRefillTask = nil
        if tracksLoad { LaunchGuard.loadStarted() }
        defer { if tracksLoad { LaunchGuard.loadEnded() } }
        InstallDiagnostics.note("loadLibrary: background=\(background) channels=\(self.channels.count) servers=\(self.selectedServers.count) lastLoadAge=\(Int(Date().timeIntervalSince1970) - self.lastLoadAtUnix)s")
        // Wall-clock start for the load duration on library.load.completed. Placed
        // before the UI-test stub bailout on purpose: a stubbed load is still a load,
        // and duration=0ms is a valid answer for it.
        let loadStartedAt = Date()
        Analytics.track(.libraryLoadStarted(background: background && !channels.isEmpty, firstLoad: isFirstLibraryLoad))

        // A library or server switch no read has finished yet (#406): this read tries it, so the next try is an hour on.
        if var mark = libraryChoiceMark {
            mark.triedAt = Int(libraryClock().timeIntervalSince1970)
            libraryChoiceMark = mark
        }

        if !isUITestStubLibrarySuccess {
            if !background { isLoading = true; loadingMessage = "FINDING YOUR SERVERS..." }
            guard await recoverPlexServersIfNeeded() else {
                isLoading = false
                endLoadInPlace(readWhole: false)
                return
            }
        }

        let isBackground = background && !channels.isEmpty
        // Whether a read with gaps keeps what the guide has of the part that failed (ScanCarry, I-162): a refresh, RESCAN
        // LIBRARY, or a server or library switch with the guide up; a first load starts from what it reads. The guide is
        // read when the scan ends, not held here for the whole scan. After a switch only items that name their library
        // are kept (`byKind` false), so a library just turned off never stays by standing in for another of its kind.
        let carries = isBackground || guideLoadInPlace != nil
        let viewerChanged = guideLoadInPlace == .changing
        // Read by the scan's own tasks; ended by a sign-out, a server switch or a library change.
        let scanFlag = scanSessionFlag
        let choiceTried = libraryChoiceMark
        // The guide in memory may still hold what that switch turned off: only items that name their library are kept
        // from it, never by kind, and a library turned off is never one of them (`turnedOff`).
        let carriesFromOldChoice = guideHoldsOldLibraryChoice

        // The sign-in this load is for. Taken after server recovery, which may itself
        // replace the server list. Checked after every await that precedes a commit: a
        // Disconnect or a new sign-in while a scan is out means its results are for a
        // library the user has left, and they must not touch the one they moved to.
        let session = librarySessionGeneration
        func superseded() -> Bool {
            guard librarySessionGeneration != session else { return false }
            print("[Plex90] LOAD: sign-in changed while the scan was running, discarding its results")
            isLoadStalling = false
            if isBackground {
                isBackgroundRefreshing = false
            } else if !hasCredentials {
                isLoading = false
            }
            return true
        }

        if isUITestStubLibrarySuccess {
            isLoading = true
            loadingMessage = "LOADING CHANNELS..."
            errorMessage = nil

            let stubChannel = Channel(
                id: 1,
                number: 1,
                name: "STUB",
                color: .blue,
                category: nil,
                rules: nil,
                timeRestrictions: nil,
                minItems: 0,
                itemPool: []
            )
            allChannels = [stubChannel]
            channels = [stubChannel]
            isLoading = false
            return
        }

        let buildAllConfigChannels = isFirstLibraryLoad
        let hasAnyCollectionBundle = CollectionCategory.allCases.contains {
            enabledBundleIDs.contains($0.bundleID)
        }

        // A "stop waiting" pressed as the previous scan was finishing must not carry over
        // and abandon this one on its first poll.
        loadCancelRequested = false
        isLoadStalling = false
        lostSectionsLastLoad = []

        if isBackground {
            isBackgroundRefreshing = true
        } else {
            isLoading = true
            errorMessage = nil
            channelBuildIndex = 0
            channelBuildTotal = 0
        }

        refreshLibraryLoadStepRail(includesCollections: hasAnyCollectionBundle, includesMusic: false)
        await pulseLibraryPhase(.preparing, detail: isFirstLibraryLoad ? "First setup" : "Updating lineup")

        // Migrate legacy "collections" bundle ID if needed
        migrateCollectionBundleIDs()

        // Load channel + bundle config: try server first, fall back to bundled
        await pulseLibraryPhase(.preparing, detail: "Loading channel rules")
        let config = await loadChannelConfig()

        // Store bundles, applying persisted enabled/disabled state. The collection packages are kept until
        // `materializeDynamicChannels` rebuilds them: a background refresh runs for minutes with the guide on screen,
        // and their channels are still in it.
        bundles = Self.stockBundlesKeepingCollections(
            config.bundles.map { $0.toChannelBundle(enabled: enabledBundleIDs.contains($0.id)) }, current: bundles)

        // Store exclusive rules for channel ownership
        exclusiveRules = config.exclusiveRules

        await pulseLibraryPhase(.preparing, detail: "\(config.bundles.count) bundles · \(enabledBundleIDs.count) on")
        await pulseLibraryPhase(.scanningLibrary, detail: "Connecting to \(backendDisplayName)")
        scanSectionIndex = 0
        scanTotalSections = 0
        scanItemsFound = 0

        do {
            // Scan every selected server (the token is account-level and works on all of
            // them) and merge. Items are tagged with their server id inside each service,
            // so playback can route back to the right server later.
            let apisToScan: [any MediaBackend] = selectedServers.isEmpty
                ? [api]
                : selectedServers.map { apiForServer($0) }
            let serverNames: [String] = selectedServers.isEmpty ? [serverName] : selectedServers.map(\.name)
            let multiServer = apisToScan.count > 1

            var merged: [PlexMediaItem] = []
            var skippedNoRuntime = 0
            var successCount = 0
            var lastError: Error?
            // Set when a scan was abandoned rather than finishing. What follows is built
            // from whatever was fetched, and the library is marked stale so a later
            // refresh fills in the rest.
            var scanWasAbandoned = false
            // What the read could not get (I-162): shows that failed twice, libraries that failed or came back short,
            // servers that could not be read while another was. Not a cut-short read: the guide is built, and keeps what
            // it had of these.
            var gaps = ScanGaps()

            for (serverIndex, scanAPI) in apisToScan.enumerated() {
                // Signed out (Disconnect, START OVER) while the previous server was being
                // read: this scan is for a sign-in that has ended, so the next server is
                // not asked for anything with the old token. `superseded()` below then
                // drops what was fetched. The stall watch used to be the only thing to
                // notice, at its first poll, after up to 2s of requests.
                if librarySessionGeneration != session { break }
                let serverLabel = serverIndex < serverNames.count ? serverNames[serverIndex] : "Plex"
                let baseCount = merged.count
                // Computed outside the `@Sendable operation:` closure below (a `Set<String>`
                // local capture is trivially Sendable; `self` is not), see each backend's
                // `loadLibrary`: a key in here is skipped before any item request for it.
                let excludedKeys = excludedSectionKeys(forServerID: scanAPI.serverID)
                // A STOP WAITING press belongs to the server it was made on. One that lands
                // as the previous server finishes (after its last stall poll) was never
                // consumed, and used to abandon this server, a healthy scan, at its first
                // poll (issue #146). The "still waiting" block goes too: that server
                // answered, so the button must not stay up offering to stop this one.
                // START OVER is unaffected: it also ends the sign-in, which the abort
                // check below reads on its own.
                loadCancelRequested = false
                isLoadStalling = false
                do {
                    // A foreground load keeps each section as it finishes and picks up the ones
                    // an earlier, killed first setup finished. A background refresh has a
                    // library on screen and wants a fresh read, so it uses neither.
                    let checkpoint: LibraryScanProgressStore.Checkpoint? = isBackground ? nil
                        : LibraryScanProgressStore.Checkpoint(identity: snapshotIdentitySeed, serverID: scanAPI.serverID,
                                                              scanFieldsVersion: LibrarySnapshotStore.scanFieldsVersion)
                    let items = try await withLibraryLoadStallWatch(
                        sample: { [weak self] in self?.libraryScanProgressSample() ?? LibraryLoadProgressSample() },
                        onVerdict: { [weak self] verdict in
                            guard let self else { return }
                            // A background refresh has no loading screen to warn on, and the
                            // user is mid-program: stay silent and let the watchdog resolve
                            // it without touching what's on screen.
                            guard !isBackground else { return }
                            switch verdict {
                            case .progressing: self.isLoadStalling = false
                            case .slow, .stalled: self.isLoadStalling = true
                            }
                        },
                        // A sign-in change also ends the scan early rather than letting
                        // minutes of requests run against a server the user left.
                        abortRequested: { [weak self] in
                            guard let self else { return true }
                            return self.consumeLoadCancelRequest() || self.librarySessionGeneration != session
                        },
                        operation: {
                            try await ScanSession.$flag.withValue(scanFlag) {
                            try await scanAPI.loadLibrary(excludedSectionKeys: excludedKeys, checkpoint: checkpoint) { [weak self] event in
                                Task { @MainActor [weak self] in
                                    guard let self else { return }
                                    self.scanSectionIndex = event.sectionIndex
                                    self.scanTotalSections = event.totalSections
                                    self.scanItemsFound = baseCount + event.itemsLoadedSoFar
                                    self.libraryLoadPhase = .scanningLibrary
                                    let label: String
                                    switch event.sectionType {
                                    case "show": label = "TV shows"
                                    case "movie":
                                        let lower = event.sectionTitle.lowercased()
                                        if lower.contains("music") { label = "Music" }
                                        else { label = "Movies" }
                                    case "artist": label = "Music"
                                    case "photo": label = "Photos"
                                    default: label = "Library"
                                    }
                                    let prefix = multiServer ? "\(serverLabel) · " : ""
                                    self.guideLoadDetail = LoadNotice.libraryLine(prefix + label, done: event.showsCompleted, total: event.totalShows)
                                    if let done = event.showsCompleted, let total = event.totalShows {
                                        self.libraryLoadDetail = "\(prefix)Section \(event.sectionIndex + 1)/\(event.totalSections) · \(done)/\(total) shows"
                                        self.loadingMessage = self.libraryLoadPhase.headline(
                                            detail: "\(label) \(done)/\(total)"
                                        )
                                    } else {
                                        self.libraryLoadDetail = "\(prefix)Section \(event.sectionIndex + 1)/\(max(event.totalSections, 1)) · \(event.itemsLoadedSoFar) items"
                                        self.loadingMessage = self.libraryLoadPhase.headline(detail: label)
                                    }
                                }
                            }
                            }
                        }
                    )
                    merged.append(contentsOf: items)
                    successCount += 1
                    skippedNoRuntime += scanAPI.skippedNoRuntime
                    gaps.add(scanAPI.scanGaps)
                } catch let interrupted as LibraryScanInterrupted {
                    // Abandoned partway, but whole sections came back. Those count as a
                    // success: a reduced guide beats an error screen.
                    print("[Plex90] LOAD: server '\(serverLabel)' abandoned with \(interrupted.partialItems.count) items already fetched (userInitiated=\(interrupted.userInitiated))")
                    merged.append(contentsOf: interrupted.partialItems)
                    skippedNoRuntime += scanAPI.skippedNoRuntime
                    if !interrupted.partialItems.isEmpty { successCount += 1 }
                    lastError = interrupted
                    if interrupted.failedSections.isEmpty {
                        // A cancel (STOP WAITING, the stall watch): the read was cut short.
                        scanWasAbandoned = true
                    } else {
                        // Every section was asked for and some failed for good: those are gaps (I-162), and the guide
                        // keeps what it had of them, rather than the whole read being thrown away.
                        gaps.add(scanAPI.scanGaps)
                    }
                    if !interrupted.failedSections.isEmpty {
                        // Not a cancel: these sections' requests failed for good. The guide is
                        // built from the rest, and the report says which ones are missing.
                        lostSectionsLastLoad += interrupted.failedSections.map { multiServer ? "\(serverLabel): \($0)" : $0 }
                        InstallDiagnostics.note("LOAD: server '\(serverLabel)' lost section(s) \(interrupted.failedSections.joined(separator: ", ")), kept \(interrupted.partialItems.count) items from the others")
                    }
                    // "Stop Waiting" means stop the whole sync now, not just this one
                    // server/section. Without this break, the next server in the list gets
                    // its own fresh stall watch and the screen sits in the identical "Still
                    // waiting on your server" state for however long THAT one takes to
                    // time out, same text, same button, no sign the first tap did
                    // anything, which is what issue #146 describes across 3-4 libraries.
                    if interrupted.userInitiated { break }
                } catch let stalled as LibraryLoadStalled {
                    print("[Plex90] LOAD: server '\(serverLabel)' stalled (userInitiated=\(stalled.userInitiated))")
                    scanWasAbandoned = true
                    lastError = stalled
                    if stalled.userInitiated { break }
                } catch {
                    print("[Plex90] LOAD: server '\(serverLabel)' failed: \(error)")
                    lastError = error
                    // With another server read, the guide keeps what it had from this one (I-162).
                    if !scanAPI.serverID.isEmpty { gaps.add(ScanGaps(servers: [scanAPI.serverID])) }
                }
            }
            isLoadStalling = false
            LibraryLoadProbe.mark("fetch")

            // Nothing below this line may run for a sign-in that has ended.
            if superseded() { return }

            // Surface a connection error only when every server failed.
            if successCount == 0 {
                throw lastError ?? PlexAPIService.APIError.noReachableServer
            }

            if scanWasAbandoned {
                // Distinguish "user tapped stop waiting" from "watchdog gave up" so the
                // dashboard can tell frustration from unreliability. `LibraryScanInterrupted`
                // now carries its own verdict (stamped by withLibraryLoadStallWatch) instead
                // of being assumed user-initiated just for existing, a section that read a
                // few pages before an AUTOMATIC stall also throws this.
                let userInitiated = (lastError as? LibraryLoadStalled)?.userInitiated == true
                    || (lastError as? LibraryScanInterrupted).map({ $0.failedSections.isEmpty && $0.userInitiated }) == true
                Analytics.track(.libraryLoadAbandoned(
                    background: isBackground,
                    itemsFound: merged.count,
                    userInitiated: userInitiated
                ))
            }

            // A background refresh that had to be abandoned is thrown away rather than
            // applied. Its partial item list is a subset of what the user is already
            // watching, so adopting it would shrink a working guide mid-program. Marking
            // the library stale leaves the existing daily-refresh loop to try again.
            // So is a RESCAN LIBRARY cut short (STOP WAITING, a stall) with a guide on screen: the guide stays as it was,
            // not the libraries read before the stop (I-162).
            if scanWasAbandoned, isBackground || (guideLoadInPlace == .loading && !allItems.isEmpty) {
                print("[Plex90] LOAD: \(isBackground ? "background refresh" : "RESCAN") abandoned mid-scan, keeping the loaded lineup")
                isLoading = false
                isBackgroundRefreshing = false
                isLibraryStale = true
                endLoadInPlace(readWhole: false)
                return
            }

            // A read with gaps (I-162): count each gap against the reads before it (ScanGapLedger), keep what the guide had
            // of the ones still kept (ScanCarry), and say what the guide has nothing of. A read cut short is none of this.
            var readPartial = scanWasAbandoned
            var gapPartial = false
            var missing = ScanMissing.none
            var nextLedger = scanGapLedger
            if !scanWasAbandoned {
                let counted = scanGapLedger.counting(gaps, now: Int(libraryClock().timeIntervalSince1970))
                nextLedger = counted.ledger
                // The libraries turned off now: their saved items never stay, even for a server that failed.
                let turnedOff = deselectedLibrarySectionKeys
                    .union(availableLibrarySections.filter(isLibrarySectionDeselected).map(\.id))
                let saved = !carries ? [] : carriesFromOldChoice ? allItems.filter { $0.libraryKey != nil } : allItems
                let kept = ScanCarry.merge(saved: saved, read: merged, gaps: counted.carried,
                                           byKind: !viewerChanged && !carriesFromOldChoice, turnedOff: turnedOff)
                merged = kept.items
                var stillMissing = kept.missing
                stillMissing.add(counted.capped)
                missing = stillMissing.missing
                gapPartial = !counted.carried.isEmpty
                readPartial = gapPartial
                if !gaps.isEmpty {
                    InstallDiagnostics.note("LOAD: gaps \(gaps.shows.count) show(s), \(gaps.libraries.count) library(ies), \(gaps.servers.count) server(s); kept \(counted.carried.missing), no longer kept \(counted.capped.missing), short as last time \(counted.settled.shows.count + counted.settled.libraries.count), missing \(missing)")
                }
            }

            merged = Self.dedupingItems(merged, servers: selectedServers)
            // Belt and braces under the generation check: an item stamped with a server
            // that is not signed in can never be played, so it never enters a pool.
            let foreign = merged.filter { !itemBelongsToConnectedServers($0) }.count
            if foreign > 0 {
                print("[Plex90] LOAD: dropped \(foreign) item(s) from servers that are not signed in")
                merged = merged.filter { itemBelongsToConnectedServers($0) }
            }
            // A background refresh with no titles at all never replaces a guide that has them (the web tuner once read a
            // failed answer as "no libraries" and saved an empty guide): the guide and its snapshot stay, and the library
            // is read again in an hour. A load the viewer asked for (RESCAN LIBRARY, a server or library switch) takes an
            // empty library as it is, so a server that was emptied can always be cleared. A failed read never gets here.
            if merged.isEmpty, !allItems.isEmpty, isBackground {
                let now = Int(libraryClock().timeIntervalSince1970)
                print("[Plex90] LOAD: the read came back with no titles, keeping the guide's \(allItems.count) and reading again in an hour")
                InstallDiagnostics.note("LOAD: empty read kept the guide (\(allItems.count) titles)")
                scanGapLedger.lastPartialReadAt = now
                scanGapLedger.save()
                lastLoadAtUnix = min(lastLoadAtUnix, now - 86_400)
                lastLibraryCheckAtUnix = now - LibrarySnapshotStore.refreshAfterSeconds + ScanGapLedger.rereadSeconds
                isLoading = false
                isBackgroundRefreshing = false
                isLibraryStale = true
                endLoadInPlace(readWhole: false)
                return
            }
            allItems = merged
            // The guide is this read's now, for the library choice as it is (#406).
            guideHoldsOldLibraryChoice = false
            libraryScanFieldsVersion = LibrarySnapshotStore.scanFieldsVersion
            scanItemsFound = merged.count
            skippedNoRuntimeCount = skippedNoRuntime
            let withTMDB = merged.filter { $0.tmdbID != nil }.count
            let withIMDB = merged.filter { $0.imdbID != nil }.count
            print("[Plex90] Library: \(merged.count) items from \(successCount) server(s), \(withTMDB) with TMDB IDs, \(withIMDB) with IMDb IDs")
            if backendKind == .emby {
                // They stay in the library; ChannelEligibility keeps them out of every pool.
                print("[Plex90] CHANNELS: \(ChannelEligibility.leftOffCount(merged, backend: backendKind)) Emby Dolby Vision profile 5 item(s) left off channels")
            }
            // Last use. `allItems` holds the list from here on; this local would keep the
            // list `applyMusicCacheToLibrary` replaces alive until the load returns (a whole
            // extra copy of every item through the channel build: 99 MB at 175,000 items).
            merged = []
            LibraryLoadProbe.mark("merge+dedupe")

            if hasAnyCollectionBundle {
                await pulseLibraryPhase(.discoveringCollections)
                await scanCollections()
            } else {
                print("[Plex90] COLLECTIONS: No collection bundles enabled, skipping scan")
            }
            LibraryLoadProbe.mark("collections")

            let enrichableCount = allItems.filter { $0.tmdbID != nil || $0.imdbID != nil }.count
            await pulseLibraryPhase(.enrichingMetadata, detail: "\(enrichableCount) titles")
            await enrichmentService.enrichItems(
                allItems,
                omdbGates: OMDBGate.gates(from: config.channels.compactMap(\.rules)),
                refreshMissingOrigin: enabledPackagesUseCountries(config.channels)
            )
            await briefUILBeat()
            LibraryLoadProbe.mark("enrichment")

            // Collections and enrichment both waited on the network.
            if superseded() { return }

            applyMusicCacheToLibrary()
            LibraryLoadProbe.mark("musicCache")
            if isMusicBundleEnabled {
                let musicVideoCount = allItems.filter { ($0.librarySource ?? .movie) == .musicVideo }.count
                if musicVideoCount > 0 {
                    print("[Plex90] Music: deferring MusicBrainz for \(musicVideoCount) videos until after tune-in")
                }
            }

            channelConfigChannels = config.channels
            let poolChannelIDs = staticChannelIDsForPoolBuild(buildAllConfigChannels: buildAllConfigChannels)
            print("[Plex90] CHANNEL BUILD: firstLoad=\(buildAllConfigChannels), building \(poolChannelIDs.count) static channels")

            setLibraryPhase(.buildingChannels, detail: buildAllConfigChannels ? "Full lineup" : "Enabled bundles")
            let staticBuilt = await rebuildStaticChannelPools(
                configChannels: config.channels,
                items: allItems,
                onlyChannelIDs: poolChannelIDs
            )

            // The pool build ran off the main actor.
            if superseded() { return }

            let dynamicChannels = allChannels.filter { $0.rules == nil }
            allChannels = (staticBuilt + dynamicChannels).sorted { $0.number < $1.number }
            LibraryLoadProbe.mark("channelsMerged")

            // Enrichment has landed and the classics are built: decide which franchises
            // the library holds, fold any server collection that is one of them, and
            // rebuild the runtime channels from both lists.
            rebuildFoundFranchises()
            materializeDynamicChannels()

            setLibraryPhase(.finishing)
            print("[Plex90] BUNDLES: \(bundles.map { "\($0.name)(\($0.channelIDs.count)ch, \($0.enabled ? "ON" : "OFF"))" }.joined(separator: ", "))")
            print("[Plex90] allChannels: \(allChannels.count), enabledBundleIDs: \(enabledBundleIDs)")

            printChannelAudit()
            LibraryLoadProbe.mark("channelAudit")
            applyBundleFilter()
            // New user whose enabled bundle didn't match their library: pull in any other
            // bundle that does have content so they land in a real guide, not the dead end.
            if channels.isEmpty {
                autoEnableBundlesWithContent()
            }
            // A partial scan must not count as the first load: that flag is what stops
            // later loads from rebuilding every channel, and the channels built here were
            // matched against an incomplete library.
            if !readPartial {
                markInitialLibraryLoadComplete()
            }
            isLoading = false
            isBackgroundRefreshing = false
            isLibraryStale = readPartial
            // Said once the guide is built, with what is missing; a read cut short (STOP WAITING, a stall) says nothing.
            endLoadInPlace(readWhole: !scanWasAbandoned, missing: missing)
            LibraryLoadProbe.mark("guideVisible")

            // Library refresh: only purge the manifests older than yesterday's. Today's schedule is
            // self-invalidating via the pool fingerprint inside DailyManifestStore: a refresh that changes
            // nothing leaves it alone and cannot reshuffle the EPG the user is watching. The fingerprint
            // carries each item's slot in seconds, so a refresh that changes a runtime rebuilds the day: once
            // on the update day for Jellyfin and Emby, when their runtimes first arrive (#315), and after that
            // only when a file's length really changes. Yesterday's day stays too: the programme running over
            // midnight is on air from it.
            DailyManifestStore.purgeStaleDays(credentialFingerprint: scheduleCredentialFingerprint)

            if isBackground {
                libraryUpdateNotice = readPartial ? "Lineup partly updated" : "Lineup updated"
                if let current = currentChannel {
                    selectChannel(current)
                }
            } else if currentChannel == nil, let first = channelToOpenFirst {
                selectChannel(first)
            }

            LibraryLoadProbe.mark("selectChannel")
            startDeferredMusicEnrichmentIfNeeded()


            // Record when this load completed (Unix seconds) — drives 24h
            // rolling cache validity. A partial scan is backdated past that window, which
            // does two jobs at once: the snapshot still restores instantly on the next
            // launch (a reduced guide beats a cold start) but reads as stale, and the
            // daily-refresh loop already running picks it up on its next 15-minute tick.
            // The alternative, a new snapshot field, would invalidate every snapshot on
            // every device.
            // A read with gaps the same way, and read again at most once an hour (I-162): the 15-minute tick finds it due
            // an hour on, and `refreshLibraryIfChanged` refuses an earlier one (a launch). Once a gap has failed long
            // enough (ScanGapLedger) the read counts as whole for it, and the normal schedule applies.
            let completedAt = Int(libraryClock().timeIntervalSince1970)
            let signature = readPartial ? nil : await currentLibrarySignature()
            // The signature request is one more await before the snapshot is written.
            if superseded() { return }
            LibraryLoadProbe.mark("signature")
            lastLoadAtUnix = readPartial ? completedAt - 86_400 : completedAt
            librarySignature = signature
            lastLibraryCheckAtUnix = gapPartial
                ? completedAt - LibrarySnapshotStore.refreshAfterSeconds + ScanGapLedger.rereadSeconds : completedAt
            if !scanWasAbandoned {
                nextLedger.lastPartialReadAt = gapPartial ? completedAt : nil
                scanGapLedger = nextLedger
                scanGapLedger.save()
            }
            // A read that finished saves its own guide, a library still failing or not: the switch it set out with is done
            // (#406). One cut short (STOP WAITING, a stall) leaves the mark, and it is tried again an hour on.
            if !scanWasAbandoned, libraryChoiceMark != nil, libraryChoiceMark == choiceTried { libraryChoiceMark = nil }
            saveLibrarySnapshotIfNeeded(clearsScanProgress: !readPartial)
            LibraryLoadProbe.mark("snapshotSaved")

            let durationMs = Int(Date().timeIntervalSince(loadStartedAt) * 1000)
            Analytics.track(.libraryLoadCompleted(
                channelCount: channels.count,
                itemCount: allItems.count,
                background: isBackground,
                durationMs: durationMs,
                partial: readPartial
            ))
            if channels.isEmpty {
                Analytics.track(.libraryLoadEmpty)
            }

            // The lineup only really changes on a load, so this is the cheap
            // place to refresh what the Top Shelf shows. No-ops until the App
            // Group exists.
            refreshTopShelfSnapshot()

            // Library loaded successfully — clear the "first-login" flag so future failures
            // (e.g. server restart, token rotation) get the proper "session expired" message.
            justAuthenticated = false
            lastFailureDiagnostic = nil
        } catch let api as PlexAPIService.APIError {
            isLoading = false
            isBackgroundRefreshing = false
            isLoadStalling = false
            endLoadInPlace(readWhole: false)
            print("[Plex90] loadLibrary failed: \(api)")
            let reason = String(describing: api)
            if isBackground {
                // Silent to the user; still important for reliability metrics.
                Analytics.track(.libraryRefreshBackgroundFailed(reason: reason))
            } else {
                Analytics.track(.libraryLoadFailed(reason: reason, background: false))
                errorMessage = Self.userFacingPlexAPIServiceError(api, justAuthenticated: justAuthenticated, backend: backendKind)
                lastFailureDiagnostic = diagnosticString(for: api)
                if case .unauthorized = api, !justAuthenticated {
                    await resolveUnauthorizedLoadFailure()
                }
            }
        } catch is CancellationError {
            isLoading = false
            isBackgroundRefreshing = false
            isLoadStalling = false
            endLoadInPlace(readWhole: false)
            errorMessage = nil
        } catch {
            isLoading = false
            isBackgroundRefreshing = false
            isLoadStalling = false
            endLoadInPlace(readWhole: false)
            print("[Plex90] loadLibrary failed: \(error)")
            let reason = Self.analyticsReason(for: error)
            if isBackground {
                Analytics.track(.libraryRefreshBackgroundFailed(reason: reason))
            } else {
                Analytics.track(.libraryLoadFailed(reason: reason, background: false))
                errorMessage = Self.userFacingLoadLibraryError(error, backend: backendKind, serverURL: serverURL)
                let host = URL(string: serverURL)?.host ?? "?"
                if let stalled = error as? LibraryLoadStalled {
                    lastFailureDiagnostic = "\(host) · stalled \(Int(stalled.secondsWithoutProgress))s"
                } else {
                    lastFailureDiagnostic = "\(host) · \((error as NSError).domain) \((error as NSError).code)"
                }
            }
        }
    }

    // MARK: - Library snapshot (same-day relaunch avoids full Plex scan)

    /// Restore lineup from disk when credentials match. Returns true even for stale (>24h) snapshots.
    /// One small request per server. Nil whenever any server cannot answer, so an outage
    /// or a backend without timestamps falls back to the ordinary scan rather than a skip.
    func currentLibrarySignature() async -> String? {
        guard backendKind == .plex, !selectedServers.isEmpty else { return nil }
        var parts: [String] = []
        for server in selectedServers {
            let backend = apiForServer(server)
            guard let sections = try? await backend.loadSections(),
                  let sig = LibraryChangeSignature.signature(serverID: server.machineIdentifier, sections: sections) else {
                return nil
            }
            parts.append(sig)
        }
        return LibraryChangeSignature.combine(parts)
    }

    /// The 6h refresh, made to ask before it scans. A guide that hasn't changed on the
    /// server is not rebuilt; past the 24h cap it is rebuilt regardless.
    /// The launch's background refresh of a stale library, started only once the guide has landed and the first
    /// channel is playing (`LaunchRefreshDeferral`). It used to start the moment the guide was handed over, and on an
    /// Apple TV HD (two cores) its scan and rebuild competed with the guide's first draw and the first channel's start.
    func refreshLibraryOnceSettled(cap: TimeInterval = LaunchRefreshDeferral.cap,
                                   poll: Duration = .milliseconds(250)) async {
        // The sign-in this refresh is for. A sign-out, or a server switch, while it waits makes it someone else's.
        let session = librarySessionGeneration
        let start = Date()
        var playingSince: TimeInterval?
        while !Task.isCancelled, session == librarySessionGeneration {
            let waited = Date().timeIntervalSince(start)
            if playingSince == nil, isVideoPlaying { playingSince = waited }
            if LaunchRefreshDeferral.isSettled(waited: waited, playingSince: playingSince, cap: cap) { break }
            try? await Task.sleep(for: poll)
        }
        // Signed out or switched while it waited (even signed in again since), refreshed by hand, or a load already
        // running: nothing to do.
        guard !Task.isCancelled, session == librarySessionGeneration, hasCredentials, isLibraryStale, !isLoading else { return }
        await refreshLibraryIfChanged()
    }

    func refreshLibraryIfChanged() async {
        let now = Int(libraryClock().timeIntervalSince1970)
        // The last read had gaps less than an hour ago (I-162): not again yet, so a show that always fails cannot cause
        // constant full reads. The 15-minute tick comes back for it.
        guard scanGapLedger.mayReadAgain(now: now) else {
            print("[Plex90] REFRESH: the last read had gaps \((now - (scanGapLedger.lastPartialReadAt ?? now)) / 60) min ago, reading again after an hour")
            return
        }
        lastLibraryCheckAtUnix = now
        let age = now - lastLoadAtUnix
        // A library or server switch no read has finished (#406) is read whatever the server's signature says.
        let choiceOwed = libraryChoiceMark?.isOwed(now: now) == true
        let current = await currentLibrarySignature()
        if !choiceOwed, LibraryChangeSignature.shouldSkipRefresh(ageSeconds: age, stored: librarySignature, current: current,
                                                    hardCapSeconds: LibrarySnapshotStore.forceRefreshAfterSeconds) {
            print("[Plex90] REFRESH: library unchanged on server (\(age / 3600)h since scan), skipping rebuild")
            isLibraryStale = false
            return
        }
        print("[Plex90] REFRESH: \(age / 3600)h since scan, signature \(current == nil ? "unavailable" : "changed"), reloading in background")
        await loadLibrary(background: true)
    }

    /// Drops second copies of a title that arrived under two identities for the same server
    /// (see dedupingServers). Keyed on the server's host plus ratingKey, so two genuinely
    /// different servers that happen to reuse a ratingKey both keep their item.
    static func dedupingItems(_ items: [PlexMediaItem], servers: [ServerRef]) -> [PlexMediaItem] {
        func host(_ url: String) -> String {
            guard let u = URL(string: url), let h = u.host?.lowercased() else { return url.lowercased() }
            return "\(h):\(u.port ?? 32400)"
        }
        var hostByServerID: [String: String] = [:]
        for s in servers { hostByServerID[s.machineIdentifier] = host(s.baseURL) }
        func key(_ item: PlexMediaItem) -> String {
            let sid = item.serverID ?? ""
            return (hostByServerID[sid] ?? (sid.lowercased().hasPrefix("http") ? host(sid) : sid)) + "|" + item.ratingKey
        }
        // Find the duplicates first. Usually there are none, and then the input goes back
        // as is instead of a second full copy of the library being built next to it.
        var seen = Set<String>()
        seen.reserveCapacity(items.count)
        var duplicates = IndexSet()
        for (i, item) in items.enumerated() where !seen.insert(key(item)).inserted {
            duplicates.insert(i)
        }
        seen = []
        guard !duplicates.isEmpty else { return items }
        var out: [PlexMediaItem] = []
        out.reserveCapacity(items.count - duplicates.count)
        for (i, item) in items.enumerated() where !duplicates.contains(i) {
            out.append(item)
        }
        if out.count != items.count {
            print("[Plex90] LOAD: removed \(items.count - out.count) duplicate items (same server, two identities)")
        }
        return out
    }

    func restoreLibraryFromSnapshotIfNeeded() async -> Bool {
        guard hasCredentials else {
            InstallDiagnostics.note("snapshot: restore skipped, no credentials in memory")
            return false
        }
        guard !isUITestStubLibrarySuccess else { return false }
        // Reading and decoding the files is the slow part (seconds at 400k items); keep it
        // off the main actor so the launch screen stays responsive.
        let seed = snapshotIdentitySeed
        var loaded: LibrarySnapshotStore.Loaded?
        do {
            loaded = try await Task.detached(priority: .userInitiated) {
                try LibrarySnapshotStore.loadSnapshot(identity: seed)
            }.value
        } catch {
            InstallDiagnostics.fail("snapshot: restore threw \(String(describing: error)), falling back to full scan")
            return false
        }
        // `found` is the only owner of the decoded items from here on, so applying it can
        // drop them as soon as the deduplicated copy exists.
        guard var found = loaded else { return false }
        loaded = nil
        // A snapshot whose items were scanned from a server that is no longer signed in
        // (written by a scan that outlived a Disconnect, before that was stopped) would
        // restore a guide where nothing plays. Rescan instead.
        let foreign = found.snapshot.allItems.reduce(0) { $0 + (itemBelongsToConnectedServers($1) ? 0 : 1) }
        if foreign > 0 {
            InstallDiagnostics.note("snapshot: \(foreign) of \(found.snapshot.allItems.count) items belong to a server that is not signed in, rescanning")
            LibrarySnapshotStore.clear()
            DailyManifestStore.clearAll(credentialFingerprint: scheduleCredentialFingerprint)
            return false
        }
        var isStale = found.isStale
        let fromLegacyFile = found.fromLegacyFile
        let savedScanFields = found.snapshot.scanFieldsVersion
        applyLibrarySnapshot(&found.snapshot)
        // The first channel is tuned once the lineup is final, its day packed off the main actor.
        await openFirstChannelOffMain()
        libraryScanFieldsVersion = savedScanFields
        if LibrarySnapshotStore.scanNeedsRefresh(backend: backendKind, savedVersion: savedScanFields) {
            // Read by the old scan: on Emby no title here has a certificate or a star rating
            // (#204), and on either a playlist or a track may be in as a film (#205, #206). The
            // guide stays up from the snapshot; the refresh that follows must not be skipped on
            // "the server says nothing changed".
            isStale = true
            librarySignature = nil
            InstallDiagnostics.note("snapshot: read by an older scan (version \(savedScanFields ?? 0)), refreshing in background")
        }
        // A library or server switch no read has finished yet (#406): the restored guide is read again behind it.
        if libraryChoiceMark?.isOwed(now: Int(libraryClock().timeIntervalSince1970)) == true { isStale = true }
        isLibraryStale = isStale
        InstallDiagnostics.note("snapshot: restored, stale=\(isStale), enrichment rows=\(enrichmentService.cache.count)")
        if refillEnrichmentAfterRestoreIfNeeded() == nil {
            catchUpFranchisesWithEnrichmentIfNeeded()
        }
        if fromLegacyFile {
            // One-time migration: write it back in the chunked format, which removes the
            // legacy file on commit, so the next launch never decodes the big file again.
            saveLibrarySnapshotIfNeeded()
        }
        return true
    }

    /// Takes the snapshot inout so its item array can be released as soon as the
    /// deduplicated copy exists, instead of both living until the restore returns.
    private func applyLibrarySnapshot(_ snap: inout LibrarySnapshotV1) {
        // The rows carry the numbers of the build that saved them; the channels.json the guide is built
        // from now (the kept live copy, else this build's, N-074) decides. Only differs after a renumbering.
        let bundledNumbers = Dictionary(ChannelConfigStore.active().result.channels.map { ($0.id, $0.number) },
                                        uniquingKeysWith: { first, _ in first })
        let renumbered = snap.renumberChannels(bundledNumbers)
        if renumbered > 0 {
            InstallDiagnostics.note("snapshot: \(renumbered) channels take this build's numbers")
        }
        var restored = Self.dedupingItems(snap.allItems, servers: selectedServers)
        snap.allItems = []
        musicEnrichmentService.loadDiskCache()
        // Before any pool is rebuilt from this restore (a package switch, an iCloud lineup):
        // the rows the last pass saved, so networks, keywords and scores are there (I-073).
        enrichmentService.loadDiskCache()
        restored = musicEnrichmentService.itemsWithDisplayMetadata(restored)
        allItems = restored
        restored = []

        // id -> index into allItems, first occurrence wins (as refreshChannelPools resolved
        // it). An index is 8 bytes; a dictionary of whole items cost ~500 bytes an entry.
        var indexById: [String: Int] = [:]
        indexById.reserveCapacity(allItems.count)
        for (i, item) in allItems.enumerated() where indexById[item.id] == nil {
            indexById[item.id] = i
        }
        let items = allItems
        let lookup: (String) -> PlexMediaItem? = { id in indexById[id].map { items[$0] } }

        serverName = snap.serverName
        isConnected = true
        errorMessage = nil
        lastLoadAtUnix = snap.lastLoadAtUnix
        librarySignature = snap.librarySignature
        skippedNoRuntimeCount = snap.skippedNoRuntime ?? 0

        // The bundle list in UserDefaults is the latest choice, and may be newer than the
        // snapshot (a toggle that never re-saved it, or a lineup that arrived from another
        // Apple TV through iCloud while this one was off). Read it before the snapshot
        // overwrites it.
        let storedBundleIDs = AppDefaults.standard.stringArray(forKey: PreferenceSync.enabledBundlesKey)
        enabledBundleIDs = Set(snap.enabledBundleIDList)
        bundles = snap.bundleDefinitions.map { def in
            def.toChannelBundle(enabled: enabledBundleIDs.contains(def.id))
        }
        exclusiveRules = snap.exclusiveRuleJSON.map { $0.toExclusiveRule() }
        channelConfigChannels = snap.channelConfigRows.map {
            Channel.fromSnapshotRow($0, itemLookup: lookup, includePool: false)
        }
        // Pools resolve against allItems, which already carries the music display metadata,
        // so the old refreshChannelPools pass here (a second full id -> item dictionary)
        // produced the same pools.
        allChannels = snap.allChannelRows.map {
            Channel.fromSnapshotRow($0, itemLookup: lookup, includePool: true)
        }
        discoveredCollections = snap.discoveredCollectionRows.map { $0.resolve(itemLookup: lookup) }
        // The found list is restored as saved, with the viewer's current switches applied;
        // `refillEnrichmentAfterRestoreIfNeeded` rebuilds it if the cache has to be refilled.
        foundFranchises = (snap.foundFranchiseRows ?? []).map {
            $0.resolve(itemLookup: lookup, enabledIDs: enabledFranchiseIDs, disabledIDs: disabledFranchiseIDs)
        }
        foundFranchisesResolved = snap.foundFranchiseRows != nil
        foundFranchisesEnrichmentRows = snap.foundFranchiseEnrichmentRows

        scanSectionIndex = 0
        scanTotalSections = 0
        scanItemsFound = allItems.count

        // Collection lineup no longer exposes per-category toggles; keep bundles enabled when discoveries exist.
        syncCollectionCategoryBundlesWithDiscoveries(persistPreferences: false)
        let preferredBundleIDs = Self.preferredBundleIDsAfterSnapshot(
            stored: storedBundleIDs, snapshotWithDiscoveries: enabledBundleIDs,
            discoveredCategoryBundleIDs: Set(discoveredCollections.map(\.category.bundleID)))
        if preferredBundleIDs == enabledBundleIDs { saveBundlePreferences() }
        for i in bundles.indices {
            bundles[i].enabled = enabledBundleIDs.contains(bundles[i].id)
        }

        // Runtime channels come back from the restored lists rather than the stored rows,
        // so the found-franchise channel ids are known to applyBundleFilter. Same content,
        // same numbering: the lists are what the rows were built from.
        materializeDynamicChannels()
        applyBundleFilter()
        // No channel is tuned here: `restoreLibraryFromSnapshotIfNeeded` tunes the first one once this returns
        // (`openFirstChannelOffMain`), after any rebuild below, so its day is packed for the lineup that stays.
        if preferredBundleIDs != enabledBundleIDs {
            print("[Sync] snapshot lineup differs from the saved one, rebuilding to the saved lineup")
            applyEnabledBundleIDs(preferredBundleIDs)
        }
        if discoveredCollections.contains(where: { $0.enabled != enabledCollectionKeys.contains($0.id) }) {
            print("[Sync] snapshot collections differ from the saved ones, rebuilding")
            applyEnabledCollectionKeys(enabledCollectionKeys)
        }
        print("[Plex90] Snapshot: restored from disk (no Plex crawl)")
    }

    /// True while no enrichment row is in memory for a library that has TMDB ids: a pool
    /// built now cannot see networks, keywords or scores. Clears when the disk cache loads
    /// or a pass lands.
    var enrichmentPending: Bool {
        enrichmentService.cache.isEmpty && allItems.contains { $0.tmdbID != nil }
    }

    /// The disk cache was missing or past its TTL on this restore, and the 6h refresh will
    /// skip an unchanged library, so nothing else would fill it this session. Refill it in
    /// the background (the shared Supabase cache answers nearly all of it) and refilter the
    /// lineup when it lands, the way the web tuner's `onCacheReady` does. A no-op when
    /// enrichment is not configured, when the library carries no TMDB ids, or in a UI stub.
    @discardableResult
    func refillEnrichmentAfterRestoreIfNeeded() -> Task<Void, Never>? {
        guard enrichmentPending, !isUITestStubLibrarySuccess else { return nil }
        guard EnrichmentService.missingConfiguration(
            tmdbAPIKey: TMDBConfig.tmdbAPIKey, tmdbProxyURL: TMDBConfig.tmdbProxyURL,
            supabaseURL: TMDBConfig.supabaseURL, supabaseAnonKey: TMDBConfig.supabaseAnonKey).isEmpty else { return nil }
        let session = librarySessionGeneration
        let items = allItems
        let gates = OMDBGate.gates(from: channelConfigChannels.compactMap(\.rules))
        let refreshOrigin = enabledPackagesUseCountries(channelConfigChannels)
        print("[Plex90] ENRICHMENT: no cached rows after restore, refilling in the background")
        let task = Task { [weak self] in
            guard let self else { return }
            await self.enrichmentService.enrichItems(items, omdbGates: gates, refreshMissingOrigin: refreshOrigin)
            guard !Task.isCancelled, session == self.librarySessionGeneration, !self.isLoading else { return }
            guard !self.enrichmentService.cache.isEmpty else { return }
            // The two slow passes run off the main actor and are applied in one step each (a launch used to hold
            // the main actor for 9 to 14 s here); a result made stale meanwhile is discarded and recomputed.
            guard await self.refilterChannelsWithEnrichmentOffMain() else { return }
            await self.rebuildFoundFranchisesOffMain()
            guard !Task.isCancelled, session == self.librarySessionGeneration, !self.isLoading else { return }
            self.materializeDynamicChannels()
            self.applyBundleFilter()
            self.saveLibrarySnapshotIfNeeded()
        }
        enrichmentRefillTask = task
        return task
    }

    /// A package with a channel that has a country rule was switched on (THE TELLY is off by default). The library's
    /// enrichment pass reads the rows with no origin countries again only while such a channel is on, so after it the
    /// new channels would stay thin until the next load. Reads those rows again now from TMDB (no Supabase read, no
    /// OMDb), after any refill still running, then refilters the lineup. A no-op when no row lacks its origin.
    @discardableResult
    func refetchOriginsAfterEnableIfNeeded(_ newlyEnabled: [ChannelBundle]) -> Task<Void, Never>? {
        let ids = Set(newlyEnabled.flatMap(\.channelIDs))
        guard !ids.isEmpty,
              channelConfigChannels.contains(where: { ids.contains($0.id) && !($0.rules?.countries ?? []).isEmpty }),
              !allItems.isEmpty, !isUITestStubLibrarySuccess else { return nil }
        if originRefetchHook == nil {
            guard EnrichmentService.missingConfiguration(
                tmdbAPIKey: TMDBConfig.tmdbAPIKey, tmdbProxyURL: TMDBConfig.tmdbProxyURL,
                supabaseURL: TMDBConfig.supabaseURL, supabaseAnonKey: TMDBConfig.supabaseAnonKey).isEmpty else { return nil }
        }
        let session = librarySessionGeneration
        let previous = enrichmentRefillTask
        let task = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, session == self.librarySessionGeneration, !self.isLoading else { return }
            let items = self.allItems
            guard items.contains(where: { item in
                self.enrichmentService.enrichment(for: item).map { $0.originCountries == nil } ?? false
            }) else { return }
            print("[Plex90] ENRICHMENT: a country package was switched on; reading rows with no origin again")
            if let hook = self.originRefetchHook {
                await hook(items)
            } else {
                await self.enrichmentService.enrichItems(items, refreshMissingOrigin: true, originOnly: true)
            }
            guard !Task.isCancelled, session == self.librarySessionGeneration, !self.isLoading else { return }
            guard await self.refilterChannelsWithEnrichmentOffMain() else { return }
            guard !Task.isCancelled, session == self.librarySessionGeneration, !self.isLoading else { return }
            self.applyBundleFilter()
            self.saveLibrarySnapshotIfNeeded()
        }
        enrichmentRefillTask = task
        return task
    }

    /// True when the enrichment in memory puts more titles in TMDB collections than the found franchises were
    /// built with: the rows arrived after that pass (a refill that never re-saved the snapshot, a full scan whose
    /// cache check failed), so a collection-only franchise (JAMES BOND, ROCKY) or a stock fold is missing.
    var franchisesBehindEnrichment: Bool {
        let rows = enrichmentService.franchiseRowCount
        return rows > 0 && rows > (foundFranchisesEnrichmentRows ?? -1)
    }

    /// After a restore whose enrichment came from disk: rebuild the franchises from it when they were built with
    /// less, off the main actor, then the runtime channels and the snapshot. Numbers are sticky, so a franchise
    /// that appears takes the next free number and every channel already on keeps its own.
    @discardableResult
    func catchUpFranchisesWithEnrichmentIfNeeded() -> Task<Void, Never>? {
        guard franchisesBehindEnrichment, !isUITestStubLibrarySuccess else { return nil }
        let session = librarySessionGeneration
        print("[Plex90] FRANCHISES: enrichment has \(enrichmentService.franchiseRowCount) collection rows, built with \(foundFranchisesEnrichmentRows.map(String.init) ?? "unknown"); rebuilding")
        let task = Task { [weak self] in
            guard let self else { return }
            guard await self.rebuildFoundFranchisesOffMain() else { return }
            guard !Task.isCancelled, session == self.librarySessionGeneration, !self.isLoading else { return }
            self.materializeDynamicChannels()
            self.applyBundleFilter()
            self.saveLibrarySnapshotIfNeeded()
        }
        enrichmentRefillTask = task
        return task
    }

    /// Stable, PII-free label for an unexpected library-load failure.
    ///
    /// This exists because the analytics reason used to be `error.localizedDescription`,
    /// which is free-form text the app does not control. Some Foundation and third-party
    /// errors interpolate the failing URL into that string, which would have put a user's
    /// server address into an analytics event and contradicted the privacy policy.
    /// Domain plus code is enough to group failures and cannot carry a hostname.
    static func analyticsReason(for error: Error) -> String {
        if error is LibraryLoadStalled { return "load_stalled" }
        let ns = error as NSError
        return "\(ns.domain)_\(ns.code)"
    }

    /// Captures the library on the main actor (copy-on-write, no copying) and writes it on
    /// a background queue in chunks. Returns immediately.
    ///
    /// `clearsScanProgress`: this save follows a scan that read every section, so the sections
    /// a first setup kept on disk (`LibraryScanProgressStore`) are removed once, and only once,
    /// the snapshot has committed.
    func saveLibrarySnapshotIfNeeded(clearsScanProgress: Bool = false) {
        guard !isUITestStubLibrarySuccess else { return }
        // The guide in memory is from before a library or server switch no read has finished (#406): it is saved without
        // what was switched off, so a relaunch never brings that back and still has a guide while the server is down.
        var items = allItems
        var channelsToSave = allChannels
        if guideHoldsOldLibraryChoice {
            let keep = libraryChoiceFilter()
            items = items.filter(keep)
            channelsToSave = channelsToSave.map { var channel = $0; channel.itemPool = channel.itemPool.filter(keep); return channel }
        }
        let payload = LibrarySnapshotStore.makePayload(
            identity: snapshotIdentitySeed,
            serverName: serverName,
            librarySignature: librarySignature,
            lastLoadAtUnix: lastLoadAtUnix,
            allItems: items,
            channelConfigChannels: channelConfigChannels,
            allChannels: channelsToSave,
            bundles: bundles,
            enabledBundleIDs: enabledBundleIDs,
            exclusiveRules: exclusiveRules,
            discoveredCollections: discoveredCollections,
            foundFranchises: foundFranchises,
            scanFieldsVersion: libraryScanFieldsVersion,
            skippedNoRuntime: skippedNoRuntimeCount,
            franchiseEnrichmentRows: foundFranchisesEnrichmentRows
        )
        LibraryLoadProbe.mark("snapshot.capture")
        if clearsScanProgress {
            LibrarySnapshotStore.saveInBackground(payload, onCommit: { LibraryScanProgressStore.clearAll() })
        } else {
            LibrarySnapshotStore.saveInBackground(payload)
        }
    }

    /// Whether an item is in the library choice as it is: from a server that is on, and not from a library switched off.
    /// An item that names no library (a guide read before items were stamped with theirs) cannot be told apart and stays.
    func libraryChoiceFilter() -> (PlexMediaItem) -> Bool {
        let turnedOff = deselectedLibrarySectionKeys.union(availableLibrarySections.filter(isLibrarySectionDeselected).map(\.id))
        return { [self] item in
            guard itemBelongsToConnectedServers(item) else { return false }
            guard let library = item.libraryKey, let server = item.serverID else { return true }
            return !turnedOff.contains(LibrarySectionRef.storageKey(serverID: server, sectionKey: library))
        }
    }
}
