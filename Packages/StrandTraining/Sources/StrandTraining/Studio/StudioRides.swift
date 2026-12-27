import Foundation

// MARK: - Training Studio: the library of rides
//
// What a hard ride looks like: `StudioRideTable` holds the rides, `StudioRideKind` says what each kind is for and how
// much of it one ride may hold, `StudioRides` picks one for the planner and names others of the same kind to swap in.
// Every ride is a share of critical power, so it fits any rider; without a critical power the steps say the effort in
// words. The studies behind each kind are in docs/fork/training-studio/science.md topic 23.
//
// Analysis migration required: no. Plans are input.

/// The kinds of rides the library holds.
public enum StudioRideKind: String, Codable, CaseIterable, Sendable {
    case endurance, tempo, sweetSpot, threshold, overUnder, longIntervals, shortIntervals, hardRepeats, sprints
    /// A slow, heavy gear at a moderate effort. Offered to swap in, never planned by the engine: twelve weeks
    /// of it at 40 turns a minute improved nothing, the same time at a free rate did (Kristoffersen 2014).
    case heavyGear
    /// Hard blocks at the end of a long easy ride, for goals that are decided there (Maunder 2021 describes how far
    /// power falls late in a ride; that training for it helps is a NOOP assumption).
    case lateEfforts
    /// Short light and fast turns in an easy ride, the ride's version of strides (common practice).
    case fastLegs

    /// What the work of a ride of this kind may be: its share of critical power in percent, the seconds of one block
    /// and the minutes of all blocks together. Nil for a kind without work. The shares follow the studies in science.md
    /// topic 23 and the app's effort bands; the minutes are NOOP's reading of the same studies' sessions.
    public var limits: (share: ClosedRange<Int>, blockSeconds: ClosedRange<Int>, workMinutes: ClosedRange<Double>)? {
        switch self {
        case .endurance: return nil
        case .tempo: return (76...87, 60...5400, 20...90)
        case .sweetSpot: return (88...94, 240...1800, 20...90)
        case .threshold: return (95...102, 240...1800, 16...60)
        case .overUnder: return (80...110, 20...300, 15...60)
        case .longIntervals: return (106...120, 120...300, 10...30)
        case .shortIntervals: return (105...130, 15...60, 6...20)
        case .hardRepeats: return (121...170, 20...120, 3...12)
        case .sprints: return (150...300, 6...20, 0.5...6)
        case .heavyGear: return (76...94, 180...600, 12...50)
        case .lateEfforts: return (76...105, 60...1800, 8...50)
        case .fastLegs: return (76...87, 60...1200, 0...60)
        }
    }

    /// The effort word of the whole ride.
    public var effort: StudioEffort {
        switch self {
        case .endurance, .lateEfforts, .fastLegs: return .easy
        case .tempo: return .steady
        case .sweetSpot, .heavyGear: return .tempo
        case .threshold, .overUnder: return .threshold
        case .longIntervals, .shortIntervals, .hardRepeats, .sprints: return .hard
        }
    }

    public var title: StudioSessionTitle {
        switch self {
        case .endurance: return .easy
        case .tempo: return .brisk
        case .sweetSpot: return .tempo
        case .threshold: return .threshold
        case .overUnder: return .surges
        case .longIntervals: return .intervals
        case .shortIntervals: return .shortIntervals
        case .hardRepeats: return .hardRepeats
        case .sprints: return .sprints
        case .heavyGear: return .heavyGear
        case .lateEfforts: return .strongFinish
        case .fastLegs: return .fastLegs
        }
    }
}

/// One ride of the library.
public struct StudioRide: Hashable, Sendable, Identifiable {
    struct Block: Hashable, Sendable {
        var seconds: Int
        /// Percent of critical power.
        var share: Int
        /// Pedalling rate per minute, when the ride asks for one.
        var cadence: Int?
    }

    enum Part: Hashable, Sendable {
        case warmup(Int)
        case cooldown(Int)
        case blocks([Block], repeats: Int)
    }

    /// The source's file name.
    public let id: String
    public let kind: StudioRideKind
    /// Whether NOOP wrote it (the others are adopted from Domestique).
    public let isOwn: Bool
    let parts: [Part]

    var seconds: Int {
        parts.reduce(0) { sum, part in
            switch part {
            case .warmup(let s), .cooldown(let s): return sum + s
            case .blocks(let blocks, let n): return sum + n * blocks.reduce(0) { $0 + $1.seconds }
            }
        }
    }

    /// The least minutes a day needs for the ride.
    public var minutes: Int { (seconds + 59) / 60 }

    /// The blocks harder than easy riding, repeats unrolled.
    var work: [Block] {
        parts.flatMap { part -> [Block] in
            guard case .blocks(let blocks, let n) = part else { return [] }
            return (0..<n).flatMap { _ in blocks.filter { $0.share > 75 } }
        }
    }

