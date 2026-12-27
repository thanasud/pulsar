import XCTest
import WhoopProtocol
import WhoopStore
import StrandAnalytics
import StrandImport
@testable import StrandCore

/// An Apple Watch's readings land in the strap's tables under "apple-watch" and score through the same
/// analysis: its own night (never restaged), its own resting HR and HRV, its own baseline.
final class HealthStreamMappingTests: XCTestCase {
    private typealias M = HealthStreamMapping

    // MARK: - Pure mapping

    func testStreamsKeepWatchValuesInTheStrapConventions() {
        let s = M.streams(
            heartRate: [.init(ts: 100, value: 61.6), .init(ts: 100, value: 70), .init(ts: 400, value: 300)],
            respiratoryRate: [.init(ts: 100, value: 14.5)],
            wristTemperatureC: [.init(start: 0, end: 180, value: 35.8)])
        XCTAssertEqual(s.hr, [HRSample(ts: 100, bpm: 62)], "same second keeps the first, 300 bpm is no heart rate")
        XCTAssertEqual(s.resp.map(\.raw), [14_500])
        XCTAssertEqual(s.resp.first?.unit, OuraRespScale.unitTag)
        XCTAssertEqual(s.skinTemp.map(\.ts), [0, 60, 120])
        XCTAssertEqual(Set(s.skinTemp.map(\.raw)), [3580])
        XCTAssertEqual(s.skinTemp.first?.unit, "centi_c")
    }

    // MARK: - Health Connect skin temperature (baseline and deltas)

    func testABaselineAndDeltasBecomeAbsoluteSpans() {
        let record = M.SkinTemperatureDeltas(
            start: 0, end: 600, baselineC: 34.0, location: M.SkinTemperatureDeltas.locationWrist,
            deltas: [.init(ts: 300, value: -0.25), .init(ts: 0, value: 0.5)])
        let spans = M.skinTemperatureSpans([record])
        XCTAssertEqual(spans, [.init(start: 0, end: 300, value: 34.5), .init(start: 300, end: 600, value: 33.75)],
                       "each delta holds until the next, the last one until the record's end")
        let s = M.streams(heartRate: [], respiratoryRate: [], wristTemperatureC: spans)
        XCTAssertEqual(s.skinTemp.map(\.raw), [3450, 3450, 3450, 3450, 3450, 3375, 3375, 3375, 3375, 3375])
        let mean = Double(s.skinTemp.map(\.raw).reduce(0, +)) / Double(s.skinTemp.count) / 100
        XCTAssertEqual(mean, 34.125, accuracy: 1e-9, "the night's mean is the time-weighted mean of the record")
    }

    func testWithoutABaselineTheNightIsNotMeasured() {
        let record = M.SkinTemperatureDeltas(start: 0, end: 600, baselineC: nil,
                                             location: M.SkinTemperatureDeltas.locationWrist,
                                             deltas: [.init(ts: 0, value: 0.4)])
        XCTAssertTrue(M.skinTemperatureSpans([record]).isEmpty, "a delta alone is never a temperature, nor zero")
        let nan = M.SkinTemperatureDeltas(start: 0, end: 600, baselineC: .nan,
                                          location: M.SkinTemperatureDeltas.locationWrist,
                                          deltas: [.init(ts: 0, value: 0.4)])
        XCTAssertTrue(M.skinTemperatureSpans([nan]).isEmpty)
    }

    func testOnlyTheWristOrAnUnstatedPlaceCounts() {
        func record(_ location: Int) -> M.SkinTemperatureDeltas {
            .init(start: 0, end: 600, baselineC: 34, location: location, deltas: [.init(ts: 0, value: 0)])
        }
        XCTAssertEqual(M.skinTemperatureSpans([record(3)]).count, 1, "wrist")
        XCTAssertEqual(M.skinTemperatureSpans([record(0)]).count, 1, "not stated")
        XCTAssertTrue(M.skinTemperatureSpans([record(1)]).isEmpty, "finger")
        XCTAssertTrue(M.skinTemperatureSpans([record(2)]).isEmpty, "toe")
    }

