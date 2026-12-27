import XCTest
@testable import StrandCore
import WhoopStore

final class AppointmentReportTests: XCTestCase {
    private let all = Set(AppointmentReport.Part.allCases)

    private func reader() async throws -> StoreReader {
        StoreReader(store: try await WhoopStore.inMemory(), activeDeviceId: "my-whoop", registeredWhoopIds: [])
    }
    private func lab(_ key: String, _ day: String, _ at: Int, _ value: Double?, unit: String = "mmol/L", text: String? = nil,
                     category: String = "bloodPanel", reference: String? = nil) -> LabMarkerRow {
        LabMarkerRow(id: "\(key)-\(at)", deviceId: "my-whoop", markerKey: key, category: category, day: day, takenAt: at,
                     value: value, valueText: text, unit: unit, source: "manual", note: "a private note", referenceText: reference)
    }
    private func took(_ id: String, _ day: String, _ amount: Double?, unit: String? = "mg", answer: Bool = true) -> JournalEvent {
        JournalEvent(behaviourId: id, day: day, amount: amount, unit: amount == nil ? nil : unit, answer: answer,
                     source: JournalEvent.Source.manual, createdTs: 1, updatedTs: 1)
    }

    func testNothingIsInTheReportUntilTheWearerAddsIt() async throws {
        XCTAssertEqual(AppointmentReport.Part.chosen(nil), [])
        XCTAssertEqual(AppointmentReport.Part.chosen("labs,gone,weight"), [.labs, .weight])
        XCTAssertEqual(AppointmentReport.Part.stored([.labs, .weight]), "weight,labs")
        let content = await AppointmentReport.read(reader: try await reader(), parts: [], from: "2026-11-01", to: "2026-11-30",
                                                   languageTag: "en")
        XCTAssertEqual(content.sections, [])
    }

    func testAPartWithoutEntriesIsNamedEmpty() async throws {
        let content = await AppointmentReport.read(reader: try await reader(), parts: all, from: "2026-11-01", to: "2026-11-30",
                                                   languageTag: "en")
        XCTAssertEqual(content.sections.map(\.part), [.weight, .bloodPressure, .labs, .medication])
        XCTAssertTrue(content.sections.allSatisfy(\.rows.isEmpty))
    }

    func testWeightAndBloodPressureStayInsideTheRange() async throws {
        let r = try await reader()
        try await r.store.upsertMetricSeries([
            MetricPoint(day: "2026-10-31", key: "weight", value: 120), MetricPoint(day: "2026-11-02", key: "weight", value: 82),
            MetricPoint(day: "2026-11-20", key: "weight", value: 80),
        ], deviceId: "apple-health")
        try await r.store.replaceHealthBloodPressureSnapshot([
            HealthBloodPressure(id: "a", takenAt: 1, day: "2026-10-30", systolic: 190, diastolic: 110),
            HealthBloodPressure(id: "b", takenAt: 2, day: "2026-11-03", systolic: 130, diastolic: 84),
            HealthBloodPressure(id: "c", takenAt: 3, day: "2026-11-09", systolic: 120, diastolic: 78),
            HealthBloodPressure(id: "d", takenAt: 4, day: "2026-12-01", systolic: 100, diastolic: 60),
        ], source: "apple-health", from: "0000-01-01", to: "9999-12-31")
        let content = await AppointmentReport.read(reader: r, parts: [.weight, .bloodPressure], from: "2026-11-01", to: "2026-11-30",
                                                   languageTag: "en")
        let weight = try XCTUnwrap(content.sections.first?.rows.first)
        XCTAssertEqual(weight.count, 2)
        XCTAssertEqual(weight.average, 81)
        XCTAssertEqual(weight.high, .init(day: "2026-11-02", value: 82))
        XCTAssertEqual(weight.latest, .init(day: "2026-11-20", value: 80))
        let pressure = try XCTUnwrap(content.sections.last).rows
        XCTAssertEqual(content.sections.map(\.entries), [2, 2])
        XCTAssertEqual(pressure.map(\.name), ["Systolic", "Diastolic"])
        XCTAssertEqual(pressure.map(\.average), [125, 81])
        XCTAssertEqual(pressure.map(\.low), [.init(day: "2026-11-09", value: 120), .init(day: "2026-11-09", value: 78)])
    }

