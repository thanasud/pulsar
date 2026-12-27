import XCTest
import StrandAnalytics
@testable import StrandCore
import WhoopStore
import WhoopProtocol

/// A watch that is the wearer's device prices its own workouts with its own recorded energy, so the day's
/// training share and the session's figure agree. A strap wearer's sessions keep the model's price.
final class WatchWorkoutEnergyTests: XCTestCase {

    private func row(source: String, kcal: Double?, start: Int = 1_000, end: Int = 4_600) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: "Running", source: source, durationS: Double(end - start),
                   energyKcal: kcal, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil,
                   notes: nil, steps: nil)
    }

    // MARK: - Which sessions qualify

    func testOnlyTheActiveWatchsOwnPlatformQualifies() {
        let apple = row(source: "apple-health", kcal: 400)
        let legacyApple = row(source: "apple_health", kcal: 400)
        let connect = row(source: WorkoutSource.healthConnectSource, kcal: 300)
        XCTAssertEqual(WorkoutSource.watchRecordedActiveKcal(apple, activeDeviceId: HealthPlatformDevice.appleWatch), 400)
        XCTAssertEqual(WorkoutSource.watchRecordedActiveKcal(legacyApple,
                                                             activeDeviceId: HealthPlatformDevice.appleWatch), 400)
        XCTAssertEqual(WorkoutSource.watchRecordedActiveKcal(connect,
                                                             activeDeviceId: HealthPlatformDevice.healthConnectWatch), 300)
        XCTAssertNil(WorkoutSource.watchRecordedActiveKcal(connect, activeDeviceId: HealthPlatformDevice.appleWatch),
                     "a Health Connect session is not the Apple Watch's")
        XCTAssertNil(WorkoutSource.watchRecordedActiveKcal(apple, activeDeviceId: HealthPlatformDevice.healthConnectWatch))
    }

    func testAStrapWearerNeverQualifies() {
        for device in ["my-whoop", "C7:2A:11:00:00:01", "oura-ring"] {
            XCTAssertNil(WorkoutSource.watchRecordedActiveKcal(row(source: "apple-health", kcal: 400),
                                                               activeDeviceId: device), device)
        }
    }

    func testASessionWithoutEnergyOrOfAnotherSourceDoesNotQualify() {
        let watch = HealthPlatformDevice.appleWatch
        XCTAssertNil(WorkoutSource.watchRecordedActiveKcal(row(source: "apple-health", kcal: nil), activeDeviceId: watch))
        XCTAssertNil(WorkoutSource.watchRecordedActiveKcal(row(source: "apple-health", kcal: 0), activeDeviceId: watch))
        XCTAssertNil(WorkoutSource.watchRecordedActiveKcal(row(source: "apple-health", kcal: .nan), activeDeviceId: watch))
        for source in ["manual", "whoop", "my-whoop-noop", "lifting", "hevy", "activity-file", "oura-api"] {
            XCTAssertNil(WorkoutSource.watchRecordedActiveKcal(row(source: source, kcal: 400), activeDeviceId: watch),
                         source)
        }
    }

    // MARK: - Spreading a session's figure over its buckets

    private func interval(_ start: Int, _ end: Int, kcal: Double?) -> EnergyModelRefresh.EnergyWorkoutInterval {
        (start: start, end: end, kind: .endurance, onFoot: true, tableMET: 7, recordedActiveKcal: kcal)
    }

    func testSharesAddUpToTheSessionsFigureOverTheMeasuredBuckets() {
        // A 60-minute session, the watch measured 9 of its 12 buckets.
        let session = interval(36_000, 39_600, kcal: 450)
        let measured = [36_000, 36_300, 36_600, 37_200, 37_500, 38_100, 38_400, 39_000, 39_300]
        let shares = EnergyModelRefresh.recordedWorkoutShares(intervals: [session], measuredBucketStarts: measured,
                                                              windowEnd: 100_000)
        XCTAssertEqual(Set(shares.keys), Set(measured))
        XCTAssertEqual(shares.values.reduce(0, +), 450, accuracy: 1e-9, "nothing is lost to the gaps")
        XCTAssertEqual(shares[36_000] ?? 0, 50, accuracy: 1e-9, "equal buckets take equal shares")
    }

    func testAnUnmeasuredBucketOfAPricedSessionCarriesNothing() {
        // The whole figure sits on the measured buckets, so a gap the watch left is not priced again.
        let session = interval(36_000, 37_200, kcal: 400)
        let shares = EnergyModelRefresh.recordedWorkoutShares(
            intervals: [session], measuredBucketStarts: [36_000, 36_300, 36_600], windowEnd: 100_000)
        let priced = EnergyModelRefresh.recordedSessionsPriced(intervals: [session], shares: shares)
        let price = { (start: Int) in
            EnergyModelRefresh.recordedPrice(bucketStart: start, workout: session, shares: shares, priced: priced)
        }
        XCTAssertEqual(price(36_000) ?? -1, 400.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(price(36_900), 0, "the gap carries no second price")
        let total = [36_000, 36_300, 36_600, 36_900].compactMap(price).reduce(0, +)
        XCTAssertEqual(total, 400, accuracy: 1e-9)
        let unmeasured = interval(50_000, 51_200, kcal: 300)
        XCTAssertNil(EnergyModelRefresh.recordedPrice(bucketStart: 50_000, workout: unmeasured, shares: shares,
                                                      priced: priced), "no measured bucket: the model prices it")
    }

    func testABucketBelongsToTheSessionItsMidpointFallsIn() {
        // The session starts 10:02:40; the 10:00 bucket's midpoint (10:02:30) is outside it.
        let session = interval(36_160, 36_900, kcal: 100)
        let shares = EnergyModelRefresh.recordedWorkoutShares(
            intervals: [session], measuredBucketStarts: [36_000, 36_300, 36_600], windowEnd: 100_000)
        XCTAssertNil(shares[36_000])
        XCTAssertEqual(shares[36_300] ?? 0, 50, accuracy: 1e-9)
        XCTAssertEqual(shares[36_600] ?? 0, 50, accuracy: 1e-9)
    }

    func testASessionWithoutAFigureOrWithoutMeasuredBucketsGetsNoShares() {
        let unpriced = interval(36_000, 39_600, kcal: nil)
        XCTAssertTrue(EnergyModelRefresh.recordedWorkoutShares(
            intervals: [unpriced], measuredBucketStarts: [36_000, 36_300], windowEnd: 100_000).isEmpty)
        let priced = interval(36_000, 39_600, kcal: 300)
        XCTAssertTrue(EnergyModelRefresh.recordedWorkoutShares(
            intervals: [priced], measuredBucketStarts: [50_000], windowEnd: 100_000).isEmpty,
                      "the watch measured none of it: the model keeps its price")
    }

    func testTheFirstMatchingSessionOwnsAnOverlappingBucket() {
        // As the model marks a workout bucket: the first interval holding the midpoint.
        let strap = interval(36_000, 37_200, kcal: nil)
        let apple = interval(36_600, 39_600, kcal: 300)
        let shares = EnergyModelRefresh.recordedWorkoutShares(
            intervals: [strap, apple], measuredBucketStarts: [36_600, 36_900, 37_200, 37_500], windowEnd: 100_000)
        XCTAssertNil(shares[36_600], "the strap session holds this bucket")
        XCTAssertNil(shares[36_900])
        XCTAssertEqual(shares.values.reduce(0, +), 300, accuracy: 1e-9)
    }

    // MARK: - The whole refresh

    private let profile = UserProfile(weightKg: 80, heightCm: 180, age: 35, sex: "male", maxHR: 190,
                                      basalFormula: .mifflinStJeor)

    /// One day: a resting trace every five minutes and a 60-minute run at 150 bpm, written under `hrDevice`,
    /// and the run as an Apple Health workout with 400 kcal of active energy.
    private func refresh(activeDeviceId: String, hrDevice: String) async throws -> (inside: Double, day: String) {
        let store = try await WhoopStore.inMemory()
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_795_219_200))
        let dayStart = Int(midnight.timeIntervalSince1970)
        let runStart = dayStart + 10 * 3_600, runEnd = runStart + 3_600
        var samples: [HRSample] = []
        for ts in stride(from: dayStart + 8 * 3_600, to: dayStart + 20 * 3_600, by: 60) {
            let inRun = ts >= runStart && ts < runEnd
            if inRun || ts % 300 == 0 { samples.append(HRSample(ts: ts, bpm: inRun ? 150 : 70)) }
        }
        try await store.insert(Streams(hr: samples), deviceId: hrDevice)
        _ = try await store.upsertWorkouts([
            WorkoutRow(startTs: runStart, endTs: runEnd, sport: "Running", source: "apple-health",
                       durationS: 3_600, energyKcal: 400, avgHr: 150, maxHr: 165, strain: nil, distanceM: nil,
                       zonesJSON: nil, notes: nil, steps: nil)], deviceId: "apple-health")
        let reader = StoreReader(store: store, activeDeviceId: activeDeviceId, registeredWhoopIds: [])
        let inputs = EnergyModelRefresh.Inputs(dailyRows: [], manualVO2: nil, activityLevelOverride: nil,
                                               calibrationEnabled: false, refreshMaxDays: 2,
                                               dismissedDetectedSpans: [], latestPeakMET: nil)
        let now = Date(timeIntervalSince1970: TimeInterval(dayStart + 22 * 3_600))
        let outcome = await EnergyModelRefresh.perform(reader: reader, days: 2, profile: profile, now: now,
                                                       inputs: inputs, stepCache: EnergyStepMovementCache())
        XCTAssertTrue(outcome.ok)
        XCTAssertTrue(outcome.wroteWindow)
        let day = StoreReader.localDayKey(midnight)
        let buckets = try await store.whoopEnergyBuckets(deviceId: activeDeviceId, day: day)
        let inside = buckets.filter { $0.bucketStart >= runStart && $0.bucketStart < runEnd }
        XCTAssertEqual(inside.count, 12)
        XCTAssertTrue(inside.allSatisfy { $0.context == EnergyContext.confirmedWorkout.rawValue })
        return (inside.reduce(0) { $0 + $1.activeKcal }, day)
    }

    /// AI-41: a day only the watch measured is left to the watch's own calories (owner decision 2026-12-09), so
    /// the model writes nothing for it and removes what it stored before; Apple's day carries the run's 400 kcal.
    func testADayOnlyTheAppleWatchMeasuredIsLeftToTheWatchsOwnCalories() async throws {
        let store = try await WhoopStore.inMemory()
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_795_219_200))
        let dayStart = Int(midnight.timeIntervalSince1970)
        let watch = HealthPlatformDevice.appleWatch
        let samples = stride(from: dayStart + 8 * 3_600, to: dayStart + 20 * 3_600, by: 300).map {
            HRSample(ts: $0, bpm: 70)
        }
        try await store.insert(Streams(hr: samples), deviceId: watch)
        let day = StoreReader.localDayKey(midnight)
        // A model row a build before AI-41 stored for the day.
        _ = try await store.upsertWhoopDailyEnergy([.init(day: day, rawTotalKcal: 2_500,
            modelVersion: WhoopDailyEnergyEstimate.modelVersion, observedSeconds: 3_600, inferredSeconds: 0,
            modeledSeconds: 0, uncertaintyFraction: 0.2, weightKg: 80, weightSource: .profile)], deviceId: watch)
        let reader = StoreReader(store: store, activeDeviceId: watch, registeredWhoopIds: [])
        let inputs = EnergyModelRefresh.Inputs(dailyRows: [], manualVO2: nil, activityLevelOverride: nil,
                                               calibrationEnabled: false, refreshMaxDays: 2,
                                               dismissedDetectedSpans: [], latestPeakMET: nil)
        let outcome = await EnergyModelRefresh.perform(
            reader: reader, days: 2, profile: profile, now: Date(timeIntervalSince1970: TimeInterval(dayStart + 22 * 3_600)),
            inputs: inputs, stepCache: EnergyStepMovementCache())
        XCTAssertTrue(outcome.ok)
        let buckets = try await store.whoopEnergyBuckets(deviceId: watch, day: day)
        let daily = try await store.whoopDailyEnergy(deviceId: watch, from: day, to: day)
        XCTAssertTrue(buckets.isEmpty)
        XCTAssertTrue(daily.isEmpty, "the model row stored before is removed")
    }

    func testAStrapWearersRunKeepsTheModelsPrice() async throws {
        let result = try await refresh(activeDeviceId: "my-whoop", hrDevice: "my-whoop")
        XCTAssertGreaterThan(abs(result.inside - 400), 1, "the strap's heart rate prices the run, not Apple's figure")
        XCTAssertGreaterThan(result.inside, 0)
    }

    func testAStrapsHistoryUnderTheWatchKeepsTheModelsPrice() async throws {
        // The watch is active now, but the run's heart rate is the strap's (worn before the switch).
        let result = try await refresh(activeDeviceId: HealthPlatformDevice.appleWatch,
                                       hrDevice: MetricResolver.whoopSource)
        XCTAssertGreaterThan(abs(result.inside - 400), 1, "only the watch's own readings take its energy")
    }
}
