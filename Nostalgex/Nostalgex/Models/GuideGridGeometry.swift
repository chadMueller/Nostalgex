import CoreGraphics
import Foundation

/// Where the guide grid's columns sit across the screen: one place for the header's time ticks, the programme cells
/// and the now line, so the three always agree.
///
/// Up to 1.0.35 they did not. The header was 68 pt wider than the screen (its paddings sat outside its frames), which
/// made the whole guide 1988 pt wide; the rows were centred in that, 31.5 pt right of the header, while the now line
/// was placed from a flat 340 pt column. Measured on the simulator: the 30 minute ticks every 409 pt from 352, the
/// cells every 395 pt from 376.5, the now line 38 pt (about 3 minutes) left of the cells. A show that had just started
/// looked as if it had not. The package stripe had nothing to do with it: the numbers were the same without it.
struct GuideGridGeometry: Equatable {
    /// The slot at the left of every row that the package stripe sits in (`GuideStripes.stripeWidth` and a gap). It is
    /// there with or without stripes, so the grid never moves when a package is switched on or off.
    static let stripeSlot: CGFloat = 31.5
    /// The channel column with its accent bar (4 pt, 8 on the live and the focused row, which take it from the column).
    static let channelColumn: CGFloat = 344
    /// The rule between the channel column and the programmes.
    static let divider: CGFloat = 1
    /// The guide shows two hours.
    static let windowSeconds: TimeInterval = 7200

    /// The guide's width: the screen's.
    let width: CGFloat

    /// The programmes' left edge: the window's start.
    var programsX: CGFloat { Self.stripeSlot + Self.channelColumn + Self.divider }
    /// The programmes run to the screen's right edge, so the whole window is on screen.
    var programsWidth: CGFloat { max(width - programsX, 0) }
    /// One header slot: half an hour.
    var halfHourWidth: CGFloat { programsWidth / 4 }

    /// Where the time `seconds` after the window's start is. The cells, the header ticks and the now line all ask here.
    func x(secondsIntoWindow seconds: TimeInterval) -> CGFloat {
        programsX + CGFloat(seconds / Self.windowSeconds) * programsWidth
    }

    /// The header's tick for half hour `index` (0 is the window's start).
    func tickX(_ index: Int) -> CGFloat {
        x(secondsIntoWindow: TimeInterval(index) * 1800)
    }

    /// The channel column's width on a row whose accent bar is `accentWidth` wide: the bar comes out of the column, so
    /// every row's programmes start at `programsX`.
    static func channelColumnWidth(accentWidth: CGFloat) -> CGFloat {
        channelColumn - accentWidth
    }
}
