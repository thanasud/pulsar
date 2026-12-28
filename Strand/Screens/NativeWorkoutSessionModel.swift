import Foundation
import StrandCore
import StrandDesign
import StrandTraining
import WhoopStore

/// The editing model of one strength session: the persisted `WorkoutDraft` and every change a wearer
/// makes to it. Owned by `ActiveSessionController`, so there is exactly one per session no matter how
/// often the logger is opened, minimized or rebuilt.
///
/// It records nothing on the side. Heart rate is not captured here; the session's window is read back
/// from the stored stream when it finishes.
@MainActor
final class NativeWorkoutSessionModel: ObservableObject, Identifiable {
    @Published var draft: WorkoutDraft {
        // Every way the timer changes (a completed set, ±15 s, pause, skip, restore) re-arms the strap cue
        // and the auto-clear 10 s after a rest reaches 0:00.
        didSet {
            if oldValue.timer != draft.timer {
                scheduleStrapCues()
                scheduleTimerAutoClear()
            }
        }
    }
    @Published var sessionRPE: Double?
    @Published var errorMessage: String?
    /// Why the last strap double-tap or Watch "complete set" was not acted on, shown on the phone and the
    /// Lock Screen: the missing buzz alone does not say why. Cleared by the next completed set, or dismissed.
    @Published private(set) var strapNotice: String?
    /// The one load offered for the next set (`GymCoach.nextSet`): from the reserve logged for the set, else the gym
    /// coach's rule of thumb from this exercise's history. Android shows the same offer through the core.
    @Published private(set) var loadOffer: LoadOffer?

    struct LoadOffer: Equatable {
        let exerciseId: UUID
        let setId: UUID
        let next: GymCoach.NextSet
    }

    /// The history the gym coach reads (`GymCoachReads`), handed over by the logger, which holds the session's
    /// context. Nil until then: no hint from history.
    var coachPerformance: TrainingPerformanceHistory?
    /// Whether the dial lets the gym coach speak (`GymCoach.mayCoach`), read when the logger opens.
    var coachAllowed = false
    /// The lighter day offered at the start (`GymCoach.lighterDay`), until it is answered or a set is logged.
    @Published private(set) var lighterDay: GymCoach.LighterDay?

    /// Looks for an offer after set `setIndex` of exercise `exerciseIndex`; replaces any earlier one. The core decides
    /// (`GymCoach.nextSet`): the offer from a logged reserve comes first; without one, the gym coach's rule of thumb
    /// from this exercise's history, only while the dial lets it speak.
    private func refreshLoadOffer(exerciseIndex: Int, setIndex: Int) {
        let exercise = draft.exercises[exerciseIndex]
        let step = TrainingPreferences.weightStep(for: GymCoachReads.equipmentIds(exercise,
                                                                                  definition: definitions[exercise.exerciseId]))
        if let next = GymCoachReads.nextSet(draft: draft, exerciseIndex: exerciseIndex, setIndex: setIndex,
                                            performance: coachAllowed ? coachPerformance : nil,
                                            definition: definitions[exercise.exerciseId], stepKg: step) {
            loadOffer = LoadOffer(exerciseId: exercise.id, setId: exercise.sets[next.setIndex].id, next: next)
            return
        }
        if loadOffer?.exerciseId == exercise.id { loadOffer = nil }
    }

    /// Takes the offered load for its set. The gym coach's offer also moves the open sets that rode along with it.
    func acceptLoadOffer() {
        guard let offer = loadOffer,
              let e = draft.exercises.firstIndex(where: { $0.id == offer.exerciseId }),
              let s = draft.exercises[e].sets.firstIndex(where: { $0.id == offer.setId }) else { loadOffer = nil; return }
        GymCoach.accept(offer.next, exerciseIndex: e, setIndex: s, in: &draft)
        loadOffer = nil
        touchAndPersist()
    }

    func dismissLoadOffer() { loadOffer = nil }

    /// Reads the lighter-day suggestion at the start of the session and asks the conversation ledger for its card.
    /// `today` is Today's row (last night and today's Charge).
    func offerLighterDay(today: DailyMetric?) async {
        guard lighterDay == nil, !isRetrospective, let performance = coachPerformance else { return }
        let now = Int(Date().timeIntervalSince1970)
        guard let day = GymCoachReads.lighterDay(draft: draft, exercises: Array(definitions.values),
                                                 performance: performance, today: today, now: now),
              let book = await VoiceGate.book(),
              await book.askLighterDay(sessionStart: draft.startedAt, today: Repository.localDayKey(Date()), now: now)
        else { return }
        // A set logged while the ledger was asked ends the start.
        guard !draft.exercises.contains(where: { $0.sets.contains(where: \.isCompleted) }) else { return }
        lighterDay = day
    }

    /// The answer to the lighter-day card: taken, every exercise keeps fewer open sets, a lighter weight or both; either
    /// way it does not return.
    func answerLighterDay(took: Bool, choice: StrengthAdjustments.DayChoice = .fewerSets) {
        guard lighterDay != nil else { return }
        lighterDay = nil
        if took {
            StrengthRound.takeLighterDay(&draft, choice: choice) {
                GymCoachReads.equipmentIds($0, definition: definitions[$0.exerciseId])
            }
            touchAndPersist(immediate: true)
        }
        let start = draft.startedAt
        Task { @MainActor in await VoiceGate.book()?.answerLighterDay(sessionStart: start, took: took) }
    }

    nonisolated let id = UUID()
    private let repo: Repository
    private unowned let controller: ActiveSessionController
    private let exerciseTitles: [String: String]
    private let exerciseModes: [String: TrainingMeasurementMode]
    private let definitions: [String: TrainingExercise]
    private var pendingPersist: Task<Void, Never>?
    private var debouncedPersist: Task<Void, Never>?
    private var discarded = false
    /// Fires the strap buzz. Injected so the session knows nothing about BLE.
    private let strapBuzz: (UInt8) -> Void
    /// Writes a line to the strap log, where each strap step and each cue is accounted for.
    private let strapLog: (String) -> Void
    /// When the session last acted on a strap double-tap. Nil after a relaunch: a knock is judged
    /// against a tap in the same sitting, never one from before it.
    private var lastStrapStepAt: Int?
    /// The pending buzz for the running timer, replaced whenever the timer changes.
    private var strapCueTask: Task<Void, Never>?
    /// Clears a rest or rest-pause timer 10 s after it reaches 0:00 (never for a timed set or paused timer).
    private var timerAutoClearTask: Task<Void, Never>?
    /// The pending Lock Screen refresh at the running rest's end, keyed by that end.
    private var restEndPublish: (end: Int, task: Task<Void, Never>)?
    /// Cached readout for the next open set, recomputed on draft mutations rather than every SwiftUI row read (1.11).
    private var cachedNextSetReadout: StrengthNextSet?
    private var cachedNextSetUnit: TrainingWeightUnit?

