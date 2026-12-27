import Foundation

// MARK: - Training Studio: train first, plan afterwards
//
// A newcomer answers three questions (what for, how long now, where) and gets one workout to do straight away. Only once
// it is done does the app ask for days, and makes four weeks from what they just did: the same kind of session on fixed
// days, no hard cardio and hardly any growth. After the fourth week the plan says what they can do now.
//
// Both are ordinary `StudioPlan`s carrying `firstSteps`, so the logger, the guided session, the watch, the reminders and
// the done days work as for any plan. No streaks and no count of missed days: what was not done is not mentioned.
//
// Four weeks are a first stop, not the point where a habit stands: in the study usually quoted for it (Lally et al. 2010,
// Eur J Soc Psychol 40:998-1009) the median was 66 days with a wide spread, so the end of the four weeks offers to go on.
//
// Analysis migration required: no. The plan is the wearer's input.

public struct StudioFirstSteps: Codable, Equatable, Hashable, Sendable {
    /// What the wearer feels like doing.
    public enum Wish: String, Codable, CaseIterable, Sendable {
        case strength, running, walking, both

        /// The goals that stand for it. "Both" is strength first and walks beside it: the health plan's strength
        /// sessions are cut to ten minutes and would be another kind of workout than the first one.
        public var goals: StudioGoalStack {
            switch self {
            case .strength: return StudioGoalStack([StudioGoal(id: "strength", kind: .strength)])
            case .running: return StudioGoalStack([StudioGoal(id: "running", kind: .endurance, family: .running)])
            case .walking: return StudioGoalStack([StudioGoal(id: "walking", kind: .endurance, family: .walking)])
            case .both: return StudioGoalStack([StudioGoal(id: "strength", kind: .strength),
                                                    StudioGoal(id: "walking", kind: .endurance, family: .walking)])
            }
        }

        /// Whether the place matters: a walk or a run needs none.
        public var asksPlace: Bool { self == .strength || self == .both }
    }

    public enum Stage: String, Codable, Sendable {
        /// The one workout before there is a plan.
        case workout
        /// The four weeks made from it.
        case weeks
    }

    public var stage: Stage
    public var wish: Wish
    public var minutes: Int
    public var place: PlanIntent.Place
    /// The day of the first workout (yyyy-MM-dd): what the last week's look back starts from.
    public var startedOn: String

    public init(stage: Stage = .workout, wish: Wish, minutes: Int, place: PlanIntent.Place, startedOn: String) {
        self.stage = stage; self.wish = wish; self.minutes = min(max(10, minutes), 120); self.place = place
        self.startedOn = startedOn
    }

    public static let weeks = 4
    public static let minuteOptions = [20, 30, 45, 60]
    /// Days a week the four weeks can be built on.
    public static let dayRange = 1...4
    /// Weekly growth of walks and runs in the four weeks.
    static let gentleStep = 0.05

    // MARK: The two plans

    /// What the engine needs to know beyond the answers.
    public func setup(experience: TrainingExperience) -> StudioSetup {
        var s = StudioSetup()
        s.experience = experience
        s.place = place
        // Someone new to lifting starts on machines in a gym: they guide the movement and need nobody to help.
        if place == .gym, wish.asksPlace, experience == .beginner { s.strength = StudioStrengthPrefs(style: .machines) }
        return s
    }

    /// The week the first workout is taken from: today and days a day apart, so the engine plans a usual session rather
    /// than one that has to carry a whole week.
    public func probe(today: String) -> StudioAvailability {
        StudioAvailability(days: Self.suggestedDays(today: today, count: 3).map { .init(weekday: $0, minutes: minutes) })
    }

