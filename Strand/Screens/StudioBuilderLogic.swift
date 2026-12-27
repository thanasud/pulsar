import Foundation
import StrandCore
import StrandTraining

// The rules of the Training Studio's "Build it yourself" path and of the cards it shows, shared by the iPhone and
// Android (2026-12-11): which card follows, when Next may be pressed, what the solver is asked, which way is chosen,
// what is checked and what is stored. Moved out of the iPhone's builder views so Android's builder (NoopCoreJNI
// `CoreStudioBuilder`, `CoreStudioGoals`) runs the same rules instead of a second copy. The views keep only drawing.
//
// Analysis migration required: no. The builder carries the wearer's input; nothing derived changes.

/// The builder's six cards, in order.
enum StudioBuilderCard: Int, CaseIterable {
    case goals, why, week, body, strategy, review

    /// The card's name as Android asks for it.
    var key: String {
        switch self {
        case .goals: return "goals"
        case .why: return "why"
        case .week: return "week"
        case .body: return "body"
        case .strategy: return "strategy"
        case .review: return "review"
        }
    }
}

/// What a step asks the engine to do once the card changed.
enum StudioBuilderWork: Equatable {
    case none
    /// Solve the three ways (the strategy card).
    case solve
    /// Check the chosen way (the review card).
    case review
    /// The quick path: solve with the recommended way, then check it.
    case solveAndReview
}

/// The checked plan the review card shows, with what the validator adjusted.
struct StudioBuilderReview: Equatable {
    var plan: StudioPlan
    var findings: [StudioFinding]
}

/// When a checked plan begins: with the next week, or at once with the rest of this one (`PlanStart`).
enum StudioBegin: String {
    case week, today
}

/// The choice under a checked plan, the same for the builder's review and for a draft.
enum StudioBeginLogic {
    typealias Validate = (StudioPlan) -> (plan: StudioPlan, findings: [StudioFinding])

    static var title: String { String(localized: "When do you start?") }

    /// The plan begun today, checked like every plan; nil when there is nothing to choose.
    static func today(_ plan: StudioPlan, today: String, catalogue: [TrainingExercise], validate: Validate) -> StudioBuilderReview? {
        let library = Dictionary(catalogue.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard let begun = PlanStart.today(plan, today: today, library: library) else { return nil }
        let result = validate(begun)
        return result.plan.sessions(on: today).isEmpty ? nil : StudioBuilderReview(plan: result.plan, findings: result.findings)
    }

    /// What the other button says: the day of the plan's first session.
    static func laterLabel(_ plan: StudioPlan) -> String {
        let day = plan.datedWeek(0).first { $0.session.intent != .rest }?.day ?? plan.startDay
        return "\(StudioDateText.weekday(day)) \(StudioDateText.dayOfMonth(day))"
    }

    /// Under a plan that begins with the rest of this week.
    static func line(_ plan: StudioPlan) -> String? {
        guard PlanStart.hasStartWeek(plan), plan.totalWeeks > 1 else { return nil }
        return String(localized: "You begin with the rest of this week. From \(StudioDateText.dayOfMonth(plan.weekStart(1))) the full weeks follow.")
    }

    /// The first week's days on the board; days gone by are left out.
    static func days(_ plan: StudioPlan, today: String) -> [(day: String, sessions: [StudioSession])] {
        StudioPlanLogic.days(plan, week: 0).filter { $0.day >= today }
    }
}

/// Everything one open builder holds, and every rule it follows.
struct StudioBuilderState {
    /// A proven system to start from: its goals, week and model fill the cards, and the path opens on the week.
    var system: StudioSystem?
    /// The quick path (round-2 plan B.4.3): goals, time and place on one card, then the plan straight away.
    var quick = false
    /// "Plan it in the Studio" from an AgeLess lever without a plan (round-2 plan C.P2.3, S48).
    var fromAgeLess = false
    /// "Plan a race" from the race page: the goal card opens with a race.
    var fromRace = false
    static let raceGoalId = "race"
    /// The wearer's week start, for the plan's first day.
    var weekStart: TrainingWeekStart = .monday

    var card = StudioBuilderCard.goals
    var goals = StudioGoalStack([])
    /// What the plan should bring the wearer (round-2 plan C.P2.6), optional.
    var motives: [StudioMotive] = []
    var ownWhy = ""
    var availability = StudioAvailability(days: [
        .init(weekday: .monday, minutes: 45), .init(weekday: .wednesday, minutes: 45), .init(weekday: .saturday, minutes: 60),
    ])
    var setup = StudioSetup()
    var chosen = StudioStrategy.Kind.balanced
    /// Set once the wearer picks a way in the comparison; until then a new solve starts on the suggestion.
    var pickedByHand = false
    var comparing = false
    /// The checked plan by when it begins; `.today` only where that is a choice.
    var reviews: [StudioBegin: StudioBuilderReview] = [:]
    var begins = StudioBegin.week
    /// The checked plan the review shows and "Start plan" takes up.
    var checked: StudioBuilderReview? { reviews[begins] ?? reviews[.week] }
    var offersToday: Bool { reviews[.week] != nil && reviews[.today] != nil }
    var periodization = StudioPeriodization.automatic
    var openEndedWeeks = 12
    /// Busy times from the device calendar, read only while the week card's switch is on.
    var busy: [String: [ClosedRange<Int>]] = [:]
    /// Read once when the builder opens: the nutrition card shows only while no eating plan exists, and says when a
    /// weight is missing for one.
    var hasEatingPlan = true
    var hasWeight = false
    var quickDays = 3
    var quickMinutes = 45
    var quickPlace = PlanIntent.Place.gym
    /// The weekdays of the plan this one goes on from, so the wearer keeps the days they got used to.
    var quickWeekdays: [TrainingWeekday] = []
    /// The quick path has been left for the full cards.
    var adjusting = false

    /// Days of the device calendar read for a solve.
    static let calendarDays = 28

