import XCTest
@testable import Nostalgex

/// OPEN ON WEATHER (N-100): which channel a launch tunes first. The order lives in
/// `LaunchChannelChoice`: a link's channel, then CH 299 (switch on, in the lineup, a place set), then
/// OPEN ON LAST CHANNEL's channel, then the first library channel.
@MainActor
final class OpenOnWeatherTests: XCTestCase {

    private func channel(_ id: Int, _ name: String) -> Channel {
        Channel(id: id, number: id, name: name, color: .white, category: nil, rules: nil,
                timeRestrictions: nil, minItems: 0, itemPool: [])
    }

    private var library: [Channel] { [channel(1, "ACTION"), channel(2, "COMEDY"), channel(401, "TOM HANKS")] }
    private var withWeather: [Channel] { WeatherChannel.lineup(library, on: true) }
    private var weatherID: Int { WeatherEngine.channelID }

    private func choose(_ channels: [Channel], link: Int? = nil, weather: Bool, place: Bool = true,
                        remembered: Channel? = nil) -> Int? {
        LaunchChannelChoice.channel(in: channels, requestedChannelID: link, openOnWeather: weather,
                                    weatherHasPlace: place, remembered: remembered)?.id
    }

    func testTheLineupUsedHereHasCH299() {
        XCTAssertTrue(withWeather.contains(where: \.isWeather))
        XCTAssertFalse(library.contains(where: \.isWeather))
    }

    // MARK: The order

    func testWeatherOnOpensCH299() {
        XCTAssertEqual(choose(withWeather, weather: true), weatherID)
    }

    func testWeatherOnWinsOverOpenOnLastChannel() {
        XCTAssertEqual(choose(withWeather, weather: true, remembered: library[2]), weatherID)
    }

    func testWeatherOffWithLastChannelOnOpensTheRememberedChannel() {
        XCTAssertEqual(choose(withWeather, weather: false, remembered: library[2]), 401)
    }

    func testWeatherOffAndLastChannelOffOpensTheFirstLibraryChannel() {
        XCTAssertEqual(choose(withWeather, weather: false, remembered: nil), 1,
                       "CH 299 is never the plain default")
    }

    func testWeatherOnWithLastChannelOffStillOpensCH299() {
        XCTAssertEqual(choose(withWeather, weather: true, remembered: nil), weatherID)
    }

    func testALinkWinsOverWeatherAndTheRememberedChannel() {
        XCTAssertEqual(choose(withWeather, link: 2, weather: true, remembered: library[2]), 2)
        XCTAssertEqual(choose(withWeather, link: weatherID, weather: false, remembered: library[2]), weatherID,
                       "a link to CH 299 opens it with the switch off")
    }

    func testALinkToAChannelNotInTheLineupFallsThrough() {
        XCTAssertEqual(choose(withWeather, link: 9999, weather: true), weatherID)
        XCTAssertEqual(choose(withWeather, link: 9999, weather: false, remembered: library[1]), 2)
    }

    func testTheWeatherChannelSwitchedOffOpensAsUsual() {
        // SHOW LOCAL WEATHER off: CH 299 is not in the lineup at all.
        XCTAssertEqual(choose(library, weather: true, remembered: library[2]), 401)
        XCTAssertEqual(choose(library, weather: true, remembered: nil), 1)
    }

    func testNoPlaceSetOpensAsUsual() {
        XCTAssertEqual(choose(withWeather, weather: true, place: false, remembered: library[2]), 401)
        XCTAssertEqual(choose(withWeather, weather: true, place: false, remembered: nil), 1)
    }

    func testNoChannelsOpensNothing() {
        XCTAssertNil(choose([], weather: true))
    }

    // MARK: The switch

    func testOffByDefaultAndNeverSynced() {
        let name = "open-on-weather-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(OpenOnWeather.enabledByDefault, "this pins what ships: off unless the viewer turns it on")
        XCTAssertFalse(OpenOnWeather.isEnabled(defaults: defaults))
        defaults.set(true, forKey: OpenOnWeather.enabledKey)
        XCTAssertTrue(OpenOnWeather.isEnabled(defaults: defaults))
        XCTAssertFalse(PreferenceSync.syncedKeys.contains(OpenOnWeather.enabledKey), "per Apple TV, like OPEN ON LAST CHANNEL")
    }

    // MARK: Through AppState

    /// The switch is read from the app's defaults on every launch, so a new AppState (a relaunch) sees it.
    func testTheSwitchSurvivesARelaunch() {
        let scope = HarnessScope.begin("open-on-weather-relaunch")
        defer { scope.end() }
        XCTAssertFalse(OpenOnWeather.isEnabled())
        AppDefaults.standard.set(true, forKey: OpenOnWeather.enabledKey)
        _ = AppState()
        let relaunched = AppState()
        XCTAssertTrue(OpenOnWeather.isEnabled())
        relaunched.channels = library
        XCTAssertEqual(relaunched.channelToOpenFirst?.id, 1, "switch on but CH 299 switched off: the first channel")
    }

    func testWithTheWeatherChannelSwitchedOffALaunchOpensAsUsual() {
        let scope = HarnessScope.begin("open-on-weather-channel-off")
        defer { scope.end() }
        AppDefaults.standard.set(true, forKey: OpenOnWeather.enabledKey)
        let state = AppState()
        state.channels = library
        state.rememberLaunchChannel(library[2])
        XCTAssertEqual(state.channelToOpenFirst?.id, 401, "OPEN ON LAST CHANNEL, as before")
    }

    func testDemoModeNeverOpensOnWeather() {
        let scope = HarnessScope.begin("open-on-weather-demo")
        defer { scope.end() }
        AppDefaults.standard.set(true, forKey: OpenOnWeather.enabledKey)
        let state = AppState()
        state.isDemoMode = true
        state.channels = withWeather
        XCTAssertEqual(state.channelToOpenFirst?.id, 1, "demo mode (App Review) hides the row and ignores the switch")
    }

    /// With CH 299 in the lineup, AppState hands the switch and the real place to the choice: on with a
    /// place set is CH 299, and with no place it is the usual launch. Which case runs depends on the
    /// simulator's saved weather place, so both answers are checked against it.
    func testAppStatePassesTheSwitchAndThePlace() {
        let scope = HarnessScope.begin("open-on-weather-appstate")
        defer { scope.end() }
        AppDefaults.standard.set(true, forKey: OpenOnWeather.enabledKey)
        let state = AppState()
        state.channels = withWeather
        let expected = WeatherController.shared.place != nil ? weatherID : 1
        XCTAssertEqual(state.channelToOpenFirst?.id, expected)
        AppDefaults.standard.set(false, forKey: OpenOnWeather.enabledKey)
        XCTAssertEqual(state.channelToOpenFirst?.id, 1, "switch off: the usual launch")
    }
}
