import Foundation

// MARK: - Training Studio: the plan document
//
// One plan for every kind of training. It is a season of phases; each phase has a week template and a rule for how
// the weeks inside it grow; any single week can be replaced by an explicit override (a race week, a week the wearer
// or the coach rewrote). `StudioPlan.week(_:)` is the one reader of "what does week n hold", so the board, Today,
// the guided session, the simulation and the audit can never disagree about a week.
//
// The plan is stored as one versioned JSON document (`trainingPlan` table, WhoopStore); its dated sessions reach
// `PlannedWeek` as `plannedDay` rows of source `.studio` carrying the session in `detail`.
//
// Analysis migration required: no. The plan is the wearer's input.

/// When and how long the wearer can train.
public struct StudioAvailability: Codable, Equatable, Sendable {
    /// One day of the week the wearer can train on.
    public struct Day: Codable, Equatable, Hashable, Sendable {
        public var weekday: TrainingWeekday
        /// Minutes available that day.
        public var minutes: Int
        /// Preferred start, minutes after midnight; nil when any time is fine.
        public var preferredStart: Int?
        /// Two sessions on this day are acceptable (morning and evening).
        public var allowsDouble: Bool

        public init(weekday: TrainingWeekday, minutes: Int, preferredStart: Int? = nil, allowsDouble: Bool = false) {
            self.weekday = weekday; self.minutes = min(max(0, minutes), 6 * 60)
            self.preferredStart = preferredStart; self.allowsDouble = allowsDouble
        }
    }

    public var days: [Day]
    /// Sessions the plan must work around, at fixed weekdays (football practice, a club run).
    public var fixed: [StudioSession]
    /// Read free windows from the device calendar when scheduling.
    public var usesCalendar: Bool
    /// Write the sessions into an own calendar ("NOOP Training").
    public var writesCalendar: Bool

    public init(days: [Day], fixed: [StudioSession] = [], usesCalendar: Bool = false, writesCalendar: Bool = false) {
        var seen = Set<TrainingWeekday>()
        self.days = days.filter { seen.insert($0.weekday).inserted }.sorted { $0.weekday.rawValue < $1.weekday.rawValue }
        self.fixed = fixed; self.usesCalendar = usesCalendar; self.writesCalendar = writesCalendar
    }

    public var weeklyMinutes: Int { days.reduce(0) { $0 + $1.minutes } }
    public func day(_ weekday: TrainingWeekday) -> Day? { days.first { $0.weekday == weekday } }

    // MARK: Days of a sport goal

    /// The days a sport goal is played are fixed sessions like any other: the plan builds around them and the board
    /// shows them. Their ids carry the goal, so the goal's sheet finds and replaces them (S23).
    static func sportSessionId(_ goalId: String, _ weekday: TrainingWeekday) -> String {
        "sport-\(goalId)-\(weekday.rawValue)"
    }

    /// Minutes a played sport session lasts when the wearer has not said.
    public static let defaultSportMinutes = 90
    /// Whether a fixed session is a sport goal's played day (set by `setSportDays`).
    public static func isSportDay(_ s: StudioSession) -> Bool { s.id.hasPrefix("sport-") && !s.serves.isEmpty }

    public func sportSessions(_ goalId: String) -> [StudioSession] {
        fixed.filter { $0.id.hasPrefix("sport-\(goalId)-") }
    }

    /// Replaces the played days of a sport goal; no days removes them. `matchDays` marks the played days that are
    /// matches (`StudioReason.matchDay`); days outside `weekdays` are ignored, and plans from before have none.
    public mutating func setSportDays(_ weekdays: Set<TrainingWeekday>, minutes: Int, title: String, goalId: String,
                                      matchDays: Set<TrainingWeekday> = []) {
        fixed.removeAll { $0.id.hasPrefix("sport-\(goalId)-") }
        for w in weekdays.sorted(by: { $0.rawValue < $1.rawValue }) {
            fixed.append(StudioSession(id: Self.sportSessionId(goalId, w), family: .other, effort: .steady, title: title,
                                       weekday: w, minutes: max(15, minutes), serves: [goalId], content: .fixed,
                                       reasons: matchDays.contains(w) ? [.matchDay] : []))
        }
    }

