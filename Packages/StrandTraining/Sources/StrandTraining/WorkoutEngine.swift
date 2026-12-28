import Foundation

public enum WorkoutMutationError: Error, Equatable {
    case exerciseNotFound
    case setNotFound
    case invalidPosition
    case noCompletedWork
    case invalidEndTime
}

public enum NativeWorkoutEngine {
    public static func draft(title: String, day: String, startTs: Int,
                             routines: [TrainingRoutine], tracker: SessionTrackerAttribution? = nil,
                             exerciseDefinitions: [String: TrainingExercise] = [:]) -> WorkoutDraft {
        var entries: [NativeWorkoutExercise] = []
        for routine in routines {
            entries += routine.exercises.map { planned in
                let definition = exerciseDefinitions[planned.exerciseId]
                let semantics = planned.loadSemantics
                    ?? ExerciseLoadSemantics.defaultValue(for: definition?.mode ?? .weightReps,
                                                          equipmentIds: definition?.equipmentIds ?? [])
                var entry = NativeWorkoutExercise(
                    exerciseId: planned.exerciseId,
                    routineId: routine.id,
                    sets: plannedSets(planned.sets),
                    restSeconds: planned.restSeconds,
                    warmupRestSeconds: planned.warmupRestSeconds,
                    supersetId: planned.supersetId,
                    excludeFromProgression: routine.excludeFromProgression,
                    equipmentSnapshot: EquipmentSnapshot(
                        equipmentIds: definition?.equipmentIds ?? [], loadSemantics: semantics,
                        barWeightKg: planned.barWeightKg),
                    note: planned.note)
                entry.warmupSteps = planned.warmupSteps
                return entry
            }
        }
        var draft = WorkoutDraft(title: title, startedAt: startTs, plannedDay: day,
                                 routineIds: routines.map(\.id), exercises: entries, tracker: tracker)
        let circuits = routines.flatMap { $0.circuits ?? [] }.filter { plan in
            entries.contains { $0.supersetId == plan.groupId }
        }
        if !circuits.isEmpty { draft.circuits = circuits.map { CircuitRun(plan: $0) } }
        return draft
    }

    /// Converts routine targets into performed-set rows and links drop/rest-pause rows to the nearest
    /// preceding work set. The relationship is explicit without creating a second set hierarchy.
    public static func plannedSets(_ plans: [RoutineSetPlan]) -> [NativeWorkoutSet] {
        var result: [NativeWorkoutSet] = []
        var originIndex: Int?
        var segmentCount = 0
        for (offset, plan) in plans.enumerated() {
            var set = NativeWorkoutSet(index: offset, phase: plan.phase,
                intensifier: plan.intensifier, weightKg: plan.targetWeightKg, reps: plan.repsMin,
                targetDurationS: plan.targetDurationS, durationS: plan.targetDurationS,
                distanceM: plan.targetDistanceM, holdPerRepS: plan.holdPerRepS)
            if plan.phase == .work && (plan.intensifier == .dropSet || plan.intensifier == .restPause),
               let originIndex {
                let cluster = result[originIndex].clusterId ?? UUID()
                result[originIndex].clusterId = cluster
                set.clusterId = cluster
                set.parentSetId = result[originIndex].id
                segmentCount += 1
                set.segmentIndex = segmentCount
            } else if plan.phase == .work {
                originIndex = result.count
                segmentCount = 0
            } else {
                originIndex = nil
                segmentCount = 0
            }
            result.append(set)
        }
        return result
    }

    public static func addExercise(_ exerciseId: String, to draft: inout WorkoutDraft,
                                   sets: [NativeWorkoutSet] = [],
                                   definition: TrainingExercise? = nil,
                                   loadSemantics: ExerciseLoadSemantics? = nil) {
        let semantics = loadSemantics
            ?? ExerciseLoadSemantics.defaultValue(for: definition?.mode ?? .weightReps,
                                                   equipmentIds: definition?.equipmentIds ?? [])
        draft.exercises.append(.init(
            exerciseId: exerciseId, sets: sets,
            equipmentSnapshot: EquipmentSnapshot(
                equipmentIds: definition?.equipmentIds ?? [], loadSemantics: semantics)))
        touch(&draft)
    }

