import Foundation

/// The wellness fields Forge may send, by their exact intervals.icu wire names (`Wellness` in the official OpenAPI
/// spec). Nothing else is ever sent: no `ctl`, `atl`, `rampRate` or any load (intervals.icu computes those, and
/// Forge Strain is not their training load), no journal, mood or cycle. Plan: `docs/fork/intervals-icu/PLAN.md`.
public enum IntervalsICUWellnessField: String, CaseIterable, Codable, Sendable {
    /// Nightly RMSSD in ms. Never SDNN: intervals.icu has its own `hrvSDNN` field for that.
    case hrv
    case restingHR
    /// Time asleep, not time in bed.
    case sleepSecs
    /// Forge's Sleep (Rest) score, 0 to 100.
    case sleepScore
    case avgSleepingHR
    case spO2
    /// Breaths per minute during sleep.
    case respiration
    /// kg, only a real weigh-in that day.
    case weight
    case steps
    /// Forge's Recovery (Charge) 0 to 100, off by default.
    case readiness
    /// From the food diary, off by default.
    case kcalConsumed

    /// The switches a new connection starts with (PLAN.md: readiness and kcalConsumed are off until the wearer
    /// turns them on).
    public var isOnByDefault: Bool {
        switch self {
        case .readiness, .kcalConsumed: return false
        default: return true
        }
    }

    /// The fields that describe a whole day (steps, the day's weigh-in, what was eaten). They are sent for a day
    /// only once the day is over, the following morning, as a partial update of that day's record.
    public var isWholeDayTotal: Bool {
        switch self {
        case .steps, .weight, .kcalConsumed: return true
        default: return false
        }
    }
}

/// One intervals.icu wellness record. `id` is the local day (`yyyy-MM-dd`), the key intervals.icu files the record
/// under; every other field is optional and a nil field is left out of the JSON entirely, so a value the wearer typed
/// in intervals.icu is never overwritten with nothing.
public struct IntervalsICUWellness: Codable, Equatable, Sendable {
    public var id: String
    public var hrv: Double?
    public var restingHR: Int?
    public var sleepSecs: Int?
    public var sleepScore: Double?
    public var avgSleepingHR: Double?
    public var spO2: Double?
    public var respiration: Double?
    public var weight: Double?
    public var steps: Int?
    public var readiness: Double?
    public var kcalConsumed: Int?

    public init(id: String, hrv: Double? = nil, restingHR: Int? = nil, sleepSecs: Int? = nil,
                sleepScore: Double? = nil, avgSleepingHR: Double? = nil, spO2: Double? = nil,
                respiration: Double? = nil, weight: Double? = nil, steps: Int? = nil, readiness: Double? = nil,
                kcalConsumed: Int? = nil) {
        self.id = id; self.hrv = hrv; self.restingHR = restingHR; self.sleepSecs = sleepSecs
        self.sleepScore = sleepScore; self.avgSleepingHR = avgSleepingHR; self.spO2 = spO2
        self.respiration = respiration; self.weight = weight; self.steps = steps; self.readiness = readiness
        self.kcalConsumed = kcalConsumed
    }

    /// The fields that carry a value, in `IntervalsICUWellnessField` order.
    public var presentFields: [IntervalsICUWellnessField] {
        IntervalsICUWellnessField.allCases.filter { value(of: $0) != nil }
    }

    /// True when the record carries no field at all: such a day is not sent.
    public var isEmpty: Bool { presentFields.isEmpty }

    /// One field's value as a number, nil when absent.
    public func value(of field: IntervalsICUWellnessField) -> Double? {
        switch field {
        case .hrv: return hrv
        case .restingHR: return restingHR.map(Double.init)
        case .sleepSecs: return sleepSecs.map(Double.init)
        case .sleepScore: return sleepScore
        case .avgSleepingHR: return avgSleepingHR
        case .spO2: return spO2
        case .respiration: return respiration
        case .weight: return weight
        case .steps: return steps.map(Double.init)
        case .readiness: return readiness
        case .kcalConsumed: return kcalConsumed.map(Double.init)
        }
    }