    /// How long ordinary edits (steppers, notes) are gathered before one save. A completed set, a pause,
    /// backgrounding and finishing all save immediately.
    static let persistDebounceNanoseconds: UInt64 = 2_000_000_000

    init(draft: WorkoutDraft, repo: Repository, controller: ActiveSessionController,
         exercises: [TrainingExercise],
         strapBuzz: @escaping (UInt8) -> Void = { _ in },
         strapLog: @escaping (String) -> Void = { _ in }) {
        self.draft = draft
        self.repo = repo
        self.controller = controller
        // Names as the wearer reads them (Lock Screen, watch, notices); nothing here is stored.
        self.exerciseTitles = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, ExerciseNameText.title($0)) })
        self.exerciseModes = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0.mode) })
        self.definitions = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.strapBuzz = strapBuzz
        self.strapLog = strapLog
        restoreConfirmedFields()
        publishCompanionState()
        // A session restored mid-rest still gets its buzz.
        scheduleStrapCues()
        scheduleTimerAutoClear()
    }

    /// Entered after the fact: no heart rate, no minimized bar, and it never blocks a live start.
    var isRetrospective: Bool { draft.plannedEndTs != nil }

    var activeTimer: WorkoutTimerState? { draft.timer }

    var nextSetReadout: StrengthNextSet? {
        let unit = TrainingPreferences.weightUnit
        if cachedNextSetUnit != unit {
            refreshNextSetReadout(unit: unit)
        }
        return cachedNextSetReadout
    }

    private func refreshNextSetReadout(unit: TrainingWeightUnit = TrainingPreferences.weightUnit) {
        cachedNextSetUnit = unit
        cachedNextSetReadout = StrengthNextSet.resolve(in: draft, titles: exerciseTitles, modes: exerciseModes,
                                                       unit: unit)
    }

    /// A Lock Screen action names the exact set it displayed. Ignore a delayed tap after the user has
    /// moved on or restarted the session, and require the values that an unseen action cannot inspect.
    func completeSetFromActivity(sessionId: UUID, setId: UUID) {
        guard !isRetrospective,
              let next = StrengthNextSet.setToComplete(in: draft, sessionId: sessionId,
                                                       setId: setId, modes: exerciseModes) else { return }
        toggleSet(exerciseIndex: next.exercise, setIndex: next.set)
    }

    /// The end time protects a rest control from changing a later timer after ActivityKit delivery lags.
    func adjustRestFromActivity(sessionId: UUID, expectedEnd: Int, seconds: Int) {
        guard !isRetrospective,
              StrengthRestAction.canApply(to: draft, sessionId: sessionId,
                                          expectedEnd: expectedEnd, seconds: seconds) else { return }
        switch seconds {
        case -15, 15: adjustTimer(by: seconds)
        case 0: skipRest()
        default: break
        }
    }

    var activeExerciseIndex: Int {
        guard let id = draft.cursor?.exerciseId,
              let index = draft.exercises.firstIndex(where: { $0.id == id }) else { return 0 }
        return index
    }

    func selectExercise(at index: Int) {
        guard draft.exercises.indices.contains(index) else { return }
        draft.cursor = .init(exerciseId: draft.exercises[index].id,
                             setId: draft.exercises[index].sets.first(where: { !$0.isCompleted })?.id)
        touchAndPersist()
    }

    /// Pauses or resumes only this session. It never touches another recording that happens to run.
    func toggleWorkoutPause(now: Int = Int(Date().timeIntervalSince1970)) {
        if draft.state == .active {
            if NativeWorkoutEngine.pauseWorkout(&draft, now: now) {
                TrainingRestNotification.cancel(for: draft.id)
            }
        } else if draft.state == .paused || draft.state == .interrupted {
            if NativeWorkoutEngine.resumeWorkout(&draft, now: now) {
                scheduleTimerNotification()
            }
        }
        touchAndPersist(immediate: true)
    }

    func appMovedToBackground() {
        if draft.state == .active { draft.interruptionReason = .appBackgrounded }
        touchAndPersist(immediate: true)
    }

    func appReturnedToForeground() {
        // Its wait stands still while iOS keeps the app asleep.
        scheduleTimerAutoClear()
        guard draft.state == .active, draft.interruptionReason == .appBackgrounded else { return }
        draft.interruptionReason = nil
        touchAndPersist()
    }

    func addExercise(_ exercise: TrainingExercise) {
        // In Add, picking an exercise that is already in the workout continues its card instead of duplicating it (1.7).
        if let existingIndex = draft.exercises.firstIndex(where: { $0.exerciseId == exercise.id }) {
            if draft.exercises[existingIndex].sets.allSatisfy(\.isCompleted) {
                try? NativeWorkoutEngine.appendSet(to: draft.exercises[existingIndex].id, in: &draft)
            }
            selectExercise(at: existingIndex)
            return
        }
        // The same numbers a session started with this exercise would show: its last performance, native
        // first, then imported. Without one, the weight is left empty rather than a loggable 0 kg.
        let last = controller.context.performance.latest(for: exercise.id)?.sets.enumerated().map { index, prior in
            NativeWorkoutSet(index: index, phase: prior.isWarmup ? .warmup : .work, weightKg: prior.weightKg,
                             reps: prior.reps, leftReps: prior.leftReps, rightReps: prior.rightReps,
                             durationS: prior.durationS, distanceM: prior.distanceM)
        } ?? []
        let initial = NativeWorkoutEngine.setsForAddedExercise(
            lastPerformance: last, unilateral: exercise.isUnilateral,
            workingSets: UserDefaults.standard.object(forKey: TrainingPreferences.newExerciseSetsKey) as? Int
                ?? TrainingPreferences.defaultNewExerciseSets, mode: exercise.mode)
        NativeWorkoutEngine.addExercise(exercise.id, to: &draft,
            sets: initial, definition: exercise)
        if let index = draft.exercises.indices.last {
            draft.exercises[index].restSeconds = UserDefaults.standard.object(
                forKey: TrainingPreferences.defaultRestKey) as? Int
                ?? TrainingPreferences.defaultRestSeconds
            draft.exercises[index].warmupRestSeconds = UserDefaults.standard.object(
                forKey: TrainingPreferences.warmupRestKey) as? Int
                ?? TrainingPreferences.defaultWarmupRestSeconds
        }
        touchAndPersist()
    }

    /// Appends a routine's exercises to the running session, prefilled like a fresh start.
    func addRoutine(_ routine: TrainingRoutine, context: TrainingStartContext) {
        let added = StrengthDraftBuilder.exercises(adding: routine, to: draft, context: context)
        guard !added.isEmpty else { return }
        draft.exercises.append(contentsOf: added)
        if let circuits = routine.circuits, !circuits.isEmpty {
            draft.circuits = (draft.circuits ?? []) + circuits.map { CircuitRun(plan: $0) }
        }
        if !draft.routineIds.contains(routine.id) { draft.routineIds.append(routine.id) }
        touchAndPersist(immediate: true)
    }

    var completedSetCount: Int { draft.exercises.reduce(0) { $0 + $1.sets.filter(\.isCompleted).count } }
    var totalSetCount: Int { draft.exercises.reduce(0) { $0 + $1.sets.count } }

    /// Load times repetitions over the completed working sets that carry a load. Warm-ups stay out, and so
    /// does plain bodyweight and assistance, whose number is not lifted load; a weighted bodyweight set
    /// counts its added load.
    var completedVolumeKg: Double {
        draft.exercises.reduce(0) { total, exercise in
            switch exerciseModes[exercise.exerciseId] {
            case .weightReps, .weightedBodyweight: break
            default: return total
            }
            return exercise.sets.reduce(total) { sum, set in
                guard set.isCompleted, set.phase == .work, let kg = set.weightKg, kg > 0 else { return sum }
                let reps = set.reps ?? [set.leftReps, set.rightReps].compactMap { $0 }.min() ?? 0
                return sum + kg * Double(reps)
            }
        }
    }

    /// Values typed in, copied from the last session or otherwise owned by the wearer this session, as
    /// "setId:metric". Prefilled values outside it read as suggestions until the set is completed.
    @Published private(set) var confirmedFields: Set<String> = []
    private static let confirmedFieldsKey = "training.activeWorkout.confirmedFields"

    func isFieldConfirmed(_ setId: UUID, _ metric: String) -> Bool {
        confirmedFields.contains("\(setId.uuidString):\(metric)")
    }

    func confirmField(_ setId: UUID, _ metric: String) {
        guard confirmedFields.insert("\(setId.uuidString):\(metric)").inserted else { return }
        // Stored beside the draft's id, so a relaunch keeps it and the next session starts empty.
        UserDefaults.standard.set(["draft": draft.id.uuidString, "fields": Array(confirmedFields)],
                                  forKey: Self.confirmedFieldsKey)
    }

    private func restoreConfirmedFields() {
        guard let stored = UserDefaults.standard.dictionary(forKey: Self.confirmedFieldsKey),
              stored["draft"] as? String == draft.id.uuidString,
              let fields = stored["fields"] as? [String] else { return }
        confirmedFields = Set(fields)
    }

    /// Active seconds so far: wall time since the start without the time spent paused.
    func activeSeconds(now: Int = Int(Date().timeIntervalSince1970)) -> Int {
        let end = draft.plannedEndTs.map { min($0, now) } ?? now
        let pauses = (draft.pauseIntervals ?? []).map { ($0.startedAtTs, $0.endedAtTs ?? end) }
        return StrengthSessionHeartRate.activeSeconds(start: draft.startedAt, end: end, pauses: pauses)
    }

    func clearEffort(exerciseIndex: Int, setIndex: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        draft.exercises[exerciseIndex].sets[setIndex].effort = nil
        touchAndPersist()
    }

    func addSet(to exerciseId: UUID) {
        try? NativeWorkoutEngine.appendSet(to: exerciseId, in: &draft)
        touchAndPersist()
    }

    /// The warm-up ramp the wearer set for every exercise (`TrainingPreferences.warmupSteps`), or the routine's own for
    /// this one, in weights that exist.
    func addWarmup(to exerciseId: UUID, mode: TrainingMeasurementMode, incrementKg: Double = 2.5,
                   steps: [WarmupStep]? = nil) {
        let equipment = draft.exercises.first { $0.id == exerciseId }?.equipmentSnapshot?.equipmentIds ?? []
        guard let added = try? NativeWorkoutEngine.addWarmup(to: exerciseId, mode: mode, incrementKg: incrementKg,
                                                             steps: steps ?? TrainingPreferences.warmupSteps,
                                                             loads: TrainingPreferences.ownedLoads(for: equipment),
                                                             in: &draft), added > 0 else { return }
        touchAndPersist()
    }

    /// Adds one warm-up set at a time before the first working set (T1-74).
    func addOneWarmup(to exerciseId: UUID, mode: TrainingMeasurementMode, incrementKg: Double = 2.5) {
        guard let added = try? NativeWorkoutEngine.appendSingleWarmup(to: exerciseId, mode: mode,
                                                                      incrementKg: incrementKg, in: &draft),
              added > 0 else { return }
        touchAndPersist()
    }

    /// Adds a drop set right after the given working set at a lower weight (T1-65).
    func addDropSet(exerciseIndex: Int, setIndex: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let exercise = draft.exercises[exerciseIndex]
        let origin = exercise.sets[setIndex]
        let step = TrainingPreferences.weightStep(for: GymCoachReads.equipmentIds(exercise,
                                                                                  definition: definitions[exercise.exerciseId]))
        guard (try? NativeWorkoutEngine.appendDropSet(after: origin.id, stepKg: step, in: &draft)) != nil else { return }
        touchAndPersist()
    }

    /// Stores the optional machine/bar label used this session without changing the exercise's name, muscles, or history (1.8).
    func setUsedEquipment(_ exerciseId: UUID, _ label: String?) {
        guard let index = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        let existing = draft.exercises[index].equipmentSnapshot
        let definition = definitions[draft.exercises[index].exerciseId]
        let semantics = existing?.loadSemantics
            ?? ExerciseLoadSemantics.defaultValue(for: definition?.mode ?? .weightReps,
                                                  equipmentIds: definition?.equipmentIds ?? [])
        draft.exercises[index].equipmentSnapshot = EquipmentSnapshot(
            equipmentIds: existing?.equipmentIds ?? definition?.equipmentIds ?? [],
            loadSemantics: semantics,
            implementCount: existing?.implementCount,
            barWeightKg: existing?.barWeightKg,
            standIn: existing?.standIn,
            usedEquipment: label)
        touchAndPersist()
    }

    func removeExercise(_ id: UUID) {
        try? NativeWorkoutEngine.removeExercise(id, from: &draft)
        touchAndPersist()
    }

    func moveExercise(_ id: UUID, by offset: Int) {
        guard (try? NativeWorkoutEngine.moveExercise(id, by: offset, in: &draft)) != nil else { return }
        touchAndPersist()
    }

    /// Replacing an unlogged entry is safe in place. Once a set was recorded, preserve it as the
    /// historical exercise and insert the replacement beside it instead.
    /// `standIn`: only because the machine was taken. `movesOn`: the guided page goes on with the replacement.
    func replaceExercise(_ id: UUID, with replacement: TrainingExercise, standIn: Bool = false, movesOn: Bool = false) {
        NativeWorkoutEngine.replaceExercise(id, with: replacement,
                                            lastWeightKg: controller.context.performance.lastWeightKg(for: replacement.id),
                                            standIn: standIn, movesOn: movesOn,
                                            incrementKg: TrainingPreferences.weightStep(for: replacement.equipmentIds), in: &draft)
        touchAndPersist()
    }

    /// "Do it at the end": the machine is taken, so the session goes on with the next exercise.
    func postponeExercise(_ id: UUID) {
        NativeWorkoutEngine.postponeExercise(id, in: &draft)
        touchAndPersist()
    }

    func toggleSet(exerciseIndex: Int, setIndex: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        draft.exercises[exerciseIndex].sets[setIndex].isCompleted.toggle()
        if draft.exercises[exerciseIndex].sets[setIndex].isCompleted {
            strapNotice = nil
            draft.cursor = .init(exerciseId: draft.exercises[exerciseIndex].id,
                setId: draft.exercises[exerciseIndex].sets.first(where: { !$0.isCompleted })?.id)
            startRestAfterCompletedSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
            refreshLoadOffer(exerciseIndex: exerciseIndex, setIndex: setIndex)
            // The start has passed: an unanswered lighter-day card goes (the ledger keeps it as said).
            lighterDay = nil
        }
        touchAndPersist(immediate: true)
    }

    func skipRest() {
        cancelTimer()
    }

    func adjustTimer(by seconds: Int) {
        guard let timer = draft.timer else { return }
        let now = Int(Date().timeIntervalSince1970)
        draft.timer = WorkoutTimerCoordinator.adjust(timer, by: seconds, now: now)
        scheduleTimerNotification()
        touchAndPersist()
    }

    func pauseTimer() {
        guard let timer = draft.timer else { return }
        draft.timer = WorkoutTimerCoordinator.pause(timer, now: Int(Date().timeIntervalSince1970))
        draft.timerPausedByWorkout = false
        TrainingRestNotification.cancel(for: draft.id)
        touchAndPersist()
    }

    func resumeTimer() {
        guard let timer = draft.timer else { return }
        draft.timer = WorkoutTimerCoordinator.resume(timer, now: Int(Date().timeIntervalSince1970))
        draft.timerPausedByWorkout = nil
        scheduleTimerNotification()
        touchAndPersist()
    }

    func cancelTimer() {
        draft.timer = nil
        draft.timerPausedByWorkout = nil
        TrainingRestNotification.cancel(for: draft.id)
        touchAndPersist()
    }

    func startTimedSet(exerciseIndex: Int, setIndex: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex),
              (try? NativeWorkoutEngine.startTimedSet(draft.exercises[exerciseIndex].sets[setIndex].id,
                                                      ofExercise: draft.exercises[exerciseIndex].id, in: &draft,
                                                      now: Int(Date().timeIntervalSince1970))) == true else { return }
        scheduleTimerNotification()
        touchAndPersist()
    }

    func finishTimedSet() {
        guard let place = NativeWorkoutEngine.finishTimedSet(in: &draft, now: Int(Date().timeIntervalSince1970)) else {
            cancelTimer(); return
        }
        TrainingRestNotification.cancel(for: draft.id)
        if !draft.exercises[place.exercise].sets[place.set].isCompleted {
            toggleSet(exerciseIndex: place.exercise, setIndex: place.set)
        } else {
            touchAndPersist()
        }
    }

    func adjustWeight(exerciseIndex: Int, setIndex: Int, by delta: Double) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let old = draft.exercises[exerciseIndex].sets[setIndex].weightKg ?? 0
        editValues(exerciseIndex, setIndex) { $0.weightKg = max(0, old + delta) }
    }

    func adjustReps(exerciseIndex: Int, setIndex: Int, by delta: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let old = draft.exercises[exerciseIndex].sets[setIndex].reps ?? 0
        editValues(exerciseIndex, setIndex) { $0.reps = max(0, old + delta) }
    }

    func adjustSideReps(exerciseIndex: Int, setIndex: Int, left: Bool, by delta: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let set = draft.exercises[exerciseIndex].sets[setIndex]
        let value = max(0, ((left ? set.leftReps : set.rightReps) ?? 0) + delta)
        editValues(exerciseIndex, setIndex) {
            if left { $0.leftReps = value } else { $0.rightReps = value }
            $0.reps = nil
        }
    }

    func setEffort(exerciseIndex: Int, setIndex: Int, scale: TrainingEffortScale, value: Double) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        draft.exercises[exerciseIndex].sets[setIndex].effort = .init(scale: scale, value: value)
        if draft.exercises[exerciseIndex].sets[setIndex].isCompleted {
            refreshLoadOffer(exerciseIndex: exerciseIndex, setIndex: setIndex)
        }
        touchAndPersist()
    }

    func setWorkoutNote(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.note = trimmed.isEmpty ? nil : value
        touchAndPersist()
    }

    func setWeight(exerciseIndex: Int, setIndex: Int, kg: Double?) {
        editValues(exerciseIndex, setIndex) { $0.weightKg = kg.map { max(0, $0) } }
    }

    func setReps(exerciseIndex: Int, setIndex: Int, reps: Int?) {
        editValues(exerciseIndex, setIndex) { $0.reps = reps.map { max(0, $0) } }
    }

    func setSideReps(exerciseIndex: Int, setIndex: Int, left: Bool, reps: Int?) {
        let value = reps.map { max(0, $0) }
        editValues(exerciseIndex, setIndex) {
            if left { $0.leftReps = value } else { $0.rightReps = value }
            $0.reps = nil
        }
    }

    func setDistance(exerciseIndex: Int, setIndex: Int, meters: Double?) {
        editValues(exerciseIndex, setIndex) { $0.distanceM = meters.map { max(0, $0) } }
    }

    func setExerciseNote(_ exerciseId: UUID, _ value: String) {
        guard let index = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        draft.exercises[index].note = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
        touchAndPersist()
    }

    /// The rest that follows each working set of this exercise from now on. A running rest keeps its
    /// deadline; the next completed set uses the new length.
    func setRestSeconds(_ exerciseId: UUID, _ seconds: Int) {
        guard let index = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        draft.exercises[index].restSeconds = max(0, seconds)
        touchAndPersist()
    }

    func setWarmupRestSeconds(_ exerciseId: UUID, _ seconds: Int) {
        guard let index = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        draft.exercises[index].warmupRestSeconds = max(0, seconds)
        touchAndPersist()
    }

    /// Ends the exercise early and moves on to the next exercise that still has open sets.
    func skipExercise(_ exerciseId: UUID) {
        guard let index = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        let nextId = draft.exercises.indices
            .first { $0 > index && draft.exercises[$0].sets.contains(where: { !$0.isCompleted }) }
            .map { draft.exercises[$0].id }
        try? NativeWorkoutEngine.skipRemainingSets(of: exerciseId, in: &draft)
        if let timer = draft.timer, timer.kind == .timedSet, timer.exerciseId == exerciseId {
            draft.timer = nil
            draft.timerPausedByWorkout = nil
            TrainingRestNotification.cancel(for: draft.id)
        }
        if let nextId, let next = draft.exercises.firstIndex(where: { $0.id == nextId }) {
            selectExercise(at: next)
        } else {
            touchAndPersist()
        }
    }

    func adjustDuration(exerciseIndex: Int, setIndex: Int, by delta: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let old = draft.exercises[exerciseIndex].sets[setIndex].durationS ?? 0
        editValues(exerciseIndex, setIndex) { $0.durationS = max(0, old + delta) }
    }

    func adjustDistance(exerciseIndex: Int, setIndex: Int, by delta: Double) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let old = draft.exercises[exerciseIndex].sets[setIndex].distanceM ?? 0
        editValues(exerciseIndex, setIndex) { $0.distanceM = max(0, old + delta) }
    }

    func setKind(exerciseIndex: Int, setIndex: Int, phase: TrainingSetPhase,
                 intensifier: TrainingSetIntensifier) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let exercise = draft.exercises[exerciseIndex]
        try? NativeWorkoutEngine.setKind(exercise.sets[setIndex].id, ofExercise: exercise.id, phase: phase,
                                         intensifier: intensifier, in: &draft)
        touchAndPersist()
    }

    func addTechniqueSegment(exerciseIndex: Int, setIndex: Int, intensifier: TrainingSetIntensifier) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let origin = draft.exercises[exerciseIndex].sets[setIndex]
        try? NativeWorkoutEngine.appendSegment(to: origin.id, intensifier: intensifier, in: &draft)
        touchAndPersist()
    }

    /// Whether this set may go: never the only set of its exercise, which is removed as an exercise from its
    /// menu instead, and never a drop-set parent while its segments remain. The rule is the engine's
    /// (`NativeWorkoutEngine.canRemoveSet`), so Android answers it the same way.
    func canRemoveSet(exerciseIndex: Int, setIndex: Int) -> Bool {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return false }
        let exercise = draft.exercises[exerciseIndex]
        return NativeWorkoutEngine.canRemoveSet(exercise.sets[setIndex].id, from: exercise.id, in: draft)
    }

    func removeSet(exerciseIndex: Int, setIndex: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let exercise = draft.exercises[exerciseIndex]
        guard (try? NativeWorkoutEngine.removeSet(exercise.sets[setIndex].id, from: exercise.id,
                                                  in: &draft)) != nil else { return }
        touchAndPersist()
    }

    /// Whether this set has a later open set of its own kind to carry its numbers into.
    func canCopySetDown(exerciseIndex: Int, setIndex: Int) -> Bool {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return false }
        let sets = draft.exercises[exerciseIndex].sets
        let source = sets[setIndex]
        return sets.indices.contains { $0 > setIndex && !sets[$0].isCompleted
            && sets[$0].phase == source.phase && sets[$0].parentSetId == nil }
    }

    /// Carry one set's measurements into the later sets that are still open. The rule is the engine's
    /// (`NativeWorkoutEngine.copySetToOpenSets`), so Android fills exactly the same sets (issue #43).
    func copySetDown(exerciseIndex: Int, setIndex: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let exercise = draft.exercises[exerciseIndex]
        guard let copied = try? NativeWorkoutEngine.copySetToOpenSets(exercise.sets[setIndex].id,
                                                                      from: exercise.id, in: &draft),
              copied > 0 else { return }
        touchAndPersist()
    }

    /// Whether this exercise records an added load even though the catalogue calls it bodyweight.
    func recordsAddedWeight(exerciseIndex: Int) -> Bool {
        guard draft.exercises.indices.contains(exerciseIndex) else { return false }
        return draft.exercises[exerciseIndex].equipmentSnapshot?.loadSemantics == .addedBodyweight
    }

    /// Record, or stop recording, the weight hung from a bodyweight movement. The column rule reads the
    /// exercise's semantics (`TrainingSetColumns`), so the weight field follows this on both platforms.
    func setRecordsAddedWeight(exerciseIndex: Int, _ on: Bool) {
        guard draft.exercises.indices.contains(exerciseIndex) else { return }
        let existing = draft.exercises[exerciseIndex].equipmentSnapshot
        draft.exercises[exerciseIndex].equipmentSnapshot = EquipmentSnapshot(
            equipmentIds: existing?.equipmentIds ?? [],
            loadSemantics: on ? .addedBodyweight : .bodyweightOnly,
            implementCount: existing?.implementCount, barWeightKg: existing?.barWeightKg,
            standIn: existing?.standIn, usedEquipment: existing?.usedEquipment)
        touchAndPersist()
    }

    func duplicateSet(exerciseIndex: Int, setIndex: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let exercise = draft.exercises[exerciseIndex]
        try? NativeWorkoutEngine.duplicateSet(exercise.sets[setIndex].id, ofExercise: exercise.id, in: &draft)
        touchAndPersist()
    }

    func supersetWithNext(exerciseIndex: Int) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises.indices.contains(exerciseIndex + 1) else { return }
        try? NativeWorkoutEngine.formSuperset(
            [draft.exercises[exerciseIndex].id, draft.exercises[exerciseIndex + 1].id], in: &draft)
        touchAndPersist()
    }

    /// Joins the chosen exercises into one superset, moved together, whatever stood between them.
    func formSuperset(_ ids: [UUID]) {
        guard (try? NativeWorkoutEngine.formSuperset(ids, in: &draft)) != nil else { return }
        touchAndPersist()
    }

    // MARK: Circuits and held repetitions

    func circuit(of group: UUID?) -> CircuitRun? { group.flatMap { NativeWorkoutEngine.circuit(of: $0, in: draft) } }

    func setCircuit(_ plan: CircuitPlan) { changeCircuit { try NativeWorkoutEngine.setCircuit(plan, in: &$0) } }

    func removeCircuit(of group: UUID) { changeCircuit { NativeWorkoutEngine.removeCircuit(of: group, in: &$0) } }

    func startCircuit(_ group: UUID) {
        changeCircuit { try NativeWorkoutEngine.startCircuit(group, in: &$0, now: Self.unixNow) }
        // A rest running from the set before would count over the circuit's own clock.
        if draft.timer == nil { TrainingRestNotification.cancel(for: draft.id) }
    }

    func logCircuitRound(_ group: UUID) {
        changeCircuit { try NativeWorkoutEngine.logCircuitRound(group, in: &$0, now: Self.unixNow) }
    }

    func undoCircuitRound(_ group: UUID) { changeCircuit { try NativeWorkoutEngine.undoCircuitRound(group, in: &$0) } }

    func finishCircuit(_ group: UUID, extraReps: Int?) {
        changeCircuit { try NativeWorkoutEngine.finishCircuit(group, extraReps: extraReps, in: &$0, now: Self.unixNow) }
    }

    private func changeCircuit(_ edit: (inout WorkoutDraft) throws -> Void) {
        guard (try? edit(&draft)) != nil else { return }
        touchAndPersist(immediate: true)
    }

    /// Seconds each repetition is held, on every open working set of the exercise. Zero takes the hold away.
    func setHold(_ exerciseId: UUID, seconds: Int) {
        guard let e = draft.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        for s in draft.exercises[e].sets.indices
        where draft.exercises[e].sets[s].phase == .work && !draft.exercises[e].sets[s].isCompleted {
            draft.exercises[e].sets[s].holdPerRepS = seconds > 0 ? min(60, seconds) : nil
        }
        touchAndPersist()
    }

    /// The repetition a held set is at, nil while no such set runs.
    func holdMoment(now: Int) -> RepetitionHold.Moment? {
        guard let timer = draft.timer, timer.kind == .timedSet,
              let set = draft.exercises.first(where: { $0.id == timer.exerciseId })?.sets.first(where: { $0.id == timer.setId }),
              let hold = set.holdPerRepS, let reps = ProgressionReference.reps(of: set) else { return nil }
        return RepetitionHold(reps: reps, holdS: hold).moment(elapsed: NativeWorkoutEngine.timedSeconds(timer, now: now))
    }

    func dissolveSuperset(_ group: UUID) {
        NativeWorkoutEngine.dissolveSuperset(group, in: &draft)
        touchAndPersist()
    }

    /// Saves the session. The heart rate is not part of what is stored: the session's window is read
    /// back from the strap's stream, so a window the strap has not synced yet simply fills in later.
    /// `endTs` lets a forgotten session end at its last change rather than hours later.
    func finish(endTs: Int? = nil) async -> NativeWorkout? {
        let end = endTs ?? draft.plannedEndTs ?? Int(Date().timeIntervalSince1970)
        do {
            var workout = try NativeWorkoutEngine.complete(draft: draft, endTs: end, sessionRPE: sessionRPE)
            debouncedPersist?.cancel()
            await pendingPersist?.value
            if !isRetrospective {
                await controller.flushHeartRate()
                let (provider, coverage) = await controller.physiology(for: draft, endTs: end)
                workout.physiologyProvider = provider
                workout.hrCoverage = coverage
            } else {
                workout.physiologyProvider = WorkoutPhysiologyProvider.none
            }
            workout.trainingSessionId = draft.trainingSessionId
            workout.physiologyComponentKey = nil
            workout.lifecycleVersion = draft.lifecycleVersion
            try await repo.finishNativeWorkout(workout)
            TrainingRestNotification.cancel(for: draft.id)
            strapCueTask?.cancel()
            timerAutoClearTask?.cancel()
            let saved = workout
            Task { await repo.linkNativeWorkoutPhysiology(saved) }
            return workout
        } catch WorkoutMutationError.noCompletedWork {
            errorMessage = String(localized: "Complete at least one set before finishing.")
        } catch {
            errorMessage = String(localized: "The workout could not be saved.")
        }
        return nil
    }

    /// Throws the session away without recording it.
    ///
    /// The draft is deleted only after the writes already in flight have landed, so a save queued a
    /// moment earlier cannot put the discarded draft back. Everything the session held open goes with
    /// it: the rest timer's notification, the Watch companion, and the physiological recording this
    /// session started. Returns false when the delete failed, so the caller keeps the logger open
    /// rather than reporting a discard that did not happen.
    func discard() async -> Bool {
        discarded = true
        debouncedPersist?.cancel()
        await pendingPersist?.value
        do {
            try await repo.discardNativeWorkoutDraft(draft)
        } catch {
            discarded = false
            errorMessage = String(localized: "The workout could not be discarded.")
            return false
        }
        TrainingRestNotification.cancel(for: draft.id)
        strapCueTask?.cancel()
        timerAutoClearTask?.cancel()
        return true
    }

    private func startRestAfterCompletedSet(exerciseIndex: Int, setIndex: Int) {
        // Routine drafts often leave warmupRestSeconds nil; fall back to Settings' warm-up rest (T1-74, T1-82).
        var restDraft = draft
        if restDraft.exercises.indices.contains(exerciseIndex),
           restDraft.exercises[exerciseIndex].warmupRestSeconds == nil {
            restDraft.exercises[exerciseIndex].warmupRestSeconds = UserDefaults.standard.object(
                forKey: TrainingPreferences.warmupRestKey) as? Int
                ?? TrainingPreferences.defaultWarmupRestSeconds
        }
        guard let timer = NativeWorkoutEngine.restTimer(
            afterSet: setIndex, ofExercise: exerciseIndex, in: restDraft,
            restPauseSeconds: TrainingPreferences.restPauseSeconds, rules: TrainingPreferences.restRules,
            now: Int(Date().timeIntervalSince1970)) else { return }
        draft.timer = timer
        draft.timerPausedByWorkout = nil
        scheduleTimerNotification()
    }

    private func scheduleTimerNotification() {
        guard let timer = draft.timer, timer.pausedRemainingSeconds == nil else { return }
        guard TrainingPreferences.timerFeedbackEnabled else { return }
        TrainingRestNotification.schedule(identifier: draft.id,
            at: Date(timeIntervalSince1970: TimeInterval(timer.endsAtTs)),
            kind: timer.kind, sound: TrainingPreferences.timerSoundEnabled)
    }

    /// A number typed or stepped into a set. The open sets riding along with it follow the change
    /// (`NativeWorkoutEngine.editSet`), so a double-tap on the next set logs what the lifter now uses.
    private func editValues(_ exerciseIndex: Int, _ setIndex: Int, _ edit: (inout NativeWorkoutSet) -> Void) {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        NativeWorkoutEngine.editSet(setIndex, ofExercise: exerciseIndex, in: &draft, edit)
        touchAndPersist()
    }

    private func touchAndPersist(immediate: Bool = false) {
        draft.updatedAt = max(draft.updatedAt + 1, Int(Date().timeIntervalSince1970))
        publishCompanionState()
        if immediate { persistNow() } else { schedulePersist() }
    }

    /// The Watch names the set its "complete set" acts on: the one the logger and the Lock Screen show.
    private func publishCompanionState() {
        refreshNextSetReadout()
        let next = cachedNextSetReadout
        controller.publishCompanion(draft, exerciseTitle: next?.exercise, setNumber: next?.number)
        scheduleRestEndPublish()
    }

    /// The Lock Screen drops a rest once it has run out and offers the next set instead. Nothing else changes
    /// at that moment, so the session republishes itself just past the deadline. A suspended app cannot,
    /// and the Lock Screen then holds the rest at zero until NOOP runs again.
    private func scheduleRestEndPublish() {
        let end = draft.timer.flatMap { timer in
            timer.kind != .timedSet && timer.pausedRemainingSeconds == nil ? timer.endsAtTs : nil
        }
        guard end != restEndPublish?.end else { return }
        restEndPublish?.task.cancel()
        restEndPublish = nil
        guard let end, !isRetrospective, !discarded else { return }
        let delay = Date(timeIntervalSince1970: TimeInterval(end)).timeIntervalSinceNow + 0.5
        guard delay > 0 else { return }
        restEndPublish = (end, Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.controller.publishActivity()
        })
    }

    func handleWatchCommand(_ command: StrengthWorkoutCompanionCommand) {
        guard command.sessionId == draft.trainingSessionId else { return }
        // Pausing twice changes nothing, so a set done a moment before does not turn a pause down. A set is only
        // completed on the draft the Watch saw.
        guard command.kind != .completeSet || command.expectedRevision == draft.updatedAt else { return }
        draft.lastConfirmedWatchRevision = max(draft.lastConfirmedWatchRevision ?? 0,
                                               command.expectedRevision)
        switch command.kind {
        case .pause where draft.state == .active: toggleWorkoutPause()
        case .resume where draft.state != .active: toggleWorkoutPause()
        case .completeSet:
            // The revision check above pins the draft the Watch saw, so this resolves the set it named.
            guard let next = NativeWorkoutEngine.nextOpenSet(in: draft) else { return }
            // The Watch cannot show the whole row either, so a set without its numbers stays open.
            guard isLoggableUnseen(exerciseIndex: next.exercise, setIndex: next.set) else {
                strapLog("Strength session: Watch \"complete set\" not acted on, set \(next.set + 1) of "
                         + "\(title(ofExercise: next.exercise)) has no numbers to log")
                showStrapNotice(missingNumbersNotice(exerciseIndex: next.exercise, setIndex: next.set))
                return
            }
            toggleSet(exerciseIndex: next.exercise, setIndex: next.set)
        default: break
        }
    }

    // MARK: - Strap

    /// One pulse confirms a strap double-tap registered; with the phone face-down there is otherwise no
    /// way to know. Three mean the rest is nearly up, two that a timed set's time is up. Patterns that
    /// cannot be mistaken for each other on a wrist that has been knocked about all session.
    static let strapConfirmBuzzes: UInt8 = 1
    static let restWarningBuzzes: UInt8 = 3
    static let timedSetEndBuzzes: UInt8 = 2
    /// How long before the rest ends the warning fires: time to chalk up and take the bar.
    static let restWarningLeadSec = 5
    /// A strap double-tap this soon after the last one the session acted on is taken as a knock.
    static let strapKnockWindowSec = 5
    /// A cue that could only run this long after its timer ended says nothing useful any more.
    static let staleCueSec = 10

    static var unixNow: Int { Int(Date().timeIntervalSince1970) }

    /// A strap double-tap: what tapping the next open set's checkmark does, with the numbers already in
    /// the row, so a set is logged with the phone left on the bench. A running timed set is finished
    /// instead. Called by `ActiveSessionController`, which claims the gesture for the session's lifetime.
    func strapDoubleTap(now: Int = NativeWorkoutSessionModel.unixNow) {
        guard !isRetrospective else { return }
        guard draft.state == .active else {
            strapLog("Strength session: double-tap not acted on, the workout is paused")
            showStrapNotice(String(localized: "Double-tap not logged: the workout is paused"))
            return
        }
        if let last = lastStrapStepAt, Self.isKnock(secondsSinceLastStep: now - last) {
            // No buzz: the missing confirmation is the lifter's cue to tap again.
            strapLog("Strength session: double-tap not acted on, \(now - last) s after the last one it acted on "
                     + "(under \(Self.strapKnockWindowSec) s is taken as a knock)")
            showStrapNotice(String(localized: "Double-tap not logged: under 5 seconds after the last one"))
            return
        }
        let finishesTimedSet = draft.timer?.kind == .timedSet
        let next = finishesTimedSet ? nil : NativeWorkoutEngine.nextOpenSet(in: draft)
        guard finishesTimedSet || next != nil else {
            strapLog("Strength session: double-tap not acted on, every set is done")
            showStrapNotice(String(localized: "Double-tap not logged: every set is done"))
            return
        }
        if let next, !isLoggableUnseen(exerciseIndex: next.exercise, setIndex: next.set) {
            // No buzz: the missing confirmation sends the lifter to the phone, where the empty field shows.
            strapLog("Strength session: double-tap not acted on, set \(next.set + 1) of "
                     + "\(title(ofExercise: next.exercise)) has no numbers to log")
            showStrapNotice(missingNumbersNotice(exerciseIndex: next.exercise, setIndex: next.set))
            return
        }
        lastStrapStepAt = now
        // The first set logged from the strap shows the lifter has found the feature: the tip card retires.
        UserDefaults.standard.set(true, forKey: TrainingPreferences.strapTapTipDoneKey)
        // Buzz first: the confirmation is a latency signal and must not queue behind the save below.
        strapBuzz(Self.strapConfirmBuzzes)
        strapNotice = nil
        if finishesTimedSet {
            finishTimedSet()
            strapLog("Strength session: double-tap finished the timed set")
        } else if let next {
            toggleSet(exerciseIndex: next.exercise, setIndex: next.set)
            strapLog("Strength session: double-tap completed set \(next.set + 1) of \(title(ofExercise: next.exercise))")
        }
    }

    /// Whether a set may be completed by a step that cannot see its row (the strap, the Watch): it has the
    /// numbers its exercise is logged with. The checkmark on the phone is never held back; the row is in view.
    func isLoggableUnseen(exerciseIndex: Int, setIndex: Int) -> Bool {
        guard draft.exercises.indices.contains(exerciseIndex),
              draft.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return false }
        let exercise = draft.exercises[exerciseIndex]
        return NativeWorkoutEngine.hasLoggableValues(exercise.sets[setIndex],
                                                     mode: exerciseModes[exercise.exerciseId])
    }

    func dismissStrapNotice() {
        guard strapNotice != nil else { return }
        strapNotice = nil
        controller.publishActivity()
    }

    private func showStrapNotice(_ text: String) {
        strapNotice = text
        controller.publishActivity()
    }

    /// Names the set as the logger and the Lock Screen do, not by its row, which counts the warm-ups.
    private func missingNumbersNotice(exerciseIndex: Int, setIndex: Int) -> String {
        let label = StrengthNextSet.label(of: setIndex, in: draft.exercises[exerciseIndex].sets)
        return String(localized: "Not logged: \(label) of \(title(ofExercise: exerciseIndex)) has no numbers yet")
    }

    private func title(ofExercise index: Int) -> String {
        let id = draft.exercises[index].exerciseId
        return exerciseTitles[id] ?? id
    }

    /// Whether a strap double-tap `secondsSinceLastStep` after the last one the session acted on is a knock
    /// (the arm going onto the bar) rather than a tap. No set a lifter means to log is that short.
    static func isKnock(secondsSinceLastStep: Int) -> Bool {
        (0..<strapKnockWindowSec).contains(secondsSinceLastStep)
    }

    /// One strap buzz a running timer earns: when it fires, the end it belongs to, how many pulses.
    struct StrapCue: Equatable {
        let at: Int
        let endsAt: Int
        let loops: UInt8
    }

    /// The buzz a running timer earns. A rest warns `restWarningLeadSec` before its end, or a second from
    /// now when it is already inside that window; a timed set buzzes at its end. Nil for a paused timer, a
    /// timed set already over, or any cue that would come more than `staleCueSec` after its timer ended.
    static func strapCue(for timer: WorkoutTimerState, now: Int) -> StrapCue? {
        guard timer.pausedRemainingSeconds == nil, !isStaleCue(endsAt: timer.endsAtTs, now: now) else { return nil }
        switch timer.kind {
        case .rest, .restPause:
            return StrapCue(at: max(now + 1, timer.endsAtTs - restWarningLeadSec), endsAt: timer.endsAtTs,
                            loops: restWarningBuzzes)
        case .timedSet:
            guard timer.endsAtTs > now else { return nil }
            return StrapCue(at: timer.endsAtTs, endsAt: timer.endsAtTs, loops: timedSetEndBuzzes)
        }
    }

    static func isStaleCue(endsAt: Int, now: Int) -> Bool { now - endsAt > staleCueSec }

    /// Re-arms the strap buzz for the running timer. The wait is a task rather than a ticking timer: between
    /// changes a session does no work at all.
    private func scheduleStrapCues() {
        strapCueTask?.cancel()
        strapCueTask = nil
        guard !discarded, !isRetrospective, let timer = draft.timer,
              let cue = Self.strapCue(for: timer, now: Self.unixNow) else { return }
        let delay = Date(timeIntervalSince1970: TimeInterval(cue.at)).timeIntervalSinceNow
        strapCueTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            self?.fireStrapCue(cue)
        }
    }

    private func scheduleTimerAutoClear() {
        timerAutoClearTask?.cancel()
        timerAutoClearTask = nil
        guard !discarded, !isRetrospective,
              let timer = draft.timer,
              timer.kind != .timedSet,
              timer.pausedRemainingSeconds == nil else { return }
        let clearAt = timer.endsAtTs + 10
        let delay = max(0, clearAt - Self.unixNow)
        timerAutoClearTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000) }
            guard !Task.isCancelled, let self else { return }
            guard !self.discarded,
                  self.draft.timer == timer,
                  timer.kind != .timedSet,
                  timer.pausedRemainingSeconds == nil else { return }
            self.draft.timer = nil
            self.draft.timerPausedByWorkout = nil
            self.touchAndPersist()
        }
    }

    private func fireStrapCue(_ cue: StrapCue) {
        let now = Self.unixNow
        guard !discarded, let timer = draft.timer, timer.endsAtTs == cue.endsAt,
              timer.pausedRemainingSeconds == nil else { return }
        guard !Self.isStaleCue(endsAt: cue.endsAt, now: now) else {
            // iOS kept NOOP asleep past the end: a buzz now would announce a rest that is long over.
            strapLog("Strength session: timer buzz dropped, NOOP only woke \(now - cue.endsAt) s after the timer ended")
            return
        }
        guard HapticPrefs.enabled(HapticPrefs.liftRest) else { return }
        strapBuzz(cue.loops)
        strapLog(timer.kind == .timedSet ? "Strength session: timed set over, strap buzzed"
                 : "Strength session: rest ends in \(max(0, cue.endsAt - now)) s, strap buzzed")
    }

    /// Gathers ordinary edits into one save. A later immediate save supersedes it.
    private func schedulePersist() {
        guard !discarded else { return }
        debouncedPersist?.cancel()
        debouncedPersist = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.persistDebounceNanoseconds)
            guard !Task.isCancelled else { return }
            self?.persistNow()
        }
    }

    /// Saves the draft in the order the edits were made, and stops once the session has been discarded.
    /// Chaining each write onto the previous one is what lets `discard` know when the last save landed.
    func persistNow() {
        guard !discarded else { return }
        debouncedPersist?.cancel()
        debouncedPersist = nil
        let snapshot = draft
        let previous = pendingPersist
        pendingPersist = Task {
            await previous?.value
            do { try await repo.saveNativeWorkoutDraft(snapshot) }
            catch { errorMessage = String(localized: "Changes could not be saved.") }
        }
    }
}
