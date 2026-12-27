import Foundation

// MARK: - Training Studio: what the engine's parts exchange
//
// The parts of the planning engine and the types between them:
//
//   AthleteProfile ──▶ PlanSolver ──▶ [StudioCandidate] ──▶ the wearer (or the coach) picks one
//        │                 ▲                 │
//        │          StudioRequest            ▼
//        ├────────▶ PlanSimulation ──▶ StudioForecast (load, form, goal bands)
//        ├────────▶ PlanValidator ──▶ repaired plan + [StudioFinding]   (every plan, whoever wrote it)
//        ├────────▶ PlanAudit ──────▶ StudioAudit (the coach-grade look at a plan)
//        ├────────▶ SessionRegulation / GuidedScript (inside a session)
//        └────────▶ PlanAdaptation / PlanScheduler (the living plan, the calendar)
//
// Every estimate carries where it came from and how sure it is, so no screen and no coach can present a population
// default as the wearer's own value (§9.2 rule 2).
//
// Analysis migration required: no for these types. The stored athlete model is versioned under the analysis recipe
// where it is computed.

/// A value with its range and provenance.
public struct StudioEstimate: Codable, Equatable, Hashable, Sendable {
    public enum Basis: String, Codable, CaseIterable, Sendable {
        /// Measured directly (a lab test, a field test, a logged 1RM).
        case measured
        /// Estimated from the wearer's own data.
        case personal
        /// A population value, used until the wearer's data says more.
        case population
    }

    public var value: Double
    public var low: Double
    public var high: Double
    public var basis: Basis
    /// How many observations the value rests on (sessions, runs, nights).
    public var observations: Int

    public init(value: Double, low: Double? = nil, high: Double? = nil, basis: Basis, observations: Int = 0) {
        self.value = value; self.low = low ?? value; self.high = high ?? value; self.basis = basis
        self.observations = max(0, observations)
    }

    /// Shrinks a personal estimate towards a population prior by the number of observations it rests on: with `k`
    /// observations the personal value gets weight k / (k + priorStrength). The one shrinkage rule of the model.
    public static func shrunk(personal: Double, observations: Int, prior: Double, priorStrength: Double,
                              spread: Double) -> StudioEstimate {
        let k = Double(max(0, observations))
        let w = k / (k + max(0.1, priorStrength))
        let v = w * personal + (1 - w) * prior
        let half = spread / max(1, sqrt(k))
        return StudioEstimate(value: v, low: v - half, high: v + half,
                              basis: observations > 0 ? .personal : .population, observations: observations)
    }
}

/// What the engine knows about the wearer as an athlete (plan point 1). Built daily in the analysis pass and stored;
/// screens and the solver read the stored profile.
public struct AthleteProfile: Codable, Equatable, Sendable {
    /// The estimated 1RM of a catalogue exercise: stored under its id, else under its `ExerciseIdentity` key, the
    /// form the athlete model writes. A goal lift names a catalogue id, so a lookup by id alone never finds the
    /// wearer's logged lifts.
    public func oneRepMax(ofExercise id: String, catalog: [TrainingExercise]) -> StudioEstimate? {
        if let direct = oneRepMax[id] { return direct }
        return catalog.first { $0.id == id }.flatMap { oneRepMax[ExerciseIdentity.key($0)] }
    }

    // Strength
    /// Estimated 1RM by lift (`ExerciseIdentity` key), kilograms.
    public var oneRepMax: [String: StudioEstimate]
    /// Relative gain per week in the main lifts' estimated 1RM over the last block (0.01 = 1 % a week).
    public var strengthGainPerWeek: StudioEstimate?
    /// Hard sets a week per region above which the wearer's lifts stopped improving (personal volume tolerance).
    public var volumeTolerance: [TrainingBodyRegion: StudioEstimate]
    public var experience: TrainingExperience

