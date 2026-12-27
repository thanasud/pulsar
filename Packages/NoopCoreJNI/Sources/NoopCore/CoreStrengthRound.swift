import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// The second strength round for the Android screens (`training.round.*`): what is offered today, the answers, the
/// questions after a session, structure changes, changes that can be taken back, the exercise search, the training max
/// and strength for endurance. The rules are `StrengthRound`'s and the package's; this only carries arguments.
///
/// Analysis migration required: no.
enum CoreStrengthRound {
    static func perform(_ op: String, _ args: [String: Any], store: WhoopStore, reader: StoreReader) async -> String? {
        func string(_ key: String) -> String? { args[key] as? String }
        // A session's id comes as the history spells it (`NativeTrainingProjection.projectedId`) or bare.
        func uuid(_ key: String) -> UUID? {
            string(key).flatMap { UUID(uuidString: $0.replacingOccurrences(of: "noop-native:", with: "")) }
        }
        func int(_ key: String) -> Int? { (args[key] as? NSNumber)?.intValue }
        func ok(_ done: Bool) -> String { done ? #"{"ok":true}"# : #"{"ok":false}"# }
        let today = StoreReader.localDayKey(Date())
        let now = Int(Date().timeIntervalSince1970)

        switch op {
        case "training.round.settings":
            mirrorSettings(args)
            return ok(true)
        case "training.round.cards":
            return CoreRead.json(await StrengthRound.cards(store: store, history: await history(store, reader, args)))
        case "training.round.afterSession":
            guard let id = uuid("workoutId") else { return "null" }
            return CoreRead.json(await StrengthRound.afterSession(store: store, workoutId: id,
                                                                  history: await history(store, reader, args)))
        case "training.round.picture":
            guard let id = uuid("workoutId") else { return "null" }
            let days = TrainingHistoryWindow.allDays
            guard let workout = ((try? await store.nativeWorkouts(from: now - days * 86_400, to: now + 86_400)) ?? [])
                .first(where: { $0.id == id }) else { return "null" }
            let library = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) },
                                     uniquingKeysWith: { a, _ in a })
            return CoreRead.json(StrengthWorkoutPicture(workout: workout, exercises: library,
                                                        showsWeights: args["weights"] as? Bool ?? true))
        case "training.round.changeRows":
            return CoreRead.json(((try? await store.trainingChanges()) ?? []).map(TrainingChangeRow.init))
        case "training.round.owned":
            return CoreRead.json(owned(place: string("place").flatMap(EquipmentProfiles.Place.init(rawValue:))))
        case "training.round.setOwned":
            guard let kind = string("kind"), OwnedWeights.kinds.contains(kind),
                  let weights = args["weightsKg"] as? [NSNumber] else { return ok(false) }
            let place = string("place").flatMap(EquipmentProfiles.Place.init(rawValue:))
            TrainingPreferences.setOwnedWeights(TrainingPreferences.ownedWeights
                .setting(weights.map(\.doubleValue), kind: kind, place: place))
            return CoreRead.json(owned(place: place))
        case "training.round.offers":
            return CoreRead.json(await StrengthRound.offers(store: store, history: await history(store, reader, args)))
        case "training.round.takeDay":
            guard let choice = string("choice").flatMap(StrengthAdjustments.DayChoice.init(rawValue:)) else { return ok(false) }
            StrengthRound.change { $0.take(day: today, choice: choice, offerId: string("offerId")) }
            return ok(true)
        case "training.round.takeDayBack":
            StrengthRound.change { $0.takeBack(day: today) }
            return ok(true)
        case "training.round.ease":
            guard let id = string("exerciseId") else { return ok(false) }
            StrengthRound.change { $0.ease(id, from: today, offerId: string("offerId")) }
            return ok(true)
        case "training.round.stopEasing":
            guard let id = string("exerciseId") else { return ok(false) }
            StrengthRound.change { $0.stopEasing(id) }
            return ok(true)
        case "training.round.acceptDose":
            guard let offer = decode(MuscleDoseOffer.self, args["offer"]) else { return ok(false) }
            StrengthRound.change { $0.accept(offer, today: today) }
            return ok(true)
        case "training.round.resetDose":
            guard let program = uuid("programId"), let muscle = string("muscleId") else { return ok(false) }
            StrengthRound.change { $0.resetDose(programId: program, muscleId: muscle) }
            return ok(true)
        case "training.round.decline":
            guard let id = string("offerId") else { return ok(false) }
            StrengthRound.change { $0.decline(id, today: today) }
            return ok(true)

