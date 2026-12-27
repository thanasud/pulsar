import Foundation

// MARK: - Training Studio: goals (2026-12-10)
//
// The Studio plans every kind of training for several goals at once. The wearer orders the goals by priority; the
// first one decides the phases of the plan, the others receive at least their maintenance dose. Everything here is
// picked from fixed options, so the wearer's language never changes what a goal means, and the coach fills the same
// fields the screens do.
//
// Analysis migration required: no. Goals are the wearer's input, not derived values.

/// One goal of a Studio plan.
public struct StudioGoal: Codable, Equatable, Hashable, Sendable, Identifiable {

    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Lift more: maximal strength in chosen lifts.
        case strength
        /// Build muscle.
        case muscle
        /// A race on a date: distance, sport and optionally a target time.
        case race
        /// A bigger aerobic engine without a race (any endurance sport).
        case endurance
        /// Lose body weight. Training supports it; the diet plan sets the calories.
        case weightLoss
        /// Healthy and fit: at least the WHO weekly amount of activity and two strength days.
        case health
        /// Move freely: mobility and flexibility.
        case mobility
        /// Prepare for a sport the wearer plays (football, climbing, skiing, ...).
        case sport
        /// Keep what is there while life is busy: the smallest dose that holds fitness and strength.
        case maintain
    }

    /// How much a dated event matters, the way coaches rank races: an A event is what the season peaks for, a B event
    /// is raced seriously without a full taper, a C event is a training day with a number on it.
    public enum EventTier: String, Codable, CaseIterable, Sendable { case a, b, c }

    /// A tile of the goal picker: a kind, and for endurance the sport it stands for.
    public struct Tile: Hashable, Sendable {
        public let kind: Kind
        public let family: PlannedDay.Family?

        /// A race of several sports (triathlon, duathlon).
        public var isMultisport = false

        /// Whether a goal is the one this tile stands for (an endurance tile matches its sport only).
        public func matches(_ goal: StudioGoal) -> Bool {
            guard goal.kind == kind, (goal.multisport != nil) == isMultisport else { return false }
            guard let family else { return true }
            return (goal.family ?? .running) == family
        }

        /// Whether tapping a picked tile removes its goal, rather than adding another (a second race).
        public var toggles: Bool { family != nil || !StudioGoal.repeats(kind) }
    }

    /// The picker's tiles in order (S23): running and cycling up front as equal tiles, then the rest by kind. Other
    /// endurance sports are chosen in a goal's details.
    public static let tiles: [Tile] = [
        Tile(kind: .race, family: nil), Tile(kind: .endurance, family: .running),
        Tile(kind: .endurance, family: .cycling), Tile(kind: .race, family: nil, isMultisport: true),
        Tile(kind: .endurance, family: .swimming),
        Tile(kind: .strength, family: nil), Tile(kind: .muscle, family: nil), Tile(kind: .health, family: nil),
        Tile(kind: .weightLoss, family: nil), Tile(kind: .mobility, family: nil), Tile(kind: .sport, family: nil),
        Tile(kind: .maintain, family: nil),
    ]

    /// Whether a stack may hold more than one goal of this kind: several races, endurance families or sports are
    /// real plans; a second "move better" or "lose weight" says nothing the first did not.
    /// A strength goal repeats too (round-2 plan D.6): a dated lift goal beside an open one; the emphasis follows the
    /// first.
    public static func repeats(_ kind: Kind) -> Bool {
        kind == .race || kind == .endurance || kind == .sport || kind == .strength
    }

    /// Sports a `sport` goal can name. Fixed so the core can map each to its demands.
    public enum Sport: String, Codable, CaseIterable, Sendable {
        case football, basketball, tennis, padel, climbing, skiing, martialArts, hiking, golf, other
        /// Round-2 plan E slice 4c: more team sports, and athletics events that are not distance races (a distance
        /// event is a running race goal).
        case rugby, handball, volleyball, hockey, athleticsSprintJump, athleticsThrows
    }

    public let id: String
    public var kind: Kind
    /// The day the goal is for (yyyy-MM-dd), nil for a goal without a date.
    public var dueDay: String?
    /// Only for a dated goal; nil reads as `.a` for a race and is ignored otherwise.
    public var tier: EventTier?
    /// The endurance sport of a race or endurance goal: running, cycling, swimming, rowing, walking, hiking.
    public var family: PlannedDay.Family?
    /// Race distance in metres.
    public var distanceM: Double?
    /// Target finishing time in seconds, when the wearer has one.
    public var targetTimeS: Int?
    /// Target body weight in kilograms (weight loss); the diet plan keeps the authoritative value.
    public var targetWeightKg: Double?
    /// Lifts a strength goal is about (`ExerciseIdentity` keys), with an optional target estimated 1RM each.
    public var lifts: [Lift]
    /// Regions the wearer wants stronger or bigger (muscle and strength goals).
    public var regions: [TrainingBodyRegion]
    /// The sport of a `sport` goal.
    public var sport: Sport?
    /// A sport goal's season (yyyy-MM-dd), round-2 plan E slice 4b: the plan runs off-season, pre-season and in-season
    /// parts around it. Optional, so older goals decode and plan as before.
    public var seasonStart: String?
    public var seasonEnd: String?
    /// A race of several sports. `family` and `distanceM` are nil then, so nobody reads it as one long run.
    public var multisport: StudioMultisport?
    /// Whether some swims of a race or swim goal are planned for open water.
    public var openWater: Bool?
    /// What the wearer said about a race: course, start, eating, equipment. nil until the race setup was opened.
    public var race: RaceSetup?

    public struct Lift: Codable, Equatable, Hashable, Sendable {
        public var exerciseId: String
        public var targetKg: Double?
        public init(exerciseId: String, targetKg: Double? = nil) { self.exerciseId = exerciseId; self.targetKg = targetKg }
    }

    public init(id: String = UUID().uuidString, kind: Kind, dueDay: String? = nil, tier: EventTier? = nil,
                family: PlannedDay.Family? = nil, distanceM: Double? = nil, targetTimeS: Int? = nil,
                targetWeightKg: Double? = nil, lifts: [Lift] = [], regions: [TrainingBodyRegion] = [],
                sport: Sport? = nil, seasonStart: String? = nil, seasonEnd: String? = nil,
                multisport: StudioMultisport? = nil, openWater: Bool? = nil, race: RaceSetup? = nil) {
        let multisport = kind == .race ? multisport : nil
        self.multisport = multisport
        self.openWater = openWater
        self.id = id
        self.kind = kind
        self.dueDay = dueDay.flatMap { $0.count == 10 ? $0 : nil }
        self.tier = self.dueDay == nil ? nil : tier
        self.family = multisport == nil ? family : nil
        self.distanceM = multisport == nil ? distanceM.flatMap { $0 > 0 ? $0 : nil } : nil
        self.targetTimeS = targetTimeS.flatMap { $0 > 0 ? $0 : nil }
        self.targetWeightKg = targetWeightKg.flatMap { $0 > 0 ? $0 : nil }
        self.lifts = lifts
        self.regions = regions
        self.sport = sport
        self.seasonStart = seasonStart.flatMap { $0.count == 10 ? $0 : nil }
        self.seasonEnd = seasonEnd.flatMap { $0.count == 10 ? $0 : nil }
        self.race = race
    }

    /// The tier a dated goal is planned with: a race without one is an A race, anything else a B event.
    public var effectiveTier: EventTier? {
        guard dueDay != nil else { return nil }
        return tier ?? (kind == .race ? .a : .b)
    }

    /// Whether the goal is mainly served by endurance work.
    public var isEndurance: Bool { kind == .race || kind == .endurance }

    /// Whether the goal is mainly served by strength work.
    public var isStrength: Bool { kind == .strength || kind == .muscle }
}

