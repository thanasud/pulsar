import Foundation

// MARK: - Training Studio: swimming (round-2 plan E slice 2)
//
// Critical swim speed from a 400 m and a 200 m swim (Wakayoshi 1992, Eur J Appl Physiol 64:153-7; Wakayoshi 1993,
// Int J Sports Med 14:368-72; Dekerle 2002, Int J Sports Med 23:93-8), and the pool session the solver writes for a
// swim: a warm-up, technique drills, a main set by phase and a cool-down, every length a whole number of pool
// lengths. The set shapes are common coaching practice; the numbers are NOOP's, labelled so.
//
// Analysis migration required: no. Planning defaults; the stated test is the wearer's input.

public enum StudioSwim {
    /// CSS in m/s from a 400 m and a 200 m time in seconds: 200 / (t400 − t200). Nil unless the 400 m was swum
    /// slower per length than the 200 m (t400 > 2·t200) and the result lies in 0.5 to 2.0 m/s.
    public static func css(t400: Double, t200: Double) -> Double? {
        guard t200 > 0, t400 > 2 * t200 else { return nil }
        let v = 200 / (t400 - t200)
        return (0.5...2.0).contains(v) ? v : nil
    }

    /// The technique drills a pool session rotates through; each is a cue key the screens name.
    public static let drills = ["catch-up", "single-arm", "fingertip-drag", "kick-with-board", "side-kick", "sculling"]

    /// Looking ahead as open water asks for, practised in the pool.
    public static let sightingDrill = "sighting"

    /// A swim outside the pool: easy in, blocks of steady swimming with a look ahead every few strokes, easy out. There
    /// are no lengths to count, so every step is a time and an effort word. Nil when there is no room for two blocks.
    /// The block lengths, and looking up every six to nine strokes, are coaching practice (science.md topic 43).
    static func openWater(id: String, minutes: Int, weekday: TrainingWeekday, isKey: Bool, serves: [String],
                          primaryId: String?) -> StudioSession? {
        let edge = minutes >= 40 ? 8 : 5, rest = 1
        let block = minutes >= 50 ? 10 : 7
        let blocks = (minutes - 2 * edge) / (block + rest)
        guard blocks >= 2 else { return nil }
        let steps = [
            StudioStep(id: "\(id)-warm", role: .warmup, length: .seconds(edge * 60), target: .effort(.easy),
                       cue: StudioCue.coldWater),
            StudioStep(id: "\(id)-main", role: .work, length: .seconds(0), children: [
                StudioStep(id: "\(id)-m", role: .steady, length: .seconds(block * 60), target: .effort(.steady),
                           cue: StudioCue.sighting),
                StudioStep(id: "\(id)-mr", role: .recover, length: .seconds(rest * 60), target: .effort(.recovery)),
            ], repeats: blocks),
            StudioStep(id: "\(id)-cool", role: .cooldown, length: .seconds(edge * 60), target: .effort(.easy)),
        ]
        return StudioSession(id: id, family: .swimming, effort: .easy,
                             title: StudioSessionTitle.openWater.english(.swimming), weekday: weekday, minutes: minutes,
                             isKey: isKey, serves: serves, content: .endurance(StudioEndurance(steps: steps)),
                             reasons: SolverContent.reasons([.keyLongSession, .openWater], serves: serves,
                                                            primaryId: primaryId))
    }

    /// Seconds of rest after a drill length and between main-set repeats (NOOP, inside the usual 10 to 30 s).
    static let drillRestS = 20
    static func mainRestS(_ phase: StudioPhase.Kind) -> Int { phase == .peak ? 30 : 15 }

