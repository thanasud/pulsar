import Foundation

// MARK: - Training Studio: the solver's week
//
// The allocation half of `PlanSolver`: what each goal could use in a week (demand), what the wearer's days hold
// (supply), and the small deterministic optimisation that chooses and places the week's sessions. The header of
// PlanSolver.swift describes the method; this file holds its parts. Every number is read from `StudioConstants` or an
// existing planner; the few NOOP solver weights are marked where they are declared.
//
// Analysis migration required: no. Planning, not derived values.

// MARK: Demand

/// What a goal could use in a week, or the least it needs, in the units the solver counts.
struct SolverNeed: Equatable {
    var enduranceMinutes = 0
    var enduranceSessions = 0
    var long = false
    var quality = 0
    var strengthSessions = 0
    var hardSets = 0
    var mobilitySessions = 0
    /// Moderate-equivalent minutes (vigorous count double, WHO 2020).
    var activeMinutes = 0
}

/// One goal as the solver weighs it.
struct SolverDemand {
    /// Nil for the WHO floor the balanced strategy keeps under every plan (science.md topic 11 d).
    let goalId: String?
    let kind: StudioGoal.Kind
    let isPrimary: Bool
    /// `StudioGoalStack.weight(of:)`, or one rank below the last goal for the WHO floor.
    let rankWeight: Double
    /// The endurance sport whose minutes count, nil for any.
    let family: PlannedDay.Family?
    /// What the goal could use: the lower edge of each evidence band (the coverage the outlooks report).
    let full: SolverNeed
    /// The upper edge of the bands, what the primary goal asks for when it comes first.
    let ample: SolverNeed
    /// The least it needs: its maintenance dose, for the primary goal its minimum effective dose.
    let floor: SolverNeed
    /// The sports of a race of several sports (`family` is nil then), empty for every other goal.
    var legs: [PlannedDay.Family] = []

    func need(_ strategy: StudioStrategy.Kind) -> SolverNeed {
        switch strategy {
        case .balanced: return full
        case .primaryFirst: return isPrimary ? ample : floor
        case .minimal: return floor
        }
    }

    func weight(_ strategy: StudioStrategy.Kind) -> Double {
        strategy == .primaryFirst && isPrimary ? 2 * rankWeight : rankWeight
    }
}

enum SolverDemands {
    /// Hard sets a strength goal counts per week: four main patterns (squat, hinge, push, pull; NOOP grouping) at the
    /// lower end of `strengthSetsPerPattern`.
    static let strengthPatterns = 4
    /// Regions a muscle goal without chosen regions counts (NOOP: the five regions the builder's splits train).
    static let defaultMuscleRegions: [TrainingBodyRegion] = [.legs, .back, .chest, .shoulders, .arms]
    /// Endurance minutes a race or endurance goal asks for at the least in week one: three sessions of thirty
    /// minutes. NOOP solver weight.
    static let minimumEnduranceMinutes = 90
    /// Minutes per endurance session when counting how many sessions a weekly volume wants: rides and hikes run
    /// longer than runs. NOOP solver weight.
    static func minutesPerEnduranceSession(_ family: PlannedDay.Family) -> Int {
        family == .cycling || family == .hiking ? 75 : 40
    }

    /// The endurance sport a goal's endurance minutes count in.
    static func family(of goal: StudioGoal, stack: StudioGoalStack,
                       preferred: [PlannedDay.Family]? = nil) -> PlannedDay.Family {
        if let f = goal.family, isEndurance(f) { return f }
        if goal.isEndurance { return .running }
        // A sport whose support is an endurance family (hiking, golf's walking) trains in it (slice 5).
        if goal.kind == .sport, let f = goal.sport.flatMap(StudioSports.profile)?.supportFamily { return f }
        return freeFamily(stack: stack, preferred: preferred)
    }

    /// The sport of goals with none of their own (health, weight loss, maintain, sport, the WHO floor): the stack's
    /// endurance sport, else the kind the wearer enjoys most (round-2 plan B.2.2), else walking.
    static func freeFamily(stack: StudioGoalStack, preferred: [PlannedDay.Family]?) -> PlannedDay.Family {
        if let f = stack.goals.first(where: \.isEndurance) { return f.family ?? .running }
        return preferred?.first(where: { isEndurance($0) && $0 != .hiit }) ?? .walking
    }

    static func isEndurance(_ f: PlannedDay.Family) -> Bool {
        [.running, .cycling, .walking, .hiking, .swimming, .rowing, .hiit].contains(f)
    }

    /// Weekly endurance minutes a race or endurance goal could use in week one: the minutes the wearer sustains in
    /// that sport grown by one `weeklyGrowth` step (`step`), at least `minimumEnduranceMinutes`, at most the peak goal.
    /// Someone who already trains more than the peak goal keeps what they do.
    static func enduranceMinutes(_ goal: StudioGoal, family: PlannedDay.Family, profile: AthleteProfile,
                                 step: Double = StudioConstants.weeklyGrowth) -> Int {
        let recent = profile.weeklyMinutes(family) ?? 0
        let peak = goal.kind == .race ? Periodization.peakWeekGoalMinutes(goal, profile: profile)
                                      : StudioConstants.whoModerateMinutes.upperBound
        return min(max(peak, recent), max(minimumEnduranceMinutes, Int(Double(recent) * step)))
    }

    /// The wearer said yes to strength and only endurance goals stand in the plan.
    static func promisesStrength(_ request: StudioRequest) -> Bool {
        request.setup.addsStrength == true && !request.goals.isEmpty && request.goals.goals.allSatisfy(\.isEndurance)
    }

