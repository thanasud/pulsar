import XCTest
import StrandAnalytics
@testable import StrandCore
import WhoopStore

/// The demo's extra pages (`DemoExtrasSeed`): each is filled by the readers the pages use, nothing lands where Today
/// would change, and a store is seeded once.
final class DemoExtrasSeedTests: XCTestCase {

    private let now: Date = {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour) = (2026, 12, 9, 15)
        return Calendar.current.gregorianForDayKeys.date(from: parts)!
    }()

    /// Ninety demo mornings and a run every third evening, as the shared account has them.
    private func store() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        let today = StoreReader.localDayKey(now)
        let mornings = (0..<90).map { back in
            DailyMetric(day: WeeklyDigestEngine.addDays(today, -back), totalSleepMin: 430, efficiency: 0.9,
                        deepMin: 85, remMin: 95, lightMin: 240, disturbances: 5, restingHr: 55, avgHrv: 75,
                        recovery: 60, strain: 40, exerciseCount: back % 3 == 0 ? 1 : 0, steps: nil)
        }
        _ = try await store.upsertDailyMetrics(mornings, deviceId: DemoExtrasSeed.deviceId)
        let calendar = Calendar.current
        let runs: [WorkoutRow] = stride(from: 1, to: 90, by: 3).compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: now),
                  let start = calendar.date(bySettingHour: 18, minute: 5, second: 0, of: day) else { return nil }
            let s = Int(start.timeIntervalSince1970)
            return WorkoutRow(startTs: s, endTs: s + 40 * 60, sport: "Running", source: DemoExtrasSeed.deviceId,
                              durationS: 2_400, energyKcal: 420, avgHr: 146, maxHr: 166, strain: 50,
                              distanceM: 7_000, zonesJSON: nil, notes: nil, steps: nil)
        }
        _ = try await store.upsertWorkouts(runs, deviceId: DemoExtrasSeed.deviceId)
        return store
    }

    func testEveryPageIsFilledOnce() async throws {
        let store = try await store()
        let wrote = await DemoExtrasSeed.seedIfNeeded(store: store, now: now)
        XCTAssertTrue(wrote)
        let again = await DemoExtrasSeed.seedIfNeeded(store: store, now: now)
        XCTAssertFalse(again, "a store is seeded once")

        // The trip lies ahead, so the page has a plan and Today no card yet.
        let state = await JetLagBook(store: store).state()
        let trip = try XCTUnwrap(state.trip)
        XCTAssertGreaterThan(trip.startDay, StoreReader.localDayKey(now))
        XCTAssertEqual(abs(trip.shiftMinutes), 360)

        // Ended fasts, none in the two days the fasting card lists.
        let nowTs = Int(now.timeIntervalSince1970)
        let month = await FastingTimer.ended(store: store, now: nowTs, days: 30)
        let twoDays = await FastingTimer.ended(store: store, now: nowTs, days: 2)
        let running = try await store.runningFast()
        XCTAssertEqual(month.count, DemoExtrasSeed.fastEndDaysAgo.count)
        XCTAssertTrue(twoDays.isEmpty)
        XCTAssertNil(running)

        // Heart-rate recovery reads sessions, the recent ones dropping further, and none from the scored window.
        let reader = StoreReader(store: store, activeDeviceId: DemoExtrasSeed.deviceId,
                                 registeredWhoopIds: [DemoExtrasSeed.deviceId])
        let hrr = await HeartRateRecoveryHistoryRead.read(reader: reader, maxHR: 190, dismissedDetectedSpans: [],
                                                         now: nowTs)
        XCTAssertGreaterThanOrEqual(hrr.sessions.count, 13)
        let recent = try XCTUnwrap(hrr.recentDrop), earlier = try XCTUnwrap(hrr.earlierDrop)
        XCTAssertGreaterThan(recent, earlier)
        XCTAssertTrue((20...35).contains(recent), "\(recent)")
        let scored = try await store.hrSamples(deviceId: DemoExtrasSeed.deviceId, from: nowTs - 21 * 86_400, to: nowTs,
                                                limit: 10)
        XCTAssertTrue(scored.isEmpty, "no pulse in the days the daily pass scores")

        // "What Forge learned" has the felt sessions and the everyday answers.
        let items = await LearnedAboutYou.read(reader: reader, now: now)
        let ids = Set(items.map(\.id))
        XCTAssertTrue(ids.contains("workouts.feel"), "\(ids.sorted())")
        XCTAssertTrue(ids.contains("activity.notTraining"), "\(ids.sorted())")
    }

    func testRefusesAStoreWithoutTheDemoMornings() async throws {
        let store = try await WhoopStore.inMemory()
        let wrote = await DemoExtrasSeed.seedIfNeeded(store: store, now: now)
        XCTAssertFalse(wrote)
        let state = await JetLagBook(store: store).state()
        XCTAssertNil(state.trip)
    }

    func testTheTripStaysInsideTheWorld() {
        XCTAssertEqual(DemoExtrasSeed.tripOffsets(homeOffsetMinutes: 60).destination, -300)
        XCTAssertEqual(DemoExtrasSeed.tripOffsets(homeOffsetMinutes: -480).destination, -120)
    }
}