    // Endurance
    /// Critical speed in metres per second (running), and the distance reserve above it (D′, metres).
    public var criticalSpeed: StudioEstimate?
    public var dPrime: StudioEstimate?
    /// Critical power in watts (cycling), round-2 plan E slice 1. Only a value the wearer states for now
    /// (`StudioSetup.statedCriticalPowerW`, read as `.personal`); nil in every stored profile from before.
    public var criticalPower: StudioEstimate?
    /// Critical swim speed in metres per second (round-2 plan E slice 2), from a 400 and 200 m test the wearer states
    /// for now (`StudioSetup.statedSwimTest`, `.personal`); nil in every stored profile from before.
    public var criticalSwimSpeed: StudioEstimate?
    /// Maximal and resting heart rate, bpm.
    public var maxHeartRate: StudioEstimate?
    public var restingHeartRate: StudioEstimate?
    /// VO2max in ml/kg/min as the app's one resolver reads it (§9.8).
    public var vo2max: StudioEstimate?
    /// Heart-rate drift against pace on steady runs, percent (lower is a better aerobic base).
    public var aerobicDecoupling: StudioEstimate?
    /// Easy running minutes a week the wearer has sustained over the last four weeks.
    public var recentRunMinutesPerWeek: Int?
    /// Minutes a week per endurance sport the wearer has sustained over the last four weeks; nil in every stored
    /// profile from before planning engine 4, which knew running only. Read `weeklyMinutes(_:)`.
    public var recentMinutesPerWeek: [PlannedDay.Family: Int]?
    /// Longest session per family over the last four weeks, minutes.
    public var longestRecentMinutes: [PlannedDay.Family: Int]

    // Recovery
    /// Hours until Charge returned to the usual after a session of each kind.
    public var recoveryHours: [StudioRecoveryKind: StudioEstimate]

    // Behaviour
    /// Share of planned sessions done, by weekday, over the last twelve weeks.
    public var adherenceByWeekday: [TrainingWeekday: StudioEstimate]
    /// Usual start time of sessions, minutes after midnight, by weekday.
    public var usualStartByWeekday: [TrainingWeekday: Int]
    /// Share of a planned session's length the wearer actually trains.
    public var durationKept: StudioEstimate?

    /// The day the profile was computed (yyyy-MM-dd).
    public var computedFor: String
    public var sex: StudioSex

    public init(oneRepMax: [String: StudioEstimate] = [:], strengthGainPerWeek: StudioEstimate? = nil,
                volumeTolerance: [TrainingBodyRegion: StudioEstimate] = [:], experience: TrainingExperience = .beginner,
                criticalSpeed: StudioEstimate? = nil, dPrime: StudioEstimate? = nil,
                maxHeartRate: StudioEstimate? = nil, restingHeartRate: StudioEstimate? = nil,
                vo2max: StudioEstimate? = nil, aerobicDecoupling: StudioEstimate? = nil,
                recentRunMinutesPerWeek: Int? = nil, longestRecentMinutes: [PlannedDay.Family: Int] = [:],
                recoveryHours: [StudioRecoveryKind: StudioEstimate] = [:],
                adherenceByWeekday: [TrainingWeekday: StudioEstimate] = [:],
                usualStartByWeekday: [TrainingWeekday: Int] = [:], durationKept: StudioEstimate? = nil,
                computedFor: String, sex: StudioSex = .unspecified, criticalPower: StudioEstimate? = nil,
                criticalSwimSpeed: StudioEstimate? = nil,
                recentMinutesPerWeek: [PlannedDay.Family: Int]? = nil) {
        self.oneRepMax = oneRepMax; self.strengthGainPerWeek = strengthGainPerWeek
        self.volumeTolerance = volumeTolerance; self.experience = experience
        self.criticalSpeed = criticalSpeed; self.dPrime = dPrime; self.maxHeartRate = maxHeartRate
        self.restingHeartRate = restingHeartRate; self.vo2max = vo2max; self.aerobicDecoupling = aerobicDecoupling
        self.recentRunMinutesPerWeek = recentRunMinutesPerWeek; self.longestRecentMinutes = longestRecentMinutes
        self.recoveryHours = recoveryHours; self.adherenceByWeekday = adherenceByWeekday
        self.usualStartByWeekday = usualStartByWeekday; self.durationKept = durationKept
        self.computedFor = computedFor; self.sex = sex; self.criticalPower = criticalPower
        self.criticalSwimSpeed = criticalSwimSpeed; self.recentMinutesPerWeek = recentMinutesPerWeek
    }