/// The wearer's goals in priority order. The first goal is the primary one: it decides the phases. Order is the only
/// weighting; there are no hidden percentages the wearer cannot see.
public struct StudioGoalStack: Codable, Equatable, Sendable {
    public private(set) var goals: [StudioGoal]

    public init(_ goals: [StudioGoal]) {
        // One goal of each id, in the order given. At most six: more would be a wish list, not a plan.
        var seen = Set<String>(), kinds = Set<StudioGoal.Kind>()
        self.goals = Array(goals.filter {
            seen.insert($0.id).inserted && (StudioGoal.repeats($0.kind) || kinds.insert($0.kind).inserted)
        }.prefix(Self.maxGoals))
    }

    public static let maxGoals = 6

    public var primary: StudioGoal? { goals.first }
    public var isEmpty: Bool { goals.isEmpty }

    /// The goal's rank, 1 for the primary goal.
    public func rank(of id: String) -> Int? { goals.firstIndex { $0.id == id }.map { $0 + 1 } }

    public mutating func move(from source: Int, to destination: Int) {
        guard goals.indices.contains(source) else { return }
        let goal = goals.remove(at: source)
        goals.insert(goal, at: min(max(0, destination), goals.count))
    }

    public mutating func add(_ goal: StudioGoal) {
        guard goals.count < Self.maxGoals, !goals.contains(where: { $0.id == goal.id }),
              StudioGoal.repeats(goal.kind) || !goals.contains(where: { $0.kind == goal.kind }) else { return }
        goals.append(goal)
    }

    public mutating func remove(id: String) { goals.removeAll { $0.id == id } }

    public mutating func replace(_ goal: StudioGoal) {
        guard let i = goals.firstIndex(where: { $0.id == goal.id }) else { return }
        goals[i] = goal
    }

    /// The weight a goal gets in the solver's objective, from its rank alone: the primary goal counts most and each
    /// lower rank counts about half as much as the one above. Shown to the wearer as the order, never as a number.
    public func weight(of id: String) -> Double {
        guard let r = rank(of: id) else { return 0 }
        return pow(0.5, Double(r - 1))
    }

