import XCTest
import WhoopStore
@testable import StrandCore

final class SessionEchoReadTests: XCTestCase {
    private let zone = TimeZone(identifier: "Europe/Berlin")!
    /// 2026-12-20 09:00 in Berlin.
    private let now = Date(timeIntervalSince1970: 1_797_753_600)

    private func days(_ last: Int = 0) -> [DailyMetric] {
        (last..<60).map { ago in
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = zone; f.locale = Locale(identifier: "en_US_POSIX")
            return DailyMetric(day: f.string(from: now.addingTimeInterval(-Double(ago) * 86_400)), totalSleepMin: nil, efficiency: nil,
                               deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil, restingHr: 55 + ago % 3, avgHrv: 40,
                               recovery: nil, strain: Double(ago % 5) * 10, exerciseCount: nil)
        }
    }

    private func workout(_ sport: String, hoursAgo: Double, minutes: Int) -> WorkoutRow {
        let start = Int(now.timeIntervalSince1970 - hoursAgo * 3_600)
        return WorkoutRow(startTs: start, endTs: start + minutes * 60, sport: sport, source: "manual", durationS: Double(minutes * 60),
                          energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    func testTheMorningSpeaksOfYesterdaysLongestWorkoutAndNeverOfAWalk() {
        let rows = [workout("Walking", hoursAgo: 14, minutes: 180), workout("Running", hoursAgo: 15, minutes: 30),
                    workout("Strength Training", hoursAgo: 18, minutes: 60), workout("Rowing", hoursAgo: 40, minutes: 90)]
        XCTAssertEqual(SessionEchoRead.morning(workouts: rows, days: days(), now: now, timeZone: zone)?.row.sport, "Strength Training")
        XCTAssertNil(SessionEchoRead.morning(workouts: [rows[0]], days: days(), now: now, timeZone: zone))
    }

    func testNothingInTheMorningBeforeTheNightWasRead() {
        let rows = [workout("Running", hoursAgo: 15, minutes: 30)]
        XCTAssertNil(SessionEchoRead.morning(workouts: rows, days: days(1), now: now, timeZone: zone))
        XCTAssertEqual(SessionEchoRead.echo(startTs: rows[0].startTs, days: days(1), now: now, timeZone: zone)?.waiting, true)
    }

    /// 00:30 belongs to the evening before, so the night right after it answers; 05:00 to its own day.
    func testALateWorkoutIsAnsweredByTheNightRightAfterIt() {
        let late = workout("Running", hoursAgo: 8.5, minutes: 30), early = workout("Running", hoursAgo: 4, minutes: 30)
        XCTAssertEqual(SessionEchoRead.dayKey(late.startTs, zone), "2026-12-19")
        XCTAssertEqual(SessionEchoRead.echo(startTs: late.startTs, days: days(), now: now, timeZone: zone)?.waiting, false)
        XCTAssertEqual(SessionEchoRead.dayKey(early.startTs, zone), "2026-12-20")
        XCTAssertEqual(SessionEchoRead.echo(startTs: early.startTs, days: days(), now: now, timeZone: zone)?.waiting, true)
    }
}
