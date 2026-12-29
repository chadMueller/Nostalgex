import SwiftUI
import AVKit
import Combine

// MARK: - Playback state

enum PlaybackState: Equatable {
    case idle
    case loading
    case playing
    /// Carries the reason rather than a sentence, so the screen can say both what happened
    /// and whose problem it is. See `PlaybackFailure`.
    case error(PlaybackFailure)
    /// Watershed is on and this channel has nothing left to show until 9 PM: it has real
    /// content, every bit of it is 18/R-rated (or TV-MA) right now. Not a failure, the
    /// channel is simply off the air until the gate lifts. See `Channel.isWatershedHold`.
    case watershedHold
}

// MARK: - Retro picture: fill plus overscan

/// How retro mode lays the picture out. Retro fills its frame and scales the picture a little past it, the way a
/// CRT's overscan hid the edges of the picture (I-118, 2026-12-01). The frame is the 4:3 box in the guide. In full
/// screen it is the picture's own shape (#375, Chad 2026-12-29: "yes keep 4:3 in retro mode"): a picture narrower
/// than the screen (4:3 and the like) is fitted to the screen's height with black bars at the sides, and a 16:9 or
/// wider picture fills the screen as before (`fullScreenBox`).
///
/// A viewer's photos of 4K Dolby Vision files in full screen retro showed the picture's last row
/// or column smeared across the bottom or right of the screen, a different depth on each show,
/// and never with retro off. The overscan keeps a file's edge rows and columns off the screen. It is clipped at
/// the frame, so in full screen a 4:3 picture loses its edge rows inside its own frame, never over the bars.
///
/// The fill is `.resizeAspectFill`, which AVPlayerLayer computes from the item's presentation
/// size (the size the picture is meant to be shown at, not the coded size); `fillFrame` is the same
/// geometry, written out for the tests. The layer itself stays the size of its frame and is scaled
/// by a transform: AVPlayerLayer lays subtitles out against its own bounds, and a layer made larger
/// than the screen pushed a 4:3 show's subtitles off the bottom (measured on the simulator). Scaled,
/// they move 3% with the picture and stay on screen.
enum RetroPicture {
    /// 3% past the frame: 1.5% off each edge (16 pt of a 1080 pt screen's height, 29 of its width).
    static let overscan: CGFloat = 0.03

    static var overscanScale: CGFloat { 1 + overscan }

    /// Where the whole picture lands: centred on `bounds`, scaled to fill it, then `overscan` more.
    /// With no presentation size yet (the item is still loading), the frame's own shape.
    static func fillFrame(presentationSize: CGSize, in bounds: CGRect, overscan: CGFloat) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return bounds }
        let picture = presentationSize.width > 0 && presentationSize.height > 0 ? presentationSize : bounds.size
        let scale = max(bounds.width / picture.width, bounds.height / picture.height) * (1 + overscan)
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// A picture keeps its shape in full screen when it is narrower than the screen by more than this share
    /// of the screen's width-to-height. 2%: a 16:9 file a few pixels off 1.78 still fills, with no hairline bars.
    static let keepShapeTolerance: CGFloat = 0.02

    /// Full screen retro's frame for the picture (#375). Narrower than the screen (presentation width over height
    /// below the screen's by more than `keepShapeTolerance`): the picture's own shape, as tall as the screen and
    /// centred, black at the sides. Otherwise, or with no presentation size, the whole screen. The overscan then
    /// fills and clips inside this frame, as in the guide's box.
    static func fullScreenBox(presentationSize: CGSize, in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0,
              presentationSize.width > 0, presentationSize.height > 0 else { return bounds }
        let picture = presentationSize.width / presentationSize.height
        let screen = bounds.width / bounds.height
        guard picture < screen * (1 - keepShapeTolerance) else { return bounds }
        let width = (bounds.height * picture).rounded()
        return CGRect(x: (bounds.midX - width / 2).rounded(), y: bounds.minY, width: width, height: bounds.height)
    }
}

/// The current item's presentation size, for full screen retro's frame (`RetroPicture.fullScreenBox`). It keeps
/// the last size it saw while a new item has none yet, so a channel change does not flash the next picture
/// filled before it settles to 4:3 (a 4:3 channel after a 4:3 channel never moves). Zero only before any item
/// has reported a size, when the frame is the whole screen as it was.
@MainActor
final class PicturePresentationSize: ObservableObject {
    @Published private(set) var size: CGSize = .zero
    private weak var player: AVPlayer?
    private var watch: AnyCancellable?

