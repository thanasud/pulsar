import Foundation
import StrandTraining

/// What a strength session needs to know at the moment it starts: the exercise definitions, the plan,
/// and the history that pre-fills last performance and drives progression.
///
/// Loaded once and shared by every entry point — the Training tab, the Today quick action, the Watch —
/// so starting from any of them builds the identical draft and none of them re-reads the full history.
struct TrainingStartContext {
    var exercises: [TrainingExercise] {
        didSet {
            exerciseById = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }
    var plan: TrainingPlan
    /// The plans themselves, for the block a routine's plan may be in: which week it is and whether
    /// this week is a lighter one.
    var programs: [TrainingProgram]
    var workouts: [NativeWorkout]
    var performance: TrainingPerformanceHistory
    /// What the wearer answered about the muscles of past sessions, for a plan whose sets rise (`VolumeRamp`).
    var muscleFeedback: [MuscleSessionFeedback]

    private(set) var exerciseById: [String: TrainingExercise]

    init(exercises: [TrainingExercise] = [], plan: TrainingPlan = TrainingPlan(),
         programs: [TrainingProgram] = [], workouts: [NativeWorkout] = [],
         performance: TrainingPerformanceHistory = .empty,
         muscleFeedback: [MuscleSessionFeedback] = []) {
        self.exercises = exercises
        self.plan = plan
        self.programs = programs
        self.workouts = workouts
        self.performance = performance
        self.muscleFeedback = muscleFeedback
        self.exerciseById = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func program(of routine: TrainingRoutine) -> TrainingProgram? {
        guard let id = routine.programId else { return nil }
        return programs.first { $0.id == id }
    }
}

/// Builds the draft a strength session starts from. Moved out of the Training tab's model so the draft
/// no longer depends on which screen happened to start it.
enum StrengthDraftBuilder {
    static func draft(routines: [TrainingRoutine], tracker: SessionTrackerAttribution?,
                      context: TrainingStartContext, date: Date = Date(),
                      pastDurationS: Int? = nil) -> WorkoutDraft {
        let now = Int(date.timeIntervalSince1970)
        let today = dayString(date)
        let adjustments = TrainingPreferences.strengthAdjustments
        // Weights lifted lighter on purpose are no starting point for the next session.
        let history = adjustments.withoutLightSessions(context.workouts, today: today, day: day)
        let title = routines.isEmpty ? String(localized: "Freestyle workout")
            : routines.map(\.title).joined(separator: " + ")
        let definitions = context.exerciseById
        // What THIS WEEK of the plan's block prescribes, before anything else reads the routine. The
        // stored routine is the first week; the step and a lighter week are applied on the way out.
        let prescribed = routines.map { routine in
            blockPrescription(for: routine, context: context, date: date)
        }
        var draft = NativeWorkoutEngine.draft(title: title, day: dayString(date), startTs: now,
                                              routines: prescribed, tracker: tracker,
                                              exerciseDefinitions: definitions)
        NativeWorkoutEngine.normalizeUnilateralSets(in: &draft, definitions: definitions)
        if let pastDurationS { draft.plannedEndTs = now + max(60, pastDurationS) }
        // Which work sets the plan left open, before the prefill fills them. A plan the builder or a
        // ready-made template wrote carries no weights at all, so the block's step and a lighter week
        // would otherwise have nothing to act on.
        let openSets = Dictionary(uniqueKeysWithValues: draft.exercises.map { exercise in
            (exercise.id, Set(exercise.sets.indices.filter {
                exercise.sets[$0].phase == .work && exercise.sets[$0].weightKg == nil
            }))
        })
        NativeWorkoutEngine.prefillLastPerformance(&draft, history: history)
        context.performance.prefillImported(&draft)
        applyBlockToPrefilled(&draft, routines: prescribed, openSets: openSets,
                              context: context, workouts: history, date: date)
        // Sets per muscle: a plan whose sets rise, and what the wearer accepted (S2.1, S2.2).
        let lighterMuscles = StrengthDraftRules.applyDoses(
            to: &draft, routines: routines, programs: context.programs, allRoutines: context.plan.routines,
            workouts: context.workouts, answers: context.muscleFeedback, adjustments: adjustments,
            exercises: definitions, today: today, day: day)
        // A routine whose plan steps its own prescriptions week by week is not also progressed per
        // exercise: two mechanisms moving one target weight is how two readouts of one number come to
        // disagree. The block is the writer while it runs; `ProgressionEngine` is the writer otherwise.
        let selfProgressing = Set(prescribed.filter { routine in
            context.program(of: routine)?.block?.progression ?? .none != BlockProgressionPolicy.none
        }.map(\.id))
        // Q61: routines of a plan whose goal has a date that matters may take a bigger step when it was easy.
        let important = Set(prescribed.filter {
            context.program(of: $0)?.targets.intent?.urgency == .datedImportant
        }.map(\.id))
        applyProgression(to: &draft, routines: prescribed.filter { !selfProgressing.contains($0.id) },
                         definitions: definitions, performance: context.performance, important: important,
                         held: lighterMuscles, adjustments: adjustments, today: today)
        // An easier day or a lighter spell the wearer took (S2.3, S2.5). Not on a workout entered afterwards, and not
        // on top of a week the app already made light.
        if pastDurationS == nil {
            let alreadyLight = draft.exercises.contains { $0.progressionReason == .lightWeek }
            adjustments.apply(to: &draft, day: today, skipsDay: alreadyLight, stepKg: { exercise in
                TrainingPreferences.weightStep(for: definitions[exercise.exerciseId]?.equipmentIds ?? [])
            }, loads: { exercise in
                TrainingPreferences.ownedLoads(for: definitions[exercise.exerciseId]?.equipmentIds ?? [])
            })
        }
        return draft
    }

    /// The local day a workout was done on.
    static func day(_ workout: NativeWorkout) -> String {
        dayString(Date(timeIntervalSince1970: TimeInterval(workout.startedAt)))
    }

    /// The block's effect on the weights the prefill supplied.
    ///
    /// The step is counted from the week the session those weights came from belonged to, so a week's
    /// step is added once rather than once for every week since the block began, and a lighter week
    /// takes its share of what the wearer actually lifted.
    private static func applyBlockToPrefilled(_ draft: inout WorkoutDraft,
                                              routines: [TrainingRoutine],
                                              openSets: [UUID: Set<Int>],
                                              context: TrainingStartContext, workouts: [NativeWorkout],
                                              date: Date) {
        let today = dayString(date)
        let step = TrainingPreferences.weightStep(for: ["barbell"])
        let byId = Dictionary(routines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in draft.exercises.indices {
            guard let routineId = draft.exercises[index].routineId, let routine = byId[routineId],
                  let program = context.program(of: routine),
                  let state = TrainingBlockState.resolve(program: program, today: today),
                  !state.isFinished,
                  state.isDeload || program.block?.progression == .weeklyLoad,
                  let open = openSets[draft.exercises[index].id], !open.isEmpty else { continue }
            // The week the weights came from: the newest session holding this exercise.
            let exerciseId = draft.exercises[index].exerciseId
            let source = workouts
                .filter { $0.exercises.contains { $0.exerciseId == exerciseId } }
                .max { $0.startedAt < $1.startedAt }
            let sourceWeek = source.flatMap { workout -> Int? in
                let day = dayString(Date(timeIntervalSince1970: TimeInterval(workout.startedAt)))
                return TrainingBlockState.resolve(block: program.block, today: day)?.week
            } ?? 1
            for setIndex in open where draft.exercises[index].sets.indices.contains(setIndex) {
                guard let weight = draft.exercises[index].sets[setIndex].weightKg, weight > 0 else { continue }
                draft.exercises[index].sets[setIndex].weightKg = BlockPrescription.prefilledWeight(
                    weight, weeksSince: state.week - sourceWeek, policy: program.block?.progression ?? .none,
                    loadFactor: state.loadFactor, weightStepKg: step)
            }
        }
    }

    /// The routine as the current week of its plan's block prescribes it, or the routine itself when
    /// its plan has no block running.
    static func blockPrescription(for routine: TrainingRoutine, context: TrainingStartContext,
                                  date: Date = Date()) -> TrainingRoutine {
        guard let program = context.program(of: routine) else { return routine }
        let state = TrainingBlockState.resolve(program: program, today: dayString(date))
        // Sets that rise by how the muscles cope replace sets that rise by the calendar: never both.
        var policy = program.block?.progression ?? .none
        if policy == .weeklyVolume, program.block?.volumeRamp != nil { policy = .none }
        return BlockPrescription.apply(routine, state: state, policy: policy,
                                       weightStepKg: TrainingPreferences.weightStep(for: ["barbell"]))
    }

    /// The exercises a routine contributes when it is added to a session already running: prefilled and
    /// progressed exactly as if the session had started with it.
    static func exercises(adding routine: TrainingRoutine, to draft: WorkoutDraft,
                          context: TrainingStartContext) -> [NativeWorkoutExercise] {
        let date = Date(timeIntervalSince1970: TimeInterval(draft.startedAt))
        return Self.draft(routines: [routine], tracker: draft.tracker, context: context, date: date).exercises
    }

    static func dayString(_ date: Date) -> String { dayFormatter.string(from: date) }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The heaviest working set of an earlier performance, as a training-max wave counts its sessions.
    static func trainingMaxSession(_ entry: TrainingPerformanceHistory.Entry) -> TrainingMaxPlan.Session? {
        let best = entry.workingSets.filter { !$0.isSegment }.compactMap { set -> (kg: Double, reps: Int)? in
            guard let kg = set.weightKg, kg > 0, let reps = set.completedReps, reps > 0 else { return nil }
            return (kg, reps)
        }.max { ($0.kg, $0.reps) < ($1.kg, $1.reps) }
        return best.map {
            .init(day: dayString(Date(timeIntervalSince1970: TimeInterval(entry.startTs))), topWeightKg: $0.kg,
                  topReps: $0.reps)
        }
    }

    private static func applyProgression(to draft: inout WorkoutDraft, routines: [TrainingRoutine],
                                         definitions: [String: TrainingExercise],
                                         performance: TrainingPerformanceHistory,
                                         important: Set<UUID> = [], held: Set<UUID> = [],
                                         adjustments: StrengthAdjustments = StrengthAdjustments(),
                                         today: String) {
        // Today's limits from the guidance read: the safety layer's hold and the light week after a break.
        let limits = TrainingDayLimits.load(day: dayString(Date()))
        let routineExercises = routines.flatMap { routine in
            routine.exercises.map { ($0.id, $0, routine.defaultProgression) }
        }
        let byRoutineExercise = Dictionary(uniqueKeysWithValues: routineExercises.map { ($0.0, ($0.1, $0.2)) })
        for index in draft.exercises.indices {
            guard !draft.exercises[index].excludeFromProgression,
                  let routineId = draft.exercises[index].routineId,
                  let planned = routines.first(where: { $0.id == routineId })?.exercises
                    .first(where: { $0.exerciseId == draft.exercises[index].exerciseId }),
                  let definition = definitions[draft.exercises[index].exerciseId] else { continue }
            var configuration = planned.progression
                ?? byRoutineExercise[planned.id]?.1
                ?? ProgressionConfiguration()
            // A Studio plan steps each lift by its own equipment's step (round-2 plan D.4).
            if configuration.equipmentStep == true {
                configuration.weightIncrementKg = TrainingPreferences.weightStep(for: definition.equipmentIds)
            }
            // Native and imported sessions of the same reviewed exercise, oldest first, each counted once. One lifted
            // lighter on purpose says nothing about today, unless there is no other.
            let every = performance.entries(for: planned.exerciseId)
            let full = every.filter {
                !adjustments.isLightSession(planned.exerciseId,
                                            lifted: dayString(Date(timeIntervalSince1970: TimeInterval($0.startTs))),
                                            today: today)
            }
            let entries = full.isEmpty ? every : full
            let stepKg = TrainingPreferences.weightStep(for: definition.equipmentIds)
            let loads = TrainingPreferences.ownedLoads(for: definition.equipmentIds)
            if configuration.policy == .trainingMax, let plan = configuration.trainingMax {
                StrengthDraftRules.applyTrainingMax(
                    plan, sessions: full.compactMap(trainingMaxSession),
                    easier: limits?.lightWeek == true ? .lightWeek : limits?.hold == true ? .heldBySafety
                        : held.contains(draft.exercises[index].id) ? .lighterWeek : nil,
                    stepKg: stepKg, loads: loads, exerciseAt: index, in: &draft)
                continue
            }
            let history = entries.compactMap { entry -> ProgressionSession? in
                let work = entry.workingSets
                guard !work.isEmpty else { return nil }
                let reps = work.compactMap(\.completedReps)
                return ProgressionSession(
                    weightKg: work.compactMap(\.weightKg).max(),
                    completedReps: reps,
                    targetReps: Array(repeating: configuration.repsMin, count: reps.count),
                    durationS: work.compactMap(\.durationS).max(),
                    targetDurationS: planned.sets.compactMap(\.targetDurationS).max(),
                    workSetCount: work.count,
                    efforts: work.compactMap(\.effort))
            }
            let currentWork = draft.exercises[index].sets.filter { $0.phase == .work }
            let reference = ProgressionReference(workingSets: currentWork)
            var computed = TrainingProgressionEngine.next(
                configuration: configuration, history: history, mode: definition.mode,
                currentWeightKg: reference.weightKg,
                currentReps: reference.reps,
                currentSets: currentWork.count,
                currentDurationS: reference.durationS)
            if important.contains(routineId) {
                computed = TrainingProgressionEngine.accelerated(computed, last: history.last,
                                                                 configuration: configuration,
                                                                 currentWeightKg: reference.weightKg)
            }
            computed = TrainingProgressionEngine.fitted(computed, loads: loads, currentWeightKg: reference.weightKg,
                                                        lastReps: history.last?.completedReps.min())
            // The safety layer and the light week after a break never let a session ask for more (Q67, Q73).
            // A spared body part (Q73) holds the exercises that work its muscles.
            let spared = !(limits?.sparedMuscles.isEmpty ?? true)
                && !Set(limits?.sparedMuscles ?? []).isDisjoint(with: [definition.primaryMuscleId].compactMap { $0 }
                                                                     + definition.secondaryMuscleIds)
            let next = TrainingProgressionEngine.limited(
                computed, hold: (limits?.hold ?? false) || spared || held.contains(draft.exercises[index].id), lightWeek: limits?.lightWeek ?? false,
                currentWeightKg: reference.weightKg, currentReps: reference.reps, currentSets: currentWork.count,
                currentDurationS: reference.durationS)
            let lighter = held.contains(draft.exercises[index].id) && limits?.hold != true && limits?.lightWeek != true
                && !spared
            draft.exercises[index].progressionReason = lighter ? .lighterWeek : next.reason
            TrainingProgressionEngine.apply(next, reference: reference, to: &draft.exercises[index].sets,
                                            unilateral: definition.isUnilateral)
            if let count = next.setCount, count < currentWork.count {
                // Fewer sets (the light week): the last working sets go.
                var surplus = currentWork.count - count
                while surplus > 0, let last = draft.exercises[index].sets.lastIndex(where: { $0.phase == .work }) {
                    draft.exercises[index].sets.remove(at: last)
                    surplus -= 1
                }
            }
            if let count = next.setCount, count > currentWork.count {
                let template = draft.exercises[index].sets.last(where: { $0.phase == .work })
                    ?? NativeWorkoutSet(index: draft.exercises[index].sets.count)
                while draft.exercises[index].sets.filter({ $0.phase == .work }).count < count {
                    draft.exercises[index].sets.append(NativeWorkoutSet(
                        index: draft.exercises[index].sets.count, phase: .work,
                        intensifier: template.intensifier, weightKg: template.weightKg,
                        reps: template.reps, leftReps: template.leftReps, rightReps: template.rightReps,
                        durationS: template.durationS, distanceM: template.distanceM))
                }
            }
        }
    }
}
