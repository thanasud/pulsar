import Foundation
import StrandAnalytics
import StrandCore
import WhoopProtocol
import WhoopStore

/// Fork (DX23876), Android without Room (`docs/fork/android/CORE-ONLY-PLAN.md`, decision 6): the computations Android's
/// screens used to run as Kotlin copies, answered by the shared Swift code. Each `math.*` operation takes its inputs
/// as JSON and answers JSON; Kotlin keeps its own copy only for a build without the core (the JVM unit tests).
/// Heart-rate series cross as `[[ts, bpm], …]`.
enum CoreMath {
    static func run(_ op: String, _ args: [String: Any]) -> String? {
        switch op {
        case "math.strain":
            let hr = hrSeries(args["hr"])
            let spans = (args["workoutSpans"] as? [[NSNumber]])?.compactMap { pair -> Range<Int>? in
                guard pair.count == 2, pair[0].intValue < pair[1].intValue else { return nil }
                return pair[0].intValue ..< pair[1].intValue
            } ?? []
            let value = StrainScorer.strain(
                hr, maxHR: (args["maxHR"] as? NSNumber)?.doubleValue,
                restingHR: (args["restingHR"] as? NSNumber)?.doubleValue ?? StrainScorer.defaultRestingHR,
                // `workout` true: the series is one workout and counts its time below 50 % HRR, as iOS
                // scores a workout. Otherwise a day, lifted to the workouts in `workoutSpans`.
                lowIntensity: (args["workout"] as? Bool) == true ? .counted : .day(workouts: spans),
                strengthLoad: (args["strengthLoad"] as? NSNumber)?.doubleValue ?? 0)
            return CoreRead.json(["value": value])
        case "math.workoutWeeks":
            // The training tile: which workouts belong to its 30 days, and the four week bars, as on iOS.
            let now = Date(timeIntervalSince1970: (args["now"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = (args["zone"] as? String).flatMap(TimeZone.init(identifier:)) ?? .current
            let recent = ((args["startTs"] as? [NSNumber]) ?? []).map(\.intValue)
                .filter { WorkoutWeeks.inLastThirtyDays($0, now: now) }
            struct Wire: Encodable { let counts: [Double]; let recent: [Int] }
            return CoreRead.json(Wire(counts: WorkoutWeeks(timestamps: recent, now: now, calendar: calendar).counts,
                                      recent: recent))
        case "math.journalProgress":
            // The journal head: the run of answered days and the "same as the day before" fill, as on iOS.
            let tracked = args["tracked"] as? [String] ?? []
            func bools(_ key: String) -> [String: Bool] {
                ((args[key] as? [String: Any]) ?? [:]).compactMapValues { ($0 as? NSNumber)?.boolValue }
            }
            func numbers(_ key: String) -> [String: Double] {
                ((args[key] as? [String: Any]) ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
            }
            let fill = JournalDayProgress.fillFromDayBefore(
                tracked: tracked, dayAnswers: bools("dayAnswers"), dayNumbers: numbers("dayNumbers"),
                previousAnswers: bools("previousAnswers"), previousNumbers: numbers("previousNumbers"))
            let streak = JournalDayProgress.streak(answeredDays: Set(args["answeredDays"] as? [String] ?? []),
                                                   today: args["today"] as? String ?? "")
            struct Wire: Encodable { let streak: Int; let fillAnswers: [String: Bool]; let fillNumbers: [String: Double] }
            return CoreRead.json(Wire(streak: streak, fillAnswers: fill.answers, fillNumbers: fill.numbers))
        case "math.readiness":
            let r = ReadinessEngine.evaluate(days: decode([DailyMetric].self, args["days"]) ?? [],
                                             today: args["today"] as? String)
            struct Sig: Encodable { let key, label, detail, flag: String; let evidence: String? }
            struct Wire: Encodable {
                let level, headline, summary: String; let signals: [Sig]; let monotony: Double?; let confidence: String
            }
            return CoreRead.json(Wire(
                level: r.level.rawValue, headline: r.headline, summary: r.summary,
                signals: r.signals.map { Sig(key: $0.key, label: $0.label, detail: $0.detail, flag: $0.flag.rawValue,
                                             evidence: $0.evidence) },
                monotony: r.monotony, confidence: String(describing: r.confidence)))
        default:
            return nil
        }
    }

    /// A JSON value from Android decoded through the Swift type's own `Codable` shape.
    static func decode<T: Decodable>(_ type: T.Type, _ any: Any?) -> T? {
        guard let any, JSONSerialization.isValidJSONObject(any),
              let data = try? JSONSerialization.data(withJSONObject: any) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func hrSeries(_ any: Any?) -> [HRSample] {
        (any as? [[NSNumber]])?.compactMap { pair in
            pair.count >= 2 ? HRSample(ts: pair[0].intValue, bpm: pair[1].intValue) : nil
        } ?? []
    }
}