    /// Strength sessions a yes brings beside endurance goals: the two WHO days once the week leaves two for endurance
    /// (three before a race), else one. NOOP: two sessions a week hold endurance (Spiering 2021).
    static func promisedStrengthSessions(_ stack: StudioGoalStack, trainingDays: Int) -> Int {
        let kept = stack.goals.contains { $0.kind == .race } ? 3 : 2
        return min(StudioConstants.whoStrengthDays, max(1, trainingDays - kept))
    }

    static func all(_ request: StudioRequest, strategy: StudioStrategy.Kind) -> [SolverDemand] {
        let stack = request.goals
        let e = request.setup.experience
        let dose = Periodization.maintenanceDose(age: request.age)
        let strengthDose = request.setup.strengthDose(stack)
        var out: [SolverDemand] = []
        // The balanced strategy shares the week by rank: a strength or muscle goal ranked below another keeps two
        // sessions as its floor when the week has five days or more, so it is trained rather than held (persona bank
        // finding 2; ACSM concurrent training, two to three strength days). The other strategies keep the one-session
        // maintenance dose.
        let trainingDays = request.availability.days.filter { $0.minutes > 0 }.count
        func sharedFloor(_ maintenance: Int) -> Int {
            strategy == .balanced && trainingDays >= 5 ? max(maintenance, 2) : maintenance
        }
        for goal in stack.goals {
            let primary = goal.id == stack.primary?.id
            let family = family(of: goal, stack: stack, preferred: request.setup.preferredFamilies)
            var full = SolverNeed()
            var floor = SolverNeed()
            var ample: SolverNeed?
            if goal.multisport != nil {
                let week = MultisportWeek.demand(goal, request: request, primary: primary)
                out.append(SolverDemand(goalId: goal.id, kind: goal.kind, isPrimary: primary,
                                        rankWeight: stack.weight(of: goal.id), family: nil, full: week.full,
                                        ample: week.ample, floor: week.floor, legs: goal.families))
                continue
            }
            switch goal.kind {
            case .race, .endurance:
                let m = enduranceMinutes(goal, family: family, profile: request.profile)
                full.enduranceMinutes = m
                full.enduranceSessions = min(6, max(3, m / minutesPerEnduranceSession(family)))
                full.long = true
                full.quality = 2
                // Ample: the week may reach `weeklyCeiling` over what the wearer sustains, one session more.
                var more = full
                more.enduranceMinutes = max(m, enduranceMinutes(goal, family: family, profile: request.profile,
                                                                step: StudioConstants.weeklyCeiling))
                more.enduranceSessions = min(6, full.enduranceSessions + 1)
                ample = more
                // Spiering 2021: two sessions at the usual intensity hold it; length may fall by up to two thirds.
                floor.enduranceSessions = dose.enduranceSessions
                floor.quality = 1
                floor.enduranceMinutes = m / 3
                floor.long = primary
            case .strength:
                full.strengthSessions = e == .beginner ? StudioConstants.strengthFrequencyPerPattern.lowerBound
                                                       : StudioConstants.strengthFrequencyPerPattern.upperBound
                full.hardSets = strengthPatterns * StudioConstants.strengthSetsPerPattern.lowerBound
                var more = full
                more.strengthSessions = StudioConstants.strengthFrequencyPerPattern.upperBound
                more.hardSets = strengthPatterns * StudioConstants.strengthSetsPerPattern.upperBound
                ample = more
                if primary {
                    // Androulakis-Korakakis 2020: one set per lift two to three times a week still adds 1RM.
                    floor.strengthSessions = StudioConstants.strengthFrequencyPerPattern.lowerBound
                    floor.hardSets = strengthPatterns * StudioConstants.strengthFrequencyPerPattern.lowerBound
                } else {
                    floor.strengthSessions = sharedFloor(dose.strengthSessions)
                    floor.hardSets = strengthPatterns * dose.setsPerExercise
                }
            case .muscle:
                let regions = goal.regions.isEmpty ? defaultMuscleRegions : goal.regions
                let muscles = regions.reduce(0) { $0 + StudioConstants.majorMuscleGroups($1) }
                full.strengthSessions = e == .beginner ? 2 : 3
                full.hardSets = regions.reduce(0) { $0 + StudioConstants.regionHardSets($1, e).lowerBound }
                var more = full
                more.hardSets = regions.reduce(0) { $0 + StudioConstants.regionHardSets($1, e).upperBound }
                ample = more
                if primary {
                    // Iversen 2021: at least four sets per muscle a week, two sessions.
                    floor.strengthSessions = 2
                    floor.hardSets = muscles * 4
                } else {
                    floor.strengthSessions = sharedFloor(dose.strengthSessions)
                    floor.hardSets = muscles * dose.setsPerExercise
                }
            case .health:
                full.activeMinutes = StudioConstants.whoModerateMinutes.lowerBound
                full.strengthSessions = StudioConstants.whoStrengthDays
                floor = full
                var more = full
                more.activeMinutes = StudioConstants.whoModerateMinutes.upperBound
                ample = more
            case .weightLoss:
                // Activity minutes and strength to keep muscle; calories belong to the diet plan, never here.
                full.activeMinutes = StudioConstants.whoModerateMinutes.upperBound
                full.strengthSessions = StudioConstants.whoStrengthDays
                floor.activeMinutes = StudioConstants.whoModerateMinutes.lowerBound
                floor.strengthSessions = StudioConstants.whoStrengthDays
            case .mobility:
                full.mobilitySessions = 3
                floor.mobilitySessions = 2
            case .maintain:
                full.enduranceSessions = dose.enduranceSessions
                full.quality = 1
                full.strengthSessions = dose.strengthSessions
                full.hardSets = strengthPatterns * dose.setsPerExercise
                floor = full
            case .sport:
                // NOOP: the sport itself is the wearer's fixed sessions; the plan adds two strength sessions, one
                // mobility and one easy endurance session around it.
                full.strengthSessions = StudioConstants.whoStrengthDays
                full.mobilitySessions = 1
                full.enduranceSessions = 1
                floor.strengthSessions = dose.strengthSessions
                if goal.sport.flatMap(StudioSports.profile)?.supportFamily == .hiking {
                    // Hiking is played in the plan itself: a long weekend hike that grows like a long run, and one
                    // easy walk (slice 5, NOOP).
                    full.enduranceSessions = 2
                    full.long = true
                    full.enduranceMinutes = StudioConstants.whoModerateMinutes.lowerBound
                    floor.enduranceSessions = 1
                    floor.long = true
                    floor.enduranceMinutes = minimumEnduranceMinutes
                }
            }
            if !strengthDose, [.health, .weightLoss, .sport].contains(goal.kind) {
                // The wearer said no to strength (S23): the goal keeps its minutes, not the WHO strength days.
                full.strengthSessions = 0; floor.strengthSessions = 0; ample?.strengthSessions = 0
            }
            out.append(SolverDemand(goalId: goal.id, kind: goal.kind, isPrimary: primary,
                                    rankWeight: stack.weight(of: goal.id), family: family, full: full,
                                    ample: ample ?? full, floor: floor))
        }
        if request.setup.wantsBalance {
            // The wearer's yes to balance work: three short blocks a week, a floor in every strategy (WHO 2020).
            var balance = SolverNeed()
            balance.mobilitySessions = StudioConstants.balanceDays
            out.append(SolverDemand(goalId: nil, kind: .mobility, isPrimary: false, rankWeight: 1, family: nil,
                                    full: balance, ample: balance, floor: balance))
        }
        // The wearer's yes to strength beside endurance goals alone. The other goals carry their strength days
        // themselves; here only the balanced plan's WHO floor asked for some, and the next run always outweighed it.
        if promisesStrength(request) {
            var lifting = SolverNeed()
            lifting.strengthSessions = promisedStrengthSessions(stack, trainingDays: trainingDays)
            out.append(SolverDemand(goalId: nil, kind: .strength, isPrimary: false, rankWeight: 1, family: nil,
                                    full: lifting, ample: lifting, floor: lifting))
        }
        if strategy == .balanced, !stack.goals.contains(where: { $0.kind == .health }) {
            var who = SolverNeed()
            who.activeMinutes = StudioConstants.whoModerateMinutes.lowerBound
            who.strengthSessions = strengthDose ? StudioConstants.whoStrengthDays : 0
            let family = freeFamily(stack: stack, preferred: request.setup.preferredFamilies)
            out.append(SolverDemand(goalId: nil, kind: .health, isPrimary: false,
                                    rankWeight: pow(0.5, Double(stack.goals.count)), family: family,
                                    full: who, ample: who, floor: who))
        }
        return out
    }
}

