import Foundation
import XCTest
import StrandCore
import StrandTraining
import WhoopStore
@testable import NoopCore

/// The coach's inventory and the wearer's own training answers, run through the shared engine over a real store:
/// the same code the iPhone app compiles, answered here by the core's `CoachDataReading` host.
@MainActor
final class CoachDataOverviewCoreTests: XCTestCase {
    /// Today at noon: the seeded night ends an hour before `now` and must fall on the same day, which a run
    /// shortly after midnight would break with the wall clock.
    static var middayToday: Date { Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())! }

    private let settings = CoreGoals.Settings(profileSex: "male", lastSync: nil, agelessEnabled: false,
                                              dismissedWorkoutSpans: [])

    private func seededEngine(now: Date) async throws -> AICoachEngine {
        CoreCoach.resetForTesting()
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let nowTs = Int(now.timeIntervalSince1970)
        let today = StoreReader.localDayKey(now)
        let yesterday = StoreReader.localDayKey(now.addingTimeInterval(-86_400))
        func day(_ key: String) -> DailyMetric {
            DailyMetric(day: key, totalSleepMin: 450, efficiency: 0.9, deepMin: 90, remMin: 100, lightMin: 260,
                        disturbances: 3, restingHr: 52, avgHrv: 70, recovery: 70, strain: 30, exerciseCount: 0)
        }
        // Computed strap rows only: the nights a Bluetooth-only strap banks, which the imported reads leave out.
        _ = try await store.upsertDailyMetrics([day(yesterday), day(today)], deviceId: "my-whoop-noop")
        _ = try await store.upsertSleepSessions(
            [CachedSleepSession(startTs: nowTs - 9 * 3_600, endTs: nowTs - 3_600, efficiency: 0.9, restingHr: 50,
                                avgHrv: 70, stagesJSON: nil)],
            deviceId: "my-whoop-noop")
        let workoutStart = nowTs - 30 * 3_600
        _ = try await store.upsertWorkouts(
            [WorkoutRow(startTs: workoutStart, endTs: workoutStart + 3_600, sport: "Running",
                        source: WorkoutSource.appleHealthSource, durationS: 3_600, energyKcal: 500, avgHr: 140,
                        maxHr: 170, strain: 12, distanceM: 10_000, zonesJSON: nil, notes: nil, steps: nil)],
            deviceId: WorkoutSource.appleHealthSource)
        _ = try await store.replaceTrainingSessionRating(
            TrainingSessionRating(id: "session-rpe-\(workoutStart)", sessionId: nil, workoutStartTs: workoutStart,
                                  ratedAtTs: workoutStart + 4_000, rpe: 7, sport: "Running",
                                  source: TrainingSessionRating.manualSource))
        try await store.saveMuscleRecoveryFeedback(
            MuscleRecoveryFeedback(muscleGroup: .chest, ts: nowTs - 2 * 86_400, feeling: 2))
        return await CoreCoach.engineForTesting(reader: reader, settings: settings, op: "coach.send", now: now)
    }

    func testOverviewCountsStrapNightsAndNamesWhatIsNotShared() async throws {
        let now = Self.middayToday
        let engine = try await seededEngine(now: now)
        let previousConsent = (engine.dataConsent, engine.toolConsent)
        defer {
            engine.dataConsent = previousConsent.0
            engine.toolConsent = previousConsent.1
            CoreCoach.resetForTesting()
        }
        engine.dataConsent = true
        engine.toolConsent = ToolConsent(enabled: [.coreBiometrics, .workouts])

        let result = await engine.runCoachTool(CoachTool.dataOverview.rawValue, input: [:])
        let today = StoreReader.localDayKey(now)
        XCTAssertTrue(result.hasPrefix("WHAT I KNOW ABOUT THE USER (local inventory on \(today)"), result)
        XCTAssertTrue(result.contains("  • Daily summaries (Charge, Effort, Rest, HRV, resting heart rate, steps and more): "
                                      + "2 days, "), result)
        XCTAssertTrue(result.contains("sources: WHOOP / Pulsar"), result)
        XCTAssertTrue(result.contains("  • Sleep: 1 night, on \(today) (latest today)"), result)
        XCTAssertTrue(result.contains("  • Workouts: 1 session, "), result)
        XCTAssertTrue(result.contains("sources: Apple Health"), result)
        XCTAssertTrue(result.contains("  • The user's own ratings of how hard a session felt (1 to 10): 1 rating, "), result)
        XCTAssertTrue(result.contains("  • The user's answers on how their muscles feel: 1 answer, "), result)
        XCTAssertTrue(result.contains("NOT SHARED WITH ME"), result)
        XCTAssertTrue(result.contains("  • Memory tools (facts the coach saved about the user, past chats)"), result)
        XCTAssertTrue(result.contains("  • Logging (journal, caffeine, hydration, mood and Lab Book)"), result)
        XCTAssertFalse(result.contains("MY SAVED MEMORY"), "memory text needs the memory grant")
        XCTAssertFalse(result.contains("Caffeine log:"), "a purpose that is off is named, never counted")
        XCTAssertFalse(result.contains("my-whoop"), "no source id reaches the provider")
    }

    func testOverviewCountsJointPainInTheWindowTheStrengthHistoryShows() async throws {
        let now = Self.middayToday
        let engine = try await seededEngine(now: now)
        let defaults = UserDefaults.standard
        let previousPain = defaults.string(forKey: ExerciseSwap.settingsKey)
        let previousConsent = (engine.dataConsent, engine.toolConsent)
        // One report three days ago, one twenty days ago: kept in storage, but past the two weeks the strength
        // history quotes, so the overview must not count it either.
        defaults.set(ExerciseSwap.encode([
            .init(exerciseId: "deadlift", day: StoreReader.localDayKey(now.addingTimeInterval(-20 * 86_400))),
            .init(exerciseId: "bench_press", day: StoreReader.localDayKey(now.addingTimeInterval(-3 * 86_400))),
        ]), forKey: ExerciseSwap.settingsKey)
        defer {
            defaults.set(previousPain, forKey: ExerciseSwap.settingsKey)
            engine.dataConsent = previousConsent.0
            engine.toolConsent = previousConsent.1
            CoreCoach.resetForTesting()
        }
        engine.dataConsent = true
        engine.toolConsent = ToolConsent(enabled: [.coreBiometrics, .workouts])

        let result = await engine.runCoachTool(CoachTool.dataOverview.rawValue, input: [:])
        XCTAssertTrue(result.contains("  • The user's reports that an exercise hurt a joint (last 14 days): 1 report, "),
                      result)
    }

    func testWorkoutsCarryTheWearersRatingAndStrengthCarriesMuscleFeel() async throws {
        let now = Self.middayToday
        let engine = try await seededEngine(now: now)
        let defaults = UserDefaults.standard
        let previousPain = defaults.string(forKey: ExerciseSwap.settingsKey)
        defaults.set(ExerciseSwap.encode([.init(exerciseId: "bench_press", day: StoreReader.localDayKey(now))]),
                     forKey: ExerciseSwap.settingsKey)
        defer {
            defaults.set(previousPain, forKey: ExerciseSwap.settingsKey)
            CoreCoach.resetForTesting()
        }
        let workouts = await engine.recentWorkoutsBlock(limit: 6, days: 30)
        XCTAssertTrue(workouts.contains("Running") && workouts.contains("the user rated it 7/10"), workouts)
        let strength = await engine.strengthHistoryBlock(days: 365, exercise: nil, limit: 6)
        XCTAssertTrue(strength.contains("HOW THE USER SAID THEIR MUSCLES FEEL"), strength)
        XCTAssertTrue(strength.contains("chest: clearly tired (2 days ago)"), strength)
        XCTAssertTrue(strength.contains("EXERCISES THE USER SAID HURT A JOINT"), strength)
        XCTAssertTrue(strength.contains("bench press: 1 report, latest \(StoreReader.localDayKey(now))"), strength)
        let oneLift = await engine.strengthHistoryBlock(days: 365, exercise: "bench", limit: 6)
        XCTAssertFalse(oneLift.contains("MUSCLES FEEL"), "a question about one lift does not list every muscle")
    }
}
