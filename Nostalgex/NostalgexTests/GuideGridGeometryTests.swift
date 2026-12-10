import XCTest
@testable import Nostalgex

/// The guide's header ticks, programme cells and now line come from one geometry, so they agree. On 1.0.35 they did
/// not: measured on the simulator, ticks every 409 pt from 352, cells every 395 pt from 376.5, and the now line 38 pt
/// (about 3 minutes) left of the cells, with or without the package stripe.
final class GuideGridGeometryTests: XCTestCase {
    private let grid = GuideGridGeometry(width: 1920)

    func testTheWindowFillsTheScreenRightOfTheChannelColumn() {
        XCTAssertEqual(grid.programsX, 376.5)
        XCTAssertEqual(grid.programsX + grid.programsWidth, 1920)
        XCTAssertEqual(grid.x(secondsIntoWindow: GuideGridGeometry.windowSeconds), 1920)
    }

    /// Each tick is where a cell starting on that half hour starts (`ProgramRowLayout` fractions times the programmes'
    /// width, from `programsX`), and the now line at a time is where a cell starting then starts.
    func testTicksCellsAndTheNowLineAgree() {
        let windowStart = Date(timeIntervalSince1970: 1_800_000_000)
        for half in 0..<4 {
            let start = windowStart.addingTimeInterval(TimeInterval(half) * 1800)
            let segments = ProgramRowLayout.segments(
                intervals: [(start, start.addingTimeInterval(1800))],
                windowStart: windowStart, windowDuration: GuideGridGeometry.windowSeconds)
            var cellX = grid.programsX   // what EPGRow draws: the gaps before the block, then the block
            for segment in segments {
                guard case .gap(let fraction) = segment else { break }
                cellX += fraction * grid.programsWidth
            }
            XCTAssertEqual(grid.tickX(half), cellX, accuracy: 0.001, "tick \(half)")
            XCTAssertEqual(grid.x(secondsIntoWindow: TimeInterval(half) * 1800), cellX, accuracy: 0.001, "now line at tick \(half)")
        }
        // A show that started two minutes ago: the now line is two minutes right of its cell's left edge.
        XCTAssertEqual(grid.x(secondsIntoWindow: 1320) - grid.x(secondsIntoWindow: 1200), grid.programsWidth / 60, accuracy: 0.001)
    }
}