    /// The record with `field` removed.
    public func removing(_ field: IntervalsICUWellnessField) -> IntervalsICUWellness {
        var copy = self
        switch field {
        case .hrv: copy.hrv = nil
        case .restingHR: copy.restingHR = nil
        case .sleepSecs: copy.sleepSecs = nil
        case .sleepScore: copy.sleepScore = nil
        case .avgSleepingHR: copy.avgSleepingHR = nil
        case .spO2: copy.spO2 = nil
        case .respiration: copy.respiration = nil
        case .weight: copy.weight = nil
        case .steps: copy.steps = nil
        case .readiness: copy.readiness = nil
        case .kcalConsumed: copy.kcalConsumed = nil
        }
        return copy
    }

    /// The record without any non-finite number, which JSON cannot carry.
    public var finite: IntervalsICUWellness {
        IntervalsICUWellnessField.allCases.reduce(self) { record, field in
            guard let value = record.value(of: field), !value.isFinite else { return record }
            return record.removing(field)
        }
    }

    /// A text that changes exactly when what would be sent changes: the day and each present field as
    /// `name=value`, in a fixed order. Built by hand rather than from the JSON encoder, so it does not depend on how
    /// a platform's Foundation spells numbers.
    public var canonicalText: String {
        var parts = ["id=\(id)"]
        for field in presentFields {
            switch field {
            case .restingHR, .sleepSecs, .steps, .kcalConsumed:
                parts.append("\(field.rawValue)=\(Int(value(of: field)!))")
            default:
                parts.append("\(field.rawValue)=\(value(of: field)!)")
            }
        }
        return parts.joined(separator: ";")
    }
}

/// Who the key belongs to, for "Connected as ...".
public struct IntervalsICUAthlete: Equatable, Sendable {
    public var id: String?
    public var name: String?

    public init(id: String?, name: String?) {
        self.id = id; self.name = name
    }
}

extension IntervalsICU {
    /// `PUT /api/v1/athlete/{id}/wellness-bulk` with the records as a JSON array. Nil fields are left out and a
    /// non-finite number is dropped rather than failing the whole request.
    public static func wellnessBulk(credentials: IntervalsICUCredentials,
                                    records: [IntervalsICUWellness]) -> IntervalsICURequest {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let body = (try? encoder.encode(records.map(\.finite))) ?? Data("[]".utf8)
        return IntervalsICURequest(method: .put, path: athletePath(credentials) + "/wellness-bulk", body: body,
                                   contentType: "application/json")
    }

    /// `GET /api/v1/athlete/{id}/profile`: a cheap call that fails with 401/403 for a wrong key or athlete id and
    /// names the athlete otherwise.
    public static func athleteCheck(credentials: IntervalsICUCredentials) -> IntervalsICURequest {
        IntervalsICURequest(method: .get, path: athletePath(credentials) + "/profile")
    }

    /// The athlete in a profile answer (`AthleteProfile.athlete`), or in a bare `Athlete` answer. Nil when the body
    /// is not an object at all; an object without a name gives an athlete with a nil name.
    public static func parseAthlete(_ data: Data) -> IntervalsICUAthlete? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let athlete = (root["athlete"] as? [String: Any]) ?? root
        func text(_ key: String) -> String? {
            guard let value = athlete[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let id = text("id") ?? (athlete["id"] as? NSNumber).map { "\($0)" }
        return IntervalsICUAthlete(id: id, name: text("name"))
    }

    /// `/api/v1/athlete/{id}` with the wearer's athlete id, trimmed and escaped as one path segment.
    public static func athletePath(_ credentials: IntervalsICUCredentials) -> String {
        "/api/v1/athlete/" + pathSegment(credentials.athleteID)
    }

    /// One path segment: everything outside the unreserved characters is percent-escaped, a slash included.
    public static func pathSegment(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let unreserved = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return trimmed.addingPercentEncoding(withAllowedCharacters: unreserved) ?? trimmed
    }
}
