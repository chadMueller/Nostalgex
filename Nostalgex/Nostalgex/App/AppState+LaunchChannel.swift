import Foundation

/// OPEN ON LAST CHANNEL (I-017). See `LaunchChannelMemory`.
extension AppState {
    /// Demo mode (what App Review sees) neither uses nor writes the memory, so a demo tune can
    /// never overwrite the channel a real library saved. `-uiTestLaunchMemoryInDemo` lifts that for
    /// UI tests, so the feature can be proven on an Apple TV that is signed out. Never set in a
    /// shipping run.
    var launchMemoryApplies: Bool {
        !isDemoMode || TestLaunchFlags.isOn("-uiTestLaunchMemoryInDemo")
    }

    /// The channel a launch tunes first: the last one the viewer tuned when OPEN ON LAST CHANNEL is
    /// on (it is, unless the viewer turned it off) and that channel is still in the lineup under
    /// the same name, otherwise the first channel, as before. Demo mode always opens on the first
    /// channel (or its own start channel, see `enterDemoMode`).
    ///
    /// OPEN ON WEATHER (N-100) wins over OPEN ON LAST CHANNEL while CH 299 is in the lineup and has a
    /// place; see `LaunchChannelChoice` for the whole order. The app has no URL handler yet, so no link
    /// reaches this today; `requestedChannelID` is where one goes.
    var channelToOpenFirst: Channel? {
        LaunchChannelChoice.channel(
            in: channels,
            openOnWeather: launchMemoryApplies && OpenOnWeather.isEnabled(),
            weatherHasPlace: WeatherController.shared.place != nil,
            remembered: launchMemoryApplies ? LaunchChannelMemory.channelToOpen(in: channels) : nil
        )
    }

    /// Called when the viewer tunes a channel. Saved whether or not the switch is on, so turning
    /// it on opens on what was last watched, not on a channel from before.
    func rememberLaunchChannel(_ channel: Channel) {
        guard launchMemoryApplies else { return }
        LaunchChannelMemory.remember(channel)
    }
}