    /// The played days of a sport goal that are matches.
    public func matchDays(_ goalId: String) -> Set<TrainingWeekday> {
        Set(sportSessions(goalId).filter { $0.reasons.contains(.matchDay) }.map(\.weekday))
    }

    /// Weekdays of every match in the week, for the light-day and recovery-day rules (solver, audit).
    public var allMatchDays: [TrainingWeekday] {
        fixed.filter { $0.reasons.contains(.matchDay) }.map(\.weekday)
    }
}

/// Where, with what and with which body the wearer trains.
public struct StudioSetup: Codable, Equatable, Sendable {
    public var place: PlanIntent.Place
    /// Canonical equipment ids; empty means a full gym.
    public var equipment: Set<String>
    public var experience: TrainingExperience
    /// Body parts to spare (`BodyCare`, the one source the advice reads as well).
    public var spare: Set<BodyCare.Part>
    /// Exercises the wearer wants (`ExerciseIdentity` keys) and does not want.
    public var wanted: [String]
    public var avoided: Set<String>
    public var weightStepKg: Double
    /// Detailed mode shows every lever and number; simple mode words.
    public var detailed: Bool
    /// What the wearer says they run now, for a start without recorded runs: the longest recent run and the running
    /// minutes of a usual week. Recorded runs always win (`effectiveProfile`).
    public var statedLongestRunMinutes: Int?
    public var statedWeeklyRunMinutes: Int?
    /// Minutes of a usual week per endurance sport as the wearer put them right in the builder, and the day they did.
    /// They saw their recorded week there, so their amount counts before it for `statedWeeklyDays`; after that the
    /// recorded weeks hold what they said and win again. Optional, so older setups decode.
    public var statedWeeklyMinutes: [PlannedDay.Family: Int]?
    public var statedWeeklyOn: String?
    /// As long as the window the recorded amount is read over (four weeks).
    public static let statedWeeklyDays = 28
    /// The wearer's answer to the one offer of strength work when no goal asks for it (decided 2026-12-10, S23):
    /// nil not asked (the engine keeps the WHO strength days), false a plan without strength sessions, true two short
    /// ones. A strength, muscle or keep-what-I-have goal plans its own strength whatever this says.
    public var addsStrength: Bool?
    /// The eating goal picked on the builder's nutrition card, or nil for "Not now" (2026-12-11, round 2 A.3). Kept in
    /// the setup so a draft keeps the choice; written to the eating plan only when the plan is started, and only when
    /// no eating plan exists then. Optional, so older setups decode.
    public var eating: PlanIntake.EatingGoal?
    /// How the wearer likes to lift (round-2 plan D); nil leaves the engine as it was.
    public var strength: StudioStrengthPrefs?
    /// Endurance kinds the wearer enjoys, best first (round-2 plan B.2.2), filled from their own answers. Read only for
    /// goals with no sport of their own (health, weight loss, the WHO floor). Optional, so older setups decode.
    public var preferredFamilies: [PlannedDay.Family]?
    /// The wearer's answer to the one balance offer from 65 (round-2 plan E slice 6, the S23 pattern): nil not asked,
    /// false no, true three balance blocks a week. Optional, so older setups decode.
    public var addsBalance: Bool?
    /// The balance level (1 to 4: supported, less support, longer holds, eyes elsewhere) and the day it was set or
    /// last offered; nil reads as level 1 from the plan's start. Optional, so older setups decode.
    public var balanceLevel: Int?
    public var balanceLevelSince: String?
    /// Critical power (or FTP) in watts the wearer states for cycling (round-2 plan E slice 1); a measured value
    /// would win once the athlete model fits one. Optional, so older setups decode.
    public var statedCriticalPowerW: Int?
    /// A swim test the wearer states (round-2 plan E slice 2): 400 m then 200 m, each as fast as they can hold
    /// evenly, in seconds. It gives the critical swim speed (`StudioSwim.css`). Optional, so older setups decode.
    public var statedSwim400S: Int?
    public var statedSwim200S: Int?
    /// The pool the wearer swims in, metres (25 or 50); nil reads as 25.
    public var poolLengthM: Int?