    /// The minutes a week the wearer sustains in one sport, nil without a session of it. Runs read their own value
    /// first, the one a stated amount fills (`StudioSetup.effectiveProfile`).
    public func weeklyMinutes(_ family: PlannedDay.Family) -> Int? {
        family == .running ? recentRunMinutesPerWeek ?? recentMinutesPerWeek?[.running] : recentMinutesPerWeek?[family]
    }

    /// Minutes a week across the endurance sports trained for performance; walks and hikes stay out, since they do not
    /// make an athlete's week a high-volume one. Nil when nothing is known.
    public var weeklyEnduranceMinutes: Int? {
        let known = [PlannedDay.Family.running, .cycling, .swimming, .rowing].compactMap(weeklyMinutes)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    /// The profile a plan of an older engine is checked with: without the weekly minutes that engine did not know, so
    /// a plan already running is never cut by a limit it was not built with.
    func read(forEngine version: Int) -> AthleteProfile {
        guard version < 4 else { return self }
        var p = self
        p.recentMinutesPerWeek = nil
        return p
    }
}

public enum StudioSex: String, Codable, CaseIterable, Sendable { case female, male, unspecified }

/// Session kinds the recovery model tells apart.
public enum StudioRecoveryKind: String, Codable, CaseIterable, Sendable {
    case heavyLowerBody, heavyUpperBody, intervals, longEndurance, easyEndurance
}

/// What the solver is asked for.
public struct StudioRequest: Equatable, Sendable {
    public var goals: StudioGoalStack
    public var availability: StudioAvailability
    public var setup: StudioSetup
    public var periodization: StudioPeriodization
    public var profile: AthleteProfile
    public var limits: PlanLimits
    /// First day of the plan (a week start) and today.
    public var startDay: String
    public var today: String
    /// The day dated goals are looked for from: a race before the plan's first day is no race of this plan.
    var anchorDay: String { max(today, startDay) }
    /// Busy intervals from the device calendar per day (yyyy-MM-dd → [start, end) minutes), already stripped of titles.
    public var busy: [String: [ClosedRange<Int>]]
    /// Weeks to plan when no dated goal sets the length.
    public var openEndedWeeks: Int
    /// Exercises a joint report holds out for now (`ExerciseSwap.held`, 14 days): left out of this solve, never written
    /// into the plan's own avoided list.
    public var held: Set<String> = []
    /// The wearer's age in years, nil when unknown (round-2 plan E slice 6): from 60 the strength maintenance dose is
    /// two sessions of two sets, and the validator and the audit read it. Never stored in the plan.
    public var age: Int? = nil

    public init(goals: StudioGoalStack, availability: StudioAvailability, setup: StudioSetup,
                periodization: StudioPeriodization = .automatic, profile: AthleteProfile, limits: PlanLimits = .init(),
                startDay: String, today: String, busy: [String: [ClosedRange<Int>]] = [:], openEndedWeeks: Int = 12) {
        self.goals = goals; self.availability = availability; self.setup = setup; self.periodization = periodization
        self.profile = profile; self.limits = limits; self.startDay = startDay; self.today = today; self.busy = busy
        self.openEndedWeeks = min(max(4, openEndedWeeks), 52)
    }
}

/// A strategy the solver offers.
public struct StudioStrategy: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// The primary goal gets everything it can use; lower goals keep their maintenance dose.
        case primaryFirst
        /// The goals share the time by their order.
        case balanced
        /// The smallest week that still moves the primary goal and holds the rest.
        case minimal
    }
    public var kind: Kind
    public init(kind: Kind) { self.kind = kind }
}