// MARK: Items and the week

/// A session the solver can place, before its content.
struct SolverItem: Hashable, Comparable {
    enum Kind: Int, Comparable {
        case long, quality, strength, easy, mobility
        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }
    let kind: Kind
    let family: PlannedDay.Family
    /// The minutes it would like.
    let size: Int
    /// The fewest minutes it is worth placing with.
    let minimum: Int
    /// The length it grows to over the season (a race's long run), when longer than `size`: a day is then worth what
    /// it leaves room for, so the long run lands on the day it can grow on rather than one it fills today.
    var growsTo: Int? = nil
    /// What the session is for in the week of a race of several sports; nil in every other plan.
    var part: MultisportPart? = nil

    var isKey: Bool { kind == .long || kind == .quality }
    /// Hard for the weekly count of hard endurance sessions (a brisk or hill walk is moderate).
    var isHard: Bool { kind == .quality && family != .walking && family != .hiking }
    var isEnduranceKind: Bool { kind == .long || kind == .quality || kind == .easy }
    /// `StudioSession.countsTowardDayLimit`, the one rule, asked of a session of this item's family.
    var countsTowardDayLimit: Bool {
        guard part != .brickRun else { return false }
        return StudioSession(id: "", family: family, effort: .easy, title: "", weekday: .monday, minutes: 0, content: .rest)
            .countsTowardDayLimit
    }

    static func < (a: SolverItem, b: SolverItem) -> Bool {
        if a.kind != b.kind { return a.kind < b.kind }
        if a.family != b.family { return a.family.rawValue < b.family.rawValue }
        if a.size != b.size { return a.size > b.size }
        if a.part != b.part { return (a.part?.rawValue ?? 0) < (b.part?.rawValue ?? 0) }
        return a.minimum < b.minimum
    }
}

struct SolverPlaced: Hashable {
    let item: SolverItem
    let weekday: TrainingWeekday
    let minutes: Int
}

struct SolverLayout {
    var placed: [SolverPlaced]
    /// Soft-rule penalty of the placement.
    var penalty: Double
}

/// What the wearer's week offers and the rules every placement obeys.
struct SolverContext {
    let request: StudioRequest
    /// Days with minutes, Monday first.
    let days: [StudioAvailability.Day]
    let fixed: [StudioSession]
    let fixedMinutes: [TrainingWeekday: Int]
    let fixedCount: [TrainingWeekday: Int]
    /// Weekdays of fixed sessions that are hard or key in any family (a club training, a match), and a sport goal's
    /// played days: the spacing and heavy-legs rules read them (S24, S25).
    let fixedKeyDays: [TrainingWeekday]
    /// Weekdays of matches (`StudioReason.matchDay`): the days either side stay light (slice 4a).
    let matchDays: [TrainingWeekday]
    let strengthEmphasis: TrainingEmphasis

