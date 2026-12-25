import XCTest
import StrandCore
@testable import Strand

/// The two figures the window works out itself: the rests of a workout and the minute of a picked time.
@MainActor
final class JournalMomentSheetTests: XCTestCase {
    func testRestsAreTheGapsBetweenTheParts() {
        func part(_ from: Int, _ to: Int) -> JournalMoment.WorkoutAsk.Part { .init(startTs: from * 60, endTs: to * 60) }
        XCTAssertNil(JournalMomentSheet.rests([part(0, 40)]))
        XCTAssertEqual(JournalMomentSheet.rests([part(0, 19), part(36, 58), part(79, 99)]),
                       String(localized: "\(2) rests, \(JournalMomentSheet.duration(38 * 60))"))
    }

    func testASmallHourAfterMidnightBelongsToTheEndOfTheJournalDay() throws {
        let midnight = try XCTUnwrap(StoreReader.localDay(fromKey: "2026-12-26"))
        let now = midnight.addingTimeInterval(40 * 60)
        XCTAssertEqual(JournalMomentSheet.minute(of: midnight.addingTimeInterval(20 * 60), day: "2026-12-25", now: now), 1_460)
        XCTAssertEqual(JournalMomentSheet.minute(of: midnight.addingTimeInterval(9 * 3_600), day: "2026-12-25", now: now), 540)
        XCTAssertEqual(JournalMomentSheet.minute(of: now, day: "2026-12-26", now: now), 40)
    }
}
