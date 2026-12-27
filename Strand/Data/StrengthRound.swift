import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// What the second strength round offers and asks, read once for both phones (the core on Android compiles this file):
/// the day made easier, a lighter spell for a lift that stands still, a set more or less for a muscle, the questions
/// after a session, and the changes a session suggests to its routine.
///
/// Every answer is stored here too. Nothing changes without one, everything taken can be taken back, and no routine
/// is written except by a structure change, which leaves a `TrainingChange`.
enum StrengthRound {
    struct Offers: Encodable, Equatable {
        var day: StrengthDayOffer?
        var stalls: [ExerciseStall.Offer] = []
        var doses: [MuscleDoseOffer] = []
        /// The week of a plan whose sets rise, nil for any other plan.
        var week: VolumeRamp.Week?
        /// The week after it, as this week's sessions and answers leave it so far.
        var nextWeek: VolumeRamp.Week?
        /// What is in force today and can be taken back.
        var dayTaken: StrengthAdjustments.DayChoice?
        var eased: [StrengthAdjustments.EasedExercise] = []
        var changedDoses: [StrengthAdjustments.MuscleDose] = []
    }

    /// Days of answers and sessions the dose rules look at when no block sets a start.
    static let feedbackDays = 42

    static func offers(store: WhoopStore, history: ResolvedStrengthHistory, now: Date = Date()) async -> Offers {
        let today = TrainingBlockState.dayKey(now), nowTs = Int(now.timeIntervalSince1970)
        let adjustments = TrainingPreferences.strengthAdjustments
        let plan = (try? await store.trainingPlan(weekStartsOn: .monday)) ?? .init()
        let library = (try? await store.trainingExercises()) ?? []
        let byId = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let workouts = (try? await store.nativeWorkouts(from: nowTs - 400 * 86_400, to: nowTs + 86_400)) ?? []
        var out = Offers(dayTaken: adjustments.days[today],
                         eased: adjustments.easedExercises.filter { $0.from <= today && today <= $0.through },
                         changedDoses: adjustments.doses)
        out.day = await dayOffer(store: store, plan: plan, workouts: workouts, today: today, now: now,
                                 adjustments: adjustments)
        guard let program = ((try? await store.trainingPrograms()) ?? []).first(where: { $0.isActive && $0.kind == .strength })
        else { return out }
        let routines = plan.routines.filter { $0.programId == program.id }
        let dieting = LighterWeekReading.dieting(UserDefaults.standard.string(forKey: DietPlan.storageKey))
        let offset = TimeZone.current.secondsFromGMT(for: now)
        let wholePlan = TrainingBlockState.resolve(program: program, today: today)?.isDeload == true
            || LighterWeekReading.offer(program: program, routines: routines, library: library, workouts: history.workouts,
                                        templates: history.templates,
                                        dietPlanJSON: UserDefaults.standard.string(forKey: DietPlan.storageKey),
                                        today: today, tzOffsetSeconds: offset) != nil
        var seen = Set<String>()
        let lifts = routines.flatMap(\.exercises).filter { line in
            // A training max has its own way back, and an exercise without weight has no estimate to stand still.
            (line.progression?.policy ?? .off) != .trainingMax && byId[line.exerciseId]?.mode == .weightReps
                && seen.insert(line.exerciseId).inserted
        }.map(\.exerciseId)
        out.stalls = ExerciseStall.evaluate(exercises: lifts.map { id in
            (id: id, sessions: LighterWeekReading.sessions(of: id, library: library, workouts: history.workouts,
                                                           templates: history.templates, tzOffsetSeconds: offset))
        }, today: today, dieting: dieting, wholePlanLighter: wholePlan, adjustments: adjustments)

        let answers = (try? await store.muscleFeedback()) ?? []
        let slots = VolumeRamp.slots(routines: routines, schedule: program.schedule, exercises: byId)
        let doses = adjustments.doses(of: program.id)
        if let block = program.block, block.volumeRamp != nil, let start = block.startedOn {
            let counts = VolumeRamp.sets(slots, deltas: doses)
            let dosed = slots.map {
                VolumeRamp.Slot(lineId: $0.lineId, muscleId: $0.muscleId, sets: counts[$0.lineId] ?? $0.sets, perWeek: $0.perWeek)
            }
            let base = VolumeRamp.weeklySets(dosed)
            let readings = MuscleFeedback.readings(workouts: workouts, answers: answers, exercises: byId, since: start,
                                                   day: StrengthDraftBuilder.day)
            out.week = VolumeRamp.week(block: block, today: today, baseSets: base, readings: readings)
            out.nextWeek = VolumeRamp.week(block: block, today: StudioDay.add(today, 7), baseSets: base, readings: readings)
        } else if !wholePlan {
            // A dose is offered from what the wearer answered, never from the log alone: a set count is not changed
            // because somebody lifted a little less twice.
            let since = StudioDay.add(today, -feedbackDays)
            let answered = Set(answers.filter { $0.day >= since }.map(\.id))
            let readings = MuscleFeedback.readings(workouts: workouts.filter { workout in
                MuscleFeedback.toAsk(workout, exercises: byId).contains { answered.contains("\(workout.id.uuidString)|\($0)") }
            }, answers: answers, exercises: byId, since: since, day: StrengthDraftBuilder.day)
            out.doses = MuscleDoseOffer.evaluate(
                programId: program.id, readings: readings, weeklySets: VolumeRamp.weeklySets(slots), accepted: doses,
                experience: experience(of: program), answered: Set(adjustments.answered.keys))
        }
        return out
    }