    /// The pool session for `minutes`. `kind` picks the main set: a long swim holds steady 400s, an easy swim is a
    /// technique session with easy 100s, a quality swim follows the phase (base steady 200s, build threshold 100s,
    /// peak threshold 400s). A beginner swims at least a third of the time as drills. The main set's count is the
    /// largest that keeps the session inside `minutes` as `StudioDuration` measures it.
    /// `sighting` puts looking ahead into the drills, for a race in open water.
    static func session(id: String, kind: SolverItem.Kind, minutes: Int, weekday: TrainingWeekday,
                        phase: StudioPhase.Kind, profile: AthleteProfile, pool: Int, serves: [String],
                        primaryId: String?, sighting: Bool = false, fills: Bool = false) -> StudioSession {
        let drills = sighting ? [Self.sightingDrill] + Self.drills : Self.drills
        let pool = pool == 50 ? 50 : 25
        let css = profile.criticalSwimSpeed
        func target(_ e: StudioEffort) -> StudioTarget {
            guard css != nil, let band = StudioTargetResolver.cssShare[e] else { return .effort(e) }
            return .cssShare(low: band.lowerBound, high: band.upperBound)
        }
        func lengths(_ m: Int) -> Double { Double(max(pool, (m / pool) * pool)) }
        let beginner = profile.experience == .beginner
        var effort = StudioEffort.easy
        var title: String
        var base: [StudioReason]
        var isKey = false
        var main: (repeat: Int, effort: StudioEffort)
        switch kind {
        case .long:
            main = (400, .steady); title = StudioSessionTitle.long.english(.swimming); base = [.keyLongSession]
            isKey = true
        case .easy, .strength, .mobility:
            main = (100, .easy); title = StudioSessionTitle.technique.english(.swimming); base = [.easyVolume]
        case .quality:
            switch phase {
            case .base, .recovery, .maintenance:
                main = (200, .steady); effort = .steady
                title = StudioSessionTitle.easy.english(.swimming); base = [.easyVolume]
            case .peak:
                main = (400, .threshold); effort = .threshold; isKey = true
                title = StudioSessionTitle.threshold.english(.swimming); base = [.keyIntervals]
            default:
                main = (100, .threshold); effort = .threshold; isKey = true
                title = StudioSessionTitle.threshold.english(.swimming); base = [.keyIntervals]
            }
        }
        if phase == .taper || phase == .race { base.append(.taper) }
        let warm = minutes >= 40 ? 400 : (minutes >= 25 ? 300 : 200)
        let cool = minutes >= 40 ? 200 : 100
        let drillCount = beginner ? 8 : (minutes >= 40 ? 6 : 4)
        // A race of several sports counts a swim's minutes against its share, so its main set may take shorter repeats
        // when the usual ones would leave more than a tenth of the time unused.
        if fills {
            func reached(_ length: Int) -> Double {
                main.repeat = length
                let one = measured(build(drillReps: 2, mainReps: 1)), two = measured(build(drillReps: 2, mainReps: 2))
                guard one <= Double(minutes), two > one else { return 0 }
                return one + ((Double(minutes) - one) / (two - one)).rounded(.down) * (two - one)
            }
            // While the weeks grow, short repeats let a swim grow by one of them at a time.
            let usual = main.repeat, choices = kind == .long || phase != .peak ? [100] : [usual] + [200, 100].filter { $0 < usual }
            let best = choices.map { (length: $0, minutes: reached($0)) }
            main.repeat = best.first { $0.minutes >= Double(minutes) * 0.9 }?.length
                ?? best.max { $0.minutes < $1.minutes }?.length ?? usual
        }
        /// `onward` metres of steady swimming without a break follow the repeats.
        func build(drillReps: Int, mainReps: Int, onward: Int = 0) -> StudioSession {
            var steps = [StudioStep(id: "\(id)-warm", role: .warmup, length: .meters(lengths(warm)), target: target(.easy))]
            for i in 0..<drillReps {
                steps.append(StudioStep(id: "\(id)-d\(i)", role: .drill, length: .meters(Double(pool)),
                                        target: .effort(.easy), cue: drills[i % drills.count]))
                steps.append(StudioStep(id: "\(id)-dr\(i)", role: .recover, length: .seconds(drillRestS)))
            }
            if mainReps > 0 {
                steps.append(StudioStep(id: "\(id)-main", role: .work, length: .seconds(0), children: [
                    StudioStep(id: "\(id)-m", role: main.effort.isHard ? .work : .steady,
                               length: .meters(lengths(main.repeat)), target: target(main.effort)),
                    StudioStep(id: "\(id)-mr", role: .recover, length: .seconds(mainRestS(phase))),
                ], repeats: mainReps))
            }
            if onward > 0 {
                steps.append(StudioStep(id: "\(id)-on", role: .steady, length: .meters(lengths(onward)), target: target(main.effort)))
            }
            steps.append(StudioStep(id: "\(id)-cool", role: .cooldown, length: .meters(lengths(cool)), target: target(.easy)))
            return StudioSession(id: id, family: .swimming, effort: effort, title: title, weekday: weekday,
                                 minutes: minutes, isKey: isKey, serves: serves,
                                 content: .endurance(StudioEndurance(steps: steps)),
                                 reasons: SolverContent.reasons(base, serves: serves, primaryId: primaryId))
        }
        func measured(_ s: StudioSession) -> Double { StudioDuration.minutes(s, profile: profile) }
        func drillsIn(_ s: StudioSession) -> Int {
            guard case .endurance(let e) = s.content else { return 0 }
            return e.steps.filter { $0.role == .drill }.count
        }
        var drillsDone = drillCount
        // Short sessions lose drills before they lose the main set.
        while drillsDone > 2, measured(build(drillReps: drillsDone, mainReps: 1)) > Double(minutes) { drillsDone -= 1 }
        var reps = 1
        while reps < 40, measured(build(drillReps: drillsDone, mainReps: reps + 1)) <= Double(minutes) { reps += 1 }
        var made = build(drillReps: drillsDone, mainReps: reps)
        if beginner {
            // At least a third of the swim as drills (NOOP): trade main repeats for drill lengths while short of it.
            func drillShare(_ s: StudioSession) -> Double {
                guard case .endurance(let e) = s.content else { return 0 }
                let drill = e.flattened.filter { $0.role == .drill }
                    .reduce(0.0) { $0 + StudioDuration.seconds($1, session: s, profile: profile) }
                return drill / max(1, measured(s) * 60)
            }
            var d = drillsDone
            while drillShare(made) < 1.0 / 3, reps > 1 {
                reps -= 1; d += 2
                let next = build(drillReps: d, mainReps: reps)
                if measured(next) > Double(minutes) { d -= 2; break }
                made = next
            }
        }
        if fills, kind == .long {
            // The long swim before a race is swum through: all of the main set, for a beginner the second half of it.
            let kept = beginner ? reps / 2 : 0
            let drills = drillsIn(made)
            var onward = (reps - kept) * main.repeat
            made = build(drillReps: drills, mainReps: kept, onward: onward)
            while onward < 5_000 {
                let next = build(drillReps: drills, mainReps: kept, onward: onward + pool)
                guard measured(next) <= Double(minutes) else { break }
                made = next; onward += pool
            }
        }
        made.minutes = max(1, Int(measured(made).rounded(.down)))
        return made
    }
}
