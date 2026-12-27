import Foundation

/// The rules laid over a session's draft when it is built: sets per muscle that rise or were accepted, the week of a
/// training max, and which past sessions say something about today (plan S2.1, S2.2, S5.6).
///
/// The draft builder both apps share calls these in this order: doses, then progression, then the training max, then
/// the accepted easier day (`StrengthAdjustments.apply`). No routine is ever written.
///
/// Analysis migration required: no.
public enum StrengthDraftRules {
    /// The number of sets each exercise gets this week, set in the draft. Returns the draft exercises whose muscle has
    /// a lighter week, which a progression then must not make heavier.
    ///
    /// Left alone: an exercise with a training max (its sets are the method), a circuit (its sets are its rounds), and
    /// a week the plan's block already made lighter.
    @discardableResult
    public static func applyDoses(to draft: inout WorkoutDraft, routines: [TrainingRoutine], programs: [TrainingProgram],
                                  allRoutines: [TrainingRoutine], workouts: [NativeWorkout],
                                  answers: [MuscleSessionFeedback], adjustments: StrengthAdjustments,
                                  exercises: [String: TrainingExercise], today: String,
                                  day: (NativeWorkout) -> String) -> Set<UUID> {
        var lighter = Set<UUID>()
        for program in programs where routines.contains(where: { $0.programId == program.id }) {
            let doses = adjustments.doses(of: program.id)
            let ramped = program.block?.volumeRamp != nil
            guard ramped || !doses.isEmpty,
                  TrainingBlockState.resolve(program: program, today: today)?.isDeload != true else { continue }
            var known = Dictionary(allRoutines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for routine in routines where known[routine.id] == nil { known[routine.id] = routine }
            let mine = known.values.filter { $0.programId == program.id }
                .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
            let slots = VolumeRamp.slots(routines: mine, schedule: program.schedule, exercises: exercises)
            var counts = VolumeRamp.sets(slots, deltas: doses)
            var week: VolumeRamp.Week?
            if ramped, let block = program.block, let start = block.startedOn {
                let dosed = slots.map {
                    VolumeRamp.Slot(lineId: $0.lineId, muscleId: $0.muscleId, sets: counts[$0.lineId] ?? $0.sets, perWeek: $0.perWeek)
                }
                week = VolumeRamp.week(block: block, today: today, baseSets: VolumeRamp.weeklySets(dosed),
                                       readings: MuscleFeedback.readings(workouts: workouts, answers: answers,
                                                                         exercises: exercises, since: start, day: day))
                if let week { counts = VolumeRamp.sets(dosed, week: week) }
            }
            for routine in mine where routines.contains(where: { $0.id == routine.id }) {
                var used = Set<UUID>()
                for line in routine.exercises {
                    guard let e = draft.exercises.firstIndex(where: {
                        $0.routineId == routine.id && $0.exerciseId == line.exerciseId && !used.contains($0.id)
                    }) else { continue }
                    used.insert(draft.exercises[e].id)
                    let policy = (line.progression ?? routine.defaultProgression)?.policy
                    guard policy != .trainingMax, !(routine.circuits ?? []).contains(where: { $0.groupId == line.supersetId }),
                          let count = counts[line.id] else { continue }
                    if let muscle = MuscleFeedback.group(of: exercises[line.exerciseId]), week?.dose(muscle)?.isLighter == true {
                        lighter.insert(draft.exercises[e].id)
                    }
                    if count != line.sets.filter({ $0.phase == .work }).count {
                        NativeWorkoutEngine.setWorkSetCount(count, ofExerciseAt: e, in: &draft)
                    }
                }
            }
        }
        return lighter
    }

    /// Replaces the open working sets of one exercise by the training max's sets for its week. `easier` names a rule
    /// that holds or lightens this day: then the light week's sets stand in and the wave does not move on, since a top
    /// set that light is told apart by its weight (`TrainingMaxPlan.state`).
    public static func applyTrainingMax(_ plan: TrainingMaxPlan, sessions: [TrainingMaxPlan.Session], easier: ProgressionReason?,
                                        stepKg: Double, loads: [Double]?, exerciseAt e: Int, in draft: inout WorkoutDraft) {
        guard draft.exercises.indices.contains(e) else { return }
        let state = plan.state(sessions: sessions)
        let shown = easier != nil ? TrainingMaxPlan.State(wave: state.wave, week: 4, isLightWeek: true,
                                                   trainingMaxKg: state.trainingMaxKg, lastChange: state.lastChange) : state
        var sets = NativeWorkoutEngine.plannedSets(plan.sets(for: shown, stepKg: stepKg))
        if let loads {
            for i in sets.indices { sets[i].weightKg = sets[i].weightKg.flatMap { OwnedWeights.nearest($0, in: loads) } }
        }
        draft.exercises[e].sets.removeAll { $0.phase == .work && !$0.isCompleted }
        draft.exercises[e].sets += sets
        for i in draft.exercises[e].sets.indices { draft.exercises[e].sets[i].index = i }
        draft.exercises[e].progressionReason = easier ?? (state.week != 1 ? .trainingMaxWeek
            : state.lastChange == .raised ? .trainingMaxRaised
            : state.lastChange == .lowered ? .trainingMaxLowered : .trainingMaxWeek)
    }
}

extension StrengthAdjustments {
    /// The workouts a session may take its weights from: without the exercises that were lifted lighter on purpose
    /// (`isLightSession`). An exercise with nothing else keeps what it has.
    public func withoutLightSessions(_ workouts: [NativeWorkout], today: String,
                                     day: (NativeWorkout) -> String) -> [NativeWorkout] {
        guard days.values.contains(where: \.easesWeight) || easedExercises.contains(where: { $0.from <= today && today <= $0.through })
        else { return workouts }
        var full = Set<String>()
        for workout in workouts {
            let key = day(workout)
            for entry in workout.exercises where !isLightSession(entry.exerciseId, lifted: key, today: today) {
                full.insert(entry.exerciseId)
            }
        }
        return workouts.map { workout in
            let key = day(workout)
            guard workout.exercises.contains(where: {
                full.contains($0.exerciseId) && isLightSession($0.exerciseId, lifted: key, today: today)
            }) else { return workout }
            var copy = workout
            copy.exercises.removeAll { full.contains($0.exerciseId) && isLightSession($0.exerciseId, lifted: key, today: today) }
            return copy
        }
    }
}

extension RoutineStructureUpdate {
    /// Whether the app itself changed the number of sets this workout started with, so that its counts are no wish of
    /// the wearer's: a plan with rising sets, an accepted dose, an easier day or spell, a progression that adds sets.
    public static func setsAreEased(_ workout: NativeWorkout, program: TrainingProgram?, adjustments: StrengthAdjustments,
                                    day: String) -> Bool {
        let moved: Set<ProgressionReason> = [.lightWeek, .lighterWeek, .easierDay, .exerciseEased, .addSet]
        return program?.block?.volumeRamp != nil || program?.block?.progression == .weeklyVolume
            || program.flatMap { TrainingBlockState.resolve(program: $0, today: day)?.isDeload } == true
            || program.map { !adjustments.doses(of: $0.id).isEmpty } == true
            || adjustments.days[day]?.easesSets == true
            || workout.exercises.contains { $0.progressionReason.map(moved.contains) == true }
    }
}
