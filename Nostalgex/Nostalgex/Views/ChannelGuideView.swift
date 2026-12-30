import SwiftUI
import Combine

struct ChannelGuideView: View {
    @Environment(AppState.self) var appState
    @FocusState private var focusedChannelID: Int?

    let schedules: [Int: ChannelSchedule]
    let windowStart: Date
    var onFocusChanged: ((Int?) -> Void)? = nil
    /// The programme cursor's time whenever it changes, nil on the live programme: the info panel follows it
    /// (GuideProgramCursor).
    var onCursorChanged: ((Date?) -> Void)? = nil
    var onOpenSettings: (() -> Void)? = nil

    // How many 30-min slots the user has scrolled forward (0-44 for 24-hour window)
    @State private var slotOffset: Int = 0
    /// Where the programme cursor is on the focused row (GuideProgramCursor); nil is the live programme.
    @State private var cursorTime: Date?
    @State private var suppressFocusScroll: Bool = false
    /// Open from when full screen closes, or the guide first appears, until tvOS hands focus to the
    /// guide. See `GuideReturnFocus`.
    @State private var handoutWindow = GuideReturnFocus.HandoutWindow()
    /// Holds the highlight on the live channel's row while the guide comes back, so the row tvOS hands
    /// focus to first is never drawn highlighted. See `GuideReturnFocus.highlighted`.
    @State private var liveHold = GuideReturnFocus.LiveHighlightHold()

    @State private var showBundleSidebar: Bool = false

    /// Sentinel focus id for the seasonal invite row. Real channels use their own id, and
    /// none of them is negative.
    private static let seasonalRowID = -900
    /// Sentinel focus ids for the wrap rows that sit just outside the first and last
    /// channel. See `wrapSentinel`.
    private static let wrapBottomSentinelID = -902
    @State private var seasonalPromptShown = false

    // MARK: Package stripe (GuideStripes)

    /// The stripe at the left edge, and the two one-point sentinels above and below it that tell the guide
    /// Up or Down was pressed on the stripe (the engine decides, as with the wrap sentinel). All three are
    /// focus targets only while the viewer is in the stripe (`stripeMode`), so the stripe can never be
    /// where first focus, or tvOS's hand-back after full screen, lands.
    private static let stripeFocusID = -903
    private static let stripeUpSentinelID = -904
    private static let stripeDownSentinelID = -905
    @State private var stripeMode = false
    /// The run the stripe is on: the package of the row Left was pressed on, then wherever Up and Down took it.
    @State private var stripeGroupIndex: Int?
    /// Whether Up or Down has moved the stripe since it took focus. If not, Right goes back to the row the
    /// viewer left; if so, to the first channel of the package the stripe is on.
    @State private var stripeJumped = false
    /// Bumped by Select on the stripe, handled where the scroll proxy is (`selectStripeBundle`).
    @State private var stripeSelectCount = 0
    @State private var stripeReturnRow: Int?
    /// From Left until the stripe has focus: the stripe has only just become a focus target, so focus is
    /// asked for a few times, and a focus that is nowhere for the moment does not count as leaving it.
    @State private var stripeEntering = false
    /// When the viewer last left the stripe. The Right press that leaves it can reach the guide's Right
    /// handler after the engine has already moved focus; that press is not a step through time.
    @State private var stripeLeftAt = Date.distantPast
    @State private var scrollMetrics = GuideScrollMetrics()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The row the guide draws highlighted: the row that has focus, except while the guide is coming back
    /// (full screen closed, or the guide first appearing), when it is the live channel's row from the
    /// first frame. tvOS hands focus to the row it remembers first, and the guide moves it a moment
    /// later; drawing the highlight from the focus alone showed the viewer that move.
    private var highlightedID: Int? {
        guard liveHold.isActive else { return focusedChannelID }
        let liveRow = GuideReturnFocus.liveRowID(liveChannelID: appState.currentChannel?.id) { id in
            appState.channels.contains { $0.id == id }
        }
        return GuideReturnFocus.highlighted(focused: focusedChannelID, holdingLive: true, liveRow: liveRow)
    }

    // The grid's sizes follow from the type (tokens, 2026-11-10). A row is the shared row height (76), which holds
    // a 29 pt line with the 3 pt outline and its 2 pt inset. The header holds a 25 pt line (32.6 tall; a 29 pt LARGE line is 37.8) with 12 pt
    // above and below. The channel column holds the live bolt (29), a three-digit number box (54), the gap (8) and
    // 15 characters of name at 29 pt (261, the length 90% of the channels fit), plus its margins. Where the columns
    // sit across the screen, for the header, the rows and the now line alike: `GuideGridGeometry`.
    // The guide's own row (Chad 2026-11-10: the grid read too big). Not the shared NXLayout.rowHeight (76), which
    // the Now Playing panel keeps. 64 holds a 29 pt LARGE line inside the 3 pt outline and 2 pt inset.
    private var rowHeight: CGFloat { appState.guideTextSize.metrics.rowHeight }
    private var headerHeight: CGFloat { appState.guideTextSize.metrics.headerHeight }
    // 24-hour horizon, 30-min slots, 4 visible at a time → max scroll offset = 44.
    private let maxSlotOffset: Int = 44

