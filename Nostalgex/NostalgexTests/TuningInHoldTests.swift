import XCTest
@testable import Nostalgex

/// The TUNING IN card's minimum hold: it fills only the time the card has not been up yet.
final class TuningInHoldTests: XCTestCase {
    private let shown = Date(timeIntervalSinceReferenceDate: 1_000)

    func testAFastLoadHoldsTheCardForTheRestOfTheMinimum() {
        XCTAssertEqual(TuningInHold.remaining(shownAt: shown, now: shown.addingTimeInterval(0.4), minimum: 3), 2.6, accuracy: 0.0001)
    }

    func testALoadLongerThanTheMinimumAddsNothing() {
        XCTAssertEqual(TuningInHold.remaining(shownAt: shown, now: shown.addingTimeInterval(3), minimum: 3), 0)
        XCTAssertEqual(TuningInHold.remaining(shownAt: shown, now: shown.addingTimeInterval(8.5), minimum: 3), 0)
    }

    func testNoCardShownMeansNoHold() {
        XCTAssertEqual(TuningInHold.remaining(shownAt: nil, now: shown, minimum: 3), 0)
    }

    func testTheHoldNeverExceedsTheMinimum() {
        // The clock stepped back after the card showed.
        XCTAssertEqual(TuningInHold.remaining(shownAt: shown, now: shown.addingTimeInterval(-10), minimum: 3), 3)
    }

    func testTheShippedMinimumIsThreeSeconds() {
        XCTAssertEqual(TuningInHold.minimum, 3)
    }
}
