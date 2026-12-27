import Foundation

// MARK: - Training Studio: the kinds of quality runs
//
// Threshold blocks, intervals, hills, a play of pace (fartlek) and a run that gets faster (progression), each built for
// the minutes of its day and held to a volume limit read from the week's running minutes. What the limit leaves over is
// easy running before and after. The studies behind each kind are in docs/fork/training-studio/science.md topic 23; that
// threshold work stays near a tenth of the week and one repeat near five minutes follows the open `jandroav/vtrain`
// (Apache-2.0, idea only), the other limits are NOOP assumptions.
//
// Analysis migration required: no. Plans are input.

public enum StudioRunKind: String, CaseIterable, Sendable {
    case threshold, intervals, hills, fartlek, progression

    /// The share of the week's running minutes the fast part of one run may take, and the minutes that share never
    /// goes under or over.
    public var limits: (weekShare: Double, minutes: ClosedRange<Double>) {
        switch self {
        case .threshold: return (0.10, 12...40)
        case .intervals: return (0.08, 9...24)
        case .hills: return (0.05, 6...12)
        case .fartlek: return (0.10, 8...24)
        case .progression: return (0.12, 10...30)
        }
    }

    /// The most minutes of fast running in one run of a week with `weekMinutes` of running.
    public func most(weekMinutes: Double) -> Double {
        min(max(limits.minutes.lowerBound, weekMinutes * limits.weekShare), limits.minutes.upperBound)
    }

    public var effort: StudioEffort {
        switch self {
        case .threshold, .fartlek: return .threshold
        case .intervals, .hills: return .hard
        case .progression: return .tempo
        }
    }

    public var title: StudioSessionTitle {
        switch self {
        case .threshold: return .threshold
        case .intervals: return .intervals
        case .hills: return .hills
        case .fartlek: return .fartlek
        case .progression: return .progression
        }
    }
}

public enum StudioRuns {
    /// Warm-up and cool-down of a quality run, minutes at least.
    static let warm = 10, cool = 5
    /// The longest threshold block; a longer dose is split with two easy minutes between.
    static let longestThresholdBlock = 12.0

    /// The kinds a quality run takes in a phase, in order of preference. Hills and fartlek fill the second quality run
    /// and hills every second block of the first;
    /// `flat` keeps hills out for legs the wearer asked to spare.
    static func kinds(phase: StudioPhase.Kind, nth: Int, turn: Int, model: StudioPeriodization,
                      flat: Bool) -> [StudioRunKind] {
        switch phase {
        case .build, .intensification, .accumulation:
            if nth == 0 {
                // Every second block climbs instead: with one quality run a week, hills come in no other way.
                let main: StudioRunKind = model == .pyramidal ? .threshold : .intervals
                return turn % 2 == 1 && !flat ? [.hills, main] : [main]
            }
            return turn % 2 == 0 && !flat ? [.hills, .fartlek] : [.fartlek]
        case .taper: return [.intervals]
        default: return nth == 0 ? [.intervals] : (model == .pyramidal ? [.threshold] : [.fartlek])
        }
    }