    var body: some View {
        GeometryReader { geo in
            let grid = GuideGridGeometry(width: geo.size.width)

            // Derive the grid window and header labels from the same snapped `windowStart`
            // the schedules were built from. This avoids header/window drift after returning
            // from fullscreen (where the tuner view can pause timers).
            let visibleStart = windowStart.addingTimeInterval(TimeInterval(slotOffset * 1800))
            let visibleLabels = timeSlotLabels(from: visibleStart)
            let highlighted = highlightedID
            let stripeGroups = self.stripeGroups
            let stripeCells = GuideStripes.rowCells(groups: stripeGroups, count: appState.channels.count)
            let stripeLeading: CGFloat = appState.seasonalBundleOnOffer != nil ? rowHeight : 0

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    // Header row
                    gridHeader(
                        labels: visibleLabels,
                        grid: grid
                    )

                    // Divider under header
                    Rectangle()
                        .fill(Color.nxRestingOutline)
                        .frame(height: 1)

                    // Channel rows
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 0) {
                                if appState.channels.isEmpty {
                                    Text("NO CHANNELS AVAILABLE")
                                        .font(NXFont.captionMedium)
                                        .foregroundStyle(Color.nxText2)
                                        .frame(maxWidth: .infinity, minHeight: 200)
                                        .focusable()
                                }
                                if let offer = appState.seasonalBundleOnOffer {
                                    Button {
                                        guard rowActs(on: Self.seasonalRowID) else { return }
                                        seasonalPromptShown = true
                                    } label: {
                                        SeasonalInviteRow(
                                            bundle: offer,
                                            isFocused: highlighted == Self.seasonalRowID,
                                            rowHeight: rowHeight,
                                            text: appState.guideTextSize.metrics
                                        )
                                    }
                                    .buttonStyle(NoHighlightButtonStyle())
                                    .focused($focusedChannelID, equals: Self.seasonalRowID)
                                    .accessibilityIdentifier("seasonalInviteRow")
                                    .accessibilityLabel("Turn on the \(offer.name) bundle")
                                    .id(Self.seasonalRowID)
                                }
                                ForEach(Array(appState.channels.enumerated()), id: \.element.id) { index, channel in
                                    Button {
                                        // Not while the highlight is held on the live row and focus is on another:
                                        // the press would tune a channel the viewer does not see highlighted.
                                        guard rowActs(on: channel.id) else { return }
                                        // Selecting the channel that is on goes full screen, unless it
                                        // stopped after repeated failures: then selecting it retries.
                                        resetCursorToLive()
                                        if appState.currentChannel?.id == channel.id, !appState.channelFailureRun.isStopped {
                                            appState.isFullScreen = true
                                        } else {
                                            appState.tuneChannelFromUser(channel, method: .guide, precomputedSchedule: schedules[channel.id])
                                        }
                                    } label: {
                                        EPGRow(
                                            channel: channel,
                                            schedule: schedules[channel.id],
                                            isFocused: highlighted == channel.id,
                                            isEvenRow: index % 2 == 0,
                                            grid: grid,
                                            visibleWindowStart: visibleStart,
                                            rowHeight: rowHeight,
                                            stripe: stripeCells.indices.contains(index) ? stripeCells[index] : nil,
                                            cursorEntryID: highlighted == channel.id ? cursorEntryID(on: channel) : nil
                                        )
                                    }
                                    .buttonStyle(NoHighlightButtonStyle())
                                    .focused($focusedChannelID, equals: channel.id)
                                    .accessibilityLabel(
                                        appState.currentChannel?.id == channel.id
                                            ? "Channel \(channel.number), \(channel.name), live"
                                            : "Channel \(channel.number), \(channel.name)"
                                    )
                                    .id(channel.id)
                                    // Play/Pause full-screens whatever is already tuned, from any row.
                                    // Select (the button action above) is what tunes the
                                    // highlighted row. Handling it here matters: a focused
                                    // row would otherwise swallow the press before the
                                    // guide-level handler, and used to retune instead.
                                    .onPlayPauseCommand {
                                        if appState.currentChannel != nil {
                                            appState.isFullScreen = true
                                        }
                                    }
                                }
                                wrapSentinel(Self.wrapBottomSentinelID)
                                if !appState.channels.isEmpty {
                                    // Room under the last row, so tuning straight to it leaves it a row clear of the
                                    // bottom edge, with its stripe name whole, like the rows above. Not focusable: the
                                    // wrap sentinel stays the only thing below the last channel.
                                    Color.clear
                                        .frame(height: rowHeight + 1)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            ZStack(alignment: .topLeading) {
                                GuideStripeOverlay(
                                    groups: stripeGroups, rowPitch: rowHeight + 1, leading: stripeLeading,
                                    metrics: scrollMetrics,
                                    focusedGroup: focusedChannelID == Self.stripeFocusID ? stripeGroupIndex : nil
                                )
                                stripeColumn
                            }
                        }
                        .onScrollGeometryChange(for: GuideScrollSnapshot.self) {
                            GuideScrollSnapshot(offset: $0.contentOffset.y, viewport: $0.containerSize.height)
                        } action: { old, new in
                            scrollMetrics.offset = new.offset
                            scrollMetrics.viewport = new.viewport
                            GuideJumpProbe.shared.scrollOffsetChanged(from: Double(old.offset), to: Double(new.offset))
                        }
                        #if DEBUG
                        .onChange(of: highlightedID) { oldID, newID in
                            GuideJumpProbe.shared.shownChanged(from: oldID, to: newID)
                        }
                        #endif
                        .onChange(of: cursorTime) { _, time in
                            onCursorChanged?(time)
                        }
                        .onChange(of: stripeMode) { _, on in
                            // The stripe is a focus target only now, so ask for focus only now.
                            if on { requestStripeFocus() } else { stripeLeftAt = Date() }
                        }
                        .onChange(of: stripeSelectCount) { _, _ in
                            selectStripeBundle(proxy)
                        }
                        .onChange(of: focusedChannelID) { oldID, newID in
                            GuideJumpProbe.shared.rawFocusChanged(from: oldID, to: newID)
                            // The package stripe and its sentinels are not channels: no scroll to them, no
                            // preview for them, and none of the return-from-full-screen logic below.
                            if newID == Self.stripeFocusID { stripeEntering = false; return }
                            if newID == Self.stripeUpSentinelID || newID == Self.stripeDownSentinelID {
                                jumpPackage(newID == Self.stripeUpSentinelID ? -1 : 1, proxy)
                                // Back onto the stripe, which is where the viewer is.
                                focusedChannelID = Self.stripeFocusID
                                return
                            }
                            if stripeMode, !stripeEntering, oldID == Self.stripeFocusID,
                               let landed = newID, appState.channels.contains(where: { $0.id == landed }) {
                                // The engine moved focus off the stripe onto a row: Right. Back to the rows the
                                // way the stripe means it, not wherever the engine put it.
                                returnFromStripe(landedOn: landed)
                                return
                            }
                            if stripeMode, !stripeEntering, newID == nil || appState.channels.contains(where: { $0.id == newID }) {
                                // Focus left the stripe for the rows (or anywhere): the viewer is out of it.
                                stripeMode = false
                            }
                            // Back from full screen: focus arrives from none, on the row tvOS
                            // remembers. If the channel was changed in full screen that row is
                            // the old one; move focus to the live channel, once (I-041).
                            let isHandout = handoutWindow.isOpen && oldID == nil && newID != nil
                            var liveRow: Int?
                            if isHandout {
                                handoutWindow.close()
                                liveRow = GuideReturnFocus.liveRowID(liveChannelID: appState.currentChannel?.id) { id in
                                    appState.channels.contains { $0.id == id }
                                }
                            }
                            if GuideReturnFocus.holdSurvives(isHandout: isHandout, handedTo: newID, liveRow: liveRow) {
                                // The wrong row was handed out. The highlight stays on the live row
                                // (`liveHold`) until the move to it lands, or for a moment at most.
                                let holdGeneration = liveHold.generation
                                DispatchQueue.main.asyncAfter(deadline: .now() + GuideReturnFocus.correctionTimeout) {
                                    liveHold.expire(generation: holdGeneration)
                                }
                                anchorFocusToLiveChannel(proxy)
                                return
                            }
                            // Any other change ends the hold: focus is on the live channel, or the viewer
                            // moved it, and the highlight follows the focus again.
                            if liveHold.isActive { liveHold.end() }
                            // The downward wrap. Focus landing on the sentinel below the
                            // last channel is the only proof that a press ran off the end
                            // of the list, so that is what drives it. Nothing here reads a
                            // clock or guesses at .onMoveCommand's ordering against the
                            // focus engine, which is what the previous implementation had
                            // to do and why it could behave differently under load than on
                            // a quiet simulator.
                            //
                            // Arriving at the real last row is an ordinary focus move and
                            // lands normally, because the sentinel is one row further out.
                            // The bottom channel stays selectable by construction.
                            //
                            // There is deliberately no sentinel above channel one: pressing
                            // Up out of the top row is meant to reach SETTINGS in the nav
                            // bar, not wrap to the bottom.
                            //
                            // Where focus came FROM decides what to do, because the engine
                            // handing out initial focus or a programmatic jump can also
                            // land here, and those must fall through to the adjacent real
                            // row rather than wrap.
                            if newID == Self.wrapBottomSentinelID {
                                let cameFromBottomRow = oldID == appState.channels.last?.id
                                let target = cameFromBottomRow
                                    ? appState.channels.first?.id
                                    : appState.channels.last?.id
                                if let target { focusedChannelID = target }
                                return
                            }
                            if !suppressFocusScroll, let id = newID {
                                if isHandout {
                                    // The guide coming back with focus already on the live channel: it is
                                    // placed, not scrolled to in front of the viewer.
                                    scrollWithoutAnimation(proxy, to: id)
                                } else {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        proxy.scrollTo(id, anchor: .center)
                                    }
                                }
                            }
                            onFocusChanged?(newID)
                        }
                        .onChange(of: appState.isFullScreen) { _, isFullScreen in
                            stripeMode = false
                            if !isFullScreen {
                                GuideJumpProbe.shared.begin("fullScreenClosed", live: appState.currentChannel?.id,
                                                            shown: highlightedID, raw: focusedChannelID)
                                armHandoutWindow()
                                anchorFocusToLiveChannel(proxy)
                            }
                        }
                        .onChange(of: appState.guideLiveRowFocusRequest) { _, _ in
                            // The rating banner closed: land exactly where the return from
                            // fullscreen lands, on the playing channel.
                            if !appState.isFullScreen { anchorFocusToLiveChannel(proxy) }
                        }
                        .onChange(of: appState.currentChannel?.id) { _, newID in
                            // Keep the guide anchored to the live channel when it changes via a
                            // path that doesn't toggle fullscreen (mini-strip popup, swipe, move).
                            // Guard != focusedChannelID so selecting a row from the guide itself
                            // (which sets currentChannel to the already-focused id) is a no-op.
                            guard let id = newID, id != focusedChannelID else { return }
                            suppressFocusScroll = true
                            focusedChannelID = id
                            // Placed at once, not 0.3 s later: with the channel changed in full screen the
                            // guide is covered now, and has to be on the live row when it is uncovered.
                            scrollWithoutAnimation(proxy, to: id)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                proxy.scrollTo(id, anchor: .center)
                                suppressFocusScroll = false
                            }
                        }
                        .onAppear {
                            // First focus comes from the engine a moment after this, and goes to the
                            // first row, or the seasonal invite, not the playing channel (I-041).
                            GuideJumpProbe.shared.begin("guideAppeared", live: appState.currentChannel?.id,
                                                        shown: highlightedID, raw: focusedChannelID)
                            armHandoutWindow()
                            let targetID = appState.currentChannel?.id ?? appState.channels.first?.id
                            if let id = targetID {
                                focusedChannelID = id
                                // Placed on the row at once, and again a moment later in case
                                // focusedChannelID was already set (e.g., returning from Settings where
                                // the value didn't change). Neither is animated: the guide opens on the
                                // row, it does not scroll to it in front of the viewer.
                                scrollWithoutAnimation(proxy, to: id)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                    scrollWithoutAnimation(proxy, to: id)
                                }
                            }
                        }
                    }
                }

                // "Now" time indicator line, from the same geometry as the cells and the header's ticks.
                let nowSeconds = Date().timeIntervalSince(visibleStart)
                if nowSeconds >= 0 && nowSeconds <= GuideGridGeometry.windowSeconds {
                    let nowX = grid.x(secondsIntoWindow: nowSeconds)
                    Rectangle()
                        .fill(Color("BrandCyan"))
                        .frame(width: 2)
                        .offset(x: nowX)
                        .allowsHitTesting(false)
                }
            }
            .onMoveCommand { direction in
                switch direction {
                case .left:
                    if focusedChannelID == Self.stripeFocusID {
                        // Left again, from the stripe: the package list, the way Left always reached it.
                        openPackageList()
                    } else if moveCursor(forward: false) {
                        // The previous programme on the row.
                    } else if !showBundleSidebar {
                        if canEnterStripe {
                            enterStripe()
                        } else {
                            openPackageList()
                        }
                    }
                case .right:
                    if stripeMode {
                        returnFromStripe()
                    } else if Date().timeIntervalSince(stripeLeftAt) < 0.5 {
                        // The press that just left the stripe: already acted on.
                    } else if showBundleSidebar {
                        withAnimation(.easeIn(duration: 0.15)) {
                            showBundleSidebar = false
                        }
                    } else {
                        _ = moveCursor(forward: true)
                    }
                // Up and Down are deliberately not handled here. The vertical wrap is
                // driven by focus landing on a sentinel row (see `wrapSentinel` and the
                // focusedChannelID onChange above), which the focus engine decides, so
                // this handler has nothing to add and no clock to race.
                default:
                    break
                }
            }
            .onPlayPauseCommand {
                if appState.currentChannel != nil {
                    appState.isFullScreen = true
                }
            }
            // Menu jumps back to the channel that's actually playing, so a long
            // scroll down the grid doesn't mean scrolling all the way back up.
            // A second press, once focus is already there, does nothing — Menu
            // on the root screen has nowhere else to go.
            .confirmationDialog(
                seasonalDialogTitle,
                isPresented: $seasonalPromptShown,
                titleVisibility: .visible
            ) {
                if let offer = appState.seasonalBundleOnOffer {
                    Button("YES, TURN IT ON") { appState.answerSeasonalPrompt(.yes, for: offer) }
                    Button("NOT THIS YEAR") { appState.answerSeasonalPrompt(.notNow, for: offer) }
                    Button("DON'T ASK AGAIN", role: .destructive) {
                        appState.answerSeasonalPrompt(.never, for: offer)
                    }
                }
            }
            // nil when there is nothing to jump to: attaching an inert closure swallows
            // Menu and traps the viewer in the app. See GuideExitAction.
            .onExitCommand(perform: exitCommandAction)

            // Bundle jump sidebar
            if showBundleSidebar {
                BundleJumpSidebar(
                    targets: appState.bundleJumpTargets,
                    onSelect: { firstChannelID in
                        focusedChannelID = firstChannelID
                        withAnimation(.easeIn(duration: 0.15)) {
                            showBundleSidebar = false
                        }
                    },
                    onOpenSettings: {
                        withAnimation(.easeIn(duration: 0.15)) {
                            showBundleSidebar = false
                        }
                        onOpenSettings?()
                    },
                    onDismiss: {
                        withAnimation(.easeIn(duration: 0.15)) {
                            showBundleSidebar = false
                        }
                    }
                )
                .transition(.move(edge: .leading))
                .zIndex(10)
            }
        }
        .background(Color(red: 0.05, green: 0.05, blue: 0.12))
        #if DEBUG
        .overlay(alignment: .bottomTrailing) {
            if GuideJumpProbe.isExposedToTests { GuideJumpProbeElement() }
        }
        #endif
    }

    // MARK: - Live channel anchor

    /// Opens the window in which the guide waits for tvOS's focus handout, and closes it after two
    /// seconds if the handout never comes (focus was never taken away). The timer carries its
    /// window's generation, so an earlier opening's timer cannot close a later one.
    private func armHandoutWindow() {
        let generation = handoutWindow.open()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { handoutWindow.expire(generation: generation) }
        // The highlight is held on the live row from this first frame, through the cover closing.
        let holdGeneration = liveHold.begin()
        DispatchQueue.main.asyncAfter(deadline: .now() + GuideReturnFocus.holdTimeout) {
            liveHold.expire(generation: holdGeneration)
        }
    }

    /// See `GuideReturnFocus.rowActs`.
    private func rowActs(on id: Int) -> Bool {
        GuideReturnFocus.rowActs(row: id, highlighted: highlightedID, holding: liveHold.isActive)
    }

    /// Scrolls the row to the centre with no animation at all, whatever transaction is running.
    private func scrollWithoutAnimation(_ proxy: ScrollViewProxy, to id: Int, anchor: UnitPoint = .center) {
        GuideJumpProbe.shared.note("scrollTo \(id) (no animation)")
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    // MARK: - Package stripe

    /// The runs of the guide's rows that make the stripe, from the lineup on screen.
    private var stripeGroups: [GuideStripeGroup] {
        let membership = GuideStripes.membership(
            bundles: appState.bundles,
            enabledBundleIDs: appState.enabledBundleIDs,
            foundFranchiseChannelIDs: appState.foundFranchiseChannelIDs,
            franchisesBundleID: AppState.franchisesBundleID,
            franchiseCollectionsBundleID: CollectionCategory.franchises.bundleID
        )
        return GuideStripes.groups(channels: appState.channels, membership: membership)
    }

    /// Left from the rows goes to the stripe when the focus is on a row (or the seasonal invite) and there
    /// is a package to move between.
    private var canEnterStripe: Bool {
        guard GuideStripes.hasPackages(stripeGroups), let id = focusedChannelID else { return false }
        return id == Self.seasonalRowID || appState.channels.contains { $0.id == id }
    }

    /// Takes focus to the stripe, on the package of the row the viewer was on.
    private func enterStripe() {
        let groups = stripeGroups
        let row = focusedChannelID.flatMap { id in appState.channels.firstIndex { $0.id == id } }
        stripeReturnRow = focusedChannelID
        stripeJumped = false
        stripeGroupIndex = row.flatMap { GuideStripes.groupIndex(containingRow: $0, in: groups) }
            ?? groups.firstIndex { $0.package != nil }
        // The stripe becomes a focus target now; `onChange(of: stripeMode)` asks for focus once it is.
        stripeEntering = true
        stripeMode = true
    }

    /// Asks for focus on the stripe, again every 80 ms (at most fifteen times, 1.2 s) until the engine has given
    /// it: a focus request made in the same moment the stripe becomes a focus target can be dropped, and a
    /// busy main thread can take a while to get to it. If it never lands, the viewer is put back on the row
    /// they were on.
    private func requestStripeFocus(attempt: Int = 0) {
        guard stripeMode, stripeEntering else { return }
        focusedChannelID = Self.stripeFocusID
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard stripeMode, stripeEntering else { return }
            if focusedChannelID == Self.stripeFocusID {
                stripeEntering = false
            } else if attempt < 14 {
                requestStripeFocus(attempt: attempt + 1)
            } else {
                stripeEntering = false
                stripeMode = false
                if let row = stripeReturnRow { focusedChannelID = row }
            }
        }
    }

    /// Up or Down on the stripe: the guide scrolls so that the previous or next package's first channel is at
    /// the top. Focus stays on the stripe. Down on the last package goes to the first, Up on the first to the last.
    private func jumpPackage(_ step: Int, _ proxy: ScrollViewProxy) {
        let groups = stripeGroups
        guard let current = stripeGroupIndex,
              let next = GuideStripes.neighbourIndex(from: current, step: step, in: groups),
              appState.channels.indices.contains(groups[next].firstRow) else { return }
        stripeGroupIndex = next
        stripeJumped = true
        // The first package goes to the very top, seasonal invite and all.
        let target: Int
        if groups[next].firstRow == 0, appState.seasonalBundleOnOffer != nil {
            target = Self.seasonalRowID
        } else {
            target = appState.channels[groups[next].firstRow].id
        }
        if reduceMotion {
            scrollWithoutAnimation(proxy, to: target, anchor: .top)
        } else {
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    /// Right on the stripe: back to the rows, on the row the viewer left, or on the first channel of the
    /// package the stripe has been moved to. The list stays where the jump put it.
    private func returnFromStripe(landedOn landed: Int? = nil) {
        let groups = stripeGroups
        var target = stripeReturnRow
        if stripeJumped, let index = stripeGroupIndex, groups.indices.contains(index),
           appState.channels.indices.contains(groups[index].firstRow) {
            target = appState.channels[groups[index].firstRow].id
        }
        if target == nil || !(appState.channels.contains { $0.id == target }) {
            target = appState.currentChannel?.id ?? appState.channels.first?.id
        }
        guard let target else { stripeMode = false; return }
        suppressFocusScroll = true
        if landed == target {
            // Focus is already on the row: the stripe can stop being a focus target.
            stripeMode = false
        } else {
            // Move focus to the row first. The stripe stays a focus target until focus has left it (the
            // focus handler ends the mode once it is on a row): switching it off while it still has focus
            // can leave focus nowhere.
            focusedChannelID = target
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { suppressFocusScroll = false }
    }

    /// Select on the stripe (Chad, 2026-11-16, "you should be able to select it and the guide should go to the first
    /// item in that bundle"): the guide scrolls so the first channel of the bundle the stripe is on is at the top, and
    /// focus goes to that row. The stripe is where it was: it is drawn from the rows, so it scrolls with them, and Left
    /// puts the viewer back on it. A run that is no bundle has nothing to jump to and Select does nothing.
    private func selectStripeBundle(_ proxy: ScrollViewProxy) {
        let groups = stripeGroups
        guard stripeMode, let row = GuideStripes.selectTargetRow(groups: groups, index: stripeGroupIndex,
                                                                 channelCount: appState.channels.count) else { return }
        let target: Int
        if row == 0, appState.seasonalBundleOnOffer != nil {
            target = Self.seasonalRowID
        } else {
            target = appState.channels[row].id
        }
        stripeJumped = true
        if reduceMotion {
            scrollWithoutAnimation(proxy, to: target, anchor: .top)
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(target, anchor: .top) }
        }
        // `stripeJumped` makes this land on the first channel of the bundle the stripe is on.
        returnFromStripe()
        // Moving focus onto the row pulls the list back (measured: the scroll offset ran from 390 back to 0 over
        // a second, row 1 at the top again), so the bundle's first channel is put at the top again once focus has
        // landed, the way the guide places the live channel after a return (`anchorFocusToLiveChannel`).
        for delay in [0.1, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard !stripeMode else { return }
                scrollWithoutAnimation(proxy, to: target, anchor: .top)
            }
        }
    }

    /// Left from the stripe, or Left from the rows when there is no stripe: the package list (the left jump rail).
    private func openPackageList() {
        stripeMode = false
        if !showBundleSidebar {
            withAnimation(.easeOut(duration: 0.2)) {
                showBundleSidebar = true
            }
        }
    }

    /// The stripe's focus target, between its two sentinels, over the left edge of the rows. A button, so Select
    /// jumps to the first channel of its bundle; disabled, so it is not a focus target at all, until the viewer
    /// pressed Left.
    @ViewBuilder
    private var stripeColumn: some View {
        VStack(spacing: 0) {
            stripeSentinel(Self.stripeUpSentinelID)
            Button {
                stripeSelectCount += 1
            } label: {
                Color.white.opacity(0.001)
                    .frame(width: GuideStripes.stripeWidth)
                    .frame(maxHeight: .infinity)
            }
            .buttonStyle(NoHighlightButtonStyle())
            .focused($focusedChannelID, equals: Self.stripeFocusID)
            .disabled(!stripeMode)
            .accessibilityIdentifier("guideStripe")
            .accessibilityLabel(stripeAccessibilityLabel)
            .accessibilityHint("Up and Down change bundle. Select jumps to its first channel. Left opens the bundle list. Right returns to the channels.")
            .accessibilityHidden(!stripeMode)
            stripeSentinel(Self.stripeDownSentinelID)
        }
        .frame(width: GuideStripes.stripeWidth)
    }

    private func stripeSentinel(_ id: Int) -> some View {
        Color.white.opacity(0.001)
            .frame(width: GuideStripes.stripeWidth, height: 1)
            .focusable(stripeMode)
            .focused($focusedChannelID, equals: id)
            .accessibilityHidden(true)
    }

    private var stripeAccessibilityLabel: String {
        let groups = stripeGroups
        guard let index = stripeGroupIndex, groups.indices.contains(index), let name = groups[index].name else {
            return "Bundle stripe"
        }
        return "Bundle \(name)"
    }

    /// Focus the playing channel's row and center it, with focus-driven scrolling held
    /// off while the scroll settles.
    // MARK: Programme cursor (GuideProgramCursor)

    /// The schedule of the row that has focus.
    private var focusedSchedule: ChannelSchedule? {
        focusedChannelID.flatMap { schedules[$0] }
    }

    /// The programme the cursor is on in `channel`'s row, for its highlighted cell.
    private func cursorEntryID(on channel: Channel) -> String? {
        guard let entries = schedules[channel.id]?.entries else { return nil }
        return GuideProgramCursor.current(in: entries, cursor: cursorTime, now: Date())?.id
    }

    /// Left or Right on a row: the cursor to the previous or next programme, and the window along when that programme
    /// would leave the view. False when there is nowhere to go (Left from the live programme), so Left can go on to
    /// the stripe.
    private func moveCursor(forward: Bool) -> Bool {
        guard let entries = focusedSchedule?.entries else { return false }
        let now = Date()
        guard let target = forward
            ? GuideProgramCursor.next(in: entries, cursor: cursorTime, now: now)
            : GuideProgramCursor.previous(in: entries, cursor: cursorTime, now: now) else { return false }
        cursorTime = GuideProgramCursor.cursor(for: target, now: now)
        let offset = GuideProgramCursor.windowOffset(showing: target, offset: slotOffset, windowStart: windowStart,
                                                     now: now, maxOffset: maxSlotOffset)
        if offset != slotOffset { slotOffset = offset }
        return true
    }

    /// Back on the live programme, the window at its start: where the guide is after a return to the playing channel.
    private func resetCursorToLive() {
        cursorTime = nil
        slotOffset = 0
    }

    private func anchorFocusToLiveChannel(_ proxy: ScrollViewProxy) {
        guard let id = appState.currentChannel?.id else { return }
        resetCursorToLive()
        suppressFocusScroll = true
        focusedChannelID = id
        // Now, so the guide is already on the live row when it is uncovered, and again once the focus
        // move has settled.
        scrollWithoutAnimation(proxy, to: id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            scrollWithoutAnimation(proxy, to: id)
            suppressFocusScroll = false
        }
    }

    // MARK: - Wrap sentinels

    /// A one-point focusable strip just outside the first and last channel row.
    ///
    /// This is how the guide knows a press ran off the end of the list. The focus engine
    /// moves onto the sentinel exactly when there was no channel row left in that
    /// direction, and the focusedChannelID onChange bounces focus to the other end.
    /// Because the signal comes from the engine rather than from a timer, it behaves the
    /// same whether the press was a single click, a held direction, or a swipe — and the
    /// same whether the main thread is idle or busy rebuilding seventeen schedules.
    ///
    /// The top sentinel does a second job: it keeps Up out of the NavBar focus section.
    /// Without it, Up from channel one left the grid for SETTINGS, so the `.up` wrap could
    /// never fire. Settings is still one Left press away, as the first row of the package
    /// sidebar.
    ///
    /// Omitted below two channels: with one row there is nothing to wrap to, and the
    /// sentinel would bounce focus straight back onto the row it came from.
    @ViewBuilder
    private func wrapSentinel(_ id: Int) -> some View {
        if appState.channels.count > 1 {
            // Not Color.clear: a fully transparent view is not reliably a focus
            // candidate. One point tall and ~invisible is.
            Color.white.opacity(0.001)
                .frame(height: 1)
                .focusable()
                .focused($focusedChannelID, equals: id)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Grid header

    private func timeSlotLabels(from visibleStart: Date) -> [String] {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return (0..<4).map { i in
            formatter.string(from: visibleStart.addingTimeInterval(TimeInterval(i * 1800)))
        }
    }

    /// The paddings sit inside each frame, so the header is exactly the screen's width and every tick is at
    /// `grid.tickX(i)`, over the cell edge for that half hour. (Up to 1.0.35 they sat outside, 68 pt in all, and the
    /// guide grew wider than the screen.)
    private func gridHeader(labels: [String], grid: GuideGridGeometry) -> some View {
        let text = appState.guideTextSize.metrics
        return HStack(spacing: 0) {
            Text("CHANNEL")
                .font(.custom("DMMono-Medium", size: text.channelHeading))
                .foregroundStyle(Color.nxText2)
                .padding(.leading, 12)
                .frame(width: grid.programsX, alignment: .leading)

            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                Text(label)
                    .font(.custom("DMMono-Medium", size: text.timeLabel))
                    .foregroundStyle(Color.nxText)
                    .padding(.leading, 14)
                    .frame(width: grid.halfHourWidth, alignment: .leading)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.2))
                            .frame(width: 1)
                    }
            }
        }
        .frame(width: grid.width, height: headerHeight, alignment: .leading)
        .background(Color.nxPanel)
    }
}