    /// Appends an editable set using the preceding set's measurable targets. Completion and effort
    /// belong to the performed set, so a new row never inherits either of them.
    public static func appendSet(to exerciseId: UUID, in draft: inout WorkoutDraft) throws {
        guard let exerciseIndex = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        let previous = draft.exercises[exerciseIndex].sets.last
        let measurementSource: NativeWorkoutSet?
        if let parentId = previous?.parentSetId {
            measurementSource = draft.exercises[exerciseIndex].sets.first { $0.id == parentId }
        } else {
            measurementSource = previous
        }
        draft.exercises[exerciseIndex].sets.append(.init(
            index: draft.exercises[exerciseIndex].sets.count,
            phase: measurementSource?.phase ?? .work,
            intensifier: .none,
            weightKg: measurementSource?.weightKg,
            reps: measurementSource?.reps,
            leftReps: measurementSource?.leftReps,
            rightReps: measurementSource?.rightReps,
            targetDurationS: measurementSource?.targetDurationS,
            durationS: measurementSource?.durationS,
            distanceM: measurementSource?.distanceM, holdPerRepS: measurementSource?.holdPerRepS))
        touch(&draft)
    }

    /// Whether this set may be removed: an exercise keeps at least one row, and a set other rows hang off
    /// (a drop or rest-pause segment) cannot be pulled out from under them.
    public static func canRemoveSet(_ setId: UUID, from exerciseId: UUID, in draft: WorkoutDraft) -> Bool {
        guard let exercise = draft.exercises.first(where: { $0.id == exerciseId }),
              exercise.sets.contains(where: { $0.id == setId }) else { return false }
        return exercise.sets.count > 1 && !exercise.sets.contains { $0.parentSetId == setId }
    }

    /// Removes a set the wearer added by mistake and renumbers what is left.
    ///
    /// The rule lived in the Apple session model alone, so Android had no way to take a set back at all
    /// and a wearer who tapped "add set" once too often was stuck with it (issue #43). One rule, both
    /// platforms: the Apple model calls this too.
    public static func removeSet(_ setId: UUID, from exerciseId: UUID, in draft: inout WorkoutDraft) throws {
        guard let exerciseIndex = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        guard canRemoveSet(setId, from: exerciseId, in: draft) else { throw WorkoutMutationError.invalidPosition }
        draft.exercises[exerciseIndex].sets.removeAll { $0.id == setId }
        for index in draft.exercises[exerciseIndex].sets.indices {
            draft.exercises[exerciseIndex].sets[index].index = index
        }
        touch(&draft)
    }

    /// Copies one set's measurements into every LATER set of the same exercise that is still open.
    ///
    /// Deliberately an action the wearer asks for, not something that happens while they type. Writing
    /// the first set through to the others automatically would overwrite what somebody set on purpose,
    /// and a pyramid or a drop set is exactly that. A set that is already ticked off is an account of
    /// what was lifted, so it is never rewritten either; nor are warm-ups, which are not the working
    /// weight, nor the segments hanging off a cluster, which take their numbers from their origin set.
    ///
    /// Only the measurements travel. Completion, effort and the phase belong to the set that performed
    /// them (issue #43).
    @discardableResult
    public static func copySetToOpenSets(_ setId: UUID, from exerciseId: UUID,
                                         in draft: inout WorkoutDraft) throws -> Int {
        guard let e = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        guard let index = draft.exercises[e].sets.firstIndex(where: { $0.id == setId }) else {
            throw WorkoutMutationError.invalidPosition
        }
        let source = draft.exercises[e].sets[index]
        var copied = 0
        for i in draft.exercises[e].sets.indices where i > index {
            let target = draft.exercises[e].sets[i]
            guard !target.isCompleted, target.phase == source.phase, target.parentSetId == nil else { continue }
            draft.exercises[e].sets[i].weightKg = source.weightKg
            draft.exercises[e].sets[i].reps = source.reps
            draft.exercises[e].sets[i].leftReps = source.leftReps
            draft.exercises[e].sets[i].rightReps = source.rightReps
            draft.exercises[e].sets[i].targetDurationS = source.targetDurationS
            draft.exercises[e].sets[i].durationS = source.durationS
            draft.exercises[e].sets[i].distanceM = source.distanceM
            copied += 1
        }
        if copied > 0 { touch(&draft) }
        return copied
    }

