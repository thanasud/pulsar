import Foundation
#if canImport(Combine)
import Combine
#endif
#if canImport(os)
import os
#endif
import StrandCore
import StrandTraining
import StrandAnalytics
import WhoopStore

// The Training Studio's one app-side model: it loads the active plan and the athlete profile, asks the core for
// strategies, validation, the audit and the forecast, and stores and activates plans. Every decision is the core's
// (`PlanSolver`, `PlanValidator`, `PlanAudit`, `PlanSimulation`, `StudioPlanSync`); this file only carries values
// between the store and the screens. It is shared: the iPhone's Studio pages hold one, and Android's shell reaches the
// same one through `CoreStudio` (NoopCoreJNI), with the core's reader answering `StudioRepository` (2026-12-11).
//
// Analysis migration required: no.

@MainActor
final class StudioController: ObservableObject {
    @Published private(set) var loaded = false
    @Published private(set) var active: StudioPlan?
    @Published private(set) var drafts: [StudioPlan] = []
    /// No Studio plan and hardly any training lately: the tab offers one workout first (`StudioFirstSteps.invites`).
    @Published private(set) var newcomer = false
    /// Today's open strength routines of the active plan (`StudioPlanSync.todayRoutines`), which its starts look their
    /// own session up in: the followed programme's open routines never hold them, because the carrier rests.
    @Published private(set) var todayRoutines: [TrainingRoutine] = []
    @Published private(set) var profile = AthleteProfile(computedFor: "")
    @Published private(set) var exercises: [TrainingExercise] = []
    /// The catalogue name of each lift the profile keys by `ExerciseIdentity` key, resolved once per load.
    private var liftNames: [String: String] = [:]
    /// Written by `solve` and `showRaceTimes` only.
    @Published var candidates: [StudioCandidate] = []
    @Published private(set) var solving = false
    @Published private(set) var forecast: StudioForecast?
    private var simulation = 0
    @Published private(set) var lastError: String?

    private(set) var history: [PlanSimulation.DailyLoad] = []

    /// The race page's finishing times by goal, which the forecast repeats (`StudioController+Race.swift`).
    var raceTimes: [String: TimeRange] = [:]
    /// The wearer's own hills, read once a day.
    var raceGradient: (day: String, value: PersonalGradient)?

    /// Where AgeLess prices a plan from: the wearer's age and sex, and their newest AgeLess week when there is one.
    struct AgeLessStart: Equatable {
        let age: Double
        let sex: HealthspanEngine.Sex
        let measured: HealthspanEngine.Inputs?
        /// The two answers of a wearer without an AgeLess of their own (round-2 plan C.P2.4).
        var answers: StudioAgeLess.Answers? = nil
        /// What stands between the wearer and an AgeLess of their own, or a provisional one.
        var countdown: StudioAgeLess.Countdown? = nil
    }
    @Published private(set) var ageLessStart: AgeLessStart?
    /// Gains already priced, by plan and version: the plan page and the strategy grid read them on every render.
    private var ageLessCache: [String: StudioAgeLess.Gain?] = [:]

    var today: String { StoreReader.localDayKey(Date()) }

    // MARK: Loading

    func load(repo: any StudioRepository) async {
        profileAge = repo.studioProfileAge
        guard let store = await repo.studioStore() else { loaded = true; return }
        async let exercises = repo.studioExercises()
        async let profile = AthleteModelPass.latest(store: store)
        let rows = (try? await store.studioPlans()) ?? []
        self.exercises = await exercises
        self.profile = await profile ?? AthleteProfile(computedFor: today)
        liftNames = [:]
        for key in self.profile.oneRepMax.keys where !self.exercises.contains(where: { $0.id == key }) {
            if let exercise = ExerciseIdentity.exercise(forKey: key, in: self.exercises) {
                liftNames[key] = ExerciseNameText.title(exercise)
            }
        }
        active = rows.first { $0.status == .active }?.plan
        drafts = rows.filter { $0.status == .draft }.compactMap(\.plan)
        await loadTodayRoutines(repo: repo)
        await loadFirstSteps(repo: repo)
        newcomer = active == nil && drafts.isEmpty ? await hardlyTrains(repo: repo) : false
        // The cardio lane's own load, the unit `PlanSimulation` prices the plan in (never the day strain).
        history = await repo.studioCardioLaneDailyLoads()
        if let active { await loadRaceTimes(active, repo: repo) }
        loaded = true
    }

    /// Reads today's open strength routines of the active plan again (after a logged or skipped session too).
    func loadTodayRoutines(repo: any StudioRepository) async {
        guard active != nil, let store = await repo.studioStore() else {
            if !todayRoutines.isEmpty { todayRoutines = [] }
            return
        }
        let open = StudioSessionText.routines(await StudioPlanSync.todayRoutines(store: store, today: today), of: active)
        if open != todayRoutines { todayRoutines = open }
    }