    public init(place: PlanIntent.Place = .gym, equipment: Set<String> = [], experience: TrainingExperience = .beginner,
                spare: Set<BodyCare.Part> = [], wanted: [String] = [], avoided: Set<String> = [],
                weightStepKg: Double = 2.5, detailed: Bool = false, statedLongestRunMinutes: Int? = nil,
                statedWeeklyRunMinutes: Int? = nil, addsStrength: Bool? = nil,
                eating: PlanIntake.EatingGoal? = nil, strength: StudioStrengthPrefs? = nil,
                preferredFamilies: [PlannedDay.Family]? = nil, addsBalance: Bool? = nil) {
        self.place = place; self.equipment = equipment; self.experience = experience; self.spare = spare
        self.wanted = wanted; self.avoided = avoided; self.weightStepKg = max(0.5, weightStepKg); self.detailed = detailed
        self.statedLongestRunMinutes = statedLongestRunMinutes; self.statedWeeklyRunMinutes = statedWeeklyRunMinutes
        self.addsStrength = addsStrength
        self.eating = eating
        self.strength = strength
        self.preferredFamilies = preferredFamilies
        self.addsBalance = addsBalance
    }

    /// The equipment the engine may plan with. An empty set means a full gym only at the gym: at home or outside
    /// with nothing listed the wearer has their body weight, never a barbell (S47).
    public var usableEquipment: Set<String> {
        guard equipment.isEmpty, place != .gym else { return equipment }
        return ["bodyweight"]
    }

    /// Whether the builder offers balance work: from 65 (WHO 2020), once, while it was not answered.
    public static func offersBalance(age: Int?) -> Bool { (age ?? 0) >= StudioConstants.balanceOfferAge }

    /// Whether the plan holds balance blocks: only on the wearer's yes.
    public var wantsBalance: Bool { addsBalance == true }

    /// The eating goal the goal stack suggests on the nutrition card; the wearer picks freely. A weight-loss goal
    /// anywhere in the stack suggests losing, a leading muscle goal building up, everything else keeping the weight.
    public static func suggestedEating(_ stack: StudioGoalStack) -> PlanIntake.EatingGoal {
        if stack.goals.contains(where: { $0.kind == .weightLoss }) { return .lose }
        if stack.goals.first?.kind == .muscle { return .gain }
        return .maintain
    }

    /// Whether the plan trains strength, so the eating plan counts strength days in its protein target: a strength or
    /// muscle goal, or the health dose of strength the stack keeps.
    public func trainsStrength(_ stack: StudioGoalStack) -> Bool {
        stack.goals.contains { $0.isStrength } || strengthDose(stack)
    }

    /// Whether the builder offers strength work: only when no goal in the stack plans strength itself.
    public static func offersStrength(_ stack: StudioGoalStack) -> Bool {
        !stack.isEmpty && !stack.goals.contains { $0.isStrength || $0.kind == .maintain }
    }

    /// Whether goals that only want strength as a health dose (health, weight loss, sport, the WHO floor) get it.
    public func strengthDose(_ stack: StudioGoalStack) -> Bool {
        addsStrength != false || !Self.offersStrength(stack)
    }

    /// The profile the engine plans and checks with: the measured one, with its missing values taken from what the
    /// wearer stated, and their weekly minutes while they correct the recorded ones (`statedWeeklyMinutes`). The one place a stated value enters: the solver, the validator and the audit read their
    /// profile through it, so a plan is checked against the same start it was built from.
    public func effectiveProfile(_ measured: AthleteProfile) -> AthleteProfile {
        var p = measured
        let corrects = statedWeeklyOn.map { p.computedFor < StudioDay.add($0, Self.statedWeeklyDays) } ?? false
        for (family, weekly) in statedWeeklyMinutes ?? [:]
        where weekly > 0 && (corrects || measured.weeklyMinutes(family) == nil) {
            p.recentMinutesPerWeek = (p.recentMinutesPerWeek ?? [:]).merging([family: weekly]) { $1 }
            if family == .running { p.recentRunMinutesPerWeek = weekly }
        }
        if p.recentRunMinutesPerWeek == nil, let weekly = statedWeeklyRunMinutes, weekly > 0 {
            p.recentRunMinutesPerWeek = weekly
        }
        if p.longestRecentMinutes[.running] == nil, let longest = statedLongestRunMinutes, longest > 0 {
            p.longestRecentMinutes[.running] = longest
        }
        if p.criticalPower == nil, let cp = statedCriticalPowerW, StudioConstants.criticalPowerRangeW.contains(cp) {
            p.criticalPower = StudioEstimate(value: Double(cp), basis: .personal)
        }
        if p.criticalSwimSpeed == nil, let t400 = statedSwim400S, let t200 = statedSwim200S,
           let css = StudioSwim.css(t400: Double(t400), t200: Double(t200)) {
            p.criticalSwimSpeed = StudioEstimate(value: css, basis: .personal)
        }
        return p
    }