// MARK: - EPG Row (single channel)

private struct EPGRow: View {
    @Environment(AppState.self) var appState
    let channel: Channel
    let schedule: ChannelSchedule?
    let isFocused: Bool
    let isEvenRow: Bool
    /// Where the columns sit (`GuideGridGeometry`): the row's programmes start at `grid.programsX`.
    let grid: GuideGridGeometry
    let visibleWindowStart: Date
    let rowHeight: CGFloat
    /// This row's piece of the package stripe, in the slot at the row's left edge.
    var stripe: GuideStripes.RowCell? = nil
    /// On the focused row, the programme the cursor is on: its cell is drawn lifted, in the selected fill with a cyan
    /// ring, inside the row's own focus.
    var cursorEntryID: String? = nil

    // 2-hour visible window
    private let visibleDuration: TimeInterval = GuideGridGeometry.windowSeconds
    private var programsWidth: CGFloat { grid.programsWidth }
    /// The accent bar: 8 pt on the live and the focused row, 4 elsewhere. It comes out of the channel column.
    private var accentWidth: CGFloat { isLive || isFocused ? 8 : 4 }

    /// The fills behind a focused row's text, from the channel's own color.
    private var focusedFills: GuideRowContrast.Fills {
        GuideRowContrast.fills(forHex: channel.color.snapshotHexString)
    }