    func testDeltasOutsideTheRecordOrNotFiniteAreDropped() {
        let record = M.SkinTemperatureDeltas(
            start: 100, end: 400, baselineC: 34, location: 3,
            deltas: [.init(ts: 50, value: 1), .init(ts: 100, value: 0.2), .init(ts: 200, value: .infinity),
                     .init(ts: 400, value: 1)])
        XCTAssertEqual(M.skinTemperatureSpans([record]), [.init(start: 100, end: 400, value: 34.2)])
        let empty = M.SkinTemperatureDeltas(start: 400, end: 100, baselineC: 34, location: 3,
                                            deltas: [.init(ts: 200, value: 0)])
        XCTAssertTrue(M.skinTemperatureSpans([empty]).isEmpty, "a record that ends before it starts holds nothing")
    }

    func testAnImplausibleAbsoluteValueIsDroppedByTheStreams() {
        let spans = M.skinTemperatureSpans([.init(start: 0, end: 120, baselineC: 20, location: 3,
                                                  deltas: [.init(ts: 0, value: 0.5)])])
        XCTAssertEqual(spans.count, 1)
        XCTAssertTrue(M.streams(heartRate: [], respiratoryRate: [], wristTemperatureC: spans).skinTemp.isEmpty)
    }

    func testHealthConnectSkinTemperatureReachesTheStore() async throws {
        let store = try await WhoopStore.inMemory()
        let bed = 1_765_000_000
        let json = """
        {"hr": [[\(bed), 55]],
         "skinTempDeltas": [{"start": \(bed), "end": \(bed + 240), "baseline": 33.9, "location": 3,
                             "deltas": [[\(bed), 0.3], [\(bed + 120), -0.1]]},
                            {"start": \(bed + 3_600), "end": \(bed + 3_900), "location": 3,
                             "deltas": [[\(bed + 3_600), 0.3]]}],
         "windowStart": \(bed - 86_400), "windowEnd": \(bed + 86_400)}
        """
        let input = try JSONDecoder().decode(HealthPlatformIngest.Input.self, from: Data(json.utf8))
        _ = try await HealthPlatformIngest.ingest(input, deviceId: HealthPlatformDevice.healthConnectWatch, store: store)
        let rows = try await store.skinTempSamples(deviceId: HealthPlatformDevice.healthConnectWatch,
                                                   from: bed - 60, to: bed + 7_200, limit: 100)
        XCTAssertEqual(rows.map(\.ts), [bed, bed + 60, bed + 120, bed + 180],
                       "the record without a baseline stores nothing")
        XCTAssertEqual(rows.map(\.raw), [3420, 3420, 3380, 3380], "centi-degrees, as every reader expects")
    }

    func testRespiratoryRateOfTheWatchReachesTheNightNotTheStager() {
        let rows = [RespSample(ts: 1, raw: 14_000, unit: OuraRespScale.unitTag)]
        XCTAssertEqual(OuraRespScale.forVendorRate(rows, deviceId: M.watchDeviceId).count, 1)
        XCTAssertTrue(OuraRespScale.forScoring(rows, deviceId: M.watchDeviceId).isEmpty)
    }

    func testRestingHRNeedsAQuietStretchNotOneReading() {
        // 30 readings five minutes apart at 60, one stray 40 alone, three in a row at 50.
        var hr = (0..<30).map { M.Reading(ts: $0 * 300, value: 60) }
        hr[5] = .init(ts: 1_500, value: 40)
        hr[20] = .init(ts: 6_000, value: 50); hr[21] = .init(ts: 6_300, value: 50); hr[22] = .init(ts: 6_600, value: 50)
        XCTAssertEqual(M.nightRestingHR(start: 0, end: 9_000, heartRate: hr), 50)
        XCTAssertNil(M.nightRestingHR(start: 0, end: 9_000, heartRate: Array(hr.prefix(5))))
    }

    func testNightHRVNeverMixesKinds() {
        let hrv: [M.HRVReading] = [.init(ts: 10, ms: 40, kind: .sdnn), .init(ts: 20, ms: 60, kind: .sdnn),
                                   .init(ts: 30, ms: 30, kind: .rmssd), .init(ts: 99_999, ms: 90, kind: .sdnn)]
        XCTAssertEqual(M.nightHRV(start: 0, end: 100, hrv: hrv), 30)
        XCTAssertEqual(M.nightHRV(start: 0, end: 25, hrv: hrv), 50)
        XCTAssertNil(M.nightHRV(start: 200, end: 300, hrv: hrv))
    }