    /// Whether the measured profile leaves the running start to the wearer's word (no recorded runs).
    public static func needsStatedRunning(_ measured: AthleteProfile) -> Bool {
        measured.recentRunMinutesPerWeek == nil && measured.longestRecentMinutes[.running] == nil
    }
}

/// How the plan is periodised.
public enum StudioPeriodization: String, Codable, CaseIterable, Sendable {
    /// Volume first, intensity rising week by week.
    case linear
    /// Concentrated blocks (accumulation, transmutation, realisation), each with one main focus.
    case block
    /// Heavy, medium and light days alternate within the week (daily undulating).
    case undulating
    /// Endurance: about four fifths easy, the rest hard, little in between.
    case polarized
    /// Endurance: most easy, less moderate, least hard.
    case pyramidal
    /// The engine picks from goal, sport and experience (`Periodization.choose`).
    case automatic
}

/// One phase of the season.
public struct StudioPhase: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Base: volume and technique, mostly easy.
        case base
        /// Build: more specific, harder sessions.
        case build
        /// Peak: race-specific, the highest quality.
        case peak
        /// Taper: volume down, intensity kept, to arrive fresh.
        case taper
        /// The event week.
        case race
        /// A lighter phase after a peak or between blocks.
        case recovery
        /// Holding what is there (busy weeks, the off-season).
        case maintenance
        /// Strength blocks: hypertrophy, strength, peaking.
        case accumulation, intensification, realization
    }

    public let id: String
    public var kind: Kind
    public var weeks: Int
    /// The week the phase repeats, before its growth rule.
    public var template: [StudioSession]
    /// How the weeks grow inside the phase.
    public var growth: StudioGrowth
    /// The part of a sport's season the phase falls in (slice 4b), shown instead of the engine phase's name. Nil for
    /// every plan without season dates.
    public var season: StudioSeasonPart?

    public init(id: String = UUID().uuidString, kind: Kind, weeks: Int, template: [StudioSession],
                growth: StudioGrowth = .init(), season: StudioSeasonPart? = nil) {
        self.id = id; self.kind = kind; self.weeks = max(1, weeks); self.template = template; self.growth = growth
        self.season = season
    }
}

/// The parts of a team sport's season (round-2 plan E slice 4b). Each runs on an engine phase: off-season on
/// recovery then base, pre-season on build (strength and conditioning intervals), in-season on maintenance with one
/// strength session a week (Rønnestad, Nymark, Raastad 2011, JSCR 25:2653-60: one session a week held strength
/// through a season).
public enum StudioSeasonPart: String, Codable, CaseIterable, Sendable {
    case offSeason, preSeason, inSeason
}

/// How the weeks of a phase change from the template. Strength loads progress in the logger by each exercise's own
/// rule (`ProgressionEngine`); this governs session length and set counts.
public struct StudioGrowth: Codable, Equatable, Hashable, Sendable {
    /// Endurance minutes grow by this share per week (0.08 = 8 %), capped by the validator's limit.
    public var enduranceStep: Double
    /// Working sets per exercise grow by one every this many weeks (0 = never).
    public var addSetEveryWeeks: Int
    /// Every this many weeks is a lighter week at `lighterShare` of the volume (0 = no fixed rhythm; the lighter week
    /// then comes only on signal, Q75).
    public var lighterEvery: Int
    public var lighterShare: Double
    /// Sessions (by id) that keep their length through the phase: one that already fills its day holds rather than
    /// shrinking the whole phase's start so it can grow. Lighter weeks still lighten them. Sorted, so the same plan
    /// always encodes the same.
    public var holding: [String]
    /// The strength sessions take turns from week to week (a published programme's A, B, A then B, A, B): in every
    /// second week each strength session holds the next one's content.
    public var alternates: Bool
    /// Swims grow by how often a set is repeated, not by how long each repeat is, so a set of 100 m stays one. Plans
    /// for a race of several sports set it; every other plan keeps the rule it was made with.
    public var repeatsGrow: Bool

