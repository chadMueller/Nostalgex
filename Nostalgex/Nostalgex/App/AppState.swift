import Foundation
import Observation
import SwiftUI
import AVFoundation
import Combine
import UIKit

@MainActor
@Observable
class AppState {
    // MARK: - Dependencies

    let credentialStore: any CredentialStoring
    /// Mirrors the synced display and lineup preferences to iCloud. See PreferenceSync.
    let preferenceSync: PreferenceSync

    init(credentialStore: any CredentialStoring = KeychainCredentialStore(),
         preferenceSync: PreferenceSync? = nil) {
        self.credentialStore = credentialStore
        #if DEBUG
        // A harness's AppState must not become `shared`'s applier: that is the host app's.
        self.preferenceSync = preferenceSync ?? (HarnessIsolation.isActive ? .isolated() : .shared)
        #else
        self.preferenceSync = preferenceSync ?? .shared
        #endif
        self.preferenceSync.applier = self
        self.iCloudSyncEnabled = self.preferenceSync.isEnabled
        // Unit tests call it themselves with a suite of their own.
        if !Self.underUnitTests { migrateFranchiseDefaultsIfNeeded() }

        // UI tests run in a shared simulator environment; allow a launch argument to reset
        // persisted credentials so tests don't leak state across runs.
        // Both flags delete or rewrite stored data, so they act only under HarnessIsolation
        // (TestLaunchFlags): on a launch with the real stores they are ignored.
        let reproAppReviewFlow = TestLaunchFlags.isOn("-reproAppReviewFlow")
        if TestLaunchFlags.isOn("-uiTestResetCredentials") || reproAppReviewFlow {
            credentialStore.delete(key: "plex_server_url")
            credentialStore.delete(key: "plex_token")
            AppDefaults.standard.removeObject(forKey: "plex_server_url")
            AppDefaults.standard.removeObject(forKey: "plex_token")
            LibrarySnapshotStore.clear()
        }

        setupBackgroundObservers()

        // Deterministic App Review repro harness: simulate a "connected + loaded" state.
        if reproAppReviewFlow {
            serverURL = "https://example.com"
            token = "TEST_TOKEN"
            saveCredentials()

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
        }
    }

    // MARK: - Background / foreground observation

    /// Wall-clock start of the current foreground period. Set on init and on
    /// `willEnterForeground`; drained by `emitSessionEnded()` on backgrounding.
    /// Used only by analytics — no UI depends on it.
    private var analyticsSessionStartedAt: Date = Date()

    private var reportingBackgroundTask: UIBackgroundTaskIdentifier = .invalid

    private func finishReportingBackgroundTask() {
        guard reportingBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(reportingBackgroundTask)
        reportingBackgroundTask = .invalid
    }

    /// Ends the tracker's session for the background and asks tvOS for a few seconds so
    /// the stop and the Continue Watching cleanup reach the server before suspension
    /// (PR #18's grace period). Nothing to wait for when reporting is off. Best effort:
    /// a force quit, network loss or the OS expiring the task can still drop it.
    private func reportPlaybackBackgrounded() {
        finishReportingBackgroundTask()
        guard let tracker = playbackTracker else { return }
        let identifier = tracker.hasReportingWork && !isDemoMode
            ? UIApplication.shared.beginBackgroundTask(withName: "Finish playback report") { [weak self] in
                self?.finishReportingBackgroundTask()
            }
            : .invalid
        reportingBackgroundTask = identifier
        tracker.onBackground()
        guard identifier != .invalid else { return }
        Task { @MainActor [weak self] in
            await ReportQueue.shared.drain()
            guard let self, self.reportingBackgroundTask == identifier else { return }
            self.finishReportingBackgroundTask()
        }
    }