    /// The one workout for today out of a solved week: the first session of the wished kind that is not hard cardio.
    /// Nil when the engine found none.
    public func workoutPlan(from solved: StudioPlan, today: String, weekStart: TrainingWeekStart, now: Int) -> StudioPlan? {
        guard let weekday = StudioDay.weekday(today) else { return nil }
        let week = solved.week(0).filter { !PlanAdaptation.isRest($0) && $0.content != .fixed }
        let wanted = week.first { (wish.asksPlace ? $0.family.isStrength : !$0.family.isStrength) && Self.gentle($0) }
        guard let found = wanted ?? week.first(where: Self.gentle) else { return nil }
        var session = softened(found)
        session.weekday = weekday
        session.startMinute = nil
        // One walk or run on its own is no "long" one.
        if StudioSessionTitle.match(session) == .long { session.title = StudioSessionTitle.easy.english(session.family) }
        var plan = solved
        plan.startDay = PlannedWeek.weekStart(containing: today, weekStart: weekStart)
        plan.phases = [StudioPhase(kind: .base, weeks: 1, template: [session])]
        plan.overrides = [:]
        plan.availability = StudioAvailability(days: [.init(weekday: weekday, minutes: minutes)])
        // The engine names its plans by week and goal. A second first workout of the same day would then pass for the
        // one already done, so each has a name of its own; the four weeks after it too.
        plan.id = "\(solved.id)-first-\(now)"
        plan.updatedAt = now
        plan.firstSteps = self
        return plan
    }

    /// The one workout given out for another day of its week, when it was not done on the day it was made for. Nil when
    /// it already stands on `today`. The session takes a new id, as a made-up one does (`PlanAdaptation.replanMissed`):
    /// the row of a day gone by stays as it is, so the old id would leave today without a row and without a routine. On
    /// the day of grace after the week (`standing`) the plan's week moves along.
    public static func movedToToday(_ plan: StudioPlan, today: String, now: Int) -> StudioPlan? {
        guard plan.firstSteps?.stage == .workout, let since = StudioDay.days(from: plan.startDay, to: today),
              (0...7).contains(since), plan.sessions(on: today).isEmpty,
              let weekday = StudioDay.weekday(today), var session = plan.phases.first?.template.first else { return nil }
        session.weekday = weekday
        session = PlanAdaptation.renamed(session, "\(session.id.prefix { $0 != "@" })@\(today)")
        var moved = plan
        if since == 7 { moved.startDay = StudioDay.add(plan.startDay, 7) }
        moved.phases[0].template = [session]
        moved.overrides = [:]
        moved.availability = StudioAvailability(days: [.init(weekday: weekday, minutes: plan.firstSteps?.minutes ?? session.minutes)])
        moved.updatedAt = now
        return moved
    }

    /// The days offered for the four weeks: the weekday of the first workout and others with a day between.
    public static func suggestedDays(today: String, count: Int) -> [TrainingWeekday] {
        let all = TrainingWeekday.allCases
        guard let first = StudioDay.weekday(today), let at = all.firstIndex(of: first) else {
            return StudioAvailability.quickDefaults(count)
        }
        let offsets: [Int]
        switch count {
        case ...1: offsets = [0]
        case 2: offsets = [0, 3]
        case 3: offsets = [0, 2, 4]
        default: offsets = [0, 2, 4, 5]
        }
        return offsets.map { all[(at + $0) % all.count] }.sorted { $0.rawValue < $1.rawValue }
    }

    /// The availability the four weeks are solved for.
    public func availability(days: Set<TrainingWeekday>) -> StudioAvailability {
        StudioAvailability(days: days.sorted { $0.rawValue < $1.rawValue }.map { .init(weekday: $0, minutes: minutes) })
    }

    /// The first day of the four weeks: this week while one of the days is still to come in it, else the next one.
    public static func weeksStart(today: String, days: Set<TrainingWeekday>, weekStart: TrainingWeekStart) -> String {
        let start = PlannedWeek.weekStart(containing: today, weekStart: weekStart)
        let left = (0..<7).map { StudioDay.add(start, $0) }.contains { day in
            day > today && StudioDay.weekday(day).map(days.contains) == true
        }
        return left ? start : StudioDay.add(start, 7)
    }

