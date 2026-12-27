import Foundation

/// Help with the weight of an exercise the wearer has never logged: how to find a first weight, then whether the next
/// set should go up or down, read from the set just done.
///
/// It never names a number of its own. A first weight guessed from body data can be far off for one person, while the
/// first set shows it at once: the repetitions done against the ones asked for, and the effort when it was rated.
///
/// Analysis migration required: no. A readout of the open workout, nothing is stored.
public enum FirstTimeGuide {
    public enum Hint: String, CaseIterable, Codable, Sendable {
        /// Before the first set of a barbell exercise: a few repetitions with the empty bar, then add weight.
        case startWithBar = "start_with_bar"
        /// Before the first set of any other loaded exercise.
        case pickWeight = "pick_weight"
        /// The set was clearly easy: a little more next time.
        case goUp = "go_up"
        /// The set was too much: a little less next time.
        case goDown = "go_down"
        /// The set says nothing about how much was left: the question to ask oneself.
        case askYourself = "ask_yourself"
    }

    /// Repetitions left from which a set counts as clearly easy, and below which it was too much.
    static let easyFrom = 4.0
    static let tooMuchBelow = 1.0

    /// The line above the sets, or nil when there is nothing to say: the exercise was done before, it carries no weight,
    /// every working set is done, or the last one fitted.
    ///
    /// - Parameters:
    ///   - sets: the exercise's sets as they stand in the open workout.
    ///   - doneBefore: whether an earlier workout, logged here or imported, holds a working set of it.
    public static func hint(sets: [NativeWorkoutSet], mode: TrainingMeasurementMode, equipmentIds: [String],
                            doneBefore: Bool) -> Hint? {
        guard !doneBefore, mode == .weightReps else { return nil }
        // A drop or rest-pause segment belongs to the set before it and says nothing about a fresh one.
        let work = sets.filter { $0.phase == .work && $0.parentSetId == nil }
        guard let next = work.first(where: { !$0.isCompleted }) else { return nil }
        guard let done = work.last(where: \.isCompleted) else {
            let gear = Set(equipmentIds.map(TrainingEquipmentCatalog.canonical))
            return gear.contains("barbell") ? .startWithBar : .pickWeight
        }
        // The wearer already answered with another weight: nothing left to say.
        if let before = done.weightKg, let after = next.weightKg, abs(before - after) > 0.01 { return nil }
        if let effort = done.effort {
            let left = effort.scale == .rir ? effort.value : 10 - effort.value
            if left >= easyFrom { return .goUp }
            return left < tooMuchBelow ? .goDown : nil
        }
        if let did = reps(done), let asked = reps(next) {
            if did >= asked + 3 { return .goUp }
            if did <= asked - 2 { return .goDown }
        }
        return .askYourself
    }

    private static func reps(_ set: NativeWorkoutSet) -> Int? {
        set.reps ?? set.leftReps.flatMap { left in set.rightReps.map { min(left, $0) } }
    }
}