/// What a plan is expected to do for one goal, as a band, never a promise.
public struct StudioGoalOutlook: Codable, Equatable, Hashable, Sendable {
    public enum Measure: String, Codable, CaseIterable, Sendable {
        /// Race time in seconds.
        case raceTimeS
        /// Estimated 1RM of the goal's lifts, kilograms (sum).
        case oneRepMaxKg
        /// Weekly hard sets for the wanted regions.
        case hardSetsPerWeek
        /// Weekly minutes of moderate or harder activity (health).
        case activeMinutesPerWeek
        /// Critical speed, metres per second.
        case criticalSpeed
    }

    public var goalId: String
    public var measure: Measure
    public var now: Double?
    public var expected: StudioEstimate?
    /// How well the plan serves the goal on a 0...1 scale relative to what the goal could use, for the strategy
    /// comparison bars. Not shown as a number.
    public var coverage: Double

    public init(goalId: String, measure: Measure, now: Double?, expected: StudioEstimate?, coverage: Double) {
        self.goalId = goalId; self.measure = measure; self.now = now; self.expected = expected
        self.coverage = min(max(0, coverage), 1)
    }
}

/// One plan the solver offers.
public struct StudioCandidate: Equatable, Sendable {
    public var strategy: StudioStrategy.Kind
    public var plan: StudioPlan
    public var outlooks: [StudioGoalOutlook]
    public var weeklyMinutes: Int
    /// What the strategy gives up, as goal ids whose coverage is below what they could use.
    public var sacrifices: [String]
    public var conflicts: [StudioGoalConflict]

    public init(strategy: StudioStrategy.Kind, plan: StudioPlan, outlooks: [StudioGoalOutlook], weeklyMinutes: Int,
                sacrifices: [String], conflicts: [StudioGoalConflict]) {
        self.strategy = strategy; self.plan = plan; self.outlooks = outlooks; self.weeklyMinutes = weeklyMinutes
        self.sacrifices = sacrifices; self.conflicts = conflicts
    }
}

/// One finding of the validator or the audit. Codes and numbers, worded by the platforms and readable by the coach.
public struct StudioFinding: Codable, Equatable, Hashable, Sendable {
    public enum Code: String, Codable, CaseIterable, Sendable {
        // Validator: repaired automatically
        case unknownExercise, exerciseMerged, unsafeForLimits, sparedPartLoaded, missingEquipment
        case enduranceJumpCapped, sessionTooLongForDay, hardDaysTooClose, legsBeforeKeySession
        case tooManyHardSetsForRegion, maxStrengthHeldBack, doubleDayNotAllowed
        // Audit: shown, not repaired
        case easyShareLow, easyShareHigh, regionUnderTarget, regionOverTolerance, goalUncovered
        case noLighterWeek, loadRampSteep, monotonousWeek, interferenceSameDay, noRestDay
        case pushPullUneven, noSingleLegWork
        /// From 65 with a health goal or balance work: fewer than three balance days in a week (WHO 2020).
        case balanceDaysShort
        /// The day before a match holds strength, hard work or more than 30 minutes (slice 4a; Malone 2015).
        case matchEveTooHard
        /// The day after a match holds strength, hard work or more than 30 minutes (slice 4a; Nédélec 2012).
        case matchRecoveryShort
        /// The week asks more of the legs, every sport and the leg lifts together, than the weeks before prepared
        /// (`StudioLegLoad`; engine 4). Repaired by shorter sessions where that is enough.
        case legLoadSteep
        /// Heavy leg work on the day after a hard session (engine 4).
        case dayAfterHardNotEasy
        /// More hard sessions, heavy leg days among them, than `maxHardSessions` (engine 4).
        case tooManyHardSessions
    }

    public enum Severity: String, Codable, CaseIterable, Sendable { case info, notice, repaired, blocking }

    public var code: Code
    public var severity: Severity
    public var weekIndex: Int?
    public var sessionId: String?
    /// The numbers the sentence needs ("value", "limit", "region", ...), as strings so both platforms format them.
    public var values: [String: String]

