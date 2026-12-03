import XCTest
@testable import Nostalgex

/// Only a Release build on a real Apple TV, outside any test or harness, sends TelemetryDeck signals.
final class AnalyticsDestinationTests: XCTestCase {
    private func sends(debug: Bool = false, simulator: Bool = false, configured: Bool = true,
                       env: [String: String] = [:], args: [String] = ["Nostalgex"]) -> Bool {
        AnalyticsDestination.sendsSignals(isDebugBuild: debug, isSimulator: simulator, isConfigured: configured,
                                          environment: env, arguments: args)
    }

    func testAReleaseBuildOnAnAppleTVSends() {
        XCTAssertTrue(sends())
    }

    func testDebugSimulatorAndUnconfiguredSendNothing() {
        XCTAssertFalse(sends(debug: true))
        XCTAssertFalse(sends(simulator: true))
        XCTAssertFalse(sends(configured: false))
    }

    func testTestsAndHarnessesSendNothing() {
        XCTAssertFalse(sends(env: ["XCTestConfigurationFilePath": "/x.xctestconfiguration"]))
        XCTAssertFalse(sends(env: ["NOSTALGEX_HARNESS_ROOT": "OpenOnWeatherWalkTests"]))
        XCTAssertFalse(sends(args: ["Nostalgex", "-uiTestMuteAudio"]))
        XCTAssertFalse(sends(args: ["Nostalgex", "-uiTestSeasonalInvite"]))
        XCTAssertFalse(sends(env: ["NOSTALGEX_PLAYBACK_SOAK": "40"]))
        XCTAssertFalse(sends(args: ["Nostalgex", "playbackSoak=20"]))
        XCTAssertFalse(sends(args: ["Nostalgex", "-playbackSoak", "20"]))
        // An empty harness root is not a harness.
        XCTAssertTrue(sends(env: ["NOSTALGEX_HARNESS_ROOT": ""]))
    }

    /// This test run itself: a Debug build on the simulator under XCTest.
    func testThisRunSendsNothing() {
        XCTAssertFalse(AnalyticsDestination.current)
    }
}
