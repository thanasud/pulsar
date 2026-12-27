import Foundation

// VolumeTargets.swift — hard sets per muscle group and week by experience (Training Load plan §9.3 Paket 2, Q21;
// release B). Beginners 6 to 10, intermediates 10 to 16, advanced lifters 12 to 20 for the groups they focus on;
// the plan's decision after the dose-response literature (more weekly sets grow more muscle, with returns that
// flatten; Schoenfeld, Ogborn and Krieger 2017). Indirect sets count half, as everywhere else in the app (Q8).
// The time the wearer gave each session caps what a week can hold: about three minutes per hard set with its
// rest, NOOP's own round figure.

public enum VolumeTargets {

    /// The weekly hard-set range for a focused muscle group at an experience level.
    public static func range(_ experience: TrainingExperience) -> ClosedRange<Int> {
        switch experience {
        case .beginner: return 6...10
        case .intermediate: return 10...16
        case .advanced: return 12...20
        }
    }

    /// How many muscle groups of its own a body region holds, which is how many times the single-group range
    /// fits into a region's week: the range above is for one group (quadriceps, or biceps), and legs are three
    /// of them (thighs in front, hamstrings and glutes, calves). Counting legs against one group's band showed
    /// every plan as far over.
    public static func groups(in region: TrainingBodyRegion) -> Int {
        switch region {
        case .legs: return 3
        case .back, .shoulders, .arms: return 2
        case .chest, .core, .other: return 1
        }
    }

    /// The weekly hard-set range for a body region: one group's range times the groups the region holds.
    public static func range(_ experience: TrainingExperience, region: TrainingBodyRegion) -> ClosedRange<Int> {
        let one = range(experience)
        let n = groups(in: region)
        return (one.lowerBound * n)...(one.upperBound * n)
    }

    /// Minutes one hard set takes with its rest.
    public static let minutesPerSet = 3.0

    /// The most hard sets a week holds at `sessionMinutes` on `days` days.
    public static func weeklyCeiling(sessionMinutes: Int, days: Int) -> Int {
        Int((Double(max(0, sessionMinutes)) / minutesPerSet).rounded(.down)) * max(0, days)
    }

    public enum Verdict: String, Codable, Equatable, Sendable { case under, within, over }

    /// How a group's weekly sets sit against its range.
    public static func verdict(weeklySets: Double, experience: TrainingExperience,
                               region: TrainingBodyRegion? = nil) -> Verdict {
        let r = region.map { range(experience, region: $0) } ?? range(experience)
        if weeklySets < Double(r.lowerBound) { return .under }
        if weeklySets > Double(r.upperBound) { return .over }
        return .within
    }

    /// The weekly target for each focused group, shrunk evenly when the time the wearer has cannot hold every
    /// group's lower bound; never below the beginner floor while time allows it.
    public static func targets(focus: [TrainingBodyRegion], experience: TrainingExperience, sessionMinutes: Int,
                               days: Int) -> [TrainingBodyRegion: Int] {
        guard !focus.isEmpty else { return [:] }
        let wanted = range(experience).lowerBound
        let ceiling = weeklyCeiling(sessionMinutes: sessionMinutes, days: days)
        let each = min(wanted, ceiling / focus.count)
        return Dictionary(uniqueKeysWithValues: focus.map { ($0, max(0, each)) })
    }
}