    public init(enduranceStep: Double = 0, addSetEveryWeeks: Int = 0, lighterEvery: Int = 0, lighterShare: Double = 0.6,
                holding: [String] = [], alternates: Bool = false, repeatsGrow: Bool = false) {
        self.enduranceStep = min(max(0, enduranceStep), 0.3); self.addSetEveryWeeks = max(0, addSetEveryWeeks)
        self.lighterEvery = max(0, lighterEvery); self.lighterShare = min(max(0.3, lighterShare), 1)
        self.holding = Array(Set(holding)).sorted()
        self.alternates = alternates
        self.repeatsGrow = repeatsGrow
    }

    private enum CodingKeys: String, CodingKey {
        case enduranceStep, addSetEveryWeeks, lighterEvery, lighterShare, holding, alternates, repeatsGrow
    }

    /// Writes `alternates` and `repeatsGrow` only when set, so every plan without them encodes as before.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enduranceStep, forKey: .enduranceStep)
        try c.encode(addSetEveryWeeks, forKey: .addSetEveryWeeks)
        try c.encode(lighterEvery, forKey: .lighterEvery)
        try c.encode(lighterShare, forKey: .lighterShare)
        try c.encode(holding, forKey: .holding)
        if alternates { try c.encode(true, forKey: .alternates) }
        if repeatsGrow { try c.encode(true, forKey: .repeatsGrow) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(enduranceStep: try c.decode(Double.self, forKey: .enduranceStep),
                  addSetEveryWeeks: try c.decode(Int.self, forKey: .addSetEveryWeeks),
                  lighterEvery: try c.decode(Int.self, forKey: .lighterEvery),
                  lighterShare: try c.decode(Double.self, forKey: .lighterShare),
                  holding: try c.decodeIfPresent([String].self, forKey: .holding) ?? [],
                  alternates: try c.decodeIfPresent(Bool.self, forKey: .alternates) ?? false,
                  repeatsGrow: try c.decodeIfPresent(Bool.self, forKey: .repeatsGrow) ?? false)
    }
}

/// Where a plan came from.
public enum StudioOrigin: String, Codable, CaseIterable, Sendable {
    /// The engine built it from the wearer's answers.
    case engine
    /// The coach wrote it.
    case coach
    /// The coach translated a plan the wearer brought (photo, PDF, text).
    case imported
    /// A published system (5/3/1, a half-marathon plan) brought into the Studio.
    case template
    /// The wearer built or rewrote it by hand.
    case hand
}

/// The coach's view on one wish (as `PlanCoachBrief.Critique`): the wearer's wish stays unless they pick the
/// recommendation.
public struct StudioCritique: Codable, Equatable, Hashable, Sendable {
    public var wish: String
    public var recommendation: String
    public var why: String
    /// Whether the wearer took the recommendation.
    public var accepted: Bool

    public init(wish: String, recommendation: String, why: String, accepted: Bool = false) {
        self.wish = wish; self.recommendation = recommendation; self.why = why; self.accepted = accepted
    }
}

/// The Studio plan.
public struct StudioPlan: Codable, Equatable, Sendable, Identifiable {
    public static let schemaVersion = 1

