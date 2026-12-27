import Foundation
import StrandCore
import StrandTraining
import StrandAnalytics
import WhoopStore

// Train first, plan afterwards (`StudioFirstSteps`): the engine calls and reads behind the first workout, the question
// for the days and the look back after four weeks. Shared: the iPhone's cards call it and so does Android's
// `CoreStudioFirst`, so both phones give out the same workout and say the same about it.
//
// Analysis migration required: no.

/// Where a newcomer stands and, after the four weeks, what went up.
struct StudioFirstState: Equatable {
    let planId: String
    let standing: StudioFirstSteps.Standing
    var gains: [StudioFirstSteps.Gain] = []
}

extension StudioController {
    /// The engine's request for one of the two plans, with the wearer's equipment and joint reports as the builder reads
    /// them.
    private func firstRequest(_ steps: StudioFirstSteps, goals: StudioGoalStack? = nil, availability: StudioAvailability, startDay: String,
                              limits: PlanLimits, equipmentProfiles: String?, painReports: String?) -> StudioRequest {
        var b = StudioBuilderState()
        b.goals = goals ?? steps.wish.goals
        b.setup = steps.setup(experience: profile.experience)
        b.availability = availability
        b.openEndedWeeks = StudioFirstSteps.weeks
        var request = b.request(profile: profile, limits: limits, today: today, age: age, preferred: [],
                                equipmentProfiles: equipmentProfiles, painReports: painReports)
        request.startDay = startDay
        return request
    }

    private func solved(_ request: StudioRequest) async -> StudioPlan? {
        let catalog = exercises
        let ways = await Task.detached(priority: .userInitiated) {
            PlanSolver.solve(request, catalog: catalog, now: Int(Date().timeIntervalSince1970))
        }.value
        let kind = PlanSolver.recommended(ways, goals: request.goals)
        return (ways.first { $0.strategy == kind } ?? ways.first)?.plan
    }

    /// One workout for today from the three answers, checked like every plan; nil when nothing fits.
    func firstWorkout(_ steps: StudioFirstSteps, weekStart: TrainingWeekStart, limits: PlanLimits,
                      equipmentProfiles: String?, painReports: String?) async -> StudioPlan? {
        let start = PlannedWeek.weekStart(containing: today, weekStart: weekStart)
        // One session on its own: "both" starts with a full strength workout, not with a health week's short share of it.
        let goals = steps.wish == .both ? StudioFirstSteps.Wish.strength.goals : nil
        let request = firstRequest(steps, goals: goals, availability: steps.probe(today: today), startDay: start, limits: limits,
                                   equipmentProfiles: equipmentProfiles, painReports: painReports)
        guard let season = await solved(request),
              let plan = steps.workoutPlan(from: season, today: today, weekStart: weekStart,
                                           now: Int(Date().timeIntervalSince1970)) else { return nil }
        let checked = validated(plan, limits: limits).plan
        return checked.sessions(on: today).isEmpty ? nil : checked
    }

    /// The followed first workout, moved to today when its own day went by.
    func firstWorkoutToday(_ plan: StudioPlan, repo: any StudioRepository) async -> StudioPlan {
        guard let moved = StudioFirstSteps.movedToToday(plan, today: today, now: Int(Date().timeIntervalSince1970)) else {
            return plan
        }
        await update(moved, repo: repo)
        return active ?? moved
    }

    /// The routine the first workout is logged with, also after a try that was broken off and saved: as long as the card
    /// offers the workout, its button starts it, while today's open routines leave one out that a workout already ran.
    func firstRoutine(of session: StudioSession, in plan: StudioPlan, repo: any StudioRepository) async -> TrainingRoutine? {
        guard let week = plan.weekIndex(of: today), let store = await repo.studioStore() else { return nil }
        let stored = (try? await store.trainingRoutines(programId: StudioMaterialize.programId(planId: plan.id))) ?? []
        return StudioMaterialize.routine(of: session, planId: plan.id, week: week, among: stored)
    }

    /// Four gentle weeks from the workout just done, on the days the wearer picked, taken up at once. False when the
    /// engine found no plan for them.
    @discardableResult
    func startFourWeeks(after plan: StudioPlan, days: Set<TrainingWeekday>, weekStart: TrainingWeekStart,
                        limits: PlanLimits, equipmentProfiles: String?, painReports: String?,
                        repo: any StudioRepository) async -> Bool {
        guard let steps = plan.firstSteps, !days.isEmpty else { return false }
        let start = StudioFirstSteps.weeksStart(today: today, days: days, weekStart: weekStart)
        let request = firstRequest(steps, availability: steps.availability(days: days), startDay: start, limits: limits,
                                   equipmentProfiles: equipmentProfiles, painReports: painReports)
        guard let season = await solved(request) else { return false }
        let weeks = steps.weeksPlan(from: season, startDay: start, today: today, now: Int(Date().timeIntervalSince1970))
        await activate(validated(weeks, limits: limits).plan, repo: repo)
        return active?.firstSteps?.stage == .weeks
    }

