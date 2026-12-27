import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// Training plans for Android: the plans a wearer holds, what each one amounts to, the ready-made
/// ones, the builder, and a session kept as a routine.
///
/// Everything here is a thin shell over `StrandTraining` and the store. Kotlin asks and draws; the
/// deciding, the counting and the rules all stay in the core, so both platforms answer from the same
/// code rather than from two implementations that drift.
public enum CorePlans {

    // MARK: - What Kotlin reads

    public struct Routine: Encodable {
        public var id: String
        public var title: String
        public var exerciseCount: Int
        public var minutes: Int
        /// ISO weekdays, Monday 1.
        public var weekdays: [Int]
    }

    public struct Block: Encodable {
        public var weeks: Int
        public var progression: String
        public var deloadInFinalWeek: Bool
        public var deloadEveryWeeks: Int?
        public var deloadFactor: Double
        /// Nil while the plan is resting: a plan nobody follows has no week to report.
        public var week: Int?
        public var isDeload: Bool
        public var isFinished: Bool
        /// The wearer's experience a rising block reads, nil when its sets do not rise (`VolumeRampPlan`).
        public var risingSets: String?
    }

    public struct Plan: Encodable {
        public var id: String
        public var title: String
        public var kind: String
        public var notes: String?
        public var isActive: Bool
        public var sessionsPerWeek: Int?
        public var cardioMinutesPerWeek: Int?
        public var originKind: String
        public var originName: String?
        public var originAttribution: String?
        public var block: Block?
        public var routines: [Routine]
        /// Weekday (ISO, Monday 1) to the routine ids planned on it.
        public var days: [String: [String]]
        /// The goal with its urgency and the if-then plan (Q46), in words; nil when the plan has none.
        public var goalLine: String? = nil
        public var ifThenLine: String? = nil
        /// Last week in two sentences (Q46), for a followed plan that existed then.
        public var weekReview: [String]? = nil
        /// "lighter week" and its sentence while this week's sessions are eased (the block's lighter week or one the
        /// wearer took), from the funnel the sessions are prescribed by; nil otherwise.
        public var lighterWeek: String? = nil
        /// True for the programme that holds a Studio plan's strength routines (`StudioPlanSync.isCarrier`): the
        /// Studio card shows those, so the strength card leaves this one out.
        public var isStudioCarrier: Bool = false
        /// True for the unnamed plan every store starts with while it holds nothing (`isUntouchedHolder`): no plan.
        public var isUntouchedHolder: Bool = false
        public var lighterWeekDetail: String? = nil
    }

    /// The choices of the builder's goal, cue and place, in words, so Android lists what the iPhone lists.
    public struct IntentChoices: Encodable {
        public var goalTitle: String, whenTitle: String, note: String
        public var goals: [[String]], cues: [[String]], places: [[String]]
    }

    /// `plans.experienceSuggestion`: the builder's experience preset from the strength log (Q16) and its reason.
    public struct ExperienceHint: Encodable { public var experience: String; public var line: String }

    public static func experienceSuggestion(store: WhoopStore, reader: StoreReader, today: String) async -> ExperienceHint? {
        let now = Int(Date().timeIntervalSince1970)
        let fusion = await TrainingSessionResolver.read(reader: reader, from: now - 3 * 366 * 86_400, to: now + 86_400,
                                                        dismissedDetectedSpans: [])
        let history = await StrengthHistoryReader.read(store: store, days: 3 * 366, now: now) { fusion }
        return ExperienceCheck.suggest(sessionDays: history.sessionDays, today: today).map {
            ExperienceHint(experience: $0.experience.rawValue, line: ExperienceCheckText.line($0))
        }
    }

    public static func intentChoices() -> IntentChoices {
        IntentChoices(goalTitle: PlanIntentText.goalTitle, whenTitle: PlanIntentText.whenTitle,
                      note: PlanIntentText.ifThenNote,
                      goals: PlanIntent.Goal.allCases.map { [$0.rawValue, PlanIntentText.goal($0),
                                                             PlanIntent.emphasis(for: $0).rawValue] },
                      cues: PlanIntent.Cue.allCases.map { [$0.rawValue, PlanIntentText.cue($0)] },
                      places: PlanIntent.Place.allCases.map { [$0.rawValue, PlanIntentText.place($0)] })
    }

    public struct Finding: Encodable {
        public var kind: String
        public var region: String?
        public var weeklySets: Double?
        public var usualWeeklySets: Double?
        public var firstWeekday: Int?
        public var secondWeekday: Int?
        public var routineId: String?
        public var minutes: Int?
        public var askedMinutes: Int?
    }

    public struct Review: Encodable {
        public var setsByRegion: [String: Double]
        public var minutesByRoutine: [String: Int]
        public var sessionsPerWeek: Int
        public var findings: [Finding]
    }

    public struct Template: Encodable {
        public var id: String
        public var title: String
        public var summary: String
        public var daysPerWeek: Int
        public var requiredEquipment: [String]
        public var sourceName: String?
        public var sourceAttribution: String?
    }

    public struct BlockRun: Encodable {
        public var id: String
        public var startedOn: String
        public var endedOn: String?
        public var outcome: String
        public var plannedSessions: Int?
        public var doneSessions: Int
        public var daysTrained: Int
        public var workSets: Int
        public var loadKg: Double
        public var unpricedWorkSets: Int
        /// How this run compared with the one before it, when there was one.
        public var deltaWorkSets: Int?
        public var deltaLoadKg: Double?
        /// The strength half of the report (Q27), the iPhone's `BlockStrengthText.readout`.
        var strength: BlockStrengthText.Readout?
    }

    public struct Snapshot: Encodable {
        public var plans: [Plan]
        public var templates: [Template]
    }

    /// A plan the builder has produced but nobody has saved, with what it amounts to.
    public struct Preview: Encodable {
        public var title: String
        public var routines: [PreviewRoutine]
        public var review: Review
        /// The weekly hard-set range for the plan's experience (`VolumeTargets`, Q21, Q22) and the sentence
        /// naming it, when the builder knows the experience.
        public var volumeRange: [Int]? = nil
        /// The same band for each body region (`VolumeTargets.range(_:region:)`), by the region's raw value.
        public var regionRanges: [String: [Int]]? = nil
        public var volumeNote: String? = nil
        /// The safety layer's lines above the plan (`PlanNote` raw values); "stopped" comes with no routines.
        public var notes: [String] = []
        /// The plan's id once `save` wrote it, nil for a preview.
        public var savedId: String? = nil
        /// The day of every session of the split, in its order (`PlanBuilder.weekShape`), sessions left off the board
        /// for want of exercises included: what a moved session is passed back as (`weekdays`). Empty when the plan
        /// keeps its shape.
        public var sessionWeekdays: [Int] = []
    }

    /// `plans.reopen`: the answers a saved plan opens the board with (`PlanBoardMemory.request`). The spared parts
    /// are not here: they come from body care, which Android already holds.
    public struct Reopened: Encodable {
        public var planId: String
        public var title: String
        /// False for a plan the board can only swap exercises in: a ready-made programme, one written by hand, an
        /// import. Changing its days makes it the wearer's own plan, which the board says first.
        public var rebuilds: Bool
        public var daysPerWeek: Int
        public var minutes: Int
        public var experience: String
        public var emphasis: String
        public var weightStepKg: Double
        public var focus: [String]
        public var pins: [[String: String]]
        public var templateId: String?
        public var goal: String?
        public var place: String?
        public var cue: String?
        public var dueDay: String?
        public var important: Bool
        public var blockWeeks: Int?
        public var coachMessage: String?
        /// The weekdays the wearer moved sessions to (Monday 1), in session order, or nil.
        public var weekdays: [Int]?
    }

    /// `plans.lighterWeek`: the "Lighter week?" card for the plan being followed (`LighterWeekReading`), or nil.
    public struct LighterWeek: Encodable {
        public var planId: String
        public var lifts: [String]
        /// The lifts' names in the wearer's library, for the card's sentence.
        public var names: [String]
        public var throughDay: String
    }

    public static func lighterWeek(store: WhoopStore, reader: StoreReader, today: String,
                                   dietPlanJSON: String?) async -> LighterWeek? {
        let programs = (try? await store.trainingPrograms()) ?? []
        guard let program = programs.first(where: { $0.isActive && $0.kind == .strength }) else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        let fusion = await TrainingSessionResolver.read(reader: reader, from: now - 120 * 86_400, to: now + 86_400,
                                                        dismissedDetectedSpans: [])
        let history = await StrengthHistoryReader.read(store: store, days: 120, now: now) { fusion }
        let routines = (try? await store.trainingRoutines(programId: program.id)) ?? []
        let library = (try? await store.trainingExercises()) ?? []
        guard let offer = LighterWeekReading.offer(program: program, routines: routines, library: library,
                                                   workouts: history.workouts, templates: history.templates,
                                                   dietPlanJSON: dietPlanJSON, today: today,
                                                   tzOffsetSeconds: TimeZone.current.secondsFromGMT()) else { return nil }
        let byId = Dictionary(library.map { ($0.id, ExerciseTitles.title($0)) }, uniquingKeysWith: { a, _ in a })
        return LighterWeek(planId: program.id.uuidString, lifts: offer.lifts,
                           names: offer.lifts.map { byId[$0] ?? $0 }, throughDay: offer.throughDay)
    }

