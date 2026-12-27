import Foundation

// MARK: - Training Studio: one session of any kind
//
// A session is what one planned day entry holds: a strength session with every set, an endurance session as a
// sequence of steps with targets, a mobility session as drills, or rest. The coach writes the same structure the
// screens edit, so "the coach writes the whole plan" and "the wearer can change everything" are one format.
//
// Analysis migration required: no. Plans are input.

/// How hard a step or a session feels, in words a wearer understands without a heart-rate strap. The ladder maps to
/// heart-rate zones and to the athlete's own paces in `StudioTarget`; the words are what the screens show in the
/// simple mode.
public enum StudioEffort: String, Codable, CaseIterable, Comparable, Sendable {
    /// Very easy: recovery, warming up, cooling down.
    case recovery
    /// Easy: you can hold a conversation.
    case easy
    /// Steady: breathing deeper, short sentences.
    case steady
    /// Comfortably hard: a few words at a time (tempo, marathon to half marathon effort).
    case tempo
    /// Hard but even: around the effort you could hold for about an hour (threshold).
    case threshold
    /// Very hard: a few minutes at a time (VO2max intervals).
    case hard
    /// All out: seconds (sprints, strides).
    case sprint

    /// The heart-rate zone (1 to 5) the effort sits in on the five-zone scale the app uses.
    public var zone: Int {
        switch self {
        case .recovery: return 1
        case .easy: return 2
        case .steady: return 3
        case .tempo: return 3
        case .threshold: return 4
        case .hard, .sprint: return 5
        }
    }

    /// Whether the effort counts as hard work for spacing and intensity distribution (above the first threshold's
    /// easy domain). Tempo counts as moderate, threshold and above as hard.
    public var isHard: Bool { self >= .threshold }
    public var isEasy: Bool { self <= .easy }

    private var order: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (a: StudioEffort, b: StudioEffort) -> Bool { a.order < b.order }
}

/// What a step aims for. The simple mode shows the effort words; the detailed mode the number the wearer picked.
public enum StudioTarget: Codable, Equatable, Hashable, Sendable {
    case effort(StudioEffort)
    /// Heart-rate zone 1 to 5.
    case zone(Int)
    /// Pace in seconds per kilometre, from fastest to slowest allowed.
    case pace(fastS: Int, slowS: Int)
    /// Heart rate in beats per minute.
    case heartRate(low: Int, high: Int)
    /// Power in watts (cycling, rowing).
    case power(low: Int, high: Int)
    /// Pace as a share of the athlete's critical speed (1.0 = critical speed). Resolved to a pace when the session
    /// is guided, so a plan keeps fitting as the athlete gets fitter.
    case criticalSpeedShare(low: Double, high: Double)
    /// Power as a share of the athlete's critical power (1.0 = critical power), cycling only (round-2 plan E slice
    /// 1). Resolved to watts when the session is guided.
    case criticalPowerShare(low: Double, high: Double)
    /// Swim pace as a share of the athlete's critical swim speed (1.0 = CSS), swimming only (slice 2).
    case cssShare(low: Double, high: Double)

    /// The effort the target stands for, for spacing and distribution rules that must read every kind of target.
    public var effort: StudioEffort {
        switch self {
        case .effort(let e): return e
        case .zone(let z):
            switch z { case ...1: return .recovery; case 2: return .easy; case 3: return .steady; case 4: return .threshold
            default: return .hard }
        case .criticalSpeedShare(let low, let high):
            // The one table: the band reads as the effort of its middle (`StudioTargetResolver`).
            return StudioTargetResolver.effort(ofCriticalSpeedShare: (low + high) / 2)
        case .criticalPowerShare(let low, let high):
            return StudioTargetResolver.effort(ofCriticalPowerShare: (low + high) / 2)
        case .cssShare(let low, let high):
            return StudioTargetResolver.effort(ofCSSShare: (low + high) / 2)
        case .pace, .heartRate, .power:
            // Absolute numbers carry no effort without the athlete; `StudioTargetResolver` reads them with the profile.
            return .steady
        }
    }
}

/// How long a step lasts.
public enum StudioStepLength: Codable, Equatable, Hashable, Sendable {
    case seconds(Int)
    case meters(Double)
    /// A recovery that ends when the heart rate falls below this value (bpm), capped at `maxSeconds`.
    case untilHeartRateBelow(bpm: Int, maxSeconds: Int)
    /// Open: the wearer ends the step (a warm-up "until ready").
    case open
}

