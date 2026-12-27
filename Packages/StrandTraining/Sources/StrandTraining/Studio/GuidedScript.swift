import Foundation

// MARK: - Training Studio: the guided-session script (plan point 5)
//
// One session turned into the ordered steps the iPhone, the Apple Watch and Android play: endurance steps with their
// groups unrolled and their bands resolved for the athlete, one step per strength set with the rests between, one
// step per mobility drill, side and round. The platforms only play the script; what is said and when is decided here.
//
// `GuidedStep` holds one start cue. Cues inside a step (halfway, ten seconds left) come from `marks(for:)`, keyed by
// step index, until the step type carries them itself.
//
// Analysis migration required: no. A script is built from a plan when a session starts and is not stored.

public enum GuidedScript {
    /// A cue inside a step, at a time or a distance from the step's start.
    public struct Mark: Equatable, Hashable, Sendable {
        public var stepIndex: Int
        public var atSecond: Int?
        public var atMeters: Double?
        public var cue: GuidedStep.Cue
        public var haptic: GuidedStep.Haptic

        public init(stepIndex: Int, atSecond: Int? = nil, atMeters: Double? = nil, cue: GuidedStep.Cue,
                    haptic: GuidedStep.Haptic = .tap) {
            self.stepIndex = stepIndex; self.atSecond = atSecond; self.atMeters = atMeters; self.cue = cue
            self.haptic = haptic
        }
    }

    /// Timed steps at least this long get a halfway cue (4 min), distance steps from 1000 m. NOOP choices: shorter
    /// steps are over before a halfway word helps.
    public static let halfwayMinSeconds = 240
    public static let halfwayMinMeters = 1000.0
    /// The "ten seconds left" cue before a timed work step ends.
    public static let lastSecondsLead = 10

    /// The steps of `session` in the order they are done, indices from 0, closed by a zero-length `.done` step with
    /// the triple haptic. Fixed, rest and empty sessions give no steps. `populationMaxHeartRate` is the app's one
    /// age-based maximal heart rate, used (and flagged) only when the profile has none.
    public static func make(session: StudioSession, profile: AthleteProfile?,
                            populationMaxHeartRate: Double? = nil) -> [GuidedStep] {
        var steps: [GuidedStep]
        switch session.content {
        case .endurance(let e):
            steps = endurance(e, session: session, profile: profile, populationMax: populationMaxHeartRate)
        case .strength(let s): steps = strength(s)
        case .mobility(let drills): steps = mobility(drills)
        case .fixed, .rest: steps = []
        }
        guard !steps.isEmpty else { return [] }
        steps[0].startCue = .start
        steps.append(GuidedStep(index: 0, length: .seconds(0), startCue: .done, haptic: .triple))
        for i in steps.indices { steps[i].index = i }
        return steps
    }

    /// The cues inside the steps: halfway for long steps, ten seconds left before a timed work step ends.
    public static func marks(for steps: [GuidedStep]) -> [Mark] {
        steps.flatMap { s -> [Mark] in
            var out: [Mark] = []
            switch s.length {
            case .seconds(let n):
                if n >= halfwayMinSeconds { out.append(Mark(stepIndex: s.index, atSecond: n / 2, cue: .halfway)) }
                if s.role == .work || s.role == .strides, n > lastSecondsLead * 2 {
                    out.append(Mark(stepIndex: s.index, atSecond: n - lastSecondsLead, cue: .tenSecondsLeft))
                }
            case .meters(let m):
                if m >= halfwayMinMeters { out.append(Mark(stepIndex: s.index, atMeters: m / 2, cue: .halfway)) }
            case .untilHeartRateBelow, .open:
                break
            }
            return out
        }
    }

    /// How long a script takes.
    public struct Duration: Equatable, Sendable {
        /// Seconds of the steps whose length is known: timed steps, heart-rate recoveries at their cap, and distance
        /// steps at the middle of their pace band.
        public var seconds: Int
        /// True when heart-rate recoveries were counted at their cap, so `seconds` is an upper bound for them.
        public var includesCaps: Bool
        /// Steps with no length to count: open steps, strength sets, distance steps without a pace band.
        public var untimedSteps: Int
    }

    /// The total of `steps` (see `Duration`).
    public static func duration(of steps: [GuidedStep]) -> Duration {
        var d = Duration(seconds: 0, includesCaps: false, untimedSteps: 0)
        for s in steps {
            switch s.length {
            case .seconds(let n): d.seconds += max(0, n)
            case .untilHeartRateBelow(_, let cap): d.seconds += max(0, cap); d.includesCaps = true
            case .meters(let m):
                if let band = s.paceBand {
                    d.seconds += Int((m / 1000 * Double(band.lowerBound + band.upperBound) / 2).rounded())
                } else { d.untimedSteps += 1 }
            case .open: d.untimedSteps += 1
            }
        }
        return d
    }

    // MARK: Endurance

    /// A step as done, with whether it opens the last repeat of its group.
    private struct Item { var step: StudioStep; var lastOne = false }