    public var schema: Int
    public internal(set) var id: String
    public var title: String
    public var goals: StudioGoalStack
    public var availability: StudioAvailability
    public var setup: StudioSetup
    public var periodization: StudioPeriodization
    /// The first day of week 1 (yyyy-MM-dd), a week start by the wearer's setting.
    public var startDay: String
    public var phases: [StudioPhase]
    /// Explicit weeks by index (0-based) that replace what the phase would make.
    public var overrides: [Int: [StudioSession]]
    public var origin: StudioOrigin
    /// The strategy the plan was chosen as (`StudioStrategy.Kind`), when the engine offered several.
    public var strategy: StudioStrategy.Kind?
    /// The coach's notes on the plan's idea, in its words.
    public var coachNotes: String?
    public var critiques: [StudioCritique]
    /// The wearer's own message the plan was built from (kept on the device with the plan).
    public var wearerMessage: String?
    public var createdAt: Int
    public var updatedAt: Int
    /// The planning engine's version that made the plan (`StudioEngine.version`), nil for plans from before it was
    /// recorded, which read as 1. A newer engine never rewrites a running plan by itself (S27).
    public var engine: Int?
    /// When and where the wearer means to train (round-2 plan A.7), read by the session reminders; nil until set.
    public var intention: StudioIntention?
    /// What the plan should bring the wearer (round-2 plan C.P2.6): at most three reasons and their own words, read
    /// by the weekly line only; nil until picked.
    public var motives: [StudioMotive]?
    public var ownWhy: String?
    /// Set on the two plans of a newcomer's first weeks (`StudioFirstSteps`): the one workout they start with and the
    /// four weeks made from it. Nil for every other plan.
    public var firstSteps: StudioFirstSteps?

    /// The engine version the plan was made under.
    public var engineVersion: Int { engine ?? 1 }

    public init(id: String = UUID().uuidString, title: String, goals: StudioGoalStack, availability: StudioAvailability,
                setup: StudioSetup, periodization: StudioPeriodization = .automatic, startDay: String,
                phases: [StudioPhase], overrides: [Int: [StudioSession]] = [:], origin: StudioOrigin = .engine,
                strategy: StudioStrategy.Kind? = nil, coachNotes: String? = nil, critiques: [StudioCritique] = [],
                wearerMessage: String? = nil, createdAt: Int, updatedAt: Int? = nil) {
        self.schema = Self.schemaVersion
        self.id = id; self.title = title; self.goals = goals; self.availability = availability; self.setup = setup
        self.periodization = periodization; self.startDay = startDay; self.phases = phases; self.overrides = overrides
        self.origin = origin; self.strategy = strategy; self.coachNotes = coachNotes; self.critiques = critiques
        self.wearerMessage = wearerMessage; self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt
    }

    // MARK: Reading the season

    public var totalWeeks: Int { phases.reduce(0) { $0 + $1.weeks } }

    /// The phase week `index` falls in and the index inside that phase.
    public func phase(ofWeek index: Int) -> (phase: StudioPhase, weekInPhase: Int)? {
        guard index >= 0 else { return nil }
        var start = 0
        for p in phases {
            if index < start + p.weeks { return (p, index - start) }
            start += p.weeks
        }
        return nil
    }

    /// The week index a day falls in, nil before the start or after the end.
    public func weekIndex(of day: String) -> Int? {
        guard let d = StudioDay.days(from: startDay, to: day), d >= 0 else { return nil }
        let i = d / 7
        return i < totalWeeks ? i : nil
    }

    /// The first day of week `index`.
    public func weekStart(_ index: Int) -> String { StudioDay.add(startDay, index * 7) }

    /// What week `index` holds: the override when there is one, else the phase template grown by its rule. The one
    /// reader of a week.
    public func week(_ index: Int) -> [StudioSession] {
        if let explicit = overrides[index] { return StudioChain.joined(explicit) }
        guard let (phase, n) = phase(ofWeek: index) else { return [] }
        return StudioChain.joined(StudioGrowthRule.apply(phase.growth, to: phase.template, weekInPhase: n))
    }

    /// The sessions of week `index` with their dates.
    public func datedWeek(_ index: Int) -> [(day: String, session: StudioSession)] {
        let start = weekStart(index)
        guard let startWeekday = StudioDay.weekday(start) else { return [] }
        return week(index).map { s in
            let offset = (s.weekday.rawValue - startWeekday.rawValue + 7) % 7
            return (StudioDay.add(start, offset), s)
        }.sorted { ($0.day, $0.session.startMinute ?? 0) < ($1.day, $1.session.startMinute ?? 0) }
    }