    /// Adds one technique segment to a work set, right after the set and the segments it already has, so
    /// the drop follows the set it drops from. The origin and every segment share one cluster;
    /// analytics can therefore distinguish one logical effort from several recorded rows.
    public static func appendSegment(to originSetId: UUID, intensifier: TrainingSetIntensifier,
                                     in draft: inout WorkoutDraft) throws {
        guard intensifier == .dropSet || intensifier == .restPause else {
            throw WorkoutMutationError.invalidPosition
        }
        for exerciseIndex in draft.exercises.indices {
            guard let originIndex = draft.exercises[exerciseIndex].sets.firstIndex(where: {
                $0.id == originSetId && $0.phase == .work && $0.parentSetId == nil
            }) else { continue }
            let origin = draft.exercises[exerciseIndex].sets[originIndex]
            let cluster = origin.clusterId ?? UUID()
            draft.exercises[exerciseIndex].sets[originIndex].clusterId = cluster
            let segmentNumber = draft.exercises[exerciseIndex].sets.filter {
                $0.clusterId == cluster && $0.parentSetId == originSetId
            }.count + 1
            let insertion = (draft.exercises[exerciseIndex].sets.lastIndex {
                $0.parentSetId == originSetId
            } ?? originIndex) + 1
            draft.exercises[exerciseIndex].sets.insert(.init(
                index: insertion, phase: .work,
                intensifier: intensifier, weightKg: origin.weightKg, reps: origin.reps,
                leftReps: origin.leftReps, rightReps: origin.rightReps,
                targetDurationS: origin.targetDurationS, durationS: origin.durationS,
                distanceM: origin.distanceM, clusterId: cluster,
                parentSetId: originSetId, segmentIndex: segmentNumber), at: insertion)
            for index in draft.exercises[exerciseIndex].sets.indices {
                draft.exercises[exerciseIndex].sets[index].index = index
            }
            touch(&draft)
            return
        }
        throw WorkoutMutationError.setNotFound
    }

    /// Adds a single drop-set segment after the given set at a lower weight than that set (T1-65).
    /// Opt-in helper for the new one-exercise logger; leaves `appendSegment` unchanged for Mac and Android.
    public static func appendDropSet(after originSetId: UUID, stepKg: Double = 2.5,
                                     in draft: inout WorkoutDraft) throws {
        for exerciseIndex in draft.exercises.indices {
            guard let originIndex = draft.exercises[exerciseIndex].sets.firstIndex(where: {
                $0.id == originSetId && $0.phase == .work && $0.parentSetId == nil
            }) else { continue }
            let origin = draft.exercises[exerciseIndex].sets[originIndex]
            let cluster = origin.clusterId ?? UUID()
            draft.exercises[exerciseIndex].sets[originIndex].clusterId = cluster
            let segmentNumber = draft.exercises[exerciseIndex].sets.filter {
                $0.clusterId == cluster && $0.parentSetId == originSetId
            }.count + 1
            let insertion = (draft.exercises[exerciseIndex].sets.lastIndex {
                $0.parentSetId == originSetId
            } ?? originIndex) + 1
            let step = stepKg > 0 ? stepKg : 2.5
            let reducedWeight: Double? = origin.weightKg.map { weight in
                guard weight > 0 else { return 0 }
                let target = weight * 0.8
                let rounded = (target / step).rounded(.down) * step
                let lower = rounded < weight ? rounded : weight - step
                return max(0, lower)
            }
            draft.exercises[exerciseIndex].sets.insert(.init(
                index: insertion, phase: .work,
                intensifier: .dropSet, weightKg: reducedWeight, reps: origin.reps,
                leftReps: origin.leftReps, rightReps: origin.rightReps,
                targetDurationS: origin.targetDurationS, durationS: origin.durationS,
                distanceM: origin.distanceM, clusterId: cluster,
                parentSetId: originSetId, segmentIndex: segmentNumber), at: insertion)
            for index in draft.exercises[exerciseIndex].sets.indices {
                draft.exercises[exerciseIndex].sets[index].index = index
            }
            touch(&draft)
            return
        }
        throw WorkoutMutationError.setNotFound
    }