    init(_ request: StudioRequest) {
        self.request = request
        days = request.availability.days.filter { $0.minutes > 0 }
        fixed = request.availability.fixed
        var minutes: [TrainingWeekday: Int] = [:]
        var count: [TrainingWeekday: Int] = [:]
        for f in fixed {
            minutes[f.weekday, default: 0] += f.minutes
            if f.countsTowardDayLimit { count[f.weekday, default: 0] += 1 }
        }
        fixedMinutes = minutes
        fixedCount = count
        fixedKeyDays = fixed.filter(\.anchorsKeyDay)
            .map(\.weekday)
        matchDays = request.availability.allMatchDays
        strengthEmphasis = SolverStrength.emphasis(request.goals)
    }

    func free(_ day: StudioAvailability.Day) -> Int { max(0, day.minutes - (fixedMinutes[day.weekday] ?? 0)) }

    /// The single-session cap of a family: 110 % of the longest session of the last 30 days, never below a floor
    /// (`LadderProgress.capFloorMinutes` for running; an hour for walks, hikes and other sports, since science.md
    /// topic 3 applies the cap to walks only above an hour and to long rides as a labelled NOOP extrapolation).
    func sessionCap(_ family: PlannedDay.Family) -> Int {
        let floor = family == .running ? LadderProgress.capFloorMinutes : 60
        let longest = Double(request.profile.longestRecentMinutes[family] ?? 0)
        return max(floor, Int((longest * StudioConstants.singleSessionCap).rounded(.down)))
    }

    /// Whether the template of each strength session (by count) leans on the legs heavily: it holds a main squat,
    /// hinge or lunge. Stricter than `PlanBuilder.leansOnLegs` on purpose: a heavy squat on a full-body day loads
    /// the legs before a key run as much as on a leg day.
    func legsTemplates(_ n: Int) -> [Bool] {
        guard n > 0 else { return [] }
        let templates = PlanBuilder.split(days: max(2, n), emphasis: strengthEmphasis)
        return (0..<n).map { SolverStrength.heavyLegs(templates[$0 % templates.count]) }
    }
}

// MARK: The search

/// NOOP solver weights. They shape the search, not the plan's numbers; each is small against a goal's weight (1 for
/// the primary goal) so a soft rule never outweighs a goal.
enum SolverWeights {
    /// Placement value per item kind (long run and key sessions first, then strength, easy, mobility).
    static func placement(_ k: SolverItem.Kind) -> Double {
        switch k { case .long: return 3; case .quality: return 2; case .strength: return 2; case .easy: return 1
        case .mobility: return 0.5 }
    }
    /// Per unit of easy share below the floor.
    static let easyShareShortfall = 2.0
    /// A hard run in the 24 h before a heavy leg session (`hardRunBeforeHeavyLegsHours`, soft).
    static let hardRunBeforeLegs = 0.05
    /// Heavy legs 48 to 72 h before a key session (`heavyLegsToFailureClearHours`, soft; owner 2026-12-10).
    static let legsWithin72h = 0.02
    /// Two sessions on one day (soft: next-day separation is preferred, Robineau 2016).
    static let doubleDay = 0.05
    /// Training on consecutive days, per pair (spreading the week).
    static let consecutiveDays = 0.01
    /// A session heavier than easy and 30 minutes, or strength, on the day before or after a match (slice 4a, soft).
    static let matchEve = 0.1
    static let matchAfter = 0.1
    /// A strength day kept without its leg lifts because it comes right before a key session (S28): well under a
    /// strength placement (2), so the session still comes, and well above the other soft rules, so a week with a
    /// safe day for the legs wins.
    static let legsDropped = 0.5
    /// The same for a day next to another leg day, right after a hard session or beyond the week's hard sessions:
    /// cheap, because the upper-body session is worth having. At the price above a lifter with four days stopped at
    /// two sessions, the third costing more than it gave and the fourth never tried.
    static let legsRested = 0.1
    /// Cost of a goal the week gives nothing (any strategy).
    static let goalAbsent = 1.0
    /// Balanced strategy: weight of each goal's floor, equal for every goal.
    static let floorKept = 1.0
    /// Minimal strategy: cost per planned minute, so of two weeks reaching the same floors the shorter wins.
    static let minimalMinuteCost = 0.0005
    /// Share of a quality session counted as hard when estimating the easy share before content exists.
    static let qualityHardShare = 0.5
    /// Coverage component weights.
    static let minutes = 2.0, sessions = 1.0, long = 1.0, quality = 1.0, strength = 1.0, sets = 1.0
    static let mobility = 1.0, active = 2.0
    /// Placement search nodes and local-search rounds (bounded, deterministic).
    static let placementNodes = 4_000
    static let greedySteps = 24
    static let localRounds = 8
    /// Search nodes one strategy of one persona may take: twice the largest the persona bank recorded
    /// (`golden/meters.txt`), so only a real blow-up fails.
    static let nodeBudget = 9_000
    /// Placement nodes for a week that starts from the sessions of a race of several sports: its many sessions fill
    /// most days, so good places are found early and the rest of the tree repeats them.
    static let multisportNodes = 700
    /// A run or a ride on the day after the long run or the long ride of such a week (soft): a swim goes there.
    static let legsAfterLong = 0.03
    /// Each minute the sessions of a day of such a week could grow by but the day does not hold (soft).
    static let missingRoom = 0.002
}

