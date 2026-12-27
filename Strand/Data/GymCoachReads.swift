import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The app's side of the gym coach (`GymCoach`, StrandCore, package W2-1): what a running strength session hands the
/// rules (this exercise's logged history, the muscles' last session, today's Charge and night) and the words the
/// screens show. Shared with Android through `NoopCoreJNI` (`Shared/`, ops `training.coach.*`), so both phones read
/// the same history and word every hint from one source. Analysis migration required: no.
enum GymCoachReads {
    /// Earlier sessions of an exercise for the rules, newest first and before `start`: working sets only.
    static func pastSessions(_ entries: [TrainingPerformanceHistory.Entry], before start: Int) -> [GymCoach.PastSession] {
        entries.filter { $0.startTs < start }.sorted { $0.startTs > $1.startTs }.compactMap { entry in
            let sets = entry.sets.filter { !$0.isWarmup && !$0.isSegment }.map {
                GymCoach.PastSet(weightKg: $0.weightKg, reps: $0.completedReps, effort: $0.effort)
            }
            return sets.isEmpty ? nil : GymCoach.PastSession(startTs: entry.startTs, sets: sets)
        }
    }

    /// Whether the next-weight rule reads an exercise: loaded repetition work only. An assisted movement gets harder
    /// with less weight, and time or distance work has no repetitions to reach.
    static func readsWeight(_ mode: TrainingMeasurementMode?) -> Bool {
        mode == .weightReps || mode == .weightedBodyweight
    }

    /// The equipment the weight step of a session's exercise is read for, the same for the logger's − / + step and the
    /// gym coach on both phones: what the session took over (`equipmentSnapshot`), else the exercise's own.
    static func equipmentIds(_ exercise: NativeWorkoutExercise, definition: TrainingExercise?) -> [String] {
        exercise.equipmentSnapshot?.equipmentIds ?? definition?.equipmentIds ?? []
    }

    /// The one offer after set `setIndex` of exercise `exerciseIndex` was logged (`GymCoach.nextSet`), or nil: the
    /// logged reserve's offer first, else the history's. `performance` is nil when the dial keeps the gym coach quiet,
    /// which silences the history rule only; the history is read for loaded repetition work only.
    static func nextSet(draft: WorkoutDraft, exerciseIndex e: Int, setIndex s: Int,
                        performance: TrainingPerformanceHistory?, definition: TrainingExercise?,
                        stepKg: Double) -> GymCoach.NextSet? {
        guard draft.exercises.indices.contains(e) else { return nil }
        let exercise = draft.exercises[e]
        let history = performance.flatMap { performance in
            readsWeight(definition?.mode)
                ? pastSessions(performance.entries(for: exercise.exerciseId), before: draft.startedAt) : nil
        }
        return GymCoach.nextSet(history: history, sets: exercise.sets, completed: s, stepKg: stepKg)
    }

    /// Whole days since any exercise working the session's main muscles was last logged, nil without such a session.
    static func daysSinceMuscles(draft: WorkoutDraft, exercises: [TrainingExercise],
                                 performance: TrainingPerformanceHistory, now: Int) -> Int? {
        let byId = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let muscles = Set(draft.exercises.compactMap { byId[$0.exerciseId]?.primaryMuscleId })
        guard !muscles.isEmpty else { return nil }
        let last = exercises.filter { $0.primaryMuscleId.map(muscles.contains) ?? false }.compactMap { exercise in
            performance.entries(for: exercise.id)
                .last { $0.startTs < draft.startedAt && !$0.workingSets.isEmpty }?.startTs
        }.max()
        guard let last else { return nil }
        return max(0, (now - last) / 86_400)
    }

