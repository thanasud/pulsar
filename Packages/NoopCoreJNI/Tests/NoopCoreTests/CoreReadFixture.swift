import Foundation
import GRDB
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopProtocol
import WhoopStore
import XCTest
@testable import NoopCore

/// A year of one wearer's store for the tests that count what a screen asks the database, and for those that hold a
/// faster read against the plain one: scored days and nights under the strap and its computed owner, workouts, lifts,
/// meals, weigh-ins, goals and heart rate. The demo account (`DemoDataset`, 200 days) carries the last months; the
/// year before it is the same account moved back.
@MainActor
enum CoreReadFixture {
    static let deviceId = DemoDataset.deviceId

    static func seed(_ store: WhoopStore, today: Date = Date(), heartRateDays: Int = 2, heartRateStepS: Int = 60) async throws {
        try await DemoDataset.seed(store: store, today: today)
        let calendar = Calendar.current
        let earlier = calendar.date(byAdding: .day, value: -DemoDataset.days, to: today)!
        let old = DemoDataset.build(today: earlier)
        _ = try await store.upsertDailyMetrics(old.daily, deviceId: deviceId)
        _ = try await store.upsertDailyMetrics(old.daily, deviceId: DemoDataset.computedDeviceId)
        _ = try await store.upsertSleepSessions(old.sleeps, deviceId: DemoDataset.computedDeviceId)
        _ = try await store.upsertSleepSessions(old.sleeps, deviceId: deviceId)
        _ = try await store.upsertMetricSeries(old.series, deviceId: deviceId)
        _ = try await store.upsertMetricSeries(old.computedSeries, deviceId: DemoDataset.computedDeviceId)
        _ = try await store.upsertMetricSeries(old.hydration, deviceId: "hydration")
        _ = try await store.upsertAppleDaily(old.apple, deviceId: DemoDataset.appleId)
        _ = try await store.upsertWorkouts(old.whoopWorkouts, deviceId: deviceId)
        _ = try await store.upsertWorkouts(old.appleWorkouts, deviceId: DemoDataset.appleId)
        try await seedFood(store, today: today)
        try await seedGoals(store, today: today)
        if heartRateDays > 0 {
            let end = Int(today.timeIntervalSince1970)
            for back in 0..<heartRateDays {
                let from = end - (back + 1) * 86_400
                let samples = stride(from: from, to: from + 86_400, by: heartRateStepS).map { ts -> HRSample in
                    let t = Double(ts) / 60
                    return HRSample(ts: ts, bpm: Int(68 + 14 * sin(t / 230) + 6 * sin(t / 7.3)))
                }
                _ = try await store.insert(Streams(hr: samples), deviceId: deviceId)
            }
        }
    }

    /// Five entries a day for a year from sixty foods, a third of them the wearer's own (`custom:` ids without a
    /// group in the id), one food nobody can find any more, and one quick entry.
    static func seedFood(_ store: WhoopStore, today: Date) async throws {
        let calendar = Calendar.current
        let now = Int(today.timeIntervalSince1970)
        let groups = ["Bread", "Fruit", "Vegetables", nil]
        for n in 0..<20 {
            _ = try await store.saveCustomFood(CustomFood(
                id: "custom:\(n)", name: "Own \(n)", group: groups[n % groups.count], per100g: ["energyKcal": 100 + Double(n)],
                origin: .own, createdAt: now, updatedAt: now))
        }
        var entries: [FoodLogEntry] = []
        for back in 0..<365 {
            let date = calendar.date(byAdding: .day, value: -back, to: today)!
            let day = StoreReader.localDayKey(date)
            for (slot, hour) in [8, 10, 13, 16, 19].enumerated() {
                let at = Int(calendar.date(bySettingHour: hour, minute: 5, second: 0, of: date)!.timeIntervalSince1970)
                let n = (back * 5 + slot * 7) % 61
                let id: String? = n == 60 ? nil : n % 3 == 0 ? "custom:\(n / 3)" : n == 59 ? "custom:gone" : "bls:B\(100_000 + n)"
                entries.append(FoodLogEntry(id: "f\(back)-\(slot)", loggedAt: at, day: day, foodId: id, name: "Food \(n)",
                                            grams: 80 + Double(n), per100g: ["energyKcal": 120, "protein": 6],
                                            totals: ["energyKcal": 90 + Double(n * 5), "protein": 4 + Double(n % 9)],
                                            origin: .search, createdAt: at, updatedAt: at))
            }
        }
        _ = try await store.saveFoodLogEntries(entries)
    }