    func follow(_ player: AVPlayer?) {
        guard player !== self.player else { return }
        self.player = player
        follow(sizes: player?.publisher(for: \.currentItem)
            .map { item -> AnyPublisher<CGSize, Never> in
                item.map { $0.publisher(for: \.presentationSize).eraseToAnyPublisher() } ?? Just(.zero).eraseToAnyPublisher()
            }
            .switchToLatest()
            .eraseToAnyPublisher())
    }

    /// The sizes themselves, delivered on the main queue. Separate so the tests can feed them.
    func follow(sizes: AnyPublisher<CGSize, Never>?) {
        watch = sizes?
            .receive(on: DispatchQueue.main)
            .sink { [weak self] size in MainActor.assumeIsolated { self?.take(size) } }
    }

    /// A real size replaces the one held; zero (an item still loading, or no item) keeps it.
    func take(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
    }
}

/// Full screen's picture and, in retro, the CRT overlay on it, both in `RetroPicture.fullScreenBox`: a 4:3 picture
/// sits between black bars with the scanlines, vignette and flicker on the picture only. Retro off, or no size, the
/// whole screen as before.
struct RetroFullScreenPicture<Picture: View>: View {
    let presentationSize: CGSize
    let retroMode: Bool
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        GeometryReader { geo in
            let screen = CGRect(origin: .zero, size: geo.size)
            let box = retroMode ? RetroPicture.fullScreenBox(presentationSize: presentationSize, in: screen) : screen
            ZStack(alignment: .topLeading) {
                Color.black
                picture()
                    .frame(width: box.width, height: box.height)
                    .clipped()
                    .offset(x: box.minX, y: box.minY)
                if retroMode {
                    CRTOverlayView()
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .transaction { $0.animation = nil }
        }
    }
}

// MARK: - AVPlayerLayer container (proper layout sizing)

class PlayerContainerView: UIView {
    let playerLayer = AVPlayerLayer()

    /// Retro: fill this view, `RetroPicture.overscan` past its edges, clipped. Off: the whole
    /// picture fitted, as before. In full screen this view is the picture's own frame (`RetroFullScreenPicture`).
    var retroFill = false {
        didSet { if retroFill != oldValue { setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        playerLayer.videoGravity = .resizeAspect
        layer.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used — this view is only created programmatically") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Bounds and position, not frame: frame is undefined under a transform.
        playerLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        playerLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        playerLayer.videoGravity = retroFill ? .resizeAspectFill : .resizeAspect
        let scale = retroFill ? RetroPicture.overscanScale : 1
        playerLayer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        CATransaction.commit()
    }
}

// MARK: - Raw video player (no transport controls)

struct RawVideoPlayer: UIViewRepresentable {
    let player: AVPlayer
    /// Retro mode: fill with overscan (`RetroPicture`). Off: the whole picture.
    var retroFill: Bool = false

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = player
        view.retroFill = retroFill
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.playerLayer.player = player
        uiView.retroFill = retroFill
    }
}

// MARK: - Video area view

struct VideoAreaView: View {
    let player: AVPlayer?
    let playbackState: PlaybackState
    let currentChannel: Channel?
    let currentItem: PlexMediaItem?
    var showChannelBug: Bool = true
    var retroMode: Bool = true

    /// The "TUNING" static only reveals after the load has stayed in `.loading` for ~0.75s,
    /// so fast starts (direct play / Apple-TV-4K remux) never flash it.
    @State private var showStatic = false