    init(system: StudioSystem? = nil, quick: Bool = false, fromAgeLess: Bool = false, fromRace: Bool = false, weekStart: TrainingWeekStart = .monday) {
        self.system = system
        self.quick = quick
        self.fromAgeLess = fromAgeLess
        self.fromRace = fromRace
        self.weekStart = weekStart
    }

    // MARK: Opening

    /// What the builder takes over when it opens: the profile's experience, the coach goals' motivation tags as
    /// reasons (there is no second "why" store, C.P2.6), the AgeLess start, and a system's goals, week and model.
    mutating func open(experience: TrainingExperience, motivationTags: Set<CoachGoal.MotivationTag>, today: String,
                       priorities: [OnboardingPackage] = [], after: StudioPlan? = nil) {
        setup.experience = experience
        // Going on after the first four weeks: the same goal, days, time and place, all of it changeable. The setup comes
        // along too, so the plan stays on the machines they know and leaves out what they swapped away.
        if quick, let after, let steps = after.firstSteps {
            setup = after.setup
            setup.experience = experience
            goals = steps.wish.goals
            quickWeekdays = after.availability.days.filter { $0.minutes > 0 }.map(\.weekday)
            setup.addsStrength = steps.wish == .both
            quickDays = min(max(after.availability.days.count, Self.quickDayOptions[0]), Self.quickDayOptions.last!)
            quickMinutes = Self.quickMinuteOptions.last { $0 <= steps.minutes } ?? Self.quickMinuteOptions[0]
            quickPlace = steps.place
        }
        if motives.isEmpty {
            let tags = motivationTags
            motives = StudioMotive.picked([tags.contains(.moreEnergy) || tags.contains(.lessExhausted) ? .energy : nil,
                                           tags.contains(.manageWeight) ? .clothesFit : nil].compactMap { $0 })
        }
        if fromAgeLess, goals.goals.isEmpty {
            goals = StudioGoalStack([StudioGoal(id: "health", kind: .health)])
            motives = StudioMotive.picked([.ageLess] + motives)
        }
        if fromRace, goals.goals.isEmpty { goals = StudioGoalStack([StudioGoal(id: Self.raceGoalId, kind: .race)]) }
        // The quick start opens on what the wearer said matters to them at setup, for them to keep or change.
        if quick, system == nil, goals.goals.isEmpty { goals = Self.goals(from: priorities) }
        if let system, goals.goals.isEmpty {
            goals = system.goalStack(startDay: startDay(today: today))
            availability = system.availability
            periodization = system.periodization
            openEndedWeeks = system.openEndedWeeks
            // The running the system presumes, as a stated start the wearer sees and can change; recorded runs still
            // win in the engine.
            if setup.statedLongestRunMinutes == nil {
                setup.statedLongestRunMinutes = system.presumedLongestRunMinutes
            }
            if setup.statedWeeklyRunMinutes == nil {
                setup.statedWeeklyRunMinutes = system.presumedWeeklyRunMinutes
            }
            card = .week
        }
    }

    /// The goals the setup's priorities stand for, in their order. Sleep, stress and "just measure" name none.
    static func goals(from priorities: [OnboardingPackage]) -> StudioGoalStack {
        StudioGoalStack(priorities.compactMap { package -> StudioGoal? in
            switch package {
            case .strength: return StudioGoal(id: "strength", kind: .strength)
            case .endurance: return StudioGoal(id: "endurance", kind: .endurance)
            case .weightLoss: return StudioGoal(id: "weightLoss", kind: .weightLoss)
            case .healthyAging: return StudioGoal(id: "health", kind: .health)
            case .sleep, .stress, .justMeasure: return nil
            }
        })
    }

    // MARK: Cards

    var isQuick: Bool { quick && !adjusting }

    /// Where the wearer is, for the progress line. The quick path has two cards, the questions and the plan.
    var progress: (step: Int, of: Int) {
        isQuick ? (card == .review ? 2 : 1, 2) : (card.rawValue + 1, StudioBuilderCard.allCases.count)
    }

    var title: String {
        switch card {
        // The quick path asks for time and place first, then what for: its goals carry their own heading.
        case .goals: return isQuick ? TrainingFlagshipText.firstPlanTitle : String(localized: "What do you train for?")
        case .why: return String(localized: "What should it bring you?")
        case .week: return String(localized: "Your week")
        case .body: return String(localized: "Where and how")
        case .strategy: return String(localized: "Three ways to get there")
        case .review: return String(localized: "Your first week")
        }
    }

    /// The card's title stands above it, except over the review once its plan is there (the plan's photo leads).
    var showsTitle: Bool { card != .review || checked == nil }

    /// Why Next is still grey when the reason may be out of sight: the strength question stands below the goal tiles.
    var nextHint: String? {
        card == .goals && !goals.isEmpty && StudioSetup.offersStrength(goals) && setup.addsStrength == nil
            ? String(localized: "One question on this page is still open.") : nil
    }

    func canAdvance(candidates: [StudioCandidate]) -> Bool {
        switch card {
        // The strength offer is answered once, yes or no, before the plan is built (S23).
        case .goals: return !goals.isEmpty && (!StudioSetup.offersStrength(goals) || setup.addsStrength != nil)
        case .week: return availability.days.contains { $0.minutes > 0 }
        case .strategy: return candidates.contains { $0.strategy == chosen }
        default: return true
        }
    }

    /// One step forward or back; returns what the engine has to do for the card it lands on.
    mutating func go(_ step: Int, profile: AthleteProfile) -> StudioBuilderWork {
        // The quick path goes from the goals straight to the plan, solved with the recommended way.
        if isQuick, card == .goals, step > 0 {
            availability = .quick(days: quickDays, minutes: quickMinutes, profile: profile, keeping: quickWeekdays)
            // A way of lifting carried over from another plan belongs to its place.
            if setup.place != quickPlace { setup.strength = nil }
            setup.place = quickPlace
            card = .review
            return .solveAndReview
        }
        if isQuick, card == .review, step < 0 {
            card = .goals
            return .none
        }
        guard let next = StudioBuilderCard(rawValue: card.rawValue + step) else { return .none }
        card = next
        switch next {
        case .strategy: return .solve
        case .review: return .review
        default: return .none
        }
    }