    /// Unrolls groups in order. In the last repeat of a group of two or more, the first work step is marked
    /// `lastOne`.
    private static func unroll(_ step: StudioStep, into out: inout [Item]) {
        guard step.isGroup else { out.append(Item(step: step)); return }
        for r in 0..<step.repeats {
            let start = out.count
            for child in step.children { unroll(child, into: &out) }
            if step.repeats > 1, r == step.repeats - 1,
               let i = out[start...].firstIndex(where: { $0.step.role == .work || $0.step.role == .strides }) {
                out[i].lastOne = true
            }
        }
    }

    private static func endurance(_ e: StudioEndurance, session: StudioSession, profile: AthleteProfile?,
                                  populationMax: Double?) -> [GuidedStep] {
        var items: [Item] = []
        for step in e.steps { unroll(step, into: &items) }
        return items.map { item in
            let s = item.step
            var g = GuidedStep(index: 0, role: s.role, length: s.length)
            if let target = s.target {
                let r = StudioTargetResolver.resolve(target, profile: profile, family: session.family,
                                                     populationMaxHeartRate: populationMax)
                g.paceBand = r.paceBand; g.heartRateBand = r.heartRateBand; g.powerBand = r.powerBand
                g.effort = r.effort; g.basis = r.basis
            } else {
                g.effort = defaultEffort(s.role, session: session)
            }
            if session.family == .swimming { g.swim = true }
            g.cueKey = s.cue
            if case .untilHeartRateBelow = s.length { g.startCue = .recoverUntilHeartRate }
            else if item.lastOne { g.startCue = .lastOne }
            switch s.role {
            case .work, .strides: g.haptic = .long
            case .recover: g.haptic = .double
            case .warmup, .cooldown, .steady, .drill: g.haptic = .tap
            }
            return g
        }
    }

    /// The effort an untargeted step stands for: warm-up, cool-down and recovery very easy (`StudioEffort.recovery`),
    /// strides as sprints (`StudioEffort.sprint`), work and steady at the session's effort. No band is made for it.
    static func defaultEffort(_ role: StudioStep.Role, session: StudioSession) -> StudioEffort {
        switch role {
        case .warmup, .cooldown, .recover: return .recovery
        case .strides: return .sprint
        case .drill: return .easy
        case .work, .steady: return session.effort
        }
    }

    // MARK: Strength

    /// One work step per set (warm-ups included, `setIndex` into the exercise's sets) and a rest step after it.
    /// Exercises sharing a superset group run round by round in their order, with one rest after each round, the
    /// rest of the round's last exercise. No rest closes the session. Start cues: a new exercise `.nextExercise`, a
    /// set after a rest `.restOver`, a set straight after a set `.setReady`.
    private static func strength(_ s: StudioStrength) -> [GuidedStep] {
        var blocks: [[StudioExercise]] = []
        var blockOfGroup: [Int: Int] = [:]
        for ex in s.exercises where !ex.sets.isEmpty {
            if let g = ex.supersetGroup {
                if let b = blockOfGroup[g] { blocks[b].append(ex); continue }
                blockOfGroup[g] = blocks.count
            }
            blocks.append([ex])
        }
        var out: [GuidedStep] = []
        var lastEntry: String?
        var afterRest = false
        for block in blocks {
            for k in 0..<(block.map(\.sets.count).max() ?? 0) {
                let round = block.filter { $0.sets.count > k }
                for ex in round {
                    let cue: GuidedStep.Cue = lastEntry != ex.id ? .nextExercise : afterRest ? .restOver : .setReady
                    let length: StudioStepLength = ex.sets[k].durationS.map { .seconds($0) } ?? .open
                    let set = ex.sets[k]
                    let reps = set.repsMin.map { lo in lo...max(lo, set.repsMax ?? lo) } ?? set.repsMax.map { $0...$0 }
                    out.append(GuidedStep(index: 0, role: .work, length: length, exerciseId: ex.exerciseId,
                                          setIndex: k, entryId: ex.id, setKind: set.kind, reps: reps,
                                          suggestedKg: set.weightKg, startCue: cue, haptic: .long))
                    lastEntry = ex.id; afterRest = false
                }
                if let rest = round.last?.restSeconds, rest > 0 {
                    out.append(GuidedStep(index: 0, role: .recover, length: .seconds(rest), startCue: .next,
                                          haptic: .double))
                    afterRest = true
                }
            }
        }
        if out.last?.role == .recover { out.removeLast() }
        return out
    }

    // MARK: Mobility

    /// One step per drill, round and side, drill by drill. `exerciseId` is the catalogue id or the drill key;
    /// `setIndex` counts the drill's steps (round x sides + side), so for a per-side drill an even index is the
    /// first side and an odd one the second.
    private static func mobility(_ drills: [StudioDrill]) -> [GuidedStep] {
        var out: [GuidedStep] = []
        for drill in drills {
            let sides = drill.perSide ? 2 : 1
            for r in 0..<drill.rounds {
                for side in 0..<sides {
                    let first = r == 0 && side == 0
                    out.append(GuidedStep(index: 0, length: .seconds(drill.seconds),
                                          exerciseId: drill.exerciseId ?? drill.key, setIndex: r * sides + side,
                                          round: r, side: drill.perSide ? side : nil,
                                          startCue: first ? .nextExercise : .next, haptic: .tap))
                }
            }
        }
        return out
    }
}