    /// Four gentle weeks out of a solved season: its first week, repeated, with hard cardio left out and hardly any
    /// growth. A first week already under way keeps only the days still to come.
    public func weeksPlan(from solved: StudioPlan, startDay: String, today: String, now: Int) -> StudioPlan {
        var plan = solved
        let easy = solved.week(0).map(softened)
        plan.startDay = startDay
        plan.phases = [StudioPhase(kind: .base, weeks: Self.weeks, template: easy,
                                   growth: StudioGrowth(enduranceStep: Self.gentleStep))]
        plan.overrides = [:]
        if startDay <= today {
            plan.overrides[0] = plan.datedWeek(0).filter { $0.day > today }.map(\.session)
        }
        plan.id = "\(solved.id)-weeks-\(now)"
        plan.updatedAt = now
        var steps = self
        steps.stage = .weeks
        plan.firstSteps = steps
        return plan
    }

    /// Whether the tab opens with "one workout first": for someone who hardly trained in the last `inviteDays` days.
    /// Whoever trains without a plan keeps the plain row for a new one.
    public static func invites(recentWorkouts: Int) -> Bool { recentWorkouts <= 2 }
    public static let inviteDays = 28

    static func gentle(_ s: StudioSession) -> Bool { s.family.isStrength || !s.effort.isHard }

    /// The first weeks' form of a session: a hard run or ride becomes an easy one of the same length, and lifts are done
    /// for eight to twelve repetitions. A heavy triple teaches nothing a newcomer can use yet, and whoever comes back
    /// after a long time finds their weight more safely with repetitions in hand.
    func softened(_ s: StudioSession) -> StudioSession {
        var easy = s
        switch s.content {
        case .strength(var strength):
            for e in strength.exercises.indices {
                var exercise = strength.exercises[e]
                guard exercise.sets.contains(where: { ($0.repsMin ?? .max) < Self.reps.lowerBound }) else { continue }
                exercise.sets = exercise.sets.map(Self.softened)
                exercise.restSeconds = min(exercise.restSeconds, 120)
                exercise.variant = nil
                strength.exercises[e] = exercise
            }
            easy.content = .strength(strength)
            // A lift with one set gets its second one while the time allows it.
            for e in strength.exercises.indices {
                let work = strength.exercises[e].sets.filter { $0.kind != .warmup }
                guard work.count == 1, let only = work.first else { continue }
                var more = strength
                more.exercises[e].sets.append(only)
                var longer = easy
                longer.content = .strength(more)
                guard Self.liftMinutes(longer) <= minutes else { continue }
                strength = more; easy = longer
            }
            easy.minutes = max(1, min(Self.liftMinutes(easy), max(minutes, s.minutes)))
        case .endurance where s.effort.isHard:
            easy.effort = .easy
            easy.content = .endurance(StudioEndurance(steps: [
                StudioStep(id: "main", role: .steady, length: .seconds(s.minutes * 60), target: .effort(.easy)),
            ]))
            easy.reasons = []
            easy.isKey = false
        default: break
        }
        return easy
    }

    static let reps = 8...12

    private static func liftMinutes(_ s: StudioSession) -> Int {
        StudioDuration.strengthSeconds(s).map { Int(($0 / 60).rounded(.up)) } ?? s.minutes
    }

    private static func softened(_ set: StudioSet) -> StudioSet {
        guard set.kind != .warmup, set.repsMin != nil else { return set }
        return StudioSet(repsMin: reps.lowerBound, repsMax: reps.upperBound, rir: 3, tempo: set.tempo)
    }

    // MARK: Where the wearer stands

    public enum Standing: Equatable, Sendable {
        /// The one workout waits.
        case workout
        /// It is done: ask for the days.
        case askDays
        /// Its week went by without it: nothing is said, the way in opens again.
        case lapsed
        /// In week `week` (1 to 4).
        case week(Int)
        /// The four weeks are through.
        case through
    }