    func testSessionsCarryStagesBoundsAndNightValues() throws {
        let night = try XCTUnwrap(HealthSleepResolver.resolve(sleepSamples(start: 0)).first)
        let hr = (0..<100).map { M.Reading(ts: $0 * 300, value: 55) }
        let s = try XCTUnwrap(M.sessions(nights: [night], heartRate: hr,
                                         hrv: [.init(ts: 3_600, ms: 48, kind: .sdnn)]).first)
        XCTAssertEqual(s.startTs, 0)
        XCTAssertEqual(s.endTs, 8 * 3_600)
        XCTAssertEqual(s.restingHr, 55)
        XCTAssertEqual(s.avgHrv, 48)
        let stages = AnalyticsEngine.decodeStages(s.stagesJSON)
        XCTAssertEqual(Set(stages.map(\.stage)), ["light", "deep", "rem", "wake"])
        XCTAssertEqual(s.efficiency ?? 0, (8 * 3_600 - 600) / Double(8 * 3_600), accuracy: 1e-9)
        XCTAssertNotNil(AnalyticsEngine.sleepSession(fromProvided: s), "the analysis takes the night as provided")
    }

    // MARK: - Through the store and the analysis

    @MainActor
    func testWatchDaysScoreIntoTheirOwnRowsWithTheirOwnBaseline() async throws {
        let store = try await WhoopStore.inMemory()
        let cal = Calendar.current
        // The newest test day is yesterday, so every day lies wholly in the past whatever the hour: a day that
        // runs on past "now" has only the hours already passed, and in the small hours no Effort yet.
        let today = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: Date()))!
        let days = 10
        var hr: [M.Reading] = [], resp: [M.Reading] = [], hrv: [M.HRVReading] = []
        var sleep: [HealthSleepResolver.Sample] = []
        for back in 1...days {
            let midnight = Int(cal.date(byAdding: .day, value: -back + 1, to: today)!.timeIntervalSince1970)
            let bed = midnight - 2 * 3_600            // 22:00 the evening before
            sleep += sleepSamples(start: bed)
            let nightHr = 50.0 + Double(back % 3)
            for t in stride(from: bed - 6 * 3_600, to: midnight + 16 * 3_600, by: 300) {
                let asleep = t >= bed && t < bed + 8 * 3_600
                hr.append(.init(ts: t, value: asleep ? nightHr : 72))
                if asleep && t % 1_800 == 0 { resp.append(.init(ts: t, value: 14.2)) }
            }
            hrv.append(.init(ts: bed + 2 * 3_600, ms: 50 + Double(back), kind: .sdnn))
            hrv.append(.init(ts: bed + 5 * 3_600, ms: 54 + Double(back), kind: .sdnn))
        }
        let streams = M.streams(heartRate: hr, respiratoryRate: resp, wristTemperatureC: [])
        _ = try await store.insert(streams, deviceId: M.watchDeviceId)
        let nights = HealthSleepResolver.resolve(sleep)
        _ = try await store.upsertSleepSessions(M.sessions(nights: nights, heartRate: hr, hrv: hrv),
                                                deviceId: M.watchDeviceId)

        let profile = UserProfile(weightKg: 75, heightCm: 180, age: 35, sex: "male")
        let summary = await WatchParallelScoring.run(store: store, profile: profile, days: days + 1)
        XCTAssertFalse(summary.scoredDays.isEmpty)

        let rows = try await store.dailyMetrics(deviceId: WatchParallelScoring.computedId,
                                                from: "0000-01-01", to: "9999-12-31")
        let scored = rows.filter { ($0.totalSleepMin ?? 0) > 0 }
        XCTAssertGreaterThanOrEqual(scored.count, days - 2)
        for row in scored {
            XCTAssertEqual(row.totalSleepMin ?? 0, 470, accuracy: 1, "8 h in bed less 10 min awake: \(row.day)")
            XCTAssertNotNil(row.avgHrv)
            XCTAssertNotNil(row.restingHr)
            XCTAssertNotNil(row.strain)
        }
        // Nothing reached the strap's computed namespace.
        let strap = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: "0000-01-01", to: "9999-12-31")
        XCTAssertTrue(strap.isEmpty)
    }

    func testWatchOwnsADayOnlyWhileItIsTheActiveDevice() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(PairedDevice(id: "strap", brand: "WHOOP", model: "MG", sourceKind: .liveBLE,
                                      capabilities: [.hr], status: .active, addedAt: 1, lastSeenAt: 1))
        try registry.add(PairedDevice(id: M.watchDeviceId, brand: "Apple", model: "Apple Watch",
                                      sourceKind: .liveAppleWatch, capabilities: [.hr], status: .paired,
                                      addedAt: 1, lastSeenAt: 1))
        _ = try await store.insert(Streams(hr: [HRSample(ts: 1_000, bpm: 60)]), deviceId: M.watchDeviceId)
        func owner() async throws -> String {
            await DailyAnalysis.resolveDayOwner(day: "2026-12-01", from: 0, to: 5_000, store: store,
                                                devices: try registry.all(),
                                                activeId: try registry.activeDeviceId() ?? "",
                                                registry: registry, fallbackDeviceId: "my-whoop")
        }
        let strapActive = try await owner()
        XCTAssertNotEqual(strapActive, M.watchDeviceId, "a strap day without strap data is never the watch's")
        try registry.setActive(M.watchDeviceId)
        let watchActive = try await owner()
        XCTAssertEqual(watchActive, M.watchDeviceId)
    }

    func testHealthConnectReadingsLandLikeTheWatchs() async throws {
        let store = try await WhoopStore.inMemory()
        let bed = 1_765_000_000
        var hr: [[Double]] = []
        for t in stride(from: bed, to: bed + 8 * 3_600, by: 300) { hr.append([Double(t), 54]) }
        let json = """
        {"hr": \(hr), "hrv": [[\(bed + 3_600), 42, 1]], "resp": [[\(bed + 3_600), 13.5]],
         "sleep": [{"start": \(bed), "end": \(bed + 4 * 3_600), "stage": "light", "source": "com.sec.android.app.shealth"},
                   {"start": \(bed + 4 * 3_600), "end": \(bed + 8 * 3_600), "stage": "rem", "source": "com.sec.android.app.shealth"}],
         "windowStart": \(bed - 86_400), "windowEnd": \(bed + 86_400)}
        """
        let input = try JSONDecoder().decode(HealthPlatformIngest.Input.self, from: Data(json.utf8))
        let r = try await HealthPlatformIngest.ingest(input, deviceId: HealthPlatformDevice.healthConnectWatch, store: store)
        XCTAssertEqual(r.nights, 1)
        XCTAssertEqual(r.heartRate, hr.count)
        let nights = try await store.sleepSessions(deviceId: HealthPlatformDevice.healthConnectWatch,
                                                   from: bed - 86_400, to: bed + 86_400, limit: 10)
        XCTAssertEqual(nights.first?.avgHrv, 42, "Health Connect's RMSSD is the night's HRV")
        XCTAssertEqual(nights.first?.restingHr, 54)
        // A second read without the night replaces it rather than keeping a stale copy.
        var empty = input; empty.sleep = []
        _ = try await HealthPlatformIngest.ingest(empty, deviceId: HealthPlatformDevice.healthConnectWatch, store: store)
        let after = try await store.sleepSessions(deviceId: HealthPlatformDevice.healthConnectWatch,
                                                  from: bed - 86_400, to: bed + 86_400, limit: 10)
        XCTAssertTrue(after.isEmpty)
    }

    func testHealthConnectWatchBecomesActiveOnlyWithoutARealStrap() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        let seed = PairedDevice(id: MetricResolver.whoopSource, brand: "WHOOP", model: "WHOOP",
                                sourceKind: .liveBLE, capabilities: [.hr], status: .active, addedAt: 0, lastSeenAt: 0)
        try registry.add(seed)
        let id = HealthPlatformDevice.healthConnectWatch
        try await HealthPlatformIngest.register(.init(heartRate: 10, nights: 1), deviceId: id, hasHrv: true, store: store)
        XCTAssertEqual(try registry.activeDeviceId(), id, "the empty seeded WHOOP row gives way to the watch")
        XCTAssertEqual(try registry.all().first { $0.id == id }?.sourceKind, .healthConnectWatch)

        // A bound strap keeps its place.
        let other = try await WhoopStore.inMemory()
        let reg2 = DeviceRegistryStore(dbQueue: other.registryWriter)
        var strap = seed; strap.peripheralId = "AA:BB"
        try reg2.add(strap)
        try await HealthPlatformIngest.register(.init(heartRate: 10, nights: 1), deviceId: id, hasHrv: false, store: other)
        XCTAssertEqual(try reg2.activeDeviceId(), MetricResolver.whoopSource)
        XCTAssertNotNil(try reg2.all().first { $0.id == id }, "the watch is still listed, only not active")
    }

    func testAWatchChosenInSetupIsTheDeviceBeforeAnyReading() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        let seed = PairedDevice(id: MetricResolver.whoopSource, brand: "WHOOP", model: "WHOOP",
                                sourceKind: .liveBLE, capabilities: [.hr], status: .active, addedAt: 0, lastSeenAt: 0)
        try registry.add(seed)
        let id = HealthPlatformDevice.appleWatch
        let active = try await HealthPlatformIngest.chooseInSetup(deviceId: id, brand: "Apple", model: "Apple Watch",
                                                                  sourceKind: .liveAppleWatch, store: store)
        XCTAssertTrue(active)
        XCTAssertEqual(try registry.activeDeviceId(), id, "the setup choice holds without an import")
        XCTAssertEqual(try registry.all().first { $0.id == id }?.capabilities, [.hr])
        // Choosing again changes nothing.
        let again = try await HealthPlatformIngest.chooseInSetup(deviceId: id, brand: "Apple", model: "Apple Watch",
                                                                 sourceKind: .liveAppleWatch, store: store)
        XCTAssertTrue(again)

        // A bound strap keeps its place; the watch is listed, not active.
        let other = try await WhoopStore.inMemory()
        let reg2 = DeviceRegistryStore(dbQueue: other.registryWriter)
        var strap = seed; strap.peripheralId = "AA:BB"
        try reg2.add(strap)
        let kept = try await HealthPlatformIngest.chooseInSetup(deviceId: id, brand: "Apple", model: "Apple Watch",
                                                                sourceKind: .liveAppleWatch, store: other)
        XCTAssertFalse(kept)
        XCTAssertEqual(try reg2.activeDeviceId(), MetricResolver.whoopSource)
        XCTAssertNotNil(try reg2.all().first { $0.id == id })
    }

    func testBeatSeriesGivesTheStrapsRMSSD() {
        // Alternating 1000 and 1040 ms: every successive difference is 40 ms, so RMSSD is 40.
        var t = 0.0, times: [Double] = [0]
        for i in 0..<60 { t += i % 2 == 0 ? 1.0 : 1.04; times.append(t) }
        let gaps = Array(repeating: false, count: times.count)
        XCTAssertEqual(HealthStreamMapping.rmssd(beatTimes: times, precededByGap: gaps) ?? 0, 40, accuracy: 0.001)

        // A gap splits the series: the long interval across it never becomes a difference.
        var gapped = times.map { $0 }
        for i in 31..<gapped.count { gapped[i] += 20 }
        var flags = gaps; flags[31] = true
        XCTAssertEqual(HealthStreamMapping.rmssd(beatTimes: gapped, precededByGap: flags) ?? 0, 40, accuracy: 0.001)

        // Too short a series states nothing.
        XCTAssertNil(HealthStreamMapping.rmssd(beatTimes: Array(times.prefix(10)),
                                               precededByGap: Array(gaps.prefix(10))))
    }

    // MARK: - Fixture

    /// An 8-hour watch night from `start`: core, deep early, REM late, two short awakenings.
    private func sleepSamples(start: Int) -> [HealthSleepResolver.Sample] {
        func s(_ a: Int, _ b: Int, _ stage: HealthSleepResolver.Stage) -> HealthSleepResolver.Sample {
            .init(start: Date(timeIntervalSince1970: Double(start + a * 60)),
                  end: Date(timeIntervalSince1970: Double(start + b * 60)),
                  source: "com.apple.health.watch", isWatch: true, stage: stage)
        }
        return [s(0, 480, .inBed),
                s(0, 60, .core), s(60, 150, .deep), s(150, 155, .awake), s(155, 300, .core),
                s(300, 305, .awake), s(305, 400, .rem), s(400, 440, .core), s(440, 480, .rem)]
    }
}