/// Weekly totals of a layout, the inputs of coverage.
struct SolverStats {
    var enduranceMinutes: [PlannedDay.Family: Int] = [:]
    var enduranceSessions: [PlannedDay.Family: Int] = [:]
    var long: Set<PlannedDay.Family> = []
    var quality: [PlannedDay.Family: Int] = [:]
    var strengthSessions = 0
    var strengthMinutes = 0
    var mobilitySessions = 0
    var activeMinutes = 0
    var planMinutes = 0
    /// Hard sets counted from built sessions, when known; otherwise estimated from the minutes.
    var hardSets: Double?

    init(_ placed: [SolverPlaced], fixed: [StudioSession]) {
        for p in placed {
            planMinutes += p.minutes
            switch p.item.kind {
            case .long, .quality, .easy:
                enduranceMinutes[p.item.family, default: 0] += p.minutes
                enduranceSessions[p.item.family, default: 0] += 1
                activeMinutes += p.minutes * (p.item.isHard ? 2 : 1)
                if p.item.kind == .long { long.insert(p.item.family) }
                if p.item.kind == .quality { quality[p.item.family, default: 0] += 1 }
            case .strength:
                strengthSessions += 1; strengthMinutes += p.minutes
            case .mobility:
                mobilitySessions += 1
            }
        }
        for f in fixed {
            if SolverDemands.isEndurance(f.family) {
                enduranceMinutes[f.family, default: 0] += f.minutes
                enduranceSessions[f.family, default: 0] += 1
                activeMinutes += f.minutes * (f.effort.isHard ? 2 : 1)
                if f.effort.isHard { quality[f.family, default: 0] += 1 }
            } else if f.family == .strength {
                strengthSessions += 1; strengthMinutes += f.minutes
            } else if f.family == .mobility {
                mobilitySessions += 1
            } else {
                activeMinutes += f.minutes
            }
        }
    }

    /// Share of a goal's need the week supplies, 0...1: the weighted mean of each counted part's supplied share.
    func coverage(_ need: SolverNeed, family: PlannedDay.Family?) -> Double {
        func sum(_ d: [PlannedDay.Family: Int]) -> Int { family.map { d[$0] ?? 0 } ?? d.values.reduce(0, +) }
        var parts: [(Double, Double, Double)] = []   // supplied, demanded, weight
        if need.enduranceMinutes > 0 {
            parts.append((Double(sum(enduranceMinutes)), Double(need.enduranceMinutes), SolverWeights.minutes))
        }
        if need.enduranceSessions > 0 {
            parts.append((Double(sum(enduranceSessions)), Double(need.enduranceSessions), SolverWeights.sessions))
        }
        if need.long {
            let has = family.map { long.contains($0) } ?? !long.isEmpty
            parts.append((has ? 1 : 0, 1, SolverWeights.long))
        }
        if need.quality > 0 { parts.append((Double(sum(quality)), Double(need.quality), SolverWeights.quality)) }
        if need.strengthSessions > 0 {
            parts.append((Double(strengthSessions), Double(need.strengthSessions), SolverWeights.strength))
        }
        if need.hardSets > 0 {
            let sets = hardSets ?? Double(strengthMinutes) / VolumeTargets.minutesPerSet
            parts.append((sets, Double(need.hardSets), SolverWeights.sets))
        }
        if need.mobilitySessions > 0 {
            parts.append((Double(mobilitySessions), Double(need.mobilitySessions), SolverWeights.mobility))
        }
        if need.activeMinutes > 0 {
            parts.append((Double(activeMinutes), Double(need.activeMinutes), SolverWeights.active))
        }
        guard !parts.isEmpty else { return 1 }
        let total = parts.reduce(0) { $0 + $1.2 }
        return parts.reduce(0) { $0 + min(1, $1.0 / $1.1) * $1.2 } / total
    }
}

/// Greedy allocation by marginal value per minute, then a bounded local search of removals and exchanges; every
/// candidate set is placed by an exhaustive, node-bounded search over the days.
struct SolverSearch {
    let ctx: SolverContext
    let demands: [SolverDemand]
    let strategy: StudioStrategy.Kind
    /// Placements already searched, by the sorted item list (the local search revisits sets).
    private let memo = Memo()

    private final class Memo { var placed: [[SolverItem]: SolverLayout?] = [:] }

    init(ctx: SolverContext, demands: [SolverDemand], strategy: StudioStrategy.Kind) {
        self.ctx = ctx; self.demands = demands; self.strategy = strategy
    }

    // MARK: Menu

    /// Minutes of the minimal week's long session: past the 30 of its quality session. NOOP solver weight.
    private let shortestLong = 40