    /// The wearer's experience as the plan's builder asked for it, "a while" without an answer.
    static func experience(of program: TrainingProgram) -> TrainingExperience {
        program.block?.volumeRamp?.experience ?? .intermediate
    }

    private static func dayOffer(store: WhoopStore, plan: TrainingPlan, workouts: [NativeWorkout], today: String, now: Date,
                                 adjustments: StrengthAdjustments) async -> StrengthDayOffer? {
        guard let advice = TrainingGuidanceAdviceStore.load(day: today), advice.state == .ready else { return nil }
        let calendarDay = Calendar.current.component(.weekday, from: now)
        let weekday = TrainingWeekday(rawValue: calendarDay == 1 ? 7 : calendarDay - 1) ?? .monday
        let planned = plan.routines(day: today, weekday: weekday)
        let open = Set(PlannedToday.openRoutineIds(planned.map(\.id), day: today, workouts: workouts))
        let limits = TrainingDayLimits.load(day: today)
        // A followed Studio plan has its own offer for the day (`StudioController.morningOffer`).
        let studio = (try? await store.activeStudioPlan())?.plan
        return StrengthDayOffer.evaluate(
            today: today, routines: planned.filter { open.contains($0.id) },
            advice: MorningAdviceLevel(rawValue: advice.stance.rawValue),
            lane: advice.limitedLane.flatMap { MorningAdviceLane(rawValue: $0.rawValue) },
            illness: TrainingGuidancePrefs.illnessRaised, studioCovers: studio != nil,
            alreadyLighter: limits?.lightWeek == true, adjustments: adjustments)
    }

    // MARK: Answers

    static func change(_ body: (inout StrengthAdjustments) -> Void) {
        var value = TrainingPreferences.strengthAdjustments
        body(&value)
        TrainingPreferences.setStrengthAdjustments(value)
    }

    /// The lighter day taken at the start of a session: fewer sets, a lighter weight or both. A lighter weight is kept
    /// with the day, so that it is not where the next session starts.
    static func takeLighterDay(_ draft: inout WorkoutDraft, choice: StrengthAdjustments.DayChoice,
                               equipmentIds: (NativeWorkoutExercise) -> [String]) {
        GymCoach.applyLighterDay(to: &draft, choice: choice,
                                 stepKg: { TrainingPreferences.weightStep(for: equipmentIds($0)) },
                                 loads: { TrainingPreferences.ownedLoads(for: equipmentIds($0)) })
        guard choice.easesWeight else { return }
        let day = StrengthDraftBuilder.dayString(Date(timeIntervalSince1970: TimeInterval(draft.startedAt)))
        change { $0.take(day: day, choice: choice) }
    }

    // MARK: After a session

    struct Question: Encodable, Equatable {
        let muscleId: String
        /// How the muscle did against its own last sessions, read from the log; the wearer may say otherwise.
        let measured: MuscleFeedback.Performance?
        let answer: MuscleSessionFeedback?
    }

