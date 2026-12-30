import SwiftUI
import AVKit
import Combine

struct TunerView: View {
    @Environment(AppState.self) var appState
    @Binding var navigationPath: NavigationPath
    @State private var schedules: [Int: ChannelSchedule]
    @State private var windowStart: Date
    /// Guards against an older schedule rebuild landing after a newer one.
    @State private var scheduleBuildToken: Int = 0
    @State private var previewChannelID: Int? = nil
    /// The guide's programme cursor, nil on the live programme (GuideProgramCursor).
    @State private var guideCursorTime: Date?
    // Refresh schedules every 30 seconds (progress bar + entry transitions)
    let scheduleTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    /// GUIDE TIMEOUT's check. Every 5 seconds, so a 5-minute timeout fires within 5 seconds of it.
    let guideTimeoutTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    /// `prepared` is the grid a first load built before handing over (AppState.preparedGuide), so the guide's first
    /// frame has its programmes. Without one the guide starts empty and fills when its first build lands.
    init(navigationPath: Binding<NavigationPath>, prepared: AppState.PreparedGuide? = nil) {
        _navigationPath = navigationPath
        let landed = GuideGridLanding(schedules: prepared?.schedules ?? [:], builtAt: prepared?.builtAt ?? Date())
        _schedules = State(initialValue: landed.schedules)
        _windowStart = State(initialValue: landed.windowStart)
    }

