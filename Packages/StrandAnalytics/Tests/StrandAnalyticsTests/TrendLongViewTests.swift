import XCTest
@testable import StrandAnalytics

final class TrendLongViewTests: XCTestCase {
    func testGranularityFollowsTheSpan() {
        XCTAssertEqual(TrendLongView.granularity(spanDays: 30), .day)
        XCTAssertEqual(TrendLongView.granularity(spanDays: 89), .day)
        XCTAssertEqual(TrendLongView.granularity(spanDays: 90), .week)
        XCTAssertEqual(TrendLongView.granularity(spanDays: 730), .week)
        XCTAssertEqual(TrendLongView.granularity(spanDays: 731), .month)
    }

    func testWeeklyMeansStartOnTheChosenWeekday() {
        // 2026-12-07 is a Monday, 2026-12-06 a Sunday.
        let pts = [("2026-12-06", 10.0), ("2026-12-07", 20.0), ("2026-12-08", 40.0)].map { (day: $0.0, value: $0.1) }
        let monday = TrendLongView.buckets(pts, granularity: .week, firstWeekday: 2)
        XCTAssertEqual(monday, [.init(day: "2026-12-06", value: 10, count: 1), .init(day: "2026-12-07", value: 30, count: 2)])
        let sunday = TrendLongView.buckets(pts, granularity: .week, firstWeekday: 1)
        XCTAssertEqual(sunday, [.init(day: "2026-12-06", value: 70.0 / 3, count: 3)])
    }

    func testMonthlyMeansAreDatedAtTheFirstReading() {
        let pts = [("2025-01-31", 50.0), ("2025-01-03", 70.0), ("2025-02-01", 10.0), ("garbage", 99.0)]
            .map { (day: $0.0, value: $0.1) }
        XCTAssertEqual(TrendLongView.buckets(pts, granularity: .month),
                       [.init(day: "2025-01-03", value: 60, count: 2), .init(day: "2025-02-01", value: 10, count: 1)])
    }

    func testLineOverThreeYearsDrawsMonths() {
        let pts = (0..<1100).map { (day: TrendLongView.dayKey(epoch: TrendLongView.epochDay("2024-01-01")! + $0), value: 1.0) }
        let line = TrendLongView.line(pts, today: pts.last!.day)
        XCTAssertEqual(line.granularity, .month)
        XCTAssertEqual(line.buckets.count, 37)
        XCTAssertEqual(TrendLongView.line(Array(pts.suffix(40)), today: pts.last!.day).granularity, .day)
        // A range's own length decides when it is given: a quarter with five weeks of data still draws weeks.
        XCTAssertEqual(TrendLongView.line(Array(pts.suffix(40)), today: pts.last!.day, spanDays: 90).granularity, .week)
        XCTAssertEqual(TrendLongView.line(pts, today: pts.last!.day, spanDays: 730).granularity, .week)
    }

    func testTwoYearsOnlyWhenTheHistoryReachesPastAYear() {
        XCTAssertFalse(TrendLongView.offersTwoYears(earliestDay: "2026-01-01", today: "2026-12-18"))
        XCTAssertTrue(TrendLongView.offersTwoYears(earliestDay: "2025-12-01", today: "2026-12-18"))
        XCTAssertFalse(TrendLongView.offersTwoYears(earliestDay: nil, today: "2026-12-18"))
    }

    func testJumpLandsOnTheWeekHoldingTheDay() {
        // Today Friday 2026-12-18; Monday weeks.
        XCTAssertEqual(TrendLongView.weekOffset(to: "2026-12-14", today: "2026-12-18", firstWeekday: 2), 0)
        XCTAssertEqual(TrendLongView.weekOffset(to: "2026-12-13", today: "2026-12-18", firstWeekday: 2), -1)
        XCTAssertEqual(TrendLongView.weekOffset(to: "2026-12-13", today: "2026-12-18", firstWeekday: 1), 0)
        XCTAssertEqual(TrendLongView.weekOffset(to: "2025-12-18", today: "2026-12-18", firstWeekday: 2), -52)
        // Never past this week, never before the first week held.
        XCTAssertEqual(TrendLongView.weekOffset(to: "2027-01-10", today: "2026-12-18", firstWeekday: 2), 0)
        XCTAssertEqual(TrendLongView.weekOffset(to: "2020-01-01", today: "2026-12-18", firstWeekday: 2,
                                                earliestDay: "2026-12-01"), -2)
    }

    func testDayKeysRoundTrip() {
        for key in ["1970-01-01", "2000-02-29", "2024-12-31", "2026-03-01"] {
            XCTAssertEqual(TrendLongView.dayKey(epoch: TrendLongView.epochDay(key)!), key)
        }
        XCTAssertEqual(TrendLongView.epochDay("1970-01-02"), 1)
        XCTAssertNil(TrendLongView.epochDay("2026-13-01"))
    }
}