    /// The quick reveal's "Adjust": the full path at the week with everything filled in.
    mutating func adjust() {
        adjusting = true
        card = .week
    }

    // MARK: Goals

    /// A sport goal taken off the stack takes its played days with it.
    mutating func dropPlayedDaysOfRemovedGoals() {
        let ids = goals.goals.map(\.id)
        for session in availability.fixed where session.id.hasPrefix("sport-") {
            if !ids.contains(where: { session.id.hasPrefix("sport-\($0)-") }) {
                availability.fixed.removeAll { $0.id == session.id }
            }
        }
    }

    /// A goal's details saved: the goal replaced, and a sport goal's played days written into the week.
    mutating func saveGoal(_ saved: StudioGoal, days: Set<TrainingWeekday>, minutes: Int, matches: Set<TrainingWeekday>) {
        goals.replace(saved)
        if saved.kind == .sport {
            availability.setSportDays(days, minutes: minutes, title: StudioSportText.name(saved.sport ?? .other),
                                      goalId: saved.id, matchDays: matches)
        }
    }

    /// The days a sport goal is played, as its details sheet opens on them.
    func playedDays(_ goalId: String) -> Set<TrainingWeekday> {
        Set(availability.sportSessions(goalId).map(\.weekday))
    }

    func playedMinutes(_ goalId: String) -> Int {
        availability.sportSessions(goalId).first?.minutes ?? StudioAvailability.defaultSportMinutes
    }

    // MARK: Place and body

    /// A running goal with no recorded runs to start from: the plan asks where the wearer stands instead of starting
    /// every runner at the twenty-minute floor. Recorded runs always win (`StudioSetup.effectiveProfile`).
    func needsRunningStart(profile: AthleteProfile) -> Bool {
        StudioSetup.needsStatedRunning(profile)
            && goals.goals.contains { $0.families.contains(.running) }
    }

    /// The endurance sports the goals need, in the order of the goals: the week of each is asked for.
    var weeklySports: [PlannedDay.Family] {
        let asked: Set<PlannedDay.Family> = [.running, .cycling, .walking, .hiking, .swimming, .rowing]
        return goals.goals.filter(\.isEndurance).flatMap(\.families).reduce(into: []) { out, f in
            if asked.contains(f), !out.contains(f) { out.append(f) }
        }
    }

    /// A sport's recorded minutes a week, nil without a session of it.
    static func recordedWeek(_ family: PlannedDay.Family, profile: AthleteProfile) -> Int? {
        profile.weeklyMinutes(family).flatMap { $0 > 0 ? $0 : nil }
    }

    /// What a usual week of the sport shows: the wearer's own answer, else the recorded weeks, else what a system
    /// presumes for running.
    func weeklyAmount(_ family: PlannedDay.Family, profile: AthleteProfile) -> Int? {
        setup.statedWeeklyMinutes?[family] ?? Self.recordedWeek(family, profile: profile)
            ?? (family == .running ? setup.statedWeeklyRunMinutes : nil)
    }

    /// The amounts to pick from, always with the recorded and the shown one. "None yet" is offered only where nothing
    /// is recorded.
    func weeklyOptions(_ family: PlannedDay.Family, profile: AthleteProfile) -> [Int] {
        let own = [Self.recordedWeek(family, profile: profile), weeklyAmount(family, profile: profile)].compactMap { $0 }
        return Set(Self.weeklyMinuteOptions + own).sorted()
    }

    /// The wearer's answer for a sport's usual week. Picking the recorded amount, or none, takes their own back.
    mutating func stateWeekly(_ family: PlannedDay.Family, _ minutes: Int?, profile: AthleteProfile, today: String) {
        var stated = setup.statedWeeklyMinutes ?? [:]
        stated[family] = minutes == Self.recordedWeek(family, profile: profile) ? nil : minutes
        if family == .running, minutes == nil { setup.statedWeeklyRunMinutes = nil }
        setup.statedWeeklyMinutes = stated.isEmpty ? nil : stated
        setup.statedWeeklyOn = stated.isEmpty ? nil : today
    }

    /// The one line under "Your training in a usual week".
    func weeklyCaption(profile: AthleteProfile) -> String {
        weeklySports.contains { Self.recordedWeek($0, profile: profile) != nil }
            ? String(localized: "Filled in from your last four weeks. Change an amount if sessions are missing here.")
            : String(localized: "There are no sessions of yours here yet. Say where you stand and the plan starts there.")
    }

    /// A cycling goal: the wearer may state a critical power or FTP, so rides carry watts (round-2 plan E slice 1).
    var ridesInPlan: Bool { goals.goals.contains { $0.families.contains(.cycling) } }

    /// A swimming goal: the pool length and, optionally, a 400 m and 200 m test (round-2 plan E slice 2).
    var swimsInPlan: Bool { goals.goals.contains { $0.families.contains(.swimming) } }

    /// The threshold swim pace the app read from the wearer's own pool sessions; it wins over a test typed here
    /// (`StudioSetup.effectiveProfile`).
    static func learnedSwimPace(_ profile: AthleteProfile) -> String? {
        guard let css = profile.criticalSwimSpeed, css.value > 0 else { return nil }
        return String(localized: "Your pool sessions show a threshold pace of \(StudioProfileText.swimPace(css)). The plan uses it.")
    }

    /// The one offer of strength work when no goal asks for it (S23).
    var offersStrength: Bool { StudioSetup.offersStrength(goals) }

    /// The one offer of balance work from 65 (round-2 plan E slice 6).
    func offersBalance(age: Int?) -> Bool { StudioSetup.offersBalance(age: age) && !goals.isEmpty }

    /// The system asks for more experience than the wearer has.
    var belowSystemExperience: Bool {
        guard let system else { return false }
        return Self.rank(setup.experience) < Self.rank(system.experience)
    }

