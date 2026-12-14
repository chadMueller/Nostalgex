import XCTest
@testable import Nostalgex

/// Whether the launch shows the TUNING IN card is decided by the launch rules alone (Bugbot on PR #371): a channel
/// tuned partway through the load must not turn the logo into the card when the rules say logo.
@MainActor
final class TuningInLabelTests: XCTestCase {

    private var state: AppState!
    private let keys = [LaunchChannelMemory.savedKey, LaunchChannelMemory.enabledKey, OpenOnWeather.enabledKey]
    private var savedDefaults: [String: Any] = [:]

    override func setUp() async throws {
        try await super.setUp()
        for key in keys { savedDefaults[key] = AppDefaults.standard.object(forKey: key) }
        for key in keys { AppDefaults.standard.removeObject(forKey: key) }
        state = AppState()
    }

    override func tearDown() async throws {
        if let state {
            state.playbackResolutionTask?.cancel()
            state.playbackWatchdogTask?.cancel()
            state.playbackSkipTask?.cancel()
            state.cancellables.removeAll()
            state.loadGeneration += 1
        }
        state = nil
        for key in keys {
            if let value = savedDefaults[key] { AppDefaults.standard.set(value, forKey: key) }
            else { AppDefaults.standard.removeObject(forKey: key) }
        }
        try await super.tearDown()
    }

    /// Two channels from the demo lineup; the first is tuned on a state that is not in demo mode, as a restore tunes one.
    private func tuneARealChannel() -> (on: Channel, other: Channel) {
        let demo = AppState()
        demo.enterDemoMode()
        let real = demo.channels.filter { !$0.isWeather }
        demo.playbackResolutionTask?.cancel()
        demo.loadGeneration += 1
        state.currentChannel = real[0]
        return (real[0], real[1])
    }

    func testDemoModeKeepsTheLogoEvenOnceAChannelIsOn() {
        state.enterDemoMode()
        XCTAssertNotNil(state.currentChannel, "setup: demo mode tunes a channel")
        XCTAssertNil(state.tuningInChannel)
    }

    func testWithNothingSavedTheLogoStaysWhenTheRestoreTunesAChannel() {
        _ = tuneARealChannel()
        XCTAssertNil(state.tuningInChannel)
    }

    func testOpenOnLastChannelOffKeepsTheLogo() {
        let channel = tuneARealChannel().on
        LaunchChannelMemory.remember(channel)
        AppDefaults.standard.set(false, forKey: LaunchChannelMemory.enabledKey)
        XCTAssertNil(state.tuningInChannel)
    }

    func testOpenOnWeatherKeepsTheLogo() {
        let channel = tuneARealChannel().on
        LaunchChannelMemory.remember(channel)
        AppDefaults.standard.set(true, forKey: OpenOnWeather.enabledKey)
        XCTAssertNil(state.tuningInChannel)
    }

    func testWithACardTheChannelOnIsNamedOverTheSavedOne() {
        let (channel, other) = tuneARealChannel()
        LaunchChannelMemory.remember(other)
        XCTAssertEqual(state.tuningInChannel, AppState.TuningInLabel(number: channel.number, name: channel.name),
                       "a channel on: the card names it, not the saved prediction")
        state.currentChannel = nil
        XCTAssertEqual(state.tuningInChannel, AppState.TuningInLabel(number: other.number, name: other.name),
                       "before a channel is on: the saved one")
    }

    // Bugbot on PR #371: the guide's window moved to the current half hour as a rebuild started, while the grid
    // from before it stayed up. A grid lands with the window it was built for.
    func testAGridLandsWithTheWindowItWasBuiltFor() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let builtAt = calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 14, minute: 59, second: 59))!
        let landed = GuideGridLanding(schedules: [:], builtAt: builtAt)
        XCTAssertEqual(landed.windowStart, calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 14, minute: 30))!)
    }
}
