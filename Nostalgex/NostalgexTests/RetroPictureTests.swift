import XCTest
import CoreGraphics
import AVFoundation
import UIKit
@testable import Nostalgex

/// I-118: retro mode fills its frame from the picture's presentation size and scales it 3% past the frame, so a
/// file's edge rows and columns never reach the screen. The crop is the same shape for every file of one shape.
@MainActor
final class RetroPictureTests: XCTestCase {

    private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    private func assertCentred(_ r: CGRect, in b: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.midX, b.midX, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(r.midY, b.midY, accuracy: 0.001, file: file, line: line)
    }

    func testTheOverscanIsThreePercent() {
        XCTAssertEqual(RetroPicture.overscan, 0.03, accuracy: 0.0001)
    }

    func testA16By9PictureOverscansTheScreenOnEveryEdge() {
        let r = RetroPicture.fillFrame(presentationSize: CGSize(width: 3840, height: 2160), in: screen, overscan: 0.03)
        XCTAssertEqual(r.width, 1920 * 1.03, accuracy: 0.001)
        XCTAssertEqual(r.height, 1080 * 1.03, accuracy: 0.001)
        assertCentred(r, in: screen)
        // 16.2 pt of picture off the top and bottom, 28.8 off each side.
        XCTAssertEqual(-r.minY, 16.2, accuracy: 0.001)
        XCTAssertEqual(-r.minX, 28.8, accuracy: 0.001)
    }

    func testAScopeFilmFillsTheHeightAndCropsItsSides() {
        // 3840 x 1600 (2.4:1): the height decides, then 3% more.
        let r = RetroPicture.fillFrame(presentationSize: CGSize(width: 3840, height: 1600), in: screen, overscan: 0.03)
        XCTAssertEqual(r.height, 1080 * 1.03, accuracy: 0.001)
        XCTAssertEqual(r.width, 3840 * (1080.0 / 1600.0) * 1.03, accuracy: 0.001)
        XCTAssertLessThan(r.minY, 0)
        assertCentred(r, in: screen)
    }

    func testA4By3ShowFillsTheWidthAndCropsTopAndBottom() {
        let r = RetroPicture.fillFrame(presentationSize: CGSize(width: 640, height: 480), in: screen, overscan: 0.03)
        XCTAssertEqual(r.width, 1920 * 1.03, accuracy: 0.001)
        XCTAssertEqual(r.height, 1440 * 1.03, accuracy: 0.001)
        assertCentred(r, in: screen)
    }

    func testTheSameShapeGivesTheSameCropWhateverTheResolution() {
        let uhd = RetroPicture.fillFrame(presentationSize: CGSize(width: 3840, height: 1920), in: screen, overscan: 0.03)
        let hd = RetroPicture.fillFrame(presentationSize: CGSize(width: 1920, height: 960), in: screen, overscan: 0.03)
        XCTAssertEqual(uhd.width, hd.width, accuracy: 0.001)
        XCTAssertEqual(uhd.height, hd.height, accuracy: 0.001)
    }

    func testTheGuidesFourByThreeBoxGetsTheSameOverscan() {
        let box = CGRect(x: 0, y: 0, width: 740, height: 555)
        let r = RetroPicture.fillFrame(presentationSize: CGSize(width: 1920, height: 1080), in: box, overscan: 0.03)
        XCTAssertEqual(r.height, 555 * 1.03, accuracy: 0.001)
        XCTAssertEqual(r.width, 555 * 16.0 / 9.0 * 1.03, accuracy: 0.001)
        assertCentred(r, in: box)
    }

    func testNoPresentationSizeYetStillCoversTheFrame() {
        let r = RetroPicture.fillFrame(presentationSize: .zero, in: screen, overscan: 0.03)
        XCTAssertEqual(r.width, 1920 * 1.03, accuracy: 0.001)
        XCTAssertEqual(r.height, 1080 * 1.03, accuracy: 0.001)
        XCTAssertEqual(RetroPicture.fillFrame(presentationSize: CGSize(width: 1920, height: 1080), in: .zero, overscan: 0.03), .zero)
    }

    func testNoOverscanIsAPlainFill() {
        let r = RetroPicture.fillFrame(presentationSize: CGSize(width: 1920, height: 1080), in: screen, overscan: 0)
        XCTAssertEqual(r, screen)
    }

    /// The layer stays the size of its frame, so AVPlayerLayer still lays subtitles out against the screen, and the
    /// overscan is a transform on it.
    func testTheContainerScalesAScreenSizedLayerInRetroAndLeavesItAloneOff() {
        let view = PlayerContainerView(frame: screen)
        view.retroFill = true
        view.layoutIfNeeded()
        XCTAssertTrue(view.clipsToBounds)
        XCTAssertEqual(view.playerLayer.bounds.size, screen.size)
        XCTAssertEqual(view.playerLayer.position, CGPoint(x: 960, y: 540))
        XCTAssertEqual(view.playerLayer.videoGravity, .resizeAspectFill)
        XCTAssertEqual(view.playerLayer.affineTransform().a, 1.03, accuracy: 0.0001)
        XCTAssertEqual(view.playerLayer.affineTransform().d, 1.03, accuracy: 0.0001)
        XCTAssertEqual(view.playerLayer.frame.minY, -16.2, accuracy: 0.001)

        view.retroFill = false
        view.layoutIfNeeded()
        XCTAssertEqual(view.playerLayer.videoGravity, .resizeAspect)
        XCTAssertTrue(view.playerLayer.affineTransform().isIdentity)
        XCTAssertEqual(view.playerLayer.frame, screen)
    }
}
