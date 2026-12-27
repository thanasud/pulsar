import Foundation
import StrandAnalytics

// WeightGoalStart.swift — where a goal to lose or gain weight counts from: a typed weight, or a day whose weigh-in is
// looked up. The setup and the editor of both platforms ask the same rules here, so none of them saves a start the
// others would refuse.
//
// The start day is a `yyyy-MM-dd` key, never an instant: a stored midnight names the day before once the wearer has
// flown west.
//
// Analysis migration required: no.

public enum WeightGoalStart {
    public enum Direction: Equatable, Sendable { case lose, gain }

    /// Why a start cannot be saved.
    public enum Problem: Equatable, Sendable {
        /// A start day was chosen, with no weigh-in on it or before it.
        case noReading
        /// Not a body weight.
        case implausible
        /// Losing weight from a start that is not above the target. Read as it stands, such a goal would count
        /// upwards and be reached at once.
        case notAboveTarget
        /// Gaining weight from a start that is not below the target.
        case notBelowTarget
    }

    /// The least distance between start and target, half of the last digit the screens show.
    public static let minimumDistanceKg = 0.05

    /// Which way a range points; nil without both ends or when they are the same.
    public static func direction(from start: Double?, to target: Double?) -> Direction? {
        guard let start, let target, start != target else { return nil }
        return target < start ? .lose : .gain
    }

    /// What keeps this start from being saved, or nil. A missing number is no problem by itself (a half-filled editor
    /// is work in progress), except where a start day was to supply it.
    public static func problem(direction: Direction?, startDay: String?, startKg: Double?,
                               targetKg: Double?) -> Problem? {
        guard let startKg else { return startDay == nil ? nil : .noReading }
        guard GoalMeasure.isPlausible(startKg, cfg: GoalMeasure.weightTrend) else { return .implausible }
        guard let direction, let targetKg else { return nil }
        switch direction {
        case .lose: return startKg - targetKg >= minimumDistanceKg ? nil : .notAboveTarget
        case .gain: return targetKg - startKg >= minimumDistanceKg ? nil : .notBelowTarget
        }
    }

    /// The weigh-in a start day supplies: the last one on that day, else the nearest before it. `history` is newest
    /// first (`WeightSeries.mergeEntries`). A day still ahead supplies none; one day of grace, because a day picked
    /// further east is tomorrow here.
    public static func entry(onDay day: String?, history: [WeightEntry], now: Date = Date()) -> WeightEntry? {
        guard let day, day <= StoreReader.localDayKey(now.addingTimeInterval(86_400)) else { return nil }
        return history.first { $0.day <= day && GoalMeasure.isPlausible($0.value, cfg: GoalMeasure.weightTrend) }
    }

    /// What the wearer weighs now: the last weigh-in inside the window goals are judged over
    /// (`GoalMeasure.weightWindowDays`), nil when none is that recent. `history` is newest first.
    public static func currentKg(history: [WeightEntry], now: Date = Date()) -> Double? {
        let from = StoreReader.localDayKey(now.addingTimeInterval(-Double(GoalMeasure.weightWindowDays) * 86_400))
        return history.first { $0.day >= from && GoalMeasure.isPlausible($0.value, cfg: GoalMeasure.weightTrend) }?.value
    }
}
