import XCTest
import WhoopStore
@testable import NoopCore

/// The first hours (package E, 2026-12-17): the first week counts from the day setup finished, so an import of
/// older data keeps the line instead of ending it, the line is there before the first day row exists, and the strap's
/// history download says how far it is.
final class FirstWeekLineStartTests: XCTestCase {

    private func day(_ key: String, hrv: Double? = nil, recovery: Double? = nil) -> DailyMetric {
        DailyMetric(day: key, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: hrv, recovery: recovery, strain: nil,
                    exerciseCount: 0, steps: nil)
    }

    func testTheStampShowsTheLineBeforeAnyDayExists() {
        XCTAssertNil(FirstWeekLine.state(days: [], todayKey: "2026-12-17"), "no stamp and no data: nothing to say")
        XCTAssertEqual(FirstWeekLine.state(days: [], todayKey: "2026-12-17", startDay: "2026-12-17"),
                       .waitingForFirstNight)
    }

    func testAnImportOfOlderDaysNoLongerEndsTheFirstWeek() {
        // A year-old WHOOP export with too few nights to set a baseline, imported on the second day.
        let imported = [day("2025-12-01", hrv: 55)]
        let own = [day("2026-12-17", hrv: 60), day("2026-12-18", hrv: 61)]
        XCTAssertNil(FirstWeekLine.state(days: imported + own, todayKey: "2026-12-18"),
                     "without the stamp the oldest import starts the week, which is long over")
        XCTAssertEqual(FirstWeekLine.state(days: imported + own, todayKey: "2026-12-18", startDay: "2026-12-17"),
                       .learning(day: 2))
    }

    func testEarlierNightsWithABaselineSayChargeAlreadyKnowsTheWearer() {
        let imported = (1...20).map { day(String(format: "2026-11-%02d", $0), hrv: 60, recovery: 70) }
        let own = [day("2026-12-17", hrv: 60)]
        XCTAssertNil(FirstWeekLine.state(days: imported + own, todayKey: "2026-12-17", startDay: "2026-12-17"),
                     "a baseline from earlier nights is not a first week with the strap")
    }

    func testTheDownloadGoesFirstInTheFirstWeekOnly() {
        XCTAssertEqual(FirstWeekLine.state(days: [], todayKey: "2026-12-17", startDay: "2026-12-17", loading: .some(40)),
                       .loadingHistory(percent: 40))
        XCTAssertEqual(FirstWeekLine.state(days: [], todayKey: "2026-12-17", startDay: "2026-12-17", loading: .some(nil)),
                       .loadingHistory(percent: nil))
        XCTAssertNil(FirstWeekLine.state(days: [], todayKey: "2027-01-30", startDay: "2026-12-17", loading: .some(40)),
                     "a later sync is not the first one")
        XCTAssertTrue(FirstWeekLine.text(.loadingHistory(percent: 40)).contains("40 %"))
    }

    func testHistoryPercentReadsTheWindowDrainedOldestFirst() {
        XCTAssertNil(FirstWeekLine.historyPercent(oldestUnix: nil, newestUnix: 10_000, frontierUnix: 5_000))
        XCTAssertNil(FirstWeekLine.historyPercent(oldestUnix: 0, newestUnix: 1_000, frontierUnix: 500), "under an hour")
        XCTAssertEqual(FirstWeekLine.historyPercent(oldestUnix: 0, newestUnix: 100_000, frontierUnix: nil), 0)
        XCTAssertEqual(FirstWeekLine.historyPercent(oldestUnix: 0, newestUnix: 100_000, frontierUnix: 40_000), 40)
        XCTAssertEqual(FirstWeekLine.historyPercent(oldestUnix: 0, newestUnix: 100_000, frontierUnix: 100_000), 99,
                       "never 100 while it runs")
        XCTAssertEqual(FirstWeekLine.historyPercent(oldestUnix: 50_000, newestUnix: 100_000, frontierUnix: 10_000), 0,
                       "an older banked record reads as the start")
    }

    func testTheStartIsStampedOnce() {
        let d = UserDefaults(suiteName: "first-week-\(UUID().uuidString)")!
        FirstWeekLine.markStart(todayKey: "2026-12-17", defaults: d)
        FirstWeekLine.markStart(todayKey: "2026-12-20", defaults: d)
        XCTAssertEqual(d.string(forKey: FirstWeekLine.startDayKey), "2026-12-17")
    }
}
