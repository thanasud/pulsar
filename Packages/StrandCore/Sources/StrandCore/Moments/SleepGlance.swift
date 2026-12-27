import Foundation
import WhoopStore

/// What Today says about sleep beside the hours themselves: last night against the wearer's usual night, and the last
/// seven nights with their average.
///
/// The usual is the Sleep page's own (`NightSummaryFacts.typicalAsleepMin`), so the card on Today, the page it opens
/// and the morning's sentence (`LivelyMoments`) compare a night with one and the same figure. Everything is counted in
/// the whole minutes a screen prints, so "8 h 11" against "usually 7 h 19" is 52 minutes and never 51.
/// Pure and display only. Analysis migration required: no.
public struct SleepGlance: Equatable, Sendable {
    public struct Night: Equatable, Sendable {
        /// The day the wearer woke up on.
        public let day: String
        public let minutes: Int?
        public init(day: String, minutes: Int?) {
            self.day = day
            self.minutes = minutes
        }
    }

    /// The usual night, nil while there are too few nights to know one.
    public let usualMinutes: Int?
    /// Last night against it: more is positive. Nil without a night or without a usual.
    public let deltaMinutes: Int?
    /// The seven days ending today, oldest first, a day without a night with nil.
    public let week: [Night]
    /// The mean of the week's nights, nil without one.
    public let averageMinutes: Int?

    /// Whether last night differs from the usual by enough to say how much (`LivelyMoments.usualDeltaMinutes`).
    public var isUsual: Bool { deltaMinutes.map { abs($0) < LivelyMoments.usualDeltaMinutes } ?? false }

    /// - Parameters:
    ///   - asleepMinutes: last night as the screen prints it; it stands in for its own day's stored total.
    ///   - wakeDay: the day last night ended on.
    ///   - days: the stored day rows, oldest first.
    ///   - today: the day the week ends on; a night that already ended on a later day moves it there.
    public static func make(asleepMinutes: Int?, wakeDay: String?, days: [(day: String, asleepMin: Double?)],
                            today: String) -> SleepGlance {
        let usual = NightSummaryFacts.typicalAsleepMin(days.map {
            NightSummaryFacts.NightRow(asleepMin: $0.asleepMin, deepMin: nil, remMin: nil)
        }).map { Int($0.rounded()) }
        var byDay: [String: Int] = [:]
        for d in days { if let m = d.asleepMin, m > 0 { byDay[d.day] = Int(m.rounded()) } }
        let night = asleepMinutes.flatMap { $0 > 0 ? $0 : nil }
        if let night, let wakeDay { byDay[wakeDay] = night }
        let end = max(today, night == nil ? today : wakeDay ?? today)
        let week = (0..<7).reversed().map { back -> Night in
            let day = JournalDayProgress.shift(end, by: -back) ?? end
            return Night(day: day, minutes: byDay[day])
        }
        let known = week.compactMap(\.minutes)
        return SleepGlance(usualMinutes: usual,
                           deltaMinutes: night.flatMap { n in usual.map { n - $0 } },
                           week: week,
                           averageMinutes: known.isEmpty ? nil
                               : Int((Double(known.reduce(0, +)) / Double(known.count)).rounded()))
    }
}