    public init(code: Code, severity: Severity, weekIndex: Int? = nil, sessionId: String? = nil,
                values: [String: String] = [:]) {
        self.code = code; self.severity = severity; self.weekIndex = weekIndex; self.sessionId = sessionId
        self.values = values
    }
}

/// The coach-grade look at a plan (plan point 7).
public struct StudioAudit: Codable, Equatable, Sendable {
    /// Per week: minutes by effort (recovery … sprint) across endurance work.
    public var effortMinutes: [[StudioEffort: Int]]
    /// Per week: hard sets per region, an indirect set counting half (so 1.5 stays 1.5).
    public var hardSets: [[TrainingBodyRegion: Double]]
    /// Per week: planned load in the training-load model's units (for the ramp chart).
    public var weeklyLoad: [Double]
    /// Per week: hours between consecutive hard sessions (the spacing map).
    public var hardSpacingHours: [[Int]]
    /// Per goal: share of what the goal could use (same scale as the outlook coverage).
    public var goalCoverage: [String: Double]
    public var findings: [StudioFinding]
    /// Per week: what the week asks of the legs across every sport (`StudioLegLoad`), nil in an audit from before.
    public var weeklyLegLoad: [Double]?

    public init(effortMinutes: [[StudioEffort: Int]], hardSets: [[TrainingBodyRegion: Double]], weeklyLoad: [Double],
                hardSpacingHours: [[Int]], goalCoverage: [String: Double], findings: [StudioFinding],
                weeklyLegLoad: [Double]? = nil) {
        self.weeklyLegLoad = weeklyLegLoad
        self.effortMinutes = effortMinutes; self.hardSets = hardSets; self.weeklyLoad = weeklyLoad
        self.hardSpacingHours = hardSpacingHours; self.goalCoverage = goalCoverage; self.findings = findings
    }
}

/// The plan run forward before it starts (plan point 3).
public struct StudioForecast: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Hashable, Sendable {
        public var day: String
        public var load: Double
        public var fitness: Double
        public var fatigue: Double
        /// Fitness minus fatigue, the model's "form".
        public var form: Double

        public init(day: String, load: Double, fitness: Double, fatigue: Double, form: Double) {
            self.day = day; self.load = load; self.fitness = fitness; self.fatigue = fatigue; self.form = form
        }
    }
    public var days: [Day]
    public var outlooks: [StudioGoalOutlook]
    /// Days the model expects form to dip lowest (for the "recovery valleys" marks).
    public var valleys: [String]
    /// The wearer's real recent days before the forecast, read the same way (morning form), so the curve runs from
    /// the past into the plan without a seam. Empty without usable history.
    public var past: [Day]

    public init(days: [Day], outlooks: [StudioGoalOutlook], valleys: [String], past: [Day] = []) {
        self.days = days; self.outlooks = outlooks; self.valleys = valleys; self.past = past
    }

    private enum CodingKeys: String, CodingKey { case days, outlooks, valleys, past }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = try c.decode([Day].self, forKey: .days)
        outlooks = try c.decode([StudioGoalOutlook].self, forKey: .outlooks)
        valleys = try c.decode([String].self, forKey: .valleys)
        past = try c.decodeIfPresent([Day].self, forKey: .past) ?? []
    }
}