    /// The first session after `day` (yyyy-MM-dd), rest days left out, from the week `day` falls in or the next one; from
    /// the first week while the plan has not started. With `sessionId`, a later session on the same day comes first
    /// (the evening session after the morning one). The one reader of "what comes next" for the plan card and the
    /// screen after a guided session (S30).
    public func nextSession(after day: String, sessionId: String? = nil) -> (day: String, session: StudioSession)? {
        let index = weekIndex(of: day) ?? (day < startDay ? 0 : totalWeeks)
        guard index < totalWeeks else { return nil }
        let dated = (index..<min(index + 2, totalWeeks)).flatMap { datedWeek($0) }
        if let sessionId, let at = dated.firstIndex(where: { $0.day == day && $0.session.id == sessionId }) {
            return dated[(at + 1)...].first { $0.session.intent != .rest }
        }
        return dated.first { $0.day > day && $0.session.intent != .rest }
    }

    /// The sessions planned for `day` (yyyy-MM-dd) in their order, rest days left out; empty outside the season. The
    /// one reader of "today's Studio sessions" for the phone's plan card, the watch pack and Android.
    public func sessions(on day: String) -> [StudioSession] {
        guard let index = weekIndex(of: day) else { return [] }
        return datedWeek(index).filter { $0.day == day }.map(\.session).filter {
            if case .rest = $0.content { return false }
            return true
        }
    }

    /// The endurance sessions of `day` with at least one step: the ones a guided session plays (`GuidedScript`).
    public func guidedEnduranceSessions(on day: String) -> [StudioSession] {
        sessions(on: day).filter {
            if case .endurance(let e) = $0.content { return !e.steps.isEmpty }
            return false
        }
    }

    /// Whether week `index` is a lighter week by the phase's fixed rhythm.
    public func isLighterWeek(_ index: Int) -> Bool {
        guard overrides[index] == nil, let (phase, n) = phase(ofWeek: index), phase.growth.lighterEvery > 0 else {
            return false
        }
        return (n + 1) % phase.growth.lighterEvery == 0
    }

    // MARK: Changing one week

    /// The plan with one session of week `index` replaced (matched by id). The week becomes an override, so the
    /// phase template and every other week stay as they were. Unchanged when the week holds no such session.
    public func replacing(_ session: StudioSession, inWeek index: Int, now: Int) -> StudioPlan {
        var sessions = week(index)
        guard let at = sessions.firstIndex(where: { $0.id == session.id }) else { return self }
        // A run put on another day than its ride, as in its sheet's day picker, is a run of its own.
        sessions[at] = session.weekday == sessions[at].weekday ? session : StudioChain.alone(session)
        var out = self
        out.overrides[index] = sessions
        out.updatedAt = now
        return out
    }

    /// The plan with a session of week `index` moved to another weekday of the same week. The board offers a day;
    /// the validator then judges spacing as for any other change.
    public func moving(sessionId: String, inWeek index: Int, to weekday: TrainingWeekday, now: Int) -> StudioPlan {
        guard let found = week(index).first(where: { $0.id == sessionId }), found.weekday != weekday else { return self }
        // A run moved away from its ride becomes a run of its own; a moved ride takes its run along (`week`).
        var s = StudioChain.alone(found)
        s.weekday = weekday
        s.startMinute = nil
        if !s.reasons.contains(.wantedByWearer) { s.reasons.append(.wantedByWearer) }
        return replacing(s, inWeek: index, now: now)
    }

    /// The plan with a session of week `index` removed (a rest day where it was).
    public func removing(sessionId: String, inWeek index: Int, now: Int) -> StudioPlan {
        let sessions = week(index)
        guard sessions.contains(where: { $0.id == sessionId }) else { return self }
        var out = self
        out.overrides[index] = sessions.filter { $0.id != sessionId }
        out.updatedAt = now
        return out
    }

    // MARK: Storage

