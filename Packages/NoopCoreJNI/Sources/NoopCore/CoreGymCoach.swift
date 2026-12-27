import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// Coaching in the gym for Android's strength session (W2-1, `GymCoach`): the one next-weight offer after a set (W3-C:
/// the logged reserve's first, else the history's), the lighter day at the start and the ready cue between sets, read
/// and worded by the same shared code the iPhone uses (`GymCoachReads`, `GymCoachText`). Kotlin passes what only it knows (live heart rate, the weight unit and step it
/// shows, the score name) and draws the answer.
public enum CoreGymCoach {
    /// The history before a session does not change while it runs, so it is read once per draft.
    nonisolated(unsafe) private static var cache: (draft: UUID, exercises: [TrainingExercise],
                                                   performance: TrainingPerformanceHistory)?
    private static let lock = NSLock()

    static func context(store: WhoopStore, reader: StoreReader, draft: WorkoutDraft, dismissed: [String]) async
        -> (exercises: [TrainingExercise], performance: TrainingPerformanceHistory) {
        if let cached = cached(draft.id) { return cached }
        let exercises = (try? await store.trainingExercises()) ?? []
        let now = Int(Date().timeIntervalSince1970), days = TrainingHistoryWindow.allDays
        let workouts = (try? await store.nativeWorkouts(from: now - days * 86_400, to: now + 86_400)) ?? []
        let history = await StrengthHistoryReader.read(store: store, days: days) {
            await TrainingSessionResolver.read(reader: reader, from: now - days * 86_400, to: now + 86_400,
                                               dismissedDetectedSpans: dismissed)
        }
        let performance = TrainingPerformanceHistory(native: workouts, resolved: history, exercises: exercises)
        keep(draft.id, exercises, performance)
        return (exercises, performance)
    }

    private static func cached(_ draft: UUID) -> (exercises: [TrainingExercise], performance: TrainingPerformanceHistory)? {
        lock.lock()
        defer { lock.unlock() }
        guard let cache, cache.draft == draft else { return nil }
        return (cache.exercises, cache.performance)
    }

    private static func keep(_ draft: UUID, _ exercises: [TrainingExercise], _ performance: TrainingPerformanceHistory) {
        lock.lock()
        defer { lock.unlock() }
        cache = (draft, exercises, performance)
    }

    /// What Android stores for the weight step, handed over as stored so the core resolves it by the iPhone's rule
    /// (`TrainingPreferences.resolveWeightUnit`, then `weightStep(for:unit:configuredKg:platePairs:steps:)`): the
    /// Training unit choice (nil when unset), the app's unit system, the step and the plate list kept per unit, and the
    /// per-kind steps when any were set.
    struct StepPrefs {
        var unit: String?
        var system: String?
        var stepKg: Double?
        var stepLbKg: Double?
        var platesKg: String?
        var platesLbKg: String?
        var steps: WeightSteps?
        var imperialSteps: WeightSteps?