/// An offer of the living plan (plan point 6). Never applied without the wearer's tap.
public struct StudioOffer: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Make today's session easier (the morning advice said take it easy).
        case lighterToday
        /// Swap today's session with a later one this week.
        case swap
        /// Move a missed key session to a free day and rearrange the rest.
        case replanMissed
        /// A shorter version of today's session with the same main stimulus.
        case compress
        /// A lighter week (signal-based, Q75) or the week's plan B.
        case lighterWeek
        /// Travel: rebuild the coming days for other equipment.
        case travel
        /// Back after illness or a break: the comeback week.
        case comeback
        /// Re-test zones or maxima (field test due).
        case fieldTest
        /// Next week from the weekly review.
        case nextWeek
        /// A kind that keeps feeling rough: its easy sessions as a liked kind, or taken by feel (round-2 plan B.2.2).
        case otherKind
        /// A sore spot: the next two weeks without the exercises and steps that load it (B.2.5).
        case spare
        /// A session said too long or too short twice: the rest of the block shorter or longer (B.2.6).
        case length
    }

    public let id: String
    public var kind: Kind
    public var day: String
    /// The reason codes behind the offer (morning advice level, missed session, calendar conflict, ...).
    public var because: [String]
    /// The plan's sessions as they would be, for the days the offer touches (the preview).
    public var changes: [String: [StudioSession]]
    /// The numbers the sentence needs ("weeks", "minutes", ...), as strings so both platforms format them.
    public var values: [String: String]

    public init(id: String = UUID().uuidString, kind: Kind, day: String, because: [String],
                changes: [String: [StudioSession]], values: [String: String] = [:]) {
        self.id = id; self.kind = kind; self.day = day; self.because = because; self.changes = changes
        self.values = values
    }
}

/// One step of a guided session (plan point 5): what the phone, the watch and Android play.
public struct GuidedStep: Codable, Equatable, Hashable, Sendable {
    public enum Cue: String, Codable, CaseIterable, Sendable {
        case start, halfway, tenSecondsLeft, next, slowDown, speedUp, holdIt, lastOne, done, recoverUntilHeartRate
        case setReady, restOver, nextExercise
    }
    public enum Haptic: String, Codable, CaseIterable, Sendable { case none, tap, double, long, triple }

    public var index: Int
    public var role: StudioStep.Role?
    public var length: StudioStepLength
    /// The band to hold, resolved for this athlete: pace in s/km, heart rate in bpm, or power in W.
    public var paceBand: ClosedRange<Int>?
    /// A swim step: the screens show `paceBand` per 100 m (slice 2). Nil for every other step.
    public var swim: Bool?
    /// The step's fixed cue key ("strides", a swim drill's name), for the screens to word.
    public var cueKey: String?
    public var heartRateBand: ClosedRange<Int>?
    public var powerBand: ClosedRange<Int>?
    public var effort: StudioEffort?
    /// For strength: the exercise and set this step stands for.
    public var exerciseId: String?
    public var setIndex: Int?
    /// The session entry (`StudioExercise.id`), so one exercise listed twice is never ambiguous.
    public var entryId: String?
    /// For strength: the set's kind, planned repetitions and the load suggested before it starts.
    public var setKind: StudioSet.Kind?
    public var reps: ClosedRange<Int>?
    public var suggestedKg: Double?
    /// For mobility: the round (from 0) and the side (0 left, 1 right; nil for a drill done once).
    public var round: Int?
    public var side: Int?
    /// The weakest provenance behind the bands, so a screen can say "from typical values".
    public var basis: StudioEstimate.Basis?
    public var startCue: Cue
    public var haptic: Haptic

    public init(index: Int, role: StudioStep.Role? = nil, length: StudioStepLength, paceBand: ClosedRange<Int>? = nil,
                heartRateBand: ClosedRange<Int>? = nil, powerBand: ClosedRange<Int>? = nil,
                effort: StudioEffort? = nil, exerciseId: String? = nil, setIndex: Int? = nil,
                entryId: String? = nil, setKind: StudioSet.Kind? = nil, reps: ClosedRange<Int>? = nil,
                suggestedKg: Double? = nil, round: Int? = nil, side: Int? = nil,
                basis: StudioEstimate.Basis? = nil, startCue: Cue = .next, haptic: Haptic = .tap) {
        self.index = index; self.role = role; self.length = length; self.paceBand = paceBand
        self.heartRateBand = heartRateBand; self.powerBand = powerBand; self.effort = effort
        self.exerciseId = exerciseId; self.setIndex = setIndex; self.entryId = entryId; self.setKind = setKind
        self.reps = reps; self.suggestedKg = suggestedKg; self.round = round; self.side = side; self.basis = basis
        self.startCue = startCue; self.haptic = haptic
    }
}