    var body: some View {
        GeometryReader { geo in
            let videoHeight = geo.size.height * 0.5143
            // 4:3 video width based on the top section height
            let videoWidth = min(geo.size.width, videoHeight * (4.0 / 3.0))
            let panelWidth = geo.size.width - videoWidth

            VStack(spacing: 0) {
                // Top section: Nav + Info Panel (left) + Video (right)
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        // Left column: info panel
                        VStack(spacing: 0) {
                            // Space for nav bar
                            Spacer().frame(height: 140)

                            if let channel = previewChannel,
                               let schedule = schedules[channel.id] {
                                let isActiveChannel = channel.id == appState.currentChannel?.id
                                InfoPanelView(
                                    channel: channel,
                                    schedule: schedule,
                                    playingItem: isActiveChannel ? appState.currentItem : nil,
                                    previewEntry: previewEntry(in: schedule)
                                )
                                    .frame(maxHeight: .infinity)
                                    .animation(.easeInOut(duration: 0.15), value: channel.id)
                            } else {
                                Spacer()
                            }
                        }
                        .frame(width: panelWidth)
                        .background(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.04, green: 0.04, blue: 0.10),
                                    Color(red: 0.05, green: 0.05, blue: 0.12)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                        VideoAreaView(
                            player: appState.player,
                            playbackState: appState.playbackState,
                            currentChannel: appState.currentChannel,
                            currentItem: appState.currentItem,
                            showChannelBug: false,
                            retroMode: appState.retroMode
                        )
                        .frame(width: videoWidth, height: videoHeight)
                    }

                    // Nav bar overlaid at top-left, above the info panel
                    NavBar(onSettings: { navigationPath.append(AppDestination.settings) })
                        .frame(width: panelWidth, height: 140)
                }
                .frame(height: videoHeight)

                // Bottom section: EPG Grid (takes remaining space). While a switch or RESCAN
                // LIBRARY reads the library in front of it, the guide area says so instead.
                if appState.isLoadingInPlace {
                    GuideLoadBlock()
                        .frame(maxHeight: .infinity)
                } else {
                    ChannelGuideView(
                        schedules: schedules,
                        windowStart: windowStart,
                        onFocusChanged: { id in previewChannelID = id },
                        onCursorChanged: { guideCursorTime = $0 },
                        onOpenSettings: { navigationPath.append(AppDestination.settings) }
                    )
                    .frame(maxHeight: .infinity)
                }

                // Rating nudge: below the guide rather than over it, so it never
                // covers a channel row. The guide gives up the height while it shows.
                if appState.isRatingNudgeVisible {
                    RatingNudgeBanner()
                        .padding(.horizontal, 60)
                        .padding(.top, 16)
                        .padding(.bottom, 40)
                        .frame(maxWidth: .infinity)
                        .background(Color(red: 0.05, green: 0.05, blue: 0.12))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: appState.isRatingNudgeVisible)
        .background(Color.black)
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            #if DEBUG
            appState.applyGuideLoadFixtureIfRequested()
            #endif
            RemoteActivityMonitor.install()
            RemoteActivityMonitor.noteActivity()
            appState.noteGuideOnScreen(navigationPath.isEmpty && !appState.isFullScreen)
            appState.notePreparedGuideTaken()
            buildAllSchedules()
            // Resume playback if player exists but isn't playing (e.g., returning from Settings)
            if let player = appState.player,
               player.timeControlStatus != .playing,
               appState.currentItem != nil {
                player.play()
            }
        }
        .onChange(of: appState.channels.count) { _, _ in
            buildAllSchedules()
        }
        .onReceive(scheduleTimer) { _ in
            buildAllSchedules()
        }
        .onReceive(guideTimeoutTimer) { now in
            // GUIDE TIMEOUT: a guide left alone goes fullscreen on the playing channel, the
            // same as Play/Pause, so its still parts don't burn into an OLED.
            let goFullscreen = GuideTimeout.shouldGoFullscreen(
                interval: GuideTimeout.current().interval,
                lastActivity: RemoteActivityMonitor.lastActivity,
                now: now,
                guideIsFrontmost: navigationPath.isEmpty && !appState.isFullScreen,
                // CH 299 holds the TV awake like video (#343), so it hands over to fullscreen like video.
                isPlaying: (appState.playbackState == .playing || WeatherController.shared.holdsScreenAwake)
                    && appState.currentChannel != nil
            )
            if goFullscreen {
                appState.isFullScreen = true
            }
        }
        .onChange(of: navigationPath.isEmpty) { _, isEmpty in
            // Back from Settings: the guide gets the full timeout again.
            if isEmpty { RemoteActivityMonitor.noteActivity() }
            appState.noteGuideOnScreen(isEmpty && !appState.isFullScreen)
        }
        .onDisappear { appState.noteGuideOnScreen(false) }
        .onChange(of: appState.isFullScreen) { _, isFullScreen in
            appState.noteGuideOnScreen(!isFullScreen && navigationPath.isEmpty)
            // When fullscreen cover is presented, this view can stop receiving the 30s timer.
            // Rebuild immediately on return so the guide header + grid window stay aligned.
            if !isFullScreen {
                RemoteActivityMonitor.noteActivity()
                buildAllSchedules()
                // The rating nudge's only trigger. Waits until the guide has re-anchored
                // focus on the live row (0.3s in ChannelGuideView), so the banner takes
                // focus from a settled guide and hands it back to the same row.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    guard !appState.isFullScreen else { return }
                    appState.ratingNudgeGuideDidReturn()
                }
            }
        }
        .onChange(of: appState.currentItem) { _, _ in
            buildAllSchedules()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            // Recalculate schedule — clock has advanced, different content should be playing
            buildAllSchedules()
            if let channel = appState.currentChannel {
                let schedule = schedules[channel.id]
                appState.selectChannel(channel, precomputedSchedule: schedule)
            }
        }
        .onPlayPauseCommand {
            if appState.currentChannel != nil {
                appState.isFullScreen = true
            }
        }
    }

    /// The programme the info panel previews: the one the guide's cursor is on in the focused channel's row, when it
    /// is a later one. Nil shows what is on now.
    private func previewEntry(in schedule: ChannelSchedule) -> ScheduleEntry? {
        guard guideCursorTime != nil,
              let entry = GuideProgramCursor.current(in: schedule.entries, cursor: guideCursorTime, now: Date()),
              !entry.isNowPlaying else { return nil }
        return entry
    }

    /// Channel to show in the info panel: focused channel in EPG, or current if none focused
    private var previewChannel: Channel? {
        if let id = previewChannelID {
            return appState.channels.first { $0.id == id }
        }
        return appState.currentChannel
    }

    // MARK: - Schedule management

    /// Rebuilds every channel's schedule off the main thread.
    ///
    /// This runs on a 30s timer for as long as the guide is open, and again on every
    /// program change. Measured on a Mac it costs 114ms for 40 channels and 921ms for 90,
    /// and it used to run inline — so the focus engine froze for that long, every thirty
    /// seconds, forever. It is the jank that was still there minutes after launch, once
    /// the one-off channel rebuild had long finished.
    private func buildAllSchedules() {
        let now = Date()

        let channels = appState.channels
        let fingerprint = appState.scheduleCredentialFingerprint
        scheduleBuildToken &+= 1
        let token = scheduleBuildToken

        Task.detached(priority: .userInitiated) {
            let built = ChannelScheduleBuilder.buildAll(channels: channels, at: now, credentialFingerprint: fingerprint)
            await MainActor.run {
                // A later rebuild may have started while this one ran — the timer and a
                // program change can overlap. Only the newest result may land, or the
                // guide would flick back to a stale window.
                guard token == scheduleBuildToken else { return }
                // The window moves with the schedules built for it, never ahead of them: a guide opened on a grid
                // built before a half-hour boundary keeps that grid's window until the new one lands.
                let landed = GuideGridLanding(schedules: built, builtAt: now)
                schedules = landed.schedules
                windowStart = landed.windowStart
            }
        }
    }
}

