import Foundation
import Observation
import WatchKit
import StrandTraining
import StrandWatchLink
#if canImport(HealthKit)
import HealthKit
#endif

// MARK: - WatchStrengthSessionModel — a strength session logged on the wrist
//
// The watch's own set logger, for a session without the phone in reach. It is the phone's logger in
// miniature: the same `WorkoutDraft`, built the same way (`NativeWorkoutEngine.draft`, unilateral layout,
// last performance prefilled from the training pack's history), the same between-set rules
// (`NativeWorkoutEngine.restTimer`, `pauseWorkout`, `nextOpenSet`, `editSet`), and the same completion
// (`NativeWorkoutEngine.complete`). The finished `NativeWorkout` goes to the phone, which stores it
// through the path its own logger uses, so a session logged here is indistinguishable there.
//
// What the phone adds at a start that the watch cannot (plan blocks, per-exercise progression, today's
// training limits) needs the phone's history and settings; the watch starts from the routine's targets
// and the last performance instead.
//
// The draft is written to disk on every change (debounced for crown turns), so a crash or a relaunch
// restores the session; the HKWorkoutSession underneath is recovered by the app delegate.
@Observable
final class WatchStrengthSessionModel {
    static let shared = WatchStrengthSessionModel()

    /// The set the logger shows, by position.
    struct Focus: Codable, Equatable {
        var exercise: Int
        var set: Int
    }

    /// A number the crown edits.
    enum Field: String, Codable, CaseIterable, Identifiable {
        case weight, reps, left, right, seconds, distance, rpe
        var id: String { rawValue }

        init(_ input: TrainingSetColumns.Input) {
            switch input {
            case .weight: self = .weight
            case .reps: self = .reps
            case .left: self = .left
            case .right: self = .right
            case .seconds: self = .seconds
            case .distance: self = .distance
            }
        }
    }

    private struct Stored: Codable {
        var draft: WorkoutDraft
        var definitions: [TrainingExercise]
        var history: [NativeWorkout]
        var pounds: Bool
        var autoStartRest: Bool
        var restPauseSeconds: Int
        var defaultRestSeconds: Int
        var sessionRPE: Double?
        var focus: Focus?
        var doneSets: [UUID]?
    }

    private(set) var draft: WorkoutDraft?
    private(set) var definitions: [String: TrainingExercise] = [:]
    /// Finished workouts the "last time" values come from.
    private(set) var history: [NativeWorkout] = []
    /// The wearer's training unit is pounds.
    private(set) var pounds = false
    private(set) var autoStartRest = true
    private(set) var restPauseSeconds = 20
    private(set) var defaultRestSeconds = 120
    private(set) var focus: Focus?
    /// How hard the whole session felt (1–10), asked at the end; optional.
    private(set) var sessionRPE: Double?
    /// The saved workout, for the summary, until it is closed.
    private(set) var finished: NativeWorkout?
    /// What HealthKit recorded beside it (heart rate, energy), when a recording ran.
    private(set) var finishedResult: WatchSessionResult?
    private(set) var isFinishing = false
    /// A short notice for the wearer (finishing without a completed set).
    private(set) var notice: String?

    /// The sets marked done here, in order, so the last one can be opened again.
    private(set) var doneSets: [UUID] = []

    @ObservationIgnored private let persists: Bool
    /// The session came back from disk and its recording has not been looked for yet.
    @ObservationIgnored private var needsRecording = false
    @ObservationIgnored private var restAlert: DispatchWorkItem?
    /// The taps in the last seconds of a rest.
    @ObservationIgnored private var restCountdown: [DispatchWorkItem] = []
    @ObservationIgnored private var persistItem: DispatchWorkItem?

