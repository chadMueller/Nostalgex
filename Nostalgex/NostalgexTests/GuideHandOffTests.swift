import XCTest
@testable import Nostalgex

/// The guide came up with its rows and no programmes: a launch handed over to TunerView as soon as the channels were
/// in, and TunerView then built every schedule in the background, filling the rows when that landed. About 0.1 s on
/// the simulator; about 8 s on an Apple TV HD with a background refresh running (captured 2026-12-12). A first load now
/// builds the grid before the hand-off, and the root view keeps the loading screen up until it has.
@MainActor
final class GuideHandOffTests: XCTestCase {

    private var state: AppState!

    override func setUp() async throws {
        try await super.setUp()
        state = AppState()
    }

    override func tearDown() async throws {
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
        try await super.tearDown()
    }

    func testAFirstLoadHandsOverOnlyOnceTheGuideHasItsProgrammes() async {
        state.firstLoadHolds += 1
        state.enterDemoMode()
        XCTAssertFalse(state.channels.isEmpty, "setup: the demo lineup is in")
        XCTAssertTrue(state.isPreparingFirstGuide, "channels in, no grid yet: the loading screen stays, not empty rows")

        await state.prepareGuideForHandOff()

        XCTAssertFalse(state.isPreparingFirstGuide)
        let prepared = try? XCTUnwrap(state.preparedGuide)
        let filled = state.channels.filter { prepared?.schedules[$0.id]?.nowPlaying != nil }
        XCTAssertEqual(filled.count, state.channels.count, "every row has a programme on now at the hand-off")
        state.firstLoadHolds -= 1
    }

    func testTheNextFirstLoadDoesNotReuseAGridFromBefore() async {
        state.firstLoadHolds += 1
        state.enterDemoMode()
        await state.prepareGuideForHandOff()
        state.firstLoadHolds -= 1
        XCTAssertNotNil(state.preparedGuide)

        state.firstLoadHolds += 1
        XCTAssertNil(state.preparedGuide, "a new first load waits for its own grid")
        XCTAssertTrue(state.isPreparingFirstGuide)
        state.firstLoadHolds -= 1
    }

    // Bugbot on PR #371: a lineup that changed while the grid was built handed over an empty grid, and the guide
    // opened with rows and no programmes.
    func testALineupThatChangesWhileTheGridIsBuiltStillHandsOverAFullGuide() async {
        state.firstLoadHolds += 1
        state.enterDemoMode()
        var changed = false
        state.prepareGuideBuildHook = { [weak state] in
            guard let state, !changed else { return }
            changed = true
            state.channels = Array(state.channels.dropFirst())
        }

        await state.prepareGuideForHandOff()

        XCTAssertTrue(changed, "setup: the lineup changed under the first build")
        let prepared = try? XCTUnwrap(state.preparedGuide)
        XCTAssertEqual(Set(prepared.map { Array($0.schedules.keys) } ?? []), Set(state.channels.map(\.id)),
                       "the grid is the lineup now in")
        let filled = state.channels.filter { prepared?.schedules[$0.id]?.nowPlaying != nil }
        XCTAssertEqual(filled.count, state.channels.count, "every row has a programme on now at the hand-off")
        state.prepareGuideBuildHook = nil
        state.firstLoadHolds -= 1
    }

    func testOutsideAFirstLoadTheGuideIsNeverHeld() {
        state.enterDemoMode()
        XCTAssertFalse(state.isPreparingFirstGuide, "demo mode, or any load not under a first-load hold, opens the guide as before")
    }
}
