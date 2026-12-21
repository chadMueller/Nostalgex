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

    /// What the launch's TUNING IN screen names. Whether there is a card at all is decided by the launch rules alone,
    /// so the screen never turns from the logo into the card partway through a load: nil, and the plain logo for the
    /// whole launch, whenever the name would be a guess (the switch off, OPEN ON WEATHER on, as CH 299 may win, demo
    /// mode, nothing saved yet, or a save from a build that did not keep the number). When there is a card it names
    /// the channel OPEN ON LAST CHANNEL will open on, read from the one line it saved, until a channel is on; then it
    /// names that one (the truth), so a saved channel gone from the lineup is replaced before the guide shows.
    struct TuningInLabel: Equatable {
        let number: Int
        let name: String
    }

    var tuningInChannel: TuningInLabel? {
        guard launchMemoryApplies, LaunchChannelMemory.isEnabled(), !OpenOnWeather.isEnabled(),
              let saved = LaunchChannelMemory.saved(), let number = saved.number else { return nil }
        if let channel = currentChannel { return TuningInLabel(number: channel.number, name: channel.name) }
        return TuningInLabel(number: number, name: saved.name)
    }

    /// Builds the guide's grid before a first load hands over to the guide (see `preparedGuide`). Off the main actor,
    /// like the guide's own rebuilds. A no-op with no channels, so a load that found nothing ends on its empty screen.
    /// `holdingTuningIn` (the launch only): once the grid is built, keeps the TUNING IN card up for the rest of
    /// `TuningInHold.minimum`, so on a fast Apple TV it does not flash past.
    func prepareGuideForHandOff(holdingTuningIn: Bool = false) async {
        defer { tuningInShownAt = nil }
        guard !channels.isEmpty else { return }
        let fingerprint = scheduleCredentialFingerprint
        var grid = await buildGuideGridOffMain(fingerprint: fingerprint)
        if holdingTuningIn {
            let hold = TuningInHold.remaining(shownAt: tuningInShownAt, now: Date())
            if hold > 0 { try? await Task.sleep(for: .seconds(hold)) }
        }
        // The lineup changed while the grid was built or the card was held (a rebuild on the saved lineup, or a pool
        // refiltered when enrichment landed, same ids or not): build it again for the lineup now in, so the guide never
        // opens on rows with no programmes or on programmes from pools that are gone. Twice off the main actor; a
        // lineup still moving after that is built here, where it cannot change underneath.
        var attempts = 1
        while grid.revision != channelsRevision, !channels.isEmpty {
            if attempts < 3 {
                grid = await buildGuideGridOffMain(fingerprint: fingerprint)
            } else {
                let now = Date()
                grid = (channelsRevision, PreparedGuide(
                    schedules: ChannelScheduleBuilder.buildAll(channels: channels, at: now, credentialFingerprint: fingerprint),
                    builtAt: now))
            }
            attempts += 1
        }
        guard !channels.isEmpty else { return }
        preparedGuide = grid.guide
    }

    /// One build of the whole grid off the main actor, with the lineup revision it was built for. `prepareGuideBuildHook`, a
    /// test seam, runs once it has landed. Nil in the app.
    private func buildGuideGridOffMain(fingerprint: String) async -> (revision: Int, guide: PreparedGuide) {
        let channels = self.channels
        let revision = channelsRevision
        let now = Date()
        let schedules = await Task.detached(priority: .userInitiated) {
            ChannelScheduleBuilder.buildAll(channels: channels, at: now, credentialFingerprint: fingerprint)
        }.value
        if let hook = prepareGuideBuildHook { await hook() }
        return (revision, PreparedGuide(schedules: schedules, builtAt: now))
    }

    /// Tunes the launch's first channel (`channelToOpenFirst`) with its schedule built off the main actor. On the
    /// first launch of a day that build packs the whole lineup's day (`DailyManifestScheduler.packLineupDay`): about
    /// 0.25 s on the simulator, measured at 0.43 s with the rest of the restore, and many times that on an Apple TV HD.
    /// It ran inside `selectChannel` on the main actor, so the TUNING IN card froze for that long. Nothing happens if a
    /// channel is already on. If the lineup changed while the day was packed (another channel to open on, or new
    /// pools under the same ids, as a rebuild to the saved bundles does), it is built again for the lineup now in;
    /// a lineup still moving after a second try is tuned the old way, building its schedule here.
    func openFirstChannelOffMain() async {
        let fingerprint = scheduleCredentialFingerprint
        for _ in 0..<2 {
            guard currentChannel == nil, let first = channelToOpenFirst else { return }
            let revision = channelsRevision
            guard !first.isWeather else { selectChannel(first); return }
            let now = scheduleClock()
            let schedule = await Task.detached(priority: .userInitiated) {
                ChannelScheduleBuilder.buildSchedule(for: first, at: now, credentialFingerprint: fingerprint)
            }.value
            if let hook = openFirstChannelBuildHook { await hook() }
            guard currentChannel == nil else { return }
            if revision == channelsRevision, channelToOpenFirst?.id == first.id {
                selectChannel(first, precomputedSchedule: schedule)
                return
            }
        }
        if currentChannel == nil, let target = channelToOpenFirst { selectChannel(target) }
    }

    /// The TUNING IN card is on screen; the first time counts.
    func noteTuningInShown() {
        if tuningInShownAt == nil { tuningInShownAt = Date() }
    }

    /// Called when the viewer tunes a channel. Saved whether or not the switch is on, so turning
    /// it on opens on what was last watched, not on a channel from before.
    func rememberLaunchChannel(_ channel: Channel) {
        guard launchMemoryApplies else { return }
        LaunchChannelMemory.remember(channel)
    }
}