    /// The dated goal that decides the season's shape: the earliest A event, else the primary goal's date.
    public func anchorEvent(today: String) -> StudioGoal? {
        let future = goals.filter { ($0.dueDay ?? "") >= today }
        if let a = future.filter({ $0.effectiveTier == .a }).min(by: { $0.dueDay! < $1.dueDay! }) { return a }
        if let p = primary, let d = p.dueDay, d >= today { return p }
        return nil
    }
}

/// Where two goals pull against each other, said honestly before a plan is built. Codes, not text: both platforms
/// word them from the catalogue.
public struct StudioGoalConflict: Codable, Equatable, Hashable, Sendable {
    public enum Code: String, Codable, CaseIterable, Sendable {
        /// Building muscle while losing weight: possible for beginners, slow for others (recomposition).
        case muscleWhileLosing
        /// Peak strength and a long race close together: the race taper and heavy lifting compete.
        case strengthPeakNearRace
        /// More goals than the week's time can serve; the lowest ranks get only their maintenance dose.
        case tooLittleTime
        /// A dated goal too close to build towards properly from the current fitness.
        case dateTooClose
        /// Two A events too close for two full peaks.
        case twoPeaksTooClose
        /// A race in one sport and an endurance goal in another: the engine splits the aerobic work.
        case twoEnduranceSports
    }

    public let code: Code
    public let goalIds: [String]

    public init(code: Code, goalIds: [String]) { self.code = code; self.goalIds = goalIds }
}

extension StudioGoalStack {
    /// Conflicts the goals carry by themselves, before any time or fitness is known. The solver adds time-based ones
    /// (`tooLittleTime`, `dateTooClose`) once it knows the week and the athlete.
    public func intrinsicConflicts() -> [StudioGoalConflict] {
        var out: [StudioGoalConflict] = []
        let muscle = goals.filter { $0.kind == .muscle }
        let losing = goals.filter { $0.kind == .weightLoss }
        if let m = muscle.first, let l = losing.first {
            out.append(.init(code: .muscleWhileLosing, goalIds: [m.id, l.id]))
        }
        let races = goals.filter { $0.kind == .race && $0.dueDay != nil }
        for s in goals where s.kind == .strength {
            // A strength goal ranked above or next to a race of at least a half marathon.
            if let r = races.first(where: { ($0.distanceM ?? 0) >= 21_000
                || [.triHalf, .triFull].contains($0.multisport?.format) }) {
                out.append(.init(code: .strengthPeakNearRace, goalIds: [s.id, r.id]))
            }
        }
        let aRaces = races.filter { $0.effectiveTier == .a }.sorted { $0.dueDay! < $1.dueDay! }
        for (x, y) in zip(aRaces, aRaces.dropFirst()) {
            if let gap = StudioDay.days(from: x.dueDay!, to: y.dueDay!), gap < 6 * 7 {
                out.append(.init(code: .twoPeaksTooClose, goalIds: [x.id, y.id]))
            }
        }
        // Running and riding without a race mix freely (S23); with a race in one sport, the other takes from it.
        let families = Set(goals.filter(\.isEndurance).compactMap(\.family))
        // The sports of a triathlon belong together; a race in one sport beside it, or a goal in a fourth, does not.
        let several = goals.first { $0.multisport != nil }
        let beside = several.map { t in
            goals.contains { $0.isEndurance && $0.multisport == nil
                && ($0.kind == .race || !t.families.contains($0.family ?? .running)) }
        } ?? (families.count > 1 && goals.contains { $0.kind == .race })
        if beside {
            out.append(.init(code: .twoEnduranceSports, goalIds: goals.filter(\.isEndurance).map(\.id)))
        }
        return out
    }
}

/// Day arithmetic on "yyyy-MM-dd" strings in the Gregorian calendar, UTC, the way the rest of the planners count.
public enum StudioDay {
    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// The day's date, or nil unless it names a real calendar day: the calendar would otherwise roll
    /// "2026-13-01" into January 2027 or "2026-02-30" into March.
    private static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let d = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return nil }
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return c.year == parts[0] && c.month == parts[1] && c.day == parts[2] ? d : nil
    }

    /// Whole days from `a` to `b` (negative when `b` is earlier).
    public static func days(from a: String, to b: String) -> Int? {
        guard let x = date(a), let y = date(b) else { return nil }
        return calendar.dateComponents([.day], from: x, to: y).day
    }

    public static func add(_ day: String, _ n: Int) -> String {
        PlannedWeek.addDays(day, n)
    }

    public static func weekday(_ day: String) -> TrainingWeekday? {
        guard let d = date(day) else { return nil }
        // Calendar weekday: 1 = Sunday ... 7 = Saturday.
        let w = calendar.component(.weekday, from: d)
        return TrainingWeekday(rawValue: w == 1 ? 7 : w - 1)
    }
}