// MARK: - Navigation bar

private struct NavBar: View {
    @Environment(AppState.self) private var appState
    var onSettings: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            // Logo
            // The wordmark is about 7.5 times as wide as it is tall (the old bolt logo was 2 to 1), so the
            // same 80 pt height would be 600 pt wide. 36 pt tall is 272 wide.
            Image("NostalgexLogo")
                .resizable()
                .scaledToFit()
                .frame(height: 36)
                .padding(.leading, 40)

            Spacer(minLength: 24)

            // The loading pattern's header line (LoadNotice): UPDATING LIBRARY while a refresh
            // reads behind the guide, then GUIDE READY in yellow for 4 s.
            // A line too long for the room beside SETTINGS drops its title count, so the end (MISSING) always shows.
            if let notice = appState.headerLoadNotice {
                ViewThatFits(in: .horizontal) {
                    headerNoticeText(notice.text, isReady: notice.isReady)
                    if let short = notice.short { headerNoticeText(short, isReady: notice.isReady) }
                }
                .transition(.opacity)
                Spacer(minLength: 24)
            }

            // Menu items
            HStack(spacing: 32) {
                NavItem(label: "SETTINGS", action: onSettings)
                    .accessibilityIdentifier("tunerSettingsButton")
            }
            .padding(.trailing, 40)
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .focusSection()
    }

    private func headerNoticeText(_ text: String, isReady: Bool) -> some View {
        Text(text)
            .font(NXFont.captionMedium)
            .foregroundStyle(isReady ? Color.nxYellow : Color.nxText2)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityIdentifier("guideHeaderNotice")
    }
}

private struct NavItem: View {
    let label: String
    var isActive: Bool = false
    var action: (() -> Void)? = nil
    @FocusState private var isFocused: Bool

    var body: some View {
        Button {
            action?()
        } label: {
            // A real button: the pill every selectable thing is (resting fill and outline), with the
            // shared selected state when it has focus (3 pt cyan outline, glow, 3% lift).
            Text(label)
                .font(NXFont.bodyMedium)
                .foregroundStyle(Color.nxText)
                // 29 pt, the press floor, with the padding cut to a header control's: 22 across, 6 up and down.
                .padding(.horizontal, 22)
                .padding(.vertical, 6)
                .nxRowSurface(isSelected: isFocused, cornerRadius: 40)
                .contentShape(Capsule())
        }
        .buttonStyle(NoHighlightButtonStyle())
        .focused($isFocused)
        .onPlayPauseCommand { action?() }
        .animation(.easeInOut(duration: 0.15), value: isFocused)
    }
}

// MARK: - Button style that suppresses tvOS default white focus highlight

struct NoHighlightButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1.0)
    }
}
