import Foundation

/// A lighter spell for one exercise that stopped moving, instead of a lighter week for the whole plan (plan S2.5, K2).
///
/// `LighterWeekOffer` reads falling numbers across the plan; this reads one lift that stays where it is: none of its
/// last sessions passed the best of the weeks before. It never speaks while the wearer eats in a deficit, where
/// holding strength is the success, nor while a lighter week for the whole plan is offered or running.
///
/// How many sessions and days make a standstill is a rule of thumb of this app.
///
/// Analysis migration required: no. An offer read from logged sets.
public enum ExerciseStall {
    public struct Offer: Codable, Equatable, Sendable {
        public let id: String
        public let exerciseId: String
        /// Sessions without a new best, and the best they did not pass.
        public let sessions: Int
        public let bestKg: Double
        public let throughDay: String
    }

    /// Sessions without progress that count as a standstill, over at least this many days.
    public static let minimumSessions = 4
    public static let minimumDays = 14
    /// A new best must be better by this share; less is the spread of an estimate.
    public static let progressShare = 0.01

    /// `exercises` in the plan's order; an exercise the wearer eased already is skipped.
    public static func evaluate(exercises: [(id: String, sessions: [LighterWeekOffer.Session])], today: String,
                                dieting: Bool, wholePlanLighter: Bool,
                                adjustments: StrengthAdjustments = StrengthAdjustments()) -> [Offer] {
        guard !dieting, !wholePlanLighter else { return [] }
        return exercises.compactMap { exercise in
            let spell = adjustments.easedExercises.first { $0.exerciseId == exercise.id }
            // The spell itself and what came before it are answered: only sessions after it can stall again.
            let sessions = exercise.sessions.filter { session in
                session.e1rmKg > 0 && session.day <= today && (spell.map { session.day > $0.through } ?? true)
                    && adjustments.days[session.day]?.easesWeight != true
            }.sorted { $0.day < $1.day }
            if let spell, today <= spell.through { return nil }
            guard let last = sessions.last,
                  let age = TrainingBlockState.dayDifference(from: last.day, to: today), age <= LighterWeekOffer.freshDays
            else { return nil }
            // The best so far, walked forward: the first session that nothing later passed by more than the spread.
            var best = sessions[0].e1rmKg, bestIndex = 0
            for (index, session) in sessions.enumerated() where session.e1rmKg > best * (1 + progressShare) {
                best = session.e1rmKg; bestIndex = index
            }
            let since = sessions.count - 1 - bestIndex
            guard since >= minimumSessions,
                  let days = TrainingBlockState.dayDifference(from: sessions[bestIndex].day, to: last.day), days >= minimumDays
            else { return nil }
            let id = "stall:\(exercise.id):\(last.day)"
            // An answer holds until the lift has had as many more sessions again.
            let answered = adjustments.answered.keys.filter { $0.hasPrefix("stall:\(exercise.id):") }
                .compactMap { $0.split(separator: ":").last.map(String.init) }.max()
            if let answered, sessions.filter({ $0.day > answered }).count < minimumSessions { return nil }
            return Offer(id: id, exerciseId: exercise.id, sessions: since, bestKg: best, throughDay: last.day)
        }
    }
}
