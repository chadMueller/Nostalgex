import XCTest
import UIKit
@testable import Nostalgex

/// The seasonal invite above channel 1 reads in the guide's own type at every GUIDE TEXT SIZE (Chad, 2026-12-01:
/// "tis the season call out is huge"), and its headline and pill fit one line across the 1920 pt screen (1080p and
/// 4K are both 1920 pt wide), so it never has to drop the headline for the shipped seasons.
final class SeasonalInviteSizeTests: XCTestCase {

    private let screenWidth: CGFloat = 1920

    private func bundle(_ id: String, _ name: String) -> ChannelBundle {
        ChannelBundle(id: id, name: name, description: nil, channelIDs: [], activeMonths: [10])
    }

    func testTheInviteTextIsTheChannelNameSizeAtEveryStep() {
        for step in GuideTextSize.allCases {
            XCTAssertEqual(SeasonalInviteRow.textSize(step.metrics), step.metrics.name, "\(step)")
        }
        // DEFAULT is 20 pt, not the 29 and 25 the invite used to draw at.
        XCTAssertEqual(SeasonalInviteRow.textSize(GuideTextSize.normal.metrics), 20)
    }

    func testThePillFitsInsideOneGuideRowAtEveryStep() throws {
        for step in GuideTextSize.allCases {
            let m = step.metrics
            let font = try XCTUnwrap(UIFont(name: "DMMono-Medium", size: SeasonalInviteRow.textSize(m)))
            let pill = font.lineHeight + 2 * SeasonalInviteRow.pillVerticalPadding(m)
            // The outline is inset 2 pt and up to 4 pt wide when focused.
            XCTAssertLessThanOrEqual(pill, m.rowHeight - 8, "\(step): pill \(pill) in a \(m.rowHeight) row")
        }
    }

    func testHeadlineAndPillFitOneLineForEveryShippedSeason() throws {
        let november = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 20))!
        let december = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 5))!
        let october = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 10, day: 5))!
        let cases: [(ChannelBundle, Date)] = [
            (bundle("tis-the-season", "TIS THE SEASON"), november),
            (bundle("tis-the-season", "TIS THE SEASON"), december),
            (bundle("seasonal", "SCREAM"), october),
        ]
        for step in GuideTextSize.allCases {
            let m = step.metrics
            let font = try XCTUnwrap(UIFont(name: "DMMono-Medium", size: SeasonalInviteRow.textSize(m)))
            func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
            for (b, date) in cases {
                let headline = SeasonalPrompt.headline(for: b, now: date)
                let pill = width(SeasonalInviteRow.callToAction(for: b)) + 2 * SeasonalInviteRow.pillHorizontalPadding(m)
                let line = 20 + width(headline) + 14 + pill + 20
                XCTAssertLessThan(line, screenWidth, "\(step) \(b.id): \(headline) needs \(line) pt")
            }
        }
    }
}