    /// The lighter-day suggestion at the start of a session, or nil. `today` is today's row (last night's sleep and
    /// today's Charge), the one Today reads.
    static func lighterDay(draft: WorkoutDraft, exercises: [TrainingExercise], performance: TrainingPerformanceHistory,
                           today: DailyMetric?, now: Int) -> GymCoach.LighterDay? {
        guard draft.plannedEndTs == nil else { return nil }
        let day = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(now)))
        let limits = TrainingDayLimits.load(day: day)
        let input = GymCoach.LighterDayInput(
            daysSinceMuscles: daysSinceMuscles(draft: draft, exercises: exercises, performance: performance, now: now),
            charge: today?.day == day ? today?.recovery : nil,
            sleptMinutes: today?.day == day ? today?.totalSleepMin : nil,
            alreadyLighter: GymCoach.alreadyLighter(draft) || limits?.lightWeek == true || limits?.hold == true,
            started: draft.exercises.contains { $0.sets.contains(where: \.isCompleted) })
        return GymCoach.lighterDay(input, draft: draft)
    }
}

/// The words of the gym coach, the same on both phones. Every hint says that it is a rule of thumb and what it
/// rests on.
enum GymCoachText {
    static func weightReason(_ hint: GymCoach.WeightHint, unit: TrainingWeightUnit) -> String {
        let reference = TrainingPreferences.formattedWeight(hint.referenceKg, unit: unit)
        switch hint.reason {
        case .reachedLastTime:
            return String(localized: "Last time every set at \(reference) reached its reps, and this one did too.")
        case .shortToday:
            return String(localized: "This set fell short of its reps, so stay at \(reference).")
        case .backToLastTime:
            return String(localized: "This set was much harder than planned. Last time \(reference) went well.")
        case .wellShortToday:
            return String(localized: "This set was much harder than planned, so one step lighter.")
        }
    }

    /// What the hint rests on: the earlier sessions it read, or this set alone.
    static func weightBasis(_ hint: GymCoach.WeightHint) -> String {
        switch hint.pastSessions {
        case 0: String(localized: "Rule of thumb from this set")
        case 1: String(localized: "Rule of thumb from your last session")
        default: String(localized: "Rule of thumb from your last \(hint.pastSessions) sessions")
        }
    }

    /// The one offer's words (`GymCoach.nextSet`), the same card on both phones: the question, why, and for the
    /// history's offer what it rests on. The reserve's offer keeps the sentences it always had and no basis line.
    static func nextSetTitle(_ next: GymCoach.NextSet, unit: TrainingWeightUnit) -> String {
        let weight = TrainingPreferences.formattedWeight(next.weightKg, unit: unit)
        return String(localized: "Next set: \(weight)?")
    }

    static func nextSetReason(_ next: GymCoach.NextSet, unit: TrainingWeightUnit) -> String {
        if let hint = next.hint { return weightReason(hint, unit: unit) }
        return next.move == .up ? String(localized: "The last set left more in the tank than planned.")
                                : String(localized: "The last set was harder than planned.")
    }

    static func nextSetBasis(_ next: GymCoach.NextSet) -> String? { next.hint.map(weightBasis) }

    static var lighterTitle: String { String(localized: "A lighter day?") }

    static func lighterReason(_ day: GymCoach.LighterDay, chargeName: String = "Charge") -> String {
        switch day.reason {
        case .muscleBreak:
            let days = day.daysSinceMuscles ?? GymCoach.breakDays
            return String(localized: "You last trained these muscles \(days) days ago.")
        case .lowCharge:
            return String(localized: "\(chargeName) is low today.")
        case .shortNight:
            let slept = MomentumBuilder.durationText(day.sleptMinutes ?? 0)
            return String(localized: "You slept \(slept) last night.")
        }
    }

    static func lighterProposal(_ day: GymCoach.LighterDay) -> String {
        String(localized: "\(day.setsLighter) sets instead of \(day.setsNow), same weights.")
    }

    static var lighterBasis: String { String(localized: "Rule of thumb. Nothing changes unless you take it.") }

    /// The rest timer's word once the heart rate is back most of the way.
    static var ready: String { String(localized: "Ready") }

    /// The rest page's line under the heart rate, nil without a cue.
    static func restLine(_ cue: GymCoach.RestCue) -> String? {
        switch cue.state {
        case .none: return nil
        case .settling: return String(localized: "Your heart rate is still coming down.")
        case .ready: return String(localized: "Your heart rate is most of the way back down.")
        }
    }

    static var restBasis: String { String(localized: "Rule of thumb from your heart rate in this session") }
}