/// One step of an endurance session, or a group of steps repeated.
public struct StudioStep: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Role: String, Codable, CaseIterable, Sendable {
        case warmup, work, recover, cooldown, steady, strides
        /// A technique drill (swimming, round-2 plan E slice 2); its `cue` names the drill.
        case drill
    }

    public let id: String
    public var role: Role
    public var length: StudioStepLength
    public var target: StudioTarget?
    /// For a repeat group: the steps inside, done `repeats` times. Empty for a plain step.
    public var children: [StudioStep]
    public var repeats: Int
    /// A cue the guided session reads out (fixed key or the coach's short words).
    public var cue: String?

    public init(id: String = UUID().uuidString, role: Role, length: StudioStepLength, target: StudioTarget? = nil,
                children: [StudioStep] = [], repeats: Int = 1, cue: String? = nil) {
        self.id = id; self.role = role; self.length = length; self.target = target
        self.children = children; self.repeats = max(1, repeats); self.cue = cue
    }

    public var isGroup: Bool { !children.isEmpty }

    /// The steps in the order they are done, groups unrolled.
    public var flattened: [StudioStep] {
        guard isGroup else { return [self] }
        return (0..<repeats).flatMap { _ in children.flatMap(\.flattened) }
    }
}

/// An endurance session: running, walking, cycling, swimming, rowing or hiking.
public struct StudioEndurance: Codable, Equatable, Hashable, Sendable {
    public var steps: [StudioStep]
    public init(steps: [StudioStep]) { self.steps = steps }

    public var flattened: [StudioStep] { steps.flatMap(\.flattened) }
}

/// One planned set of a strength exercise.
public struct StudioSet: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case warmup
        case working
        /// The heaviest set of the day; the back-off sets are set from how it went.
        case top
        /// Lighter sets after a top set.
        case backoff
        /// As many repetitions as possible, the last set of a progression check.
        case amrap
    }

    public var kind: Kind
    public var repsMin: Int?
    public var repsMax: Int?
    /// Repetitions in reserve the set aims to finish with (0 = to failure).
    public var rir: Double?
    /// Load as a share of the estimated 1RM, used when the athlete model knows the lift.
    public var percent1RM: Double?
    /// A fixed load in kilograms, when the planner or the wearer set one.
    public var weightKg: Double?
    /// Tempo as eccentric-pause-concentric-pause seconds, "3-1-1-0".
    public var tempo: String?
    /// Holds and carries.
    public var durationS: Int?
    /// For a back-off set: the load as a share of the top set's load.
    public var backoffShare: Double?

    public init(kind: Kind = .working, repsMin: Int? = nil, repsMax: Int? = nil, rir: Double? = nil,
                percent1RM: Double? = nil, weightKg: Double? = nil, tempo: String? = nil, durationS: Int? = nil,
                backoffShare: Double? = nil) {
        self.kind = kind; self.repsMin = repsMin; self.repsMax = repsMax ?? repsMin; self.rir = rir
        self.percent1RM = percent1RM; self.weightKg = weightKg; self.tempo = tempo; self.durationS = durationS
        self.backoffShare = backoffShare
    }

    /// Whether the set counts as a hard set for weekly volume (a working set taken within about four repetitions of
    /// failure, the convention the volume research counts in).
    public var isHard: Bool { kind != .warmup && (rir ?? 2) <= StudioConstants.hardSetRIRMax }
}

/// One exercise of a strength session.
public struct StudioExercise: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    /// Catalogue id (`noop:…` preferred; aliases resolve through `ExerciseIdentity`).
    public var exerciseId: String
    public var sets: [StudioSet]
    public var restSeconds: Int
    /// Exercises with the same group number run as a superset, in order.
    public var supersetGroup: Int?
    public var note: String?
    /// Why the exercise is there (round-2 plan D.8); nil for plans from before, which read "Supports the main lifts".
    public var why: [StudioExerciseReason]?
    /// The movement slot it fills, so a swap for the whole plan can be kept as a `PlanPin`.
    public var slot: PlanPinSlot?
    /// A harder form of a main lift (paused, slow lowering, deficit).
    public var variant: StudioLiftVariant?

    public init(id: String = UUID().uuidString, exerciseId: String, sets: [StudioSet], restSeconds: Int = 120,
                supersetGroup: Int? = nil, note: String? = nil, why: [StudioExerciseReason]? = nil,
                slot: PlanPinSlot? = nil, variant: StudioLiftVariant? = nil) {
        self.id = id; self.exerciseId = exerciseId; self.sets = sets; self.restSeconds = max(0, restSeconds)
        self.supersetGroup = supersetGroup; self.note = note
        self.why = why; self.slot = slot; self.variant = variant
    }
}

public struct StudioStrength: Codable, Equatable, Hashable, Sendable {
    public var exercises: [StudioExercise]
    /// How the logger moves the loads from session to session (`ProgressionEngine`): linear for a beginner or a
    /// linear programme, double progression otherwise, `.off` when the wearer steers by hand. Nil (a plan from before)
    /// reads as double progression.
    public var progression: ProgressionPolicy?
    public init(exercises: [StudioExercise], progression: ProgressionPolicy? = nil) {
        self.exercises = exercises; self.progression = progression
    }
}

/// One mobility drill, a catalogue exercise or a stretch held for a time.
public struct StudioDrill: Codable, Equatable, Hashable, Sendable {
    public var exerciseId: String?
    /// A fixed drill key when the catalogue has none ("hip-90-90", "thoracic-rotation").
    public var key: String?
    public var seconds: Int
    public var perSide: Bool
    public var rounds: Int
    /// A fixed cue key the screens word ("one-hand", "eyes"), for the balance levels (round-2 plan E slice 6). Nil for
    /// every drill from before.
    public var cue: String?

