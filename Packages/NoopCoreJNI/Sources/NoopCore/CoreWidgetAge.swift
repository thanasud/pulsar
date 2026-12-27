import Foundation

/// How old the scores on an Android home-screen widget are (`widgets.scoreAge`), by the rule the iPhone widgets and
/// the watch use (`ScoreFreshness`, shared from StrandDesign): one funnel for "is this today's figure, and if not,
/// how old is it". The core answers with the kind of age; Android words it from its own resources, as the core has
/// no string catalogue for StrandDesign's words.
///
/// Args: `scoreDay`, `chargeDay`, `restDay` (`yyyy-MM-dd`, each optional), `asOf` (unix seconds: when the scores
/// were last brought up to date) and optional `now`. Reply: `stale` (older than the rule allows: show no score),
/// and `charge`, `rest`, `scores` as `{kind, n, day}` or absent while that figure is today's.
enum CoreWidgetAge {
    struct Age: Encodable { let kind: String; let n: Int?; let day: String? }
    struct Reply: Encodable { let stale: Bool; let charge: Age?; let rest: Age?; let scores: Age? }

    static func run(_ args: [String: Any]) -> String {
        let asOf = Date(timeIntervalSince1970: (args["asOf"] as? NSNumber)?.doubleValue ?? 0)
        let now = (args["now"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()
        let scoreDay = nonEmpty(args["scoreDay"])
        let charge = age(nonEmpty(args["chargeDay"]) ?? scoreDay, asOf: asOf, now: now)
        let rest = age(nonEmpty(args["restDay"]) ?? scoreDay, asOf: asOf, now: now)
        return CoreRead.json(Reply(stale: ScoreFreshness.isStale(asOf: asOf, now: now), charge: charge, rest: rest,
                                   scores: charge ?? rest))
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func age(_ day: String?, asOf: Date, now: Date) -> Age? {
        guard let kind = ScoreFreshness.ageKind(of: day, asOf: asOf, now: now) else { return nil }
        switch kind {
        case .today:                  return Age(kind: "today", n: nil, day: nil)
        case .yesterday:              return Age(kind: "yesterday", n: nil, day: nil)
        case .weekday:                return Age(kind: "weekday", n: nil, day: day)
        case .daysAgo(let n):         return Age(kind: "daysAgo", n: n, day: nil)
        case .builtJustNow:           return Age(kind: "justNow", n: nil, day: nil)
        case .builtMinutesAgo(let n): return Age(kind: "minutes", n: n, day: nil)
        case .builtHoursAgo(let n):   return Age(kind: "hours", n: n, day: nil)
        case .builtDaysAgo(let n):    return Age(kind: "days", n: n, day: nil)
        }
    }
}
