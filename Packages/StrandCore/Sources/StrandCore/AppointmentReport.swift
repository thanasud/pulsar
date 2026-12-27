import Foundation
import StrandAnalytics
import StrandImport
import WhoopStore

/// The wearer's own records for an appointment, added to the shareable report on request: weight, blood pressure, lab
/// values and the days a medication was logged. Averages, lowest and highest with their dates, and nothing that rates
/// a value. Read and counted here for both phones; each phone only draws it.
///
/// Analysis migration required: no. It reads stored entries and writes nothing.
public enum AppointmentReport {
    /// The parts in the order they are printed. The raw value is what a phone remembers of the wearer's choice.
    public enum Part: String, Codable, CaseIterable, Sendable {
        case weight, bloodPressure, labs, medication

        /// The remembered choice. Nothing is in the report until the wearer adds it: every part is health data that
        /// leaves the phone with the file.
        public static func chosen(_ stored: String?) -> Set<Part> {
            Set((stored ?? "").split(separator: ",").compactMap { Part(rawValue: String($0)) })
        }
        public static func stored(_ parts: Set<Part>) -> String {
            allCases.filter(parts.contains).map(\.rawValue).joined(separator: ",")
        }
    }

    /// One value and the day it belongs to. A result without a number ("negative") carries its words.
    public struct Figure: Codable, Equatable, Sendable {
        public let day: String
        public var value: Double?
        public var text: String?
    }

    /// Days in a row, both ends included.
    public struct Stretch: Codable, Equatable, Sendable {
        public let from: String
        public let to: String
        public init(from: String, to: String) { self.from = from; self.to = to }
    }

