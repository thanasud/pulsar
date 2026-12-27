import Foundation
import XCTest
import StrandAnalytics
import StrandCore
import WhoopStore
@testable import NoopCore

/// `today.snapshot` is Android's door to the block the iPhone's Today, widget and watch build their rings from
/// (`TodaySnapshot`). These hold the op to that block over a real store, so Android cannot read rings the
/// iPhone would not show.
@MainActor
final class CoreTodaySnapshotTests: XCTestCase {

    private func reader(_ store: WhoopStore) -> StoreReader {
        StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
    }

    private func row(_ day: String, sleep: Double? = nil, efficiency: Double? = nil, hrv: Double? = nil,
                     recovery: Double? = nil, strain: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: efficiency, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: hrv, recovery: recovery, strain: strain,
                    exerciseCount: nil)
    }

    /// Noon, so the logical day and the calendar day agree whatever the zone.
    private let now: Date = {
        var c = DateComponents(); c.year = 2026; c.month = 6; c.day = 17; c.hour = 12
        return Calendar.current.date(from: c)!
    }()

    private func key(_ offset: Int) -> String {
        StoreReader.localDayKey(now.addingTimeInterval(Double(offset) * 86_400))
    }

    /// Seven scored nights with HRV before an unscored today, so a missing Charge is a carry.
    private func seedCarry(_ store: WhoopStore) async throws {
        var rows = (1...7).reversed().map { row(key(-$0), hrv: 60, recovery: 50 + Double(8 - $0), strain: 9) }
        rows.append(row(key(0), sleep: 420, efficiency: 0.9, hrv: 58, strain: 3))
        _ = try await store.upsertDailyMetrics(rows, deviceId: "my-whoop")
    }

    func testTodayMatchesTheSnapshotBuiltFromTheSameReads() async throws {
        let store = try await WhoopStore.inMemory()
        try await seedCarry(store)
        let r = reader(store)
        let snap = await CoreTodaySnapshot.snapshot(reader: r, day: nil, hrvEpoch: 0, recoveryEpoch: 0, now: now)
        let days = await CoreRead.dailyRows(from: key(-CoreTodaySnapshot.windowDays), to: key(1), reader: r)
        let expected = TodaySnapshot(days: days, logicalKey: key(0), localKey: key(0), importedRest: nil,
                                     restTraits: await r.restTraits(from: key(-CoreTodaySnapshot.windowDays),
                                                                    to: key(1)),
                                     restSeries: [], hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(snap.charge, expected.charge)
        XCTAssertEqual(snap.charge, .carried(pct: 57, day: key(-1), anchorDay: key(0)))
        XCTAssertEqual(snap.rest, expected.rest)
        XCTAssertNotNil(snap.rest, "the night is rebuilt from today's own row")
        XCTAssertEqual(snap.storedEffort, 3)

        let out = CoreTodaySnapshot.out(snap)
        XCTAssertEqual(out.day, key(0))
        XCTAssertTrue(out.isToday)
        XCTAssertEqual(out.chargeState, "carried")
        XCTAssertEqual(out.charge, 57)
        XCTAssertEqual(out.carriedDay, key(-1))
        XCTAssertEqual(out.carriedStale, false)
        XCTAssertEqual(out.effort, 3)
    }

    /// The first nights: Android's widgets say how many are left, as the iPhone's do.
    func testANewWearersAnswerNamesTheNightsLeft() async throws {
        let store = try await WhoopStore.inMemory()
        let snap = await CoreTodaySnapshot.snapshot(reader: reader(store), day: nil, hrvEpoch: 0, recoveryEpoch: 0, now: now)
        let out = CoreTodaySnapshot.out(snap)
        XCTAssertEqual(out.chargeState, "calibrating")
        XCTAssertEqual(out.nightsLeft, snap.charge.nightsLeft)
        XCTAssertNotNil(out.nightsLeft)
    }

    func testARecalibrationKeepsTheOldBaselinesChargeOffToday() async throws {
        let store = try await WhoopStore.inMemory()
        try await seedCarry(store)
        // Recalibrated today: yesterday's Charge belongs to the old baseline.
        let epoch = now.timeIntervalSince1970
        let snap = await CoreTodaySnapshot.snapshot(reader: reader(store), day: nil, hrvEpoch: 0,
                                                    recoveryEpoch: epoch, now: now)
        XCTAssertNil(snap.charge.pct)
        XCTAssertEqual(CoreTodaySnapshot.out(snap).chargeState, "noData")
    }

    func testAPastDayShowsItsOwnFiguresOnly() async throws {
        let store = try await WhoopStore.inMemory()
        try await seedCarry(store)
        _ = try await store.upsertDailyMetrics([row(key(-9), sleep: 400, efficiency: 0.85, strain: 7)],
                                               deviceId: "my-whoop")
        let out = CoreTodaySnapshot.out(await CoreTodaySnapshot.snapshot(
            reader: reader(store), day: key(-9), hrvEpoch: 0, recoveryEpoch: 0, now: now))
        XCTAssertEqual(out.day, key(-9))
        XCTAssertFalse(out.isToday)
        XCTAssertEqual(out.chargeState, "noData", "a past day never carries")
        XCTAssertEqual(out.effort, 7)
        XCTAssertNotNil(out.rest)
    }

    func testTheBridgeAnswersTheOp() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("todaysnap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            ShadowSession.stop()
            try? FileManager.default.removeItem(at: dir)
        }
        XCTAssertEqual(ShadowSession.start(path: dir.appendingPathComponent("core.sqlite").path,
                                           deviceId: "my-whoop"), 0)
        let store = try XCTUnwrap(ShadowSession.storeAndPath?.0)
        let today = LogicalDay.key(Date())
        _ = try await store.upsertDailyMetrics([row(today, recovery: 71, strain: 4)], deviceId: "my-whoop")
        let json = await CoreCall.run("today.snapshot", #"{"hrvEpoch":0,"recoveryEpoch":0}"#)
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(o["day"] as? String, today)
        XCTAssertEqual(o["isToday"] as? Bool, true)
        XCTAssertEqual(o["chargeState"] as? String, "scored")
        XCTAssertEqual(o["charge"] as? Double, 71)
        XCTAssertEqual(o["storedEffort"] as? Double, 4)
    }

    // MARK: - Forge round 2026-12-17

    /// `today.effortTarget` is the core's one target: the advice first, Charge's band otherwise, none when carried.
    func testTheEffortTargetOpReadsTheOneResolver() {
        XCTAssertEqual(CoreTodaySnapshot.target(["adviceLow": 20.0, "adviceHigh": 40.0, "charge": 80.0]),
                       .init(low: 20, high: 40))
        let band = EffortTargetBand.stored(14...18)
        XCTAssertEqual(CoreTodaySnapshot.target(["charge": 80.0]), .init(low: band.lowerBound, high: band.upperBound))
        XCTAssertEqual(CoreTodaySnapshot.target(["adviceLow": 20.0, "adviceHigh": 40.0, "charge": 80.0, "carried": true]),
                       .init(low: nil, high: nil))
        XCTAssertEqual(CoreTodaySnapshot.target([:]), .init(low: nil, high: nil))
    }
}