    /// The items the week can choose from, with how many of each kind and sport it may hold.
    /// `without` are sports whose sessions are chosen already.
    func menu(without seeded: [PlannedDay.Family] = []) -> [(item: SolverItem, limit: Int)] {
        var out: [(SolverItem, Int)] = []
        var families: [PlannedDay.Family] = []
        for d in demands {
            let n = d.need(strategy)
            let wantsEndurance = n.enduranceMinutes > 0 || n.enduranceSessions > 0 || n.long || n.quality > 0
                || n.activeMinutes > 0
            if wantsEndurance, let f = d.family, !families.contains(f) { families.append(f) }
        }
        let dayCount = ctx.days.count
        for f in families where !seeded.contains(f) {
            let m = demands.filter { $0.family == f }.map {
                max($0.need(strategy).enduranceMinutes, $0.need(strategy).activeMinutes, $0.full.enduranceMinutes)
            }
                .max() ?? SolverDemands.minimumEnduranceMinutes
            let cap = ctx.sessionCap(f)
            let longest = ctx.request.profile.longestRecentMinutes[f] ?? 0
            let longSize = min(cap, max(Int(Double(m) * RunWeekPlanner.longShare), longest, 30))
            let qualitySize = min(cap, max(30, Int(Double(m) * RunWeekPlanner.hardShare)))
            let easySize = min(cap, max(20, Int(Double(m) * (1 - RunWeekPlanner.longShare - RunWeekPlanner.hardShare) / 2)))
            let sized: [(SolverItem.Kind, Int, Int, Int)] = [
                (.long, longSize, 20, 1), (.quality, qualitySize, 30, 2), (.easy, easySize, 20, min(5, dayCount))]
            // The long run of a race grows toward the distance's long session over the season.
            let longGoal = ctx.request.goals.goals
                .filter { $0.kind == .race && SolverDemands.family(of: $0, stack: ctx.request.goals) == f }
                .compactMap { Periodization.longSessionGoalMinutes($0, profile: ctx.request.profile) }.max()
            // A long run no longer than the easy runs is not a long run: while the single-session cap holds both at
            // the same length (a new runner's first weeks), the week has easy runs only and the long run comes once
            // the cap lets it grow past them.
            for (kind, size, minimum, limit) in sized where size >= minimum && (kind != .long || size > easySize) {
                let grows = kind == .long ? longGoal.flatMap { $0 > size ? $0 : nil } : nil
                out.append((SolverItem(kind: kind, family: f, size: size, minimum: minimum, growsTo: grows), limit))
                // The shortest long session still outlasts the shortest quality session, or its name is wrong.
                let shortest = kind == .long ? shortestLong : minimum
                if strategy == .minimal, size > shortest {
                    out.append((SolverItem(kind: kind, family: f, size: shortest, minimum: minimum), limit))
                }
            }
        }
        let strengthWanted = demands.contains { $0.need(strategy).strengthSessions > 0 }
        if strengthWanted {
            let heavy = demands.contains { ($0.kind == .strength || $0.kind == .muscle) && $0.goalId != nil }
            // NOOP: a full session, or the busy-week 30 minutes (Iversen 2021); the wearer's chosen length wins (D.7).
            let size = ctx.request.setup.strength?.length?.minutes ?? (heavy ? 60 : 30)
            out.append((SolverItem(kind: .strength, family: .strength, size: size, minimum: 20), min(6, dayCount)))
            if strategy == .minimal, size > 30 {
                out.append((SolverItem(kind: .strength, family: .strength, size: 30, minimum: 20), min(6, dayCount)))
            }
            // With balance work on, a short day holds a 15-minute strength block beside the balance block, so balance
            // never pushes a strength session out of a 30-minute day (S47; WHO 2020 names the two together).
            if ctx.request.setup.wantsBalance {
                let short = StudioConstants.balanceMinutes.lowerBound
                out.append((SolverItem(kind: .strength, family: .strength, size: short, minimum: short),
                            min(6, dayCount)))
            }
        }
        if demands.contains(where: { $0.need(strategy).mobilitySessions > 0 }) {
            // NOOP: a short mobility session of ten to fifteen minutes; a balance block fifteen to twenty.
            let balance = ctx.request.setup.wantsBalance
            out.append((SolverItem(kind: .mobility, family: .mobility,
                                   size: balance ? StudioConstants.balanceMinutes.lowerBound : 15,
                                   minimum: balance ? StudioConstants.balanceMinutes.lowerBound : 10), min(3, dayCount)))
        }
        return out
    }

    // MARK: Objective

    func objective(_ layout: SolverLayout) -> Double {
        SolverMeter.count { $0.objectiveEvaluations += 1 }
        let stats = SolverStats(layout.placed, fixed: ctx.fixed)
        var v = 0.0
        for d in demands { v += d.weight(strategy) * stats.coverage(d.need(strategy), family: d.family) }
        // A goal left with nothing at all is what the audit calls uncovered: every strategy gives each goal
        // something when the week can hold it.
        for d in demands where d.goalId != nil && stats.coverage(d.floor, family: d.family) <= 0 {
            v -= SolverWeights.goalAbsent
        }
        if strategy == .balanced {
            // Every goal's floor first, whatever its rank (science.md topics 5 and 11: maintenance doses and the WHO
            // floor are floors, not something another goal takes away).
            for d in demands where d.goalId != nil {
                v += SolverWeights.floorKept * stats.coverage(d.floor, family: d.family)
            }
        }
        // The wearer's yes to balance or strength work is kept in every strategy, like a goal's floor in the balanced one.
        for d in demands where d.goalId == nil && (d.kind == .mobility || d.kind == .strength) {
            v += SolverWeights.floorKept * stats.coverage(d.floor, family: d.family)
        }
        v -= layout.penalty
        if strategy == .minimal { v -= SolverWeights.minimalMinuteCost * Double(stats.planMinutes) }
        return v
    }

    // MARK: Run

