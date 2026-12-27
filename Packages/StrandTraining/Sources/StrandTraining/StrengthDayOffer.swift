import Foundation

/// The day's strength session made easier, offered in the morning (plan S2.3).
///
/// What was there before and stays: `PlanAdaptation.morningOffer` rewrites a Studio plan's day (more reserve, one set
/// fewer, or a swap with an easier day), and `GymCoach.lighterDay` asks at the start of a session. The first knows
/// only Studio plans, the second only fewer sets and only once the session is open. This offer is for every routine
/// of the day, names both ways to go easier, and is taken before the session: the draft then starts eased, and
/// `GymCoach.lighterDay` sees that and stays quiet (`GymCoach.alreadyLighter`).
///
/// Nothing changes without a tap, and the routine itself never changes (`StrengthAdjustments`). The size of the
/// easing is the app's light week, a rule of thumb.
public struct StrengthDayOffer: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Equatable, Sendable {
        case adviceEasy = "advice_easy"
        case adviceRest = "advice_rest"
    }

    public struct Way: Codable, Equatable, Sendable {
        public let choice: StrengthAdjustments.DayChoice
        /// Working sets of the day now and with this way.
        public let setsNow: Int
        public let setsThen: Int
        /// The share of the weights that stays.
        public let loadShare: Double
    }

    public let id: String
    public let day: String
    public let reason: Reason
    public let ways: [Way]

    /// The offer, or nil: on a day that needs none, without a strength session today, while ill (that day is for
    /// resting, not for a lighter session), when the Studio's own offer covers it (`studioCovers`), when the session
    /// is lighter already, or once answered.
    public static func evaluate(today: String, routines: [TrainingRoutine], advice: MorningAdviceLevel?,
                                lane: MorningAdviceLane? = nil, illness: Bool = false, studioCovers: Bool = false,
                                alreadyLighter: Bool = false,
                                adjustments: StrengthAdjustments = StrengthAdjustments()) -> StrengthDayOffer? {
        guard !illness, !studioCovers, !alreadyLighter, lane != .cardio, adjustments.days[today] == nil else { return nil }
        let reason: Reason
        switch advice {
        case .easy: reason = .adviceEasy
        case .rest: reason = .adviceRest
        case .push, .steady, nil: return nil
        }
        let id = "strengthDay:\(today)"
        guard adjustments.answered[id] == nil else { return nil }
        let sets = routines.flatMap(\.exercises).map { $0.sets.filter { $0.phase == .work && $0.intensifier != .dropSet
            && $0.intensifier != .restPause }.count }.filter { $0 > 0 }
        let now = sets.reduce(0, +)
        guard now > 0 else { return nil }
        let fewer = sets.reduce(0) { total, count in
            total + (count > 1 ? max(1, Int((Double(count) * StrengthAdjustments.setShare).rounded(.up))) : count)
        }
        let loaded = routines.flatMap(\.exercises).contains { $0.loadSemantics != .bodyweightOnly }
        func way(_ choice: StrengthAdjustments.DayChoice) -> Way {
            Way(choice: choice, setsNow: now, setsThen: choice.easesSets ? fewer : now,
                loadShare: choice.easesWeight ? StrengthAdjustments.loadShare : 1)
        }
        // The first way is the one suggested: fewer sets keep the feel for the usual weights. A rest advice that is
        // trained anyway gets both.
        var choices: [StrengthAdjustments.DayChoice] = reason == .adviceRest ? [.both, .fewerSets, .lighterWeight]
            : [.fewerSets, .lighterWeight, .both]
        if !loaded { choices = [.fewerSets] }
        if fewer == now { choices = choices.filter { $0 == .lighterWeight } }
        guard !choices.isEmpty else { return nil }
        return StrengthDayOffer(id: id, day: today, reason: reason, ways: choices.map(way))
    }
}
