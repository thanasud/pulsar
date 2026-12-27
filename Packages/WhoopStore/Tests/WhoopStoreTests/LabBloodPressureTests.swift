import XCTest
import GRDB
@testable import WhoopStore

/// Blood pressure from the phone's health store beside the wearer's own entries: read-only, never over a typed value
/// and never twice.
final class LabBloodPressureTests: XCTestCase {
    private let strap = "my-whoop"
    private func typed(_ day: String, _ at: Int, _ sys: Double, _ dia: Double) -> [LabMarkerRow] {
        [("bp_systolic", sys), ("bp_diastolic", dia)].map { key, value in
            LabMarkerRow(id: "\(key)-\(at)", deviceId: strap, markerKey: key, category: "bloodPressure", day: day, takenAt: at,
                         value: value, valueText: nil, unit: "mmHg", source: "manual", note: "left arm", referenceText: nil)
        }
    }
    private func health(_ id: String, _ day: String, _ at: Int, _ sys: Double, _ dia: Double) -> HealthBloodPressure {
        HealthBloodPressure(id: id, takenAt: at, day: day, systolic: sys, diastolic: dia)
    }
    /// The day's value every chart and comparison reads.
    private func projected(_ store: WhoopStore, _ key: String) async throws -> [String: Double] {
        let points = try await store.metricSeries(deviceId: WhoopStore.labBookSourceId, key: key, from: "2020-01-01", to: "2030-01-01")
        return Dictionary(uniqueKeysWithValues: points.map { ($0.day, $0.value) })
    }

    func testTypedReadingsStayAndWinTheirDay() async throws {
        let store = try await WhoopStore.inMemory()
        let mine = typed("2026-12-01", 1_000, 128, 82)
        try await store.upsertLabMarkers(mine)
        let changed = try await store.replaceHealthBloodPressureSnapshot(
            [health("a", "2026-12-01", 2_000, 140, 90), health("b", "2026-12-02", 3_000, 118, 76)],
            source: "apple-health", from: "2026-11-01", to: "2026-12-31")
        XCTAssertTrue(changed)
        let kept = try await store.labMarkers(deviceId: strap, category: "bloodPressure")
        XCTAssertEqual(Set(kept.map(\.id)), Set(mine.map(\.id)))
        let systolic = try await projected(store, "bp_systolic")
        XCTAssertEqual(systolic, ["2026-12-01": 128, "2026-12-02": 118])

        // Entering one more for the imported day takes it over; deleting it gives the imported one back.
        let late = typed("2026-12-02", 900, 121, 79)
        try await store.upsertLabMarkers(late)
        let over = try await projected(store, "bp_systolic")
        XCTAssertEqual(over["2026-12-02"], 121)
        for row in late { _ = try await store.deleteLabMarker(id: row.id) }
        let back = try await projected(store, "bp_systolic")
        XCTAssertEqual(back["2026-12-02"], 118)
    }

    func testTheSameReadingIsNotListedTwice() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLabMarkers(typed("2026-12-01", 43_200, 128, 82))
        // The cuff's app holds the reading that was also typed, and a second one with the same numbers later that day.
        try await store.replaceHealthBloodPressureSnapshot(
            [health("a", "2026-12-01", 30_000, 128, 82), health("b", "2026-12-01", 70_000, 128, 82)],
            source: "health-connect", from: "2026-12-01", to: "2026-12-01")
        let course = try await store.bloodPressureCourse(deviceId: strap)
        XCTAssertEqual(course.readings.map(\.imported), [false, true])
        let rows = try await store.labRecords(deviceId: strap, category: "bloodPressure")
        XCTAssertEqual(rows.count, 4)
        let other = try await store.labRecords(deviceId: strap, category: "bloodPanel")
        XCTAssertTrue(other.isEmpty)
    }

    func testAnImportIsRepeatableAndFollowsDeletionsInItsWindowOnly() async throws {
        let store = try await WhoopStore.inMemory()
        let all = [health("a", "2026-10-01", 1_000, 120, 80), health("b", "2026-12-01", 2_000, 130, 85)]
        try await store.replaceHealthBloodPressureSnapshot(all, source: "health-connect", from: "2026-01-01", to: "2026-12-31")
        let again = try await store.replaceHealthBloodPressureSnapshot(all, source: "health-connect", from: "2026-01-01", to: "2026-12-31")
        XCTAssertFalse(again)
        // Health Connect without its history permission hands out the last 30 days: older ones stay.
        try await store.replaceHealthBloodPressureSnapshot([], source: "health-connect", from: "2026-11-15", to: "2026-12-31")
        let left = try await store.bloodPressureCourse(deviceId: strap)
        XCTAssertEqual(left.readings.map(\.day), ["2026-10-01"])
        let day = try await projected(store, "bp_diastolic")
        XCTAssertEqual(day, ["2026-10-01": 80])

        try await store.upsertLabMarkers(typed("2026-10-02", 9_000, 125, 81))
        try await store.removeHealthBloodPressure(source: "health-connect")
        let mine = try await store.bloodPressureCourse(deviceId: strap)
        XCTAssertEqual(mine.readings.map(\.imported), [false])
        let refused = try await store.replaceHealthBloodPressureSnapshot([], source: "manual", from: "2026-01-01", to: "2026-12-31")
        XCTAssertFalse(refused)
    }

    func testAReadingMovedIntoTheWindowLeavesNothingOnItsOldDay() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.replaceHealthBloodPressureSnapshot([health("a", "2026-10-01", 1_000, 120, 80)],
                                                           source: "health-connect", from: "2026-01-01", to: "2026-12-31")
        try await store.replaceHealthBloodPressureSnapshot([health("a", "2026-12-01", 2_000, 120, 80)],
                                                           source: "health-connect", from: "2026-11-15", to: "2026-12-31")
        let systolic = try await projected(store, "bp_systolic")
        XCTAssertEqual(systolic, ["2026-12-01": 120])
    }

    func testUnreadableNumbersStayOutAndTheAxisHoldsEveryReading() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.replaceHealthBloodPressureSnapshot(
            [health("kpa", "2026-12-01", 1_000, 17, 11), health("swapped", "2026-12-01", 2_000, 80, 120),
             health("ok", "2026-12-01", 3_000, 141, 79)],
            source: "apple-health", from: "2026-12-01", to: "2026-12-01")
        let course = try await store.bloodPressureCourse(deviceId: strap)
        XCTAssertEqual(course.readings.map(\.systolic), [141])
        XCTAssertEqual(course.ticks, [60, 80, 100, 120, 140, 160])
        XCTAssertEqual(BloodPressureCourse(readings: []).ticks, [])
        let later = try await store.bloodPressureCourse(deviceId: strap, from: "2026-12-02")
        XCTAssertTrue(later.readings.isEmpty)
    }
}