    /// Walks and what the strap found by itself do not count: most people have those without training.
    func hardlyTrains(repo: any StudioRepository) async -> Bool {
        let workouts = await repo.studioWorkoutRows(days: StudioFirstSteps.inviteDays).filter {
            $0.endTs - $0.startTs >= 600 && WorkoutSource.classify($0.source) != .detected
                && AthleteModelPass.family(sport: $0.sport, kind: .other) != .walking
        }
        return StudioFirstSteps.invites(recentWorkouts: workouts.count)
    }

    /// Reads where the followed first plan stands; a first workout whose week went by without it is put aside without a
    /// word, so the way in opens again.
    func loadFirstSteps(repo: any StudioRepository) async {
        guard let plan = active, let steps = plan.firstSteps, let store = await repo.studioStore() else {
            if firstSteps != nil { firstSteps = nil }
            return
        }
        let end = StudioDay.add(plan.startDay, plan.totalWeeks * 7)
        let rows = (try? await store.plannedDays(from: plan.startDay, to: end, source: .studio)) ?? []
        let prefix = StudioMaterialize.rowId(planId: plan.id, week: 0, sessionId: "").dropLast(2)
        let done = Set(rows.filter { StudioMaterialize.belongs($0, to: plan.id) && $0.status == .done }
            .map { String($0.id.dropFirst(prefix.count)) })
        let since = (StudioDay.days(from: steps.startedOn, to: today) ?? 0) + 2
        let workouts = await repo.studioWorkoutRows(days: max(2, since)).filter {
            $0.startTs >= plan.createdAt - 60 && $0.endTs - $0.startTs >= 300 && WorkoutSource.classify($0.source) != .detected
        }
        let standing = StudioFirstSteps.standing(plan: plan, today: today, done: done, trained: !workouts.isEmpty)
        if standing == .lapsed {
            firstSteps = nil
            await rest(plan, repo: repo)
            return
        }
        guard let standing else { return }
        var state = StudioFirstState(planId: plan.id, standing: standing)
        if standing == .through { state.gains = await firstGains(from: steps.startedOn, days: since, repo: repo) }
        if state != firstSteps { firstSteps = state }
    }

    /// What went up since the first workout, from the sets and the outings of every source.
    private func firstGains(from day: String, days: Int, repo: any StudioRepository) async -> [StudioFirstSteps.Gain] {
        func key(_ ts: Int) -> String { StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(ts))) }
        let strength = await repo.studioStrengthHistory(days: days).sessions.filter { key($0.startTs) >= day }
        let lifts = strength.flatMap { session in
            session.exercises.flatMap { exercise in
                exercise.source.workingSets.map { set in
                    StudioFirstSteps.Lift(name: exercise.source.templateId.map { exerciseName($0) == $0 ? exercise.source.title : exerciseName($0) }
                                              ?? exercise.source.title,
                                          day: key(session.startTs), weightKg: set.weightKg, reps: set.reps)
                }
            }
        }
        let rows = await repo.studioWorkoutRows(days: days).filter {
            key($0.startTs) >= day && $0.endTs - $0.startTs >= 300 && WorkoutSource.classify($0.source) != .detected
        }
        let moving: Set<PlannedDay.Family> = [.walking, .running, .hiking, .cycling, .swimming, .rowing]
        let outings = rows.compactMap { row -> StudioFirstSteps.Outing? in
            let family = AthleteModelPass.family(sport: row.sport, kind: .other)
            guard moving.contains(family) else { return nil }
            return .init(sport: family.rawValue, day: key(row.startTs), minutes: (row.endTs - row.startTs) / 60)
        }
        let trained = Set(rows.map { key($0.startTs) }).union(strength.map { key($0.startTs) })
        return StudioFirstSteps.gains(trainedDays: trained, lifts: lifts, outings: outings)
    }
}

/// The words of the first workout and the first four weeks, on both phones.
enum StudioFirstText {
    static var cardTitle: String { String(localized: "Start with one workout") }
    static var cardBody: String {
        String(localized: "Answer three questions and go. A plan can come later, from what you just did.")
    }
    static var cardStart: String { String(localized: "Find my workout") }