    /// GUIDE TEXT SIZE. NORMAL is the sizes this row always drew.
    private var text: GuideTextMetrics { appState.guideTextSize.metrics }
    /// Background for alternating rows
    private var rowBackground: Color {
        if isFocused {
            // The focused row must read from the couch at a glance. A 15% tint of the
            // channel colour disappeared on a bright TV; a third-strength fill plus the
            // outline and glow below does not.
            // Darkened only as far as white text needs (GuideRowContrast), so a bright channel's
            // titles read at 4.5:1 or better.
            return focusedFills.row.color
        }
        return isEvenRow
            ? Color.white.opacity(0.03)
            : Color.clear
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Colored left accent bar using channel color
                Rectangle()
                    .fill(isLive || isFocused ? channel.color : channel.color.opacity(0.4))
                    .frame(width: accentWidth)

                // Channel column
                channelColumn

                // Vertical divider
                Rectangle()
                    .fill(Color.white.opacity(0.15))
                    .frame(width: 1)

                // Program blocks
                programBlocks
            }
            .frame(height: rowHeight)
            .background(rowBackground)
            .overlay {
                if isFocused {
                    // With a programme cell under the cursor the row's own focus steps back, so the cell clearly
                    // wins: a 2 pt outline at 55% and a faint glow, against the cell's full cyan ring and glow.
                    let soft = cursorEntryID != nil
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(channel.color.opacity(soft ? 0.55 : 1), lineWidth: soft ? 2 : 3)
                        .padding(2)
                        .shadow(color: channel.color.opacity(soft ? 0.25 : 0.7), radius: soft ? 6 : 14)
                }
            }
            .zIndex(isFocused ? 1 : 0)