    public static func answerLighterWeek(store: WhoopStore, id: String, throughDay: String, take: Bool,
                                         today: String) async -> Bool {
        guard let uuid = UUID(uuidString: id),
              let program = (try? await store.trainingPrograms())?.first(where: { $0.id == uuid }) else { return false }
        var changed = LighterWeekReading.answered(program, throughDay: throughDay, take: take, today: today)
        changed.updatedAt = Int(Date().timeIntervalSince1970)
        return (try? await store.upsertTrainingProgram(changed)) != nil
    }

    /// `plans.testWeek`: the "Did the weights fit?" card of the plan being followed (`TestWeekCheck`).
    public struct TestWeek: Encodable {
        public var planId: String
        public var suggestions: [TestWeekSuggestion]
    }

    public struct TestWeekSuggestion: Encodable {
        public var entryId: String
        public var exerciseId: String
        public var name: String
        public var loggedKg: Double
        public var suggestedKg: Double
    }

    static func testWeekInputs(store: WhoopStore, today: String, planId: String?) async
        -> (program: TrainingProgram, routines: [TrainingRoutine], workouts: [NativeWorkout])? {
        let programs = (try? await store.trainingPrograms()) ?? []
        let program = planId.flatMap(UUID.init(uuidString:)).flatMap { id in programs.first { $0.id == id } }
            ?? programs.first { $0.isActive && $0.kind == .strength }
        guard let program else { return nil }
        let routines = (try? await store.trainingRoutines(programId: program.id)) ?? []
        let workouts = (try? await store.nativeWorkouts(from: program.createdAt - 86_400,
                                                        to: Int(Date().timeIntervalSince1970) + 86_400)) ?? []
        return (program, routines, workouts)
    }

