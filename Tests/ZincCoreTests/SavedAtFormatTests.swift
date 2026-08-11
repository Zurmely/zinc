import Foundation
import XCTest
@testable import ZincCore

final class SavedAtFormatTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    func testUnderOneMinuteIsNow() {
        XCTAssertEqual(SavedAtFormat.string(for: now, relativeTo: now), "now")
        XCTAssertEqual(
            SavedAtFormat.string(for: now.addingTimeInterval(-59), relativeTo: now),
            "now"
        )
    }

    func testFutureDatesClampToNow() {
        XCTAssertEqual(
            SavedAtFormat.string(for: now.addingTimeInterval(120), relativeTo: now),
            "now"
        )
    }

    func testMinutesHoursAndDaysUseRelativeFormatter() {
        let fiveMinutes = SavedAtFormat.string(
            for: now.addingTimeInterval(-5 * 60),
            relativeTo: now
        )
        let threeHours = SavedAtFormat.string(
            for: now.addingTimeInterval(-3 * 60 * 60),
            relativeTo: now
        )
        let twoDays = SavedAtFormat.string(
            for: now.addingTimeInterval(-2 * 24 * 60 * 60),
            relativeTo: now
        )

        XCTAssertNotEqual(fiveMinutes, "now")
        XCTAssertFalse(fiveMinutes.isEmpty)
        XCTAssertNotEqual(threeHours, "now")
        XCTAssertFalse(threeHours.isEmpty)
        XCTAssertNotEqual(twoDays, "now")
        XCTAssertFalse(twoDays.isEmpty)

        // Relative strings should differ across the unit boundaries.
        XCTAssertNotEqual(fiveMinutes, threeHours)
        XCTAssertNotEqual(threeHours, twoDays)
    }

    func testMonthOrOlderUsesAbsoluteAbbreviatedDate() {
        let old = now.addingTimeInterval(-31 * 24 * 60 * 60)
        let result = SavedAtFormat.string(for: old, relativeTo: now)
        let expected = old.formatted(date: .abbreviated, time: .omitted)
        XCTAssertEqual(result, expected)
        XCTAssertNotEqual(result, "now")
    }

    func testJustUnderMonthThresholdStaysRelative() {
        let almostMonth = now.addingTimeInterval(-29 * 24 * 60 * 60)
        let result = SavedAtFormat.string(for: almostMonth, relativeTo: now)
        let absolute = almostMonth.formatted(date: .abbreviated, time: .omitted)
        XCTAssertNotEqual(result, absolute)
        XCTAssertNotEqual(result, "now")
    }
}
