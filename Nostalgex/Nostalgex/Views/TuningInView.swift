import SwiftUI
import Combine

/// The launch's wait, dressed as a TV warming up and tuning in: the picture opens from a line, faint snow, and the
/// channel the app is about to land on (`AppState.tuningInChannel`), with a signal meter locking while the saved guide
/// is read and the grid is built. Shown in place of the plain logo splash only when that channel is known; a very first
/// launch, or one with OPEN ON LAST CHANNEL off, keeps the logo.
///
/// Deliberately light on the render loop: the snow is coarse and slow, because the main thread is also restoring the
/// guide underneath it, and on an Apple TV HD every frame it draws is time the restore does not get.
struct TuningInView: View {
    let label: AppState.TuningInLabel

    @State private var warmedUp = false
    @State private var flash = true
    @State private var seed: UInt64 = 0
    @State private var bars = 1
    private let snowTimer = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()
    private let meterTimer = Timer.publish(every: 0.28, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ZStack {
                snow
                    .opacity(0.13)
                scanlines
                    .opacity(0.35)
                content
            }
            // The picture opens from a bright line across the middle, the way a CRT warms up.
            .scaleEffect(x: 1, y: warmedUp ? 1 : 0.006, anchor: .center)
            .overlay {
                Color.white
                    .opacity(flash ? 0.55 : 0)
                    .scaleEffect(x: 1, y: warmedUp ? 1 : 0.006, anchor: .center)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea()
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.32)) { warmedUp = true }
            withAnimation(.easeOut(duration: 0.6).delay(0.18)) { flash = false }
        }
        .onReceive(snowTimer) { _ in seed &+= 1 }
        .onReceive(meterTimer) { _ in bars = bars >= 5 ? 2 : bars + 1 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tuning in to channel \(label.number), \(label.name)")
        .accessibilityIdentifier("loading.tuningIn")
    }

    private var content: some View {
        ZStack {
            channelCard
            VStack {
                Spacer()
                Image("NostalgexLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 30)
                    .opacity(0.55)
                    .padding(.bottom, 80)
            }
        }
    }

    private var channelCard: some View {
        VStack(spacing: 22) {
            Text("TUNING IN")
                .font(.custom("DMMono-Medium", size: 24))
                .tracking(10)
                .foregroundStyle(.white.opacity(0.5))

            Text("CH \(String(format: "%02d", label.number))")
                .font(.custom("DMMono-Medium", size: 150))
                .foregroundStyle(Color("BrandCyan"))
                .shadow(color: Color("BrandCyan").opacity(0.55), radius: 18)
                .shadow(color: Color("BrandCyan").opacity(0.25), radius: 40)
                .lineLimit(1)
                .minimumScaleFactor(0.5)

            Text(label.name.uppercased())
                .font(.custom("DMMono-Medium", size: 48))
                .tracking(4)
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: 1300)

            signalMeter
                .padding(.top, 26)
        }
    }

    /// Five bars locking on, the tuner's "signal": it loops while the wait lasts, so it never claims progress it
    /// cannot measure.
    private var signalMeter: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color("BrandCyan").opacity(i < bars ? 0.9 : 0.15))
                    .frame(width: 14, height: CGFloat(14 + i * 9))
            }
        }
        .animation(.easeOut(duration: 0.15), value: bars)
    }

    private var snow: some View {
        Canvas { context, size in
            let block: CGFloat = 10
            let cols = Int(size.width / block) + 1
            let rows = Int(size.height / block) + 1
            var rng = seed
            for row in 0..<rows {
                for col in 0..<cols {
                    rng = rng &* 6364136223846793005 &+ 1442695040888963407
                    let v = Double((rng >> 33) % 256) / 255.0
                    context.fill(Path(CGRect(x: CGFloat(col) * block, y: CGFloat(row) * block, width: block, height: block)),
                                 with: .color(white: v))
                }
            }
        }
    }

    private var scanlines: some View {
        Canvas { context, size in
            var y: CGFloat = 0
            while y < size.height {
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 2)), with: .color(.black))
                y += 5
            }
        }
    }
}