            // Row divider
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
        }
        // The package stripe's slot at the left (`GuideGridGeometry.stripeSlot`), on every row, with or without
        // stripes; the stripe fills it, so nothing moves. The row is then exactly the screen's width.
        .padding(.leading, GuideGridGeometry.stripeSlot)
        .overlay(alignment: .topLeading) {
            if let stripe {
                GuideStripeCell(cell: stripe, height: rowHeight + 1, background: Color.nxPanel)
            }
        }
    }

    // MARK: - Channel column

    private var isLive: Bool {
        appState.currentChannel?.id == channel.id
    }

    private var channelColumn: some View {
        HStack(alignment: .center, spacing: 0) {
            if isLive {
                liveBoltBadge
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
            }

            Text(String(format: "%d", channel.number))
                .font(.custom("DMMono-Medium", size: text.number))
                .foregroundStyle(Color.nxText)
                .frame(width: text.numberWidth, alignment: .trailing)
                .padding(.trailing, 8)

            Text(channel.name.uppercased())
                .font(.custom("DMMono-Medium", size: text.name))
                .foregroundStyle(Color.nxText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        // Accent bar plus column is `GuideGridGeometry.channelColumn` on every row, so every row's programmes start at
        // `grid.programsX`, under the header's ticks and the now line. (Up to 1.0.35 the wider bar on the live and the
        // focused row widened the row and put its programmes 2 pt right of the others.) The leading pad keeps the
        // number where it was: 10 pt in from the row's edge, 14 on the live row, focused or not.
        .padding(.leading, (isLive ? 14 : 10) - accentWidth)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(width: GuideGridGeometry.channelColumnWidth(accentWidth: accentWidth) - 4, alignment: .leading)
        .padding(.trailing, 4)
    }

    /// Compact tuned-in marker — only shown on the active channel row.
    private var liveBoltBadge: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.black.opacity(0.95))
            .symbolRenderingMode(.monochrome)
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
            .background(channel.color)
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
    }

    // MARK: - Program blocks

    private var programBlocks: some View {
        let now = Date()

        // Segments are cursor-derived, so gaps hold their true position, overlap cannot
        // widen the row, and the fractions can never sum past 1. The explicit .leading
        // alignments matter as much as the math: a fixed-width SwiftUI frame centers
        // overflowing content, which is what slid whole rows left and buried the current
        // program's title under the channel column.
        return HStack(spacing: 0) {
            if let schedule {
                let segments = ProgramRowLayout.segments(
                    intervals: schedule.entries.map { ($0.startTime, $0.endTime) },
                    windowStart: visibleWindowStart,
                    windowDuration: visibleDuration
                )
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case .gap(let fraction):
                        Color.clear
                            .frame(width: fraction * programsWidth, height: rowHeight)
                    case .block(let index, let fraction):
                        let entry = schedule.entries[index]
                        let isPast = entry.endTime < now && !entry.isNowPlaying

                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.white.opacity(0.12))
                                .frame(width: 1)

                            Text(entryTitle(entry))
                                .font(.custom("DMMono-Medium", size: text.title))
                                // White is for live only (Chad 2026-11-10): every other title is the dim colour, past
                                // and upcoming alike (4.5:1 or better on the guide's washes, see NXColor.textDim). The
                                // focused row stays white, because its fill is calibrated for white at 4.5:1
                                // (GuideRowContrast).
                                .foregroundStyle(
                                    entry.isNowPlaying || isFocused
                                        ? Color.nxText
                                        : Color.nxTextDim
                                )
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.leading, 14)

                            Spacer(minLength: 0)
                        }
                        .frame(width: max(fraction * programsWidth, 1), height: rowHeight, alignment: .leading)
                        .clipped()
                        .background(
                            entry.id == cursorEntryID
                                ? GuideCursorStyle.fill
                                : entry.isNowPlaying
                                    ? (isFocused ? focusedFills.nowPlaying.color : channel.color.opacity(0.25))
                                    : isPast
                                        ? Color.white.opacity(0.02)
                                        : Color.clear
                        )
                        .overlay {
                            if entry.id == cursorEntryID {
                                // The glow spills onto the cells beside it but never out of the row: the programme
                                // area is clipped to the row, so the stripe and the rows above and below stay clear.
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.nxCyan, lineWidth: GuideCursorStyle.ringWidth)
                                    .padding(2)
                                    .shadow(color: Color.nxCyan.opacity(GuideCursorStyle.glowOpacity), radius: GuideCursorStyle.glowRadius)
                                    .shadow(color: Color.nxCyan.opacity(GuideCursorStyle.innerGlowOpacity), radius: GuideCursorStyle.innerGlowRadius)
                            }
                        }
                        .zIndex(entry.id == cursorEntryID ? 1 : 0)
                        .accessibilityIdentifier(entry.id == cursorEntryID ? "guideCursorCell" : "")
                    }
                }
            } else if channel.isWatershedHold(watershedEnabled: appState.watershedEnabled) {
                watershedRowPlaceholder
            }
            Spacer(minLength: 0)
        }
        .frame(width: programsWidth, alignment: .leading)
        .clipped()
    }

    /// Stands in for a row with no schedule because Watershed emptied it, rather than
    /// leaving the "empty slot" blank. A channel with any legitimate content left never
    /// reaches this branch, `schedule` would not be nil for it.
    private var watershedRowPlaceholder: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1)

            Text("BROADCASTS RESUME AT 9 PM")
                .font(.custom("DMMono-Medium", size: text.placeholder))
                // Text-2 is 4.1 to 4.4:1 on a pale channel's focused wash (GuideRowContrast), so a focused
                // row brightens it only as far as 4.5:1 needs.
                .foregroundStyle(isFocused
                    ? GuideRowContrast.placeholderText(forHex: channel.color.snapshotHexString).color
                    : Color.nxText2)
                .lineLimit(1)
                .padding(.leading, 14)

            Spacer(minLength: 0)
        }
        .frame(width: programsWidth, height: rowHeight, alignment: .leading)
        .background(Color.white.opacity(0.02))
    }

    // MARK: - Helpers

    private func entryTitle(_ entry: ScheduleEntry) -> String {
        if entry.item.type == .episode {
            let parts = [entry.item.title, entry.item.episodeTitle]
                .compactMap { $0 }
            return parts.joined(separator: ": ")
        }
        if entry.item.isMusicVideo {
            return entry.item.musicDisplayLine
        }
        return entry.item.title
    }
}