    init?(line: Substring, isOwn: Bool) {
        let fields = line.split(separator: "|")
        guard fields.count == 3, let kind = StudioRideKind(rawValue: String(fields[0])) else { return nil }
        var parts: [Part] = []
        for token in fields[2].split(separator: " ") {
            if token.first == "W", let s = Int(token.dropFirst()) { parts.append(.warmup(s)); continue }
            if token.first == "C", let s = Int(token.dropFirst()) { parts.append(.cooldown(s)); continue }
            if token.first == "S", let b = Self.block(token.dropFirst()) { parts.append(.blocks([b], repeats: 1)); continue }
            let pieces = token.split(separator: "(")
            guard pieces.count == 2, pieces[0].last == "x", let n = Int(pieces[0].dropLast()), pieces[1].last == ")" else {
                return nil
            }
            let blocks = pieces[1].dropLast().split(separator: "/").compactMap(Self.block)
            guard n > 0, blocks.count == pieces[1].split(separator: "/").count else { return nil }
            parts.append(.blocks(blocks, repeats: n))
        }
        self.id = String(fields[1]); self.kind = kind; self.isOwn = isOwn; self.parts = parts
    }

    private static func block(_ text: Substring) -> Block? {
        let sides = text.split(separator: ":")
        guard sides.count == 2, let seconds = Int(sides[0]) else { return nil }
        let aim = sides[1].split(separator: "@")
        guard let share = Int(aim[0]) else { return nil }
        return Block(seconds: seconds, share: share, cadence: aim.count > 1 ? Int(aim[1]) : nil)
    }
}

public enum StudioRides {
    /// Every ride, in the table's order.
    public static let all: [StudioRide] = [(StudioRideTable.adopted, false), (StudioRideTable.own, true)]
        .flatMap { text, own in text.split(separator: "\n").compactMap { StudioRide(line: $0, isOwn: own) } }

    /// The rides of one kind, shortest first.
    static let byKind: [StudioRideKind: [StudioRide]] = Dictionary(grouping: all, by: \.kind)
        .mapValues { $0.sorted { ($0.minutes, $0.id) < ($1.minutes, $1.id) } }

    /// How many of the longest rides that fit take turns.
    static let choice = 3

    /// The ride for `minutes`: one of the longest three of its kind that fit, `turn` picks which, so the next phase
    /// brings another. Nil when none is short enough, or when even the longest would leave more than half the time over.
    static func ride(_ kind: StudioRideKind, minutes: Int, turn: Int) -> StudioRide? {
        let fits = (byKind[kind] ?? []).filter { $0.minutes <= minutes }
        guard let longest = fits.last, longest.minutes * 2 >= minutes else { return nil }
        let near = Array(fits.suffix(choice).filter { $0.minutes * 2 >= minutes }.reversed())
        return near[turn % near.count]
    }

    /// What a quality ride holds in a phase, in order of preference. Base: easy with fast legs, then a brisk ride.
    /// Build: threshold work that turns into threshold with surges, unless the week is polarised, which keeps to
    /// intervals above it. Peak: intervals, long and short in turn; a second ride holds threshold work for a goal that
    /// takes longer than `longGoalMinutes`, and hard repeats for a shorter one. Taper: few short intervals, so the ride
    /// stays hard and gets short (Bosquet 2007).
    static func kinds(phase: StudioPhase.Kind, nth: Int, turn: Int, model: StudioPeriodization,
                      goalMinutes: Int?) -> [StudioRideKind] {
        let odd = turn % 2 == 1
        switch phase {
        case .base, .recovery:
            return nth == 0 ? [.fastLegs] : [.tempo, .fastLegs]
        case .taper:
            return [.shortIntervals, .longIntervals]
        case .build, .intensification, .accumulation:
            if model == .polarized {
                return (nth == 0) != odd ? [.longIntervals, .shortIntervals] : [.shortIntervals, .longIntervals]
            }
            if nth == 0 { return odd ? [.overUnder, .threshold] : [.threshold, .sweetSpot] }
            return odd ? [.threshold, .sweetSpot] : [.sweetSpot, .tempo]
        default:
            if nth == 0 { return odd ? [.shortIntervals, .longIntervals] : [.longIntervals, .shortIntervals] }
            if (goalMinutes ?? 0) > longGoalMinutes, model != .polarized { return [.threshold, .sweetSpot] }
            return [.hardRepeats, .shortIntervals]
        }
    }

    /// From this length on a goal is decided by what the legs still hold late in the ride. NOOP assumption.
    static let longGoalMinutes = 150

