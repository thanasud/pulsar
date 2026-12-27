import Foundation
import WhoopStore

/// One planned workout on the wearer's intervals.icu calendar, as `GET /api/v1/athlete/{id}/events.json` returns it
/// (direction 4 of `docs/fork/intervals-icu/PLAN.md`, read-only). Only the fields Forge reads are kept; `workout_doc`
/// stays the raw JSON text, because the spec types it as an untyped object and the core reads it defensively
/// (`IntervalsICUPlannedWorkout`). Codable so the plan can be kept for offline use after the last fetch.
public struct IntervalsICUEvent: Codable, Equatable, Sendable {
    public var id: Int
    /// The local start as intervals.icu writes it, `2026-12-18T00:00:00` (no zone).
    public var startDateLocal: String
    public var category: String?
    /// The sport, intervals.icu's own word (`Run`, `Ride`, `Swim`, `WeightTraining`, ...).
    public var type: String?
    public var name: String?
    public var description: String?
    /// Planned moving time in seconds.
    public var movingTime: Int?
    /// The target the athlete picked for devices: `AUTO`, `POWER`, `HR` or `PACE`.
    public var target: String?
    /// `workout_doc` re-serialised as JSON text with sorted keys; nil when the event has none or it is not an object.
    public var workoutDoc: String?

    public init(id: Int, startDateLocal: String, category: String? = nil, type: String? = nil, name: String? = nil,
                description: String? = nil, movingTime: Int? = nil, target: String? = nil, workoutDoc: String? = nil) {
        self.id = id; self.startDateLocal = startDateLocal; self.category = category; self.type = type
        self.name = name; self.description = description; self.movingTime = movingTime; self.target = target
        self.workoutDoc = workoutDoc
    }

    /// The local day (`yyyy-MM-dd`) the event is planned on, nil when the start is not a date.
    public var day: String? {
        let prefix = String(startDateLocal.prefix(10))
        return IntervalsICUEvents.isDayKey(prefix) ? prefix : nil
    }
}

/// Request building and tolerant parsing for the calendar events endpoint. Network-free; the host carries the request
/// through `IntervalsICUTransport`.
public enum IntervalsICUEvents {
    /// `GET /api/v1/athlete/{id}/events.json` for planned workouts between two local days (both inclusive), with
    /// `resolve=true` so heart-rate, power and pace targets come back in bpm, watts and m/s as well.
    public static func request(athleteID: String, oldest: String, newest: String) -> IntervalsICURequest {
        IntervalsICURequest(method: .get, path: "/api/v1/athlete/\(pathComponent(athleteID))/events.json",
                            query: ["oldest": oldest, "newest": newest, "category": "WORKOUT", "resolve": "true"])
    }

    /// The events in a response body. Throws `IntervalsICUError.decode` when the body is not a JSON array; an element
    /// that is not a usable event (no integer id, no date, another category) is skipped, never fatal.
    public static func parse(_ data: Data) throws -> [IntervalsICUEvent] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            throw IntervalsICUError.decode
        }
        return array.compactMap { element in
            guard let row = element as? [String: Any] else { return nil }
            return event(from: row)
        }
    }

    static func event(from row: [String: Any]) -> IntervalsICUEvent? {
        guard let id = integer(row["id"]), let start = row["start_date_local"] as? String else { return nil }
        // A session Forge put there itself is already in the wearer's plan.
        if [row["uid"], row["external_id"]].contains(where: { IntervalsICUPlanUpload.isOwn($0 as? String) }) { return nil }
        let category = row["category"] as? String
        if let category, category != "WORKOUT" { return nil }
        var doc: String?
        if let object = row["workout_doc"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            doc = String(decoding: data, as: UTF8.self)
        }
        let event = IntervalsICUEvent(
            id: id, startDateLocal: start, category: category, type: text(row["type"]), name: text(row["name"]),
            description: text(row["description"]), movingTime: integer(row["moving_time"]).flatMap { $0 > 0 ? $0 : nil },
            target: text(row["target"]), workoutDoc: doc)
        return event.day == nil ? nil : event
    }

    /// The local day key (`yyyy-MM-dd`) of a moment in the given calendar.
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.gregorianForDayKeys.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func isDayKey(_ s: String) -> Bool {
        let chars = Array(s.utf8)
        guard chars.count == 10, chars[4] == UInt8(ascii: "-"), chars[7] == UInt8(ascii: "-") else { return false }
        return chars.enumerated().allSatisfy { i, c in i == 4 || i == 7 || (48...57).contains(c) }
    }

    private static func pathComponent(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }

    private static func text(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A whole number from JSON, nil for anything else.
    static func integer(_ value: Any?) -> Int? {
        if value is String { return nil }
        if let i = value as? Int { return i }
        let d: Double
        if let x = value as? Double { d = x } else if let n = value as? NSNumber { d = n.doubleValue } else { return nil }
        guard d.isFinite, d == d.rounded(), abs(d) < 1e15 else { return nil }
        return Int(d)
    }
}
