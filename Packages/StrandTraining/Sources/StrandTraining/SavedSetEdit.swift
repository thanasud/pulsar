import Foundation

/// Edits to one set of a saved strength workout. Pure, so a refused write leaves the stored value alone.
public enum SavedSetEdit {
    /// The fields a saved set is edited with: the logger's own columns, but a set that already carries
    /// left and right repetitions is edited side by side whatever the catalogue says today.
    public static func inputs(for set: NativeWorkoutSet, mode: TrainingMeasurementMode?,
                              semantics: ExerciseLoadSemantics?, unilateral: Bool) -> [TrainingSetColumns.Input] {
        let sided = set.leftReps != nil || set.rightReps != nil || (unilateral && set.reps == nil)
        if let mode {
            return TrainingSetColumns.inputs(mode: mode, semantics: semantics, unilateral: sided)
        }
        // No definition: show what the set holds.
        var inputs: [TrainingSetColumns.Input] = []
        if set.weightKg != nil { inputs.append(.weight) }
        if set.distanceM != nil { inputs.append(.distance) }
        if set.durationS != nil { inputs.append(.seconds) }
        if sided { inputs += [.left, .right] } else if set.reps != nil || inputs.isEmpty { inputs.append(.reps) }
        return inputs
    }

    /// A tap on a whole effort number: that number, a second tap adds a half (not above 10), a third clears.
    public static func effort(tapping whole: Double, current: TrainingEffortRating?,
                              scale: TrainingEffortScale) -> TrainingEffortRating? {
        let value = current?.scale == scale ? current?.value : nil
        if value == whole, let half = TrainingEffortRating(scale: scale, value: whole + 0.5) { return half }
        if value == whole || value == whole + 0.5 { return nil }
        return TrainingEffortRating(scale: scale, value: whole)
    }

    public static func updatingSet(in workout: NativeWorkout, exerciseIndex: Int, setIndex: Int,
                                   to edited: NativeWorkoutSet) -> NativeWorkout {
        guard workout.exercises.indices.contains(exerciseIndex),
              workout.exercises[exerciseIndex].sets.indices.contains(setIndex),
              workout.exercises[exerciseIndex].sets[setIndex].id == edited.id else { return workout }
        var set = edited
        set.weightKg = set.weightKg.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        set.distanceM = set.distanceM.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        set.durationS = set.durationS.flatMap { $0 > 0 ? $0 : nil }
        set.reps = set.reps.flatMap { $0 > 0 ? $0 : nil }
        if set.leftReps != nil || set.rightReps != nil { set.reps = nil }
        var updated = workout
        updated.exercises[exerciseIndex].sets[setIndex] = set
        return updated
    }

    /// Nil when the set is the workout's last one: an empty workout is never stored.
    public static func deletingSet(from workout: NativeWorkout, exerciseIndex: Int,
                                   setIndex: Int) -> NativeWorkout? {
        guard workout.exercises.indices.contains(exerciseIndex),
              workout.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return workout }
        var updated = workout
        let removed = updated.exercises[exerciseIndex].sets.remove(at: setIndex)
        if updated.exercises[exerciseIndex].sets.isEmpty {
            updated.exercises.remove(at: exerciseIndex)
        } else {
            for i in updated.exercises[exerciseIndex].sets.indices {
                updated.exercises[exerciseIndex].sets[i].index = i
                if updated.exercises[exerciseIndex].sets[i].parentSetId == removed.id {
                    updated.exercises[exerciseIndex].sets[i].parentSetId = nil
                }
            }
        }
        return updated.exercises.isEmpty ? nil : updated
    }
}