    /// Reads the AgeLess start once per screen: nil without an age or a sex in the profile.
    /// `age` is the exact age (`ExactAge`), as the AgeLess screens price with.
    func loadAgeLess(repo: any StudioRepository, age: Double, sexValue: String) async {
        guard age > 0, let sex = HealthspanEngine.Sex(profileValue: sexValue) else { ageLessStart = nil; return }
        let week = await HealthspanSnapshot.latestWeek(repo: repo, age: age, sex: sex)
        let gap = week == nil ? await HealthspanSnapshot.gap(repo: repo) : nil
        let answers = StudioAgeLess.Answers.decode(UserDefaults.standard.string(forKey: StudioAgeLess.Answers.settingsKey))
        let start = AgeLessStart(age: age, sex: sex, measured: week?.inputs, answers: answers,
                                 countdown: StudioAgeLess.countdown(gap: gap, coveredDays: week?.coveredDays))
        if start != ageLessStart { ageLessCache = [:] }
        ageLessStart = start
    }

    /// Stores a new wearer's two answers and prices the plans again from them.
    func saveAgeLessAnswers(_ answers: StudioAgeLess.Answers) {
        UserDefaults.standard.set(answers.encoded(), forKey: StudioAgeLess.Answers.settingsKey)
        guard var start = ageLessStart else { return }
        start.answers = answers
        ageLessCache = [:]
        ageLessStart = start
    }

    /// What a plan's usual week would do to AgeLess, through the one core reader (`StudioAgeLess.gain`), priced once
    /// per plan version and start.
    func ageLess(_ plan: StudioPlan) -> StudioAgeLess.Gain? {
        guard let start = ageLessStart else { return nil }
        let key = "\(plan.id)|\(plan.createdAt)|\(plan.updatedAt)|\(plan.engineVersion)|\(plan.strategy?.rawValue ?? "")"
        if let hit = ageLessCache[key] { return hit }
        let gain = StudioAgeLess.gain(plan: plan, profile: profile, measured: start.measured, answers: start.answers,
                                      age: start.age, sex: start.sex)
        ageLessCache[key] = gain
        return gain
    }

    // MARK: Engine

    /// The three strategies for a request, solved off the main thread (the search is bounded but not instant).
    func solve(_ request: StudioRequest) async {
        solving = true
        defer { solving = false }
        let catalog = exercises
        candidates = await Task.detached(priority: .userInitiated) {
            // One signpost interval per solve, for timing on a real phone in Instruments (round-2 plan A.6); the
            // simulator says nothing about an A12's speed.
            #if canImport(os)
            let signposter = OSSignposter(subsystem: "NOOP", category: "Studio")
            let interval = signposter.beginInterval("StudioSolve")
            defer { signposter.endInterval("StudioSolve", interval) }
            #endif
            return PlanSolver.solve(request, catalog: catalog, now: Int(Date().timeIntervalSince1970))
        }.value
        showRaceTimes()
    }

    func context(for plan: StudioPlan, limits: PlanLimits) -> ValidationContext {
        ValidationContext(catalogue: exercises, limits: limits, spared: plan.setup.spare, equipment: plan.setup.usableEquipment,
                          profile: profile, age: age, today: today)
    }

    /// The wearer's age from the profile, as the coach's tools read it (`coachProfile().age`); nil when unknown. The
    /// solver, the validator and the audit read it; it is never stored in a plan (round-2 plan E slice 6).
    var age: Int? { profileAge > 0 ? profileAge : nil }
    /// The profile's age as the host last gave it (`StudioRepository.studioProfileAge`), read on every load.
    private var profileAge = 0

    /// Every plan, whoever wrote it, passes the one validator before it is shown or stored.
    func validated(_ plan: StudioPlan, limits: PlanLimits) -> (plan: StudioPlan, findings: [StudioFinding]) {
        PlanValidator.validate(plan, context: context(for: plan, limits: limits))
    }

    func audit(_ plan: StudioPlan, limits: PlanLimits) -> StudioAudit {
        PlanAudit.audit(plan, context: context(for: plan, limits: limits))
    }

    /// The plan run forward on the cardio lane from today, from the wearer's own load history.
    func simulate(_ plan: StudioPlan) {
        simulation += 1
        let ticket = simulation
        Task { [profile, history, today, exercises, raceTimes] in
            let result = await Task.detached(priority: .userInitiated) {
                PlanSimulation.run(plan: plan, profile: profile, history: history, from: today, catalog: exercises,
                                   raceTimes: raceTimes)
            }.value
            // A later tap's forecast wins, whichever finishes first.
            if ticket == simulation { forecast = result }
        }
    }

    // MARK: Storing

