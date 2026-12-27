import XCTest
import StrandAnalytics
import WhoopStore
@testable import StrandCore

/// What the Trends page reads (`TrendsPageRead`) and which events it marks. Synthetic rows throughout.
final class TrendsPageReadTests: XCTestCase {
    private func stamp(_ day: String) -> Int { Int(StoreReader.localDay(fromKey: day)!.timeIntervalSince1970) + 43_200 }
    private func strap(_ id: String, _ day: String, sleep: Bool = true, kind: SourceKind = .liveBLE) -> PairedDevice {
        PairedDevice(id: id, brand: "WHOOP", model: "WHOOP 5.0", nickname: nil, sourceKind: kind,
                     capabilities: sleep ? [.hr, .sleep] : [.hr], status: .active, addedAt: stamp(day), lastSeenAt: stamp(day))
    }

    func testOnlyASecondSleepTrackerAfterTheFirstDayIsAStrapChange() {
        let devices = [strap("a", "2026-06-01"), strap("chest", "2026-07-01", sleep: false),
                       strap("file", "2026-07-02", kind: .fileImport), strap("b", "2026-08-15")]
        let marks = TrendsPageRead.strapChanges(devices, firstDataDay: "2026-06-01")
        XCTAssertEqual(marks, [TrendsMarker(kind: .strapChange, firstDay: "2026-08-15", detail: "WHOOP 5.0")])
        XCTAssertTrue(TrendsPageRead.strapChanges(devices, firstDataDay: "2026-09-01").isEmpty)
    }

    func testJournalAnswersBecomeStretchesAndANoDoesNot() {
        func said(_ day: String, _ key: String, _ yes: Bool = true) -> JournalEntry {
            JournalEntry(day: day, question: key, answeredYes: yes, notes: nil)
        }
        let marks = TrendsPageRead.journalMarkers([said("2026-09-01", "sick"), said("2026-09-02", "sick"),
                                                   said("2026-09-03", "sick", false), said("2026-09-05", "alcohol"),
                                                   said("2026-09-06", "caffeine")])
        XCTAssertEqual(marks, [TrendsMarker(kind: .sick, firstDay: "2026-09-01", lastDay: "2026-09-02"),
                               TrendsMarker(kind: .alcohol, firstDay: "2026-09-05")])
    }

    func testAPlannedTripIsNoMoveUntilThePhoneMoved() {
        let ahead = JetLag.planned(homeOffsetMinutes: 60, destinationOffsetMinutes: -300, startDay: "2026-10-15", now: 0)
        XCTAssertTrue(TrendsPageRead.timeZoneMoves(.init(trip: ahead), today: "2026-10-10").isEmpty)
        let body = JetLag.Body(offsetMinutes: 60, usualOffsetMinutes: 60, usualUntil: 0, day: "2026-09-20")
        XCTAssertEqual(TrendsPageRead.timeZoneMoves(.init(trip: ahead, body: body), today: "2026-10-10"),
                       [TrendsMarker(kind: .timeZone, firstDay: "2026-09-20")])
    }

    func testTheReadTakesTheStoredValues() async throws {
        let store = try await WhoopStore.inMemory()
        let days = (0..<40).map { WeeklyDigestEngine.addDays("2026-09-01", $0) }
        _ = try await store.upsertDailyMetrics(days.enumerated().map { i, day in
            DailyMetric(day: day, totalSleepMin: 420, efficiency: 90, deepMin: 80, remMin: 90, lightMin: 250, disturbances: 3,
                        restingHr: 55, avgHrv: 60, recovery: Double(40 + i), strain: 50, exerciseCount: 0, spo2Pct: 97,
                        skinTempDevC: 0.1, respRateBpm: 14)
        }, deviceId: "my-whoop")
        _ = try await store.upsertMetricSeries(days.map { MetricPoint(day: $0, key: "sleep_performance", value: 88) }, deviceId: "my-whoop")
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
        let input = await TrendsPageRead.input(reader: reader, today: days[39])
        XCTAssertEqual(input.scores.charge[days[39]], 79)
        XCTAssertEqual(input.scores.rest.count, 40)
        XCTAssertEqual(input.values("rhr")[days[0]], 55)
        XCTAssertEqual(input.dataDays.count, 40)
        XCTAssertNil(input.vo2max)
        XCTAssertFalse(input.isEmpty)
    }
}