    public struct Row: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        /// The entry's name: a lab value's English name, which the phone translates as its health records page does, or
        /// a medication's name in the wearer's language. Empty for the weight, which its part already names.
        public let name: String
        /// Kilograms for the weight: the phone shows it in the wearer's unit.
        public let unit: String
        public let decimals: Int
        /// Readings, or for a medication the days it was logged.
        public let count: Int
        public let first: Figure
        public let latest: Figure
        /// Nil with fewer than two numbers: one reading has no average and no range.
        public var average: Double?
        public var low: Figure?
        public var high: Figure?
        /// The range the wearer copied from their own report, as they wrote it.
        public var reference: String?
        /// The days a medication was logged, oldest first; nil when there are too many stretches to print.
        public var stretches: [Stretch]?
    }

    public struct Section: Codable, Equatable, Sendable, Identifiable {
        public let part: Part
        /// Empty when the part was asked for and holds nothing in the range; the report says so.
        public let rows: [Row]
        /// How many readings or logged days the part holds, for the choice's own line.
        public let entries: Int
        public var id: String { part.rawValue }

        init(part: Part, rows: [Row]) {
            self.part = part
            self.rows = rows
            // The two blood pressure rows are one reading each time.
            entries = part == .bloodPressure ? rows.first?.count ?? 0 : rows.map(\.count).reduce(0, +)
        }
    }

    public struct Content: Codable, Equatable, Sendable {
        public let start: String
        public let end: String
        public let sections: [Section]
    }

    /// More separate stretches than this fill the page without telling more than the first and the last day do.
    static let stretchLimit = 12

    // MARK: - Reading

    /// `recordsDevice` is the id the health records are filed under when it is not the reader's active strap.
    public static func read(reader: StoreReader, recordsDevice: String? = nil, parts: Set<Part>, from: String, to: String,
                            languageTag: String) async -> Content {
        let device = recordsDevice ?? reader.activeDeviceId
        var sections: [Section] = []
        for part in Part.allCases where parts.contains(part) {
            let rows: [Row]
            switch part {
            case .weight:
                rows = weight(await WeightSeries.series(reader: reader, from: from, to: to))
            case .bloodPressure:
                // A read that failed leaves its part out: "no entries" would be untrue.
                guard let course = try? await reader.store.bloodPressureCourse(deviceId: device, from: from) else { continue }
                rows = bloodPressure(course.readings.filter { $0.day <= to })
            case .labs:
                // An own marker is filed under `other`; body measurements, scans and notes are no lab values.
                guard let panel = try? await reader.store.labMarkers(deviceId: device, category: LabMarkerCategory.bloodPanel.rawValue),
                      let own = try? await reader.store.labMarkers(deviceId: device, category: LabMarkerCategory.other.rawValue)
                else { continue }
                rows = labs((panel + own).filter { $0.day >= from && $0.day <= to })
            case .medication:
                let entries = await JournalBook.entries(reader: reader, today: to, languageTag: languageTag)
                    .filter { $0.category == JournalBehaviourCategory.medication.rawValue && !$0.isFeeling }
                rows = medication(await JournalObservations.read(reader: reader, from: from, to: to), entries: entries,
                                  languageTag: languageTag)
            }
            sections.append(Section(part: part, rows: rows))
        }
        return Content(start: from, end: to, sections: sections)
    }

    // MARK: - Counting

    static func weight(_ points: [WeightPoint]) -> [Row] {
        // The floor every weight readout uses against a stray zero.
        let figures = points.filter { $0.value > 10 }.map { Figure(day: $0.day, value: $0.value) }
        return row(id: Part.weight.rawValue, name: "", unit: "kg", decimals: 1, figures).map { [$0] } ?? []
    }

    static func bloodPressure(_ readings: [BloodPressureReading]) -> [Row] {
        let sides: [(id: String, name: String, value: KeyPath<BloodPressureReading, Double>)] = [
            ("bp_systolic", "Systolic", \.systolic), ("bp_diastolic", "Diastolic", \.diastolic),
        ]
        return sides.compactMap { side in
            row(id: side.id, name: side.name, unit: "mmHg", decimals: 0,
                readings.map { Figure(day: $0.day, value: $0[keyPath: side.value]) })
        }
    }

    static func labs(_ readings: [LabMarkerRow]) -> [Row] {
        struct Key: Hashable { let marker: String; let unit: String }
        // The same marker in two units is two rows: their numbers cannot be averaged.
        let groups = Dictionary(grouping: readings) { Key(marker: $0.markerKey, unit: $0.unit) }
        let order = Dictionary(MarkerCatalog.builtIn.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
        return groups.compactMap { key, rows -> Row? in
            let rows = rows.sorted { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }
            let figures = rows.compactMap { r -> Figure? in
                r.value == nil && (r.valueText ?? "").isEmpty ? nil : Figure(day: r.day, value: r.value, text: r.value == nil ? r.valueText : nil)
            }
            let known = MarkerCatalog.definition(for: key.marker)
            var out = row(id: key.marker + "|" + key.unit, name: known?.displayName ?? plainName(key.marker), unit: key.unit,
                          decimals: known?.decimals ?? decimals(figures.compactMap(\.value)), figures)
            out?.reference = rows.last { !($0.referenceText ?? "").isEmpty }?.referenceText
            return out
        }.sorted { a, b in
            func rank(_ r: Row) -> Int { order[String(r.id.split(separator: "|").first ?? "")] ?? Int.max }
            return (rank(a), a.name, a.unit) < (rank(b), b.name, b.unit)
        }
    }

    static func medication(_ observations: [JournalObservation], entries: [JournalBook.Entry], languageTag: String) -> [Row] {
        let taken = Dictionary(grouping: observations.filter { $0.answer == true }, by: \.behaviourId)
        return entries.compactMap { entry -> (Row, Int)? in
            guard let days = taken[entry.id]?.sorted(by: { $0.day < $1.day }), !days.isEmpty else { return nil }
            // An amount is only counted when every day that has one gives it in the same unit.
            let units = Set(days.filter { $0.amount != nil }.map { $0.unit ?? entry.unit ?? "" })
            let figures = days.map { Figure(day: $0.day, value: units.count == 1 ? $0.amount : nil) }
            let amounts = figures.compactMap(\.value)
            let unit = units.count == 1 ? units.first ?? "" : ""
            let name = JournalUnit(rawValue: unit).map {
                JournalBehaviourNames.unitName($0, count: amounts.last ?? 0, languageTag: languageTag)
            } ?? unit
            guard var out = row(id: entry.id, name: entry.name, unit: name, decimals: decimals(amounts), figures) else { return nil }
            let runs = stretches(days.map(\.day))
            out.stretches = runs.count <= stretchLimit ? runs : nil
            return (out, entry.sortIndex)
        }
        .sorted { ($0.1, $0.0.name) < ($1.1, $1.0.name) }
        .map(\.0)
    }

    /// `figures` oldest first; nil without one.
    private static func row(id: String, name: String, unit: String, decimals: Int, _ figures: [Figure]) -> Row? {
        guard let first = figures.first, let latest = figures.last else { return nil }
        let numbers = figures.compactMap { f in f.value.map { (value: $0, figure: f) } }
        var out = Row(id: id, name: name, unit: unit, decimals: decimals, count: figures.count, first: first, latest: latest)
        if numbers.count > 1 {
            out.average = numbers.map(\.value).reduce(0, +) / Double(numbers.count)
            // The latest day of a value that was reached more than once.
            out.low = numbers.reversed().min { $0.value < $1.value }?.figure
            out.high = numbers.reversed().max { $0.value < $1.value }?.figure
        }
        return out
    }

    /// `days` ascending and distinct.
    static func stretches(_ days: [String]) -> [Stretch] {
        days.reduce(into: []) { out, day in
            if let last = out.last, WeeklyDigestEngine.addDays(last.to, 1) == day {
                out[out.count - 1] = Stretch(from: last.from, to: day)
            } else { out.append(Stretch(from: day, to: day)) }
        }
    }

    /// As many decimals as the entered numbers use, two at most.
    static func decimals(_ values: [Double]) -> Int {
        (0...1).first { places in
            let scale = places == 0 ? 1.0 : 10.0
            return values.allSatisfy { abs(($0 * scale).rounded() - $0 * scale) < 1e-6 }
        } ?? 2
    }

    /// An own marker's stored key as the health records page names it.
    static func plainName(_ key: String) -> String {
        let words = key.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}