    /// Appends one warm-up set at a time before the first working set (T1-74).
    /// Opt-in helper for the new one-exercise logger; leaves `addWarmup` unchanged for Mac and Android.
    @discardableResult
    public static func appendSingleWarmup(to exerciseId: UUID, mode: TrainingMeasurementMode,
                                          incrementKg: Double = 2.5,
                                          in draft: inout WorkoutDraft) throws -> Int {
        guard let e = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        let exercise = draft.exercises[e]
        let existingWarmups = exercise.sets.filter { $0.phase == .warmup }
        let firstWork = exercise.sets.first(where: { $0.phase == .work })
        let step = incrementKg > 0 ? incrementKg : 2.5
        let weightKg: Double?
        if let workWeight = firstWork?.weightKg, workWeight > 0, mode != .bodyweightReps && mode != .repetitions && mode != .duration && mode != .distanceDuration {
            let fraction: Double
            switch existingWarmups.count {
            case 0: fraction = 0.5
            case 1: fraction = 0.7
            default: fraction = 0.85
            }
            let raw = (workWeight * fraction / step).rounded(.down) * step
            weightKg = max(0, min(workWeight, raw))
        } else {
            weightKg = existingWarmups.last?.weightKg ?? firstWork?.weightKg
        }
        // A timed or distance warm-up has no repetitions to count; a made-up 8 would be saved unseen.
        let reps = mode.recordsRepetitions ? existingWarmups.last?.reps ?? firstWork?.reps ?? 8 : nil
        let newSet = NativeWorkoutSet(index: 0, phase: .warmup, weightKg: weightKg, reps: reps,
                                      targetDurationS: firstWork?.targetDurationS, durationS: firstWork?.durationS,
                                      distanceM: firstWork?.distanceM)
        let insertion = exercise.sets.firstIndex(where: { $0.phase == .work }) ?? exercise.sets.count
        draft.exercises[e].sets.insert(newSet, at: insertion)
        for index in draft.exercises[e].sets.indices { draft.exercises[e].sets[index].index = index }
        touch(&draft)
        return 1
    }

    public static func clusters(in exercise: NativeWorkoutExercise) -> [SetCluster] {
        let grouped = Dictionary(grouping: exercise.sets.compactMap { set -> NativeWorkoutSet? in
            set.clusterId == nil ? nil : set
        }, by: { $0.clusterId! })
        return grouped.compactMap { id, sets in
            guard let origin = sets.first(where: { $0.parentSetId == nil }) else { return nil }
            let segments = sets.filter { $0.parentSetId == origin.id }
                .sorted { ($0.segmentIndex ?? 0) < ($1.segmentIndex ?? 0) }
            return SetCluster(id: id, originSetId: origin.id, segmentSetIds: segments.map(\.id))
        }.sorted { $0.originSetId.uuidString < $1.originSetId.uuidString }
    }

    public static func restSeconds(after set: NativeWorkoutSet,
                                   in exercise: NativeWorkoutExercise) -> Int {
        set.phase == .warmup ? (exercise.warmupRestSeconds ?? exercise.restSeconds) : exercise.restSeconds
    }

    /// Fills planned blanks from the newest completed performance of the same exercise. Explicit
    /// routine targets always win, and history is copied value-by-value rather than as a JSON draft.
    public static func prefillLastPerformance(_ draft: inout WorkoutDraft,
                                              history: [NativeWorkout]) {
        let newest = history.sorted { $0.startedAt > $1.startedAt }
        for exerciseIndex in draft.exercises.indices {
            let exerciseId = draft.exercises[exerciseIndex].exerciseId
            guard let previous = newest.lazy.compactMap({ workout in
                workout.exercises.first { $0.exerciseId == exerciseId }
            }).first else { continue }
            // Warm-ups pair with warm-ups and work sets with work sets, each in their order, so a
            // session with a different number of warm-ups does not shift a warm-up weight onto work.
            let priorByPhase = Dictionary(grouping: previous.sets, by: \.phase)
            var seenByPhase: [TrainingSetPhase: Int] = [:]
            for setIndex in draft.exercises[exerciseIndex].sets.indices {
                let phase = draft.exercises[exerciseIndex].sets[setIndex].phase
                let ordinal = seenByPhase[phase, default: 0]
                seenByPhase[phase] = ordinal + 1
                guard let candidates = priorByPhase[phase], candidates.indices.contains(ordinal) else { continue }
                let prior = candidates[ordinal]
                if draft.exercises[exerciseIndex].sets[setIndex].weightKg == nil {
                    draft.exercises[exerciseIndex].sets[setIndex].weightKg = prior.weightKg
                }
                if draft.exercises[exerciseIndex].sets[setIndex].reps == nil,
                   draft.exercises[exerciseIndex].sets[setIndex].leftReps == nil,
                   draft.exercises[exerciseIndex].sets[setIndex].rightReps == nil {
                    draft.exercises[exerciseIndex].sets[setIndex].reps = prior.reps
                    draft.exercises[exerciseIndex].sets[setIndex].leftReps = prior.leftReps
                    draft.exercises[exerciseIndex].sets[setIndex].rightReps = prior.rightReps
                }
                if draft.exercises[exerciseIndex].sets[setIndex].durationS == nil {
                    draft.exercises[exerciseIndex].sets[setIndex].durationS = prior.durationS
                }
                if draft.exercises[exerciseIndex].sets[setIndex].distanceM == nil {
                    draft.exercises[exerciseIndex].sets[setIndex].distanceM = prior.distanceM
                }
            }
        }
        touch(&draft)
    }