// MARK: - Bundle Jump Sidebar

private struct BundleJumpSidebar: View {
    let targets: [(bundleID: String, bundleName: String, firstChannelID: Int, channelColor: Color)]
    let onSelect: (Int) -> Void
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void
    /// -1 is the pinned Settings row. Package rows use their list index.
    @FocusState private var focusedIndex: Int?
    private let settingsFocus = -1
    /// Same footing as the guide grid (Chad 2026-11-10): row text, heading and row height come from
    /// `GuideTextMetrics`, colours and the selected state from the design tokens (`nxRowSurface`: 3 pt cyan
    /// outline, glow, 3% lift). The left bar keeps each package's own colour.
    private static let width: CGFloat = 380
    private static var rowHeight: CGFloat { GuideTextSize.current.metrics.packageRowHeight }
    private static var rowText: CGFloat { GuideTextSize.current.metrics.packageRowText }
    private static let rowRadius = NXLayout.rowRadius

    private var rowFont: Font { .custom("DMMono-Medium", size: Self.rowText) }

    /// One row's label: the colour bar, an optional icon, the name. The bar is clipped to the row's corners
    /// before the shared surface draws its fill, outline and glow around it.
    private func rowLabel<Content: View>(isFocused: Bool, accent: Color, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 14) {
            Rectangle()
                .fill(isFocused ? accent : accent.opacity(0.4))
                .frame(width: isFocused ? 8 : 4)
            content()
            Spacer()
        }
        .padding(.trailing, 16)
        .frame(height: Self.rowHeight)
        .clipShape(RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous))
        .nxRowSurface(isSelected: isFocused)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Text("BUNDLES")
                    .font(.custom("DMMono-Medium", size: GuideTextSize.current.metrics.packageHeading))
                    .foregroundStyle(Color.nxText2)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 6) {
                            // Inside the list, not above it: tvOS won't move focus out
                            // of a ScrollView, so Settings has to be a row. It sits
                            // first; the sidebar still opens on the first package,
                            // and Up from there lands here.
                            let settingsFocused = focusedIndex == settingsFocus
                            Button(action: onOpenSettings) {
                                rowLabel(isFocused: settingsFocused, accent: Color.nxCyan) {
                                    Image(systemName: "gearshape.fill")
                                        .font(.system(size: Self.rowText, weight: .semibold))
                                        .foregroundStyle(settingsFocused ? Color.nxText : Color.nxText2)
                                        .frame(width: 26)

                                    Text("SETTINGS")
                                        .font(rowFont)
                                        .foregroundStyle(settingsFocused ? Color.nxText : Color.nxText2)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                            }
                            .buttonStyle(NoHighlightButtonStyle())
                            .focused($focusedIndex, equals: settingsFocus)
                            .accessibilityIdentifier("tunerSidebarSettings")
                            .id(settingsFocus)

                            Rectangle()
                                .fill(Color.white.opacity(0.1))
                                .frame(height: 1)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 3)

                            ForEach(Array(targets.enumerated()), id: \.element.bundleID) { index, target in
                                let isFocused = focusedIndex == index

                                Button {
                                    onSelect(target.firstChannelID)
                                } label: {
                                    rowLabel(isFocused: isFocused, accent: target.channelColor) {
                                        Text(target.bundleName)
                                            .font(rowFont)
                                            .foregroundStyle(isFocused ? Color.nxText : Color.nxText2)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                    }
                                }
                                .buttonStyle(NoHighlightButtonStyle())
                                .focused($focusedIndex, equals: index)
                                .id(index)
                            }
                        }
                        // Room for the focused row's lift and outline inside the scroll view's clip.
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .onChange(of: focusedIndex) { _, newIndex in
                        if let idx = newIndex, idx >= 0 {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                proxy.scrollTo(idx, anchor: .center)
                            }
                        }
                    }
                }
            }
            .frame(width: Self.width)
            .background(Color.nxPanel)

            // Divider
            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(width: 1)

            Spacer()
        }
        .onAppear {
            focusedIndex = 0
        }
        .onExitCommand {
            onDismiss()
        }
    }
}


