import Foundation

/// A lift trained by percentages of a training max in a three-week wave, the published 5/3/1 scheme by Jim Wendler
/// (plan S5.6): sets of five, then of three, then five, three and one, the last set of each day for as many clean
/// repetitions as there are, with an optional light week after it.
///
/// The percentages, the training max of 90 % and the steps between waves are that method's published conventions, not
/// findings of a study, and the screens say so.
///
/// Nothing about the position is stored. The week, the wave and the training max of today follow from the plan and the
/// logged sessions since `from` (`state(sessions:)`), so a deleted or corrected workout corrects them too and two
/// phones always read the same week. One session of the lift is one week of its wave, however many days lie between.
///
/// Analysis migration required: no. A prescription, nothing derived is stored.
public struct TrainingMaxPlan: Codable, Equatable, Sendable {
    /// What follows the three main sets.
    public enum BackOff: String, Codable, CaseIterable, Sendable {
        case none
        /// The first main set's weight again, `backOffSets` × `backOffReps`.
        case firstSet = "first_set"
        /// A fixed light share of the training max, `backOffSets` × `backOffReps`.
        case light
    }

    public var trainingMaxKg: Double
    /// The first day whose sessions count for this training max, `yyyy-MM-dd`. Setting a new training max moves it.
    public var from: String
    /// What a completed wave adds to the training max.
    public var incrementKg: Double
    public var lightWeek: Bool
    /// The last main set goes on for as many clean repetitions as there are.
    public var lastSetOpen: Bool
    public var backOff: BackOff
    public var backOffSets: Int
    public var backOffReps: Int

    public init(trainingMaxKg: Double, from: String, incrementKg: Double = 2.5, lightWeek: Bool = true,
                lastSetOpen: Bool = true, backOff: BackOff = .none, backOffSets: Int = 5, backOffReps: Int? = nil) {
        self.trainingMaxKg = max(0, trainingMaxKg)
        self.from = from
        self.incrementKg = max(0, incrementKg)
        self.lightWeek = lightWeek
        self.lastSetOpen = lastSetOpen
        self.backOff = backOff
        self.backOffSets = min(10, max(1, backOffSets))
        self.backOffReps = min(20, max(1, backOffReps ?? (backOff == .light ? 10 : 5)))
    }