    /// Reads the standing from the plan and its done rows.
    ///
    /// - Parameter done: ids of the plan's sessions marked done, as "<week>:<session id>".
    /// - Parameter trainedToday: a workout of any kind was recorded since the first workout was given out; whatever it was,
    ///   the wearer trained, so the question for the days may be asked.
    public static func standing(plan: StudioPlan, today: String, done: Set<String>, trained: Bool) -> Standing? {
        guard let steps = plan.firstSteps else { return nil }
        switch steps.stage {
        case .workout:
            if trained || !done.isEmpty { return .askDays }
            // One day of grace: a workout begun on the week's last evening may end after midnight.
            return (StudioDay.days(from: plan.startDay, to: today) ?? .max) > plan.totalWeeks * 7 ? .lapsed : .workout
        case .weeks:
            guard let week = plan.weekIndex(of: today) else { return today < plan.startDay ? .week(1) : .through }
            let last = plan.totalWeeks - 1
            if week == last, let final = plan.datedWeek(last).last(where: { !PlanAdaptation.isRest($0.session) }),
               done.contains("\(last):\(final.session.id)") {
                return .through
            }
            return .week(week + 1)
        }
    }

    // MARK: What you can do now

    /// One set of an exercise, as the look back reads it.
    public struct Lift: Equatable, Sendable {
        public let name: String, day: String
        public let weightKg: Double?, reps: Int?
        public init(name: String, day: String, weightKg: Double?, reps: Int?) {
            self.name = name; self.day = day; self.weightKg = weightKg; self.reps = reps
        }
    }

    /// One walk, run or ride.
    public struct Outing: Equatable, Sendable {
        public let sport: String, day: String
        public let minutes: Int
        public init(sport: String, day: String, minutes: Int) { self.sport = sport; self.day = day; self.minutes = minutes }
    }

    public enum Gain: Equatable, Sendable {
        /// Days trained in the weeks.
        case days(Int)
        /// More weight for an exercise than on its first day.
        case weight(name: String, from: Double, to: Double)
        /// More repetitions at the same weight or without one.
        case reps(name: String, from: Int, to: Int)
        /// Longest outing of a sport against the first one.
        case longer(sport: String, from: Int, to: Int)
        /// Exercises done on two days or more.
        case exercises(Int)
    }

    /// What the four weeks brought, the best first and at most four lines. Only what went up is said; an exercise that
    /// stood still counts among the learned ones.
    public static func gains(trainedDays: Set<String>, lifts: [Lift], outings: [Outing]) -> [Gain] {
        var out: [Gain] = []
        if !trainedDays.isEmpty { out.append(.days(trainedDays.count)) }

        var better: [(share: Double, gain: Gain)] = []
        var learned = 0
        for (name, sets) in Dictionary(grouping: lifts, by: \.name) {
            let days = Set(sets.map(\.day)).sorted()
            guard let first = days.first, let last = days.last, first != last else { continue }
            learned += 1
            func best(_ day: String) -> (kg: Double, reps: Int) {
                sets.filter { $0.day == day }.map { ($0.weightKg ?? 0, $0.reps ?? 0) }.max { $0 < $1 } ?? (0, 0)
            }
            let a = best(first), b = best(last)
            if a.kg > 0, b.kg > a.kg {
                better.append((b.kg / a.kg, .weight(name: name, from: a.kg, to: b.kg)))
            } else if a.kg == b.kg, a.reps > 0, b.reps > a.reps {
                better.append((Double(b.reps) / Double(a.reps), .reps(name: name, from: a.reps, to: b.reps)))
            }
        }
        func text(_ g: Gain) -> String {
            switch g {
            case .weight(let n, _, _), .reps(let n, _, _): return n
            default: return ""
            }
        }
        better.sort { $0.share != $1.share ? $0.share > $1.share : text($0.gain) < text($1.gain) }

        var longer: [Gain] = []
        for (sport, all) in Dictionary(grouping: outings, by: \.sport).sorted(by: { $0.key < $1.key }) {
            let sorted = all.sorted { $0.day < $1.day }
            guard let first = sorted.first, let top = sorted.map(\.minutes).max(), sorted.count > 1,
                  first.minutes > 0, top >= first.minutes + 5 else { continue }
            longer.append(.longer(sport: sport, from: first.minutes, to: top))
        }
        out += better.prefix(longer.isEmpty ? 2 : 1).map(\.gain)
        out += longer.prefix(1)
        if learned > 1 { out.append(.exercises(learned)) }
        return Array(out.prefix(4))
    }
}