        static func from(_ args: [String: Any]) -> StepPrefs {
            func number(_ key: String) -> Double? { (args[key] as? NSNumber)?.doubleValue }
            func text(_ key: String) -> String? { (args[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            return StepPrefs(unit: text("unit"), system: text("system"), stepKg: number("stepKg"),
                             stepLbKg: number("stepLbKg"), platesKg: text("platesKg"), platesLbKg: text("platesLbKg"),
                             steps: WeightSteps.decode(text("weightSteps")),
                             imperialSteps: WeightSteps.decode(text("weightStepsImperial")))
        }

        var resolvedUnit: TrainingWeightUnit {
            TrainingPreferences.resolveWeightUnit(storedRaw: unit ?? "", systemRaw: system ?? "")
        }

        func step(for equipmentIds: [String]) -> Double {
            let pounds = resolvedUnit == .pounds
            return TrainingPreferences.weightStep(for: equipmentIds, unit: resolvedUnit,
                                                  configuredKg: pounds ? stepLbKg : stepKg,
                                                  platePairs: pounds ? platesLbKg : platesKg,
                                                  steps: pounds ? imperialSteps : steps)
        }
    }

    /// The one offer for the next set (`GymCoach.nextSet`), worded as the iPhone words it. `source` is `reserve` (from
    /// the logged reserve; no basis line) or `history` (the gym coach's rule of thumb, with what it rests on).
    struct Hint: Encodable {
        let exercise: String, set: String, weightKg: Double, move: String, source: String
        let title: String, reason: String, basis: String?
    }

    /// The offer after a logged set, or nil: the logged reserve's offer first, then, while the dial lets the gym coach
    /// speak, the one from this exercise's history. The step comes from `prefs` by the iPhone's rule, for the
    /// equipment the logger's − / + step reads (the session's snapshot, else the exercise's own).
    static func afterSet(store: WhoopStore, reader: StoreReader, exercise: String, set: String, prefs: StepPrefs,
                         dismissed: [String]) async -> Hint? {
        guard let draft = (try? await store.workoutDraft()) ?? nil,
              let e = draft.exercises.firstIndex(where: { $0.id.uuidString == exercise }),
              let s = draft.exercises[e].sets.firstIndex(where: { $0.id.uuidString == set }) else { return nil }
        let may = await ConversationLedger.Book(store: store).gymCoachMayCoach()
        let exercises: [TrainingExercise], performance: TrainingPerformanceHistory?
        if may {
            (exercises, performance) = await context(store: store, reader: reader, draft: draft, dismissed: dismissed)
        } else {
            // The dial keeps the history quiet; the reserve's offer needs only the exercise's equipment for its step.
            exercises = (try? await store.trainingExercises()) ?? []
            performance = nil
        }
        let definition = exercises.first { $0.id == draft.exercises[e].exerciseId }
        let step = prefs.step(for: GymCoachReads.equipmentIds(draft.exercises[e], definition: definition))
        guard let next = GymCoachReads.nextSet(draft: draft, exerciseIndex: e, setIndex: s, performance: performance,
                                               definition: definition, stepKg: step) else { return nil }
        let u = prefs.resolvedUnit
        return Hint(exercise: exercise, set: draft.exercises[e].sets[next.setIndex].id.uuidString,
                    weightKg: next.weightKg, move: next.move.rawValue, source: next.hint == nil ? "reserve" : "history",
                    title: GymCoachText.nextSetTitle(next, unit: u), reason: GymCoachText.nextSetReason(next, unit: u),
                    basis: GymCoachText.nextSetBasis(next))
    }

    /// Takes an offer (`GymCoach.accept`): the history's offer also moves the open sets that rode along with that set,
    /// the reserve's offer changes that set only, as on the iPhone. The saved draft.
    static func acceptWeight(store: WhoopStore, exercise: String, set: String, weightKg: Double,
                             source: String) async -> WorkoutDraft? {
        guard var draft = (try? await store.workoutDraft()) ?? nil else { return nil }
        guard let e = draft.exercises.firstIndex(where: { $0.id.uuidString == exercise }),
              let s = draft.exercises[e].sets.firstIndex(where: { $0.id.uuidString == set }) else { return draft }
        let next: GymCoach.NextSet
        if source == "reserve" {
            next = GymCoach.NextSet(setIndex: s, weightKg: weightKg, move: .keep, source: .reserve)
        } else {
            let hint = GymCoach.WeightHint(setIndex: s, weightKg: weightKg, move: .keep, reason: .shortToday,
                                           referenceKg: weightKg, targetReps: 1, pastSessions: 0)
            next = GymCoach.NextSet(setIndex: s, weightKg: weightKg, move: .keep, source: .history(hint))
        }
        GymCoach.accept(next, exerciseIndex: e, setIndex: s, in: &draft)
        draft.updatedAt = Int(Date().timeIntervalSince1970)
        guard (try? await store.saveWorkoutDraft(draft)) != nil else { return nil }
        return draft
    }

    struct Lighter: Encodable {
        let sessionStart: Int
        let title: String, reason: String, proposal: String, basis: String
    }

    /// The lighter-day card at the start, asked of the conversation ledger like every card the app shows by itself.
    static func lighterDay(store: WhoopStore, reader: StoreReader, chargeName: String, dismissed: [String]) async
        -> Lighter? {
        guard let draft = (try? await store.workoutDraft()) ?? nil else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        let today = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(now)))
        let (exercises, performance) = await context(store: store, reader: reader, draft: draft, dismissed: dismissed)
        let row = await CoreRead.dailyRows(from: today, to: today, reader: reader).first { $0.day == today }
        guard let day = GymCoachReads.lighterDay(draft: draft, exercises: exercises, performance: performance,
                                                 today: row, now: now),
              await ConversationLedger.Book(store: store).askLighterDay(sessionStart: draft.startedAt, today: today,
                                                                        now: now) else { return nil }
        return Lighter(sessionStart: draft.startedAt, title: GymCoachText.lighterTitle,
                       reason: GymCoachText.lighterReason(day, chargeName: chargeName),
                       proposal: GymCoachText.lighterProposal(day), basis: GymCoachText.lighterBasis)
    }

