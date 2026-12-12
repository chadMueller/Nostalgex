import XCTest
@testable import Nostalgex

/// N-107: at launch the guide is read back from disk, which does not set `isLoading`. For
/// those seconds the lineup is empty, and RootView drew NO CHANNELS FOUND until the saved
/// guide arrived (about four seconds on an Apple TV 4K, 1st gen). The empty screen is only
/// for a load that has finished with no channels.
@MainActor
final class LaunchEmptyChannelsTests: XCTestCase {

    func testEmptyChannelsScreenWaitsForTheLaunchLoadToFinish() {
        let app = AppState()
        app.channels = []

        // Signed in, the saved guide still being read: the loading screen, not the empty one.
        app.isAwaitingLaunchLoad = true
        XCTAssertFalse(app.isLoading, "reading the saved guide does not set isLoading")
        XCTAssertFalse(app.showsEmptyChannels, "NO CHANNELS FOUND must not show while the launch load runs")

        // The launch load has finished and found nothing: now it is true.
        app.isAwaitingLaunchLoad = false
        XCTAssertTrue(app.showsEmptyChannels, "a finished load with zero channels shows NO CHANNELS FOUND")
    }
}