    public static func testWeek(store: WhoopStore, today: String, weightStepKg: Double) async -> TestWeek? {
        guard let inputs = await testWeekInputs(store: store, today: today, planId: nil) else { return nil }
        let found = TestWeekCheck.suggestions(program: inputs.program, routines: inputs.routines,
                                              workouts: inputs.workouts, today: today, weightStepKg: weightStepKg)
        guard !found.isEmpty else { return nil }
        let names = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, ExerciseTitles.title($0)) },
                               uniquingKeysWith: { a, _ in a })
        return TestWeek(planId: inputs.program.id.uuidString, suggestions: found.map {
            TestWeekSuggestion(entryId: $0.entryId.uuidString, exerciseId: $0.exerciseId,
                               name: names[$0.exerciseId] ?? $0.exerciseId, loggedKg: $0.loggedKg,
                               suggestedKg: $0.suggestedKg)
        })
    }

    /// Takes the suggestions named in `take` (entry ids, possibly none) and closes the card.
    public static func answerTestWeek(store: WhoopStore, id: String, take: [String], today: String,
                                      weightStepKg: Double) async -> Bool {
        guard let inputs = await testWeekInputs(store: store, today: today, planId: id) else { return false }
        let now = Int(Date().timeIntervalSince1970)
        let found = TestWeekCheck.suggestions(program: inputs.program, routines: inputs.routines,
                                              workouts: inputs.workouts, today: today, weightStepKg: weightStepKg)
        let chosen = Set(take)
        let routines = TestWeekCheck.taking(found.filter { chosen.contains($0.entryId.uuidString) },
                                            in: inputs.routines, now: now)
        var program = inputs.program
        program.targets.testWeekAnswered = true
        program.updatedAt = now
        return (try? await store.replaceTrainingPlan(program, routines: routines)) != nil
    }

    /// `plans.lastTimes`: the board's "last time" for each exercise asked about (L4), read once per board rather
    /// than on every lever: exercise id to the top working set of its newest performance.
    public struct LastTime: Encodable {
        public var weightKg: Double?
        public var reps: Int?
        public var durationS: Int?
    }

    public static func lastTimes(reader: StoreReader, exerciseIds: [String], dismissedWorkouts: [String],
                                 now: Int = Int(Date().timeIntervalSince1970)) async -> [String: LastTime] {
        guard !exerciseIds.isEmpty, let exercises = try? await reader.store.trainingExercises() else { return [:] }
        let from = now - TrainingHistoryWindow.allDays * 86_400
        async let native = StrengthHistoryReader.pagedNativeWorkouts(store: reader.store, from: from, to: now + 86_400)
        let history = await StrengthHistoryReader.read(store: reader.store, days: TrainingHistoryWindow.allDays,
                                                       now: now) {
            await TrainingSessionResolver.read(reader: reader, from: from, to: now + 86_400,
                                               dismissedDetectedSpans: dismissedWorkouts)
        }
        let performance = await TrainingPerformanceHistory(native: native, resolved: history, exercises: exercises)
        var out: [String: LastTime] = [:]
        for id in Set(exerciseIds) {
            guard let set = performance.lastTime(for: id) else { continue }
            out[id] = LastTime(weightKg: set.weightKg, reps: set.completedReps, durationS: set.durationS)
        }
        return out
    }

    /// `plans.skipDay`: a plan's session on a day will not happen or did not, with an optional reason (L6), stored
    /// as the mark `PlannedWeek.skipMark` lays over the derived day. `reason` empty keeps no reason; `undo` removes
    /// the mark.
    public static func skipDay(store: WhoopStore, day: String, routineId: String, reason: String?, undo: Bool,
                               weekStart: TrainingWeekStart, today: String) async -> Bool {
        guard let id = UUID(uuidString: routineId) else { return false }
        return await PlanSkipping.mark(store: store, day: day, routineId: id,
                                       reason: reason.flatMap(PlanSkipReason.init(rawValue:)), undo: undo,
                                       weekStart: weekStart, today: today)
    }

    /// `plans.coachBrief`: the coach's brief waiting for the planner, with the health card's answers as the brief
    /// would suggest them (only when it suggests something new, for the wearer to confirm).
    public struct CoachBrief: Encodable {
        public var brief: PlanCoachBrief
        public var suggestedHealth: String?
        /// Each critique's id (`PlanCoachBrief.Critique.id`), in the brief's order: the board keeps the chosen ones.
        public var critiqueIds: [String] = []
        /// The warning signs the coach heard that the safety record does not hold yet, and them in words for the
        /// health card's question (`coachSigns`, `PlanBoardText.coachHeard`).
        public var heardSigns: [String] = []
        public var heardWords: String = ""
    }

    public static func coachBrief(safetyJSON: String?, today: String) -> CoachBrief? {
        guard let brief = PlanCoachBrief.decode(UserDefaults.standard.string(forKey: PlanCoachBrief.storageKey))
        else { return nil }
        let settings = TrainingSafety.Settings.decode(safetyJSON)
        let suggestion = brief.healthSuggestion(over: settings, today: today)
        let suggested = suggestion
            .flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        let heard = (suggestion?.warningSigns ?? []).filter { !settings.warningSigns.contains($0) }
        return CoachBrief(brief: brief, suggestedHealth: suggested, critiqueIds: brief.critiques.map(\.id),
                          heardSigns: heard.map(\.rawValue),
                          heardWords: heard.map(TrainingFlagshipText.warningSign).joined(separator: ", "))
    }

    public static func reopen(store: WhoopStore, id: String, weightStepKg: Double) async -> Reopened? {
        guard let uuid = UUID(uuidString: id),
              let program = (try? await store.trainingPrograms())?.first(where: { $0.id == uuid }) else { return nil }
        let request = PlanBoardMemory.request(for: program, spare: [], equipment: [], fallbackStepKg: weightStepKg)
        let intent = program.targets.intent
        return Reopened(planId: id, title: program.title, rebuilds: PlanBoardMemory.rebuilds(program),
                        daysPerWeek: request.daysPerWeek, minutes: request.minutesPerSession,
                        experience: request.experience.rawValue, emphasis: request.emphasis.rawValue,
                        weightStepKg: request.weightStepKg, focus: request.focus.map(\.rawValue),
                        pins: request.pins.map { ["pattern": $0.pattern.rawValue, "occurrence": "\($0.occurrence)",
                                                  "exerciseId": $0.exerciseId] },
                        templateId: program.origin.board?.templateId, goal: intent?.goal.rawValue,
                        place: intent?.place?.rawValue, cue: intent?.cue?.rawValue, dueDay: intent?.dueDay,
                        important: intent?.important ?? false, blockWeeks: program.block?.weeks,
                        coachMessage: program.origin.board?.coachMessage,
                        weekdays: request.weekdays?.map(\.rawValue))
    }

    public struct PreviewRoutine: Encodable {
        public var title: String
        /// The title in the wearer's language, for the board (`PlanBoardText.session`).
        public var shownTitle: String = ""
        public var minutes: Int
        public var lines: [String]
        /// The board's cards, one per exercise (strength planner): what it is, why it is there and the slot a swap
        /// pins it to.
        public var entries: [PreviewEntry] = []
        /// The routine's id, for moving its day on the board, and the weekdays it falls on (Monday 1), from the plan's
        /// schedule: the board lays its week out from these rather than guessing a shape.
        public var id: String = ""
        public var weekdays: [Int] = []
    }

    public struct PreviewEntry: Encodable {
        public var exerciseId: String
        public var name: String
        public var sets: String
        /// "focus:back", "spares:knee", "chosen" or nil (`PlanReason`).
        public var reason: String?
        public var pattern: String?
        public var occurrence: Int?
        /// The muscles the exercise works, for the card's picture as on the iPhone.
        public var primary: [String] = []
        public var secondary: [String] = []
        /// The weight the plan itself carries for the first working set, when it carries one (L4).
        public var targetKg: Double? = nil
    }

    /// `plans.intake`: the guided path (`PlanIntake`) from what the store and Android's settings already know.
    public struct Intake: Encodable {
        public var cards: [String]
        public var planVisibleAfter: Int
        public var daysPerWeek: Int
        public var minutes: Int
        public var experience: String
        public var levers: [String]
        /// The region each muscle id Android asked about belongs to (`TrainingBodyRegion.forMuscle`), so the body
        /// card lights and toggles whole regions by the core's own rule.
        public var regions: [String: String]
        /// The goal card asks how long the wearer has trained (no log yet).
        public var asksExperience: Bool = false
        /// Parts the wearer already spares (`BodyCare`), shown marked on the body card.
        public var spared: [String] = []
        /// The ready-made programmes the goal card offers, those the safety layer holds back left out.
        public var templates: [OfferedTemplate] = []
        /// The run and walk plans' days this week (weekday number, Monday 1, to key run), grey on the board and
        /// passed back to `plans.build` as `endurance`.
        public var endurance: [String: Bool] = [:]
    }

    public struct OfferedTemplate: Encodable {
        public var id: String
        public var title: String
        public var summary: String
        public var daysPerWeek: Int
        public var sourceName: String?
        /// Equipment the programme needs that the chosen place lacks; the place card warns.
        public var missing: [String]
    }

    public static func intake(store: WhoopStore, reader: StoreReader, args: [String: Any], today: String) async -> Intake {
        let now = Int(Date().timeIntervalSince1970)
        let fusion = await TrainingSessionResolver.read(reader: reader, from: now - 3 * 366 * 86_400, to: now + 86_400,
                                                        dismissedDetectedSpans: [])
        let history = await StrengthHistoryReader.read(store: store, days: 3 * 366, now: now) { fusion }
        let known = PlanIntake.Known(
            experience: ExperienceCheck.suggest(sessionDays: history.sessionDays, today: today),
            typicalDays: PlanIntake.typicalDays(sessionDays: history.sessionDays, today: today),
            equipmentKnown: args["equipmentKnown"] as? Bool ?? false,
            healthAnswered: args["healthAnswered"] as? Bool ?? false,
            hasEatingPlan: args["hasEatingPlan"] as? Bool ?? false)
        let fromTemplate = !(args["template"] as? String ?? "").isEmpty
        let path = PlanIntake.path(known, fromTemplate: fromTemplate)
        var intake = Intake(cards: path.cards.map(\.rawValue), planVisibleAfter: path.planVisibleAfter,
                            daysPerWeek: path.prefill.daysPerWeek, minutes: path.prefill.minutes,
                            experience: path.prefill.experience.rawValue,
                            levers: PlanIntake.levers(detailed: args["detailed"] as? Bool ?? false,
                                                      fromTemplate: fromTemplate).map(\.rawValue),
                            regions: Dictionary((args["muscleIds"] as? [String] ?? []).map {
                                ($0, TrainingBodyRegion.forMuscle($0).rawValue)
                            }, uniquingKeysWith: { a, _ in a }))
        intake.asksExperience = path.asksExperience
        intake.endurance = await enduranceDays(store: store, today: today,
                                               weekStart: args["firstWeekday"] as? NSNumber == 1 ? .sunday : .monday)
        intake.spared = BodyCare.active(BodyCare.decode(args["bodyCare"] as? String), today: today).map(\.part.rawValue)
        let limits = PlanSafety.limits(settingsJSON: args["safety"] as? String, age: (args["age"] as? NSNumber)?.intValue)
        let exercises = (try? await store.trainingExercises()) ?? []
        // The chosen place's equipment when there is one (the place card warns about what it lacks), else the usual.
        var equipment = Set((args["equipment"] as? [String] ?? []).map { $0.lowercased() })
        if let place = PlanIntent.Place(rawValue: args["place"] as? String ?? "") {
            equipment = PlanIntake.equipment(for: place, profiles: EquipmentProfiles.decode(args["profiles"] as? String))
        }
        intake.templates = TrainingProgramCatalog.templates(exercises: exercises)
            .filter { PlanSafety.offers($0, limits: limits) }
            .map { OfferedTemplate(id: $0.id, title: $0.title, summary: $0.summary, daysPerWeek: $0.daysPerWeek,
                                   sourceName: $0.origin.name, missing: $0.missingEquipment(available: equipment)) }
        return intake
    }

    /// Android's run and walk days, weekday number (Monday 1) to whether it is a key run.
    static func endurance(_ raw: Any?) -> [TrainingWeekday: Bool] {
        var out: [TrainingWeekday: Bool] = [:]
        for (key, value) in raw as? [String: Any] ?? [:] {
            guard let day = Int(key).flatMap(TrainingWeekday.init(rawValue:)) else { continue }
            out[day] = (value as? Bool ?? false) || out[day] == true
        }
        return out
    }

    /// The run and walk plans' days in the week holding `today` (`PlanEndurance.days`), weekday number to key run,
    /// for the planner and the board's grey days.
    static func enduranceDays(store: WhoopStore, today: String, weekStart: TrainingWeekStart) async -> [String: Bool] {
        let first = PlannedWeek.weekStart(containing: today, weekStart: weekStart)
        var days: [PlannedDay] = []
        for source in [PlannedDay.Source.runPlan, .walkPlan] {
            days += ((try? await store.plannedDays(from: first, to: PlannedWeek.addDays(first, 6), source: source)) ?? [])
        }
        return Dictionary(PlanEndurance.days(days).map { ("\($0.key.rawValue)", $0.value) },
                          uniquingKeysWith: { $0 || $1 })
    }

    /// The wire form of a `PlanReason`, the same words the iPhone's chips switch on.
    static func reasonKey(_ reason: PlanReason?) -> String? {
        switch reason {
        case .focus(let region)?: return "focus:\(region.rawValue)"
        case .spares(let spot)?: return "spares:\(spot.rawValue)"
        case .chosen?: return "chosen"
        case nil: return nil
        }
    }

    // MARK: - Reads

    public static func snapshot(store: WhoopStore, today: String, reader: StoreReader? = nil) async -> Snapshot {
        let programs = (try? await store.trainingPrograms()) ?? []
        let routines = (try? await store.trainingRoutines()) ?? []
        let exercises = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        let week = WeekReviewText.lastWeek(today: today)
        var lastWeek = 0
        if let reader, programs.contains(where: { $0.isActive && $0.kind == .strength }) {
            let nowTs = Int(Date().timeIntervalSince1970)
            let fusion = await TrainingSessionResolver.read(reader: reader, from: nowTs - 21 * 86_400, to: nowTs + 86_400,
                                                            dismissedDetectedSpans: [])
            let history = await StrengthHistoryReader.read(store: store, days: 21, now: nowTs) { fusion }
            lastWeek = history.sessionDays.filter { $0 >= week.from && $0 <= week.to }.count
        }
        return Snapshot(plans: programs.map { program in
                            var p = plan(program, routines: routines, today: today)
                            let created = TrainingBlockState.dayKey(Date(timeIntervalSince1970: TimeInterval(program.createdAt)))
                            if program.isActive, program.kind == .strength, created <= week.to {
                                p.weekReview = WeekReviewText.lines(WeekReview.make(
                                    done: lastWeek, planned: program.targets.sessionsPerWeek,
                                    intent: program.targets.intent, today: today))
                            }
                            return p
                        },
                        templates: TrainingProgramCatalog.templates(exercises: Array(exercises.values))
                            .map(template))
    }

    static func plan(_ program: TrainingProgram, routines: [TrainingRoutine], today: String) -> Plan {
        let mine = TrainingProgramEditing.inWeekOrder(
            routines.filter { $0.programId == program.id }, schedule: program.schedule)
        let state = TrainingBlockState.shown(program: program, today: today)
        let lighter = TrainingBlockState.lighterWeekFactor(program: program, today: today)
        var plan = Plan(
            id: program.id.uuidString, title: program.title, kind: program.kind.rawValue,
            notes: program.notes, isActive: program.isActive,
            sessionsPerWeek: program.targets.sessionsPerWeek,
            cardioMinutesPerWeek: program.targets.cardioMinutesPerWeek,
            originKind: program.origin.kind.rawValue, originName: program.origin.name,
            originAttribution: program.origin.attribution,
            block: program.block.map { block in
                Block(weeks: block.weeks, progression: block.progression.rawValue,
                      deloadInFinalWeek: block.deloadInFinalWeek,
                      deloadEveryWeeks: block.deloadEveryWeeks, deloadFactor: block.deloadFactor,
                      week: state?.week, isDeload: state?.isDeload ?? false,
                      isFinished: state?.isFinished ?? false,
                      risingSets: block.volumeRamp?.experience.rawValue)
            },
            routines: mine.map { routine in
                Routine(id: routine.id.uuidString, title: routine.title,
                        exerciseCount: routine.exercises.count,
                        minutes: SessionEstimate.minutes(routine),
                        weekdays: RoutineEditing.weekdays(of: routine.id, in: program.schedule)
                            .map(\.rawValue).sorted())
            },
            days: program.schedule.reduce(into: [String: [String]]()) { out, entry in
                out[String(entry.key.rawValue)] = entry.value.map(\.uuidString)
            },
            goalLine: program.targets.intent.map(PlanIntentText.goalLine),
            ifThenLine: program.targets.intent.flatMap(PlanIntentText.ifThen))
        if let lighter {
            plan.lighterWeek = String(localized: "lighter week")
            plan.lighterWeekDetail = String(localized: "A lighter week: this week's sessions are prescribed at \(Int((lighter * 100).rounded())) % of their load.")
        }
        plan.isStudioCarrier = StudioPlanSync.isCarrier(program)
        plan.isUntouchedHolder = program.isUntouchedHolder(among: routines)
        return plan
    }

    static func template(_ entry: TrainingProgramCatalog.Template) -> Template {
        Template(id: entry.id, title: entry.title.localizedCatalogValue,
                 summary: entry.summary.localizedCatalogValue,
                 daysPerWeek: entry.daysPerWeek,
                 requiredEquipment: entry.requiredEquipment.sorted(),
                 sourceName: entry.origin.name, sourceAttribution: entry.origin.attribution)
    }

    /// What a plan amounts to in a week, measured against the wearer's own recent sessions.
    public static func review(store: WhoopStore, planId: String, askedMinutes: Int?) async -> Review? {
        guard let id = UUID(uuidString: planId),
              let program = (try? await store.trainingPrograms())?.first(where: { $0.id == id })
        else { return nil }
        let routines = ((try? await store.trainingRoutines()) ?? []).filter { $0.programId == id }
        let exercises = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        let now = Int(Date().timeIntervalSince1970)
        let workouts = (try? await store.nativeWorkouts(from: now - 120 * 86_400, to: now + 86_400)) ?? []
        return encode(PlanReview.evaluate(
            program: program, routines: routines, exercises: exercises,
            askedMinutesPerSession: askedMinutes,
            history: PlanHistory.from(workouts: workouts, exercises: exercises, now: now)))
    }

    static func encode(_ review: PlanReview) -> Review {
        Review(setsByRegion: review.weeklySetsByRegion.reduce(into: [String: Double]()) { out, entry in
                   out[entry.key.rawValue] = entry.value
               },
               minutesByRoutine: review.sessionMinutes.reduce(into: [String: Int]()) { out, entry in
                   out[entry.key.uuidString] = entry.value
               },
               sessionsPerWeek: review.weeklySessionCount,
               findings: review.findings.map(encode))
    }

    static func encode(_ finding: PlanReview.Finding) -> Finding {
        switch finding {
        case .regionUntrained(let region):
            return Finding(kind: "regionUntrained", region: region.rawValue)
        case .regionAboveUsual(let region, let weekly, let usual):
            return Finding(kind: "regionAboveUsual", region: region.rawValue,
                           weeklySets: weekly, usualWeeklySets: usual)
        case .heavyDaysBackToBack(let first, let second):
            return Finding(kind: "heavyDaysBackToBack", firstWeekday: first.rawValue,
                           secondWeekday: second.rawValue)
        case .sessionLongerThanAsked(let routineId, let minutes, let asked):
            return Finding(kind: "sessionLongerThanAsked", routineId: routineId.uuidString,
                           minutes: minutes, askedMinutes: asked)
        }
    }

    /// The blocks a plan has run, newest first, each with what the workout log says about its own
    /// window and how it compared with the block before it.
    public static func blockRuns(store: WhoopStore, planId: String, today: String, reader: StoreReader? = nil,
                                 weightKg: Double? = nil) async -> [BlockRun] {
        guard let id = UUID(uuidString: planId) else { return [] }
        let runs = (try? await store.trainingBlockRuns(programId: id)) ?? []
        guard !runs.isEmpty else { return [] }
        let program = (try? await store.trainingPrograms())?.first { $0.id == id }
        let exercises = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        let workouts = (try? await store.nativeWorkouts(from: 0, to: Int(Date().timeIntervalSince1970) + 86_400)) ?? []
        let reports = runs.map {
            BlockReport.make(run: $0, workouts: workouts, exercises: exercises,
                             sessionsPerWeek: program?.targets.sessionsPerWeek, today: today)
        }
        var history: ResolvedStrengthHistory?
        var protein: [(day: String, grams: Double)] = []
        if let reader {
            let now = Int(Date().timeIntervalSince1970)
            let fusion = await TrainingSessionResolver.read(reader: reader, from: now - 400 * 86_400, to: now + 86_400,
                                                            dismissedDetectedSpans: [])
            history = await StrengthHistoryReader.read(store: store, days: 400, now: now) { fusion }
            if let first = runs.map(\.startedOn).min() {
                protein = FoodCarbIntake.dailyProtein((try? await store.foodLogEntries(from: first, to: today)) ?? [])
            }
        }
        return reports.enumerated().reversed().map { index, report in
            let previous = index > 0 ? BlockReport.compare(previous: reports[index - 1], current: report) : nil
            return BlockRun(id: report.run.id.uuidString, startedOn: report.run.startedOn,
                            endedOn: report.run.endedOn, outcome: report.run.outcome.rawValue,
                            plannedSessions: report.plannedSessions, doneSessions: report.doneSessions,
                            daysTrained: report.daysTrained, workSets: report.workSets,
                            loadKg: report.loadKg, unpricedWorkSets: report.unpricedWorkSets,
                            deltaWorkSets: previous?.workSets, deltaLoadKg: previous?.loadKg,
                            strength: history.map { h in
                                let w = BlockReport.window(report.run, today: today)
                                return BlockStrengthText.readout(history: h, from: w.from, to: w.to,
                                    done: report.doneSessions, planned: report.plannedSessions,
                                    proteinPerKg: BlockStrength.proteinPerKg(protein, weightKg: weightKg,
                                                                             from: w.from, to: w.to))
                            })
        }
    }

    // MARK: - Writes

    /// Creates or edits a plan. Only the fields given are changed, so Kotlin can send a title alone.
    public static func save(store: WhoopStore, args: [String: Any]) async -> String? {
        let programs = (try? await store.trainingPrograms()) ?? []
        let now = Int(Date().timeIntervalSince1970)
        var program: TrainingProgram
        if let raw = args["id"] as? String, let id = UUID(uuidString: raw),
           let existing = programs.first(where: { $0.id == id }) {
            program = existing
        } else {
            program = TrainingProgram(title: "", createdAt: now, updatedAt: now)
        }
        if let title = args["title"] as? String { program.title = title }
        if let kind = (args["kind"] as? String).flatMap(TrainingProgramKind.init(rawValue:)) {
            program.kind = kind
        }
        if args.keys.contains("notes") { program.notes = (args["notes"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        if args.keys.contains("sessionsPerWeek") || args.keys.contains("cardioMinutesPerWeek") {
            program.targets = TrainingProgramTargets(
                sessionsPerWeek: (args["sessionsPerWeek"] as? NSNumber)?.intValue,
                cardioMinutesPerWeek: (args["cardioMinutesPerWeek"] as? NSNumber)?.intValue,
                effortLow: program.targets.effortLow, effortHigh: program.targets.effortHigh)
        }
        if args.keys.contains("blockWeeks") {
            if let weeks = (args["blockWeeks"] as? NSNumber)?.intValue, weeks > 0 {
                var block = program.block ?? TrainingProgramBlock()
                block.weeks = weeks
                if let deload = args["deloadInFinalWeek"] as? Bool { block.deloadInFinalWeek = deload }
                if args.keys.contains("deloadEveryWeeks") {
                    block.deloadEveryWeeks = (args["deloadEveryWeeks"] as? NSNumber)?.intValue
                }
                if let policy = (args["blockProgression"] as? String)
                    .flatMap(BlockProgressionPolicy.init(rawValue:)) {
                    block.progression = policy
                }
                // "" switches the rising sets off, an experience switches them on (`VolumeRampPlan`).
                if let rising = args["risingSets"] as? String {
                    block.volumeRamp = TrainingExperience(rawValue: rising).map(VolumeRampPlan.init)
                }
                // A block already running keeps the day it started from: editing a plan must not put
                // the wearer back in week one.
                block.startedOn = program.block?.startedOn
                program.block = TrainingProgramBlock(weeks: block.weeks,
                                                     deloadInFinalWeek: block.deloadInFinalWeek,
                                                     deloadEveryWeeks: block.deloadEveryWeeks,
                                                     deloadFactor: block.deloadFactor,
                                                     progression: block.progression,
                                                     startedOn: block.startedOn, volumeRamp: block.volumeRamp)
            } else {
                program.block = nil
            }
        }
        program.updatedAt = now
        guard (try? await store.upsertTrainingProgram(program)) != nil else { return nil }
        return program.id.uuidString
    }

    public static func activate(store: WhoopStore, id: String, day: String) async -> Bool {
        guard let uuid = UUID(uuidString: id) else { return false }
        return (try? await store.activateTrainingProgram(id: uuid, day: day,
                                                         now: Int(Date().timeIntervalSince1970))) != nil
    }

    public static func deactivate(store: WhoopStore, id: String, day: String) async -> Bool {
        guard let uuid = UUID(uuidString: id) else { return false }
        return (try? await store.deactivateTrainingProgram(id: uuid, day: day,
                                                           now: Int(Date().timeIntervalSince1970))) != nil
    }

    public static func delete(store: WhoopStore, id: String) async -> Bool {
        guard let uuid = UUID(uuidString: id) else { return false }
        return (try? await store.deleteTrainingProgram(id: uuid)) != nil
    }

    /// An independent copy, resting, through the same core helper Apple uses.
    public static func duplicate(store: WhoopStore, id: String, title: String) async -> String? {
        guard let uuid = UUID(uuidString: id),
              let program = (try? await store.trainingPrograms())?.first(where: { $0.id == uuid })
        else { return nil }
        let routines = ((try? await store.trainingRoutines()) ?? []).filter { $0.programId == uuid }
        let copy = TrainingProgramEditing.duplicate(program, routines: routines, title: title,
                                                     now: Int(Date().timeIntervalSince1970))
        return await write(copy.program, routines: copy.routines, store: store, activate: false,
                           day: nil)
    }

    /// Writes a built plan: the plan, then its routines, then its week once they exist, since a
    /// scheduled day points at a routine.
    static func write(_ program: TrainingProgram, routines: [TrainingRoutine], store: WhoopStore,
                      activate: Bool, day: String?) async -> String? {
        var resting = program
        resting.isActive = false
        resting.block?.startedOn = nil
        // One transaction in the right order: a scheduled day points at a routine, so the week
        // cannot be written before the routines are there.
        guard (try? await store.upsertTrainingPlan(resting, routines: routines)) != nil else { return nil }
        if activate, let day {
            try? await store.activateTrainingProgram(id: program.id, day: day,
                                                     now: Int(Date().timeIntervalSince1970))
        }
        return program.id.uuidString
    }

    /// Builds a plan from the wearer's answers. With `save` false it is only shown, which is what the
    /// wizard's preview is for: nothing is written until they say so.
    public static func build(store: WhoopStore, args: [String: Any], today: String) async -> Preview? {
        let exercises = (try? await store.trainingExercises()) ?? []
        var request = PlanRequest(
            daysPerWeek: (args["daysPerWeek"] as? NSNumber)?.intValue ?? 3,
            equipment: Set((args["equipment"] as? [String] ?? []).map { $0.lowercased() }),
            experience: TrainingExperience(rawValue: args["experience"] as? String ?? "") ?? .beginner,
            emphasis: TrainingEmphasis(rawValue: args["emphasis"] as? String ?? "") ?? .balanced,
            minutesPerSession: (args["minutes"] as? NSNumber)?.intValue ?? 60,
            weightStepKg: (args["weightStepKg"] as? NSNumber)?.doubleValue ?? 2.5,
            title: args["title"] as? String)
        if let goal = PlanIntent.Goal(rawValue: args["goal"] as? String ?? "") {
            request.intent = PlanIntent(goal: goal, dueDay: args["dueDay"] as? String,
                                        important: args["important"] as? Bool ?? false,
                                        cue: PlanIntent.Cue(rawValue: args["cue"] as? String ?? ""),
                                        place: PlanIntent.Place(rawValue: args["place"] as? String ?? ""))
        }
        if let weeks = (args["blockWeeks"] as? NSNumber)?.intValue, weeks > 0 {
            request.block = TrainingProgramBlock(weeks: weeks)
        }
        // A place picked on the planner's card brings its own equipment, by the same rule the iPhone uses.
        if args["usePlace"] as? Bool == true, let place = PlanIntent.Place(rawValue: args["place"] as? String ?? "") {
            request.equipment = PlanIntake.equipment(for: place,
                                                     profiles: EquipmentProfiles.decode(args["profiles"] as? String))
        }
        request.focus = (args["focus"] as? [String] ?? []).compactMap(TrainingBodyRegion.init(rawValue:))
        request.spare = Set((args["spare"] as? [String] ?? []).compactMap(BodyCare.Part.init(rawValue:)))
        request.limits = PlanSafety.limits(settingsJSON: args["safety"] as? String,
                                           age: (args["age"] as? NSNumber)?.intValue)
        request.endurance = endurance(args["endurance"])
        if let days = args["weekdays"] as? [NSNumber] {
            request.weekdays = days.compactMap { TrainingWeekday(rawValue: $0.intValue) }
        }
        request.pins = (args["pins"] as? [[String: Any]] ?? []).compactMap { pin in
            guard let pattern = (pin["pattern"] as? String).flatMap(TrainingMovementPattern.init(rawValue:)),
                  let exerciseId = pin["exerciseId"] as? String else { return nil }
            return PlanPin(pattern: pattern, occurrence: (pin["occurrence"] as? NSNumber)?.intValue ?? 0,
                           exerciseId: exerciseId)
        }
        // The coach's brief (K1 to K7): its answers over the cards, the critiques the wearer switched to the coach's
        // recommendation. The safety limits above stay.
        let brief = args["coachBrief"] as? Bool == true
            ? PlanCoachBrief.decode(UserDefaults.standard.string(forKey: PlanCoachBrief.storageKey)) : nil
        if let brief {
            request = brief.request(over: request, library: exercises,
                                    recommended: Set(args["recommended"] as? [String] ?? []))
        }
        let now = Int(Date().timeIntervalSince1970)
        // "Adjust" on a saved plan: the board edits that plan. One the builder made is built again from the answers;
        // any other (a ready-made programme, a plan written by hand, an import) keeps its shape and only swaps.
        var existing: (program: TrainingProgram, routines: [TrainingRoutine])?
        if let raw = args["planId"] as? String, let id = UUID(uuidString: raw),
           let program = (try? await store.trainingPrograms())?.first(where: { $0.id == id }) {
            existing = (args["makeOwn"] as? Bool == true ? PlanBoardMemory.madeOwn(program) : program,
                        (try? await store.trainingRoutines(programId: id)) ?? [])
        }
        let templateId = existing == nil ? (args["template"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            : existing?.program.origin.board?.templateId
        let built: PlanDraft
        if let existing, !PlanBoardMemory.rebuilds(existing.program) {
            built = PlanBuilder.draft(template: existing, request: request, exercises: exercises)
        } else if let id = templateId,
           let template = TrainingProgramCatalog.templates(exercises: exercises).first(where: { $0.id == id }) {
            built = PlanBuilder.draft(template: template.make(now, request.weightStepKg), request: request,
                                      exercises: exercises)
        } else {
            built = PlanBuilder.draft(request, exercises: exercises, now: now)
        }
        if built.notes.contains(.stopped) {
            var stopped = preview(built.program, routines: [], exercises: exercises,
                                  askedMinutes: request.minutesPerSession, store: store, draft: built)
            stopped.notes = built.notes.map(\.rawValue)
            return stopped
        }
        guard !built.routines.isEmpty else { return nil }
        var savedId: String?
        if args["save"] as? Bool == true {
            let coachMessage = (args["coachMessage"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? brief?.message ?? existing?.program.origin.board?.coachMessage
            let memory = PlanBoardMemory.of(request, draft: built, templateId: templateId, coachMessage: coachMessage)
            if let existing {
                let replaced = PlanBuilder.replacing(existing.program, routines: existing.routines, with: built,
                                                     memory: memory, now: now)
                if (try? await store.replaceTrainingPlan(replaced.program, routines: replaced.routines)) != nil {
                    savedId = replaced.program.id.uuidString
                    if args["activate"] as? Bool == true, !replaced.program.isActive {
                        _ = await activate(store: store, id: replaced.program.id.uuidString, day: today)
                    }
                }
            } else {
                var program = built.program
                program.origin.board = memory
                savedId = await write(program, routines: built.routines, store: store,
                                      activate: args["activate"] as? Bool == true, day: today)
            }
        }
        var shown = preview(built.program, routines: built.routines, exercises: exercises,
                            askedMinutes: request.minutesPerSession, store: store, draft: built)
        let range = VolumeTargets.range(request.experience)
        shown.volumeRange = [range.lowerBound, range.upperBound]
        shown.regionRanges = Dictionary(uniqueKeysWithValues: TrainingBodyRegion.allCases.map { region in
            let r = VolumeTargets.range(request.experience, region: region)
            return (region.rawValue, [r.lowerBound, r.upperBound])
        })
        shown.notes = built.notes.map(\.rawValue)
        shown.savedId = savedId
        if existing.map({ PlanBoardMemory.rebuilds($0.program) }) ?? true, templateId == nil {
            shown.sessionWeekdays = PlanBuilder.weekShape(request).map(\.weekday.rawValue)
        }
        shown.volumeNote = String(localized: "The green band is the usual range for your experience: \(range.lowerBound) to \(range.upperBound) hard sets a week for each muscle group, so legs, back, shoulders and arms get a wider one.")
        return shown
    }

    /// Writes one of the ready-made plans, resting, and returns its id.
    public static func useTemplate(store: WhoopStore, id: String, weightStepKg: Double) async -> String? {
        let exercises = (try? await store.trainingExercises()) ?? []
        guard let template = TrainingProgramCatalog.templates(exercises: exercises)
            .first(where: { $0.id == id }) else { return nil }
        let built = template.make(Int(Date().timeIntervalSince1970), weightStepKg)
        return await write(built.program, routines: built.routines, store: store, activate: false,
                           day: nil)
    }

    static func preview(_ program: TrainingProgram, routines: [TrainingRoutine],
                        exercises: [TrainingExercise], askedMinutes: Int,
                        store: WhoopStore, draft: PlanDraft? = nil) -> Preview {
        let byId = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let review = PlanReview.evaluate(program: program, routines: routines, exercises: byId,
                                         askedMinutesPerSession: askedMinutes)
        return Preview(
            title: program.title,
            routines: routines.map { routine in
                PreviewRoutine(title: routine.title, shownTitle: PlanBoardText.session(routine.title),
                               minutes: SessionEstimate.minutes(routine),
                               lines: routine.exercises.map { entry in
                                   let name = byId[entry.exerciseId].map { ExerciseTitles.title($0) } ?? entry.exerciseId
                                   let work = entry.sets.filter { $0.phase == .work }
                                   guard let first = work.first else { return name }
                                   if let low = first.repsMin {
                                       let high = first.repsMax.map { $0 == low ? "\($0)" : "\(low)–\($0)" } ?? "\(low)+"
                                       return "\(name): \(work.count) × \(high)"
                                   }
                                   if let seconds = first.targetDurationS {
                                       return "\(name): \(work.count) × \(seconds)s"
                                   }
                                   return "\(name): \(work.count)"
                               },
                               entries: routine.exercises.map { entry in
                                   let work = entry.sets.filter { $0.phase == .work }
                                   var sets = "\(work.count)"
                                   if let low = work.first?.repsMin {
                                       let high = work.first?.repsMax.map { $0 == low ? "\($0)" : "\(low)–\($0)" } ?? "\(low)+"
                                       sets = "\(work.count) × \(high)"
                                   } else if let seconds = work.first?.targetDurationS {
                                       sets = "\(work.count) × \(seconds) s"
                                   }
                                   let slot = draft?.slots[entry.id]
                                   return PreviewEntry(exerciseId: entry.exerciseId,
                                                       name: byId[entry.exerciseId].map { ExerciseTitles.title($0) } ?? entry.exerciseId,
                                                       sets: sets, reason: reasonKey(draft?.reasons[entry.id]),
                                                       pattern: slot?.pattern.rawValue, occurrence: slot?.occurrence,
                                                       primary: byId[entry.exerciseId]?.primaryMuscleId.map { [$0] } ?? [],
                                                       secondary: byId[entry.exerciseId]?.secondaryMuscleIds ?? [],
                                                       targetKg: work.first?.targetWeightKg)
                               },
                               id: routine.id.uuidString,
                               weekdays: TrainingWeekday.allCases.filter { program.schedule[$0]?.contains(routine.id) == true }
                                   .map(\.rawValue))
            },
            review: encode(review))
    }

    /// Keeps a session that has been done as a routine, in the plan the wearer picked.
    public static func routineFromWorkout(store: WhoopStore, workoutId: String, title: String,
                                          planId: String?) async -> Bool {
        // Android hands over the id its session page carries, which for a NOOP session is the
        // projected, prefixed one.
        guard let id = NativeTrainingProjection.nativeWorkoutId(workoutId) else { return false }
        let now = Int(Date().timeIntervalSince1970)
        let workouts = (try? await store.nativeWorkouts(from: 0, to: now + 86_400)) ?? []
        guard let workout = workouts.first(where: { $0.id == id }),
              let routine = RoutineFromWorkout.make(workout: workout, title: title,
                                                     programId: planId.flatMap(UUID.init(uuidString:)),
                                                     now: now)
        else { return false }
        return (try? await store.upsertTrainingRoutine(routine)) != nil
    }
}

/// One routine in full, and the single-step edits a screen makes to it.
///
/// Android edits a routine the way it already edits a live session: it reads what to draw and sends
/// one operation at a time, so the model, the defaults and the saving all stay in the core. Building
/// a routine's JSON in Kotlin would be a second copy of the model, and the two would drift.
extension CorePlans {

    public struct SetPlan: Encodable {
        public var id: String
        public var phase: String
        public var intensifier: String
        public var weightKg: Double?
        public var repsMin: Int?
        public var repsMax: Int?
        public var durationS: Int?
        public var distanceM: Double?
        public var holdPerRepS: Int?
    }

    public struct Progression: Encodable {
        public var policy: String
        public var weightIncrementKg: Double
        public var repsMin: Int
        public var repsMax: Int
        public var failuresBeforeDeload: Int
        /// Sets a triple progression adds before the weight goes up.
        public var extraSets: Int
        public var trainingMax: TrainingMaxPlan?
    }

    public struct RoutineExerciseDetail: Encodable {
        public var id: String
        public var exerciseId: String
        public var title: String
        public var mode: String
        public var restSeconds: Int
        public var warmupRestSeconds: Int?
        public var supersetId: String?
        public var note: String?
        /// Nil when the exercise follows the routine's own default.
        public var progression: Progression?
        public var sets: [SetPlan]
        /// The exercise's own warm-up steps, nil when it follows Settings.
        public var warmupSteps: [WarmupStep]?
        /// Left and right are counted apart, so repetitions cannot be held on one clock.
        public var isUnilateral: Bool
    }

    public struct RoutineDetail: Encodable {
        public var id: String
        public var title: String
        public var notes: String?
        public var planId: String?
        public var planTitle: String?
        public var weekdays: [Int]
        public var minutes: Int
        public var defaultProgression: Progression
        public var excludeFromProgression: Bool
        public var exercises: [RoutineExerciseDetail]
        public var circuits: [CircuitPlan]
        /// Each circuit in words, in the same order: "Rounds on time · 3 rounds".
        public var circuitTexts: [String]
    }

    public static func routine(store: WhoopStore, id: String) async -> RoutineDetail? {
        guard let uuid = UUID(uuidString: id),
              let routine = (try? await store.trainingRoutines())?.first(where: { $0.id == uuid })
        else { return nil }
        let exercises = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        let programs = (try? await store.trainingPrograms()) ?? []
        let plan = programs.first { $0.id == routine.programId }
        return RoutineDetail(
            id: routine.id.uuidString, title: routine.title, notes: routine.notes,
            planId: routine.programId?.uuidString, planTitle: plan?.title,
            weekdays: plan.map { RoutineEditing.weekdays(of: routine.id, in: $0.schedule)
                .map(\.rawValue).sorted() } ?? [],
            minutes: SessionEstimate.minutes(routine),
            defaultProgression: encode(routine.defaultProgression),
            excludeFromProgression: routine.excludeFromProgression,
            exercises: routine.exercises.map { entry in
                RoutineExerciseDetail(
                    id: entry.id.uuidString, exerciseId: entry.exerciseId,
                    title: exercises[entry.exerciseId].map { ExerciseTitles.title($0) } ?? entry.exerciseId,
                    mode: (exercises[entry.exerciseId]?.mode ?? .weightReps).rawValue,
                    restSeconds: entry.restSeconds, warmupRestSeconds: entry.warmupRestSeconds,
                    supersetId: entry.supersetId?.uuidString, note: entry.note,
                    progression: entry.progression.map(encode),
                    sets: entry.sets.map { set in
                        SetPlan(id: set.id.uuidString, phase: set.phase.rawValue,
                                intensifier: set.intensifier.rawValue, weightKg: set.targetWeightKg,
                                repsMin: set.repsMin, repsMax: set.repsMax,
                                durationS: set.targetDurationS, distanceM: set.targetDistanceM,
                                holdPerRepS: set.holdPerRepS)
                    }, warmupSteps: entry.warmupSteps, isUnilateral: exercises[entry.exerciseId]?.isUnilateral == true)
            }, circuits: routine.circuits ?? [],
            circuitTexts: (routine.circuits ?? []).map {
                StrengthRoundText.circuit($0.kind) + " · " + StrengthRoundText.circuitPlan($0)
            })
    }

    static func encode(_ configuration: ProgressionConfiguration) -> Progression {
        Progression(policy: configuration.policy.rawValue,
                    weightIncrementKg: configuration.weightIncrementKg,
                    repsMin: configuration.repsMin, repsMax: configuration.repsMax,
                    failuresBeforeDeload: configuration.failuresBeforeDeload,
                    extraSets: configuration.extraSets ?? TrainingProgressionEngine.defaultExtraSets,
                    trainingMax: configuration.trainingMax)
    }

    /// Applies ONE edit to a routine and saves it. The caller names the operation; what a new set or a
    /// new exercise starts out as is decided here, once, for both platforms.
    public static func editRoutine(store: WhoopStore, args: [String: Any]) async -> Bool {
        let op = args["op"] as? String ?? ""
        let routineId = args["routineId"] as? String ?? ""
        let now = Int(Date().timeIntervalSince1970)
        let exercises = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })

        // Creating one is its own case: there is no routine to read yet. `createRoutine` is what a
        // screen calls when it needs the new id back, which is how a routine being written can take
        // exercises before it is saved.
        if op == "create" {
            return await createRoutine(store: store, title: args["title"] as? String ?? "",
                                       planId: args["planId"] as? String) != nil
        }

        guard let uuid = UUID(uuidString: routineId),
              var routine = (try? await store.trainingRoutines())?.first(where: { $0.id == uuid })
        else { return false }
        let entryId = (args["exerciseEntryId"] as? String).flatMap(UUID.init(uuidString:))
        let index = routine.exercises.firstIndex { $0.id == entryId }

        switch op {
        case "title":
            routine.title = args["value"] as? String ?? routine.title
        case "notes":
            let value = args["value"] as? String
            routine.notes = (value?.isEmpty ?? true) ? nil : value
        case "excludeFromProgression":
            routine.excludeFromProgression = args["value"] as? Bool ?? routine.excludeFromProgression
        case "defaultProgression":
            routine.defaultProgression = progression(args, from: routine.defaultProgression)
        case "addExercise":
            guard let id = args["exerciseId"] as? String else { return false }
            let mode = exercises[id]?.mode ?? .weightReps
            routine.exercises.append(RoutineExercise(
                exerciseId: id,
                sets: RoutineSetPlan.defaults(for: mode, count: (args["sets"] as? NSNumber)?.intValue ?? 3),
                restSeconds: (args["restSeconds"] as? NSNumber)?.intValue ?? 120,
                warmupRestSeconds: (args["warmupRestSeconds"] as? NSNumber)?.intValue ?? 60))
        case "removeExercise":
            guard let index else { return false }
            routine.exercises.remove(at: index)
            cleanSupersets(&routine)
        case "moveExercise":
            guard let index, let to = (args["toIndex"] as? NSNumber)?.intValue,
                  routine.exercises.indices.contains(to) else { return false }
            let entry = routine.exercises.remove(at: index)
            routine.exercises.insert(entry, at: to)
        case "rest":
            guard let index, let seconds = (args["value"] as? NSNumber)?.intValue else { return false }
            routine.exercises[index].restSeconds = max(0, seconds)
        case "warmupRest":
            guard let index, let seconds = (args["value"] as? NSNumber)?.intValue else { return false }
            routine.exercises[index].warmupRestSeconds = max(0, seconds)
        case "exerciseNote":
            guard let index else { return false }
            let value = args["value"] as? String
            routine.exercises[index].note = (value?.isEmpty ?? true) ? nil : value
        case "exerciseProgression":
            guard let index else { return false }
            if args["value"] == nil || args["value"] is NSNull {
                routine.exercises[index].progression = nil      // follow the routine's default
            } else {
                routine.exercises[index].progression = progression(
                    args, from: routine.exercises[index].progression ?? routine.defaultProgression)
            }
        case "superset":
            // Pairs this exercise with the one after it, or breaks the pair it is in.
            guard let index else { return false }
            if routine.exercises[index].supersetId != nil {
                routine.exercises[index].supersetId = nil
                cleanSupersets(&routine)
            } else if routine.exercises.indices.contains(index + 1) {
                let group = routine.exercises[index + 1].supersetId ?? UUID()
                routine.exercises[index].supersetId = group
                routine.exercises[index + 1].supersetId = group
            }
        case "addSet":
            guard let index else { return false }
            let warmup = args["warmup"] as? Bool == true
            let mode = exercises[routine.exercises[index].exerciseId]?.mode ?? .weightReps
            let template = routine.exercises[index].sets.last { $0.phase == (warmup ? .warmup : .work) }
            routine.exercises[index].sets.append(RoutineSetPlan(
                phase: warmup ? .warmup : .work,
                targetWeightKg: template?.targetWeightKg,
                repsMin: template?.repsMin ?? (mode.recordsRepetitions ? 8 : nil),
                repsMax: template?.repsMax ?? (mode.recordsRepetitions ? 12 : nil),
                targetDurationS: template?.targetDurationS ?? (mode.recordsRepetitions ? nil : 45)))
        case "removeSet":
            guard let index, let setId = (args["setId"] as? String).flatMap(UUID.init(uuidString:))
            else { return false }
            routine.exercises[index].sets.removeAll { $0.id == setId }
        case "setValues":
            guard let index, let setId = (args["setId"] as? String).flatMap(UUID.init(uuidString:)),
                  let at = routine.exercises[index].sets.firstIndex(where: { $0.id == setId })
            else { return false }
            if args.keys.contains("weightKg") {
                routine.exercises[index].sets[at].targetWeightKg = (args["weightKg"] as? NSNumber)?.doubleValue
            }
            if args.keys.contains("repsMin") {
                routine.exercises[index].sets[at].repsMin = (args["repsMin"] as? NSNumber)?.intValue
            }
            if args.keys.contains("repsMax") {
                routine.exercises[index].sets[at].repsMax = (args["repsMax"] as? NSNumber)?.intValue
            }
            if args.keys.contains("durationS") {
                routine.exercises[index].sets[at].targetDurationS = (args["durationS"] as? NSNumber)?.intValue
            }
        case "holdPerRep":
            // Every working set of the exercise holds its repetitions this long; zero takes the hold away.
            guard let index, let seconds = (args["value"] as? NSNumber)?.intValue else { return false }
            for at in routine.exercises[index].sets.indices where routine.exercises[index].sets[at].phase == .work {
                routine.exercises[index].sets[at].holdPerRepS = seconds > 0 ? min(60, seconds) : nil
            }
        case "warmupSteps":
            // The exercise's own steps; without a value it follows Settings again.
            guard let index else { return false }
            let steps = (args["value"] as? [[String: Any]])?.compactMap { CoreStrengthRound.decode(WarmupStep.self, $0) }
            routine.exercises[index].warmupSteps = steps.flatMap { $0.isEmpty ? nil : WarmupSteps.tidied($0) }
        case "circuit":
            // A circuit for the superset this exercise belongs to; without a value the superset is an ordinary one.
            guard let index, let group = routine.exercises[index].supersetId else { return false }
            var circuits = (routine.circuits ?? []).filter { $0.groupId != group }
            if let raw = args["value"] as? [String: Any] {
                let wire = raw.merging(["groupId": group.uuidString]) { _, new in new }
                guard let plan = CoreStrengthRound.decode(CircuitPlan.self, wire) else { return false }
                circuits.append(plan)
            }
            routine.circuits = circuits.isEmpty ? nil : circuits
        case "delete":
            return (try? await store.deleteTrainingRoutine(id: uuid)) != nil
        case "weekdays":
            // The routine's days belong to ITS plan, not to the week being followed.
            guard let planId = routine.programId,
                  let plan = (try? await store.trainingPrograms())?.first(where: { $0.id == planId })
            else { return false }
            let wanted = Set((args["value"] as? [Int] ?? []).compactMap(TrainingWeekday.init(rawValue:)))
            let schedule = RoutineEditing.schedule(plan.schedule, assigning: uuid, to: wanted)
            return (try? await store.replaceTrainingSchedule(schedule, programId: planId)) != nil
        default:
            return false
        }
        routine.updatedAt = now
        return (try? await store.upsertTrainingRoutine(routine)) != nil
    }

    /// Creates a routine and hands back its id, so a screen can keep editing the thing it just made.
    public static func createRoutine(store: WhoopStore, title: String,
                                     planId: String?) async -> String? {
        let now = Int(Date().timeIntervalSince1970)
        let routine = TrainingRoutine(title: title,
                                      programId: planId.flatMap(UUID.init(uuidString:)),
                                      createdAt: now, updatedAt: now)
        guard (try? await store.upsertTrainingRoutine(routine)) != nil else { return nil }
        return routine.id.uuidString
    }

    /// A superset group with only one exercise left in it is not a superset.
    static func cleanSupersets(_ routine: inout TrainingRoutine) {
        var counts: [UUID: Int] = [:]
        for entry in routine.exercises { if let group = entry.supersetId { counts[group, default: 0] += 1 } }
        for index in routine.exercises.indices {
            if let group = routine.exercises[index].supersetId, counts[group] ?? 0 < 2 {
                routine.exercises[index].supersetId = nil
            }
        }
    }

    static func progression(_ args: [String: Any],
                            from current: ProgressionConfiguration) -> ProgressionConfiguration {
        // From a copy: what the caller does not name stays, the equipment's own step included.
        var next = current
        if let policy = (args["policy"] as? String).flatMap(ProgressionPolicy.init(rawValue:)) { next.policy = policy }
        if let kg = (args["weightIncrementKg"] as? NSNumber)?.doubleValue {
            next.weightIncrementKg = max(0.1, kg)
            next.equipmentStep = nil
        }
        let low = (args["repsMin"] as? NSNumber)?.intValue ?? current.repsMin
        let high = (args["repsMax"] as? NSNumber)?.intValue ?? current.repsMax
        next.repsMin = max(1, min(low, high))
        next.repsMax = max(next.repsMin, high)
        if let failures = (args["failuresBeforeDeload"] as? NSNumber)?.intValue { next.failuresBeforeDeload = max(1, failures) }
        if let extra = (args["extraSets"] as? NSNumber)?.intValue { next.extraSets = min(4, max(1, extra)) }
        if let plan = CoreStrengthRound.decode(TrainingMaxPlan.self, args["trainingMax"]) { next.trainingMax = plan }
        return next
    }
}

/// `plans.boardTexts`: the guided way's and the board's words for Android, from the one catalogue the iPhone reads
/// (`PlanBoardText`), so a translation is written once. A text with numbers carries 9001 and 9002 where Android
/// puts its own (`%lld` never groups digits, so the markers survive every language).
enum CorePlanBoardTexts {
    static func all() -> [String: String] {
        var t: [String: String] = [:]
        for card in PlanIntake.Card.allCases {
            t["card.\(card.rawValue).title"] = PlanBoardText.title(card)
            t["card.\(card.rawValue).line"] = PlanBoardText.line(card)
        }
        for place in PlanIntent.Place.allCases {
            t["place.\(place.rawValue)"] = PlanBoardText.placeTitle(place)
            t["place.\(place.rawValue).caption"] = PlanBoardText.placeCaption(place)
        }
        for goal in PlanIntent.Goal.allCases { t["goal.\(goal.rawValue)"] = PlanIntentText.goal(goal) }
        for cue in PlanIntent.Cue.allCases { t["cue.\(cue.rawValue)"] = PlanIntentText.cue(cue) }
        for region in TrainingBodyRegion.allCases { t["region.\(region.rawValue)"] = PlanBoardText.region(region) }
        for part in BodyCare.Part.allCases {
            t["part.\(part.rawValue)"] = PlanBoardText.part(part)
            t["reason.spares.\(part.rawValue)"] = PlanBoardText.reason(.spares(part))
        }
        for note in PlanNote.allCases {
            t["note.\(note.rawValue)"] = PlanBoardText.note(note)
        }
        for region in TrainingBodyRegion.allCases { t["reason.focus.\(region.rawValue)"] = PlanBoardText.reason(.focus(region)) }
        t["reason.chosen"] = PlanBoardText.reason(.chosen)
        for goal in PlanIntake.EatingGoal.allCases { t["eating.\(goal.rawValue)"] = PlanBoardText.eating(goal) }
        for e in TrainingExperience.allCases { t["experience.\(e.rawValue)"] = PlanBoardText.experience(e) }
        for e in TrainingEmphasis.allCases { t["emphasis.\(e.rawValue)"] = PlanBoardText.emphasis(e) }
        for lever in PlanIntake.Lever.allCases { t["lever.\(lever.rawValue).title"] = PlanBoardText.leverTitle(lever) }
        // A plural in the catalogue: one ready line per choice, since a template number would pick the wrong form.
        for n in 1...7 { t["days_a_week.\(n)"] = PlanBoardText.daysAWeek(n) }
        t["minutes_each"] = PlanBoardText.minutesEach(9001)
        t["minutes"] = PlanBoardText.minutes(9001)
        t["plan_so_far"] = PlanBoardText.planSoFar(days: 9001, exercises: 9002)
        t["step_of"] = PlanBoardText.stepOf(9001, 9002)
        t["body_marked"] = PlanBoardText.bodyMarked(9001)
        t["weeks"] = PlanBoardText.weeks(9001)
        for (key, value) in [
            ("grow_prompt", PlanBoardText.growPrompt), ("hurt_prompt", PlanBoardText.hurtPrompt),
            ("hurt_note", PlanBoardText.hurtNote), ("front", PlanBoardText.front), ("back", PlanBoardText.back),
            ("not_now", PlanBoardText.notNow), ("eating_note", PlanBoardText.eatingNote),
            ("next", PlanBoardText.next), ("show_plan", PlanBoardText.showPlan), ("back_button", PlanBoardText.backButton),
            ("board_title", PlanBoardText.boardTitle), ("save_and_start", PlanBoardText.saveAndStart),
            ("save_only", PlanBoardText.saveOnly), ("save_note", PlanBoardText.saveNote), ("no_plan", PlanBoardText.noPlan),
            ("my_equipment", PlanBoardText.myEquipment), ("body_lever", PlanBoardText.bodyLever),
            ("no_end", PlanBoardText.noEnd), ("when_lever", PlanBoardText.whenLever), ("no_date", PlanBoardText.noDate),
            ("swap_title", PlanBoardText.swapTitle), ("keep_note", PlanBoardText.keepNote),
            ("other_exercises", PlanBoardText.otherExercises),
            ("known_condition", TrainingFlagshipText.knownCondition),
            ("known_condition_caption", TrainingFlagshipText.knownConditionCaption),
            ("pulse_question", TrainingFlagshipText.pulseQuestionTitle), ("pulse_caption", TrainingFlagshipText.pulseCaption),
            ("yes", TrainingFlagshipText.yes), ("no", TrainingFlagshipText.no), ("done", TrainingFlagshipText.markDone),
            ("if_then_note", PlanIntentText.ifThenNote), ("not_yet", String(localized: "Not yet")),
            ("lean_note", String(localized: "A lean adds to the plan rather than taking anything out.")),
            ("run_for_weeks", String(localized: "Run for a set number of weeks")),
            ("weeks_last_lighter", String(localized: "\(9001) weeks, the last one lighter")),
            ("by_date", String(localized: "By a date")), ("date_matters", String(localized: "The date matters to me")),
            ("urgency_note", String(localized: "A long-term goal keeps a calm pace. A date that matters makes the plan say more often how it is going.")),
            ("build_title", String(localized: "Build a plan")),
            // Rounds 2 and 3 (2026-12-08). "{0}" and "{1}" stand where Android puts the words in.
            ("experience_title", PlanBoardText.experienceTitle), ("import_hint", PlanBoardText.importHint),
            ("proven_system", PlanBoardText.provenSystem), ("proven_system_caption", PlanBoardText.provenSystemCaption),
            ("templates_title", PlanBoardText.templatesTitle), ("templates_note", PlanBoardText.templatesNote),
            ("needs", PlanBoardText.needs("{0}")), ("missing_at_place", PlanBoardText.missingAtPlace("{0}")),
            ("own_plan_title", PlanBoardText.ownPlanTitle), ("own_plan_message", PlanBoardText.ownPlanMessage),
            ("own_plan_confirm", PlanBoardText.ownPlanConfirm), ("drop_template", PlanBoardText.dropTemplate),
            ("life_state_title", PlanBoardText.lifeStateTitle), ("life_state_caption", PlanBoardText.lifeStateCaption),
            ("pregnant", TrainingFlagshipText.pregnant), ("after_birth", TrainingFlagshipText.afterBirth),
            ("coach_heard", PlanBoardText.coachHeard("{0}")), ("coach_heard_caption", PlanBoardText.coachHeardCaption),
            ("eating_suggestion", PlanBoardText.eatingSuggestion("{0}")),
            ("rest_day", PlanBoardText.restDay), ("key_run", PlanBoardText.keyRun), ("run", PlanBoardText.run),
            ("move_hint", PlanBoardText.moveHint), ("drop_here", PlanBoardText.dropHere),
            ("last_time", PlanBoardText.lastTime("{0}")), ("target", PlanBoardText.target("{0}")),
            ("rests_notice", PlanBoardText.restsNotice("{0}")), ("strength_plan", String(localized: "Strength plan")), ("adjust_title", PlanBoardText.adjustTitle),
            ("save_changes", PlanBoardText.saveChanges), ("adjust_note", PlanBoardText.adjustNote), ("no_day", String(localized: "No day")),
            ("tell_coach", PlanBoardText.tellCoach), ("tell_coach_caption", PlanBoardText.tellCoachCaption),
            ("tell_coach_prompt", PlanBoardText.tellCoachPrompt), ("coach_data_line", PlanBoardText.coachDataLine),
            ("coach_title", PlanBoardText.coachTitle), ("my_wish", PlanBoardText.myWish),
            ("coach_recommendation", PlanBoardText.coachRecommendation), ("coach_filled", PlanBoardText.coachFilled),
            ("lighter_title", PlanBoardText.lighterTitle), ("lighter_body", PlanBoardText.lighterBody("{0}")),
            ("lighter_take", PlanBoardText.lighterTake), ("test_title", PlanBoardText.testTitle),
            ("test_body", PlanBoardText.testBody), ("test_change", PlanBoardText.testChange("{0}", "{1}")),
            ("test_take", PlanBoardText.testTake), ("test_keep", PlanBoardText.testKeep),
            ("still_hurts_title", PlanBoardText.stillHurtsTitle("{0}")), ("still_hurts_body", PlanBoardText.stillHurtsBody),
            ("still_hurts_yes", PlanBoardText.stillHurtsYes), ("still_hurts_no", PlanBoardText.stillHurtsNo),
            ("adjust_plan", PlanBoardText.adjustPlan), ("not_today", PlanBoardText.notToday),
            ("no_reason", PlanBoardText.noReason), ("if_then_title", PlanBoardText.leverTitle(.ifThen)),
        ] { t[key] = value }
        for reason in PlanSkipReason.allCases { t["skip.\(reason.rawValue)"] = PlanBoardText.skipReason(reason) }
        for sign in TrainingSafety.WarningSign.allCases { t["sign.\(sign.rawValue)"] = TrainingFlagshipText.warningSign(sign) }
        return t
    }
}