    public static func removeExercise(_ id: UUID, from draft: inout WorkoutDraft) throws {
        guard let index = draft.exercises.firstIndex(where: { $0.id == id }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        let group = draft.exercises[index].supersetId
        draft.exercises.remove(at: index)
        if let group, draft.exercises.filter({ $0.supersetId == group }).count < 2 {
            for i in draft.exercises.indices where draft.exercises[i].supersetId == group {
                draft.exercises[i].supersetId = nil
            }
        }
        touch(&draft)
    }

    /// Ends an exercise early. Completed sets stay; unfinished sets are removed. An exercise without a
    /// completed set is removed entirely, dissolving a superset that would be left with one member.
    public static func skipRemainingSets(of exerciseId: UUID, in draft: inout WorkoutDraft) throws {
        guard let index = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        let completed = draft.exercises[index].sets.filter(\.isCompleted)
        guard !completed.isEmpty else {
            try removeExercise(exerciseId, from: &draft)
            return
        }
        let kept = Set(completed.map(\.id))
        draft.exercises[index].sets = completed.enumerated().map { offset, set in
            var value = set
            value.index = offset
            if let parent = value.parentSetId, !kept.contains(parent) {
                value.parentSetId = nil
                value.segmentIndex = nil
            }
            return value
        }
        touch(&draft)
    }

    public static func moveExercise(_ id: UUID, to position: Int,
                                    in draft: inout WorkoutDraft) throws {
        guard draft.exercises.indices.contains(position) else { throw WorkoutMutationError.invalidPosition }
        guard let old = draft.exercises.firstIndex(where: { $0.id == id }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        let value = draft.exercises.remove(at: old)
        draft.exercises.insert(value, at: min(position, draft.exercises.count))
        touch(&draft)
    }

    /// Moves an exercise up or down by `offset` places. An offset that would leave the list is refused, so the
    /// first exercise cannot go up and the last cannot go down.
    public static func moveExercise(_ id: UUID, by offset: Int, in draft: inout WorkoutDraft) throws {
        guard let from = draft.exercises.firstIndex(where: { $0.id == id }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        try moveExercise(id, to: from + offset, in: &draft)
    }

    /// The exercises that move together: the superset `id` is in, or the exercise alone, in their order.
    private static func group(of id: UUID, in draft: WorkoutDraft) -> [NativeWorkoutExercise] {
        guard let exercise = draft.exercises.first(where: { $0.id == id }) else { return [] }
        guard let superset = exercise.supersetId else { return [exercise] }
        return draft.exercises.filter { $0.supersetId == superset }
    }

    /// Whether `postponeExercise` would change anything: an exercise that already stands last has no later place.
    public static func canPostpone(_ id: UUID, in draft: WorkoutDraft) -> Bool {
        let ids = Set(group(of: id, in: draft).map(\.id))
        guard let last = draft.exercises.last else { return false }
        return !ids.isEmpty && !ids.contains(last.id)
    }

    /// Moves an exercise to the end of the session, since its machine is taken right now, and the focus on to the next
    /// one with open sets. A superset moves as a whole.
    public static func postponeExercise(_ id: UUID, in draft: inout WorkoutDraft) {
        guard canPostpone(id, in: draft) else { return }
        let moving = group(of: id, in: draft), ids = Set(moving.map(\.id))
        let from = draft.exercises.firstIndex { ids.contains($0.id) } ?? 0
        let rest = draft.exercises.filter { !ids.contains($0.id) }
        draft.exercises = rest + moving
        let open = { (e: NativeWorkoutExercise) in e.sets.contains { !$0.isCompleted } }
        if let next = rest.dropFirst(from).first(where: open) ?? rest.first(where: open) ?? moving.first {
            draft.cursor = .init(exerciseId: next.id, setId: next.sets.first { !$0.isCompleted }?.id)
        }
        touch(&draft)
    }

    /// Changes a set's phase (warm-up or working) and its intensifier (none, to failure, AMRAP). Moved out of the
    /// iPhone's session model so Android's logger answers the same way (`NativeWorkoutSessionModel.setKind`).
    public static func setKind(_ setId: UUID, ofExercise exerciseId: UUID, phase: TrainingSetPhase,
                               intensifier: TrainingSetIntensifier, in draft: inout WorkoutDraft) throws {
        guard let e = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        guard let i = draft.exercises[e].sets.firstIndex(where: { $0.id == setId }) else {
            throw WorkoutMutationError.setNotFound
        }
        draft.exercises[e].sets[i].phase = phase
        draft.exercises[e].sets[i].intensifier = intensifier
        touch(&draft)
    }

    /// A copy of a set right after it, with its numbers and its effort but not its completion. A drop or
    /// rest-pause segment is copied as a plain set of its own.
    public static func duplicateSet(_ setId: UUID, ofExercise exerciseId: UUID, in draft: inout WorkoutDraft) throws {
        guard let e = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        guard let i = draft.exercises[e].sets.firstIndex(where: { $0.id == setId }) else {
            throw WorkoutMutationError.setNotFound
        }
        let source = draft.exercises[e].sets[i]
        let duplicate = NativeWorkoutSet(index: 0, phase: source.phase,
                                         intensifier: source.isClusterSegment ? .none : source.intensifier,
                                         weightKg: source.weightKg, reps: source.reps,
                                         leftReps: source.leftReps, rightReps: source.rightReps,
                                         targetDurationS: source.targetDurationS,
                                         durationS: source.durationS, distanceM: source.distanceM,
                                         effort: source.effort, holdPerRepS: source.holdPerRepS)
        draft.exercises[e].sets.insert(duplicate, at: i + 1)
        for index in draft.exercises[e].sets.indices { draft.exercises[e].sets[index].index = index }
        touch(&draft)
    }

    /// Puts a warm-up ramp in front of an exercise's first working set, from that set's load
    /// (`WarmupPlanner`). Nothing happens without a load to ramp from. The steps the routine gives this exercise win
    /// over `steps`, which are the wearer's for every exercise.
    @discardableResult
    public static func addWarmup(to exerciseId: UUID, mode: TrainingMeasurementMode, incrementKg: Double = 2.5,
                                 steps: [WarmupStep]? = nil, loads: [Double]? = nil,
                                 in draft: inout WorkoutDraft) throws -> Int {
        guard let e = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        let exercise = draft.exercises[e]
        let firstWork = exercise.sets.first(where: { $0.phase == .work })
        let suggestions = (exercise.warmupSteps ?? steps).map {
            WarmupPlanner.suggestedSets(firstWorkSetKg: firstWork?.weightKg, mode: mode, incrementKg: incrementKg,
                                        steps: $0, loads: loads)
        } ?? WarmupPlanner.suggestedSets(firstWorkSetKg: firstWork?.weightKg, mode: mode,
                                         incrementKg: incrementKg, count: 3)
        guard !suggestions.isEmpty else { return 0 }
        let sets = suggestions.map { suggestion in
            NativeWorkoutSet(index: 0, phase: .warmup, weightKg: suggestion.targetWeightKg,
                             reps: suggestion.repsMin ?? firstWork?.reps ?? 8)
        }
        let insertion = exercise.sets.firstIndex(where: { $0.phase == .work }) ?? exercise.sets.count
        draft.exercises[e].sets.insert(contentsOf: sets, at: insertion)
        for index in draft.exercises[e].sets.indices { draft.exercises[e].sets[index].index = index }
        touch(&draft)
        return sets.count
    }

    /// Swaps an exercise in a session (Training Load plan Q29, the same on both platforms). An entry with nothing
    /// logged yet takes the replacement in place; once a set was recorded, the entry stays as what happened and the
    /// replacement goes in right after it with one set to fill.
    ///
    /// The replacement never keeps the weight of the exercise it replaces: 100 kg on a squat say nothing about a leg
    /// press. It opens on `lastWeightKg`, what the wearer last lifted on it, or on an empty field.
    ///
    /// `standIn` marks a swap made only because the station was taken, so the routine is not asked to keep it.
    /// `movesOn` is for the guided page, which shows one set: with a set logged, the open sets go over to the
    /// replacement and the step with them, or the page would go on asking for the exercise just swapped away.
    /// `incrementKg` is the step the replacement's weight moves in, for its warm-ups.
    public static func replaceExercise(_ id: UUID, with replacement: TrainingExercise, lastWeightKg: Double? = nil,
                                       standIn: Bool = false, movesOn: Bool = false, incrementKg: Double = 2.5,
                                       in draft: inout WorkoutDraft) {
        guard let index = draft.exercises.firstIndex(where: { $0.id == id }) else { return }
        // Choosing the same exercise again does nothing and preserves all typed weights and sets (T1-71).
        guard draft.exercises[index].exerciseId != replacement.id else { return }
        let weight = replacement.mode == .weightReps ? lastWeightKg : nil
        if draft.exercises[index].sets.contains(where: \.isCompleted) {
            let open = movesOn ? draft.exercises[index].sets.filter { !$0.isCompleted && $0.phase == .work && $0.parentSetId == nil } : []
            let reps = open.isEmpty ? [8] : open.map { $0.reps ?? $0.leftReps ?? 8 }
            let sets = reps.enumerated().map { i, reps in
                replacement.isUnilateral ? NativeWorkoutSet(index: i, weightKg: weight, leftReps: reps, rightReps: reps)
                                         : NativeWorkoutSet(index: i, weightKg: weight, reps: reps)
            }
            var inserted = WorkoutDraft(title: draft.title, startedAt: draft.startedAt, plannedDay: draft.plannedDay,
                                        routineIds: draft.routineIds, exercises: [], tracker: draft.tracker)
            addExercise(replacement.id, to: &inserted, sets: sets, definition: replacement)
            if standIn { inserted.exercises[0].equipmentSnapshot?.standIn = true }
            draft.exercises.insert(inserted.exercises[0], at: index + 1)
            if movesOn {
                draft.exercises[index].sets.removeAll { !$0.isCompleted }
                for s in draft.exercises[index].sets.indices { draft.exercises[index].sets[s].index = s }
                draft.cursor = .init(exerciseId: inserted.exercises[0].id, setId: inserted.exercises[0].sets.first?.id)
            }
        } else {
            let step = incrementKg > 0 ? incrementKg : 2.5
            // A warm-up keeps its share of the working weight, in steps a gym has.
            let before = draft.exercises[index].sets.filter { $0.phase == .work }.compactMap(\.weightKg).max()
            for s in draft.exercises[index].sets.indices {
                let old = draft.exercises[index].sets[s]
                if old.phase == .work {
                    draft.exercises[index].sets[s].weightKg = weight
                } else {
                    let share = before.flatMap { top in old.weightKg.flatMap { top > 0 ? $0 / top : nil } }
                    draft.exercises[index].sets[s].weightKg = weight.flatMap { kg in
                        share.map { (kg * $0 / step).rounded(.down) * step }
                    }
                }
            }
            // Why the old exercise's target was what it was says nothing about the new one.
            draft.exercises[index].progressionReason = nil
            draft.exercises[index].exerciseId = replacement.id
            draft.exercises[index].equipmentSnapshot = .init(
                equipmentIds: replacement.equipmentIds,
                loadSemantics: ExerciseLoadSemantics.defaultValue(for: replacement.mode,
                                                                  equipmentIds: replacement.equipmentIds),
                standIn: standIn ? true : nil)
        }
    }

    /// Joins exercises to one superset, wherever they stand in the session: they move together to where the first of
    /// them is, in their present order, so the logger never shows a group with a stranger in the middle. A member of
    /// another superset leaves it, and a group left with one member is dissolved.
    public static func formSuperset(_ ids: [UUID], in draft: inout WorkoutDraft) throws {
        let unique = Array(Set(ids))
        guard unique.count >= 2,
              unique.allSatisfy({ id in draft.exercises.contains { $0.id == id } }) else {
            throw WorkoutMutationError.exerciseNotFound
        }
        let group = UUID()
        for i in draft.exercises.indices where unique.contains(draft.exercises[i].id) {
            draft.exercises[i].supersetId = group
        }
        let members = draft.exercises.filter { $0.supersetId == group }
        let first = draft.exercises.firstIndex { $0.supersetId == group } ?? 0
        draft.exercises.removeAll { $0.supersetId == group }
        draft.exercises.insert(contentsOf: members, at: min(first, draft.exercises.count))
        for lone in Set(draft.exercises.compactMap(\.supersetId))
        where draft.exercises.filter({ $0.supersetId == lone }).count < 2 {
            for i in draft.exercises.indices where draft.exercises[i].supersetId == lone {
                draft.exercises[i].supersetId = nil
            }
        }
        touch(&draft)
    }

    public static func dissolveSuperset(_ group: UUID, in draft: inout WorkoutDraft) {
        for i in draft.exercises.indices where draft.exercises[i].supersetId == group {
            draft.exercises[i].supersetId = nil
        }
        touch(&draft)
    }

    public static func complete(draft: WorkoutDraft, endTs: Int,
                                sessionRPE: Double? = nil,
                                sessionRPEOrigin: SessionRPEOrigin? = nil) throws -> NativeWorkout {
        guard endTs >= draft.startedAt else { throw WorkoutMutationError.invalidEndTime }
        let validation = completionValidation(for: draft)
        guard validation.canComplete else { throw WorkoutMutationError.noCompletedWork }
        let exercises = draft.exercises.compactMap { exercise -> NativeWorkoutExercise? in
            var value = exercise
            value.sets = exercise.sets.filter(\.isCompleted)
            value.warmupSteps = nil
            return value.sets.isEmpty ? nil : value
        }
        let validRPE = sessionRPE.flatMap { (1...10).contains($0) ? $0 : nil }
        var workout = NativeWorkout(id: draft.id, title: draft.title,
                             startedAt: draft.startedAt, endedAt: endTs,
                             plannedDay: draft.plannedDay, routineIds: draft.routineIds,
                             exercises: exercises, tracker: draft.tracker,
                             sessionRPE: validRPE,
                             sessionRPEOrigin: validRPE == nil ? nil
                                : (sessionRPEOrigin ?? .workoutCompletion),
                             note: draft.note,
                             pauseIntervals: draft.pauseIntervals)
        // Only a circuit that was begun and still has a logged station is part of what happened.
        let circuits = (draft.circuits ?? []).filter { run in
            run.startedAtTs != nil && exercises.contains { $0.supersetId == run.plan.groupId }
        }.map { $0.closed(at: endTs) }
        workout.circuits = circuits.isEmpty ? nil : circuits
        return workout
    }

    public static func completionValidation(for draft: WorkoutDraft) -> WorkoutCompletionValidation {
        let all = draft.exercises.flatMap(\.sets)
        let completed = all.filter(\.isCompleted).count
        let incomplete = all.count - completed
        let state: WorkoutCompletionState
        if completed == 0 { state = .empty }
        else if incomplete > 0 { state = .partial }
        else { state = .complete }
        return .init(state: state, completedSetCount: completed,
                     incompleteSetCount: incomplete,
                     completedExerciseCount: draft.exercises.filter {
                         $0.sets.contains(where: \.isCompleted)
                     }.count)
    }

    /// Finished work sets only, excluding warm-up sets so previews match what plans count.
    public static func completedWorkSetCount(for draft: WorkoutDraft) -> Int {
        draft.exercises.flatMap(\.sets).filter { $0.isCompleted && $0.phase == .work }.count
    }

    /// A compact, source-of-truth session recap. `loadedVolumeKg` deliberately counts only external
    /// load with recorded repetitions; bodyweight and assisted movements need a dated body mass and
    /// therefore stay out of this specific statistic instead of being guessed.
    public static func summary(for workout: NativeWorkout) -> NativeWorkoutSummary {
        let sets = workout.exercises.flatMap(\.sets).filter(\.isCompleted)
        let work = sets.filter { $0.phase == .work }
        let warmup = sets.filter { $0.phase == .warmup }
        // An assisted movement records the help it got, which is not load the wearer moved.
        let loadedWork = workout.exercises
            .filter { $0.equipmentSnapshot?.loadSemantics != .assistance }
            .flatMap(\.sets).filter { $0.isCompleted && $0.phase == .work }
        let loadedVolume = loadedWork.reduce(0.0) { total, set in
            guard let weight = set.weightKg, weight >= 0 else { return total }
            let reps = set.reps ?? ((set.leftReps ?? 0) + (set.rightReps ?? 0))
            return total + weight * Double(max(0, reps))
        }
        let elapsed = max(0, workout.endedAt - workout.startedAt)
        let paused = pausedSeconds(workout.pauseIntervals ?? [], start: workout.startedAt,
                                   end: workout.endedAt)
        return .init(exerciseCount: workout.exercises.count, workingSetCount: work.count,
                     warmupSetCount: warmup.count, loadedVolumeKg: loadedVolume,
                     elapsedDurationS: elapsed, activeDurationS: max(0, elapsed - paused))
    }

    private static func pausedSeconds(_ intervals: [WorkoutPauseInterval], start: Int, end: Int) -> Int {
        let clipped = intervals.compactMap { interval -> (Int, Int)? in
            let lower = max(start, interval.startedAtTs)
            let upper = min(end, interval.endedAtTs ?? end)
            return upper > lower ? (lower, upper) : nil
        }.sorted { $0.0 < $1.0 }
        var total = 0
        var current: (Int, Int)?
        for interval in clipped {
            guard let active = current else { current = interval; continue }
            if interval.0 <= active.1 {
                current = (active.0, max(active.1, interval.1))
            } else {
                total += active.1 - active.0
                current = interval
            }
        }
        if let current { total += current.1 - current.0 }
        return total
    }

    private static func touch(_ draft: inout WorkoutDraft) {
        draft.updatedAt = max(draft.updatedAt + 1, Int(Date().timeIntervalSince1970))
    }
}
