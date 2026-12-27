import Foundation
import StrandAnalytics

/// Before the coach writes a weigh-in it heard (forge rounds 2026-12-17, package D item 1): a value far from the
/// wearer's own recent trend is asked back first ("Did you mean 82 or 92?"), because a misheard or mistyped tens digit
/// is the usual slip and a wrong weigh-in moves the trend, the goals and the energy model until someone deletes it.
///
/// The trend is the one every weight screen reads (`WeightTrendSummary`, the goals' 10-day-half-life fold); nothing
/// here smooths again. Pure and clock-injected. Analysis migration required: no (a question before a write).
public enum CoachWeightCheck {
    /// How far from the trend a value may lie before it is asked back, as a share of the trend.
    ///
    /// Why 5 %: a body's day-to-day swing (water, salt, a late meal, glycogen) stays within about 2 % of its weight, so
    /// a real weigh-in almost never lies 5 % off a trend fitted over the last weeks, while a misheard tens digit always
    /// does for anyone under 200 kg (10 kg is 5 % of 200). Wider would let "92" through for an 87 kg trend; narrower
    /// would ask after an ordinary heavy morning.
    public static let askShare = 0.05
    /// Only weigh-ins this recent describe the trend the new value is held against; an old history says nothing about
    /// today's weight.
    public static let recentDays = 30

    public struct Question: Equatable, Sendable {
        /// The trend the value was held against, in kilograms.
        public let trendKg: Double
        /// The value with its tens digit moved toward the trend, in kilograms, when that lies closer: the "or 92".
        /// Counted in the wearer's unit, so a pounds wearer is offered ten pounds, not ten kilograms.
        public let alternativeKg: Double?

        public init(trendKg: Double, alternativeKg: Double?) {
            self.trendKg = trendKg; self.alternativeKg = alternativeKg
        }
    }

    /// The question to ask before writing `kg`, or nil to write it as given. `history` is the wearer's weigh-ins in
    /// kilograms; `unitFactor` is 1 for kilograms and the pounds per kilogram for a pounds wearer.
    public static func question(kg: Double, history: [(date: Date, value: Double)], now: Date,
                                unitFactor: Double = 1) -> Question? {
        let cutoff = now.addingTimeInterval(-Double(recentDays) * 86_400)
        // A day's point may sit at noon of today while it is still morning: up to a day ahead belongs to today.
        let recent = history.filter { $0.date >= cutoff && $0.date <= now.addingTimeInterval(86_400) }
        guard kg.isFinite, kg > 0, unitFactor > 0,
              let summary = WeightTrendSummary.summarize(recent, now: now) else { return nil }
        let trend = summary.trendKg
        guard abs(kg - trend) > trend * askShare else { return nil }
        let shown = kg * unitFactor, trendShown = trend * unitFactor
        let moved = shown + 10 * ((trendShown - shown) / 10).rounded()
        let alternative: Double? = moved != shown && moved > 0 && abs(moved - trendShown) < abs(shown - trendShown)
            ? moved / unitFactor : nil
        return Question(trendKg: trend, alternativeKg: alternative)
    }
}