    /// The muscles a session asks about, most sets first, each with what is known and answered already.
    static func questions(store: WhoopStore, workoutId: UUID) async -> [Question] {
        guard let (workout, all) = await session(store: store, id: workoutId) else { return [] }
        let byId = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let answers = ((try? await store.muscleFeedback()) ?? []).filter { $0.workoutId == workoutId }
        return MuscleFeedback.toAsk(workout, exercises: byId).map { muscle in
            Question(muscleId: muscle, measured: MuscleFeedback.performance(of: muscle, in: workout, earlier: all, exercises: byId),
                     answer: answers.first { $0.muscleId == muscle })
        }
    }

    /// Everything the page after a session shows, worded: the muscles with what was answered, what follows from it, and
    /// the structural differences to its routine. Nil when the session is not in the store.
    static func afterSession(store: WhoopStore, workoutId: UUID, history: ResolvedStrengthHistory,
                             now: Date = Date()) async -> StrengthAfterSession? {
        guard let (workout, _) = await session(store: store, id: workoutId) else { return nil }
        let asked = await questions(store: store, workoutId: workoutId)
        let update = await structure(store: store, workoutId: workoutId)
        let offers = await offers(store: store, history: history, now: now)
        let library = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return StrengthAfterSession(workout: workout, day: StrengthDraftBuilder.day(workout), questions: asked,
                                    structure: update, offers: offers) { StrengthRoundText.exercise($0, in: library) }
    }

    static func cards(store: WhoopStore, history: ResolvedStrengthHistory, now: Date = Date()) async -> StrengthRoundCards {
        let library = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return StrengthRoundCards(await offers(store: store, history: history, now: now)) {
            StrengthRoundText.exercise($0, in: library)
        }
    }

    static func structure(store: WhoopStore, workoutId: UUID) async -> RoutineStructureUpdate {
        guard let (workout, _) = await session(store: store, id: workoutId) else { return RoutineStructureUpdate(changes: []) }
        let routines = ((try? await store.trainingRoutines()) ?? []).filter { workout.routineIds.contains($0.id) }
        // A Studio plan writes its own routines anew; its changes belong to the plan, not to the routine.
        let programs = (try? await store.trainingPrograms()) ?? []
        let own = routines.filter { routine in
            programs.first { $0.id == routine.programId }.map(StudioPlanSync.isCarrier) != true
        }
        let day = StrengthDraftBuilder.day(workout)
        let eased = own.contains { routine in
            RoutineStructureUpdate.setsAreEased(workout, program: programs.first { $0.id == routine.programId },
                                                adjustments: TrainingPreferences.strengthAdjustments, day: day)
        }
        return RoutineStructureUpdate.make(workout: workout, routines: own, setsAreEased: eased)
    }

    /// Takes the chosen changes into the routines. The record that takes them back, nil when nothing changed or the
    /// store refused.
    static func applyStructure(store: WhoopStore, workoutId: UUID, chosen: Set<String>, now: Date = Date()) async -> UUID? {
        guard let (workout, _) = await session(store: store, id: workoutId) else { return nil }
        let update = await structure(store: store, workoutId: workoutId)
        let routines = (try? await store.trainingRoutines()) ?? []
        let at = Int(now.timeIntervalSince1970)
        let after = update.apply(chosen, workout: workout, routines: routines, now: at)
        guard !after.isEmpty else { return nil }
        let change = TrainingChange(at: at, source: .workout, routinesBefore: routines.filter { r in after.contains { $0.id == r.id } },
                                    routinesAfter: after)
        return (try? await store.applyTrainingChange(change)) == nil ? nil : change.id
    }

    private static func session(store: WhoopStore, id: UUID) async -> (NativeWorkout, [NativeWorkout])? {
        let now = Int(Date().timeIntervalSince1970)
        let all = (try? await store.nativeWorkouts(from: now - TrainingHistoryWindow.allDays * 86_400, to: now + 86_400)) ?? []
        return all.first { $0.id == id }.map { ($0, all) }
    }

    // MARK: Training max

