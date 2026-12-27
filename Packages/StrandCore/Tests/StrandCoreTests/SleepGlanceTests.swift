import XCTest
@testable import StrandCore

/// Last night against the usual and the week behind it, as the Last night and the Sleep duration cards show them.
final class SleepGlanceTests: XCTestCase {
    private func days(_ minutes: [Double?], endingOn last: String = "2026-12-22") -> [(day: String, asleepMin: Double?)] {
        minutes.enumerated().map { i, m in
            (JournalDayProgress.shift(last, by: i - minutes.count + 1)!, m)
        }
    }

    func testTheDifferenceIsCountedInPrintedMinutes() {
        // Usual 439.4 prints as 7 h 19, the night as 8 h 11: 52 minutes, whatever the fractions say.
        let g = SleepGlance.make(asleepMinutes: 491, wakeDay: "2026-12-23", days: days(Array(repeating: 439.4, count: 12)),
                                 today: "2026-12-23")
        XCTAssertEqual(g.usualMinutes, 439)
        XCTAssertEqual(g.deltaMinutes, 52)
        XCTAssertFalse(g.isUsual)
    }

    func testTheUsualIsTheSleepPagesOwn() {
        let rows = days([400, nil, 430, 470, 0, 455, 500, 380])
        let g = SleepGlance.make(asleepMinutes: 420, wakeDay: "2026-12-22", days: rows, today: "2026-12-22")
        let page = NightSummaryFacts.typicalAsleepMin(rows.map { .init(asleepMin: $0.asleepMin, deepMin: nil, remMin: nil) })
        XCTAssertEqual(g.usualMinutes, page.map { Int($0.rounded()) })
        XCTAssertEqual(g.isUsual, true)
    }

    func testTooFewNightsNameNoUsual() {
        let g = SleepGlance.make(asleepMinutes: 420, wakeDay: "2026-12-22", days: days([400, 410, 420, 430]), today: "2026-12-22")
        XCTAssertNil(g.usualMinutes)
        XCTAssertNil(g.deltaMinutes)
        XCTAssertFalse(g.isUsual)
        XCTAssertEqual(g.averageMinutes, 413)
    }

    func testTheWeekEndsTodayAndKeepsItsGaps() {
        let g = SleepGlance.make(asleepMinutes: 480, wakeDay: "2026-12-23", days: days([420, nil, 440, 460]), today: "2026-12-23")
        XCTAssertEqual(g.week.map(\.day).first, "2026-12-17")
        XCTAssertEqual(g.week.map(\.minutes), [nil, nil, 420, nil, 440, 460, 480])
        XCTAssertEqual(g.averageMinutes, 450)
    }

    func testTheShownNightStandsInForItsStoredTotal() {
        let g = SleepGlance.make(asleepMinutes: 471, wakeDay: "2026-12-22", days: days([430, 440, 450]), today: "2026-12-22")
        XCTAssertEqual(g.week.last?.minutes, 471)
    }

    func testWithoutANightTheWeekStillStands() {
        let g = SleepGlance.make(asleepMinutes: nil, wakeDay: nil, days: days([430, 440, 450, 460, 470]), today: "2026-12-22")
        XCTAssertNil(g.deltaMinutes)
        XCTAssertEqual(g.averageMinutes, 450)
        let empty = SleepGlance.make(asleepMinutes: nil, wakeDay: nil, days: [], today: "2026-12-22")
        XCTAssertNil(empty.averageMinutes)
        XCTAssertEqual(empty.week.count, 7)
    }
}
