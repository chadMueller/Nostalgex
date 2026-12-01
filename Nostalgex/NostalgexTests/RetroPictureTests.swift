import XCTest
import AVFoundation
@testable import Nostalgex

/// I-118: retro mode crops the picture only in the guide's 4:3 box. Full screen keeps the whole
/// picture with retro on or off, so a file's shape can't change what the screen's edges show.
final class RetroPictureTests: XCTestCase {

    func testFullScreenKeepsTheWholePicture() {
        XCTAssertEqual(RetroPicture.fullScreenGravity, .resizeAspect)
    }

    func testTheGuideBoxIsFilledOnlyInRetroMode() {
        XCTAssertEqual(RetroPicture.boxGravity(retroMode: true), .resizeAspectFill)
        XCTAssertEqual(RetroPicture.boxGravity(retroMode: false), .resizeAspect)
    }
}
