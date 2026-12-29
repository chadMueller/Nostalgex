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

    // MARK: #375: full screen keeps a narrow picture's shape

    func testA4By3ShowInFullScreenKeepsItsShapeBetweenBars() {
        let box = RetroPicture.fullScreenBox(presentationSize: CGSize(width: 640, height: 480), in: screen)
        XCTAssertEqual(box, CGRect(x: 240, y: 0, width: 1440, height: 1080))
        // The overscan fills and clips inside that frame: 16.2 pt off the top and bottom, 21.6 off each side.
        let picture = RetroPicture.fillFrame(presentationSize: CGSize(width: 640, height: 480), in: box, overscan: 0.03)
        XCTAssertEqual(picture.height, 1080 * 1.03, accuracy: 0.001)
        XCTAssertEqual(picture.width, 1440 * 1.03, accuracy: 0.001)
        assertCentred(picture, in: box)
    }

    func testAnAnamorphicDVDIsShapedByItsPresentationSize() {
        // 720 x 480 coded either way; a 4:3 DVD presents at 640 x 480, a 16:9 one at 853 x 480.
        XCTAssertEqual(RetroPicture.fullScreenBox(presentationSize: CGSize(width: 640, height: 480), in: screen).width, 1440)
        XCTAssertEqual(RetroPicture.fullScreenBox(presentationSize: CGSize(width: 853, height: 480), in: screen), screen)
    }

    func testSixteenByNineAndWiderStillFillTheScreen() {
        for size in [CGSize(width: 3840, height: 2160), CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 1600),
                     CGSize(width: 1916, height: 1080), CGSize(width: 1280, height: 724)] {
            XCTAssertEqual(RetroPicture.fullScreenBox(presentationSize: size, in: screen), screen, "\(size)")
        }
    }

    func testOtherNarrowShapesKeepTheirShapeToo() {
        // 1.66:1 (European widescreen) and 1.37:1 (Academy): narrower than the screen by more than 2%.
        XCTAssertEqual(RetroPicture.fullScreenBox(presentationSize: CGSize(width: 1000, height: 602), in: screen).width, 1794)
        XCTAssertEqual(RetroPicture.fullScreenBox(presentationSize: CGSize(width: 1480, height: 1080), in: screen).width, 1480)
    }

    func testNoPresentationSizeYetIsTheWholeScreen() {
        XCTAssertEqual(RetroPicture.fullScreenBox(presentationSize: .zero, in: screen), screen)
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