        case "training.round.questions":
            guard let id = uuid("workoutId") else { return "[]" }
            return CoreRead.json(await StrengthRound.questions(store: store, workoutId: id))
        case "training.round.answerQuestion":
            guard let answer = decode(MuscleSessionFeedback.self, args["answer"]) else { return ok(false) }
            return ok((try? await store.saveMuscleFeedback(answer)) == true)
        case "training.round.structure":
            guard let id = uuid("workoutId") else { return "null" }
            return CoreRead.json(await StrengthRound.structure(store: store, workoutId: id))
        case "training.round.applyStructure":
            guard let id = uuid("workoutId"), let chosen = args["changes"] as? [String],
                  let change = await StrengthRound.applyStructure(store: store, workoutId: id, chosen: Set(chosen))
            else { return ok(false) }
            return CoreRead.json(Applied(ok: true, changeId: change.uuidString))
        case "training.round.changes":
            return CoreRead.json(((try? await store.trainingChanges()) ?? []).filter { $0.undoneAt == nil }.map {
                Undoable(id: $0.id.uuidString, at: $0.at, source: $0.source.rawValue,
                         routineIds: $0.routinesAfter.map(\.id.uuidString), planId: $0.planId)
            })
        case "training.round.undoChange":
            guard let id = uuid("id") else { return ok(false) }
            return ok((try? await store.undoTrainingChange(id: id, now: now)) == true)

