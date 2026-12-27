import Foundation
import StrandAnalytics

/// Where the week's HRV sits against the wearer's usual (`HRVWeek`), for the HRV page and the Test Centre on Android.
/// Kotlin hands over the nights its page shows and its own day; the reading and its words come from here. Needs no
/// store. Analysis migration required: no.
enum CoreHRVWeek {
    struct Wire: Encodable {
        /// "Your week: in your usual range", or how many nights are missing.
        let line: String
        let detail: String?
        /// "below", "inside" or "above"; absent while nights are missing.
        let place: String?
        let weekMs: Double?
        let lowMs: Double?
        let highMs: Double?
        let trailDays: [String]
        let trailMs: [Double]
        /// The Test Centre's note: the spread is falling while the average is low (`HRVReadinessResult`).
        let overreachingWatch: Bool
    }

    /// `nights` as [[day, ms], …].
    static func read(_ args: [String: Any]) -> String? {
        let nights: [(day: String, ms: Double)] = (args["nights"] as? [[Any]] ?? []).compactMap {
            guard $0.count == 2, let day = $0[0] as? String, let ms = ($0[1] as? NSNumber)?.doubleValue else { return nil }
            return (day, ms)
        }
        let outcome = HRVWeek.read(nights, today: args["today"] as? String ?? "")
        guard case .reading(let r) = outcome else {
            return CoreRead.json(Wire(line: HRVWeekText.line(outcome), detail: nil, place: nil, weekMs: nil, lowMs: nil,
                                      highMs: nil, trailDays: [], trailMs: [], overreachingWatch: false))
        }
        let watch = HRVReadiness.evaluate(avgHrv: nights.sorted { $0.day < $1.day }.map(\.ms))?.overreachingWatch == true
        return CoreRead.json(Wire(line: HRVWeekText.line(outcome), detail: HRVWeekText.detail(r), place: r.place.rawValue,
                                  weekMs: r.weekMs, lowMs: r.lowMs, highMs: r.highMs, trailDays: r.trail.map(\.day),
                                  trailMs: r.trail.map(\.ms), overreachingWatch: watch))
    }
}