    static func rank(_ experience: TrainingExperience) -> Int {
        TrainingExperience.allCases.firstIndex(of: experience) ?? 0
    }

    /// Whether the strength card shows: the plan trains strength.
    var trainsStrength: Bool { setup.trainsStrength(goals) }

    /// The strength preferences the card shows: the wearer's, else the recommendation.
    var strengthPrefs: StudioStrengthPrefs { setup.strength ?? recommendedStrength }

    /// The coach's suggestion for how strength is trained, from the place, the experience and the week.
    var recommendedStrength: StudioStrengthPrefs {
        StudioStrengthPrefs.recommended(goals: goals, experience: setup.experience, place: setup.place,
                                        availability: availability)
    }

    mutating func spare(_ part: BodyCare.Part, _ on: Bool) {
        if on { setup.spare.insert(part) } else { setup.spare.remove(part) }
    }

    /// The wearer asks for an exercise by hand (`StudioSetup.wanted`): the solver keeps each one in its picks, so the
    /// plan is built around it where it fits the week. Taking it back removes it again. Set before the plan is solved.
    mutating func want(_ exerciseId: String, _ on: Bool) {
        if on {
            if !setup.wanted.contains(exerciseId) { setup.wanted.append(exerciseId) }
        } else {
            setup.wanted.removeAll { $0 == exerciseId }
        }
    }

    /// A session of the first week saved from its sheet on the review card: the whole-plan swaps first, then the liked
    /// exercises, then this week's edit, and the one validator judges the result like any other change.
    mutating func saveReviewedSession(_ session: StudioSession, sessionId: String,
                                      swaps: [(String, StudioSwapChoice)], likes: [String],
                                      catalogue: [TrainingExercise], now: Int,
                                      validate: (StudioPlan) -> (plan: StudioPlan, findings: [StudioFinding])) {
        change(sessionId: sessionId, validate: validate) { plan, own, week, first in
            // Beginning today can put the same session on another day: each plan keeps its own.
            var edit = session
            edit.weekday = own.weekday
            edit.startMinute = own.startMinute
            // A whole-plan swap once: a second one would find the new exercise and could rule that one out for good.
            return StudioPlanLogic.edited(plan, session: edit, sessionId: sessionId, week: week, swaps: first ? swaps : [],
                                          likes: likes, catalogue: catalogue, now: now)
        }
    }

    /// A session of the first week taken out, leaving a rest day, judged like any other change.
    mutating func removeReviewedSession(sessionId: String, now: Int,
                                        validate: (StudioPlan) -> (plan: StudioPlan, findings: [StudioFinding])) {
        change(sessionId: sessionId, validate: validate) { plan, _, week, _ in
            plan.removing(sessionId: sessionId, inWeek: week, now: now)
        }
    }

    /// One change on the review reaches the plan on screen and the one for the other start, so switching loses nothing.
    /// The plan begun today holds the first full week as its second one, so a change made there reaches both; one made
    /// on the short week stays off the full week behind it.
    private mutating func change(sessionId: String, validate: (StudioPlan) -> (plan: StudioPlan, findings: [StudioFinding]),
                                 _ edit: (_ plan: StudioPlan, _ own: StudioSession, _ week: Int, _ first: Bool) -> StudioPlan) {
        for (begin, review) in reviews {
            let both = begin == .today && begins == .week && PlanStart.hasStartWeek(review.plan)
            var plan = review.plan, first = true
            for week in both ? [0, 1] : [0] {
                guard let own = plan.week(week).first(where: { $0.id == sessionId }) else { continue }
                plan = edit(plan, own, week, first)
                first = false
            }
            if first { continue }
            let result = validate(plan)
            reviews[begin] = StudioBuilderReview(plan: result.plan, findings: result.findings)
        }
    }

    /// What the plan already respects from the safety layer, in one line.
    static func healthText(_ limits: PlanLimits) -> String {
        var parts: [String] = []
        if limits.holdWeights { parts.append(String(localized: "Weights stay where they are for now.")) }
        if limits.noMaxStrength { parts.append(String(localized: "No very heavy sets.")) }
        if limits.clearance { parts.append(String(localized: "Ask your doctor before you start.")) }
        return parts.isEmpty
            ? String(localized: "Nothing in your health settings holds the plan back.")
            : parts.joined(separator: " ")
    }

    /// With a weight goal, what food does and training does not; nil without one.
    var foodLine: String? {
        guard goals.goals.contains(where: { $0.kind == .weightLoss }) else { return nil }
        return setup.strengthDose(goals)
            ? String(localized: "Weight comes off mostly through food. The plan keeps strength work in, so what you lose is fat rather than muscle.")
            : String(localized: "Weight comes off mostly through food. Strength work would help keep muscle while you lose; you can add it any time.")
    }

    // MARK: Engine

    /// The plan's first day: today when the week starts today, else the next week's first day.
    func startDay(today: String) -> String {
        let thisWeek = PlannedWeek.weekStart(containing: today, weekStart: weekStart)
        return thisWeek == today ? today : StudioDay.add(thisWeek, 7)
    }

    /// The solver's request. `equipmentProfiles` and `painReports` are the stored settings (`EquipmentProfiles`,
    /// `ExerciseSwap`); `preferred` the kinds the wearer said felt good (`StudioFeedbackSummary.preferred`).
    func request(profile: AthleteProfile, limits: PlanLimits, today: String, age: Int?, preferred: [PlannedDay.Family],
                 equipmentProfiles: String?, painReports: String?) -> StudioRequest {
        var s = setup
        let place: EquipmentProfiles.Place = s.place == .gym ? .gym : (s.place == .home ? .home : .away)
        let saved = EquipmentProfiles.decode(equipmentProfiles)
        s.equipment = saved.equipment(place) ?? (s.place == .gym ? [] : ["bodyweight"])
        // What the strength card shows is what the engine plans: the recommendation until the wearer changes it.
        if s.strength == nil, s.trainsStrength(goals) { s.strength = recommendedStrength }
        // Kinds the wearer said felt good lead goals without a sport of their own (round-2 plan B.2.2).
        if s.preferredFamilies == nil, !preferred.isEmpty { s.preferredFamilies = preferred }
        var r = StudioRequest(goals: goals, availability: availability, setup: s, periodization: periodization,
                              profile: profile, limits: limits, startDay: startDay(today: today), today: today,
                              busy: availability.usesCalendar ? busy : [:], openEndedWeeks: openEndedWeeks)
        // A joint report holds an exercise out of this solve for 14 days, as in the old planner.
        r.age = age
        r.held = ExerciseSwap.held(ExerciseSwap.decode(painReports), today: today)
        return r
    }