    var body: some View {
        ZStack {
            Color.black

            GeometryReader { geo in
                let available = geo.size
                let targetWidth = retroMode
                    ? min(available.width, available.height * (4.0 / 3.0))
                    : available.width

                ZStack {
                    Color(red: 0.02, green: 0.02, blue: 0.05)

                    switch playbackState {
                    case .idle:
                        idleOverlay
                    case .error(let message):
                        errorOverlay(message)
                    case .watershedHold:
                        watershedOverlay
                    case .loading:
                        // Black for the first ~0.75s; the tuning overlay below crossfades
                        // in only on a genuinely-slow start (transcode spin-up).
                        EmptyView()
                    case .playing:
                        if let player {
                            RawVideoPlayer(player: player, retroFill: retroMode)
                        }
                    }

                    // CH 299, LOCAL WEATHER: drawn by the app in the picture's place.
                    if currentChannel?.isWeather == true {
                        WeatherChannelView()
                    }

                    // CRT + VHS effects on top of video (retro mode only)
                    if retroMode {
                        CRTOverlayView()
                    }

                    // Tuning overlay — layered above so it can crossfade over the video as
                    // playback resolves, instead of the switch hard-swapping views.
                    if showStatic {
                        tuningOverlay
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.35), value: showStatic)
                .frame(width: targetWidth, height: available.height)
                .clipped()
                .position(
                    x: retroMode ? available.width - targetWidth / 2 : available.width / 2,
                    y: available.height / 2
                )
            }

            // Channel bug
            if showChannelBug, let channel = currentChannel, let item = currentItem {
                channelBug(channel: channel, item: item)
            }
        }
        .clipped()
        .task(id: playbackState) {
            // Reveal the static only if we stay in .loading past the threshold; the task is
            // auto-cancelled the instant playbackState changes (e.g. flips to .playing).
            if playbackState == .loading {
                try? await Task.sleep(nanoseconds: 750_000_000)
                if !Task.isCancelled { showStatic = true }
            } else {
                showStatic = false
            }
        }
    }

    // MARK: - State overlays

    private var idleOverlay: some View {
        VStack(spacing: 24) {
            Image("NostalgexLogo")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 400)
            Text("SELECT A CHANNEL")
                .font(.custom("DMMono-Medium", size: 28))
                .foregroundStyle(Color("BrandCyan"))
        }
    }

    /// Short "CH 42" tag shown during tuning, when a channel is known.
    private var channelLabel: String? {
        currentChannel.map { "CH \($0.number)" }
    }

    /// Retro users get the (now calmer) snow; users who turned retro mode off get a clean
    /// dim tuning card instead of an effect they opted out of.
    @ViewBuilder
    private var tuningOverlay: some View {
        if retroMode {
            StaticScreenView(channelLabel: channelLabel)
        } else {
            ZStack {
                Color.black
                Text(channelLabel.map { "TUNING · \($0)" } ?? "TUNING")
                    .font(.custom("DMMono-Medium", size: 24))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    private func errorOverlay(_ failure: PlaybackFailure) -> some View {
        PlaybackFailureCard(failure: failure, compact: true)
    }

    private var watershedOverlay: some View {
        WatershedCard(compact: true)
    }

    // MARK: - Channel bug (bottom-left info)

    private func channelBug(channel: Channel, item: PlexMediaItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Rectangle()
                        .fill(channel.color)
                        .frame(width: 40, height: 3)
                    Text("CH \(channel.number)")
                        .font(.custom("DMMono-Medium", size: 18))
                        .foregroundStyle(channel.color)
                    Text(channel.name)
                        .font(.custom("DMMono-Medium", size: 26))
                        .foregroundStyle(.white)
                    if item.isMusicVideo {
                        Text(item.title)
                            .font(.custom("DMMono-Medium", size: 22))
                            .foregroundStyle(.white.opacity(0.9))
                        if let artist = item.artist, !artist.isEmpty {
                            Text(artist)
                                .font(.custom("DMMono-Regular", size: 18))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        if let genres = item.musicGenreDisplay {
                            Text(genres)
                                .font(.custom("DMMono-Regular", size: 16))
                                .foregroundStyle(channel.color.opacity(0.8))
                        }
                    } else {
                        Text(item.title)
                            .font(.custom("DMMono-Regular", size: 20))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .padding(24)
                .background(
                    LinearGradient(
                        colors: [.black.opacity(0.75), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                Spacer()
            }
        }
    }
}

// MARK: - Loading dots animation

struct LoadingDotsView: View {
    let message: String
    @State private var dots = ""
    let timer = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()

    var body: some View {
        Text(message + dots)
            .font(.custom("DMMono-Medium", size: 28))
            .foregroundStyle(Color(hex: "#00C4FF"))
            .onReceive(timer) { _ in
                dots = dots.count >= 3 ? "" : dots + "."
            }
    }
}