    static func seedGoals(_ store: WhoopStore, today: Date) async throws {
        let day = StoreReader.localDayKey(today), created = today.addingTimeInterval(-40 * 86_400)
        try await CoreGoalState.change(store: store) { context in
            for goal in DemoDataset.goals(today: today) { context.goals.commit(goal) }
            for metric in [PeriodMetric.workouts, .stepDays, .workingSets, .activeEnergy, .moderateMinutes] {
                context.periods.commit(PeriodGoal(metric: metric, period: .week, target: metric.defaultTarget(for: .week),
                                                  createdAt: created), today: day)
            }
        }
    }

    /// The host arguments Android sends with the goal and training reads.
    static let host = """
        "sex":"male","age":38,"maxHR":184,"lastSync":\(Int(Date().timeIntervalSince1970) - 600),"ageless":true,"hydrationEnabled":true,\
        "energyProfile":{"weightKg":80,"heightCm":181,"age":38,"maxHR":184},"dismissedWorkouts":[],"firstWeekday":2
        """

    /// `training.guidance` keeps the day's advice in the test host's defaults, where it would hold for every later test
    /// that asks about today. This store's advice is not theirs, nor is anything else its reads keep there.
    static func forgetHeldAdvice(after test: XCTestCase) {
        let before = Set(UserDefaults.standard.dictionaryRepresentation().keys)
        test.addTeardownBlock {
            for key in UserDefaults.standard.dictionaryRepresentation().keys
            where !before.contains(key) || key == TrainingGuidanceAdviceStore.key {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    /// What Today asks after a cold start, then the first page of the other tabs.
    static var operations: [(name: String, op: String, args: String)] {
        let day = StoreReader.localDayKey(Date())
        let tiles = ["steps", "weight", "hrv", "sleep_performance", "active_kcal", "protein_g", "vo2max", "strain"]
        return [
            ("food.day", "food.day", #"{"day":"\#(day)"}"#),
            ("momentum.feed", "momentum.feed", "{\(host)}"),
            ("goals.snapshot", "goals.snapshot", "{\(host)}"),
            ("today.snapshot", "today.snapshot", "{}"),
            ("today.stateLine", "today.stateLine", "{\(host)}"),
            ("today.status", "today.status", "{\(host)}"),
        ] + tiles.map { ("read.tileHistory \($0)", "read.tileHistory", #"{"key":"\#($0)"}"#) } + [
            ("read.liveEffort", "read.liveEffort", "{\(host)}"),
            ("read.workouts", "read.workouts", "{}"),
            ("training.snapshot", "training.snapshot", "{\(host)}"),
            ("training.week", "training.week", "{\(host)}"),
            ("training.guidance", "training.guidance", "{\(host)}"),
            ("training.goalReadings", "training.goalReadings", "{\(host)}"),
            ("training.instruments", "training.instruments", "{\(host)}"),
            ("training.load", "training.load", "{\(host)}"),
            ("training.history", "training.history", #"{"span":"year",\#(host)}"#),
            ("training.strength", "training.strength", "{\(host)}"),
            ("training.cardio", "training.cardio", "{\(host)}"),
            ("training.library", "training.library", "{\(host)}"),
            ("weight.snapshot", "weight.snapshot", "{\(host)}"),
            ("widgets.fitness", "widgets.fitness", "{\(host)}"),
            ("food.week", "food.week", #"{"day":"\#(day)","today":"\#(day)","score":true}"#),
            ("food.habit", "food.habit", #"{"day":"\#(day)"}"#),
            ("food.recents", "food.recents", "{}"),
        ]
    }
}

/// Every statement a store runs, across its writer and both readers. `DatabasePool` opens a reader when one is
/// needed, so both are opened at once here and given the same trace.
final class StatementLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(sql: String, full: String, seconds: Double)] = []

    init(_ store: WhoopStore) throws {
        let writer = store.registryWriter
        try writer.write { self.attach($0) }
        guard writer is DatabasePool else { return }
        let both = DispatchGroup(), done = DispatchGroup()
        for _ in 0..<2 {
            both.enter(); done.enter()
            Thread.detachNewThread {
                try? writer.read { db in self.attach(db); both.leave(); both.wait() }
                done.leave()
            }
        }
        done.wait()
        take()
    }

    private func attach(_ db: Database) {
        db.trace(options: .profile) { [weak self] event in
            guard let self, case .profile(let statement, let duration) = event else { return }
            let sql = statement.sql, full = statement.expandedSQL
            guard !sql.hasPrefix("BEGIN"), !sql.hasPrefix("COMMIT"), !sql.hasPrefix("ROLLBACK"), !sql.hasPrefix("PRAGMA"),
                  !sql.contains("sqlite_master") else { return }
            self.lock.lock(); self.entries.append((sql, full, duration)); self.lock.unlock()
        }
    }

    @discardableResult
    func take() -> [(sql: String, full: String, seconds: Double)] {
        lock.lock(); defer { entries = []; lock.unlock() }
        return entries
    }
}