    public func encoded() -> String? {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    public static func decode(_ raw: String?) -> StudioPlan? {
        guard let data = raw?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(StudioPlan.self, from: data)
    }
}

/// The growth rule, kept apart so the simulation and the audit apply exactly what the board shows.
public enum StudioGrowthRule {
    /// The week with each strength session's content (and title) taken from the next distinct session in weekday
    /// order: A, B, A becomes B, A, B.
    static func alternated(_ template: [StudioSession]) -> [StudioSession] {
        let strength = template.indices.filter { if case .strength = template[$0].content { return true }; return false }
            .sorted { template[$0].weekday.rawValue < template[$1].weekday.rawValue }
        var turns: [(String, StudioContent)] = []
        for k in strength where !turns.contains(where: { $0.0 == template[k].title }) {
            turns.append((template[k].title, template[k].content))
        }
        guard turns.count > 1 else { return template }
        var out = template
        for k in strength {
            guard let at = turns.firstIndex(where: { $0.0 == template[k].title }) else { continue }
            let next = turns[(at + 1) % turns.count]
            out[k].title = next.0
            out[k].content = next.1
        }
        return out
    }

    public static func apply(_ growth: StudioGrowth, to template: [StudioSession], weekInPhase n: Int) -> [StudioSession] {
        let lighter = growth.lighterEvery > 0 && (n + 1) % growth.lighterEvery == 0
        // Weeks of growth before this one, not counting earlier lighter weeks.
        let lighterBefore = growth.lighterEvery > 0 ? n / growth.lighterEvery : 0
        let grown = n - lighterBefore
        var template = template
        if growth.alternates, n % 2 == 1 { template = alternated(template) }
        return template.map { s in
            var s = s
            switch s.content {
            case .endurance(var e):
                let factor = lighter ? growth.lighterShare
                    : growth.holding.contains(s.id) ? 1 : pow(1 + growth.enduranceStep, Double(grown))
                if factor != 1 {
                    // A swim keeps whole lengths (slice 2): its metres move in steps of one pool length, read from
                    // its drill lengths (`StudioSwim` swims a drill as one length), 25 m when it has none.
                    let length: Double? = s.family != .swimming ? nil
                        : e.flattened.lazy.compactMap { step -> Double? in
                            guard step.role == .drill, case .meters(let m) = step.length else { return nil }
                            return m
                        }.first ?? 25
                    let byRepeats = growth.repeatsGrow && s.family == .swimming
                    e = StudioEndurance(steps: e.steps.map { step in
                        guard byRepeats, step.isGroup else { return scale(step, factor, length: length) }
                        var step = step
                        step.repeats = max(1, Int(Double(step.repeats) * factor))
                        return step
                    })
                    s.content = .endurance(e)
                    s.minutes = Int((Double(s.minutes) * factor).rounded())
                }
            case .strength(var st):
                if lighter {
                    st.exercises = st.exercises.map { ex in
                        var ex = ex
                        let working = ex.sets.filter { $0.kind != .warmup }
                        let keep = max(1, Int((Double(working.count) * growth.lighterShare).rounded()))
                        var kept = 0
                        ex.sets = ex.sets.filter { set in
                            guard set.kind != .warmup else { return true }
                            kept += 1
                            return kept <= keep
                        }
                        return ex
                    }
                    s.minutes = Int((Double(s.minutes) * growth.lighterShare).rounded())
                } else if growth.addSetEveryWeeks > 0 {
                    let extra = grown / growth.addSetEveryWeeks
                    if extra > 0 {
                        st.exercises = st.exercises.map { ex in
                            var ex = ex
                            if let last = ex.sets.last(where: { $0.kind == .working }) {
                                ex.sets.append(contentsOf: Array(repeating: last, count: extra))
                            }
                            return ex
                        }
                    }
                }
                s.content = .strength(st)
            default: break
            }
            return s
        }
    }

    /// Scales the main (work and steady) steps' time or distance; warm-up and cool-down stay as written.
    private static func scale(_ step: StudioStep, _ f: Double, length: Double? = nil) -> StudioStep {
        var step = step
        if step.isGroup {
            step.children = step.children.map { scale($0, f, length: length) }
            return step
        }
        guard step.role == .work || step.role == .steady else { return step }
        switch step.length {
        case .seconds(let s): step.length = .seconds(Int((Double(s) * f).rounded()))
        case .meters(let m):
            if let length { step.length = .meters(max(length, (m * f / length).rounded(.down) * length)) }
            else { step.length = .meters((m * f).rounded()) }
        default: break
        }
        return step
    }
}