    public init(exerciseId: String? = nil, key: String? = nil, seconds: Int, perSide: Bool = false, rounds: Int = 1,
                cue: String? = nil) {
        self.exerciseId = exerciseId; self.key = key; self.seconds = max(5, seconds); self.perSide = perSide
        self.rounds = max(1, rounds); self.cue = cue
    }
}

/// What a session holds.
public enum StudioContent: Codable, Equatable, Hashable, Sendable {
    case strength(StudioStrength)
    case endurance(StudioEndurance)
    case mobility([StudioDrill])
    /// A sport practice or match the plan works around (football training on Tuesday).
    case fixed
    case rest
}

/// One session of a Studio plan, placed on a weekday of a week template.
public struct StudioSession: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public var family: PlannedDay.Family
    public var effort: StudioEffort
    public var title: String
    public var weekday: TrainingWeekday
    /// Minutes after midnight the session is planned for, when the wearer or the scheduler set a time.
    public var startMinute: Int?
    public var minutes: Int
    /// The session the week is built around (long run, key intervals, the heavy day). Re-planning protects it first.
    public var isKey: Bool
    /// Goals the session serves (`StudioGoal.id`).
    public var serves: [String]
    public var content: StudioContent
    /// Why the session is there, as reason codes the screens word (`StudioReason`).
    public var reasons: [StudioReason]
    /// The id of the session of the same day this one follows without a break: the ride before a run off the bike, the
    /// leg before a leg of a race of several sports (`StudioChain`).
    public var brickAfter: String?

    public init(id: String = UUID().uuidString, family: PlannedDay.Family, effort: StudioEffort, title: String,
                weekday: TrainingWeekday, startMinute: Int? = nil, minutes: Int, isKey: Bool = false,
                serves: [String] = [], content: StudioContent, reasons: [StudioReason] = [],
                brickAfter: String? = nil) {
        self.brickAfter = brickAfter
        self.id = id; self.family = family; self.effort = effort; self.title = title; self.weekday = weekday
        self.startMinute = startMinute.map { min(max(0, $0), 24 * 60 - 1) }
        self.minutes = max(0, minutes); self.isKey = isKey; self.serves = serves; self.content = content
        self.reasons = reasons
    }

    /// The race of a dated goal (`StudioReason.raceDay`).
    public var isRace: Bool { reasons.contains(.raceDay) }

    /// Whether the session counts toward a day's one session (two with `allowsDouble`). A short mobility block
    /// beside a run or a lift does not, nor does a run that belongs to the ride before it: the solver, the validator and
    /// the board read this one rule.
    public var countsTowardDayLimit: Bool { family != .mobility && brickAfter == nil }

    /// The coarse intent every other planner reads (`PlannedWeek`, diet plan, Today).
    public var intent: PlannedDay.Intent {
        if case .rest = content { return .rest }
        if family == .mobility { return .mobility }
        if effort.isHard { return .hard }
        if effort >= .steady { return .moderate }
        return .easy
    }

    /// Whether the session loads the legs heavily (strength with leg-dominant exercises is decided by the audit with
    /// the catalogue; endurance hard sessions on legs count here).
    public var isHardEndurance: Bool {
        guard case .endurance = content else { return false }
        return effort.isHard || isKey
    }

    /// Whether the session anchors a key day for the spacing and heavy-legs rules: hard endurance, or a fixed session
    /// that is hard, key or a sport's played day, in any family (a club training, a match). One reader for the
    /// solver, the validator and the audit (S25). It does not count as endurance intensity.
    public var anchorsKeyDay: Bool {
        if isHardEndurance { return true }
        guard case .fixed = content else { return false }
        return effort.isHard || isKey || StudioAvailability.isSportDay(self)
    }
}

/// Why a session or a choice is in the plan. Codes, so both platforms word them and the coach can name them.
public enum StudioReason: String, Codable, CaseIterable, Sendable {
    case servesPrimaryGoal, maintenanceDose, keyLongSession, keyIntervals, heavyDay, easyVolume, recoveryDay
    case sparesBodyPart, wantedRegion, wantedByWearer, coachRecommendation, fieldTest, taper, deload
    case placedAfterKeyRun, placedInFreeWindow, movedForCalendar, shortenedForTime, keptFromImport
    /// The race itself: its length is the race's, so day budgets and growth caps do not apply to it.
    case raceDay
    /// A balance block the wearer said yes to (round-2 plan E slice 6).
    case balance
    /// A sport goal's played day that is a match (round-2 plan E slice 4a): the day before stays light, the day after
    /// is for recovery.
    case matchDay
    /// Strength or mobility shaped by the sport the wearer plays (`StudioSports`, slice 5).
    case sportSupport
    /// A run straight after a ride, so the legs learn the change.
    case brickRun
    /// Race effort practised inside a longer session.
    case raceEffort
    /// A swim outside the pool.
    case openWater
}