    /// The steps of a run of `minutes`, nil when the day is too short for it.
    static func steps(_ kind: StudioRunKind, id: String, minutes: Int, weekMinutes: Double,
                      profile: AthleteProfile) -> [StudioStep]? {
        let cs = profile.criticalSpeed
        let room = Double(minutes - warm - cool)
        let most = kind.most(weekMinutes: weekMinutes)
        let recover = SolverContent.recovery(profile)
        func step(_ part: String, _ role: StudioStep.Role, _ minutes: Double, _ effort: StudioEffort,
                  cue: String? = nil) -> StudioStep {
            StudioStep(id: "\(id)-\(part)", role: role, length: .seconds(Int((minutes * 60).rounded())),
                       target: SolverContent.target(effort, cs: cs), cue: cue)
        }
        func group(_ n: Int, _ children: [StudioStep]) -> StudioStep {
            StudioStep(id: "\(id)-g", role: .work, length: .seconds(0), children: children, repeats: n)
        }
        var main: [StudioStep]
        var used: Double
        switch kind {
        case .threshold:
            guard room >= 10 else { return nil }
            // As many blocks as the dose needs, two easy minutes after each taken from the same room.
            let n = max(1, Int((most / longestThresholdBlock).rounded(.up)))
            let block = (min(most, room - Double(n) * 2) / Double(n)).rounded(.down)
            if n == 1 || block < 6 {
                let one = min(most, room, 20).rounded(.down)
                main = [step("w", .work, one, .threshold)]; used = one
            } else {
                main = [group(n, [step("w", .work, block, .threshold), step("r", .recover, 2, .easy)])]
                used = Double(n) * (block + 2)
            }
        case .intervals:
            let n = min(Int(most / 3), Int(room / 5), 8)
            guard n >= 3 else { return nil }
            main = [group(n, [step("w", .work, 3, .hard),
                              StudioStep(id: "\(id)-r", role: .recover, length: recover,
                                         target: SolverContent.target(.easy, cs: cs))])]
            used = Double(n) * 5
        case .hills:
            let n = min(Int(most), Int(room / 3), 12)
            guard n >= 5 else { return nil }
            // One minute up, two easy minutes back down. The slope sets the pace, so the step names the effort only.
            main = [group(n, [StudioStep(id: "\(id)-w", role: .work, length: .seconds(60), target: .effort(.hard),
                                         cue: StudioCue.uphill),
                              step("r", .recover, 2, .easy)])]
            used = Double(n) * 3
        case .fartlek:
            // Two minutes brisk and one minute fast in turn, easy running between them.
            let n = min(Int(most / 3), Int(room / 6), 6)
            guard n >= 2 else { return nil }
            main = [group(n, [step("w", .work, 2, .threshold), step("e", .recover, 1, .easy),
                              step("f", .work, 1, .hard), step("r", .recover, 2, .easy)])]
            used = Double(n) * 6
        case .progression:
            guard room >= 15 else { return nil }
            let fast = min(most, room / 2).rounded(.down)
            let steady = (fast * 0.6).rounded(.down)
            main = [step("s", .work, steady, .steady), step("w", .work, fast - steady, .tempo)]
            used = fast
        }
        // What is left over is easy running: most of it before the fast part, up to ten minutes after it.
        let spare = max(0, room - used)
        let after = min(10 - Double(cool), (spare / 2).rounded(.down))
        return [step("warm", .warmup, Double(warm) + spare - after, .easy)] + main
            + [step("cool", .cooldown, Double(cool) + after, .easy)]
    }

    /// Whether a run was moved to a treadmill.
    public static func isOnTreadmill(_ s: StudioSession) -> Bool {
        guard s.family == .running, case .endurance(let e) = s.content else { return false }
        return e.flattened.contains { $0.cue == StudioCue.treadmill || $0.cue == StudioCue.treadmillHill }
    }

    /// A run on a treadmill back outside: `onTreadmill` undone.
    public static func outside(_ s: StudioSession) -> StudioSession {
        guard s.family == .running, case .endurance(var e) = s.content else { return s }
        func moved(_ step: StudioStep) -> StudioStep {
            var step = step
            step.children = step.children.map(moved)
            if step.cue == StudioCue.treadmillHill { step.cue = StudioCue.uphill }
            else if step.cue == StudioCue.treadmill { step.cue = nil }
            return step
        }
        e.steps = e.steps.map(moved)
        var out = s
        out.content = .endurance(e)
        return out
    }

    /// The same run on a treadmill: the belt at a slight incline, hills on a steep one. Lengths and efforts stay.
    public static func onTreadmill(_ s: StudioSession) -> StudioSession {
        guard s.family == .running, !s.isRace, case .endurance(var e) = s.content else { return s }
        func moved(_ step: StudioStep) -> StudioStep {
            var step = step
            step.children = step.children.map(moved)
            if step.children.isEmpty {
                if step.cue == StudioCue.uphill { step.cue = StudioCue.treadmillHill }
                else if step.cue == nil { step.cue = StudioCue.treadmill }
            }
            return step
        }
        e.steps = e.steps.map(moved)
        var out = s
        out.content = .endurance(e)
        return out
    }
}
