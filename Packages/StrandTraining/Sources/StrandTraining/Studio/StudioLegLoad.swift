import Foundation

// MARK: - Training Studio: what a session asks of the legs
//
// One figure per session across every sport, so a squat day, a long run and a ride can be added up. The planner keeps
// a week's sum under a budget, the validator repairs a plan that breaks it and the plan check reports it; all three
// read this file and nothing else.
//
// The figure is a planning number, never shown to the wearer as a measurement. Its parts are NOOP assumptions, named
// here once (docs/fork/training-studio/science.md topic 22): no study gives one scale for running, riding and lifting.
// What the evidence does support is the direction: running loads the legs eccentrically and at impact, cycling and
// swimming do not (Millet 2009, PMID 19290675), and heavy leg work and hard runs both leave fatigue for a day or more
// (Thomas 2018; Stanley 2013).
//
// Analysis migration required: no. Planning, not derived values.

public enum StudioLegLoad {

    /// How much of an endurance minute reaches the legs, running as one. NOOP assumption.
    static let familyShare: [PlannedDay.Family: Double] = [
        .running: 1, .hiit: 1, .hiking: 0.8, .cycling: 0.6, .rowing: 0.5, .other: 0.5, .walking: 0.4, .swimming: 0.1,
    ]
    /// A strength class the wearer goes to on a fixed day: its exercises are unknown. NOOP assumption.
    static let fixedStrengthShare = 0.2
    /// One hard set for the legs weighs as much as this many easy running minutes. NOOP assumption.
    static let pointsPerHardSet = 4.0
    /// A week under this sum is never cut, whatever came before it: about five hours of easy running. It leaves a
    /// beginner room for three short runs and two leg days. NOOP assumption.
    static let alwaysAllowed = 300.0
    /// Points the first weeks may add for leg training the running minutes do not show (30 hard sets). NOOP assumption.
    static let strengthAllowance = 120.0
    /// Hard sets of squats, hinges and lunges that make a strength day a heavy leg day (`PlanScheduler.heavyLegSets`).
    static var heavySets: Int { PlanScheduler.heavyLegSets }

    /// The legs' load of one session: endurance minutes times their effort (an easy minute counts one, a hard one two
    /// and a half) times the sport's share; strength by its hard leg sets.
    static func points(_ s: StudioSession, catalogue: StudioCatalogue, profile: AthleteProfile?) -> Double {
        switch s.content {
        case .rest, .mobility: return 0
        case .strength: return (catalogue.hardSets([s])[.legs] ?? 0) * pointsPerHardSet
        case .endurance:
            let share = familyShare[s.family] ?? 0
            return StudioDuration.effortSeconds(s, profile: profile)
                .reduce(0) { $0 + $1.value / 60 * Double($1.key.zone) / 2 } * share
        case .fixed:
            let share = s.family == .strength ? fixedStrengthShare : familyShare[s.family] ?? 0
            return Double(s.minutes) * Double(s.effort.zone) / 2 * share
        }
    }

    /// A week's sum. The race itself is the goal, never load to plan with (as in the growth limits).
    static func week(_ week: [StudioSession], catalogue: StudioCatalogue, profile: AthleteProfile?) -> Double {
        week.filter { !$0.isRace }.reduce(0) { $0 + points($1, catalogue: catalogue, profile: profile) }
    }

    /// The most a week may ask of the legs: `weeklyCeiling` times the most of the four weeks before, and in the first
    /// four weeks at least what the wearer's own weeks already asked, with room for leg training.
    static func budget(previous: [Double], daysAhead: Int, profile: AthleteProfile?) -> Double {
        var most = max(alwaysAllowed, (previous.suffix(4).max() ?? 0) * StudioConstants.weeklyCeiling)
        if daysAhead < 28, let profile {
            let own = familyShare.reduce(0.0) { $0 + Double(profile.weeklyMinutes($1.key) ?? 0) * $1.value }
            most = max(most, own * StudioConstants.weeklyCeiling + strengthAllowance)
        }
        return most
    }

    /// Whether a strength session is a heavy leg day: at least `heavySets` hard sets of squats, hinges and lunges.
    static func isHeavy(_ s: StudioSession, catalogue: StudioCatalogue) -> Bool {
        guard case .strength(let st) = s.content else { return false }
        return st.exercises.reduce(0) { sum, ex in
            guard let p = catalogue.anatomy(ex.exerciseId)?.movementPattern, SolverStrength.legPatterns.contains(p)
            else { return sum }
            return sum + ex.sets.filter(\.isHard).count
        } >= heavySets
    }

    /// Whether a session counts against the week's hard sessions: hard endurance or a heavy leg day. A race, an easy
    /// long run and the wearer's own fixed sessions are counted elsewhere.
    static func countsAsHard(_ s: StudioSession, catalogue: StudioCatalogue) -> Bool {
        if case .endurance = s.content { return s.effort.isHard && !s.isRace && s.family != .walking }
        return isHeavy(s, catalogue: catalogue)
    }

    /// The session without its squats, hinges and lunges, for a day that comes right after a hard one or right before
    /// a race; nil when nothing would be left of it.
    static func withoutHeavyLegs(_ s: StudioSession, catalogue: StudioCatalogue) -> StudioSession? {
        guard case .strength(var st) = s.content else { return s }
        let before = st.exercises.count
        st.exercises.removeAll { ex in
            catalogue.anatomy(ex.exerciseId).map { SolverStrength.legPatterns.contains($0.movementPattern) } ?? false
        }
        guard !st.exercises.isEmpty else { return nil }
        guard st.exercises.count < before else { return s }
        for g in Set(st.exercises.compactMap(\.supersetGroup)) where st.exercises.filter({ $0.supersetGroup == g }).count < 2 {
            for k in st.exercises.indices where st.exercises[k].supersetGroup == g { st.exercises[k].supersetGroup = nil }
        }
        var out = s
        out.content = .strength(st)
        out.title = "Upper"
        out.minutes = 0
        out.minutes = max(10, min(s.minutes, Int(StudioDuration.minutes(out, profile: nil).rounded(.up))))
        return out
    }
}
