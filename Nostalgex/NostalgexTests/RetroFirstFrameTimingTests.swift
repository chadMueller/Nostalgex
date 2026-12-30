import XCTest
import AVFoundation
import UIKit
@testable import Nostalgex

/// #375: on a 4:3 to 16:9 channel change the frame keeps the 4:3 box until the new item's presentation size
/// arrives. This measures, with local files on the simulator, whether the size arrives before the new item's first
/// frame is ready to show (`AVPlayerLayer.isReadyForDisplay`). Skipped unless RETRO_CLIPS_DIR (TEST_RUNNER_ on the
/// command line) names a folder with c43.mp4, c169.mp4 and c169ana.mp4. A real server's HLS can order these
/// differently; this is the simulator's answer only.
@MainActor
final class RetroFirstFrameTimingTests: XCTestCase {

    private func clip(_ name: String) throws -> URL {
        guard let dir = ProcessInfo.processInfo.environment["RETRO_CLIPS_DIR"] else {
            throw XCTSkip("RETRO_CLIPS_DIR not set")
        }
        return URL(fileURLWithPath: dir).appendingPathComponent(name)
    }

    /// Spins the main run loop until `done` or `timeout`, checking every millisecond.
    private func spin(timeout: TimeInterval, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if done() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        return done()
    }

    func testTheNewSizeArrivesBeforeTheNewPictureIsReady() throws {
        let first = try clip("c43.mp4")
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first)
        let container = PlayerContainerView(frame: window.bounds)
        container.retroFill = true
        window.addSubview(container)
        defer { container.removeFromSuperview() }

        var worst = -Double.infinity
        for next in ["c169.mp4", "c169ana.mp4", "c43.mp4", "c169.mp4", "c169ana.mp4"] {
            // On a 4:3 picture first.
            let before = AVPlayer(playerItem: AVPlayerItem(url: first))
            before.isMuted = true
            container.playerLayer.player = before
            before.play()
            XCTAssertTrue(spin(timeout: 10) { container.playerLayer.isReadyForDisplay }, "the 4:3 clip never showed")

            // One AVPlayer per load, as installFreshPlayer does.
            let item = AVPlayerItem(url: try clip(next))
            let fresh = AVPlayer(playerItem: item)
            fresh.isMuted = true
            before.pause()
            let start = Date()
            container.playerLayer.player = fresh
            fresh.play()
            var sizeAt: Double?
            var readyAt: Double?
            _ = spin(timeout: 10) {
                let t = Date().timeIntervalSince(start) * 1000
                if sizeAt == nil, item.presentationSize.width > 0 { sizeAt = t }
                if readyAt == nil, container.playerLayer.isReadyForDisplay { readyAt = t }
                return sizeAt != nil && readyAt != nil
            }
            let s = try XCTUnwrap(sizeAt, "\(next): no presentation size")
            let r = try XCTUnwrap(readyAt, "\(next): never ready to show")
            print("RETRO first frames \(next): size \(String(format: "%.1f", s)) ms, ready \(String(format: "%.1f", r)) ms, \(item.presentationSize)")
            worst = max(worst, s - r)
            fresh.pause()
        }
        print("RETRO worst (size minus ready): \(String(format: "%.1f", worst)) ms")
    }
}
