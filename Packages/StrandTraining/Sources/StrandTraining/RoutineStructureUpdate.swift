import Foundation

/// How a finished session differed in shape from the routine it came from, as changes the wearer can take over one by
/// one (plan S2.4). The numbers have their own card (`RoutineTargetUpdate`); this is about exercises swapped, added,
/// left out or moved, and sets added or dropped.
///
/// Nothing is chosen for the wearer: `isSuggested` only orders what is likely meant to stay. Taking changes over goes
/// through `TrainingChange`, so it can be taken back as a whole.
///
/// Analysis migration required: no. An offer read from a logged workout.
public struct RoutineStructureUpdate: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable { case swapped, added, removed, sets, order }

    public struct Change: Identifiable, Codable, Equatable, Sendable {
        public let id: String
        public let routineId: UUID
        public let kind: Kind
        /// The routine's exercise, nil for one that was added and for the order.
        public let exerciseId: String?
        /// The exercise that took its place or was added.
        public let newExerciseId: String?
        /// Working sets in the routine and in the session.
        public let setsBefore: Int?
        public let setsAfter: Int?
        /// Likely a decision and not just how the day went.
        public let isSuggested: Bool
    }

    public let changes: [Change]
    public init(changes: [Change]) { self.changes = changes }
    public var isEmpty: Bool { changes.isEmpty }

    /// The differences. `setsAreEased` says that the session itself started with other set counts than the routine
    /// (a lighter day or week, a rising block); its set counts then say nothing about the routine and are left out.
    public static func make(workout: NativeWorkout, routines: [TrainingRoutine],
                            setsAreEased: Bool = false) -> RoutineStructureUpdate {
        let mine = routines.filter { workout.routineIds.contains($0.id) }
        var changes: [Change] = []
        for (position, routine) in mine.enumerated() {
            let performed = workout.exercises.filter { entry in
                entry.routineId == routine.id || (entry.routineId == nil && belongs(entry, to: position, mine, workout))
            }
            let planned = routine.exercises.map(\.exerciseId)
            let done = performed.map(\.exerciseId)
            let missing = routine.exercises.filter { !done.contains($0.exerciseId) }
            let extra = performed.filter { !planned.contains($0.exerciseId) }
            var taken = Set<String>()
            for line in missing {
                // An entry swapped in place keeps its routine. One swapped after its first set stands right behind it
                // without one, and its original was performed, so it reads as added; both are what happened.
                let swap = extra.first { $0.routineId == routine.id && !taken.contains($0.exerciseId)
                    && neighbour(of: $0.exerciseId, in: done) == neighbour(of: line.exerciseId, in: planned) }
                    ?? extra.first { $0.routineId == routine.id && !taken.contains($0.exerciseId) }
                if let swap {
                    taken.insert(swap.exerciseId)
                    changes.append(Change(id: "swapped:\(routine.id):\(line.id)", routineId: routine.id, kind: .swapped,
                                          exerciseId: line.exerciseId, newExerciseId: swap.exerciseId, setsBefore: nil,
                                          setsAfter: nil,
                                          isSuggested: swap.equipmentSnapshot?.standIn != true))
                } else {
                    changes.append(Change(id: "removed:\(routine.id):\(line.id)", routineId: routine.id, kind: .removed,
                                          exerciseId: line.exerciseId, newExerciseId: nil, setsBefore: nil,
                                          setsAfter: nil, isSuggested: false))
                }
            }
            var seen = Set<String>()
            for entry in extra where !taken.contains(entry.exerciseId) && seen.insert(entry.exerciseId).inserted {
                changes.append(Change(id: "added:\(routine.id):\(entry.exerciseId)", routineId: routine.id, kind: .added,
                                      exerciseId: nil, newExerciseId: entry.exerciseId, setsBefore: nil,
                                      setsAfter: workSets(entry.sets),
                                      isSuggested: entry.equipmentSnapshot?.standIn != true))
            }
            if !setsAreEased {
                for line in routine.exercises {
                    let entries = performed.filter { $0.exerciseId == line.exerciseId }
                    // The same exercise on two lines, or logged twice, cannot be told apart by its set count.
                    guard entries.count == 1, planned.filter({ $0 == line.exerciseId }).count == 1,
                          routine.circuits?.contains(where: { $0.groupId == line.supersetId }) != true else { continue }
                    let before = line.sets.filter { $0.phase == .work && $0.intensifier != .dropSet && $0.intensifier != .restPause }.count
                    let after = workSets(entries[0].sets)
                    guard before != after, before > 0, after > 0 else { continue }
                    changes.append(Change(id: "sets:\(routine.id):\(line.id)", routineId: routine.id, kind: .sets,
                                          exerciseId: line.exerciseId, newExerciseId: nil, setsBefore: before,
                                          setsAfter: after, isSuggested: after > before))
                }
            }
            let common = planned.filter(done.contains), doneOrder = done.filter(planned.contains)
            if common.count > 1, Set(common).count == common.count, Set(doneOrder).count == doneOrder.count, common != doneOrder {
                changes.append(Change(id: "order:\(routine.id)", routineId: routine.id, kind: .order, exerciseId: nil,
                                      newExerciseId: nil, setsBefore: nil, setsAfter: nil, isSuggested: false))
            }
        }
        return RoutineStructureUpdate(changes: changes)
    }

    /// The routines with the chosen changes, only those that really change. The routine's own values stay wherever a
    /// change does not speak about them: a swapped exercise keeps its sets, its rest and its place.
    public func apply(_ chosen: Set<String>, workout: NativeWorkout, routines: [TrainingRoutine], now: Int) -> [TrainingRoutine] {
        routines.compactMap { routine in
            var copy = routine
            let mine = changes.filter { $0.routineId == routine.id && chosen.contains($0.id) }
            for change in mine where change.kind == .swapped {
                guard let old = change.exerciseId, let new = change.newExerciseId,
                      let index = copy.exercises.firstIndex(where: { $0.exerciseId == old }) else { continue }
                let entry = workout.exercises.first { $0.exerciseId == new }
                copy.exercises[index].exerciseId = new
                copy.exercises[index].loadSemantics = entry?.equipmentSnapshot?.loadSemantics
                copy.exercises[index].barWeightKg = entry?.equipmentSnapshot?.barWeightKg
                copy.exercises[index].warmupSteps = nil
                // Weights belong to the exercise that was swapped out; the new one starts from what was lifted.
                let lifted = entry?.sets.filter { $0.phase == .work && $0.isCompleted } ?? []
                var ordinal = 0
                for s in copy.exercises[index].sets.indices where copy.exercises[index].sets[s].targetWeightKg != nil {
                    guard copy.exercises[index].sets[s].phase == .work else {
                        copy.exercises[index].sets[s].targetWeightKg = nil; continue
                    }
                    copy.exercises[index].sets[s].targetWeightKg = (lifted.indices.contains(ordinal) ? lifted[ordinal] : lifted.last)?.weightKg
                    ordinal += 1
                }
            }
            for change in mine where change.kind == .removed {
                guard let index = copy.exercises.firstIndex(where: { $0.exerciseId == change.exerciseId }),
                      copy.exercises.count > 1 else { continue }
                let group = copy.exercises[index].supersetId
                copy.exercises.remove(at: index)
                if let group, copy.exercises.filter({ $0.supersetId == group }).count < 2 {
                    for i in copy.exercises.indices where copy.exercises[i].supersetId == group { copy.exercises[i].supersetId = nil }
                    copy.circuits?.removeAll { $0.groupId == group }
                    if copy.circuits?.isEmpty == true { copy.circuits = nil }
                }
            }
            for change in mine where change.kind == .added {
                guard let entry = workout.exercises.first(where: { $0.exerciseId == change.newExerciseId }) else { continue }
                let line = RoutineExercise(exerciseId: entry.exerciseId, sets: RoutineFromWorkout.sets(of: entry, repSpan: 0),
                                           restSeconds: entry.restSeconds, warmupRestSeconds: entry.warmupRestSeconds,
                                           barWeightKg: entry.equipmentSnapshot?.barWeightKg,
                                           loadSemantics: entry.equipmentSnapshot?.loadSemantics, note: entry.note)
                // Behind the exercise it followed in the session, else at the end.
                let before = workout.exercises.prefix { $0.id != entry.id }.reversed()
                    .lazy.compactMap { done in copy.exercises.firstIndex { $0.exerciseId == done.exerciseId } }.first
                copy.exercises.insert(line, at: before.map { $0 + 1 } ?? copy.exercises.count)
            }
            for change in mine where change.kind == .sets {
                guard let index = copy.exercises.firstIndex(where: { $0.exerciseId == change.exerciseId }),
                      let after = change.setsAfter else { continue }
                copy.exercises[index].sets = Self.withWorkSets(after, copy.exercises[index].sets)
            }
            if mine.contains(where: { $0.kind == .order }) {
                let order = workout.exercises.map(\.exerciseId)
                let slots = copy.exercises.indices.filter { order.contains(copy.exercises[$0].exerciseId) }
                let sorted = slots.map { copy.exercises[$0] }
                    .sorted { order.firstIndex(of: $0.exerciseId)! < order.firstIndex(of: $1.exerciseId)! }
                for (slot, line) in zip(slots, sorted) { copy.exercises[slot] = line }
            }
            guard copy != routine else { return nil }
            copy.updatedAt = now
            return copy
        }
    }

    /// A line with `count` plain working sets: the last ones go with what hangs off them, or the last one is repeated.
    static func withWorkSets(_ count: Int, _ sets: [RoutineSetPlan]) -> [RoutineSetPlan] {
        let isMain = { (s: RoutineSetPlan) in s.phase == .work && s.intensifier != .dropSet && s.intensifier != .restPause }
        var out = sets
        while out.filter(isMain).count > max(1, count), let last = out.lastIndex(where: isMain) {
            var end = last + 1
            while end < out.count, out[end].phase == .work { end += 1 }
            out.removeSubrange(last..<end)
        }
        while out.filter(isMain).count < count, let last = out.last(where: isMain) {
            out.append(RoutineSetPlan(intensifier: last.intensifier, targetWeightKg: last.targetWeightKg,
                                      repsMin: last.repsMin, repsMax: last.repsMax, targetDurationS: last.targetDurationS,
                                      targetDistanceM: last.targetDistanceM,
                                      intensifierConfiguration: last.intensifierConfiguration, tempo: last.tempo,
                                      targetRIR: last.targetRIR, holdPerRepS: last.holdPerRepS))
        }
        return out
    }

    private static func workSets(_ sets: [NativeWorkoutSet]) -> Int {
        sets.filter { $0.phase == .work && $0.isCompleted && !$0.isClusterSegment }.count
    }

    /// Added exercises carry no routine: they belong to the routine of the last planned exercise before them, the
    /// first routine when they came first.
    private static func belongs(_ entry: NativeWorkoutExercise, to position: Int, _ routines: [TrainingRoutine],
                                _ workout: NativeWorkout) -> Bool {
        let before = workout.exercises.prefix { $0.id != entry.id }.reversed().lazy.compactMap(\.routineId).first
        let owner = before.flatMap { id in routines.firstIndex { $0.id == id } } ?? 0
        return owner == position
    }

    /// The exercise in front of one, which tells which of several swaps this is; empty for the first.
    private static func neighbour(of exerciseId: String, in order: [String]) -> String {
        guard let index = order.firstIndex(of: exerciseId), index > 0 else { return "" }
        return order[index - 1]
    }
}