    /// The ride as a session of `minutes`: time left over is ridden easily before the cool-down.
    static func session(_ ride: StudioRide, id: String, minutes: Int, weekday: TrainingWeekday,
                        profile: AthleteProfile, serves: [String], reasons: [StudioReason]) -> StudioSession {
        let cp = profile.criticalPower
        var steps: [StudioStep] = []
        func easy(_ id: String, _ role: StudioStep.Role, _ seconds: Int) -> StudioStep {
            StudioStep(id: id, role: role, length: .seconds(seconds), target: SolverContent.target(.easy, cs: nil, cp: cp))
        }
        let spare = max(0, minutes * 60 - ride.seconds)
        for (i, part) in ride.parts.enumerated() {
            switch part {
            case .warmup(let s): steps.append(easy("\(id)-r\(i)", .warmup, s))
            case .cooldown(let s):
                // A few minutes lengthen the cool-down, more are easy riding of their own.
                if spare >= 300 { steps.append(easy("\(id)-easy", .steady, spare)) }
                steps.append(easy("\(id)-r\(i)", .cooldown, s + (spare >= 300 ? 0 : spare)))
            case .blocks(let blocks, 1):
                steps += blocks.enumerated().map { step($1, id: "\(id)-r\(i)\($0 > 0 ? "-\($0)" : "")", grouped: false, cp: cp) }
            case .blocks(let blocks, let n):
                steps.append(StudioStep(id: "\(id)-g\(i)", role: .work, length: .seconds(0),
                                        children: blocks.enumerated().map {
                                            step($1, id: "\(id)-g\(i)-\($0)", grouped: true, cp: cp)
                                        }, repeats: n))
            }
        }
        return StudioSession(id: id, family: .cycling, effort: ride.kind.effort, title: ride.kind.title.english(.cycling),
                             weekday: weekday, minutes: max(minutes, ride.minutes),
                             isKey: ride.kind != .endurance && ride.kind != .fastLegs, serves: serves,
                             content: .endurance(StudioEndurance(steps: steps)), reasons: reasons)
    }

    private static func step(_ b: StudioRide.Block, id: String, grouped: Bool, cp: StudioEstimate?) -> StudioStep {
        let share = Double(b.share) / 100
        let effort = StudioTargetResolver.effort(ofCriticalPowerShare: share)
        // A sprint is as fast as it goes: a share of the hour's power says nothing about ten seconds.
        let target: StudioTarget = cp == nil || b.share >= 150 ? .effort(effort)
            : .criticalPowerShare(low: share - 0.02, high: share + 0.02)
        let role: StudioStep.Role = b.share > 75 ? .work : (grouped && b.cadence ?? 0 < 100 ? .recover : .steady)
        let cue: String? = b.cadence.flatMap { $0 <= 70 ? StudioCue.slowPedals : ($0 >= 100 ? StudioCue.fastPedals : nil) }
        return StudioStep(id: id, role: role, length: .seconds(b.seconds), target: target, cue: cue)
    }

    /// The library kind a session was made from, read from its title.
    public static func kind(of s: StudioSession) -> StudioRideKind? {
        guard s.family == .cycling, case .endurance = s.content, let title = StudioSessionTitle.match(s) else { return nil }
        return StudioRideKind.allCases.first { $0.title == title }
    }

    /// Other rides for a session of the plan: the same kind and no longer, the longest first. A threshold ride can
    /// also become one in a heavy gear. The session keeps its id, day, start and goals.
    public static func alternatives(for s: StudioSession, profile: AthleteProfile, limit: Int = 6) -> [StudioSession] {
        guard let kind = kind(of: s) else { return [] }
        let kinds: [StudioRideKind] = kind == .sweetSpot || kind == .threshold ? [kind, .heavyGear] : [kind]
        var out: [StudioSession] = []
        for k in kinds {
            let fits = (byKind[k] ?? []).filter { $0.minutes <= s.minutes && $0.minutes * 2 >= s.minutes }
            for ride in fits.reversed().prefix(k == kind ? limit : 1) {
                var made = session(ride, id: s.id, minutes: s.minutes, weekday: s.weekday, profile: profile,
                                   serves: s.serves, reasons: s.reasons)
                made.startMinute = s.startMinute
                if made.content != s.content { out.append(made) }
            }
        }
        return out
    }
}

/// Fixed keys on an endurance step that tell how to do it (`StudioStep.cue`); the app words them.
public enum StudioCue {
    public static let slowPedals = "pedals.slow"
    public static let fastPedals = "pedals.fast"
    public static let uphill = "uphill"
    /// A treadmill at 1 percent asks for about the energy of running outside (Jones & Doust 1996).
    public static let treadmill = "treadmill"
    public static let treadmillHill = "treadmill.hill"
    /// Open water: look ahead every six to nine strokes.
    public static let sighting = "sighting"
    /// Open water: get in slowly and swim close to someone.
    public static let coldWater = "water.start"
    /// Leaving the water as in the race: up, goggles and cap off, walk to the towel.
    public static let swimExit = "change.swim"
    /// From the bike to the running shoes without a break.
    public static let offTheBike = "change.run"
    /// The effort to hold on race day.
    public static let raceEffort = "race.effort"
}