    /// The calendar read before a solve: its busy times, or nil when access was refused, and then the switch goes
    /// back off, so the card never claims a calendar it cannot read.
    mutating func calendarRead(_ read: [String: [ClosedRange<Int>]]?) {
        if let read {
            busy = read
        } else {
            availability.usesCalendar = false
            busy = [:]
        }
    }

    /// After a solve: the recommended way unless the wearer picked one by hand, else the first way when the chosen one
    /// is gone. Returns the chosen way's plan, for the forecast.
    mutating func solved(_ candidates: [StudioCandidate]) -> StudioPlan? {
        if !pickedByHand, let suggested = PlanSolver.recommended(candidates, goals: goals) {
            chosen = suggested
        } else if !candidates.contains(where: { $0.strategy == chosen }), let first = candidates.first {
            chosen = first.strategy
        }
        return candidate(candidates)?.plan
    }

    /// The wearer picked a way in the comparison.
    mutating func pick(_ kind: StudioStrategy.Kind) {
        chosen = kind
        pickedByHand = true
    }

    func candidate(_ candidates: [StudioCandidate]) -> StudioCandidate? {
        candidates.first { $0.strategy == chosen }
    }

    /// Whether the chosen way is the one the engine suggests.
    func isRecommended(_ candidates: [StudioCandidate]) -> Bool {
        chosen == PlanSolver.recommended(candidates, goals: goals)
    }

    /// The chosen way checked by the one validator.
    mutating func review(_ candidates: [StudioCandidate], today: String, catalogue: [TrainingExercise],
                         validate: (StudioPlan) -> (plan: StudioPlan, findings: [StudioFinding])) {
        guard let plan = candidate(candidates)?.plan else { return }
        let result = validate(plan)
        reviews = [.week: StudioBuilderReview(plan: result.plan, findings: result.findings)]
        reviews[.today] = StudioBeginLogic.today(plan, today: today, catalogue: catalogue, validate: validate)
        if reviews[.today] == nil { begins = .week }
    }

    /// What the validator adjusted, as the review card lists it (at most five).
    var adjusted: [StudioFinding] {
        Array((checked?.findings ?? []).filter { $0.severity == .repaired || $0.severity == .notice }.prefix(5))
    }

    /// The quick path's one sentence over the reveal.
    var revealLine: String {
        // The weeks and sessions stand on the photo above; the line says what they are for.
        let goal = goals.goals.first.map { StudioGoalText.title($0) } ?? ""
        return String(localized: "Your way to \(goal), fitted to the time you have.")
    }

    /// The plan as it is stored: from a system a template, with the reasons and the wearer's own words.
    var finishedPlan: StudioPlan? {
        guard var plan = checked?.plan else { return nil }
        if system != nil { plan.origin = .template }
        let picked = StudioMotive.picked(motives)
        plan.motives = picked.isEmpty ? nil : picked
        plan.ownWhy = StudioMotive.ownWhy(ownWhy)
        return plan
    }

    // MARK: Pickers

    static let longestRunOptions = [20, 30, 45, 60, 75, 90, 120]
    static let weeklyMinuteOptions = [30, 60, 90, 120, 180, 240, 300, 360, 480, 600, 720]
    static let powerOptions = Array(stride(from: 100, through: 400, by: 10))
    static let swim400Options = Array(stride(from: 240, through: 720, by: 5))
    static let swim200Options = Array(stride(from: 110, through: 360, by: 5))
    static let quickDayOptions = Array(2...5)
    /// Up to two hours, which a long run uses. A strength session ends with its sets, near fifty minutes, however long the day.
    static let quickMinuteOptions = [30, 45, 60, 90, 120]
}

// MARK: - The cards' own rules

/// The goal picker's tiles and stack (`StudioGoalStackView`).
enum StudioGoalStackLogic {
    /// A tile's standing: the rank of its first goal, how many goals it holds and whether the stack is full.
    static func rank(_ tile: StudioGoal.Tile, in stack: StudioGoalStack) -> Int? {
        stack.goals.firstIndex(where: tile.matches).map { $0 + 1 }
    }

    static func count(_ tile: StudioGoal.Tile, in stack: StudioGoalStack) -> Int { stack.goals.filter(tile.matches).count }

    static func full(_ stack: StudioGoalStack) -> Bool { stack.goals.count >= StudioGoalStack.maxGoals }

    /// A tile tapped: a goal that cannot repeat toggles; one that can (a second race) is added. Returns the goal whose
    /// details open (a sport tile already says the sport; its details stay a tap away in the stack). On the `quick`
    /// path the lifts of a strength goal wait there too: the plan takes the main ones without a choice.
    @discardableResult
    static func tap(_ tile: StudioGoal.Tile, stack: inout StudioGoalStack, quick: Bool = false) -> StudioGoal? {
        if count(tile, in: stack) > 0, tile.toggles, let existing = stack.goals.first(where: tile.matches) {
            stack.remove(id: existing.id)
            return nil
        }
        let goal = StudioGoal(kind: tile.kind, family: tile.family,
                              multisport: tile.isMultisport ? StudioMultisport(format: .triSprint) : nil)
        stack.add(goal)
        if quick, tile.kind == .strength { return nil }
        return StudioGoalNeeds.details(tile.kind) && tile.family == nil ? goal : nil
    }

