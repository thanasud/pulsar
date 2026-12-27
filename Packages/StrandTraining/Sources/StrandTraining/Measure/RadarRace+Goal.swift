import Foundation

// The race of a plan as the radar reads it (stage 3).
//
// Analysis migration required: no.

extension RadarRace {
    /// A plan's race goal with a distance and a target time. nil without them: what a race asks for depends on how fast
    /// it is meant to be. A course (climbs, watts) is not part of a goal, so those axes stay without a need.
    public init?(goal: StudioGoal) {
        if let format = goal.multisport?.format {
            guard goal.kind == .race, let target = goal.targetTimeS, let race = RadarRace(format, targetS: target) else { return nil }
            self = race
            return
        }
        guard goal.kind == .race, let meters = goal.distanceM, meters > 0, let seconds = goal.targetTimeS, seconds >= 60 else {
            return nil
        }
        let sport: RadarSport
        switch goal.family {
        case .running?: sport = .running
        case .cycling?: sport = .cycling
        case .swimming?: sport = .swimming
        default: return nil
        }
        self.init(sport: sport, seconds: Double(seconds), distanceM: meters)
    }

    /// A triathlon with a target time, shared between its parts by how long each usually takes, like race day in the
    /// plan (`MultisportContent.race`). nil for a duathlon, which has no swim to read.
    init?(_ format: StudioMultisport.Format, targetS: Int) {
        let usual = MultisportContent.legMinutes(format, profile: AthleteProfile(computedFor: "")).map(Double.init)
        let moving = Double(targetS) - Double(format.transitionMinutes) * 60, sum = usual.reduce(0, +)
        guard format.isTriathlon, usual.count == 3, sum > 0, moving >= 600 else { return nil }
        self.init(sport: .triathlon, seconds: Double(targetS), distanceM: format.distanceM)
        let parts = zip(format.legs, usual).map { (distanceM: $0.distanceM, seconds: $1 / sum * moving) }
        swim = .init(seconds: parts[0].seconds, distanceM: parts[0].distanceM)
        bike = .init(seconds: parts[1].seconds, distanceM: parts[1].distanceM)
        run = .init(seconds: parts[2].seconds, distanceM: parts[2].distanceM)
    }

    /// The first race of the plan the radar can read that is not over, and the weeks left to it; with `goalId` only that one.
    public static func next(in goals: StudioGoalStack, today: String, goalId: String? = nil) -> (race: RadarRace, weeksLeft: Double?)? {
        for goal in goals.goals where goalId == nil || goal.id == goalId {
            guard let race = RadarRace(goal: goal) else { continue }
            guard let due = goal.dueDay else { return (race, nil) }
            guard let days = StudioDay.days(from: today, to: due), days >= 0 else { continue }
            return (race, Double(days) / 7)
        }
        return nil
    }
}
