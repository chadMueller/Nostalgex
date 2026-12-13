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

    /// What the launch's TUNING IN screen names. The channel on now once there is one (the truth); before that, the
    /// channel OPEN ON LAST CHANNEL will open on, read from the one line it saved. Nil, and the plain logo, whenever
    /// that would be a guess: the switch off, OPEN ON WEATHER on (CH 299 may win), demo mode, nothing saved yet, or a
    /// save from a build that did not keep the number. The saved channel is matched to the lineup only once the
    /// lineup is in; if it is gone, the screen switches to the channel actually opened before the guide shows.
    struct TuningInLabel: Equatable {
        let number: Int
        let name: String
    }

    var tuningInChannel: TuningInLabel? {
        if let channel = currentChannel { return TuningInLabel(number: channel.number, name: channel.name) }
        guard launchMemoryApplies, LaunchChannelMemory.isEnabled(), !OpenOnWeather.isEnabled(),
              let saved = LaunchChannelMemory.saved(), let number = saved.number else { return nil }
        return TuningInLabel(number: number, name: saved.name)
    }

    /// Builds the guide's grid before a first load hands over to the guide (see `preparedGuide`). Off the main actor,
    /// like the guide's own rebuilds. A no-op with no channels, so a load that found nothing ends on its empty screen.
    /// `holdingTuningIn` (the launch only): once the grid is built, keeps the TUNING IN card up for the rest of
    /// `TuningInHold.minimum`, so on a fast Apple TV it does not flash past.
    func prepareGuideForHandOff(holdingTuningIn: Bool = false) async {
        defer { tuningInShownAt = nil }
        guard !channels.isEmpty else { return }
        let channels = self.channels
        let fingerprint = scheduleCredentialFingerprint
        let now = Date()
        let schedules = await Task.detached(priority: .userInitiated) {
            ChannelScheduleBuilder.buildAll(channels: channels, at: now, credentialFingerprint: fingerprint)
        }.value
        if holdingTuningIn {
            let hold = TuningInHold.remaining(shownAt: tuningInShownAt, now: Date())
            if hold > 0 { try? await Task.sleep(for: .seconds(hold)) }
        }
        // The lineup changed while the grid was built (a rebuild on the saved lineup): the guide builds its own.
        guard self.channels.map(\.id) == channels.map(\.id) else {
            preparedGuide = PreparedGuide(schedules: [:], builtAt: now)
            return
        }
        preparedGuide = PreparedGuide(schedules: schedules, builtAt: now)
    }

    /// Called when the viewer tunes a channel. Saved whether or not the switch is on, so turning
    /// it on opens on what was last watched, not on a channel from before.
    /// The TUNING IN card is on screen; the first time counts.
    func noteTuningInShown() {
        if tuningInShownAt == nil { tuningInShownAt = Date() }
    }

    func rememberLaunchChannel(_ channel: Channel) {
        guard launchMemoryApplies else { return }
        LaunchChannelMemory.remember(channel)
    }
}