private extension ChannelGuideView {
    /// Menu jumps back to the channel that's playing, so a long scroll down the grid
    /// doesn't mean scrolling all the way back up. Once focus is already there the guide
    /// declines the press entirely, so tvOS can background the app.
    var exitCommandAction: (() -> Void)? {
        switch GuideExitAction.decide(
            liveChannelID: appState.currentChannel?.id,
            focusedChannelID: focusedChannelID
        ) {
        case .letSystemHandle:
            return nil
        case .jumpToLiveChannel(let id):
            // Menu from the stripe goes back to the playing channel like it does from any row: out of the
            // stripe first, so the move is an ordinary one.
            return { stripeMode = false; resetCursorToLive(); focusedChannelID = id }
        }
    }

    var seasonalDialogTitle: String {
        guard let offer = appState.seasonalBundleOnOffer else { return "" }
        return "Add \(offer.name) to your lineup? It stays on until you switch it off."
    }
}

/// The invite that sits above channel one while a seasonal package is in season and
/// switched off. Nothing is added to anyone's lineup until they answer the dialog.
struct SeasonalInviteRow: View {
    let bundle: ChannelBundle
    let isFocused: Bool
    let rowHeight: CGFloat
    /// GUIDE TEXT SIZE: the invite reads in the guide's own type, the size of the channel names.
    var text: GuideTextMetrics = GuideTextSize.normal.metrics