    /// The answer to the card: taken, the draft gets fewer sets, a lighter weight or both (`choice`, fewer sets without
    /// one); either way the card does not come back. The draft.
    static func answerLighterDay(store: WhoopStore, took: Bool, choice: StrengthAdjustments.DayChoice = .fewerSets) async
        -> WorkoutDraft? {
        guard var draft = (try? await store.workoutDraft()) ?? nil else { return nil }
        await ConversationLedger.Book(store: store).answerLighterDay(sessionStart: draft.startedAt, took: took)
        guard took else { return draft }
        let kit = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0.equipmentIds) },
                             uniquingKeysWith: { a, _ in a })
        StrengthRound.takeLighterDay(&draft, choice: choice) { kit[$0.exerciseId] ?? [] }
        draft.updatedAt = Int(Date().timeIntervalSince1970)
        guard (try? await store.saveWorkoutDraft(draft)) != nil else { return nil }
        return draft
    }

    struct State: Encodable { let mayCoach: Bool; let floor: Int? }

    /// Whether the hints may show and the session's own low heart-rate level from its stored readings so far.
    /// Kotlin asks every half minute, about as often as the strap flushes.
    static func state(store: WhoopStore, reader: StoreReader, liveBpm: [Int]) async -> State {
        let may = await ConversationLedger.Book(store: store).gymCoachMayCoach()
        guard may, let draft = (try? await store.workoutDraft()) ?? nil else { return State(mayCoach: may, floor: nil) }
        let now = Int(Date().timeIntervalSince1970)
        let stored = await reader.hrSamples(from: draft.startedAt, to: now, limit: 20_000).map(\.bpm)
        return State(mayCoach: true, floor: GymCoach.sessionFloor(stored + liveBpm))
    }

    struct Cue: Encodable { let state: String; let word: String?; let line: String?; let basis: String? }

    /// The ready cue for the running rest from Kotlin's live readings (`[[ts, bpm], ...]`).
    static func restCue(samples raw: [[Int]], restStartedAt: Int, now: Int, floor: Int?) -> Cue {
        let samples = raw.compactMap { $0.count == 2 ? GymCoach.HeartSample(ts: $0[0], bpm: $0[1]) : nil }
        let cue = GymCoach.restCue(samples: samples, restStartedAt: restStartedAt, now: now, floor: floor)
        return Cue(state: cue.state.rawValue, word: cue.state == .ready ? GymCoachText.ready : nil,
                   line: GymCoachText.restLine(cue), basis: cue.state == .none ? nil : GymCoachText.restBasis)
    }

    static func perform(_ op: String, _ args: [String: Any], store: WhoopStore, reader: StoreReader) async -> String? {
        let dismissed = args["dismissedWorkouts"] as? [String] ?? []
        switch op {
        case "training.coach.afterSet":
            return CoreRead.json(await afterSet(store: store, reader: reader, exercise: args["exercise"] as? String ?? "",
                                                set: args["set"] as? String ?? "", prefs: StepPrefs.from(args),
                                                dismissed: dismissed))
        case "training.coach.acceptWeight":
            return CoreRead.json(await acceptWeight(store: store, exercise: args["exercise"] as? String ?? "",
                                                    set: args["set"] as? String ?? "",
                                                    weightKg: (args["weightKg"] as? NSNumber)?.doubleValue ?? 0,
                                                    source: args["source"] as? String ?? "history"))
        case "training.coach.lighterDay":
            return CoreRead.json(await lighterDay(store: store, reader: reader,
                                                  chargeName: args["chargeName"] as? String ?? "Charge",
                                                  dismissed: dismissed))
        case "training.coach.answerLighterDay":
            return CoreRead.json(await answerLighterDay(
                store: store, took: (args["took"] as? Bool) == true,
                choice: (args["choice"] as? String).flatMap(StrengthAdjustments.DayChoice.init(rawValue:)) ?? .fewerSets))
        case "training.coach.state":
            let live = (args["liveBpm"] as? [NSNumber])?.map(\.intValue) ?? []
            return CoreRead.json(await state(store: store, reader: reader, liveBpm: live))
        case "training.coach.restCue":
            let samples = (args["samples"] as? [[NSNumber]])?.map { $0.map(\.intValue) } ?? []
            let floor = (args["floor"] as? NSNumber)?.intValue
            return CoreRead.json(restCue(samples: samples, restStartedAt: (args["restStartedAt"] as? NSNumber)?.intValue ?? 0,
                                         now: (args["now"] as? NSNumber)?.intValue ?? Int(Date().timeIntervalSince1970),
                                         floor: floor))
        default:
            return nil
        }
    }
}