    static var whatQuestion: String { String(localized: "What do you feel like?") }
    static var timeQuestion: String { String(localized: "How much time do you have right now?") }
    static var placeQuestion: String { String(localized: "Where are you?") }
    static var show: String { String(localized: "Show my workout") }
    static var yourWorkout: String { String(localized: "Your workout") }
    static var start: String { String(localized: "Start now") }
    static var change: String { String(localized: "Change my answers") }
    static var nothing: String { String(localized: "Nothing fits these answers. Try more time or another place.") }

    static func wish(_ w: StudioFirstSteps.Wish) -> String {
        switch w {
        case .strength: return String(localized: "Get stronger")
        case .running: return String(localized: "Go running")
        case .walking: return String(localized: "Go walking")
        case .both: return String(localized: "A bit of both")
        }
    }

    static func wishLine(_ w: StudioFirstSteps.Wish) -> String {
        switch w {
        case .strength: return String(localized: "Weights or your own body")
        case .running: return String(localized: "Easy, with breaks if you need them")
        case .walking: return String(localized: "Brisk, so you feel it")
        case .both: return String(localized: "Strength today, walks later")
        }
    }

    static func symbol(_ w: StudioFirstSteps.Wish) -> String {
        switch w {
        case .strength: return "dumbbell.fill"
        case .running: return "figure.run"
        case .walking: return "figure.walk"
        case .both: return "heart.fill"
        }
    }

    static func family(_ w: StudioFirstSteps.Wish) -> PlannedDay.Family {
        switch w {
        case .strength, .both: return .strength
        case .running: return .running
        case .walking: return .walking
        }
    }

    static func place(_ p: PlanIntent.Place) -> String {
        switch p {
        case .gym: return String(localized: "Gym")
        case .home: return String(localized: "Home")
        case .outside: return String(localized: "Outside")
        }
    }
    static let places: [PlanIntent.Place] = [.gym, .home, .outside]

    /// What to expect, under the workout before it starts.
    static func hint(_ session: StudioSession) -> String {
        session.family.isStrength
            ? String(localized: "Start lighter than you think. You can swap an exercise or stop at any time.")
            : String(localized: "You should be able to talk the whole time. If not, slow down or walk a bit.")
    }

    static var waiting: String { String(localized: "Your workout is ready.") }
    static var notNow: String { String(localized: "Not now") }

    static var daysTitle: String { String(localized: "Done. Shall we make four weeks of it?") }
    static var daysBody: String {
        String(localized: "The same kind of workout on fixed days, easy enough to keep going. Which days suit you?")
    }
    static var daysStart: String { String(localized: "Start my four weeks") }

    static var planWorkout: String { String(localized: "Your first workout") }
    static var planWeeks: String { String(localized: "Your first four weeks") }

    /// One line for each of the four weeks, under the plan's name.
    static func week(_ n: Int) -> String {
        switch n {
        case ...1: return String(localized: "This week only one thing counts: that you go.")
        case 2: return String(localized: "The same days and the same workouts. That is how it gets easier to go.")
        case 3: return String(localized: "You know the workouts now. Add a little where it feels easy.")
        default: return String(localized: "The last of the four weeks. After it you see what you can do now.")
        }
    }

    static var throughTitle: String { String(localized: "What you can do now") }
    static var throughBody: String { String(localized: "Your first four weeks are through.") }
    static var throughNothing: String {
        String(localized: "Four weeks went by. Whatever you did in them counts, and you can go on from here.")
    }
    static var goOn: String { String(localized: "Plan the next weeks") }
    static var enough: String { String(localized: "Finish without a new plan") }

    static func gain(_ g: StudioFirstSteps.Gain) -> String {
        switch g {
        case .days(let n): return String(localized: "You trained on \(n) days.")
        case .weight(let name, let from, let to):
            return String(localized: "\(name): from \(weight(from)) to \(weight(to))")
        case .reps(let name, let from, let to): return String(localized: "\(name): from \(from) to \(to) repetitions")
        case .longer(let sport, let from, let to):
            let name = PlannedDay.Family(rawValue: sport).map(StudioKind.name) ?? sport
            return String(localized: "\(name): from \(from) to \(to) minutes")
        case .exercises(let n): return String(localized: "\(n) exercises you know by now")
        }
    }

    static func gainSymbol(_ g: StudioFirstSteps.Gain) -> String {
        switch g {
        case .days: return "calendar"
        case .weight, .reps: return "dumbbell.fill"
        case .longer(let sport, _, _): return PlannedDay.Family(rawValue: sport).map(StudioKind.symbol) ?? "figure.walk"
        case .exercises: return "checkmark"
        }
    }

    private static func weight(_ kg: Double) -> String { LiftFormat.weight(kg, system: UnitPrefs.bodySystem) }
}
