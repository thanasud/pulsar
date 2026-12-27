import Foundation
import GRDB

/// One blood pressure reading as Apple Health or Health Connect holds it: both numbers of one measurement.
public struct HealthBloodPressure: Sendable, Equatable, Codable {
    /// The record's own id in the health store.
    public let id: String
    public let takenAt: Int
    /// The local day it was measured on.
    public let day: String
    public let systolic: Double
    public let diastolic: Double

    public init(id: String, takenAt: Int, day: String, systolic: Double, diastolic: Double) {
        self.id = id; self.takenAt = takenAt; self.day = day; self.systolic = systolic; self.diastolic = diastolic
    }

    /// A number no cuff shows is a typing slip or another unit (kPa); it stays out rather than bending the chart.
    /// The limits are an assumption about what a monitor can display, not a judgement about a reading.
    var isReadable: Bool {
        (40...300).contains(systolic) && (20...200).contains(diastolic) && diastolic < systolic && !id.isEmpty && !day.isEmpty
    }
}

/// Both numbers of one reading, wherever it came from.
public struct BloodPressureReading: Sendable, Equatable, Codable {
    public let takenAt: Int
    public let day: String
    public let systolic: Double
    public let diastolic: Double
    /// From the phone's health store, not typed into NOOP.
    public let imported: Bool
}

/// The course of the readings and the mmHg axis both phones draw it on.
public struct BloodPressureCourse: Sendable, Equatable, Codable {
    public let readings: [BloodPressureReading]
    /// Round lines every 20 mmHg that hold every reading; empty without a reading.
    public let ticks: [Int]

    public init(readings: [BloodPressureReading]) {
        self.readings = readings
        guard let low = readings.map(\.diastolic).min(), let high = readings.map(\.systolic).max() else { ticks = []; return }
        let from = Int((low / 20).rounded(.down)) * 20
        let to = max(Int((high / 20).rounded(.up)) * 20, from + 20)
        ticks = Array(stride(from: from, through: to, by: 20))
    }
}

extension WhoopStore {
    static let systolicKey = "bp_systolic"
    static let diastolicKey = "bp_diastolic"
    /// The sources whose rows the import owns. Everything else was entered in NOOP and is never touched here.
    public static let healthMarkerSources = ["apple-health", "health-connect"]

    /// A successfully read health store owns only its own imported readings in the window, deletions included.
    /// Readings typed by hand are never changed; where both hold a day, the typed one is the day's value. Answers
    /// whether anything changed. A read that failed must not come here: an empty list clears the window.
    @discardableResult
    public func replaceHealthBloodPressureSnapshot(_ readings: [HealthBloodPressure], source: String,
                                                   from: String, to: String) async throws -> Bool {
        guard Self.healthMarkerSources.contains(source) else { return false }
        return try syncWrite { db in
            let window: StatementArguments = [source, source, from, to]
            let filter = "deviceId = ? AND source = ? AND markerKey IN ('bp_systolic', 'bp_diastolic') AND day >= ? AND day <= ?"
            let old = try Row.fetchAll(db, sql: "SELECT * FROM labMarker WHERE \(filter) ORDER BY takenAt, markerKey", arguments: window)
                .map(LabMarkerRow.decode)
            // Two records of the same second are one reading (the same cuff through two apps).
            var seen = Set<Int>()
            let new = readings.filter { $0.isReadable && $0.day >= from && $0.day <= to }
                .sorted { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }
                .filter { seen.insert($0.takenAt).inserted }
                .flatMap { r in
                    [(Self.diastolicKey, r.diastolic), (Self.systolicKey, r.systolic)].map { key, value in
                        LabMarkerRow(id: "\(source):\(r.id):\(key)", deviceId: source, markerKey: key, category: "bloodPressure",
                                     day: r.day, takenAt: r.takenAt, value: value, valueText: nil, unit: "mmHg", source: source,
                                     note: nil, referenceText: nil)
                    }
                }
            guard old != new else { return false }
            try db.execute(sql: "DELETE FROM labMarker WHERE \(filter)", arguments: window)
            var left = Set<String>()
            for row in new {
                // A reading moved to another day in the health store keeps its id; the window it left was not read.
                left.formUnion(try String.fetchAll(db, sql: "SELECT day FROM labMarker WHERE id = ?", arguments: [row.id]))
                try db.execute(sql: "DELETE FROM labMarker WHERE id = ?", arguments: [row.id])
                try db.execute(sql: """
                    INSERT INTO labMarker(id, deviceId, markerKey, category, day, takenAt, value, unit, source)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(deviceId, markerKey, takenAt, source) DO UPDATE SET
                        id = excluded.id, day = excluded.day, value = excluded.value
                    """, arguments: [row.id, row.deviceId, row.markerKey, row.category, row.day, row.takenAt, row.value, row.unit, row.source])
            }
            try reprojectBloodPressure(db, days: Set((old + new).map(\.day)).union(left))
            return true
        }
    }