    /// A row dragged from `source` to the list's drop offset `to`.
    static func move(_ stack: inout StudioGoalStack, from source: Int, to: Int) {
        stack.move(from: source, to: to > source ? to - 1 : to)
    }
}

/// A goal's details (`StudioGoalDetailSheet`).
enum StudioGoalDetailLogic {
    /// The picker's distances with the race's own when a course or the race setup gave it another one.
    static func distances(with goal: StudioGoal) -> [(String, Double)] {
        let usual = distances(goal.family)
        guard let own = goal.distanceM, !usual.contains(where: { $0.1 == own }) else { return usual }
        return usual + [(RaceUnits.distance(own), own)]
    }

    static var distances: [(String, Double)] {
        [("5 km", 5_000), ("10 km", 10_000), (String(localized: "Half marathon"), 21_097.5),
         (String(localized: "Marathon"), 42_195)]
    }
    /// The distances of a race in one sport: a swim is measured in hundreds of metres.
    static func distances(_ family: PlannedDay.Family?) -> [(String, Double)] {
        guard family == .swimming else { return distances }
        return swimDistances.map { (StudioUnitText.metricDistance($0, maxFraction: 1), $0) }
    }
    static let swimDistances: [Double] = [750, 1_500, 1_900, 3_000, 3_800, 5_000]

    /// The race's sport chosen: a distance the new sport is not raced over gives way to its usual one.
    static func setFamily(_ goal: inout StudioGoal, _ family: PlannedDay.Family) {
        let swam = goal.family == .swimming
        goal.family = family
        if family != .swimming { goal.openWater = nil }
        // Between running and cycling a distance stays, a course's own length included.
        guard goal.kind == .race, swam != (family == .swimming), let d = goal.distanceM, !distances(family).contains(where: { $0.1 == d }) else { return }
        goal.distanceM = family == .swimming ? 1_500 : 10_000
    }

    /// The format chosen; a weak side the new format has no leg for is dropped.
    static func setFormat(_ goal: inout StudioGoal, _ format: StudioMultisport.Format) {
        goal.multisport = StudioMultisport(format: format, weakLeg: goal.multisport?.weakLeg)
        if !format.isTriathlon { goal.openWater = nil }
    }

    static func setWeakSide(_ goal: inout StudioGoal, _ family: PlannedDay.Family?) {
        guard let format = goal.multisport?.format else { return }
        goal.multisport = StudioMultisport(format: format, weakLeg: family)
    }

    /// Whether the goal's sheet offers swimming outside the pool.
    static func offersOpenWater(_ goal: StudioGoal) -> Bool { goal.families.contains(.swimming) }

    static let raceFamilies: [PlannedDay.Family] = [.running, .cycling, .swimming]
    static let enduranceFamilies: [PlannedDay.Family] = [.running, .walking, .cycling, .swimming, .rowing, .hiking]
    /// The catalogue's main compound lifts, the ones a strength goal is measured on.
    static let mainLiftIds = ["noop:back-squat", "noop:barbell-bench-press", "noop:deadlift", "noop:overhead-press",
                              "noop:barbell-row", "noop:pull-up", "noop:front-squat", "noop:romanian-deadlift"]
    static let maxLifts = 3
    static let regions: [TrainingBodyRegion] = TrainingBodyRegion.allCases.filter { $0 != .other }
    static let playedMinutesRange = 30...240
    static let playedMinutesStep = 15

    static func mainLifts(_ exercises: [TrainingExercise]) -> [TrainingExercise] {
        mainLiftIds.compactMap { id in exercises.first { $0.id == id } }
    }

    /// The goal as its sheet opens: a race with a distance and a sport, a sport goal with a sport.
    static func opened(_ goal: StudioGoal) -> StudioGoal {
        var g = goal
        guard g.multisport == nil else { return g }
        if g.kind == .race, g.distanceM == nil { g.distanceM = 10_000 }
        if g.kind == .race || g.kind == .endurance, g.family == nil { g.family = .running }
        if g.kind == .sport, g.sport == nil { g.sport = .football }
        return g
    }

    /// The target time's hours and minutes as the sheet opens.
    static func targetTime(_ goal: StudioGoal) -> (on: Bool, hours: Int, minutes: Int) {
        guard let t = goal.targetTimeS else { return (false, 0, 50) }
        return (true, t / 3600, (t % 3600) / 60)
    }

    /// The goal as it is saved: a race with its day, tier and time, a sport goal with its season.
    static func finished(_ goal: StudioGoal, raceDay: String, hasTime: Bool, hours: Int, minutes: Int) -> StudioGoal {
        var g = goal
        if g.kind == .race {
            g.dueDay = raceDay
            g.tier = g.tier ?? .a
            g.targetTimeS = hasTime ? hours * 3600 + minutes * 60 : nil
        }
        return StudioGoal(id: g.id, kind: g.kind, dueDay: g.dueDay, tier: g.tier, family: g.family,
                          distanceM: g.distanceM, targetTimeS: g.targetTimeS, targetWeightKg: g.targetWeightKg,
                          lifts: g.lifts, regions: g.regions, sport: g.sport,
                          seasonStart: g.kind == .sport ? g.seasonStart : nil,
                          seasonEnd: g.kind == .sport ? g.seasonEnd : nil,
                          multisport: g.multisport,
                          openWater: offersOpenWater(g) && g.openWater == true ? true : nil,
                          race: g.kind == .race ? g.race : nil)
    }

    static func setLift(_ goal: inout StudioGoal, _ id: String, _ on: Bool) {
        if on { if goal.lifts.count < maxLifts { goal.lifts.append(.init(exerciseId: id)) } }
        else { goal.lifts.removeAll { $0.exerciseId == id } }
    }

    static func setRegion(_ goal: inout StudioGoal, _ r: TrainingBodyRegion, _ on: Bool) {
        if on { if !goal.regions.contains(r) { goal.regions.append(r) } } else { goal.regions.removeAll { $0 == r } }
    }