    private var headline: String { SeasonalPrompt.headline(for: bundle, now: Date()) }

    /// The call to action in the pill.
    static func callToAction(for bundle: ChannelBundle) -> String { "PRESS TO ADD THE \(bundle.name) BUNDLE" }

    /// Both lines are the channel name's size and face (DM Mono Medium), so the invite is part of the grid
    /// at every GUIDE TEXT SIZE. It drew at body and caption size (29 and 25 pt) whatever the step, about
    /// one and a half times the 20 pt rows at DEFAULT (Chad, 2026-12-01: "tis the season call out is huge").
    static func textSize(_ text: GuideTextMetrics) -> CGFloat { text.name }

    /// The pill's padding grows with the text and leaves the row its air: 6 pt above and below at DEFAULT.
    static func pillVerticalPadding(_ text: GuideTextMetrics) -> CGFloat { (text.name * 0.3).rounded() }
    static func pillHorizontalPadding(_ text: GuideTextMetrics) -> CGFloat { (text.name * 0.6).rounded() }

    /// Each season gets its own colour so the invite reads as part of that season rather
    /// than as a generic notice.
    private var accent: Color {
        switch bundle.id {
        case "seasonal":        return Color(hex: "#FF6B00")   // pumpkin
        case "tis-the-season":  return Color(hex: "#E74C3C")   // holiday red
        default:                return Color(hex: "#FFE500")
        }
    }

    /// Loud enough to notice, not loud enough to shout. It sits at exactly one channel
    /// row's height so the grid still reads as a grid — the outline, the fill and the pill
    /// do the separating, not size. The first cut was 35% taller with 30pt type and
    /// dominated the screen.
    ///
    /// One line always. When the headline and the pill don't both fit, the headline goes
    /// and the pill stays; the text never shrinks below the rows' size.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                headlineText
                pill
            }
            pill
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .leading)
        .background(isFocused ? accent : accent.opacity(0.22))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(accent, lineWidth: isFocused ? 4 : 2)
                .padding(2)
                .shadow(color: accent.opacity(isFocused ? 0.7 : 0.3), radius: isFocused ? 14 : 7)
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(accent).frame(width: isFocused ? 8 : 4)
        }
        .zIndex(1)
    }

    private var headlineText: some View {
        Text(headline)
            .font(.custom("DMMono-Medium", size: Self.textSize(text)))
            .foregroundStyle(isFocused ? Color.black : Color.nxText)
            .lineLimit(1)
            .fixedSize()
    }

    // One call to action, not two. "ADD THE SCREAM BUNDLE" next to "PRESS SELECT"
    // said the same thing twice.
    private var pill: some View {
        Text(Self.callToAction(for: bundle))
            .font(.custom("DMMono-Medium", size: Self.textSize(text)))
            .foregroundStyle(Color.black)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Self.pillHorizontalPadding(text))
            .padding(.vertical, Self.pillVerticalPadding(text))
            .background(
                Capsule().fill(isFocused ? Color.black.opacity(0.18) : accent)
            )
    }
}
