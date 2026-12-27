import XCTest
import StrandAnalytics
import WhoopStore
@testable import StrandCore

final class ActivityCostReadTests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    private func day(_ offset: Int) -> String { HealthspanWindow.dayKey("2026-06-01", plus: offset) }

    private func row(_ day: String, hour: Int, minute: Int = 0, sport: String) -> WorkoutRow {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = berlin
        let p = day.split(separator: "-").map { Int($0)! }
        let ts = Int(cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour, minute: minute))!
            .timeIntervalSince1970)
        return WorkoutRow(startTs: ts, endTs: ts + 3_600, sport: sport, source: "manual", durationS: 3_600,
                          energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil,
                          steps: nil)
    }

    private func metric(_ day: String, _ charge: Double) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 440, efficiency: 0.9, deepMin: 80, remMin: 90, lightMin: 270,
                    disturbances: 1, restingHr: 52, avgHrv: 60, recovery: charge, strain: 10, exerciseCount: 0)
    }

    /// `sessions` workouts ten days apart, each followed by a morning at 50, one at 68 and the rest at 70.
    private func history(sessions: Int, sport: String) -> (workouts: [WorkoutRow], days: [DailyMetric]) {
        var charge: [String: Double] = [:]
        for d in 0..<(sessions * 10 + 5) { charge[day(d)] = 70 }
        var workouts: [WorkoutRow] = []
        for i in 0..<sessions {
            workouts.append(row(day(i * 10), hour: 18, sport: sport))
            charge[day(i * 10 + 1)] = 50
            charge[day(i * 10 + 2)] = 68
        }
        return (workouts, charge.map { metric($0.key, $0.value) })
    }

    func testASportWithEnoughSessionsIsTheUsualForItsWorkouts() throws {
        let h = history(sessions: 9, sport: "Football")
        let costs = ActivityCostRead.costs(workouts: h.workouts, days: h.days, timeZone: berlin)
        let usual = try XCTUnwrap(ActivityCostRead.usual(sport: "Football", in: costs))
        XCTAssertEqual(usual.delta, 20, accuracy: 1e-9)
        XCTAssertEqual(usual.daysToBaseline, 2)
        XCTAssertEqual(usual.n, 9)
        XCTAssertNil(ActivityCostRead.usual(sport: "Yoga", in: costs))
    }

    func testAThinSportIsListedButStatesNoUsual() {
        let h = history(sessions: 6, sport: "Football")
        let costs = ActivityCostRead.costs(workouts: h.workouts, days: h.days, timeZone: berlin)
        XCTAssertEqual(costs.map(\.confidence), [.building])
        XCTAssertNil(ActivityCostRead.usual(sport: "Football", in: costs))
    }

    /// The unnamed bucket gathers whatever the strap noticed, so it says nothing about this one activity.
    func testAnUnnamedActivityStatesNoUsual() {
        let h = history(sessions: 9, sport: "detected")
        let costs = ActivityCostRead.costs(workouts: h.workouts, days: h.days, timeZone: berlin)
        XCTAssertEqual(costs.map(\.confidence), [.solid])
        XCTAssertNil(ActivityCostRead.usual(sport: "detected", in: costs))
        XCTAssertNil(ActivityCostRead.usual(sport: "Activity", in: costs))
        let other = history(sessions: 9, sport: "Other")
        XCTAssertNil(ActivityCostRead.usual(sport: "Other", in: ActivityCostRead.costs(
            workouts: other.workouts, days: other.days, timeZone: berlin)))
    }

    /// 23:40 in winter and in summer both belong to the evening's own day, whatever the clock says today.
    func testALateSessionStaysOnItsOwnDayAcrossAClockChange() {
        for base in ["2026-01-10", "2026-07-10"] {
            let next = HealthspanWindow.dayKey(base, plus: 1)
            var days = (20..<40).map { metric(HealthspanWindow.dayKey(base, plus: $0), 70) }
            days.append(metric(next, 40))
            var workouts = [row(base, hour: 23, minute: 40, sport: "Running")]
            for k in 1..<4 {
                let d = HealthspanWindow.dayKey(base, plus: k * 100)
                workouts.append(row(d, hour: 23, minute: 40, sport: "Running"))
                days.append(metric(HealthspanWindow.dayKey(d, plus: 1), 40))
            }
            let costs = ActivityCostRead.costs(workouts: workouts, days: days, timeZone: berlin)
            XCTAssertEqual(costs.first?.n, 4, base)
            XCTAssertEqual(costs.first?.delta ?? 0, 30, accuracy: 1e-9, base)
        }
    }
}