    func testLabValuesInTwoUnitsAreNeverAveragedTogether() {
        let rows = AppointmentReport.labs([
            lab("ldl", "2026-01-05", 1, 3.0, reference: "< 3.0"), lab("ldl", "2026-06-05", 2, 2.5), lab("ldl", "2026-09-05", 3, 100, unit: "mg/dL"),
            lab("my_marker", "2026-02-01", 4, nil, unit: "", text: "negative", category: "other"),
        ])
        XCTAssertEqual(rows.map(\.name), ["LDL cholesterol", "LDL cholesterol", "My marker"])
        let ldl = rows.first { $0.unit == "mmol/L" }
        XCTAssertEqual(ldl?.average, 2.75)
        XCTAssertEqual(ldl?.reference, "< 3.0")
        let single = rows.first { $0.unit == "mg/dL" }
        XCTAssertNil(single?.average, "one reading has no average")
        XCTAssertNil(single?.low)
        XCTAssertEqual(rows.last?.latest, AppointmentReport.Figure(day: "2026-02-01", value: nil, text: "negative"))
    }

    func testMedicationDaysAreCountedOnceWithTheirStretches() async throws {
        let r = try await reader()
        let id = try XCTUnwrap(JournalBehaviourCatalog.all.first { $0.category == .medication }).id
        try await r.store.upsertJournalEvents([
            took(id, "2026-11-01", 200), took(id, "2026-11-02", 200), took(id, "2026-11-02", 200), took(id, "2026-11-03", nil),
            took(id, "2026-11-04", nil, answer: false), took(id, "2026-11-10", 100), took("caffeine", "2026-11-05", 80),
        ])
        let content = await AppointmentReport.read(reader: r, parts: [.medication], from: "2026-11-01", to: "2026-11-30", languageTag: "en")
        let row = try XCTUnwrap(content.sections.first?.rows.first)
        XCTAssertEqual(content.sections.first?.rows.count, 1)
        XCTAssertEqual(row.count, 4)
        XCTAssertEqual(row.stretches, [.init(from: "2026-11-01", to: "2026-11-03"), .init(from: "2026-11-10", to: "2026-11-10")])
        XCTAssertEqual(row.high, .init(day: "2026-11-02", value: 400), "two doses on one day are that day's amount")
        XCTAssertEqual(row.low, .init(day: "2026-11-10", value: 100))
        XCTAssertEqual(row.unit, "mg")
    }

    func testAnAmountInTwoUnitsIsLeftOut() {
        let entry = JournalBook.entries(settings: [], recentlyAnswered: [], languageTag: "en")
            .first { $0.category == JournalBehaviourCategory.medication.rawValue }!
        let days = [JournalObservation(day: "2026-11-01", behaviourId: entry.id, answer: true, amount: 1, unit: "tablets", provenance: .wearer),
                    JournalObservation(day: "2026-11-02", behaviourId: entry.id, answer: true, amount: 200, unit: "mg", provenance: .wearer)]
        let row = AppointmentReport.medication(days, entries: [entry], languageTag: "en").first
        XCTAssertEqual(row?.count, 2)
        XCTAssertNil(row?.average)
        XCTAssertEqual(row?.unit, "")
    }

    func testDecimalsFollowTheNumbers() {
        XCTAssertEqual(AppointmentReport.decimals([1, 20]), 0)
        XCTAssertEqual(AppointmentReport.decimals([1.5, 20]), 1)
        XCTAssertEqual(AppointmentReport.decimals([1.55]), 2)
    }
}