    /// Season dates on: eight weeks from now to eight months after; off clears both.
    static func setSeason(_ goal: inout StudioGoal, _ on: Bool, now: Date = Date()) {
        if on {
            let start = Calendar.current.date(byAdding: .weekOfYear, value: 8, to: now) ?? now
            let end = Calendar.current.date(byAdding: .month, value: 8, to: start) ?? start
            goal.seasonStart = StoreReader.localDayKey(start)
            goal.seasonEnd = StoreReader.localDayKey(end)
        } else {
            goal.seasonStart = nil; goal.seasonEnd = nil
        }
    }

    /// A played day tapped: off also takes it off the matches.
    static func togglePlayed(_ day: TrainingWeekday, played: inout Set<TrainingWeekday>, matches: inout Set<TrainingWeekday>) {
        if played.contains(day) { played.remove(day); matches.remove(day) } else { played.insert(day) }
    }

    static func toggleMatch(_ day: TrainingWeekday, matches: inout Set<TrainingWeekday>) {
        if matches.contains(day) { matches.remove(day) } else { matches.insert(day) }
    }

    /// The race day as the sheet opens: the goal's, else twelve weeks from now.
    static func raceDay(_ goal: StudioGoal, now: Date = Date()) -> String {
        goal.dueDay ?? StoreReader.localDayKey(Calendar.current.date(byAdding: .weekOfYear, value: 12, to: now) ?? now)
    }

    /// A target weight in the wearer's unit: kilograms to one decimal, pounds whole.
    static func weightText(_ kg: Double, imperial: Bool) -> String {
        #if os(Android) || os(Linux)
        // swift-corelibs-foundation has no `Measurement.formatted`; the same words from the catalogue.
        let f = NumberFormatter()
        f.locale = AppLanguage.activeLocale
        f.numberStyle = .decimal
        f.minimumFractionDigits = imperial ? 0 : 1
        f.maximumFractionDigits = imperial ? 0 : 1
        let value = imperial ? kg * 2.204_622_6 : kg
        let number = f.string(from: NSNumber(value: value)) ?? "\(value)"
        return imperial ? String(localized: "\(number) lb") : String(localized: "\(number) kg")
        #else
        Measurement(value: kg, unit: UnitMass.kilograms)
            .converted(to: imperial ? .pounds : .kilograms)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(imperial ? 0 : 1))))
        #endif
    }

    /// The app's one target weight (C.P3.1, S49): the weight goal's, else the Studio goal's own.
    @MainActor
    static func weightTarget(_ goal: StudioGoal, goals: CoachGoalStore, dietPlan: String?) -> Double? {
        WeightTrackerPreparation.goal(goals: goals, plan: DietPlan.decode(dietPlan))?.target ?? goal.targetWeightKg
    }
}

/// The "What should it bring you?" card (`StudioMotiveCard`).
enum StudioMotiveLogic {
    static func toggle(_ motive: StudioMotive, in motives: inout [StudioMotive]) {
        if motives.contains(motive) { motives.removeAll { $0 == motive } }
        else if motives.count < StudioMotive.maxPicked { motives.append(motive) }
    }

    /// Whether a reason can no longer be added (three are picked).
    static func full(_ motives: [StudioMotive]) -> Bool { motives.count >= StudioMotive.maxPicked }

    /// The wearer's own words, cut to the length the plan keeps.
    static func clipped(_ text: String) -> String {
        text.count > StudioMotive.maxOwnWhy ? String(text.prefix(StudioMotive.maxOwnWhy)) : text
    }
}

/// The week card (`StudioWeekCard`).
enum StudioWeekCardLogic {
    static let presets = [0, 30, 45, 60, 90]

    static func order(_ weekStart: TrainingWeekStart) -> [TrainingWeekday] {
        weekStart == .sunday ? [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
                             : TrainingWeekday.allCases
    }

    static func day(_ weekday: TrainingWeekday, in availability: StudioAvailability) -> StudioAvailability.Day {
        availability.day(weekday) ?? StudioAvailability.Day(weekday: weekday, minutes: 0)
    }

    /// One day changed; a day with no minutes leaves the week.
    static func update(_ weekday: TrainingWeekday, in availability: inout StudioAvailability,
                       _ change: (inout StudioAvailability.Day) -> Void) {
        var entry = day(weekday, in: availability)
        change(&entry)
        availability.days.removeAll { $0.weekday == weekday }
        if entry.minutes > 0 { availability.days.append(entry) }
        availability.days.sort { $0.weekday.rawValue < $1.weekday.rawValue }
    }

    /// The preferred start the time picker shows when none is set.
    static let defaultStart = 18 * 60

    static func total(_ availability: StudioAvailability) -> String {
        hoursAndMinutes(availability.weeklyMinutes)
    }

    /// Minutes as hours and minutes ("1 hr, 30 min"), the way the system abbreviates them.
    static func hoursAndMinutes(_ minutes: Int) -> String {
        #if os(Android) || os(Linux)
        StudioUnitText.hoursMinutes(seconds: Double(minutes * 60))
        #else
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        #endif
    }
}

/// The fixed sessions sheet (`StudioFixedSessionsSheet`).
enum StudioFixedSessionsLogic {
    static let families: [PlannedDay.Family] = [.other, .running, .cycling, .swimming, .rowing, .strength, .mobility, .hiking]
    static let minutesRange = 15...240
    static let minutesStep = 15

    /// A sport goal's played days are set in its details and only listed here.
    static func deletable(_ session: StudioSession) -> Bool { !session.id.hasPrefix("sport-") }

    static func delete(_ ids: [String], from availability: inout StudioAvailability) {
        availability.fixed.removeAll { ids.contains($0.id) && deletable($0) }
    }