    /// Strength training beside running or cycling, for the phase the next race of the followed plan sets, or the one
    /// asked for. A preview: `createEndurance` makes the routines.
    static func endurance(store: WhoopStore, _ ask: EnduranceAsk, now: Date = Date()) async -> StrengthEndurancePage {
        let today = TrainingBlockState.dayKey(now)
        var days = ask.daysToRace
        if days == nil, let race = (try? await store.activeStudioPlan())?.plan?.goals.anchorEvent(today: today)?.dueDay {
            days = StudioDay.days(from: today, to: race)
        }
        let own = EnduranceStrength.phase(daysToRace: days), phase = ask.phase ?? own
        let library = Dictionary(((try? await store.trainingExercises()) ?? []).map { ($0.id, $0) },
                                 uniquingKeysWith: { a, _ in a })
        let at = Int(now.timeIntervalSince1970)
        var routines = EnduranceStrength.routines(ask.sport, phase: phase, gear: ask.gear, library: library,
                                                  titles: ask.titles ?? StrengthRoundText.enduranceTitles(ask.sport), now: at)
        if ask.mobility {
            routines.append(EnduranceStrength.mobilityRoutine(
                ask.sport, library: library, title: ask.titles?.last ?? StrengthRoundText.mobilityTitle(ask.sport), now: at))
        }
        return StrengthEndurancePage(phase: phase, ownPhase: own, daysToRace: days, routines: routines,
                                     prescription: EnduranceStrength.prescription(ask.sport, phase: phase), library: library)
    }

    /// Saves the routines of a preview to the library, and with them the record that takes them back.
    static func createEndurance(store: WhoopStore, _ page: StrengthEndurancePage, now: Date = Date()) async -> UUID? {
        guard !page.routines.isEmpty else { return nil }
        let change = TrainingChange(at: Int(now.timeIntervalSince1970), source: .offer, routinesAfter: page.routines)
        return (try? await store.applyTrainingChange(change)) == nil ? nil : change.id
    }

    struct EnduranceAsk: Equatable {
        var sport: EnduranceStrength.Sport = .running
        /// Nil: the phase the race sets, the time far from one without a race.
        var phase: EnduranceStrength.Phase?
        var gear: EnduranceStrength.Gear = .gym
        var mobility = true
        var daysToRace: Int?
        var titles: [String]?
    }

    struct TrainingMaxView: Encodable, Equatable {
        /// The estimated one-rep max as a range, from the best set of the last 90 days.
        let range: OneRepMaxRange?
        /// Where a training max would start.
        let suggestedKg: Double?
        /// Where the wave stands, for an exercise that has one.
        let state: TrainingMaxPlan.State?
        let sets: [RoutineSetPlan]
    }

    /// The same for an exercise named by its id, read from the store.
    static func trainingMax(store: WhoopStore, history: ResolvedStrengthHistory, exerciseId: String, plan: TrainingMaxPlan?,
                            now: Date = Date()) async -> TrainingMaxView? {
        let library = (try? await store.trainingExercises()) ?? [], at = Int(now.timeIntervalSince1970)
        guard let exercise = library.first(where: { $0.id == exerciseId }) else { return nil }
        let workouts = (try? await store.nativeWorkouts(from: at - TrainingHistoryWindow.allDays * 86_400, to: at + 86_400)) ?? []
        return trainingMax(exercise: exercise, plan: plan, performance: TrainingPerformanceHistory(
            native: workouts, resolved: history, exercises: library), now: now)
    }

    static func trainingMax(exercise: TrainingExercise, plan: TrainingMaxPlan?, performance: TrainingPerformanceHistory,
                            now: Date = Date()) -> TrainingMaxView {
        let adjustments = TrainingPreferences.strengthAdjustments
        let today = StrengthDraftBuilder.dayString(now)
        let step = TrainingPreferences.weightStep(for: exercise.equipmentIds)
        let entries = performance.entries(for: exercise.id)
        let recent = entries.filter { $0.startTs >= Int(now.timeIntervalSince1970) - 90 * 86_400 }
        let lifted: [(weightKg: Double, reps: Int)] = recent.flatMap(\.workingSets).compactMap { set in
            guard let kg = set.weightKg, let reps = set.completedReps else { return nil }
            return (weightKg: kg, reps: reps)
        }
        let range = exercise.mode == .weightReps ? OneRepMaxRange.best(of: lifted) : nil
        let state = plan.map { plan in
            plan.state(sessions: entries.filter {
                !adjustments.isLightSession(exercise.id, lifted: StrengthDraftBuilder.dayString(
                    Date(timeIntervalSince1970: TimeInterval($0.startTs))), today: today)
            }.compactMap(StrengthDraftBuilder.trainingMaxSession))
        }
        return TrainingMaxView(range: range, suggestedKg: TrainingMaxPlan.suggested(oneRepMaxKg: range?.middleKg, stepKg: step),
                               state: state, sets: state.flatMap { state in plan?.sets(for: state, stepKg: step) } ?? [])
    }
}
