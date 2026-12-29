import XCTest
@testable import Nostalgex

/// Launch speed-ups (2026-12-13): the first channel's day packed off the main actor, the stale-library refresh started
/// only once the guide has landed and the first channel plays, and pool fingerprints remembered between guide builds.
@MainActor
final class LaunchSpeedTests: XCTestCase {

    private var state: AppState!

    override func setUp() async throws {
        try await super.setUp()
        state = AppState()
        DailyManifestStore.FingerprintMemo.shared.removeAll()
    }

    override func tearDown() async throws {
        DailyManifestScheduler.testHookBeforePackLock = nil
        if let state {
            state.playbackResolutionTask?.cancel()
            state.playbackWatchdogTask?.cancel()
            state.playbackSkipTask?.cancel()
            state.cancellables.removeAll()
            state.loadGeneration += 1
            DailyManifestStore.clearAll(credentialFingerprint: state.scheduleCredentialFingerprint)
            DailyManifestScheduler.invalidateMemo()
        }
        state = nil
        EpisodeOrder.current = .classicReruns
        DailyManifestStore.FingerprintMemo.shared.removeAll()
        try await super.tearDown()
    }

    // MARK: - The first channel's day, off the main actor

    private final class ThreadLog: @unchecked Sendable {
        private let lock = NSLock()
        private var onMain: [Bool] = []
        func note() { lock.lock(); onMain.append(Thread.isMainThread); lock.unlock() }
        var all: [Bool] { lock.lock(); defer { lock.unlock() }; return onMain }
    }

    func testTheFirstChannelsDayIsPackedOffTheMainActor() async {
        state.enterDemoMode()
        XCTAssertFalse(state.channels.isEmpty, "setup: the demo lineup is in")
        // As a restore leaves it: the lineup in, nothing tuned, no day stored yet (the first launch of a day).
        state.currentChannel = nil
        DailyManifestStore.clearAll(credentialFingerprint: state.scheduleCredentialFingerprint)
        DailyManifestScheduler.invalidateMemo()
        let expected = state.channelToOpenFirst
        let log = ThreadLog()
        DailyManifestScheduler.testHookBeforePackLock = { log.note() }

        await state.openFirstChannelOffMain()

        XCTAssertEqual(state.currentChannel?.id, expected?.id, "the channel the launch opens on is tuned")
        XCTAssertFalse(log.all.isEmpty, "setup: a day was packed")
        XCTAssertFalse(log.all.contains(true), "no day is packed on the main actor")
        XCTAssertNotNil(state.currentItem, "the packed day gave the channel a programme on now")
    }

    // Bugbot on PR #372: a rebuild to the saved bundles put new pools under the same channel ids while the first
    // channel's day was packed, and the launch still tuned the schedule built from the old pool.
    func testAPoolChangedWhileTheFirstDayIsPackedIsNotTunedFromTheOldPool() async {
        state.enterDemoMode()
        state.currentChannel = nil
        DailyManifestStore.clearAll(credentialFingerprint: state.scheduleCredentialFingerprint)
        DailyManifestScheduler.invalidateMemo()
        let target = try? XCTUnwrap(state.channelToOpenFirst)
        let only = item("first-channel-only-item", minutes: 95)
        var changed = false
        state.openFirstChannelBuildHook = { [weak state] in
            guard let state, !changed, let i = state.channels.firstIndex(where: { $0.id == target?.id }) else { return }
            changed = true
            state.channels[i].itemPool = [only]
        }

        await state.openFirstChannelOffMain()

        XCTAssertTrue(changed, "setup: the pool changed while the day was packed")
        XCTAssertEqual(state.currentChannel?.id, target?.id)
        XCTAssertEqual(state.currentItem?.id, "first-channel-only-item", "tuned from the pool now in")
        state.openFirstChannelBuildHook = nil
    }

    func testAChannelAlreadyOnIsLeftAlone() async {
        state.enterDemoMode()
        let on = try? XCTUnwrap(state.channels.last { !$0.isWeather })
        state.selectChannel(on!)
        await state.openFirstChannelOffMain()
        XCTAssertEqual(state.currentChannel?.id, on?.id)
    }

    // MARK: - The refresh waits for the guide

    func testTheRefreshWaitsUntilTheFirstChannelHasPlayedAWhile() {
        XCTAssertFalse(LaunchRefreshDeferral.isSettled(waited: 0, playingSince: nil, afterPlaying: 2, cap: 15))
        XCTAssertFalse(LaunchRefreshDeferral.isSettled(waited: 6, playingSince: nil, afterPlaying: 2, cap: 15),
                       "nothing playing yet: wait")
        XCTAssertFalse(LaunchRefreshDeferral.isSettled(waited: 4.5, playingSince: 3, afterPlaying: 2, cap: 15),
                       "playing for 1.5 s: not yet")
        XCTAssertTrue(LaunchRefreshDeferral.isSettled(waited: 5, playingSince: 3, afterPlaying: 2, cap: 15))
    }