    static func canAdd(_ title: String) -> Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    static func add(title: String, family: PlannedDay.Family, weekday: TrainingWeekday, minutes: Int, hard: Bool,
                    to availability: inout StudioAvailability) {
        let name = title.trimmingCharacters(in: .whitespaces)
        availability.fixed.append(StudioSession(family: family, effort: hard ? .hard : .easy, title: name,
                                                weekday: weekday, minutes: minutes, content: .fixed))
    }
}

/// The strategy hero and grid (`StudioStrategyHero`, `StudioStrategyGrid`).
enum StudioStrategyLogic {
    /// The way's name with the leading goal said by name ("Running first"), not by its place in the list.
    static func wayName(_ candidate: StudioCandidate, goals: [StudioGoal]) -> String {
        if candidate.strategy == .primaryFirst, let first = goals.first {
            return String(localized: "\(StudioGoalText.title(first)) first")
        }
        return StudioStrategyText.name(candidate.strategy)
    }

    static func heroTitle(_ candidate: StudioCandidate, goals: [StudioGoal], recommended: Bool) -> String {
        let name = wayName(candidate, goals: goals)
        return recommended ? String(localized: "We suggest: \(name)") : name
    }

    static func coverage(_ candidate: StudioCandidate, _ goalId: String) -> Double {
        candidate.outlooks.first { $0.goalId == goalId }?.coverage ?? 0
    }

    /// Sessions in the plan's first full week.
    static func sessionCount(_ candidate: StudioCandidate) -> Int { candidate.plan.week(0).count }

    /// The goals this way gives clearly less than the best of the three does: what choosing it costs. A goal every
    /// way holds back (a short week) is not a cost of one of them, and the conflict line under the grid says so.
    static func givesUp(_ candidate: StudioCandidate, candidates: [StudioCandidate], goals: [StudioGoal]) -> String? {
        let names = candidate.sacrifices.compactMap { id -> String? in
            let mine = coverage(candidate, id)
            let best = candidates.map { coverage($0, id) }.max() ?? mine
            guard best - mine >= 0.1 else { return nil }
            return goals.first { $0.id == id }.map(StudioGoalText.title)
        }
        return names.isEmpty ? nil : String(localized: "Less for: \(names.joined(separator: ", "))")
    }
}

/// The form curve (`StudioForecastChart`): which days are drawn, the weekly trend, the zone marks and the one
/// reading behind the word at the event flag and the spoken summary.
struct StudioForecastChartModel {
    struct Point: Equatable {
        let id: String
        let day: String
        let form: Double
        let planned: Bool
    }

    enum Standing { case fresher, usual, tired }

    let forecast: StudioForecast
    /// The leading goal's event day, if it has one.
    let eventDay: String?

    private static func valid(_ day: String) -> Bool { StudioDay.weekday(day) != nil }

    var points: [Point] {
        forecast.past.filter { Self.valid($0.day) }.map { Point(id: "p" + $0.day, day: $0.day, form: $0.form, planned: false) }
            // The plan ends at its event: the days after it only show the event's own load and say nothing.
            + forecast.days.filter { day in eventDay.map { day.day <= $0 } ?? true }.filter { Self.valid($0.day) }
                .map { Point(id: "f" + $0.day, day: $0.day, form: $0.form, planned: true) }
    }

    /// The planned curve as a seven-day centred mean: one hard day is a spike of a day, the week is what the wearer
    /// reads. Before an event the daily values stay underneath as a faint line, so the race-day rise is still there.
    var trend: [Point] {
        let planned = points.filter(\.planned)
        return planned.indices.map { i in
            let window = planned[max(0, i - 3)...min(planned.count - 1, i + 3)]
            return Point(id: "t" + planned[i].id, day: planned[i].day,
                         form: window.map(\.form).reduce(0, +) / Double(window.count), planned: true)
        }
    }

    /// The lines drawn under the trend: the past, and the daily values only in the three weeks before an event, where
    /// the taper's rise is the point. Elsewhere a weekly sport of ninety minutes swings the daily value so far that the
    /// faint line drowned the trend and stretched the scale (S23).
    var drawn: [Point] {
        let past = pastShown
        guard let eventDay, Self.valid(eventDay) else { return past }
        let from = StudioDay.add(eventDay, -21)
        return past + points.filter { $0.planned && $0.day >= from }
    }

    /// The past only once it covers a week: a day or two of it drew a lone vertical stroke at the chart's start that
    /// read as a glitch, not as history.
    var pastShown: [Point] {
        let past = points.filter { !$0.planned }
        guard let first = past.first?.day, let last = past.last?.day,
              (StudioDay.days(from: first, to: last) ?? 0) >= 6 else { return [] }
        return past
    }

    /// Where the zone names sit: the usual line, and a point well inside each zone the curve enters.
    var zoneMarks: [Double] {
        let forms = (drawn + trend).map(\.form)
        var marks = [0.0]
        if let top = forms.max(), top > 8 { marks.append(top * 0.7) }
        if let bottom = forms.min(), bottom < -8 { marks.append(bottom * 0.7) }
        return marks
    }

    /// A zone mark's name beside the chart: above the usual fresher, below more tired.
    static func zoneName(_ y: Double) -> String {
        y > 0 ? String(localized: "\u{2191} Fresh") : y < 0 ? String(localized: "\u{2193} Tired") : String(localized: "Normal")
    }

    /// The day the chart judges (the event, else the last planned day) and how it stands against the usual.
    var standing: Standing? {
        let target = eventDay.flatMap { day in forecast.days.first { $0.day == day } } ?? forecast.days.last
        guard let target else { return nil }
        return target.form > 5 ? .fresher : target.form < -5 ? .tired : .usual
    }

    var eventWord: String? {
        guard eventDay != nil else { return nil }
        switch standing {
        case .fresher: return String(localized: "Fresh")
        case .tired: return String(localized: "Tired")
        case .usual, nil: return nil
        }
    }

    /// One sentence for VoiceOver: how form stands on the event day (or at the end) against the usual.
    var summary: String {
        guard let standing else { return "" }
        let word: String
        switch standing {
        case .fresher: word = String(localized: "fresher than usual")
        case .tired: word = String(localized: "more tired than usual")
        case .usual: word = String(localized: "about as usual")
        }
        let valleys = forecast.valleys.count
        return String(localized: "On the last day: \(word). \(valleys) recovery valleys on the way.")
    }
}