    private func setupBackgroundObservers() {
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                // Flush watch time before the tracker's own background handler zeroes it.
                self?.emitPlaybackStoppedForActiveSession()
                self?.reportPlaybackBackgrounded()
                // Then close out the foreground period. Ordering matters: watch time
                // rides its own signal, and app.session.ended is the umbrella around
                // it.
                self?.emitSessionEnded()
            }
            .store(in: &_lifetimeObservers)

        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.playbackTracker?.onForeground()
                self?.revalidateSleepTimerOnForeground()
                // Start a fresh foreground window so the next background emits the
                // right duration.
                self?.analyticsSessionStartedAt = Date()
            }
            .store(in: &_lifetimeObservers)
    }

    /// Sends `playback.stopped` with the tracker's accumulated active-watch time and
    /// resets that accumulator so subsequent stops don't double-count. Safe to call
    /// when there is no live session: it silently no-ops.
    func emitPlaybackStoppedForActiveSession() {
        guard let tracker = playbackTracker,
              let channel = currentChannel,
              let delivery = currentPlaybackDelivery else { return }
        let seconds = tracker.flushWatchSecondsForAnalytics()
        // Skip signals with zero time so pause / rapid tune-past cases don't spam.
        guard seconds >= 1.0 else { return }
        Analytics.track(.playbackStopped(
            channelNumber: channel.number,
            backend: analyticsBackend,
            delivery: delivery,
            channel: AnalyticsChannelDescriptor.describe(channel),
            activeWatchSeconds: seconds
        ))
    }

    /// Fires `app.session.ended` with the number of wall-clock seconds this app
    /// process has been in the foreground since the last launch or foreground
    /// return. Zero-length windows are skipped so a fast background→foreground
    /// re-entry doesn't send an empty envelope.
    private func emitSessionEnded() {
        let seconds = Date().timeIntervalSince(analyticsSessionStartedAt)
        guard seconds >= 1.0 else { return }
        Analytics.track(.sessionEnded(activeSeconds: seconds))
    }

    // MARK: - UI test hooks

    var isUITestStubLibrarySuccess: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestStubLibrarySuccess")
        || TestLaunchFlags.isOn("-reproAppReviewFlow")
    }

    var isUITestInstantAuth: Bool {
        TestLaunchFlags.isOn("-uiTestInstantAuth")
        || TestLaunchFlags.isOn("-reproAppReviewFlow")
    }

    // MARK: - Stored credentials (Keychain-backed)

    /// A Plex server the user has chosen to include. The Plex token is account-level and
    /// works against every server, so multi-server is one shared token + this list.
    struct ServerRef: Codable, Hashable, Identifiable {
        let machineIdentifier: String
        let name: String
        let baseURL: String
        let owned: Bool
        /// Per-server access token (shared servers reject the account token). Optional
        /// for back-compat with older persisted entries; falls back to the account token.
        var token: String? = nil
        /// Jellyfin user id (paired with `token` as the access token). Nil for Plex.
        var userId: String? = nil
        var id: String { machineIdentifier }
    }

    /// Primary server URL — mirrors `selectedServers.first` for display and legacy
    /// single-server paths (demo, App Review repro). Source of truth is `selectedServers`.
    var serverURL: String = "" {
        didSet { registerScheduleLineup() }
    }
    var token: String     = ""
    var serverName: String = ""

    /// Which media backend the user authenticated with. Drives `apiForServer`.
    /// Defaults to `.plex` so existing installs keep working without re-auth.
    var backendKind: MediaBackendKind = .plex {
        didSet { registerScheduleLineup() }
    }
    /// Jellyfin user id (paired with `token` as the access token when on Jellyfin).
    var jellyfinUserId: String = "" {
        didSet { registerScheduleLineup() }
    }

    static let backendKindKey = "backend_kind"
    static let jellyfinUserIdKey = "jellyfin_user_id"

    /// User-facing name of the active backend ("Plex" / "Jellyfin"). Drives Settings copy.
    var backendDisplayName: String {
        switch backendKind {
        case .plex: return "Plex"
        case .jellyfin: return "Jellyfin"
        case .emby: return "Emby"
        }
    }

    /// Backend value used on analytics signals. `.demo` when the session is running on
    /// bundled sample channels — separate from real backends so demo watch time can be
    /// filtered out on the dashboard without touching the real cohort.
    var analyticsBackend: AnalyticsBackend {
        if isDemoMode { return .demo }
        switch backendKind {
        case .plex: return .plex
        case .jellyfin: return .jellyfin
        case .emby: return .emby
        }
    }

    /// Servers feeding the library. Persisted. Empty in demo / App Review repro
    /// (those use `serverURL`/`token` directly).
    var selectedServers: [ServerRef] = [] {
        didSet { registerScheduleLineup() }
    }
    /// Most recent discovery result — drives the login picker and the Settings server list.
    var availableServers: [ServerRef] = []

    static let serversKey = "plex_servers"

    // MARK: - Library selection (I-054)

    /// True once servers are chosen and there is more than one library section to pick
    /// from across them. Drives the onboarding `LibrarySelectionView`, the step between
    /// server selection and the first scan. A backend with exactly one section never
    /// sets this, there is nothing to choose, so existing single-library accounts see
    /// no new screen.
    var needsLibrarySelection: Bool = false
    /// True while a launch is re-reading the libraries to show a choice the viewer still owes (see
    /// `LibrarySectionSelectionStore.pickOwed`). RootView shows the loading screen, not an empty guide, meanwhile.
    var isResumingLibraryPick: Bool = false
    /// Sections the library-selection screen is currently showing (onboarding only).
    /// Cleared once CONTINUE commits a choice.
    var pendingLibrarySections: [LibrarySectionRef] = []
    /// Sections last seen across every selected server, kept so Settings can show the
    /// full list (including one picked off in onboarding) without a live re-fetch on
    /// every render. Refreshed by `refreshAvailableLibrarySections()`, the same idea as
    /// `availableServers`.
    var availableLibrarySections: [LibrarySectionRef] = []
    /// Which library sections are turned off, keyed by `LibrarySectionRef.id`. Loaded at
    /// init (plain UserDefaults, like `enabledBundleIDs`), written through
    /// `LibrarySectionSelectionStore` on every change. Default is empty, every section
    /// on, until the onboarding screen or Settings turns one off.
    var deselectedLibrarySectionKeys: Set<String> = LibrarySectionSelectionStore.load()
    /// Libraries the user hides from the Jellyfin home screen that the viewer switched ON, keyed
    /// by `LibrarySectionRef.id`. A hidden library is listed in LIBRARIES but off until it is in
    /// here (`LibrarySectionSelectionStore.hiddenSectionsOnByDefault` flips that).
    var includedHiddenLibrarySectionKeys: Set<String> = LibrarySectionSelectionStore.loadIncludedHidden()
    /// `LibrarySectionSelectionStore.hiddenSectionsOnByDefault`, a property so a test can set the other
    /// position. Nothing but a test ever changes it.
    var hiddenSectionsOnByDefault: Bool = LibrarySectionSelectionStore.hiddenSectionsOnByDefault

    // MARK: - App state

    var isConnected: Bool = false
    var isLoading: Bool = false
    /// The one answer `RootView` writes to tvOS's idle timer: playback, the weather channel on
    /// screen, or a load the viewer is watching holds the TV awake. See `ScreenAwakePolicy`.
    var keepsScreenAwake: Bool {
        ScreenAwakePolicy.keepsAwake(playbackState: playbackState, isLoading: isLoading, hasCredentials: hasCredentials,
                                     weatherOnScreen: WeatherController.shared.holdsScreenAwake)
    }

    /// False until launch has finished reading the Keychain. RootView gates on this so a
    /// signed-in user is never shown the connect screen: credentials are loaded in a
    /// `.task`, which SwiftUI runs AFTER the first body evaluation, so `hasCredentials`
    /// is false for at least one frame on every launch. On an Apple TV HD the Keychain
    /// read is slow enough (and `hydrateCredentialsWithRetry` sleeps a second per
    /// transient refusal) that the connect screen was on screen long enough to press,
    /// and the press appeared to "go straight through" when hydration landed underneath.
    var didAttemptCredentialHydration: Bool = false

    /// First loads still running with nothing on screen yet (N-107): the launch's saved guide read
    /// (or its full library load when there is none), TRY AGAIN, and the library read and first load
    /// after a sign-in. None of those set `isLoading` for their whole length: reading the saved guide
    /// never does (about four seconds on an Apple TV 4K, 1st gen, about 20 on an Apple TV HD), and a
    /// sign-in reads the server's libraries before its load starts. While any is running, an empty
    /// lineup means "not loaded yet", not "no channels". A count, not a flag, so a load started inside
    /// another (a library pick resumed at launch) cannot end the outer one's wait.
    var firstLoadHolds: Int = 0 {
        // A new first load starts with no guide prepared: the one from before belongs to a lineup that is gone.
        didSet { if oldValue == 0, firstLoadHolds > 0 { preparedGuide = nil } }
    }
    var isAwaitingFirstLoad: Bool { firstLoadHolds > 0 }

    /// The guide's grid, built once before a first load hands over to the guide, so the guide never comes up with
    /// rows and no programmes. Building every schedule takes about 0.1 s on the simulator and was about 8 s on an
    /// Apple TV HD with a background refresh running; until now the guide drew its rows first and filled them when
    /// that build landed. TunerView starts from this grid and rebuilds on its own clock from there.
    struct PreparedGuide {
        let schedules: [Int: ChannelSchedule]
        let builtAt: Date
    }
    var preparedGuide: PreparedGuide? {
        didSet { preparedGuideTaken = false }
    }
    /// The guide has opened on `preparedGuide`. A guide made later in the session (after an empty lineup, or a
    /// full-screen load) starts from its own build, never from this launch-time grid and its window.
    @ObservationIgnored private(set) var preparedGuideTaken = false
    /// The grid a guide being made now opens on: the prepared one until a guide has taken it.
    var preparedGuideForNewGuide: PreparedGuide? { preparedGuideTaken ? nil : preparedGuide }
    func notePreparedGuideTaken() { preparedGuideTaken = true }
    /// Bumped on every change to `channels`, a whole new lineup or one channel's pool, so the hand-off can tell its
    /// grid was built for a lineup that has moved on even where the channel ids are the same.
    @ObservationIgnored private(set) var channelsRevision = 0

    /// When the launch's TUNING IN card first showed (see `TuningInHold`). Set by the card, cleared when a first load
    /// hands over to the guide. Not observed: nothing redraws from it.
    @ObservationIgnored var tuningInShownAt: Date?
    /// Test seam: runs after each off-main build of the hand-off grid has landed, before it is checked against the
    /// lineup. Nil in the app.
    @ObservationIgnored var prepareGuideBuildHook: (@MainActor () async -> Void)?
    /// Test seam: runs after the launch's first channel's schedule is built off the main actor, before it is checked
    /// against the lineup. Nil in the app.
    @ObservationIgnored var openFirstChannelBuildHook: (@MainActor () async -> Void)?

    /// A first load has its channels but the guide's grid is still being built: the root view keeps the loading
    /// screen up, so the hand-off lands on a filled guide.
    var isPreparingFirstGuide: Bool { isAwaitingFirstLoad && !channels.isEmpty && preparedGuide == nil }

    /// "NO CHANNELS FOUND" (or CONNECTION FAILED) is for a load that has finished with no
    /// channels, never for the time a first load is still on its way (N-107).
    var showsEmptyChannels: Bool { channels.isEmpty && !isAwaitingFirstLoad }

    /// Bumped whenever a seasonal invite is answered. `seasonalBundleOnOffer` reads it so
    /// @Observable re-evaluates the guide: the silencing itself lives in UserDefaults,
    /// which observation cannot see, so without this the invite row would sit there after
    /// the viewer declined it.
    var seasonalPromptRevision: Int = 0
    var isBackgroundRefreshing: Bool = false
    /// A live channels.json is being applied (AppState+LiveChannels). Not shown anywhere.
    @ObservationIgnored var isApplyingLiveRules = false
    /// The guide is the front screen: not full screen, not under Settings (TunerView tells us).
    @ObservationIgnored var guideIsOnScreen = false
    var isLibraryStale: Bool = false
    /// Change signature of the library as of the last full scan; nil when unknown.
    var librarySignature: String?
    /// The `LibrarySnapshotStore.scanFieldsVersion` of the request that read `allItems`: the
    /// current one after a scan, the saved one after a restore. What the next snapshot writes.
    var libraryScanFieldsVersion: Int?
    /// Last time the library was asked whether it changed, so the 15-minute tick does not
    /// re-ask every time once the 6h mark has passed.
    var lastLibraryCheckAtUnix: Int = 0

    /// False when the keychain accepted a credential write but could not read it back, which
    /// means this session dies on relaunch. Drives a warning rather than letting the user
    /// discover it by being thrown back to the connect screen.
    var credentialsArePersistent: Bool = !AppDefaults.standard.bool(forKey: KeychainService.writeVerificationFailedKey)

    /// Why the app last signed the user out on purpose, surviving relaunch. Cleared by the
    /// next successful sign-in. The involuntary counterpart, signInLossDiagnostic, covers
    /// credentials the DEVICE lost; this covers credentials the APP destroyed.
    var lastSignOutNotice: String? = AppDefaults.standard.string(forKey: AppState.lastSignOutNoticeKey)

    /// Non-nil when a previous session's sign-in vanished without the user disconnecting.
    /// Carries the keychain status code so a lost session reports its own cause from the
    /// connect screen instead of needing a reproduction with a debugger attached.
    var signInLossDiagnostic: String? = nil

    /// Written on every successful save, removed on deliberate disconnect. A launch that
    /// finds the marker but no credentials proves the device lost them; a launch missing
    /// both is indistinguishable from a fresh install (a container wipe takes the marker
    /// with it), which is itself the answer when the connect screen shows no diagnosis.
    static let hasHeldSignInMarkerKey = "nostalgex_has_held_sign_in"
    var libraryUpdateNotice: String? = nil
    /// The loading pattern (`LoadNotice`): a load running in front of a guide that stays up
    /// (a server or library switch from Settings, RESCAN LIBRARY). Nil when none is; the
    /// full-screen `LoadingView` is for a load with no guide yet.
    var guideLoadInPlace: GuideLoadKind? = nil
    /// The block's line under the count: the library being read.
    var guideLoadDetail: String = ""
    /// GUIDE READY's count while it shows in the header (`LoadNotice.readySeconds`).
    var guideReadyTitles: Int? = nil
    /// What the read that GUIDE READY is for left out (I-162): said on the same line ("2 SHOWS MISSING").
    var guideReadyMissing: ScanMissing = .none
    /// How long each failing show, library or server has been kept, and when the last read with gaps was (I-162).
    @ObservationIgnored var scanGapLedger = ScanGapLedger.load()
    /// A library or server switch no finished read has saved a guide for yet (#406, `LibraryChoiceMark`). Saved as it
    /// changes, so it outlives a relaunch.
    @ObservationIgnored var libraryChoiceMark = LibraryChoiceMark.load() {
        didSet { if libraryChoiceMark != oldValue { LibraryChoiceMark.save(libraryChoiceMark) } }
    }
    /// The guide in memory is still the one from before a library or server switch: it may hold what was switched off,
    /// so it is saved without that (`saveLibrarySnapshotIfNeeded`) and a read keeps only items that name their library from it.
    /// False once a read for the new choice puts its own titles in. Not saved: the switch clears the saved guide.
    @ObservationIgnored var guideHoldsOldLibraryChoice = false
    /// The library code's clock: the gap ledger, the once-an-hour re-read and the load stamps. Tests move it.
    @ObservationIgnored var libraryClock: () -> Date = { Date() }
    @ObservationIgnored var guideReadyTask: Task<Void, Never>?
    /// A foreground load is running with the guide still on screen.
    var isLoadingInPlace: Bool { isLoading && guideLoadInPlace != nil && !channels.isEmpty }
    var loadingMessage: String = ""
    /// Step rail + detail line on `LoadingView`.
    var libraryLoadPhase: LibraryLoadPhase = .preparing
    var libraryLoadDetail: String = ""
    var libraryLoadVisibleSteps: [LibraryLoadPhase] = LibraryLoadPhase.visibleSteps(includesCollections: false, includesMusic: false)
    var channelBuildIndex: Int = 0
    var channelBuildTotal: Int = 0
    /// Packages switched on whose channels are still being built. Settings shows a
    /// spinner on these rows so a build in progress doesn't look like a frozen screen.
    var buildingBundleIDs: Set<String> = []
    var errorMessage: String? = nil {
        // Any connect or sign-in failure this launch keeps the rating nudge away.
        didSet { if errorMessage != nil { ratingNudgeLaunch.hadConnectError = true } }
    }

    static let initialLoadCompleteKey = "nostalgex_completed_initial_load"

    /// First full library setup on this device (show “may take a few minutes”).
    var isFirstLibraryLoad: Bool {
        !AppDefaults.standard.bool(forKey: Self.initialLoadCompleteKey)
    }

    /// Set true between a successful PIN auth and the first successful library load.
    /// Used to distinguish "your saved session expired" (relaunch path) from "we just
    /// signed you in and the server immediately rejected the token" (App Store rejection
    /// case). The two need different user-facing messages.
    var justAuthenticated: Bool = false

    /// Short diagnostic shown beneath the CONNECTION FAILED screen. Server URL + HTTP code
    /// (or a short reason). Captures the next rejection screenshot with actionable info
    /// instead of guessing what went wrong.
    var lastFailureDiagnostic: String? = nil

    /// Demo mode bypasses Plex entirely: bundled sample channels, no network. Reviewers
    /// can navigate the full UI without depending on a reachable Plex server.
    var isDemoMode: Bool = false

    /// Section scan progress (0..<totalSections). Used by LoadingView for a progress bar.
    var scanSectionIndex: Int = 0
    var scanTotalSections: Int = 0
    var scanItemsFound: Int = 0

    /// Collection scan progress. Each collection costs a round-trip for its member list, so
    /// on a library with hundreds of collections this phase is long enough to need a bar.
    var collectionScanIndex: Int = 0
    var collectionScanTotal: Int = 0

    /// True while a foreground scan has gone quiet long enough to say so. Drives the
    /// "still waiting" block on LoadingView. Never set during a background refresh — the
    /// user is watching a guide and shouldn't be told about work they didn't start.
    var isLoadStalling: Bool = false

    /// Set by the user choosing to stop waiting on a quiet scan. Consumed by the stall
    /// watch, which then resolves the load the same way an automatic stall does (partial
    /// guide if anything was fetched, clear error if not).
    var loadCancelRequested: Bool = false

    /// Sections the last load went on without because their requests failed for good (a
    /// dropped connection, a server error), named "Server: Section" when more than one
    /// server was read. Empty when every section was read. The guide is built from the rest.
    var lostSectionsLastLoad: [String] = []

    /// The user's way out of a scan that has gone quiet. Resolution is deliberately the
    /// same path as an automatic stall, so there is only one behaviour to reason about.
    func stopWaitingForLibraryScan() {
        guard isLoading else { return }
        Analytics.track(.libraryStopWaitingTapped)
        loadCancelRequested = true
    }

    /// True when the last two library loads ended with the app being killed. RootView then
    /// shows TRY AGAIN / START OVER instead of starting the same load a third time.
    var isHoldingAfterUnfinishedLoads: Bool = false

    /// START OVER: abandon whatever is loading and sign out to the connect screen. The
    /// cancel request stops the server fetch itself (the stall watch cancels it on its next
    /// poll); disconnect() bumps the session generation so nothing the load still has in
    /// flight lands afterwards.
    func startOver() {
        Analytics.track(.settingChanged(key: "start_over", value: isHoldingAfterUnfinishedLoads ? "after_unfinished_loads" : "loading_screen"))
        if isLoading { loadCancelRequested = true }
        isHoldingAfterUnfinishedLoads = false
        LaunchGuard.loadEnded()
        disconnect()
        isLoading = false
        isLoadStalling = false
    }

    func consumeLoadCancelRequest() -> Bool {
        guard loadCancelRequested else { return false }
        loadCancelRequested = false
        return true
    }

    // PIN auth state
    var pinCode: String = ""
    var pinID: Int = 0
    var isAuthInProgress: Bool = false
    var authError: String? = nil
    /// Backend + method for the sign-in currently in flight. Set by the four
    /// `startPINAuth` / `authenticate…` / `startJellyfinQuickConnect` entry points and
    /// cleared once the attempt resolves. Only used by analytics — it drives
    /// `connect.cancelled` / `connect.code_expired`, which need to say WHICH kind of
    /// sign-in the user backed out of.
    var currentAuthAttempt: (backend: AnalyticsBackend, method: AnalyticsConnectMethod)? = nil
    /// True after auth when the account can reach more than one server and the user
    /// hasn't yet chosen which to include. Drives the login server picker.
    var needsServerSelection: Bool = false
    /// True while discovering reachable servers after a successful PIN auth. Lets the
    /// login screen say "finding your servers" instead of leaving the "waiting for
    /// authorization" message up during the (network-bound) discovery step.
    var isDiscoveringServers: Bool = false
    /// Set when a Plex sign-in worked but no server could be reached (or plex.tv didn't send
    /// the server list). The connect screen shows it in place of the backend picker, with
    /// TRY AGAIN (`retryPlexDiscovery`). Cleared by a new sign-in, a success, or BACK.
    var plexConnectHelp: ConnectHelp? = nil
    /// The Plex token from that sign-in, so TRY AGAIN looks for servers again without a new
    /// code at plex.tv/link. Memory only, never stored; gone with `plexConnectHelp`.
    var pendingPlexDiscoveryToken: String? = nil
    /// Jellyfin Quick Connect code the user enters/approves in their dashboard.
    /// Displayed by the login screen while polling, analogous to `pinCode`.
    var jellyfinQuickConnectCode: String = ""
    var pinPollTask: Task<Void, Never>?
    var collectionScanTask: Task<Void, Never>?
    /// The one build of package channels in flight or waiting out its settle time. See
    /// `scheduleBundleBuild`.
    @ObservationIgnored var bundleBuildTask: Task<Void, Never>?
    /// Packages switched on since the last build began; the next build makes all of them.
    @ObservationIgnored var pendingBundleBuildIDs: Set<String> = []
    /// Package builds that reached the guide, for tests: three quick switches cost one.
    @ObservationIgnored var bundleBuildCommits = 0

    // MARK: - Data

    var allItems: [PlexMediaItem] = []
    var allChannels: [Channel] = []
    /// The guide's channels. The scheduler packs each day across all of them, so one title is
    /// never on two at once: it has to know the lineup before any schedule is built.
    var channels: [Channel] = [] {
        didSet {
            channelsRevision &+= 1
            registerScheduleLineup()
            scheduleTitlesOnChannelsCount()
        }
    }

    /// Movies and episodes the last scan dropped because their runtime was under one minute
    /// (or missing). Saved with the library snapshot so it survives a relaunch. Shown under
    /// RESCAN LIBRARY as "N SKIPPED (NO RUNTIME)" when above zero.
    var skippedNoRuntimeCount: Int = 0

    /// How many distinct library titles sit in the pool of at least one channel in the guide
    /// right now (`channels`, so only enabled packages). Nil until counted. Counted off the
    /// main actor a moment after the lineup settles, because every channel's pool is read.
    var titlesOnChannelsCount: Int?
    @ObservationIgnored var titlesOnChannelsTask: Task<Void, Never>?

    /// Where the loaded titles land with every package on (`LibraryDiagnostics.Coverage`),
    /// shown under RESCAN LIBRARY. Counted on demand, off the main actor, when that page is
    /// open (`ensureLibraryCoverage`); nil until then, and for a library past the size cap.
    var libraryCoverage: LibraryDiagnostics.Coverage?
    @ObservationIgnored var libraryCoverageTask: Task<Void, Never>?
    @ObservationIgnored var libraryCoverageKey: String?

    /// Recounts once the lineup has been still for a moment. A package switch, a rescan and
    /// a snapshot restore each set `channels`, some of them several times in a row.
    func scheduleTitlesOnChannelsCount() {
        titlesOnChannelsTask?.cancel()
        let lineup = channels
        titlesOnChannelsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let count = await Task.detached(priority: .utility) {
                LibraryDiagnostics.titlesOnChannels(in: lineup)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.titlesOnChannelsCount = count
        }
    }

    /// Hands the scheduler the lineup under the fingerprint schedules are packed with now.
    /// Called when the channels change and when anything the fingerprint is made of changes
    /// (`snapshotIdentitySeed`: backend, servers, server URL, Jellyfin/Emby user), so it can't
    /// fall behind a sign-in. If it ever did, the scheduler packs each channel on its own,
    /// as every build did before the lineup: duplicates come back, nothing breaks.
    func registerScheduleLineup() {
        // CH 299 (weather) has no pool and no schedule of its own; it is not part of the packing.
        DailyManifestScheduler.setLineup(channels.filter { !$0.isWeather }, credentialFingerprint: scheduleCredentialFingerprint)
    }
    /// Full channel config from JSON (kept for re-filtering after enrichment)
    var channelConfigChannels: [Channel] = []

    // MARK: - TMDB Enrichment

    let enrichmentService = EnrichmentService()
    /// The background refill after a snapshot restore found no enrichment rows (I-073).
    var enrichmentRefillTask: Task<Void, Never>?
    /// Test seam: runs in place of the TMDB-only origin refetch (`refetchOriginsAfterEnableIfNeeded`) with the
    /// library it would read. Nil in the app.
    @ObservationIgnored var originRefetchHook: (@MainActor ([PlexMediaItem]) async -> Void)?
    let musicEnrichmentService = MusicEnrichmentService()

    // MARK: - Bundles & Exclusivity

    var bundles: [ChannelBundle] = []
    var exclusiveRules: [ExclusiveRule] = []
    var channelMemberships: ChannelMemberships = ChannelMembershipsLoader.loadBundled()
    /// Enabled bundle IDs. On first launch (no key saved), only "essentials" is on.
    var enabledBundleIDs: Set<String> = Set(
        AppDefaults.standard.stringArray(forKey: "nostalgex_enabled_bundles") ?? ["nostalgex"]
    )

    /// Maps enabled bundles to their first visible channel for bundle-jump navigation
    var bundleJumpTargets: [(bundleID: String, bundleName: String, firstChannelID: Int, channelColor: Color)] = []

    // MARK: - Collection discovery

    var isScanning: Bool = false
    var scanningMessage: String = ""
    var lastScanDate: Date? = {
        let ts = AppDefaults.standard.double(forKey: "nostalgex_last_scan_date")
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }()
    var discoveredCollections: [DiscoveredCollection] = []
    var enabledCollectionKeys: Set<String> = Set(
        AppDefaults.standard.stringArray(forKey: "nostalgex_enabled_collections") ?? []
    )

    // MARK: - Found franchises (see AppState+Franchises)

    /// Franchises the builder found in the library, stock folds included. Rebuilt after
    /// every enrichment pass and restored from the snapshot in between.
    var foundFranchises: [FoundFranchise] = []
    /// Stable franchise ids the viewer switched on. Found franchises default OFF (since
    /// 1.0.36 every one; `migrateFranchiseDefaultsIfNeeded` kept the old defaults on). Kept as a plain string array in
    /// UserDefaults so iCloud sync can carry it as-is.
    var enabledFranchiseIDs: Set<String> = Set(
        AppDefaults.standard.stringArray(forKey: AppState.enabledFranchisesKey) ?? []
    )
    /// Stable franchise ids the viewer switched OFF. Only changes the outcome for a
    /// `defaultOn` franchise: it stays off across launches and rescans once turned off.
    var disabledFranchiseIDs: Set<String> = Set(
        AppDefaults.standard.stringArray(forKey: AppState.disabledFranchisesKey) ?? []
    )
    /// Ids the one-time former-defaults freeze (`migrateFranchiseDefaultsIfNeeded`) wrote into `enabledFranchiseIDs`,
    /// not the viewer. They keep a found franchise on, but never switch on a short stock classic: only the viewer's
    /// own switch does (2026-12-09). A viewer's choice for an id drops it from here. Synced with the switches
    /// (`PreferenceSync.franchiseFreezeOnKey`), so a second Apple TV reads the freeze's ons the same way.
    var franchiseFreezeOnIDs: Set<String> = AppState.underUnitTests ? [] : Set(
        AppDefaults.standard.stringArray(forKey: AppState.franchiseFreezeOnKey) ?? []
    )
    /// Franchise pool key -> its static channel number (`FranchiseNumbering`), synced like the switches.
    /// Unit tests start every AppState with no remembered numbers, so one test's map never numbers another's pool.
    var franchiseNumberMap: [String: Int] = AppState.underUnitTests ? [:] : FranchiseNumbering.decode(
        AppDefaults.standard.stringArray(forKey: PreferenceSync.franchiseNumbersKey) ?? []
    )
    nonisolated static let underUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    /// An install from before 1.0.36 that has not frozen its franchise numbers yet. Until the first build that
    /// knows its franchises freezes them, every franchise keeps the old gate (3+ films), so the 12 hour rule never
    /// takes away a channel the viewer already has. Cleared by `materializeDynamicChannels`.
    var franchiseNumbersAwaitFreeze: Bool = !AppState.underUnitTests
        && AppDefaults.standard.object(forKey: PreferenceSync.franchiseNumbersKey) == nil
        && AppDefaults.standard.object(forKey: PreferenceSync.enabledBundlesKey) != nil
    /// True once `foundFranchises` holds a real answer (a builder pass or a restored snapshot), so the freeze above
    /// never happens on a lineup that has not found its franchises yet.
    var foundFranchisesResolved = false
    /// `EnrichmentService.franchiseRowCount` when `foundFranchises` was last built (nil: unknown, a snapshot from
    /// before 1.0.36). Saved with the snapshot; a restore whose enrichment holds more rebuilds the franchises.
    var foundFranchisesEnrichmentRows: Int?
    /// Enabled items per category that did not get a channel because the category's
    /// display range was full (see `DynamicChannelBlock.displayNumberEnd`). Zero normally.
    var dynamicChannelsOverCap: [DynamicChannelBlock: Int] = [:]
    /// Runtime channel ids of the found franchises currently materialised. They ride on
    /// the FRANCHISES bundle switch rather than a bundle of their own.
    var foundFranchiseChannelIDs: [Int] = []

    // MARK: - Display settings

    /// The SYNC WITH MY OTHER APPLE TVS switch. Per-TV, off by default, never synced.
    /// Mirrors `preferenceSync.isEnabled`; the set in `init` matches it, so the guard
    /// keeps a redundant write from re-running the turn-on merge.
    var iCloudSyncEnabled: Bool = false {
        didSet {
            guard iCloudSyncEnabled != preferenceSync.isEnabled else { return }
            preferenceSync.setEnabled(iCloudSyncEnabled)
            Analytics.track(.settingChanged(key: "icloud_sync", value: iCloudSyncEnabled ? "true" : "false"))
        }
    }

    var retroMode: Bool = AppDefaults.standard.object(forKey: "nostalgex_retro_mode") as? Bool ?? true {
        didSet {
            AppDefaults.standard.set(retroMode, forKey: "nostalgex_retro_mode")
            preferenceSync.record(PreferenceSync.retroModeKey, value: retroMode)
            if oldValue != retroMode {
                Analytics.track(.settingChanged(key: "retro_mode", value: retroMode ? "true" : "false"))
            }
        }
    }

    /// GUIDE TEXT SIZE. Synced through iCloud like RETRO MODE: both are how the guide
    /// looks, not anything about this TV's servers.
    var guideTextSize: GuideTextSize = GuideTextSize(
        stored: AppDefaults.standard.string(forKey: GuideTextSize.storageKey)
    ) {
        didSet {
            AppDefaults.standard.set(guideTextSize.rawValue, forKey: GuideTextSize.storageKey)
            preferenceSync.record(PreferenceSync.guideTextSizeKey, value: guideTextSize.rawValue)
            if oldValue != guideTextSize {
                Analytics.track(.settingChanged(key: "guide_text_size", value: guideTextSize.rawValue))
            }
        }
    }

    /// EPISODE ORDER (I-103), in CHANNELS & BUNDLES. A change packs today again under the new order (the order is in
    /// the day's fingerprint); the programme playing now carries on to its end.
    var episodeOrder: EpisodeOrder = EpisodeOrder.current {
        didSet {
            guard oldValue != episodeOrder else { return }
            EpisodeOrder.current = episodeOrder
            Analytics.track(.settingChanged(key: "episode_order", value: episodeOrder.rawValue))
            DailyManifestScheduler.invalidateMemo()
            // The guide reads its rows from the scheduler; reassigning the lineup makes it read them again.
            let lineup = channels
            channels = lineup
        }
    }

    /// Watershed: an opt-in broadcast-realism setting, off by default because it changes
    /// what airs when, that should be a deliberate choice, not a surprise after an
    /// update. While on, 18/R-rated content on every channel waits for 9 PM the way VHS
    /// VAULT's own permanent hold already does; see `Channel.filteredPool`. Per-TV, like
    /// `iCloudSyncEnabled` itself: not synced through iCloud, so turning it on or off is
    /// never silently inherited from another Apple TV.
    var watershedEnabled: Bool = AppDefaults.standard.object(forKey: Channel.watershedDefaultsKey) as? Bool ?? false {
        didSet {
            AppDefaults.standard.set(watershedEnabled, forKey: Channel.watershedDefaultsKey)
            if oldValue != watershedEnabled {
                Analytics.track(.settingChanged(key: "watershed", value: watershedEnabled ? "true" : "false"))
            }
        }
    }

    static let syncPlexActivityDefaultsKey = PlaybackReportingPreferences.legacyKey
    static let showNowPlayingDefaultsKey = PlaybackReportingPreferences.nowPlayingKey
    static let markWatchedDefaultsKey = PlaybackReportingPreferences.markWatchedKey
    let playbackReportingScope = PlaybackReportingControlScope(showNowPlaying: false, markWatched: false)
    private var applyingPlaybackReportingPair = false

    /// Both choices default off. An explicit old Report Playback choice migrates
    /// to both; either new choice, including false, wins over the old value.
    var showNowPlaying: Bool = PlaybackReportingPreferences.loadAndMigrate(from: AppDefaults.standard).showNowPlaying {
        didSet {
            AppDefaults.standard.set(showNowPlaying, forKey: Self.showNowPlayingDefaultsKey)
            preferenceSync.record(PreferenceSync.nowPlayingKey, value: showNowPlaying)
            if oldValue != showNowPlaying {
                Analytics.track(.settingChanged(key: "show_now_playing", value: showNowPlaying ? "true" : "false"))
            }
            playbackReportingChoiceChanged()
        }
    }
    var markWatched: Bool = PlaybackReportingPreferences.loadAndMigrate(from: AppDefaults.standard).markWatched {
        didSet {
            AppDefaults.standard.set(markWatched, forKey: Self.markWatchedDefaultsKey)
            preferenceSync.record(PreferenceSync.markWatchedKey, value: markWatched)
            if oldValue != markWatched {
                Analytics.track(.settingChanged(key: "mark_watched", value: markWatched ? "true" : "false"))
            }
            playbackReportingChoiceChanged()
        }
    }

    /// Compatibility for debug callers and older clients. New UI never couples the
    /// choices. The conservative legacy projection is ON only when both are ON.
    var syncPlexActivity: Bool {
        get { showNowPlaying && markWatched }
        set { setPlaybackReporting(showNowPlaying: newValue, markWatched: newValue) }
    }
    static func resolveSyncPlexActivity(stored: Any?) -> Bool { (stored as? Bool) ?? false }

    func setPlaybackReporting(showNowPlaying: Bool, markWatched: Bool) {
        applyingPlaybackReportingPair = true
        self.showNowPlaying = showNowPlaying
        self.markWatched = markWatched
        applyingPlaybackReportingPair = false
        playbackReportingChoiceChanged()
    }

    private func playbackReportingChoiceChanged() {
        guard !applyingPlaybackReportingPair else { return }
        // Publish the complete pair even when only one row changed. A migrated
        // true choice may not have reached iCloud under its new key yet.
        AppDefaults.standard.set(showNowPlaying, forKey: Self.showNowPlayingDefaultsKey)
        AppDefaults.standard.set(markWatched, forKey: Self.markWatchedDefaultsKey)
        preferenceSync.record(PreferenceSync.nowPlayingKey, value: showNowPlaying)
        preferenceSync.record(PreferenceSync.markWatchedKey, value: markWatched)
        let legacy = showNowPlaying && markWatched
        AppDefaults.standard.set(legacy, forKey: Self.syncPlexActivityDefaultsKey)
        preferenceSync.record(PreferenceSync.reportPlaybackKey, value: legacy)
        playbackReportingScope.update(showNowPlaying: !isDemoMode && showNowPlaying,
                                      markWatched: !isDemoMode && markWatched)
        playbackTracker?.updateReporting(showNowPlaying: !isDemoMode && showNowPlaying,
                                         markWatched: !isDemoMode && markWatched)
    }

    /// Global subtitle language (`__system__` = follow Apple TV language).
    var preferredSubtitleLanguageCode: String = AppState.loadPreferredSubtitleLanguageInitial() {
        didSet {
            AppDefaults.standard.set(preferredSubtitleLanguageCode, forKey: Self.subtitleLanguageDefaultsKey)
            preferenceSync.record(PreferenceSync.subtitleLanguageKey, value: preferredSubtitleLanguageCode)
            applySubtitleSelection()
            if oldValue != preferredSubtitleLanguageCode {
                Analytics.track(.settingChanged(key: "subtitle_language", value: preferredSubtitleLanguageCode))
            }
        }
    }

    /// When true, legible tracks are selected only while `isFullScreen` is true.
    var subtitlesInFullscreenEnabled: Bool =
        AppDefaults.standard.object(forKey: "nostalgex_subtitles_fullscreen") as? Bool ?? false {
        didSet { AppDefaults.standard.set(subtitlesInFullscreenEnabled, forKey: "nostalgex_subtitles_fullscreen")
            preferenceSync.record(PreferenceSync.subtitlesFullscreenKey, value: subtitlesInFullscreenEnabled)
            applySubtitleSelection()
            if oldValue != subtitlesInFullscreenEnabled {
                Analytics.track(.settingChanged(key: "subtitles_fullscreen", value: subtitlesInFullscreenEnabled ? "true" : "false"))
            }
        }
    }

    /// Auto-enable fullscreen subtitles when no audio track matches the preferred audio
    /// language (foreign-audio fallback). Bypasses `subtitlesInFullscreenEnabled` only;
    /// the fullscreen gate still applies.
    var autoSubtitlesForForeignAudioEnabled: Bool =
        AppDefaults.standard.object(forKey: "nostalgex_auto_subs_foreign_audio") as? Bool ?? true {
        didSet { AppDefaults.standard.set(autoSubtitlesForForeignAudioEnabled, forKey: "nostalgex_auto_subs_foreign_audio")
            preferenceSync.record(PreferenceSync.autoSubsForeignAudioKey, value: autoSubtitlesForForeignAudioEnabled)
            applySubtitleSelection()
            if oldValue != autoSubtitlesForForeignAudioEnabled {
                Analytics.track(.settingChanged(key: "auto_subtitles_foreign_audio", value: autoSubtitlesForForeignAudioEnabled ? "true" : "false"))
            }
        }
    }

    private static let subtitleLanguageDefaultsKey = SubtitleSelectionLogic.subtitleLanguageDefaultsKey

    private static func loadPreferredSubtitleLanguageInitial() -> String {
        if let s = AppDefaults.standard.string(forKey: subtitleLanguageDefaultsKey), !s.isEmpty {
            return s
        }
        return "__system__"
    }

    /// Global audio language (`__system__` = follow Apple TV language).
    var preferredAudioLanguageCode: String = AppState.loadPreferredAudioLanguageInitial() {
        didSet {
            AppDefaults.standard.set(preferredAudioLanguageCode, forKey: Self.audioLanguageDefaultsKey)
            preferenceSync.record(PreferenceSync.audioLanguageKey, value: preferredAudioLanguageCode)
            applyAudioTrackSelection()
            if oldValue != preferredAudioLanguageCode {
                Analytics.track(.settingChanged(key: "audio_language", value: preferredAudioLanguageCode))
            }
        }
    }

    private static let audioLanguageDefaultsKey = SubtitleSelectionLogic.audioLanguageDefaultsKey

    private static func loadPreferredAudioLanguageInitial() -> String {
        if let s = AppDefaults.standard.string(forKey: audioLanguageDefaultsKey), !s.isEmpty {
            return s
        }
        return "__system__"
    }

    // MARK: - In-player audio track selection (per-item, ephemeral)

    /// Audio tracks exposed by the current player item, published when the `.audible`
    /// group loads. Drives the Now Playing panel's audio list. Empty when the item has
    /// no audible group or a single track.
    var audioTracks: [AudioTrackDescriptor] = []

    /// Index of the currently selected audio option (into `audibleGroup.options`).
    var selectedAudioTrackID: Int? = nil

    /// True when the current item exposes at least one real (non-forced) subtitle track.
    /// Drives whether the panel's CC toggle is enabled.
    var hasSubtitleTracks: Bool = false

    /// The live `.audible` group + the exact item it was loaded from. Held so an in-player
    /// selection can validate item identity before mutating (a channel change invalidates it).
    @ObservationIgnored var audibleGroup: AVMediaSelectionGroup?
    @ObservationIgnored weak var audibleGroupItem: AVPlayerItem?

    /// Per-item audio track override triggered from the Now Playing panel. Does NOT touch
    /// `preferredAudioLanguageCode`, so the next program reverts to the global preference.
    func selectAudioTrack(id: Int) {
        guard let group = audibleGroup,
              let item = audibleGroupItem,
              player?.currentItem === item,
              group.options.indices.contains(id) else { return }
        item.select(group.options[id], in: group)
        selectedAudioTrackID = id
    }

    // MARK: - Playback state

    // Moved here from the channel-control section during the AppState split:
    // @Observable requires stored properties to live in the main class body.
    var seekOffset: Int = 0
    /// The clock tuning and advancing read the schedule at. Always `Date()` in the app;
    /// tests move it to walk a channel across a programme boundary without waiting.
    @ObservationIgnored var scheduleClock: () -> Date = { Date() }
    /// Demo mode only: when the block the demo clip is standing in for ends. See
    /// `demoScheduleTick()`.
    @ObservationIgnored var demoBlockEnd: Date?
    /// Offset the server was asked to start an HLS transcode at (0 = none). See hlsBaseOffset.
    var hlsRequestedOffset: Int = 0
    /// Added to the player's clock for every position report. An HLS transcode started at an
    /// offset may count from zero, in which case the true position is clock + offset.
    var hlsBaseOffset: Double = 0
    /// Attached to the current AVPlayerItem so "is video actually decoding" can be asked
    /// directly: a declared presentation size is not the same as a delivered frame.
    var videoFrameProbe: AVPlayerItemVideoOutput?
    var currentChannel: Channel? = nil
    var currentItem: PlexMediaItem? = nil {
        didSet {
            if currentItem == nil { playbackInformation = nil }
            if currentItem?.ratingKey != oldValue?.ratingKey { refreshNowPlayingInfo() }
        }
    }
    var currentPartIndex: Int = 0
    var currentPartBaseSeconds: Double = 0

    // MARK: - Rating nudge (see AppState+RatingNudge.swift)

    /// Drives the banner at the bottom of the guide.
    var isRatingNudgeVisible: Bool = false
    /// Bumped to ask the guide to put focus back on the live channel row, the same
    /// anchor it uses on return from fullscreen. Used when the rating banner closes.
    var guideLiveRowFocusRequest: Int = 0
    @ObservationIgnored let ratingNudgeStore = RatingNudgeStore()
    /// The viewer has pressed RATE at some point (banner or Settings). Drives the
    /// Settings tile's thank-you line; persisted in `RatingNudgeStore`.
    var hasTappedRate: Bool = AppDefaults.standard.bool(forKey: RatingNudgeStore.ratedKey)
    /// Built when AppState is, which is before RootView's launch analytics writes its
    /// own marker, so the first-launch read is honest.
    @ObservationIgnored var ratingNudgeLaunch = RatingNudgePolicy.Launch(
        appVersion: RatingNudgeStore.currentAppVersion,
        isFirstLaunch: RatingNudgeStore().consumeFirstLaunch(),
        forced: ProcessInfo.processInfo.arguments.contains(RatingNudgePolicy.forceLaunchArgument)
    )
    @ObservationIgnored var ratingNudgeDismissTask: Task<Void, Never>?
    var isFullScreen: Bool = false {
        didSet {
            if oldValue != isFullScreen {
                applySubtitleSelection()
            }
            // Never over fullscreen playback.
            if isFullScreen, isRatingNudgeVisible { dismissRatingNudge() }
        }
    }

    /// Delivery mode for the current playback session. Set on `readyToPlay` inside
    /// `loadCurrentItem`, cleared when the session ends. Rides on `playback.stopped`
    /// so watch time can be split by direct play vs transcode.
    var currentPlaybackDelivery: AnalyticsPlaybackDelivery? = nil

    /// Sanitized, attempt-owned data for the in-player information screen.
    var playbackInformation: PlaybackInformation?

    /// Guard so `playback.ready` fires once per session even though the ready path is
    /// entered again on transcode fallback / retry. Reset in `loadCurrentItem`.
    var playbackReadyReported: Bool = false
    var player: AVPlayer?

    /// Mirrors `player.timeControlStatus == .playing`, kept in sync by KVO in
    /// `installFreshPlayer` (see AppState+Playback.swift). `timeControlStatus` lives on the
    /// plain AVPlayer, not on an `@Observable` property, so SwiftUI has no reliable reason
    /// to re-render when it changes on its own. A view that read the AVPlayer live (as
    /// PlayerView used to) could show a stall-triggered overlay and then never get another
    /// render to clear it once the stall cleared. This property gives SwiftUI something it
    /// actually observes.
    var isVideoPlaying: Bool = false

    var playbackState: PlaybackState = .idle {
        didSet { if playbackState != oldValue { refreshNowPlayingInfo() } }
    }

    /// The URL the player was last given. Kept so that when a stream fails, the app can ask
    /// the server directly what it says about that exact URL. AVFoundation does not report
    /// the HTTP status of a failed HLS request on tvOS, and "your server answered 500" is
    /// the single most useful thing the failure card can say. See `StreamFailureProbe`.
    var lastStreamURL: URL?

    // Moved here from the shared-playback section during the AppState split:
    // @Observable requires stored properties to live in the main class body.
    /// The active server-side transcode (if any) so we can stop it on a channel change.
    /// `playSessionId` is Jellyfin's session token (nil for Plex, which is keyed off the
    /// stable client id). Set only when a transcode item loads; cleared by the stop helper.
    var compatibilityRetryInFlight = false
    var playbackRequiresOriginalVideo = false
    var activeTranscode: (serverID: String?, playSessionId: String?)?

    // MARK: - Sleep timer

    /// When the armed sleep timer will fire. `nil` = off. Source of truth for the
    /// countdown display; survives channel changes (never cleared by `selectChannel`).
    var sleepTimerEndDate: Date? = nil

    /// Duration the running timer was armed for, in minutes. `nil` = off.
    ///
    /// Stored alongside the end date so the panel can mark the exact row the user chose.
    /// Inferring it from the time remaining only worked for the first minute after arming,
    /// after which no row matched and the countdown disappeared from the panel entirely.
    var sleepTimerMinutes: Int? = nil

    /// Drives the "Still watching?" grace overlay shown when the timer reaches zero.
    var sleepGracePromptActive: Bool = false

    @ObservationIgnored var sleepTimer: Timer?
    @ObservationIgnored var sleepGraceTimer: Timer?

    var cancellables = Set<AnyCancellable>()
    /// Lifetime observers (background/foreground) — never cleared by loadCurrentItem.
    private var _lifetimeObservers = Set<AnyCancellable>()
    var loadGeneration: Int = 0
    /// A channel can replace its player without changing loadGeneration (retry/fallback).
    /// Every asynchronous completion also belongs to this individual playback attempt.
    @ObservationIgnored var playbackAttemptGeneration = 0
    @ObservationIgnored var playbackRecoveryInFlight = false
    @ObservationIgnored var playbackResolutionTask: Task<Void, Never>?
    @ObservationIgnored var playbackWatchdogTask: Task<Void, Never>?
    @ObservationIgnored var playbackSkipTask: Task<Void, Never>?
    /// Programmes on the current channel that failed in a row. Counted in
    /// `recordFailedItem`, reset by `selectChannel` and by a confirmed picture.
    @ObservationIgnored var channelFailureRun = ChannelFailureRun()
    /// How long a failure card stays up before the next programme. Tests shorten it.
    @ObservationIgnored var errorCardSeconds: Double = 5
    var playbackTracker: PlaybackTracker?
    var dailyRefreshTask: Task<Void, Never>?
    /// Unix seconds when the library was last loaded. Drives 24h rolling cache
    /// validity for both the on-disk snapshot and the background daily refresh.
    /// Mirrored to UserDefaults via `lastLoadKey` so even if the snapshot JSON
    /// fails to decode on relaunch we still know we loaded recently.
    var lastLoadAtUnix: Int = 0 {
        didSet {
            if lastLoadAtUnix > 0 {
                AppDefaults.standard.set(lastLoadAtUnix, forKey: Self.lastLoadKey)
            }
        }
    }
    static let lastLoadKey = "nostalgex_last_load_at_unix"

    /// True when a full library load finished within the last 24 hours, based on
    /// the UserDefaults-backed timestamp. Used at launch to suppress the heavy
    /// step-rail loader when we know we loaded today, even if the snapshot file
    /// itself is missing or fails to decode.
    var hasRecentSuccessfulLoad: Bool {
        let saved = AppDefaults.standard.integer(forKey: Self.lastLoadKey)
        guard saved > 0 else { return false }
        let now = Int(Date().timeIntervalSince1970)
        return now - saved < 86400
    }

    var scheduleCredentialFingerprint: String {
        LibrarySnapshotStore.fingerprint(identity: snapshotIdentitySeed)
    }

    /// Which sign-in the library in memory belongs to. Bumped whenever the server set
    /// changes (Disconnect, a new sign-in, a server toggled in Settings). A library load
    /// records the value when it starts and refuses to commit anything if it has moved.
    ///
    /// This is the backend-switch bug: a stale Plex snapshot at launch starts a background
    /// rescan of the whole Plex library, which takes minutes. If the user disconnects and
    /// connects Emby while it runs, the Plex scan finishes later and writes Plex items into
    /// the Emby session, rebuilds every channel from them, and saves them to the snapshot
    /// under the Emby identity. From then on every tune sends a Plex rating key to Emby,
    /// which answers 500, and the guide loops over unplayable titles until a reinstall.
    var librarySessionGeneration: Int = 0

    func invalidateInFlightLibraryLoads() {
        librarySessionGeneration += 1
        // A scan's own tasks read this (`ScanSession`): the second pass over failed shows stops at once.
        scanSessionFlag.end()
        scanSessionFlag = ScanSessionFlag()
    }

    /// Ended with the sign-in it was made for (`invalidateInFlightLibraryLoads`).
    @ObservationIgnored var scanSessionFlag = ScanSessionFlag()

    /// Whether an item can be served by the servers that are signed in now. Items with no
    /// server id (demo mode, App Review repro, snapshots written before ids were stamped)
    /// are accepted: they can only have come from the single connected server. So is
    /// everything while the server list is empty (a Plex install whose saved list is being
    /// rediscovered from plex.tv): with nothing to compare against there is no verdict.
    func itemBelongsToConnectedServers(_ item: PlexMediaItem) -> Bool {
        guard let id = item.serverID, !id.isEmpty else { return true }
        if selectedServers.isEmpty { return true }
        if selectedServers.contains(where: { $0.machineIdentifier == id }) { return true }
        // A pre-multi-server install stamped items with the server URL rather than its
        // machine identifier (see dedupingServers). Same host and port is the same server.
        guard id.lowercased().hasPrefix("http") else { return false }
        let host = Self.serverHostKey(id)
        return selectedServers.contains { Self.serverHostKey($0.baseURL) == host }
    }

    /// `host:port` of a server URL, the key dedupingServers / dedupingItems compare on.
    static func serverHostKey(_ url: String) -> String {
        guard let u = URL(string: url), let h = u.host?.lowercased() else { return url.lowercased() }
        return "\(h):\(u.port ?? 32400)"
    }

    /// What the snapshot and schedules are keyed on. Plex: the server set (accounts are
    /// separated by Disconnect clearing the snapshot). Jellyfin/Emby: server plus user id,
    /// since those tokens are per-user and the user id is stable across sign-ins.
    var snapshotIdentitySeed: String {
        switch backendKind {
        case .plex: return "plex|\(snapshotServerSeed)"
        default: return "\(backendKind.rawValue)|\(serverURL)|\(jellyfinUserId)"
        }
    }

    var libraryLastUpdatedText: String {
        guard lastLoadAtUnix > 0 else { return "Never" }
        let date = Date(timeIntervalSince1970: Double(lastLoadAtUnix))
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - API convenience

    /// Backend for the primary (first selected) server. Used by single-server paths
    /// (connection test, collection scan) and as the routing fallback.
    var api: any MediaBackend { apiForServer(selectedServers.first) }

    /// Backend for a specific server id (an item's `serverID`). Falls back to the primary
    /// server when the id is nil/unknown — covers legacy single-server snapshots.
    func api(for serverID: String?) -> any MediaBackend {
        if let id = serverID, let server = selectedServers.first(where: { $0.machineIdentifier == id }) {
            return apiForServer(server)
        }
        return api
    }

    /// Test seam. When set, every backend lookup goes through here instead of building a
    /// real Plex / Jellyfin / Emby service, so a library load can be driven end to end
    /// against canned items and no network. Nil in the app.
    @ObservationIgnored var backendOverride: ((ServerRef?) -> any MediaBackend)? = nil

    /// Constructs the right backend for a server. Backends are lightweight value types
    /// (a few stored strings + a shared URLSession), so we build them on demand rather
    /// than caching — avoids stale-token bugs across re-auth.
    func apiForServer(_ server: ServerRef?) -> any MediaBackend {
        if let backendOverride { return backendOverride(server) }
        switch backendKind {
        case .plex:
            // Demo / App Review repro: no structured server, use raw serverURL+token.
            guard let server else {
                return PlexAPIService(serverURL: serverURL, token: token, serverID: "")
            }
            // Shared servers need their own access token; owned servers fall back to account token.
            let serverToken = server.token ?? token
            return PlexAPIService(serverURL: server.baseURL, token: serverToken, serverID: server.machineIdentifier)
        case .jellyfin:
            // Jellyfin is single-server: one URL + access token + user id.
            return JellyfinAPIService(
                serverURL: server?.baseURL ?? serverURL,
                accessToken: server?.token ?? token,
                userId: server?.userId ?? jellyfinUserId,
                serverID: server?.machineIdentifier ?? "",
                includedHiddenSectionKeys: includedHiddenSectionKeys(forServerID: server?.machineIdentifier ?? ""),
                hiddenSectionsOnByDefault: hiddenSectionsOnByDefault
            )
        case .emby:
            // Emby is single-server: same credential shape as Jellyfin.
            return EmbyAPIService(
                serverURL: server?.baseURL ?? serverURL,
                accessToken: server?.token ?? token,
                userId: server?.userId ?? jellyfinUserId,
                serverID: server?.machineIdentifier ?? ""
            )
        }
    }

    /// Seed for the library snapshot fingerprint. Built from the sorted set of selected
    /// server ids so changing which servers are included invalidates the cached library.
    var snapshotServerSeed: String {
        selectedServers.isEmpty ? serverURL
            : selectedServers.map(\.machineIdentifier).sorted().joined(separator: ",")
    }
}