    /// Only the training max and its day are needed; everything else has the default above.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TrainingMaxPlan(trainingMaxKg: try c.decode(Double.self, forKey: .trainingMaxKg),
                                from: try c.decode(String.self, forKey: .from))
        self.init(trainingMaxKg: d.trainingMaxKg, from: d.from,
                  incrementKg: try c.decodeIfPresent(Double.self, forKey: .incrementKg) ?? d.incrementKg,
                  lightWeek: try c.decodeIfPresent(Bool.self, forKey: .lightWeek) ?? d.lightWeek,
                  lastSetOpen: try c.decodeIfPresent(Bool.self, forKey: .lastSetOpen) ?? d.lastSetOpen,
                  backOff: (try? c.decodeIfPresent(BackOff.self, forKey: .backOff)) ?? d.backOff,
                  backOffSets: try c.decodeIfPresent(Int.self, forKey: .backOffSets) ?? d.backOffSets,
                  backOffReps: try c.decodeIfPresent(Int.self, forKey: .backOffReps))
    }

    /// The share of an estimated one-rep max a training max starts from (the method's convention).
    public static let shareOfOneRepMax = 0.9
    /// The share of the training max of the light back-off sets.
    public static let lightBackOffShare = 0.5
    /// What a training max is taken back to after two waves in a row that fell short.
    public static let resetShare = 0.9
    /// A top set this far under its prescribed weight was a different, lighter day and not the week's set.
    public static let sameWeightShare = 0.95

    /// In a working week a session whose heaviest set stays under this many times the light week's heaviest was a light
    /// day and no week of the wave.
    static let countedShare = 1.1
    static let shares: [[Double]] = [[0.65, 0.75, 0.85], [0.70, 0.80, 0.90], [0.75, 0.85, 0.95], [0.40, 0.50, 0.60]]
    static let reps: [[Int]] = [[5, 5, 5], [3, 3, 3], [5, 3, 1], [5, 5, 5]]

    /// A training max to start from, rounded down to what the equipment loads; nil without an estimate.
    public static func suggested(oneRepMaxKg: Double?, stepKg: Double) -> Double? {
        guard let oneRepMaxKg, oneRepMaxKg.isFinite, oneRepMaxKg > 0 else { return nil }
        let step = max(WeightIncrement.minimumStepKg, stepKg)
        let value = (oneRepMaxKg * shareOfOneRepMax / step + 1e-9).rounded(.down) * step
        return value > 0 ? value : nil
    }

    /// One logged session of the lift: its day and its heaviest working set.
    public struct Session: Equatable, Sendable {
        public let day: String
        public let topWeightKg: Double
        public let topReps: Int
        public init(day: String, topWeightKg: Double, topReps: Int) {
            self.day = day; self.topWeightKg = topWeightKg; self.topReps = topReps
        }

        /// The heaviest working set of a session, the better one at equal weight; nil without weight and repetitions.
        public init?(day: String, sets: [NativeWorkoutSet]) {
            let best = sets.filter { $0.phase == .work && $0.isCompleted && !$0.isClusterSegment }
                .compactMap { set -> (Double, Int)? in
                    guard let weight = set.weightKg, weight > 0, let reps = ProgressionReference.reps(of: set),
                          reps > 0 else { return nil }
                    return (weight, reps)
                }.max { $0 < $1 }
            guard let best else { return nil }
            self.init(day: day, topWeightKg: best.0, topReps: best.1)
        }
    }

    public enum Change: String, Codable, Equatable, Sendable { case raised, held, lowered }

    public struct State: Codable, Equatable, Sendable {
        /// The wave from one, and the week inside it (1 to 3, 4 is the light week).
        public let wave: Int
        public let week: Int
        public let isLightWeek: Bool
        public let trainingMaxKg: Double
        /// What the last completed wave did to the training max; nil in the first wave.
        public let lastChange: Change?
    }

    /// Where the lift stands today, from its sessions since `from`.
    ///
    /// A wave whose three top sets reached their repetitions raises the training max. One that fell short keeps it;
    /// two waves in a row that fell short take it back to `resetShare`.
    public func state(sessions: [Session]) -> State {
        var max = trainingMaxKg
        var wave = 1, week = 1, short = false, shortWaves = 0
        var change: Change?
        for session in sessions.filter({ $0.day >= from }).sorted(by: { $0.day < $1.day }) {
            // A session far below the week's weight was an easier day, not this week of the wave: it does not count.
            if week <= 3, session.topWeightKg < Self.shares[3][2] * max * Self.countedShare { continue }
            if week <= 3 {
                let wanted = Self.shares[week - 1][2] * max * Self.sameWeightShare
                if session.topReps < Self.reps[week - 1][2] || session.topWeightKg < wanted { short = true }
            }
            week += 1
            guard week > (lightWeek ? 4 : 3) else { continue }
            if short {
                shortWaves += 1
                if shortWaves >= 2 {
                    max *= Self.resetShare; change = .lowered; shortWaves = 0
                } else {
                    change = .held
                }
            } else {
                max += incrementKg; change = .raised; shortWaves = 0
            }
            wave += 1; week = 1; short = false
        }
        return State(wave: wave, week: week, isLightWeek: week == 4, trainingMaxKg: max, lastChange: change)
    }

    /// The working sets of the lift for `state`, loaded with what the equipment allows.
    public func sets(for state: State, stepKg: Double) -> [RoutineSetPlan] {
        let week = min(4, max(1, state.week))
        let step = max(WeightIncrement.minimumStepKg, stepKg)
        func load(_ share: Double) -> Double {
            Swift.max(step, TrainingProgressionEngine.snap(state.trainingMaxKg * share, step: step))
        }
        var sets = zip(Self.shares[week - 1], Self.reps[week - 1]).enumerated().map { index, entry in
            RoutineSetPlan(intensifier: index == 2 && lastSetOpen && week <= 3 ? .amrap : .none,
                           targetWeightKg: load(entry.0), repsMin: entry.1, repsMax: entry.1)
        }
        guard week <= 3, backOff != .none else { return sets }
        let weight = backOff == .firstSet ? load(Self.shares[week - 1][0]) : load(Self.lightBackOffShare)
        sets += (0..<backOffSets).map { _ in
            RoutineSetPlan(targetWeightKg: weight, repsMin: backOffReps, repsMax: backOffReps)
        }
        return sets
    }
}