        case "training.round.search":
            let library = (try? await store.trainingExercises()) ?? []
            return CoreRead.json(ExerciseSearch.ranked(string("query") ?? "", in: library,
                                                       recent: Set(args["recent"] as? [String] ?? []),
                                                       limit: int("limit") ?? 60).map(\.id))
        case "training.round.trainingMax":
            guard let id = string("exerciseId"),
                  let view = await StrengthRound.trainingMax(store: store, history: await history(store, reader, args),
                                                             exerciseId: id, plan: decode(TrainingMaxPlan.self, args["plan"]))
            else { return "null" }
            return CoreRead.json(TrainingMaxAnswer(
                range: view.range, suggestedKg: view.suggestedKg, state: view.state, sets: view.sets,
                rangeText: view.range.map(StrengthRoundText.range), stateText: view.state.map(StrengthRoundText.waveState),
                setTexts: view.sets.map(StrengthRoundText.planned)))
        case "training.round.progressionWords":
            return CoreRead.json(ProgressionPolicy.allCases.map {
                ChoiceWords(kind: $0.rawValue, title: StrengthRoundText.method($0), line: StrengthRoundText.methodLine($0))
            })
        case "training.round.endurance":
            // Preview, and with "create" the routines saved to the library: `titles` name them, the mobility session last.
            guard let sport = string("sport").flatMap(EnduranceStrength.Sport.init(rawValue:)) else { return "null" }
            let page = await StrengthRound.endurance(store: store, .init(
                sport: sport, phase: string("phase").flatMap(EnduranceStrength.Phase.init(rawValue:)),
                gear: string("gear").flatMap(EnduranceStrength.Gear.init(rawValue:)) ?? .gym,
                mobility: args["mobility"] as? Bool == true, daysToRace: int("daysToRace"),
                titles: args["titles"] as? [String]))
            guard args["create"] as? Bool == true else { return CoreRead.json(page) }
            guard let change = await StrengthRound.createEndurance(store: store, page) else { return ok(false) }
            return CoreRead.json(Applied(ok: true, changeId: change.uuidString))
        case "training.round.enduranceWords":
            return CoreRead.json(EnduranceWords(
                sports: EnduranceStrength.Sport.allCases.map { .init(kind: $0.rawValue, title: StrengthRoundText.sport($0), line: "") },
                gears: EnduranceStrength.Gear.allCases.map { .init(kind: $0.rawValue, title: StrengthRoundText.gear($0), line: "") },
                phases: EnduranceStrength.Phase.allCases.map { .init(kind: $0.rawValue, title: StrengthRoundText.phase($0), line: "") },
                source: StrengthRoundText.enduranceSource))
        case "training.round.circuitWords":
            return CoreRead.json(CircuitPlan.Kind.allCases.map {
                ChoiceWords(kind: $0.rawValue, title: StrengthRoundText.circuit($0), line: StrengthRoundText.circuitLine($0))
            })
        case "training.round.rest":
            // The rest a just-ticked set starts, zero when none is due: Android's timer runs on the page.
            guard let draft = (try? await store.workoutDraft()) ?? nil, let exercise = uuid("exercise"), let set = uuid("set"),
                  let e = draft.exercises.firstIndex(where: { $0.id == exercise }),
                  let i = draft.exercises[e].sets.firstIndex(where: { $0.id == set }) else { return CoreRead.json(Rest(seconds: 0)) }
            let timer = NativeWorkoutEngine.restTimer(afterSet: i, ofExercise: e, in: draft, restPauseSeconds: int("restPauseSeconds") ?? 20,
                                                   rules: TrainingPreferences.restRules, now: now)
            return CoreRead.json(Rest(seconds: timer.map { $0.endsAtTs - $0.startedAtTs } ?? 0))
        case "training.round.clock":
            return CoreRead.json(await clock(store: store, now: int("now") ?? now))
        default:
            return nil
        }
    }

    private struct TrainingMaxAnswer: Encodable {
        let range: OneRepMaxRange?
        let suggestedKg: Double?
        let state: TrainingMaxPlan.State?
        let sets: [RoutineSetPlan]
        let rangeText: String?
        let stateText: String?
        let setTexts: [String]
    }
    private struct ChoiceWords: Encodable { let kind: String; let title: String; let line: String }
    private struct Applied: Encodable { let ok: Bool; let changeId: String }
    private struct Undoable: Encodable {
        let id: String
        let at: Int
        let source: String
        let routineIds: [String]
        let planId: String?
    }
    private struct EnduranceWords: Encodable {
        let sports: [ChoiceWords], gears: [ChoiceWords], phases: [ChoiceWords]
        let source: String
    }

    /// The weights named for a place, one row for every kind that can have a list.
    struct Owned: Encodable {
        struct Row: Encodable { let kind: String; let title: String; let weightsKg: [Double] }
        let rows: [Row]
    }

    static func owned(place: EquipmentProfiles.Place?) -> Owned {
        let weights = TrainingPreferences.ownedWeights
        return Owned(rows: OwnedWeights.kinds.map {
            Owned.Row(kind: $0, title: TrainingDisplayNames.equipment($0),
                      weightsKg: weights.loads(equipmentIds: [$0], place: place) ?? [])
        })
    }

    /// What Android keeps in its own preferences and the core reads from UserDefaults: the unit, the weight steps, the
    /// plates and the training places. Sent before a session starts and before the offers are read, so a session starts
    /// with the wearer's step on Android too. A value named without content is removed, so an older copy cannot outlive
    /// it; a value not named stays.
    static func mirrorSettings(_ args: [String: Any], defaults: UserDefaults = .standard) {
        func set(_ key: String, _ value: Any?) {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        func number(_ key: String) -> Double? { (args[key] as? NSNumber).map(\.doubleValue).flatMap { $0 > 0 ? $0 : nil } }
        func text(_ key: String) -> String? { (args[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        if args.keys.contains("stepKg") { set(TrainingPreferences.weightIncrementKey, number("stepKg")) }
        if args.keys.contains("stepLbKg") { set(TrainingPreferences.imperialWeightIncrementKey, number("stepLbKg")) }
        if args.keys.contains("platesKg") { set(TrainingPreferences.platePairsKey, text("platesKg")) }
        if args.keys.contains("platesLbKg") { set(TrainingPreferences.imperialPlatePairsKey, text("platesLbKg")) }
        if args.keys.contains("weightSteps") { set(TrainingPreferences.weightStepsKey, text("weightSteps")) }
        if args.keys.contains("weightStepsImperial") {
            set(TrainingPreferences.imperialWeightStepsKey, text("weightStepsImperial"))
        }
        if args.keys.contains("profiles") { set(EquipmentProfiles.settingsKey, text("profiles")) }
        // The core holds the unit itself (`CorePrefs`); Android's copy only fills it in.
        if let unit = text("unit") { defaults.set(unit, forKey: TrainingPreferences.weightUnitKey) }
        if let system = text("system") { defaults.set(system, forKey: UnitPrefs.systemKey) }
    }

    /// What the running clocks read: each circuit of the draft, the timer, and the repetition a held set is at. The
    /// draft's timer keeps every start, so the reading survives the app being closed.
    struct Clock: Encodable {
        struct Circuit: Encodable {
            let groupId: String
            let run: CircuitRun
            let moment: CircuitMoment?
            /// The kind, the plan and the result in words, as on the iPhone.
            let title: String
            let line: String
            let result: String?
        }
        let circuits: [Circuit]
        let timerRemaining: Int?
        let timerOver: Int?
        let hold: RepetitionHold.Moment?
        let holdText: String?
        /// The set a running timed set belongs to, nil without one.
        let timedSetId: String?
        /// When that set's time is up, nil without one or while it is paused: what a notification is set to.
        let timedEndsAtTs: Int?
        let rules: RestTimerRules
    }

    private struct Rest: Encodable { let seconds: Int }

    static func clock(store: WhoopStore, now: Int) async -> Clock? {
        guard let draft = (try? await store.workoutDraft()) ?? nil else { return nil }
        let rules = TrainingPreferences.restRules
        let circuits = (draft.circuits ?? []).map { run in
            Clock.Circuit(groupId: run.plan.groupId.uuidString, run: run, moment: CircuitClock.moment(
                run, stations: draft.exercises.filter { $0.supersetId == run.plan.groupId }.count,
                pauses: draft.pauseIntervals ?? [], now: now), title: StrengthRoundText.circuit(run.plan.kind),
                line: StrengthRoundText.circuitPlan(run.plan), result: StrengthRoundText.circuitResult(run))
        }
        let reading = draft.timer.map { rules.reading($0, now: now) }
        var hold: RepetitionHold.Moment?
        if let timer = draft.timer, timer.kind == .timedSet,
           let set = draft.exercises.first(where: { $0.id == timer.exerciseId })?.sets.first(where: { $0.id == timer.setId }),
           let holdS = set.holdPerRepS, let reps = ProgressionReference.reps(of: set) {
            hold = RepetitionHold(reps: reps, holdS: holdS).moment(elapsed: NativeWorkoutEngine.timedSeconds(timer, now: now))
        }
        let timed = draft.timer.flatMap { $0.kind == .timedSet ? $0 : nil }
        return Clock(circuits: circuits, timerRemaining: reading?.remaining, timerOver: reading?.over, hold: hold,
                     holdText: hold.map(StrengthRoundText.hold),
                     timedSetId: timed?.setId?.uuidString,
                     timedEndsAtTs: timed.flatMap { $0.pausedRemainingSeconds == nil ? $0.endsAtTs : nil }, rules: rules)
    }

    private static func history(_ store: WhoopStore, _ reader: StoreReader, _ args: [String: Any]) async -> ResolvedStrengthHistory {
        let now = Int(Date().timeIntervalSince1970), days = TrainingHistoryWindow.allDays
        return await StrengthHistoryReader.read(store: store, days: days) {
            await TrainingSessionResolver.read(reader: reader, from: now - days * 86_400, to: now + 86_400,
                                               dismissedDetectedSpans: args["dismissedWorkouts"] as? [String] ?? [])
        }
    }

    /// `value` as `T`: an object or its JSON text.
    static func decode<T: Decodable>(_ type: T.Type, _ value: Any?) -> T? {
        let data = (value as? String).map { Data($0.utf8) }
            ?? (value as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        return data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

extension CoreTraining {
    /// The draft changes of the second strength round for `training.changeDraft`: timed sets, supersets of any members,
    /// circuits and the hold per repetition. False when `args` names none of them or the engine refused it.
    static func changeStrengthRound(_ draft: inout WorkoutDraft, args: [String: Any],
                                    now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        func uuid(_ key: String) -> UUID? { (args[key] as? String).flatMap(UUID.init(uuidString:)) }
        func int(_ key: String) -> Int? { (args[key] as? NSNumber)?.intValue }
        do {
            switch args["change"] as? String {
            case "startTimedSet":
                guard let exercise = uuid("exercise"), let set = uuid("set") else { return false }
                return try NativeWorkoutEngine.startTimedSet(set, ofExercise: exercise, in: &draft, now: now)
            case "finishTimedSet":
                // The set is ticked off with the time it was held; the rest runs on the page.
                guard let place = NativeWorkoutEngine.finishTimedSet(in: &draft, now: now) else { return false }
                draft.exercises[place.exercise].sets[place.set].isCompleted = true
            case "holdPerRep":
                // One named set, or every open working set of the exercise, as the iPhone's sheet sets it.
                guard let exercise = uuid("exercise"), let e = draft.exercises.firstIndex(where: { $0.id == exercise })
                else { return false }
                let only = uuid("set"), hold = int("seconds").flatMap { $0 > 0 ? min(60, $0) : nil }
                let places = draft.exercises[e].sets.indices.filter { at in
                    let set = draft.exercises[e].sets[at]
                    return only.map { $0 == set.id } ?? (set.phase == .work && !set.isCompleted)
                }
                guard !places.isEmpty else { return false }
                for at in places { draft.exercises[e].sets[at].holdPerRepS = hold }
            case "formSuperset":
                let members = (args["exercises"] as? [String] ?? []).compactMap(UUID.init(uuidString:))
                try NativeWorkoutEngine.formSuperset(members, in: &draft)
            case "setCircuit":
                guard let plan = CoreStrengthRound.decode(CircuitPlan.self, args["circuit"]) else { return false }
                try NativeWorkoutEngine.setCircuit(plan, in: &draft)
            case "removeCircuit":
                guard let group = uuid("group") else { return false }
                NativeWorkoutEngine.removeCircuit(of: group, in: &draft)
            case "startCircuit":
                guard let group = uuid("group") else { return false }
                try NativeWorkoutEngine.startCircuit(group, in: &draft, now: now)
            case "logRound":
                guard let group = uuid("group") else { return false }
                try NativeWorkoutEngine.logCircuitRound(group, in: &draft, now: now)
            case "undoRound":
                guard let group = uuid("group") else { return false }
                try NativeWorkoutEngine.undoCircuitRound(group, in: &draft)
            case "finishCircuit":
                guard let group = uuid("group") else { return false }
                try NativeWorkoutEngine.finishCircuit(group, extraReps: int("extraReps"), in: &draft, now: now)
            default:
                return false
            }
            return true
        } catch {
            return false
        }
    }
}
