import XCTest
import WhoopStore
@testable import StrandAnalytics

final class GoalBadgeFactsTests: XCTestCase {

    /// Bangkok on a Buddhist calendar: day keys must stay Gregorian there.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .buddhist)
        calendar.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func ts(_ day: String, _ hour: Int, _ minute: Int = 0) -> Int {
        let f = ISO8601DateFormatter()
        return Int(f.date(from: String(format: "%@T%02d:%02d:00+07:00", day, hour, minute))!.timeIntervalSince1970)
    }

    private func night(_ day: String, hours: Double?, recovery: Double? = nil, restingHr: Int? = 50) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: hours.map { $0 * 60 }, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: restingHr, avgHrv: nil, recovery: recovery, strain: nil, exerciseCount: nil)
    }

    private func workout(_ day: String, hour: Int = 18, sport: String = "Running", minutes: Double = 60,
                         km: Double? = nil) -> WorkoutRow {
        WorkoutRow(startTs: ts(day, hour), endTs: ts(day, hour) + Int(minutes * 60), sport: sport, source: "test",
                   durationS: minutes * 60, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                   distanceM: km.map { $0 * 1_000 }, zonesJSON: nil, notes: nil, steps: nil)
    }

    private func lift(_ day: String, kg: Double, reps: Int = 5) -> HevyWorkout {
        HevyWorkout(id: day, title: "Push", routineId: nil, notes: nil, startTs: ts(day, 18), endTs: ts(day, 19),
                    updatedAtTs: 0, createdAtTs: 0, exercises: [
                        HevyExercise(index: 0, title: "Bench Press", templateId: nil, supersetId: nil, notes: nil, sets: [
                            HevySet(index: 0, type: .normal, weightKg: kg, reps: reps, distanceM: nil, durationS: nil,
                                    rpe: nil, customMetric: nil)])])
    }

    private func facts(daily: [DailyMetric] = [], workouts: [WorkoutRow] = [], lifting: [HevyWorkout] = [],
                       steps: [String: Int] = [:]) -> GoalMotivation.BadgeFacts {
        .read(daily: daily, workouts: workouts, lifting: lifting, templates: [:], stepsByDay: steps, calendar: calendar,
              sportKey: { $0 == "detected" ? nil : $0.lowercased() })
    }

    func testNightsCountAndAMissingNightDoesNotBreakTheRun() {
        let f = facts(daily: [night("2026-10-05", hours: 7.5), night("2026-10-01", hours: 7), night("2026-10-02", hours: 8),
                              night("2026-10-03", hours: nil), night("2026-10-04", hours: 7.2), night("2026-10-06", hours: 5),
                              night("2026-10-07", hours: 9.1, recovery: 91, restingHr: nil)])
        XCTAssertEqual(f.days[.goodNights], ["2026-10-01", "2026-10-02", "2026-10-04", "2026-10-05", "2026-10-07"])
        XCTAssertEqual(f.days[.nightStreak], ["2026-10-01", "2026-10-02", "2026-10-04", "2026-10-05"])
        XCTAssertEqual(f.days[.highRecovery], ["2026-10-07"])
        XCTAssertEqual(f.days[.daysWorn]?.count, 6)   // 7 Oct has no reading of the strap itself
        XCTAssertEqual(f.specials[.longNight], "2026-10-07")
        XCTAssertEqual(f.specials[.topRecovery], "2026-10-07")
    }

    func testWeeksInARowNeedTwoWorkoutsEach() {
        // Mondays: 7, 14, 21 and 28 September. The week of the 21st holds one workout only.
        let f = facts(workouts: ["2026-09-07", "2026-09-09", "2026-09-15", "2026-09-20", "2026-09-22",
                                 "2026-09-28", "2026-09-29"].map { workout($0) })
        XCTAssertEqual(f.days[.trainingWeeks], ["2026-09-09", "2026-09-20"])
    }

    func testHoursDistanceAndSportsAddUp() {
        let f = facts(workouts: [workout("2026-10-01", minutes: 90, km: 12), workout("2026-10-02", sport: "running", km: 5.5),
                                 workout("2026-10-02", hour: 20, sport: "Soccer", minutes: 125), workout("2026-10-03", sport: "detected")])
        XCTAssertEqual(f.progress(.trainingHours), 1.5 + 1 + 125 / 60 + 1, accuracy: 0.001)
        XCTAssertEqual(f.progress(.distance), 17.5, accuracy: 0.001)
        XCTAssertEqual(f.days[.sports], ["2026-10-01", "2026-10-02"])
        XCTAssertEqual(f.specials[.twoSports], "2026-10-02")
        XCTAssertEqual(f.specials[.longWorkout], "2026-10-02")
        let badges = GoalMotivation.badges(stepsByDay: [:], stepStreak: nil, reachedWeeks: [], workoutDays: [], facts: f)
        XCTAssertEqual(badges.first { $0.id == "distance.10" }?.earnedOn, "2026-10-01")
        XCTAssertNil(badges.first { $0.id == "distance.50" }?.earnedOn)
        XCTAssertEqual(badges.first { $0.id == "sports.2" }?.earnedOn, "2026-10-02")
        XCTAssertEqual(badges.first { $0.id == "specialDays.6" }?.earnedOn, "2026-10-02")
    }

    func testOnlyBeatingAnEarlierLiftIsARecord() {
        let f = facts(lifting: [lift("2026-10-08", kg: 90), lift("2026-10-01", kg: 80), lift("2026-10-04", kg: 75)])
        XCTAssertEqual(f.days[.strengthRecords], ["2026-10-08"])
        XCTAssertEqual(f.progress(.weightLifted), (90 + 80 + 75) * 5 / 1_000, accuracy: 0.0001)
    }

    func testSpecialDays() {
        let f = facts(daily: [night("2026-12-31", hours: 7.5)],
                      workouts: [workout("2026-10-02", hour: 6), workout("2026-10-03"), workout("2026-10-04"),
                                 workout("2026-12-31"), workout("2027-01-01", hour: 0)],
                      steps: ["2026-12-31": 12_000])
        XCTAssertEqual(f.specials[.earlyBird], "2026-10-02")
        XCTAssertEqual(f.specials[.fullWeekend], "2026-10-04")   // Saturday 3 and Sunday 4 October
        XCTAssertEqual(f.specials[.comeback], "2026-12-31")
        XCTAssertEqual(f.specials[.fullDay], "2026-12-31")
        XCTAssertEqual(f.specials[.newYear], "2027-01-01")
        XCTAssertNil(f.specials[.twoSports])
    }

    func testNothingRecordedEarnsNothing() {
        let badges = GoalMotivation.badges(stepsByDay: [:], stepStreak: nil, reachedWeeks: [], workoutDays: [], facts: facts())
        XCTAssertFalse(badges.contains(where: \.isEarned))
        XCTAssertEqual(Set(badges.map(\.family)), Set(GoalMotivation.BadgeFamily.allCases))
        XCTAssertEqual(badges.count, Set(badges.map(\.id)).count)
    }
}
