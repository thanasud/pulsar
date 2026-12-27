import XCTest
import StrandAnalytics
import StrandCore
import WhoopStore
@testable import Strand

final class TrendsPresentationTests: XCTestCase {
    private func day(_ key: String, recovery: Double?) -> DailyMetric {
        DailyMetric(day: key, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
            lightMin: nil, disturbances: nil, restingHr: 52, avgHrv: 60, recovery: recovery,
            strain: 12, exerciseCount: nil, spo2Pct: nil, skinTempDevC: nil, respRateBpm: nil)
    }
    private var now: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 12))!
    }

    func testSparseHistoryWidensEachMetricIndependently() {
        let rows = [day("2026-07-01", recovery: 61), day("2026-09-06", recovery: nil)]
        let recovery = HostedTrendData.resolve(days: rows, selected: .week, now: now) { $0.recovery }
        XCTAssertEqual(recovery.effective, .quarter)
        XCTAssertEqual(recovery.points.map(\.value), [61])
        let pulse = HostedTrendData.resolve(days: rows, selected: .week, now: now) { $0.restingHr.map(Double.init) }
        XCTAssertEqual(pulse.effective, .week)
        XCTAssertEqual(pulse.points.map(\.value), [52])
    }

    func testEmptyHistoryProducesAnHonestEmptyWindow() {
        let resolved = HostedTrendData.resolve(days: [], selected: .week, now: now) { $0.recovery }
        XCTAssertTrue(resolved.points.isEmpty)
        XCTAssertEqual(resolved.effective, .all)
    }

    /// The shared page keeps every figure of a day the chart draws, and a corrected Rest score reaches it.
    func testACorrectedRestScoreReachesThePage() {
        var input = TrendsPageInput()
        input.scores = TrendsScores(charge: ["2026-09-06": 70], effort: [:], rest: ["2026-09-06": 60])
        input.dataDays = ["2026-09-06"]
        let before = TrendsPageModel.make(input, spanDays: 7, today: "2026-09-07")
        input.scores.rest["2026-09-06"] = 85
        let after = TrendsPageModel.make(input, spanDays: 7, today: "2026-09-07")
        XCTAssertEqual(before.points.compactMap(\.rest), [60])
        XCTAssertEqual(after.points.compactMap(\.rest), [85])
        XCTAssertEqual(before.points.compactMap(\.charge), after.points.compactMap(\.charge))
    }
}