    @discardableResult
    func saveDraft(_ plan: StudioPlan, repo: any StudioRepository) async -> Bool {
        guard let store = await repo.studioStore() else { return false }
        do {
            let saved = try await store.saveStudioPlan(plan, status: .draft)
            await load(repo: repo)
            return saved
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Stores the plan and takes it up: the plan before rests, followed programmes and the walking and running plans
    /// stand down (their settings keys are cleared here, the one thing the core cannot reach), the coming weeks are
    /// written and the Today and week readouts refresh. False when it could not be stored.
    @discardableResult
    func activate(_ plan: StudioPlan, repo: any StudioRepository) async -> Bool {
        guard let store = await repo.studioStore() else { return false }
        do {
            _ = try await store.saveStudioPlan(plan)
            _ = try await StudioPlanSync.activate(store: store, planId: plan.id, today: today)
            await applyEating(of: plan, repo: repo)
            if let kg = plan.goals.goals.first(where: { $0.kind == .weightLoss })?.targetWeightKg {
                await repo.studioAdoptWeightTarget(kg)
            }
            await repo.studioRefreshGuidance()
            await load(repo: repo)
            await repo.studioRemindersChanged()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// The nutrition card's goal becomes the eating plan when the plan is started (round 2 A.3), only while no eating
    /// plan exists: an existing one is changed on the food page, never behind the wearer's back. "Not now" writes
    /// nothing, and so does a missing weight (the card said so).
    private func applyEating(of plan: StudioPlan, repo: any StudioRepository) async {
        guard let eating = plan.setup.eating,
              DietPlan.decode(UserDefaults.standard.string(forKey: DietPlan.storageKey)) == nil,
              let diet = PlanEatingGoal.apply(eating, to: nil, today: today, weightKg: await repo.studioLatestWeightKg(),
                                              now: Int(Date().timeIntervalSince1970),
                                              strength: plan.setup.trainsStrength(plan.goals)),
              let raw = diet.encoded() else { return }
        UserDefaults.standard.set(raw, forKey: DietPlan.storageKey)
    }

    /// Saves an edit to the plan being followed and writes its coming weeks again. False when it could not be stored.
    @discardableResult
    func update(_ plan: StudioPlan, repo: any StudioRepository) async -> Bool {
        guard let store = await repo.studioStore() else { return false }
        do {
            _ = try await store.saveStudioPlan(plan)
            try await StudioPlanSync.refresh(store: store, today: today)
            await repo.studioRefreshGuidance()
            await load(repo: repo)
            await repo.studioRemindersChanged()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Puts the plan aside; done days stay.
    func rest(_ plan: StudioPlan, repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        do {
            try await StudioPlanSync.standDown(store: store, planId: plan.id, today: today)
        } catch {
            // Loading again would find the same plan and, for a lapsed first workout, end up here once more.
            lastError = error.localizedDescription
            return
        }
        await repo.studioRefreshGuidance()
        await load(repo: repo)
        await repo.studioRemindersChanged()
    }

    /// Archives a draft the wearer does not want.
    func discard(_ plan: StudioPlan, repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        _ = try? await store.setStudioPlanStatus(id: plan.id, .archived, now: Int(Date().timeIntervalSince1970))
        await load(repo: repo)
    }

    // MARK: Readouts

    func exerciseName(_ id: String) -> String {
        exercises.first { $0.id == id }.map { ExerciseNameText.title($0) } ?? liftNames[id] ?? StudioDrillText.keyName(id) ?? id
    }

    // MARK: A finished guided session

    /// Records a finished guided session as a manual workout through the one manual-workout path (S25), so it counts in
    /// the history, the load and the plan's done days like any logged session. Under a minute records nothing. `week`
    /// is the plan week the session was opened from (the plan page opens any week's); nil reads today's.
    func recordGuided(_ session: StudioSession, plan: StudioPlan?, week: Int? = nil, finish: StudioGuidedFinish,
                      repo: any StudioRepository) async {
        let now = Int(Date().timeIntervalSince1970)
        guard let row = StudioSessionRecord.workout(session, activeSeconds: finish.seconds, startTs: finish.startTs,
                                                    endTs: finish.endTs) else {
            // The next session must find the recorder free.
            if finish.sensors { SensorRecording.shared.discard() }
            return
        }
        await repo.studioSaveManualWorkout(row)
        if finish.sensors {
            if let store = await repo.studioStore(),
               let key = await SessionMeasures.key(startTs: row.startTs, sport: row.sport, store: store) {
                _ = try? await SensorRecording.shared.finish(for: key, endTs: row.endTs, store: store)
            }
            // Whatever happened, the next session starts with an empty recording.
            SensorRecording.shared.discard(startedBefore: row.endTs)
        }
        // Effort goes to the one session-RPE store, keyed by the workout's start like any rating of a manual workout.
        if let effort = finish.effort {
            await repo.studioRecordSessionRPE(Double(effort), startTs: row.startTs, sport: row.sport, ratedAtTs: now)
        }
        guard let plan else { return }
        await recordAnswers(StudioCompletionAnswers(effort: nil, feeling: finish.feeling, length: finish.length,
                                                    sore: finish.sore, liked: finish.liked),
                            session: session, plan: plan, week: week, repo: repo)
    }

    /// The completion screen's answers for a session of the plan, and its planned row marked done in its own week.
    /// Shared by the guided session and the strength logger's path (S51).
    func recordAnswers(_ answers: StudioCompletionAnswers, session: StudioSession, plan: StudioPlan, week: Int?,
                       repo: any StudioRepository) async {
        let now = Int(Date().timeIntervalSince1970)
        guard let store = await repo.studioStore() else { return }
        let finish = answers
        if let feeling = finish.feeling {
            try? await store.upsertStudioFeedback(.feeling(planId: plan.id, day: today, session: session,
                                                           value: feeling, createdAt: now))
        }
        if let length = finish.length {
            try? await store.upsertStudioFeedback(.length(planId: plan.id, day: today, session: session,
                                                          tooLong: length > 0, createdAt: now))
        }
        if !finish.sore.isEmpty { markSore(finish.sore, plan: plan) }
        for (id, likes) in finish.liked {
            try? await store.upsertStudioFeedback(.exercise(id, planId: plan.id, day: today, likes: likes, createdAt: now))
        }
        await loadFeedback(repo: repo)
        // The planned row of this session in its own week is done, so the week and the next recap count it.
        if let week = week ?? plan.weekIndex(of: today),
           var entry = try? await store.plannedDay(id: StudioMaterialize.rowId(planId: plan.id, week: week,
                                                                             sessionId: session.id)),
           entry.status != .done {
            entry.status = .done
            entry.completionEvidence = "wearer"
            try? await store.upsertPlannedDays([entry])
        }
    }

    /// What the screen after a guided session says: this week's done sessions and the plan's done count come from the
    /// plan's stored rows, the rest from the plan and the player (`StudioSessionRecap`).
    func recap(_ session: StudioSession, plan: StudioPlan, week sessionWeek: Int? = nil, player: GuidedPlayer?,
               repo: any StudioRepository) async -> StudioSessionRecap {
        var doneThisWeek = Set<String>()
        var doneBefore = 0
        let week = sessionWeek ?? plan.weekIndex(of: today)
        // Through the plan's end, so a later week's sessions done ahead count as well.
        let end = StudioDay.add(plan.startDay, plan.totalWeeks * 7)
        if let store = await repo.studioStore(),
           let rows = try? await store.plannedDays(from: plan.startDay, to: max(today, end), source: .studio) {
            for row in rows where StudioMaterialize.belongs(row, to: plan.id) && row.status == .done {
                doneBefore += 1
                let rowWeek = StudioMaterialize.week(ofRow: row, planId: plan.id)
                if let rowWeek, rowWeek == week {
                    doneThisWeek.insert(String(row.id.dropFirst("studio:\(plan.id):\(rowWeek):".count)))
                }
            }
        }
        return StudioSessionRecap.make(plan: plan, session: session, day: today, week: week,
                                       seconds: player?.totalSeconds ?? 0,
                                       player: player, doneThisWeek: doneThisWeek, doneBefore: doneBefore)
    }

    // MARK: What the wearer said (round-2 plan B.2)

    /// The wearer's answers of the last six weeks, summed up by the core (`StudioFeedbackSummary`).
    @Published private(set) var feedback = StudioFeedbackSummary.make([], today: "")
    /// The offer after a sore spot was named, until taken or kept.
    @Published private(set) var spareOffer: StudioOffer?

    func loadFeedback(repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        let rows = (try? await store.studioFeedback(
            from: StudioDay.add(today, -StudioFeedbackSummary.feelingWindowDays), to: today)) ?? []
        let summary = StudioFeedbackSummary.make(rows, today: today)
        if summary != feedback { feedback = summary }
    }

    /// Marks the parts in the body-care record (the planner's 14 days, asked about after) and offers the next two
    /// weeks without what loads them.
    func markSore(_ parts: Set<BodyCare.Part>, plan: StudioPlan) {
        let marks = BodyCare.decode(UserDefaults.standard.string(forKey: BodyCare.settingsKey))
        let current = Set(BodyCare.active(marks, today: today).map(\.part))
        let marked = BodyCare.marking(current.union(parts), in: marks, today: today)
        if marked != marks { UserDefaults.standard.set(BodyCare.encode(marked), forKey: BodyCare.settingsKey) }
        spareOffer = PlanFeedback.spareOffer(plan: plan, today: today, parts: parts, library: exercises)
            .flatMap { StudioOfferMemory.answered($0.id) ? nil : $0 }
    }

    /// Stores "like it" or "don't like it" for an exercise. The plan change rides on the session editor's save: a
    /// liked exercise joins the plan's picks (`StudioPlan.liking`), a disliked one is swapped through the swap sheet
    /// for every week and left out of later solves.
    func rate(exercise id: String, likes: Bool, plan: StudioPlan, repo: any StudioRepository) async {
        let now = Int(Date().timeIntervalSince1970)
        if let store = await repo.studioStore() {
            try? await store.upsertStudioFeedback(.exercise(id, planId: plan.id, day: today, likes: likes, createdAt: now))
        }
        await loadFeedback(repo: repo)
    }

    /// Offers from the wearer's answers: another kind for one that keeps feeling rough, a shorter or longer session
    /// said too long or too short twice, and the sore-spot offer. Answered offers do not come back.
    func answerOffers(for plan: StudioPlan) -> [StudioOffer] {
        var out: [StudioOffer] = []
        if let spareOffer { out.append(spareOffer) }
        let marks = BodyCare.decode(UserDefaults.standard.string(forKey: BodyCare.settingsKey))
        if let other = PlanFeedback.otherKindOffer(plan: plan, today: today, summary: feedback, bodyCare: marks) {
            out.append(other)
        }
        for id in feedback.lengthSessions {
            if let offer = PlanFeedback.lengthOffer(plan: plan, sessionId: id, summary: feedback, today: today,
                                                    profile: profile) { out.append(offer) }
        }
        return out.filter { !StudioOfferMemory.answered($0.id) }
    }

    /// Reasons from the rest of the app for today's lighter-day offer (round-2 plan C.P6): last night's alcohol or
    /// stress in the journal, cycle symptoms, a sleep debt. Read once per screen through `StudioAppSignals`.
    @Published private(set) var appSignals: [PlanAdaptation.Because] = []

    func loadAppSignals(repo: any StudioRepository) async {
        guard let store = await repo.studioStore() else { return }
        let journal = await repo.studioJournalEntries(days: 3)
        let cycle = await CycleLog.read(store: store, from: today, to: today)[today]?.symptoms ?? []
        let debt = await SleepDebtRead.check(reader: repo.studioStoreReader(store)) != nil
        let signals = StudioAppSignals.signals(journal: journal, cycleSymptomsToday: cycle, sleepDebt: debt, today: today)
        if signals != appSignals { appSignals = signals }
    }

    /// Up to two later sessions of this week the wearer may do today instead (`PlanFeedback.todayChoices`).
    func todayChoices(for plan: StudioPlan, advice: MorningAdviceReading?) -> [StudioOffer] {
        let level = advice.flatMap { MorningAdviceLevel(rawValue: $0.stance.rawValue) }
        let library = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return PlanFeedback.todayChoices(plan: plan, today: today, advice: level, library: library)
            .filter { !StudioOfferMemory.answered($0.id) }
    }

    // MARK: The living plan's offers

    /// Today's offer from the morning advice, through the one reader (`PlanAdaptation.morningOffer`), or nil when the
    /// advice changes nothing, the night is not scored yet, or the wearer already answered this offer.
    func morningOffer(for plan: StudioPlan, advice: MorningAdviceReading?, illness: Bool) -> StudioOffer? {
        guard let advice, advice.state != .waitingForNight, let week = currentWeekIndex(of: plan),
              let level = MorningAdviceLevel(rawValue: advice.stance.rawValue) else { return nil }
        let lane = advice.limitedLane.flatMap { MorningAdviceLane(rawValue: $0.rawValue) }
        let library = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // The parts the wearer marked to spare reach the Studio's morning offer too, not only the old planner (S25).
        let spared = Set(BodyCare.active(BodyCare.decode(UserDefaults.standard.string(forKey: BodyCare.settingsKey)),
                                         today: today).map(\.part))
        guard let offer = PlanAdaptation.morningOffer(today: today, plan: plan, weekIndex: week, advice: level,
                                                      bodyCareSpared: spared, illness: illness, lane: lane,
                                                      library: library, signals: appSignals),
              !StudioOfferMemory.answered(offer.id) else { return nil }
        return offer
    }

    /// A session of the last days that was not done and still fits, offered once. Read by `loadMissed`.
    @Published private(set) var missed: StudioOffer?

    /// Looks for a session worth moving (`PlanAdaptation.missedSession`) and where it still fits this week.
    func loadMissed(_ plan: StudioPlan, repo: any StudioRepository) async {
        var found: StudioOffer?
        let from = StudioDay.add(today, -PlanAdaptation.missedWindowDays)
        if currentWeekIndex(of: plan) != nil, let store = await repo.studioStore() {
            // The whole plan week, since what is done already decides which easy session may give way.
            let rows = (try? await store.plannedDays(from: StudioDay.add(today, -7), to: StudioDay.add(today, 7),
                                                     source: .studio)) ?? []
            let trained = Set(await repo.studioWorkoutRows(days: PlanAdaptation.missedWindowDays + 2).map {
                StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs)))
            }.filter { $0 >= from })
            if let open = PlanAdaptation.missedSession(rows: rows, plan: plan, today: today, trainedDays: trained) {
                let done = Set(rows.filter {
                    $0.status == .done && StudioMaterialize.week(ofRow: $0, planId: plan.id) == open.weekIndex
                }.map { String($0.id.dropFirst(StudioMaterialize.rowId(planId: plan.id, week: open.weekIndex, sessionId: "").count)) })
                found = PlanAdaptation.replanMissed(plan: plan, weekIndex: open.weekIndex, missed: open.sessionId,
                                                    today: today, doneIds: done,
                                                    library: Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
            }
        }
        if found != missed { missed = found }
    }

    /// The missed session's offer, unless answered. Today's own advice goes first: one question about today at a time.
    func missedOffer(for plan: StudioPlan, advice: MorningAdviceReading?, illness: Bool) -> StudioOffer? {
        guard let missed, !illness, !StudioOfferMemory.answered(missed.id),
              morningOffer(for: plan, advice: advice, illness: illness) == nil else { return nil }
        return missed
    }

    /// "Your week" (round 2 B.4.2): the week just ending or just ended, from Sunday 17:00 through the first three days
    /// of the next week, until answered.
    struct WeekBehind: Equatable {
        let id: String
        let recap: StudioWeekRecap
        /// The smaller next week, offered only when the review says to fit the plan to the week.
        let offer: StudioOffer?
        var review: WeekReview.Review { recap.review }
        /// The week the weekly answer changes: the one after the recap's.
        var nextWeek: Int { recap.weekIndex + 1 }
    }

    /// The weekly answer given on the card and what it would change; nil offer means the plan stays as it is.
    struct WeekAnswered: Equatable {
        let answer: PlanFeedback.WeekAnswer
        let offer: StudioOffer?
    }

    /// Where a newcomer's first plan stands (`StudioController+FirstSteps.swift`), nil for every other plan.
    @Published var firstSteps: StudioFirstState?

    @Published private(set) var weekBehind: WeekBehind?
    @Published private(set) var weekAnswered: WeekAnswered?

    /// Reads the week through the one core reader (`StudioWeekRecap`, over `PlanAdaptation.weekReview`): days with any
    /// recorded session against the days the plan had sessions on.
    func loadWeekBehind(_ plan: StudioPlan, repo: any StudioRepository, now: Date = Date()) async {
        let minute = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
        var showing = StudioWeekRecap.showing(plan: plan, today: today, minuteOfDay: minute)
        #if DEBUG
        // `--demo-your-week` shows the card on any day for screenshots: the week before, or the first week.
        if CommandLine.arguments.contains("--demo-your-week"), showing == nil {
            showing = max(0, (currentWeekIndex(of: plan) ?? 0) - 1)
        }
        #endif
        guard let week = showing else {
            weekBehind = nil
            return
        }
        let id = "weekReview:\(plan.id):\(week)"
        guard !StudioOfferMemory.answered(id) else { weekBehind = nil; return }
        let from = plan.weekStart(week), to = StudioDay.add(from, 6)
        let days = Set(await repo.studioWorkoutRows(days: 21).map {
            StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs)))
        }.filter { $0 >= from && $0 <= to })
        guard let recap = StudioWeekRecap.make(plan: plan, weekIndex: week, doneDays: days.count, today: today) else {
            weekBehind = nil
            return
        }
        // The smaller week answers a week with nothing done; it replaces the week the wearer is in or about to start.
        let target = min(week + 1, plan.totalWeeks - 1)
        let offer = recap.review.second == .fitToWeek && target > week
            ? PlanAdaptation.weeklyOffer(plan: plan, weekIndex: target, review: recap.review).first { $0.kind == .nextWeek }
            : nil
        let behind = WeekBehind(id: id, recap: recap, offer: offer)
        if behind != weekBehind { weekAnswered = nil }
        weekBehind = behind
        let shown = motivePick(plan, week: from, trained: !days.isEmpty)
        if let shown {
            weekMotive = await motiveLine(shown.motive, ownWhy: shown.ownWhy, plan: plan, from: from, to: to, repo: repo)
        } else {
            weekMotive = nil
        }
        await loadWeekPace(from: from, to: to, repo: repo)
    }

    /// The reason the week's card shows (round-2 plan C.P2.6), rotated by `StudioMotiveRotation` and recorded on the
    /// device; nil without reasons.
    @Published private(set) var weekMotive: String?

    private func motivePick(_ plan: StudioPlan, week: String, trained: Bool) -> (motive: StudioMotive?, ownWhy: String?)? {
        let own = StudioMotive.ownWhy(plan.ownWhy)
        let defaults = UserDefaults.standard
        var history = StudioMotiveRotation.decode(defaults.string(forKey: StudioMotiveRotation.settingsKey))
        let mine = StudioMotiveRotation.history(of: plan.id, in: history)
        let pick: StudioMotive?
        if let shown = mine.first(where: { $0.week == week }) {
            pick = shown.motive
        } else {
            guard case .some(let next) = StudioMotiveRotation.next(motives: plan.motives ?? [], hasOwnWhy: own != nil,
                                                                  history: mine) else { return nil }
            pick = next
        }
        history = StudioMotiveRotation.record(.init(motive: pick, week: week, kept: trained, planId: plan.id),
                                              in: history)
        defaults.set(StudioMotiveRotation.encode(history), forKey: StudioMotiveRotation.settingsKey)
        return (pick, own)
    }

    /// The reason read against the wearer's own data where the app holds it (round-2 plan C.P2.6, S48): the week's
    /// sleep or day stress beside the plan's first week, the days to the race; every other reason as the wearer gave it.
    private func motiveLine(_ motive: StudioMotive?, ownWhy: String?, plan: StudioPlan, from: String, to: String,
                            repo: any StudioRepository) async -> String? {
        let firstFrom = plan.weekStart(0), firstTo = StudioDay.add(plan.weekStart(0), 6)
        let isFirst = firstFrom == from
        switch motive?.measure {
        case .sleepHours?:
            func hours(_ a: String, _ b: String) async -> Double? {
                var byDay: [String: Double] = [:]
                for d in await repo.studioDailyMetrics(fromDay: a, toDay: b) where byDay[d.day] == nil {
                    if let m = d.totalSleepMin, m > 0 { byDay[d.day] = m / 60 }
                }
                return StudioMotiveReading.weekMean(Array(byDay.values))
            }
            let now = await hours(from, to)
            let start = isFirst ? nil : await hours(firstFrom, firstTo)
            if let reading = StudioMotiveReading.make(.sleepHours, now: now, start: start) {
                return StudioMotiveText.sleepLine(reading)
            }
        case .stressScore?:
            let span = (StudioDay.days(from: firstFrom, to: today) ?? 0) + 8
            let series = await repo.studioExploreSeries(key: "stress", source: MetricResolver.whoopSource, days: span)
            func mean(_ a: String, _ b: String) -> Double? {
                StudioMotiveReading.weekMean(series.filter { $0.day >= a && $0.day <= b }.map(\.value))
            }
            if let reading = StudioMotiveReading.make(.stressScore, now: mean(from, to),
                                                      start: isFirst ? nil : mean(firstFrom, firstTo)) {
                return StudioMotiveText.stressLine(reading)
            }
        case .raceCountdown?:
            if let race = plan.goals.anchorEvent(today: today), let due = race.dueDay,
               let days = StudioDay.days(from: today, to: due), days > 0 {
                return StudioMotiveText.raceLine(days: days)
            }
        default:
            break
        }
        return StudioMotiveText.line(motive, ownWhy: ownWhy)
    }

    /// What weeks like the one behind would do to the pace of ageing (round-2 plan C.P2.5), at the measured level
    /// only: the week's banked zone minutes in place of the last 30 days' (strength keeps its recent value).
    @Published private(set) var weekPace: WeekPace?
    struct WeekPace: Equatable { let now: Double; let withWeek: Double }

    private func loadWeekPace(from: String, to: String, repo: any StudioRepository) async {
        guard let start = ageLessStart,
              let latest = await HealthspanSnapshot.latestWeek(repo: repo, age: start.age, sex: start.sex),
              let recent = latest.recentInputs else { weekPace = nil; return }
        let keys = [DailyAnalysis.healthspanZone13Key, DailyAnalysis.healthspanZone45Key]
        let series = await repo.healthspanSeries(keys: keys, days: 21)
        func sum(_ key: String) -> Double? {
            let days = (series[key] ?? []).filter { $0.day >= from && $0.day <= to }
            return days.isEmpty ? nil : days.reduce(0) { $0 + $1.value }
        }
        let pace = StudioAgeLess.weekPace(window: latest.inputs, recent: recent,
                                          zone13: sum(DailyAnalysis.healthspanZone13Key),
                                          zone45: sum(DailyAnalysis.healthspanZone45Key), strength: nil)
        weekPace = pace.map { WeekPace(now: $0.now, withWeek: $0.withWeek) }
    }

    // MARK: The lighter week (round-2 plan A.4)

    /// A lighter week offered when the plan's main lifts fall three sessions in a row (`LighterWeekReading.studioOffer`,
    /// the old planner's Q75 signal), or nil.
    struct LighterWeek: Equatable {
        let offer: StudioOffer
        let throughDay: String
    }
    @Published private(set) var lighterWeek: LighterWeek?

    /// Reads the signal for the week still ahead: the current week through its third day, else the next one, so taking
    /// it never rewrites days already behind (agent, owner checks: S35).
    func loadLighterWeek(_ plan: StudioPlan, repo: any StudioRepository) async {
        guard let current = currentWeekIndex(of: plan) else { lighterWeek = nil; return }
        let dayInWeek = StudioDay.days(from: plan.weekStart(current), to: today) ?? 0
        let week = dayInWeek <= 2 ? current : current + 1
        guard week < plan.totalWeeks else { lighterWeek = nil; return }
        let history = await repo.studioStrengthHistory(days: 120)
        let answered = UserDefaults.standard.string(forKey: Self.lighterAnsweredKey(plan))
        let signal = LighterWeekReading.studioOffer(
            plan: plan, weekIndex: week, library: exercises, workouts: history.workouts, templates: history.templates,
            dietPlanJSON: UserDefaults.standard.string(forKey: DietPlan.storageKey), today: today,
            tzOffsetSeconds: TimeZone.current.secondsFromGMT(), answeredThrough: answered)
        // Eating too little in a heavy stretch offers the same lighter week, for this day's answer (S50).
        let lowEnergy = repo.studioLowEnergy && answered != today
        guard signal != nil || lowEnergy,
              let offer = PlanAdaptation.weeklyOffer(plan: plan, weekIndex: week, lighterWeek: signal,
                                                     lowEnergy: lowEnergy)
                .first(where: { $0.kind == .lighterWeek }),
              !StudioOfferMemory.answered(offer.id) else { lighterWeek = nil; return }
        lighterWeek = LighterWeek(offer: offer, throughDay: signal?.throughDay ?? today)
    }

    /// Either answer holds the signal back until a session newer than the ones it read.
    func answerLighter(_ lighter: LighterWeek, take: Bool, plan: StudioPlan, limits: PlanLimits,
                       repo: any StudioRepository) async {
        UserDefaults.standard.set(lighter.throughDay, forKey: Self.lighterAnsweredKey(plan))
        lighterWeek = nil
        if take { await self.take(lighter.offer, plan: plan, limits: limits, repo: repo) } else { keep(lighter.offer) }
    }

    private static func lighterAnsweredKey(_ plan: StudioPlan) -> String { "studio.lighterWeekAnswered.\(plan.id)" }

    /// Closes the card; with `take`, its smaller week replaces the coming one.
    func answer(_ behind: WeekBehind, take: Bool, plan: StudioPlan, limits: PlanLimits, repo: any StudioRepository) async {
        StudioOfferMemory.answer(behind.id)
        weekBehind = nil
        weekAnswered = nil
        if take, let offer = behind.offer { await self.take(offer, plan: plan, limits: limits, repo: repo) }
    }

    /// The weekly question answered: the answer is stored (one per week, answering again replaces it) and what it
    /// would change is shown as an offer under the question, never applied without the wearer's tap.
    func answerWeek(_ behind: WeekBehind, _ answer: PlanFeedback.WeekAnswer, plan: StudioPlan, repo: any StudioRepository) async {
        let now = Int(Date().timeIntervalSince1970)
        if let store = await repo.studioStore() {
            try? await store.upsertStudioFeedback(.week(planId: plan.id, week: behind.recap.weekIndex, day: today,
                                                        answer: answer, createdAt: now))
        }
        let offer = PlanFeedback.weekAnswerOffer(plan: plan, week: behind.nextWeek, answer: answer,
                                                 today: max(today, plan.weekStart(behind.nextWeek)), profile: profile)
        weekAnswered = WeekAnswered(answer: answer, offer: offer)
    }

    /// Takes an offer: the plan with the offer applied, checked by the validator, stored.
    func take(_ offer: StudioOffer, plan: StudioPlan, limits: PlanLimits, repo: any StudioRepository) async {
        StudioOfferMemory.answer(offer.id)
        if offer.id == spareOffer?.id { spareOffer = nil }
        let (checked, _) = validated(PlanAdaptation.apply(offer, to: plan), limits: limits)
        await update(checked, repo: repo)
    }

    /// Keeps the plan as it is; the offer does not come back.
    func keep(_ offer: StudioOffer) {
        StudioOfferMemory.answer(offer.id)
        if offer.id == spareOffer?.id { spareOffer = nil }
        objectWillChange.send()
    }

    /// The plan's week that holds today, or nil before the start or after the end.
    func currentWeekIndex(of plan: StudioPlan) -> Int? {
        guard let days = StudioDay.days(from: plan.startDay, to: today), days >= 0 else { return nil }
        let index = days / 7
        return index < plan.totalWeeks ? index : nil
    }
}

/// What the Studio reads and writes beside its own tables: the iPhone's `Repository` answers it
/// (`StudioRepository+Repository.swift`), and so does the Android core (`CoreStudio.Host`), so both platforms run the
/// one `StudioController`.
@MainActor
protocol StudioRepository: AnyObject, HealthspanSeriesReading {
    func studioStore() async -> WhoopStore?
    func studioExercises() async -> [TrainingExercise]
    /// The cardio lane's daily load up to yesterday (`TrainingLoadEngine.DailyLoad`), the unit the forecast prices in.
    func studioCardioLaneDailyLoads() async -> [TrainingLoadEngine.DailyLoad]
    func studioLatestWeightKg() async -> Double?
    /// Reads the training guidance again, which writes the Studio's coming weeks into the one plan.
    func studioRefreshGuidance() async
    func studioSaveManualWorkout(_ row: WorkoutRow) async
    func studioRecordSessionRPE(_ rpe: Double, startTs: Int, sport: String, ratedAtTs: Int) async
    func studioJournalEntries(days: Int) async -> [JournalEntry]
    func studioStoreReader(_ store: WhoopStore) -> StoreReader
    func studioWorkoutRows(days: Int) async -> [WorkoutRow]
    func studioDailyMetrics(fromDay: String, toDay: String) async -> [DailyMetric]
    func studioExploreSeries(key: String, source: String, days: Int) async -> [(day: String, value: Double)]
    func studioStrengthHistory(days: Int) async -> ResolvedStrengthHistory
    /// The guidance's "eating too little in a heavy stretch" (S50).
    var studioLowEnergy: Bool { get }
    /// The profile's age in years, 0 when unknown.
    var studioProfileAge: Int { get }
    /// The profile's height, nil when unknown.
    var studioHeightCm: Double? { get }
    /// The wearer's answers about warning signs, pregnancy and conditions (`TrainingSafety.Settings`).
    var studioSafety: TrainingSafety.Settings { get }
    /// Where the newest recorded route started, for the weather of training and of a race nearby. Callers round it.
    func studioTrainingPlace() async -> (lat: Double, lon: Double)?
    /// A weight-loss goal's target becomes the weight page's target (C.P3.1).
    func studioAdoptWeightTarget(_ kg: Double) async
    /// The plan's rows changed: the session reminders are planned again.
    func studioRemindersChanged() async
}