    func testAChannelThatNeverStartsHoldsTheRefreshOnlyUntilTheCap() {
        XCTAssertFalse(LaunchRefreshDeferral.isSettled(waited: 14.9, playingSince: nil, afterPlaying: 2, cap: 15))
        XCTAssertTrue(LaunchRefreshDeferral.isSettled(waited: 15, playingSince: nil, afterPlaying: 2, cap: 15))
    }

    func testAWaitThatEndsSignedOutRefreshesNothing() async {
        state.isLibraryStale = true
        XCTAssertFalse(state.hasCredentials, "setup: signed out")
        // Nothing playing, so only the cap ends the wait; refreshing with no sign-in would start a load.
        await state.refreshLibraryOnceSettled(cap: 0.05, poll: .milliseconds(10))
        XCTAssertFalse(state.isLoading)
        XCTAssertTrue(state.isLibraryStale, "no refresh ran")
    }

    // Bugbot on PR #372: a sign-out and sign-in while the refresh waited started a background reload for the new
    // session, which could overlap that session's own launch load.
    func testASessionChangeWhileTheRefreshWaitsCancelsIt() async {
        state.enterDemoMode()
        XCTAssertTrue(state.hasCredentials, "setup: signed in (demo)")
        state.isLibraryStale = true
        let checkedBefore = state.lastLibraryCheckAtUnix
        let waiting = Task { await state.refreshLibraryOnceSettled(cap: 0.3, poll: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
        state.invalidateInFlightLibraryLoads()   // what a sign-out or a server switch does
        await waiting.value
        XCTAssertEqual(state.lastLibraryCheckAtUnix, checkedBefore, "no refresh ran for the session it was not started in")
    }

    // MARK: - Pool fingerprints remembered

    private func item(_ id: String, minutes: Int = 22, exact: Double? = nil) -> PlexMediaItem {
        PlexMediaItem(
            id: id, title: id, artist: nil, episodeTitle: nil, seTag: nil, summary: "",
            year: 1990, originallyAvailableAt: nil, contentRating: nil, duration: minutes,
            ratingKey: id, partKey: nil, container: "mp4", videoCodec: nil, audioCodec: nil,
            videoProfile: nil, bitrate: nil, genres: [], rating: 0, userRating: 0,
            type: .movie, thumb: nil, art: nil, viewCount: 0,
            addedAt: 0, studio: nil, tmdbID: nil, imdbID: nil, librarySource: .movie, exactDurationSeconds: exact)
    }

    private var pool: [PlexMediaItem] { ["a", "b", "c", "d"].map { item($0) } }

    func testARememberedFingerprintIsTheSameAsOneWorkedOut() {
        let first = DailyManifestStore.poolFingerprint(items: pool)
        let second = DailyManifestStore.poolFingerprint(items: pool)
        XCTAssertEqual(first, DailyManifestStore.uncachedPoolFingerprint(items: pool))
        XCTAssertEqual(second, first)
        XCTAssertEqual(DailyManifestStore.FingerprintMemo.shared.hitCount, 1, "the second ask is answered from memory")
    }

    func testAChangedPoolIsWorkedOutAgain() {
        let before = DailyManifestStore.poolFingerprint(items: pool)

        var longer = pool
        longer[1] = item("b", minutes: 22, exact: 1_340)   // a runtime arrives for one item
        XCTAssertNotEqual(DailyManifestStore.poolFingerprint(items: longer), before)
        XCTAssertEqual(DailyManifestStore.poolFingerprint(items: longer), DailyManifestStore.uncachedPoolFingerprint(items: longer))

        let added = pool + [item("e")]
        XCTAssertEqual(DailyManifestStore.poolFingerprint(items: added), DailyManifestStore.uncachedPoolFingerprint(items: added))
        XCTAssertNotEqual(DailyManifestStore.poolFingerprint(items: added), before)

        let dropped = Array(pool.dropLast())
        XCTAssertEqual(DailyManifestStore.poolFingerprint(items: dropped), DailyManifestStore.uncachedPoolFingerprint(items: dropped))
        XCTAssertNotEqual(DailyManifestStore.poolFingerprint(items: dropped), before)
    }

    func testTheSamePoolInAnotherOrderKeepsItsFingerprint() {
        let before = DailyManifestStore.poolFingerprint(items: pool)
        XCTAssertEqual(DailyManifestStore.poolFingerprint(items: pool.reversed()), before)
    }

    func testAnotherEpisodeOrderIsWorkedOutAgain() {
        let classic = DailyManifestStore.poolFingerprint(items: pool)
        EpisodeOrder.current = .shuffle
        let shuffle = DailyManifestStore.poolFingerprint(items: pool)
        XCTAssertNotEqual(shuffle, classic)
        XCTAssertEqual(shuffle, DailyManifestStore.uncachedPoolFingerprint(items: pool))
        EpisodeOrder.current = .classicReruns
        XCTAssertEqual(DailyManifestStore.poolFingerprint(items: pool), classic)
    }
}
