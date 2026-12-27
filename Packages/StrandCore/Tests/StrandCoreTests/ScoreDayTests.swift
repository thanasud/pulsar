import XCTest
import StrandAnalytics
import WhoopStore
@testable import StrandCore

/// A past day of a score page says what was known on that day (`ScoreDayRead`).
final class ScoreDayTests: XCTestCase {
    private let strap = "my-whoop"
    private let last = "2026-06-30"
    private func day(_ back: Int) -> String { HealthspanWindow.dayKey(last, plus: -back) }

    /// Nights that wander, so a baseline taken elsewhere gives other figures.
    private func row(_ day: String, _ i: Int, recovery: Double? = 60) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 420 + Double(i % 5) * 12, efficiency: 0.9, deepMin: 80, remMin: 90,
                    lightMin: 250, disturbances: 3, restingHr: 50 + (i * 7) % 9, avgHrv: 45 + Double((i * 13) % 23),
                    recovery: recovery, strain: 40 + Double(i % 7) * 5, exerciseCount: 0,
                    skinTempDevC: Double(i % 4) / 10, respRateBpm: 14 + Double(i % 6) / 5)
    }

    private func reader(_ rows: [DailyMetric]) async throws -> (StoreReader, WhoopStore) {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: strap, mac: nil, name: "WHOOP")
        try await store.upsertDevice(id: strap + "-noop", mac: nil, name: "NOOP")
        try await store.upsertDailyMetrics(rows, deviceId: strap + "-noop")
        return (StoreReader(store: store, activeDeviceId: strap, registeredWhoopIds: [strap]), store)
    }

    private func charge(_ r: StoreReader, _ day: String, epoch: Double = 0) async -> ScoreDay {
        await ScoreDayRead.read(reader: r, kind: .charge, day: day, hrvEpoch: epoch, recoveryEpoch: epoch)
    }

    func testForTodayItIsTheAnswerTheChargePageAlreadyGives() async throws {
        let rows = (0..<100).map { row(day($0), $0) }
        let (r, _) = try await reader(rows)
        let page = await charge(r, last)
        // What `Repository.chargeBaselines` and `ChargeBreakdownFormat.compute` do for today.
        let known = ChargeBaselines.resolve(imported: [], own: rows, scoredDay: last, hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(page.baselines, known)
        let days = await r.dailyRows(from: day(119), to: last)
        let traits = await r.restTraits(from: day(119), to: last)
        let rest = TodaySnapshot.restValue(day: last, days: days, importedPct: nil, restTraits: traits)
        let today = try XCTUnwrap(ChargeReading.breakdown(row: rows[0], baselines: known, restScore: rest))
        XCTAssertFalse(today.drivers.isEmpty)
        XCTAssertEqual(page.drivers, today.drivers)
        XCTAssertEqual(page.confidence, today.confidence)
        XCTAssertEqual(page.score, 60)
        XCTAssertNil(page.missing)
    }

    /// The day read when it was the newest one, and read again after thirty very different days arrived.
    func testLaterDaysCannotChangeIt() async throws {
        let past = day(30)
        let known = (30..<130).map { row(day($0), $0) }
        let (before, _) = try await reader(known)
        let (after, store) = try await reader(known)
        try await store.upsertDailyMetrics((0..<30).map {
            // Far from the nights before, yet near enough that the baseline follows them instead of rejecting them.
            DailyMetric(day: day($0), totalSleepMin: 300, efficiency: 0.7, deepMin: 40, remMin: 50, lightMin: 210,
                        disturbances: 9, restingHr: 62, avgHrv: 80, recovery: 90, strain: 95, exerciseCount: 4,
                        skinTempDevC: 1, respRateBpm: 16)
        }, deviceId: strap + "-noop")
        for kind in ScoreDay.Kind.allCases {
            let a = await ScoreDayRead.read(reader: before, kind: kind, day: past, hrvEpoch: 0, recoveryEpoch: 0)
            let b = await ScoreDayRead.read(reader: after, kind: kind, day: past, hrvEpoch: 0, recoveryEpoch: 0)
            XCTAssertEqual(a.score, b.score)
            XCTAssertNotNil(a.score, "\(kind)")
            XCTAssertEqual(a.baselines, b.baselines)
            XCTAssertEqual(a.drivers, b.drivers)
            XCTAssertEqual(a.before, b.before)
            XCTAssertEqual(a.chart, b.chart)
            XCTAssertEqual(a.chart.last?.day, past)
            XCTAssertEqual(a.factors, b.factors)
        }
        // And it is not today's baseline: those thirty days moved it far away.
        let page = await charge(after, past), today = await charge(after, last)
        let then = try XCTUnwrap(page.baselines), now = try XCTUnwrap(today.baselines)
        XCTAssertGreaterThan(now.hrv.baseline - then.hrv.baseline, 10)
    }

    func testARecalibrationMadeLaterHadNotHappenedYet() async throws {
        let (r, _) = try await reader((0..<100).map { row(day($0), $0) })
        let epoch = try XCTUnwrap(StoreReader.localDay(fromKey: day(10))).timeIntervalSince1970 + 9 * 3_600
        let untouched = await charge(r, day(20)), past = await charge(r, day(20), epoch: epoch)
        XCTAssertEqual(past.baselines, untouched.baselines)
        XCTAssertFalse(past.drivers.isEmpty)
        // On the day itself and after it, the nights before it are gone, as on today's page.
        let onTheDay = await charge(r, day(10), epoch: epoch)
        XCTAssertEqual(onTheDay.baselines?.hrv.nValid, 0)
        let soonAfter = await charge(r, day(7), epoch: epoch)
        XCTAssertLessThan(try XCTUnwrap(soonAfter.baselines).hrv.nValid, 4)
    }

    func testADayWithoutAFigureSaysWhy() async throws {
        var rows = (5..<60).map { row(day($0), $0) }
        rows[5] = DailyMetric(day: day(10), totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                              disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: 12, exerciseCount: 0)
        rows[54] = row(day(59), 59, recovery: nil)
        rows[6] = row(day(11), 11, recovery: nil)
        let (r, _) = try await reader(rows)
        let nothing = await charge(r, day(2)), noNight = await charge(r, day(10)), early = await charge(r, day(59)),
            unscored = await charge(r, day(11))
        XCTAssertEqual(nothing.missing, .nothing)
        XCTAssertEqual(noNight.missing, .notMeasured)
        XCTAssertEqual(early.missing, .learning)
        XCTAssertEqual(unscored.missing, .notScored)
        XCTAssertTrue(unscored.drivers.isEmpty, "a Charge that was never given is not explained")
    }

    func testTheArrowsSkipDaysWithoutAFigureAndStopAtToday() {
        let scored = ["2026-06-01", "2026-06-02", "2026-06-05", "2026-06-09"]
        func nav(_ day: String) -> ScoreDayNavigation {
            ScoreDayNavigation(day: day, today: "2026-06-10", scored: scored, firstDay: "2026-05-30")
        }
        XCTAssertEqual(nav("2026-06-10").previousDay, "2026-06-09")
        XCTAssertNil(nav("2026-06-10").nextDay)
        XCTAssertEqual(nav("2026-06-05").previousDay, "2026-06-02")
        XCTAssertEqual(nav("2026-06-05").nextDay, "2026-06-09")
        XCTAssertEqual(nav("2026-06-03").nextDay, "2026-06-05")
        XCTAssertEqual(nav("2026-06-09").nextDay, "2026-06-10", "today is always reachable, scored or not")
        XCTAssertNil(nav("2026-06-01").previousDay)
        XCTAssertNil(nav("2026-06-12").nextDay, "never past today")
        XCTAssertEqual(nav("2026-06-12").previousDay, "2026-06-09")
    }

    func testAPastEffortKeepsTheRangeItsOwnChargeAllowed() async throws {
        let (r, _) = try await reader((0..<20).map { row(day($0), $0, recovery: $0 == 4 ? 80 : 20) })
        let page = await ScoreDayRead.read(reader: r, kind: .effort, day: day(4), hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(page.target, EffortTargetBand.stored(14...18))
        XCTAssertEqual(page.chart.last?.target, page.target)
        XCTAssertEqual(page.score, row(day(4), 4).strain)
    }

    func testAPastNightNamesItsSharesAgainstTheUsual() async throws {
        let (r, store) = try await reader((0..<30).map { row(day($0), $0) })
        let nights: [CachedSleepSession] = try (0..<30).map { back in
            let midnight = Int(try XCTUnwrap(StoreReader.localDay(fromKey: day(back))).timeIntervalSince1970)
            return CachedSleepSession(startTs: midnight - 3_600, endTs: midnight + 7 * 3_600, efficiency: 0.9,
                                      restingHr: 50, avgHrv: 50,
                                      stagesJSON: #"{"light":250,"deep":80,"rem":90,"awake":60}"#)
        }
        _ = try await store.upsertSleepSessions(nights, deviceId: strap + "-noop")
        let page = await ScoreDayRead.read(reader: r, kind: .rest, day: day(3), hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(page.night?.asleepMin, 420)
        XCTAssertEqual(page.factors.map(\.kind), [.need, .efficiency, .steadiness, .restorative])
        let efficiency = try XCTUnwrap(page.factors.first { $0.kind == .efficiency })
        XCTAssertEqual(efficiency.value, 87.5, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(efficiency.usual), 90, accuracy: 0.1)
        XCTAssertEqual(efficiency.direction, -1)
        XCTAssertEqual(try XCTUnwrap(page.factors.first { $0.kind == .steadiness }).value, 100, accuracy: 0.1)
    }
}