    /// Takes every imported reading of a source out again: the wearer switched the import off.
    public func removeHealthBloodPressure(source: String) async throws {
        try await replaceHealthBloodPressureSnapshot([], source: source, from: "0000-01-01", to: "9999-12-31")
    }

    /// The health records of a category as every reader shows them: what was entered in NOOP and, for blood pressure,
    /// the readings from the phone's health store that were not entered here as well.
    public func labRecords(deviceId: String, category: String) async throws -> [LabMarkerRow] {
        let entered = try await labMarkers(deviceId: deviceId, category: category)
        guard category == "bloodPressure" else { return entered }
        var imported: [LabMarkerRow] = []
        for source in Self.healthMarkerSources { imported += try await labMarkers(deviceId: source, category: category) }
        guard !imported.isEmpty else { return entered }
        // A reading typed by hand and also in the health store is one reading. A typed entry has a day but no time
        // of its own, so the same two numbers on the same day are the same reading, each typed one once.
        var typed: [String: Int] = [:]
        for reading in Self.pairs(entered) { typed[Self.sameness(reading), default: 0] += 1 }
        var doubled = Set<String>()
        for reading in Self.pairs(imported) {
            let key = Self.sameness(reading)
            guard let left = typed[key], left > 0 else { continue }
            typed[key] = left - 1
            doubled.insert("\(reading.takenAt)")
        }
        return (entered + imported.filter { !doubled.contains("\($0.takenAt)") })
            .sorted { ($0.takenAt, $0.markerKey) < ($1.takenAt, $1.markerKey) }
    }

    /// The blood pressure readings, oldest first, from a day on (all without one).
    public func bloodPressureCourse(deviceId: String, from: String? = nil) async throws -> BloodPressureCourse {
        let all = Self.pairs(try await labRecords(deviceId: deviceId, category: "bloodPressure"))
        return BloodPressureCourse(readings: from.map { start in all.filter { $0.day >= start } } ?? all)
    }

    /// Both numbers that share a source and a time; a number typed alone is no reading of blood pressure.
    static func pairs(_ rows: [LabMarkerRow]) -> [BloodPressureReading] {
        struct Key: Hashable { let deviceId: String; let source: String; let takenAt: Int }
        return Dictionary(grouping: rows) { Key(deviceId: $0.deviceId, source: $0.source, takenAt: $0.takenAt) }
            .compactMap { key, rows -> BloodPressureReading? in
                guard let s = rows.first(where: { $0.markerKey == systolicKey }), let systolic = s.value,
                      let diastolic = rows.first(where: { $0.markerKey == diastolicKey })?.value else { return nil }
                return BloodPressureReading(takenAt: key.takenAt, day: s.day, systolic: systolic, diastolic: diastolic,
                                            imported: healthMarkerSources.contains(key.source))
            }
            .sorted { ($0.takenAt, $0.systolic) < ($1.takenAt, $1.systolic) }
    }

    private static func sameness(_ r: BloodPressureReading) -> String {
        "\(r.day)|\(Int(r.systolic.rounded()))|\(Int(r.diastolic.rounded()))"
    }
}