    func run() -> SolverLayout {
        // The sessions of a race of several sports are chosen as a whole (`MultisportWeek`); the search adds the other
        // goals' sessions around them and never takes one away.
        let seed = MultisportWeek.seed(self)
        let menu = self.menu(without: Array(Set(seed?.items.map(\.family) ?? [])))
        let empty = seed?.layout ?? SolverLayout(placed: [], penalty: penalty(placed: []))
        var selected: [SolverItem] = seed?.items ?? []
        let kept = selected.count
        var layout = empty
        var value = objective(empty)
        func count(_ item: SolverItem, in list: [SolverItem]) -> Int {
            list.filter { $0.kind == item.kind && $0.family == item.family }.count
        }
        // Greedy: the item with the best gain per minute, while anything gains.
        for _ in 0..<SolverWeights.greedySteps {
            var best: (rate: Double, items: [SolverItem], layout: SolverLayout, value: Double)?
            for (item, limit) in menu where count(item, in: selected) < limit {
                let trial = selected + [item]
                guard let placed = place(trial) else { continue }
                let v = objective(placed)
                let gain = v - value
                guard gain > 1e-9 else { continue }
                let rate = gain / Double(item.size)
                if best == nil || rate > best!.rate + 1e-12 { best = (rate, trial, placed, v) }
            }
            guard let best else { break }
            selected = best.items; layout = best.layout; value = best.value
        }
        // Local search: remove or exchange one item when the week gets strictly better.
        for _ in 0..<SolverWeights.localRounds {
            var improved = false
            for i in selected.indices.dropFirst(kept) {
                var trial = selected; trial.remove(at: i)
                if let placed = place(trial), objective(placed) > value + 1e-9 {
                    selected = trial; layout = placed; value = objective(placed); improved = true; break
                }
            }
            if !improved {
                outer: for i in selected.indices.dropFirst(kept) {
                    for (item, limit) in menu where item != selected[i] {
                        var trial = selected; trial.remove(at: i)
                        guard count(item, in: trial) < limit else { continue }
                        trial.append(item)
                        if let placed = place(trial), objective(placed) > value + 1e-9 {
                            selected = trial; layout = placed; value = objective(placed); improved = true
                            break outer
                        }
                    }
                }
            }
            if !improved { break }
        }
        return seed == nil ? layout : MultisportWeek.withBrick(layout, ctx: ctx)
    }

    // MARK: Placement

    /// The best placement of `items` on the days, nil when the hard rules leave none. Exhaustive in a fixed order
    /// (items by kind, days Monday first, identical items in non-decreasing day order) up to a node limit.
    func place(_ items: [SolverItem]) -> SolverLayout? {
        let sorted = items.sorted()
        if let hit = memo.placed[sorted] {
            SolverMeter.count { $0.memoHits += 1 }
            return hit
        }
        let made = search(sorted)
        memo.placed[sorted] = made
        return made
    }

    private func search(_ sorted: [SolverItem]) -> SolverLayout? {
        let days = ctx.days
        var usedMinutes = [Int](repeating: 0, count: days.count)
        var sessions = days.map { ctx.fixedCount[$0.weekday] ?? 0 }
        var mobility = [Bool](repeating: false, count: days.count)
        var strengthDay = [Bool](repeating: false, count: days.count)
        var keyDays: [TrainingWeekday] = ctx.fixedKeyDays
        var current: [SolverPlaced] = []
        var dayIndex: [Int] = []
        var best: (score: Double, placed: [SolverPlaced], penalty: Double)?
        var nodes = 0
        let several = sorted.contains { $0.part != nil }
        let limit = several ? SolverWeights.multisportNodes : SolverWeights.placementNodes
        // The many sessions of a race of several sports are tried on the longest day first, so the long ride finds it
        // inside the node limit; every other week keeps Monday first.
        let order = several ? days.indices.sorted { (-ctx.free(days[$0]), $0) < (-ctx.free(days[$1]), $1) }
                            : Array(days.indices)
        // Branch and bound: a partial placement cannot end above its fill so far plus a full fill of what is left
        // (penalties only subtract).
        var rest = [Double](repeating: 0, count: sorted.count + 1)
        for i in stride(from: sorted.count - 1, through: 0, by: -1) {
            rest[i] = rest[i + 1] + SolverWeights.placement(sorted[i].kind)
        }
        var fill = 0.0
        var hardPlaced = ctx.fixed.filter { SolverDemands.isEndurance($0.family) && $0.effort.isHard }.count

        func dfs(_ i: Int) {
            nodes += 1
            guard nodes <= limit else { return }
            if let best, fill + rest[i] <= best.score + 1e-9 { return }
            if i == sorted.count {
                guard leafAllowed(current) else { return }
                let p = penalty(placed: current)
                let score = fill - p
                if best == nil || score > best!.score + 1e-9 { best = (score, current, p) }
                return
            }
            let item = sorted[i]
            let startDay = i > 0 && sorted[i - 1] == item ? dayIndex[i - 1] : 0
            for o in startDay..<days.count {
                let d = order[o], day = days[d]
                let free = ctx.free(day) - usedMinutes[d]
                guard free >= item.minimum else { continue }
                let counts = item.countsTowardDayLimit
                if counts {
                    guard sessions[d] < (day.allowsDouble ? 2 : 1) else { continue }
                } else {
                    // A block that does not count toward the day (mobility) is placed once a day at most.
                    guard !mobility[d] else { continue }
                }
                if item.kind == .strength && strengthDay[d] { continue }
                // A day with room for two sessions of a race of several sports takes two sports, never one twice.
                if item.part != nil, current.contains(where: {
                    $0.item.part != nil && $0.weekday == day.weekday && $0.item.family == item.family
                }) { continue }
                if item.isHard && hardPlaced >= StudioConstants.maxHardEnduranceSessions(trainingDays: 7) { continue }
                if item.isKey {
                    let tooClose = keyDays.contains { SolverRules.distance($0, day.weekday) * 24
                        < StudioConstants.hoursBetweenHardEndurance }
                    if tooClose { continue }
                }
                let minutes = min(item.size, free)
                usedMinutes[d] += minutes
                if counts { sessions[d] += 1 } else { mobility[d] = true }
                if item.kind == .strength { strengthDay[d] = true }
                if item.isKey { keyDays.append(day.weekday) }
                if item.isHard { hardPlaced += 1 }
                current.append(SolverPlaced(item: item, weekday: day.weekday, minutes: minutes))
                dayIndex.append(o)
                let room = item.growsTo.map { Double(min($0, free)) / Double($0) } ?? Double(minutes) / Double(item.size)
                let gained = SolverWeights.placement(item.kind) * room
                fill += gained
                dfs(i + 1)
                fill -= gained
                dayIndex.removeLast()
                if item.isHard { hardPlaced -= 1 }
                current.removeLast()
                if item.isKey { keyDays.removeLast() }
                if item.kind == .strength { strengthDay[d] = false }
                if counts { sessions[d] -= 1 } else { mobility[d] = false }
                usedMinutes[d] -= minutes
            }
        }
        dfs(0)
        SolverMeter.count {
            $0.placements += 1
            $0.nodes += min(nodes, limit + 1)
            if nodes > limit { $0.cappedPlacements += 1 }
        }
        guard let best else { return nil }
        return SolverLayout(placed: best.placed, penalty: best.penalty)
    }