    private static var storeURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("watch-strength-session.json")
    }

    init(persists: Bool = true) {
        self.persists = persists
        if persists { restore() }
    }

    static var nowTs: Int { Int(Date().timeIntervalSince1970) }

    // MARK: Starting

    /// Starts a session from routines (none: a free session), and the HKWorkoutSession under it.
    func start(routines: [TrainingRoutine], pack: WatchTrainingPack?, unit: String?) {
        guard draft == nil, finished == nil else { return }
        let exercises = pack?.exercises ?? []
        let defs = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Date()
        let title = routines.isEmpty ? String(localized: "Freestyle workout")
            : routines.map(\.title).joined(separator: " + ")
        var d = NativeWorkoutEngine.draft(title: title, day: WatchWrite.dayKey(for: now),
                                          startTs: Int(now.timeIntervalSince1970), routines: routines,
                                          tracker: nil, exerciseDefinitions: defs)
        NativeWorkoutEngine.normalizeUnilateralSets(in: &d, definitions: defs)
        NativeWorkoutEngine.prefillLastPerformance(&d, history: pack?.history ?? [])
        d.physiologyProvider = .appleWatch
        d.trainingSessionId = UUID()
        if let first = d.exercises.first {
            d.cursor = ActiveExerciseCursor(exerciseId: first.id, setId: first.sets.first?.id)
        }
        definitions = defs
        let used = Set(d.exercises.map(\.exerciseId))
        history = (pack?.history ?? []).filter { workout in workout.exercises.contains { used.contains($0.exerciseId) } }
        pounds = TrainingWeightDisplay.isPounds(unit ?? pack?.settings.weightUnit ?? "kg")
        autoStartRest = pack?.settings.autoStartRest ?? true
        defaultRestSeconds = pack?.settings.defaultRestSeconds ?? 120
        sessionRPE = nil
        focus = nil
        doneSets = []
        notice = nil
        draft = d
        persistNow()
        WatchWorkoutSession.shared.start(Self.descriptor(for: d))
    }

    static func descriptor(for draft: WorkoutDraft) -> WatchSessionDescriptor {
        #if canImport(HealthKit)
        let raw = HKWorkoutActivityType.traditionalStrengthTraining.rawValue
        #else
        let raw: UInt = 0
        #endif
        return WatchSessionDescriptor(
            id: draft.id, purpose: .strength, activityTypeRaw: raw, isOutdoor: false, sportId: "strength",
            title: draft.title, symbol: "dumbbell.fill", tracksDistance: false, isWaterSport: false,
            startedAt: Date(timeIntervalSince1970: TimeInterval(draft.startedAt)),
            trainingSessionId: draft.trainingSessionId)
    }

    // MARK: Reading

    /// The set the card shows: the one the wearer picked while it is open, otherwise the engine's next
    /// open set (which follows a superset's alternation).
    var position: Focus? {
        guard let draft else { return nil }
        if let focus, draft.exercises.indices.contains(focus.exercise),
           draft.exercises[focus.exercise].sets.indices.contains(focus.set),
           !draft.exercises[focus.exercise].sets[focus.set].isCompleted {
            return focus
        }
        return NativeWorkoutEngine.nextOpenSet(in: draft).map { Focus(exercise: $0.exercise, set: $0.set) }
    }

    /// A running rest (not a timed set).
    var activeRest: WorkoutTimerState? {
        guard let timer = draft?.timer, timer.kind != .timedSet else { return nil }
        return timer
    }

    var isPaused: Bool { draft?.state == .paused || draft?.state == .interrupted }

    func title(ofExercise index: Int) -> String {
        guard let draft, draft.exercises.indices.contains(index) else { return "" }
        let id = draft.exercises[index].exerciseId
        return definitions[id].map { ExerciseTitles.title($0) } ?? id
    }

    func definition(ofExercise index: Int) -> TrainingExercise? {
        guard let draft, draft.exercises.indices.contains(index) else { return nil }
        return definitions[draft.exercises[index].exerciseId]
    }

    /// The fields the card offers for this exercise: the phone's columns.
    func fields(forExercise index: Int) -> [Field] {
        guard let draft, draft.exercises.indices.contains(index) else { return [] }
        let exercise = draft.exercises[index]
        let definition = definitions[exercise.exerciseId]
        let inputs = TrainingSetColumns.inputs(
            mode: definition?.mode ?? .weightReps,
            semantics: definition?.loadSemantics ?? exercise.equipmentSnapshot?.loadSemantics,
            unilateral: definition?.isUnilateral ?? false)
        // The set's rating is asked after "Set done", not dialled on the card.
        return inputs.map { Field($0) }
    }

    /// "Set 2", "Warm-up", "Drop set", "Rest-pause": the numbering the phone uses.
    func label(_ focus: Focus) -> String {
        guard let draft, draft.exercises.indices.contains(focus.exercise) else { return "" }
        switch WorkoutSetLabel.of(focus.set, in: draft.exercises[focus.exercise].sets) {
        case .warmup: return String(localized: "Warm-up")
        case .dropSet: return String(localized: "Drop set")
        case .restPause: return String(localized: "Rest-pause")
        case .working(let n): return String(localized: "Set \(n)")
        }
    }

    func workingSetCount(ofExercise index: Int) -> Int {
        guard let draft, draft.exercises.indices.contains(index) else { return 0 }
        return draft.exercises[index].sets.filter { $0.phase == .work && $0.parentSetId == nil }.count
    }

    func completedCount(ofExercise index: Int) -> Int {
        guard let draft, draft.exercises.indices.contains(index) else { return 0 }
        return draft.exercises[index].sets.filter(\.isCompleted).count
    }

    /// One set's dot in the logger: its short label and whether it is done.
    struct SetMark: Equatable {
        var label: String
        var done: Bool
    }

    func setMarks(ofExercise index: Int) -> [SetMark] {
        guard let draft, draft.exercises.indices.contains(index) else { return [] }
        let sets = draft.exercises[index].sets
        return sets.indices.map { i in
            let label: String
            switch WorkoutSetLabel.of(i, in: sets) {
            case .warmup: label = String(localized: "W", comment: "Short mark for a warm-up set")
            case .dropSet: label = String(localized: "D", comment: "Short mark for a drop set")
            case .restPause: label = String(localized: "R", comment: "Short mark for a rest-pause set")
            case .working(let n): label = String(n)
            }
            return SetMark(label: label, done: sets[i].isCompleted)
        }
    }

    /// The set just marked done, while the watch asks how hard it was. Nil when nothing is asked.
    private(set) var pendingEffort: Focus?

    /// The rating the phone uses for a set: RPE, RIR, or none at all.
    var effortScale: TrainingEffortScale? {
        switch WatchLink.shared.trainingPack?.settings.effortScale ?? "rpe" {
        case "off": return nil
        case "rir": return .rir
        default: return .rpe
        }
    }

    func effortRange(_ scale: TrainingEffortScale) -> ClosedRange<Double> { scale == .rpe ? 1...10 : 0...10 }
    func effortStep(_ scale: TrainingEffortScale) -> Double { scale == .rpe ? 0.5 : 1 }
    /// Where the rating starts: last time's rating of that set on this scale, else a hard but not maximal set.
    func effortStart(_ scale: TrainingEffortScale, at focus: Focus) -> Double {
        if let value = lastTime(focus)?.effort?.converted(to: scale)?.value { return value }
        return scale == .rpe ? 8 : 2
    }

    /// Stores the rating of the set the watch asked about and closes the question.
    func rateEffort(_ value: Double) {
        guard var d = draft, let focus = pendingEffort, let scale = effortScale,
              d.exercises.indices.contains(focus.exercise),
              d.exercises[focus.exercise].sets.indices.contains(focus.set) else { pendingEffort = nil; return }
        d.exercises[focus.exercise].sets[focus.set].effort = TrainingEffortRating(scale: scale, value: value)
        touch(&d)
        draft = d
        pendingEffort = nil
        persistNow()
    }

    func skipEffort() { pendingEffort = nil }

    #if DEBUG
    /// Demo screenshots: the question after a set.
    func demoAskEffort(_ focus: Focus) { pendingEffort = focus }
    #endif

    /// What a rest leads into, so it offers the matching button.
    enum RestExit: Equatable { case nextSet, nextExercise, startSuperset, endWorkout }

    /// The exercise of the set just marked done (the cursor stays on it through the rest).
    private var restedExercise: Int? {
        guard let draft, let id = draft.cursor?.exerciseId else { return nil }
        return draft.exercises.firstIndex { $0.id == id }
    }

    var restExit: RestExit {
        guard let draft, let next = position else { return .endWorkout }
        let last = restedExercise
        if last == next.exercise { return .nextSet }
        if let group = draft.exercises[next.exercise].supersetId,
           draft.exercises.firstIndex(where: { $0.supersetId == group }) == next.exercise,
           last.map({ draft.exercises[$0].supersetId != group }) ?? true {
            return .startSuperset
        }
        return .nextExercise
    }

    /// The next set's numbers, when they are worth a look during the rest: another exercise, or another
    /// weight or rep count than the set just done. Nil when the next set holds no numbers yet.
    var nextSetPreview: NativeWorkoutSet? {
        guard let next = position, let upcoming = set(next),
              upcoming.weightKg != nil || upcoming.reps != nil || upcoming.durationS != nil else { return nil }
        guard restExit == .nextSet, let index = restedExercise,
              let done = draft?.exercises[index].sets.last(where: \.isCompleted) else { return upcoming }
        let same = done.weightKg == upcoming.weightKg && done.reps == upcoming.reps
            && done.durationS == upcoming.durationS && done.leftReps == upcoming.leftReps
            && done.rightReps == upcoming.rightReps
        return same ? nil : upcoming
    }

    var completedSetCount: Int { draft?.exercises.reduce(0) { $0 + $1.sets.filter(\.isCompleted).count } ?? 0 }
    var totalSetCount: Int { draft?.exercises.reduce(0) { $0 + $1.sets.count } ?? 0 }

    /// The newest finished performance of this exercise, set by set as the prefill aligns it.
    func lastTime(_ focus: Focus) -> NativeWorkoutSet? {
        guard let draft, draft.exercises.indices.contains(focus.exercise) else { return nil }
        let id = draft.exercises[focus.exercise].exerciseId
        guard let prior = history.sorted(by: { $0.startedAt > $1.startedAt }).lazy
            .compactMap({ $0.exercises.first { $0.exerciseId == id } }).first else { return nil }
        return prior.sets.indices.contains(focus.set) ? prior.sets[focus.set] : prior.sets.last
    }

    func set(_ focus: Focus) -> NativeWorkoutSet? {
        guard let draft, draft.exercises.indices.contains(focus.exercise),
              draft.exercises[focus.exercise].sets.indices.contains(focus.set) else { return nil }
        return draft.exercises[focus.exercise].sets[focus.set]
    }

    // MARK: Values (in the wearer's unit)

    /// The stored value of a field, in what the dial shows; nil when the set holds none.
    func value(_ field: Field, at focus: Focus) -> Double? {
        guard let set = set(focus) else { return nil }
        switch field {
        case .weight:
            return set.weightKg.map { displayWeight($0) }
        case .reps: return set.reps.map(Double.init)
        case .left: return set.leftReps.map(Double.init)
        case .right: return set.rightReps.map(Double.init)
        case .seconds: return set.durationS.map(Double.init)
        case .distance: return set.distanceM
        case .rpe: return set.effort?.scale == .rpe ? set.effort?.value : nil
        }
    }

    /// Where the dial starts for an empty field: last time's number, else a neutral start.
    func startValue(_ field: Field, at focus: Focus) -> Double {
        if let value = value(field, at: focus) { return value }
        let last = lastTime(focus)
        switch field {
        case .weight: return last?.weightKg.map { displayWeight($0) } ?? 0
        case .reps: return Double(last?.reps ?? 8)
        case .left: return Double(last?.leftReps ?? 8)
        case .right: return Double(last?.rightReps ?? 8)
        case .seconds: return Double(last?.durationS ?? 30)
        case .distance: return last?.distanceM ?? 0
        case .rpe: return 8
        }
    }

    func range(_ field: Field) -> ClosedRange<Double> {
        switch field {
        case .weight: return 0...(pounds ? 1_000 : 500)
        case .reps, .left, .right: return 0...100
        case .seconds: return 0...3_600
        case .distance: return 0...10_000
        case .rpe: return 1...10
        }
    }

    func step(_ field: Field) -> Double {
        switch field {
        case .weight: return TrainingWeightDisplay.dialStep(pounds: pounds)
        case .reps, .left, .right: return 1
        case .seconds: return 5
        case .distance: return 10
        case .rpe: return 0.5
        }
    }

    /// Pounds show to the half pound, the precision the phone shows them in.
    private func displayWeight(_ kg: Double) -> Double {
        let value = TrainingWeightDisplay.display(fromKilograms: kg, pounds: pounds)
        return pounds ? (value * 2).rounded() / 2 : value
    }

    /// Writes a dialled value; the open sets riding along with this one follow it, as on the phone.
    func setValue(_ value: Double, for field: Field, at focus: Focus) {
        guard var d = draft else { return }
        switch field {
        case .rpe:
            guard d.exercises.indices.contains(focus.exercise),
                  d.exercises[focus.exercise].sets.indices.contains(focus.set) else { return }
            d.exercises[focus.exercise].sets[focus.set].effort = TrainingEffortRating(scale: .rpe, value: value)
        default:
            NativeWorkoutEngine.editSet(focus.set, ofExercise: focus.exercise, in: &d) { set in
                switch field {
                case .weight: set.weightKg = max(0, TrainingWeightDisplay.kilograms(fromDisplay: value, pounds: pounds))
                case .reps: set.reps = max(0, Int(value.rounded()))
                case .left:
                    set.leftReps = max(0, Int(value.rounded()))
                    set.reps = nil
                case .right:
                    set.rightReps = max(0, Int(value.rounded()))
                    set.reps = nil
                case .seconds: set.durationS = max(0, Int(value.rounded()))
                case .distance: set.distanceM = max(0, value)
                case .rpe: break
                }
            }
        }
        touch(&d)
        draft = d
        if self.focus == nil { self.focus = focus }
        schedulePersist()
    }

    func setSessionRPE(_ value: Double?) {
        sessionRPE = value.map { min(10, max(1, $0)) }
        schedulePersist()
    }

    // MARK: Logging

    /// Completes the shown set and starts the rest the phone would start.
    func completeCurrentSet() {
        guard var d = draft, d.state == .active, let focus = position else { return }
        d.exercises[focus.exercise].sets[focus.set].isCompleted = true
        d.cursor = ActiveExerciseCursor(exerciseId: d.exercises[focus.exercise].id,
                                        setId: d.exercises[focus.exercise].sets.first(where: { !$0.isCompleted })?.id)
        if autoStartRest,
           let timer = NativeWorkoutEngine.restTimer(afterSet: focus.set, ofExercise: focus.exercise, in: d,
                                                     restPauseSeconds: restPauseSeconds, now: Self.nowTs) {
            d.timer = timer
            d.timerPausedByWorkout = nil
        }
        touch(&d)
        draft = d
        self.focus = nil
        doneSets.append(d.exercises[focus.exercise].sets[focus.set].id)
        notice = nil
        pendingEffort = effortScale == nil ? nil : focus
        WKInterfaceDevice.current().play(.success)
        persistNow()
        scheduleRestAlert()
    }

    /// Where the set last marked done is, while it can still be opened again.
    private var lastDone: Focus? {
        guard let draft, let id = doneSets.last else { return nil }
        for (exercise, entry) in draft.exercises.enumerated() {
            if let set = entry.sets.firstIndex(where: { $0.id == id && $0.isCompleted }) {
                return Focus(exercise: exercise, set: set)
            }
        }
        return nil
    }

    var canUndoSet: Bool { lastDone != nil }

    /// Opens the set last marked done again, with its numbers, so a slip on the wrist can be put right.
    func undoLastSet() {
        guard var d = draft, let focus = lastDone else { return }
        d.exercises[focus.exercise].sets[focus.set].isCompleted = false
        d.exercises[focus.exercise].sets[focus.set].effort = nil
        d.cursor = ActiveExerciseCursor(exerciseId: d.exercises[focus.exercise].id,
                                        setId: d.exercises[focus.exercise].sets[focus.set].id)
        d.timer = nil
        d.timerPausedByWorkout = nil
        touch(&d)
        draft = d
        self.focus = focus
        doneSets.removeLast()
        pendingEffort = nil
        WKInterfaceDevice.current().play(.click)
        persistNow()
        scheduleRestAlert()
    }

    func skipRest() {
        guard var d = draft, d.timer != nil else { return }
        d.timer = nil
        d.timerPausedByWorkout = nil
        touch(&d)
        draft = d
        restAlert?.cancel()
        persistNow()
    }

    func adjustRest(by seconds: Int) {
        guard var d = draft, let timer = d.timer else { return }
        d.timer = WorkoutTimerCoordinator.adjust(timer, by: seconds, now: Self.nowTs)
        touch(&d)
        draft = d
        persistNow()
        scheduleRestAlert()
    }

    func select(exercise index: Int) {
        guard var d = draft, d.exercises.indices.contains(index) else { return }
        let exercise = d.exercises[index]
        d.cursor = ActiveExerciseCursor(exerciseId: exercise.id, setId: exercise.sets.first(where: { !$0.isCompleted })?.id)
        focus = exercise.sets.firstIndex(where: { !$0.isCompleted }).map { Focus(exercise: index, set: $0) }
        touch(&d)
        draft = d
        persistNow()
    }

    /// The exercise "Add set" and "Drop set" mean: during a rest the one just trained, even when that was its last
    /// set and the next one is already announced; otherwise the one on the card.
    private var actedExercise: Int? {
        if activeRest != nil, let rested = restedExercise { return rested }
        return position?.exercise ?? currentExerciseIndex
    }

    /// Adds a set, with the numbers of the set before it, to the exercise named or to the one being trained.
    func addSet(toExercise index: Int? = nil) {
        guard var d = draft, let exerciseIndex = index ?? actedExercise,
              d.exercises.indices.contains(exerciseIndex) else { return }
        try? NativeWorkoutEngine.appendSet(to: d.exercises[exerciseIndex].id, in: &d)
        touch(&d)
        draft = d
        focus = d.exercises[exerciseIndex].sets.firstIndex { !$0.isCompleted }
            .map { Focus(exercise: exerciseIndex, set: $0) }
        persistNow()
    }

    /// The last completed working set of the exercise being trained, which a drop set would hang off.
    var dropSetOrigin: NativeWorkoutSet? {
        guard let draft, let index = actedExercise else { return nil }
        return draft.exercises[index].sets.last { $0.isCompleted && $0.phase == .work && $0.parentSetId == nil }
    }

    func addDropSet() {
        guard var d = draft, let origin = dropSetOrigin else { return }
        let index = actedExercise
        try? NativeWorkoutEngine.appendSegment(to: origin.id, intensifier: .dropSet, in: &d)
        touch(&d)
        draft = d
        focus = index.flatMap { exercise in
            d.exercises[exercise].sets.firstIndex { $0.parentSetId == origin.id && !$0.isCompleted }
                .map { Focus(exercise: exercise, set: $0) }
        }
        persistNow()
    }

    /// Ends the shown exercise early: done sets stay, open ones go; the next exercise follows.
    func skipExercise() {
        guard var d = draft, let index = position?.exercise ?? currentExerciseIndex else { return }
        let nextId = d.exercises.indices.first { $0 > index && d.exercises[$0].sets.contains { !$0.isCompleted } }
            .map { d.exercises[$0].id }
        try? NativeWorkoutEngine.skipRemainingSets(of: d.exercises[index].id, in: &d)
        draft = d
        focus = nil
        if let nextId, let next = d.exercises.firstIndex(where: { $0.id == nextId }) {
            select(exercise: next)
        } else {
            persistNow()
        }
    }

    /// Adds an exercise with its last performance, or three open sets of 8 without one.
    func addExercise(_ exercise: TrainingExercise) {
        guard var d = draft else { return }
        let packHistory = WatchLink.shared.trainingPack?.history ?? []
        let newest = (history + packHistory).sorted { $0.startedAt > $1.startedAt }
        let last = newest.lazy.compactMap { $0.exercises.first { $0.exerciseId == exercise.id } }.first?.sets ?? []
        let sets = NativeWorkoutEngine.setsForAddedExercise(lastPerformance: last, unilateral: exercise.isUnilateral,
                                                            workingSets: 3, mode: exercise.mode)
        NativeWorkoutEngine.addExercise(exercise.id, to: &d, sets: sets, definition: exercise)
        if let index = d.exercises.indices.last {
            d.exercises[index].restSeconds = defaultRestSeconds
            d.cursor = ActiveExerciseCursor(exerciseId: d.exercises[index].id, setId: d.exercises[index].sets.first?.id)
            focus = Focus(exercise: index, set: 0)
        }
        definitions[exercise.id] = exercise
        let known = Set(history.map(\.id))
        history += packHistory.filter { w in !known.contains(w.id) && w.exercises.contains { $0.exerciseId == exercise.id } }
        draft = d
        persistNow()
    }

    private var currentExerciseIndex: Int? {
        guard let draft, !draft.exercises.isEmpty else { return nil }
        return draft.cursor.flatMap { cursor in draft.exercises.firstIndex { $0.id == cursor.exerciseId } } ?? 0
    }

    // MARK: Pause, finish, discard

    func togglePause() {
        guard var d = draft else { return }
        let now = Self.nowTs
        if d.state == .active {
            NativeWorkoutEngine.pauseWorkout(&d, now: now)
            restAlert?.cancel()
            WatchWorkoutSession.shared.pause()
        } else {
            NativeWorkoutEngine.resumeWorkout(&d, now: now)
            WatchWorkoutSession.shared.resume()
        }
        touch(&d)
        draft = d
        persistNow()
        scheduleRestAlert()
        if d.state == .active { continueRecording() }
    }

    /// Completes the session, ends the recording under it, and hands the workout to the phone.
    /// `endTs`: when it really ended, for a session found long after its last set.
    func finish(endTs: Int? = nil) {
        guard let d = draft, !isFinishing else { return }
        let end = endTs ?? Self.nowTs
        var closing = d
        if closing.state != .active { NativeWorkoutEngine.resumeWorkout(&closing, now: end) }
        let workout: NativeWorkout
        do {
            var completed = try NativeWorkoutEngine.complete(draft: closing, endTs: end, sessionRPE: sessionRPE)
            completed.physiologyProvider = .appleWatch
            completed.trainingSessionId = closing.trainingSessionId
            completed.lifecycleVersion = closing.lifecycleVersion
            workout = completed
        } catch {
            notice = String(localized: "Complete at least one set before finishing.")
            WKInterfaceDevice.current().play(.failure)
            return
        }
        isFinishing = true
        restAlert?.cancel()
        let deliver: (WatchSessionResult?) -> Void = { [weak self] result in
            guard let self else { return }
            if self.persists {
                WatchLink.shared.sendCompletedWorkout(WatchCompletedWorkout(
                    id: workout.id, start: Date(timeIntervalSince1970: TimeInterval(workout.startedAt)),
                    end: Date(timeIntervalSince1970: TimeInterval(workout.endedAt)),
                    healthKitWorkoutId: result?.healthKitWorkoutId, strength: workout, cardio: nil))
            }
            self.finished = workout
            self.finishedResult = result
            self.draft = nil
            self.focus = nil
            self.isFinishing = false
            self.clearDisk()
        }
        let session = WatchWorkoutSession.shared
        if session.descriptor?.id == d.id, session.phase == .active || session.phase == .paused {
            session.end { result in deliver(result) }
        } else if session.descriptor?.id == d.id, session.whenSaved({ result in deliver(result) }) {
            // The system ended it a moment ago; its numbers follow.
        } else if session.descriptor?.id == d.id, session.phase == .requesting {
            // Still starting: it holds nothing, and left alone it would run on without an owner.
            session.discard()
            deliver(nil)
        } else {
            // Ended by the system in the meantime: its heart rate and energy still belong to this workout.
            let result = session.result?.descriptor.id == d.id ? session.result : nil
            if session.descriptor?.id == d.id { session.reset() }
            deliver(result)
        }
    }

    /// Throws the session away: nothing is saved or sent.
    func discard() {
        guard let d = draft else { return }
        restAlert?.cancel()
        if WatchWorkoutSession.shared.descriptor?.id == d.id { WatchWorkoutSession.shared.discard() }
        draft = nil
        focus = nil
        notice = nil
        clearDisk()
    }

    /// Closes the summary.
    func closeSummary() {
        finished = nil
        finishedResult = nil
        if WatchWorkoutSession.shared.descriptor?.purpose == .strength { WatchWorkoutSession.shared.reset() }
    }

    // MARK: Rest alert

    /// A haptic when the rest is over, and the card returns to the next set.
    /// The rest's end: a strong tap and, with headphones, the next set spoken. Before it, a light tap at
    /// three, two and one seconds left, so the end is felt coming.
    private func scheduleRestAlert() {
        restAlert?.cancel()
        restCountdown.forEach { $0.cancel() }
        restCountdown = []
        guard let timer = activeRest, timer.pausedRemainingSeconds == nil, draft?.state == .active else { return }
        let delay = max(0, timer.endsAtTs - Self.nowTs)
        for left in 1...3 where delay > left {
            let tick = DispatchWorkItem { [weak self] in
                guard let self, self.draft?.timer == timer else { return }
                WKInterfaceDevice.current().play(.click)
            }
            restCountdown.append(tick)
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delay - left), execute: tick)
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self, var d = self.draft, d.timer == timer else { return }
            WKInterfaceDevice.current().play(.notification)
            d.timer = nil
            self.draft = d
            self.persistNow()
            self.speakNextSet()
        }
        restAlert = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delay), execute: item)
    }

    private func speakNextSet() {
        guard let next = position else {
            WatchVoiceCoach.shared.say(WatchVoiceCoach.restOver(next: nil, set: nil, pounds: pounds))
            return
        }
        let weight = value(.weight, at: next) ?? (lastTime(next)?.weightKg).map { pounds ? $0 * 2.204_622_6 : $0 }
        let reps = set(next)?.reps ?? lastTime(next)?.reps
        WatchVoiceCoach.shared.say(WatchVoiceCoach.restOver(next: title(ofExercise: next.exercise),
                                                            set: (weight, reps), pounds: pounds))
    }

    // MARK: Persistence

    private func touch(_ d: inout WorkoutDraft) {
        d.updatedAt = max(d.updatedAt + 1, Self.nowTs)
    }

    private func schedulePersist() {
        guard persists else { return }
        persistItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.persistNow() }
        persistItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: item)
    }

    private func persistNow() {
        guard persists, let draft else { return }
        persistItem?.cancel()
        let stored = Stored(draft: draft, definitions: Array(definitions.values), history: history, pounds: pounds,
                            autoStartRest: autoStartRest, restPauseSeconds: restPauseSeconds,
                            defaultRestSeconds: defaultRestSeconds, sessionRPE: sessionRPE, focus: focus,
                            doneSets: doneSets)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: Self.storeURL, options: .atomic)
    }

    private func clearDisk() {
        guard persists else { return }
        persistItem?.cancel()
        try? FileManager.default.removeItem(at: Self.storeURL)
    }

    private func restore() {
        guard let data = try? Data(contentsOf: Self.storeURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        draft = stored.draft
        definitions = Dictionary(stored.definitions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        history = stored.history
        pounds = stored.pounds
        autoStartRest = stored.autoStartRest
        restPauseSeconds = stored.restPauseSeconds
        defaultRestSeconds = stored.defaultRestSeconds
        sessionRPE = stored.sessionRPE
        focus = stored.focus
        doneSets = stored.doneSets ?? []
        // A rest that ran out while the app was gone is over: no buzz for it now.
        if let timer = draft?.timer, timer.pausedRemainingSeconds == nil, timer.endsAtTs <= Self.nowTs {
            draft?.timer = nil
            draft?.timerPausedByWorkout = nil
        }
        needsRecording = true
        scheduleRestAlert()
        // After `init`, which the shared session object may be waiting for.
        DispatchQueue.main.async { [weak self] in self?.settleForgotten() }
    }

    /// The phone's own rule for a forgotten session (`ActiveSessionController.staleAfterSeconds`).
    private static let forgottenAfterSeconds = 4 * 3_600

    /// A session nobody touched for hours ended with its last change, not now: saved with that end when it holds a
    /// done set, dropped when it holds none.
    private func settleForgotten() {
        guard let draft, !isFinishing else { return }
        let last = max(draft.startedAt, min(draft.updatedAt, Self.nowTs))
        guard Self.nowTs - last > Self.forgottenAfterSeconds else { return }
        needsRecording = false
        if NativeWorkoutEngine.completionValidation(for: draft).canComplete { finish(endTs: last) } else { discard() }
    }

    /// Starts a recording again for a session that came back from disk without one. Only with the app in front:
    /// watchOS starts no workout from the background. A paused session gets its recording when it goes on.
    func continueRecording() {
        guard needsRecording, let draft, draft.state == .active, !isFinishing,
              WKApplication.shared().applicationState == .active else { return }
        needsRecording = false
        let session = WatchWorkoutSession.shared
        session.recoverActiveWorkout { [weak self] in
            guard let self, let current = self.draft, current.id == draft.id, !self.isFinishing, !session.isBusy else { return }
            session.start(Self.descriptor(for: current))
        }
    }

    // MARK: Demo

    #if DEBUG
    /// A model that never touches disk, HealthKit or the phone, for the screenshot screens.
    static func demo(draft: WorkoutDraft, definitions: [TrainingExercise], history: [NativeWorkout],
                     pounds: Bool = false) -> WatchStrengthSessionModel {
        let model = WatchStrengthSessionModel(persists: false)
        model.draft = draft
        model.definitions = Dictionary(definitions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        model.history = history
        model.pounds = pounds
        return model
    }

    static func demoFinished(_ workout: NativeWorkout, definitions: [TrainingExercise]) -> WatchStrengthSessionModel {
        let model = WatchStrengthSessionModel(persists: false)
        model.finished = workout
        model.definitions = Dictionary(definitions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return model
    }
    #endif
}
