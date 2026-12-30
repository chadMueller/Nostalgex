import XCTest
import AVFoundation
import Combine
@testable import Nostalgex

/// #375: full screen retro's frame follows the picture's presentation size, and keeps the last one while a new
/// item (or a new player, one per load) has none yet, so a channel change never flashes the picture filled first.
@MainActor
final class PicturePresentationSizeTests: XCTestCase {

    private let fourByThree = CGSize(width: 640, height: 480)
    private let sixteenByNine = CGSize(width: 1920, height: 1080)

    private func settle() async { for _ in 0..<5 { await Task.yield(); try? await Task.sleep(for: .milliseconds(20)) } }

    func testZeroBeforeAnySizeAndZeroNeverReplacesASize() {
        let picture = PicturePresentationSize()
        picture.take(.zero)
        XCTAssertEqual(picture.size, .zero, "nothing seen yet: the whole screen")
        picture.take(fourByThree)
        XCTAssertEqual(picture.size, fourByThree)
        picture.take(.zero)
        XCTAssertEqual(picture.size, fourByThree, "an item still loading keeps the last shape")
        picture.take(CGSize(width: 640, height: 0))
        XCTAssertEqual(picture.size, fourByThree)
        picture.take(sixteenByNine)
        XCTAssertEqual(picture.size, sixteenByNine)
    }

    func testTheSizesArriveOnTheMainQueueAndZeroIsIgnored() async {
        let picture = PicturePresentationSize()
        let sizes = PassthroughSubject<CGSize, Never>()
        picture.follow(sizes: sizes.eraseToAnyPublisher())
        sizes.send(fourByThree)
        await settle()
        XCTAssertEqual(picture.size, fourByThree)
        sizes.send(.zero)
        await settle()
        XCTAssertEqual(picture.size, fourByThree)
    }

    /// One AVPlayer per load: following the next player, whose item has no size yet, keeps the last shape, and the
    /// old player's sizes stop counting.
    func testANewPlayerKeepsTheLastSizeUntilItsOwnArrives() async {
        let picture = PicturePresentationSize()
        let old = PassthroughSubject<CGSize, Never>()
        picture.follow(sizes: old.eraseToAnyPublisher())
        old.send(fourByThree)
        await settle()

        let player = AVPlayer()   // no item: a size of zero
        picture.follow(player)
        await settle()
        XCTAssertEqual(picture.size, fourByThree, "the next player has no size yet")
        old.send(sixteenByNine)
        await settle()
        XCTAssertEqual(picture.size, fourByThree, "the old player's sizes no longer count")

        picture.follow(player)   // the same player again: nothing changes
        XCTAssertEqual(picture.size, fourByThree)
    }
}