    /// The rules checked on a whole week: a day of rest, the hard-session count and heavy legs before key sessions. Only
    /// the wearer's own fixed sessions may fill all seven days.
    func leafAllowed(_ placed: [SolverPlaced]) -> Bool {
        let enduranceDays = Set(placed.filter(\.item.isEnduranceKind).map(\.weekday)
            + ctx.fixed.filter { SolverDemands.isEndurance($0.family) }.map(\.weekday))
        let hard = placed.filter(\.item.isHard).count
            + ctx.fixed.filter { SolverDemands.isEndurance($0.family) && $0.effort.isHard }.count
        guard hard <= StudioConstants.maxHardEnduranceSessions(trainingDays: enduranceDays.count) else { return false }
        let own = Set(ctx.fixed.map(\.weekday))
        guard own.count == 7 || own.union(placed.map(\.weekday)).count < 7 else { return false }
        return SolverRules.strengthAssignment(placed, ctx: ctx) != nil
    }

    /// The soft rules of a week.
    func penalty(placed: [SolverPlaced]) -> Double {
        var p = 0.0
        let endurance = placed.filter(\.item.isEnduranceKind).reduce(0) { $0 + $1.minutes }
        if endurance > 0 {
            let hard = placed.filter(\.item.isHard).reduce(0.0) {
                $0 + Double($1.minutes) * SolverWeights.qualityHardShare
            }
            let share = 1 - hard / Double(endurance)
            let floor = StudioConstants.easyShareFloor(weeklyEnduranceMinutes: endurance)
            p += max(0, floor - share) * SolverWeights.easyShareShortfall
        }
        let trainingDays = Set(placed.map(\.weekday) + ctx.fixed.map(\.weekday))
        for day in trainingDays where trainingDays.contains(SolverRules.next(day)) {
            p += SolverWeights.consecutiveDays
        }
        let longDays = placed.filter { $0.item.kind == .long && $0.item.part != nil }.map(\.weekday)
        for s in placed where s.item.part != nil && s.item.family != .swimming
            && longDays.contains(where: { SolverRules.next($0) == s.weekday }) {
            p += SolverWeights.legsAfterLong
        }
        // Sessions of a race of several sports go where they have room to grow to their length.
        if placed.contains(where: { $0.item.part != nil }) {
            let missing = ctx.days.reduce(0) { sum, day in
                let wanted = placed.reduce(0) { $1.weekday == day.weekday ? $0 + max($1.minutes, $1.item.growsTo ?? 0) : $0 }
                return sum + max(0, wanted - ctx.free(day))
            }
            p += Double(missing) * SolverWeights.missingRoom
        }
        var perDay: [TrainingWeekday: Int] = [:]
        for s in placed where s.item.countsTowardDayLimit { perDay[s.weekday, default: 0] += 1 }
        for f in ctx.fixed where f.countsTowardDayLimit { perDay[f.weekday, default: 0] += 1 }
        p += Double(perDay.values.filter { $0 > 1 }.count) * SolverWeights.doubleDay
        if !ctx.matchDays.isEmpty {
            for s in placed {
                let side = StudioMatchRule.neighbour(s.weekday, matches: ctx.matchDays)
                guard side.eve || side.after else { continue }
                let effort: StudioEffort = s.item.kind == .easy ? .easy : (s.item.kind == .mobility ? .recovery : .steady)
                let fits = StudioMatchRule.fitsNextToMatch(family: s.item.family, effort: effort, minutes: s.minutes,
                                                           isStrength: s.item.kind == .strength)
                if !fits {
                    if side.eve { p += SolverWeights.matchEve }
                    if side.after { p += SolverWeights.matchAfter }
                }
            }
        }
        if let assignment = SolverRules.strengthAssignment(placed, ctx: ctx) {
            let legsDays = assignment.filter(\.legs).map(\.weekday)
            let keys = SolverRules.keyDays(placed, ctx: ctx)
            for day in assignment where day.upperOnly {
                p += SolverRules.legsTooClose(day.weekday, keys: keys) ? SolverWeights.legsDropped : SolverWeights.legsRested
            }
            let hardDays = placed.filter(\.item.isHard).map(\.weekday) + ctx.fixedKeyDays
            for l in legsDays {
                if hardDays.contains(where: { SolverRules.forward($0, l) * 24 == StudioConstants.hardRunBeforeHeavyLegsHours }) {
                    p += SolverWeights.hardRunBeforeLegs
                }
                if keys.contains(where: { SolverRules.forward(l, $0) * 24 == StudioConstants.heavyLegsToFailureClearHours }) {
                    p += SolverWeights.legsWithin72h
                }
            }
        }
        return p
    }
}
