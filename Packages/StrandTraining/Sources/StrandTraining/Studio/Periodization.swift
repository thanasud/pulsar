import Foundation

// MARK: - Training Studio: periodisation and the season's shape
//
// Two questions the engine answers before it fills a single week:
//
// 1. Which model shapes the plan (`choose`). The evidence does not crown a model: the ACSM 2026 position stand found
//    that periodisation models did not consistently change outcomes, undulating models showed a small edge for 1RM in
//    trained lifters only, and polarised and pyramidal endurance distributions did not differ for recreational
//    athletes (science.md topics 2 and 9). The choice is therefore about fit and variety, never sold as the better
//    plan (§9.2 rule 7):
//      - strength: linear for beginners (any progression works and the simplest is the one that happens), undulating
//        for intermediates, block for advanced lifters;
//      - muscle: linear for beginners, undulating otherwise (no hypertrophy difference between models);
//      - race and endurance: pyramidal, polarised only for experienced athletes at high weekly volume;
//      - health, maintain, weight loss, mobility, sport: linear with fixed lighter weeks.
//
// 2. How the season runs (`season`): from the anchor event (`StudioGoalStack.anchorEvent`) backwards. A race gets its
//    race week, a taper whose length follows how long the race takes (`StudioConstants.taperDays`), then peak,
//    build and base, mapped by the same weeks-to-race rule the running plan uses (`RunWeekPlanner.phase`). A dated
//    strength goal gets accumulation, intensification and realisation blocks ending on its day. Without a date the
//    plan runs `openEndedWeeks` of base then build blocks, or strength blocks when a strength goal is primary.
//    Fixed lighter weeks come every `lighterEveryWeeks`; a field test every `testEveryWeeks`, in a lighter week when
//    one falls in the window. Secondary goals keep at least their maintenance dose (`maintenanceDose`), which the
//    solver uses as their floor.
//
// Analysis migration required: no. Planning defaults, not derived values.

/// One phase of the season before the solver fills it with sessions.
public struct PhaseShape: Equatable, Sendable {
    public var kind: StudioPhase.Kind
    public var weeks: Int
    /// A fixed lighter week every this many weeks inside the phase (0: none).
    public var lighterEvery: Int
    /// Whether endurance minutes may grow week to week inside the phase.
    public var enduranceGrows: Bool
    /// Weeks (0-based, inside the phase) that carry a field test.
    public var testWeeks: [Int]
    /// Weeks from the phase's first week to the anchor event's week, nil without a dated anchor.
    public var weeksToEvent: Int?
    /// The season part the phase stands for (slice 4b), nil without season dates.
    public var season: StudioSeasonPart?

    public init(kind: StudioPhase.Kind, weeks: Int, lighterEvery: Int = 0, enduranceGrows: Bool = false,
                testWeeks: [Int] = [], weeksToEvent: Int? = nil, season: StudioSeasonPart? = nil) {
        self.kind = kind; self.weeks = max(1, weeks); self.lighterEvery = max(0, lighterEvery)
        self.enduranceGrows = enduranceGrows; self.testWeeks = testWeeks; self.weeksToEvent = weeksToEvent
        self.season = season
    }

    /// Whether week `n` of the phase is a fixed lighter week (the rule `StudioGrowthRule` applies).
    public func isLighter(_ n: Int) -> Bool { lighterEvery > 0 && (n + 1) % lighterEvery == 0 }
}

public enum Periodization {

    /// Weekly endurance minutes from which a polarised distribution is offered: science.md topic 9 reserves it for
    /// trained athletes at six hours or more a week. NOOP reading of the evidence table; proposed for StudioConstants.
    static let polarizedFromWeeklyMinutes = 360

    /// The long session a race build aims to reach, minutes, by distance. NOOP planning target (recreational plans'
    /// practice, not a number from the evidence base); proposed for StudioConstants.
    static func longSessionGoalMinutes(distanceM: Double?) -> Int? {
        guard let d = distanceM else { return nil }
        switch d {
        case ..<7_500: return 50
        case ..<15_000: return 70
        case ..<30_000: return 110
        case ..<45_000: return 150
        default: return 180
        }
    }

    /// The weekly endurance minutes a race build aims for at its peak, by distance. NOOP planning target, proposed for
    /// StudioConstants. Without a distance the WHO upper amount stands in.
    static func peakWeekGoalMinutes(distanceM: Double?) -> Int {
        guard let d = distanceM else { return StudioConstants.whoModerateMinutes.upperBound }
        switch d {
        case ..<7_500: return 150
        case ..<15_000: return 200
        case ..<30_000: return 260
        case ..<45_000: return 330
        default: return 400
        }
    }

    /// The long session a race build aims to reach in the goal's own sport. Runs read the distance table; another
    /// sport's follows how long the race takes: four fifths of it, between one and five hours. NOOP planning target.
    static func longSessionGoalMinutes(_ goal: StudioGoal, profile: AthleteProfile) -> Int? {
        if let several = goal.multisport { return several.format.longestMinutes(.cycling) }
        guard goal.family ?? .running != .running else { return longSessionGoalMinutes(distanceM: goal.distanceM) }
        let race = SolverContent.raceMinutes(goal: goal, profile: profile)
        return race > 0 ? min(300, max(60, race * 4 / 5)) : nil
    }

    /// The weekly minutes a race build aims for at its peak in the goal's own sport: the distance table for runs, two
    /// and a half long sessions for another sport and never under the WHO floor. NOOP planning target.
    static func peakWeekGoalMinutes(_ goal: StudioGoal, profile: AthleteProfile) -> Int {
        if let several = goal.multisport { return several.format.peakWeekMinutes }
        guard goal.family ?? .running != .running else { return peakWeekGoalMinutes(distanceM: goal.distanceM) }
        guard let long = longSessionGoalMinutes(goal, profile: profile) else {
            return StudioConstants.whoModerateMinutes.upperBound
        }
        return max(StudioConstants.whoModerateMinutes.lowerBound, long * 5 / 2)
    }

    // MARK: The model

    /// The model for `.automatic`, from the primary goal and experience. `weeklyEnduranceMinutes` is what the wearer
    /// sustains now (nil: unknown, read as low volume).
    public static func choose(goals: StudioGoalStack, experience: TrainingExperience,
                              weeklyEnduranceMinutes: Int? = nil) -> StudioPeriodization {
        guard let primary = goals.primary else { return .linear }
        switch primary.kind {
        case .strength:
            switch experience {
            case .beginner: return .linear
            case .intermediate: return .undulating
            case .advanced: return .block
            }
        case .muscle:
            return experience == .beginner ? .linear : .undulating
        case .race, .endurance:
            let high = (weeklyEnduranceMinutes ?? 0) >= polarizedFromWeeklyMinutes
            return high && experience != .beginner ? .polarized : .pyramidal
        case .health, .maintain, .weightLoss, .mobility, .sport:
            return .linear
        }
    }

    /// The model a request is planned with: its own, or the automatic choice.
    public static func resolved(_ request: StudioRequest) -> StudioPeriodization {
        guard request.periodization == .automatic else { return request.periodization }
        return choose(goals: request.goals, experience: request.setup.experience,
                      weeklyEnduranceMinutes: request.profile.weeklyEnduranceMinutes)
    }

    /// The model the strength sessions follow: the plan's own when it is a strength model, else the strength choice
    /// for the experience.
    static func strengthModel(_ request: StudioRequest) -> StudioPeriodization {
        let model = resolved(request)
        switch model {
        case .linear, .block, .undulating: return model
        default:
            switch request.setup.experience {
            case .beginner: return .linear
            case .intermediate: return .undulating
            case .advanced: return .block
            }
        }
    }

    /// The endurance distribution the plan follows: the plan's own when it is one, else the automatic choice.
    static func enduranceModel(_ request: StudioRequest) -> StudioPeriodization {
        let model = resolved(request)
        if model == .polarized || model == .pyramidal { return model }
        let high = (request.profile.weeklyEnduranceMinutes ?? 0) >= polarizedFromWeeklyMinutes
        return high && request.setup.experience != .beginner ? .polarized : .pyramidal
    }

    // MARK: Maintenance

    /// The smallest weekly dose that holds a goal (science.md topic 5): endurance two sessions at the usual
    /// intensity, strength one session of one set per exercise (two of two sets from 60). `age` is nil while the
    /// profile does not carry it, which reads as under 60.
    public static func maintenanceDose(age: Int?) -> (enduranceSessions: Int, strengthSessions: Int,
                                                      setsPerExercise: Int) {
        let strength = StudioConstants.maintainStrength(age: age)
        return (StudioConstants.maintainEnduranceSessions, strength.sessions, strength.setsPerExercise)
    }

    // MARK: The season

    /// Taper weeks before the race week: the longest taper the race's length allows, in whole weeks, less the race week.
    static func taperWeeks(_ goal: StudioGoal, profile: AthleteProfile) -> Int {
        let days = goal.taperDays(profile: profile).upperBound
        return max(0, Int((Double(days) / 7).rounded(.up)) - 1)
    }

    /// The anchor event's week index (0-based) from the plan's start, nil without a dated anchor in reach.
    static func anchorWeek(_ request: StudioRequest) -> (goal: StudioGoal, week: Int)? {
        guard let anchor = request.goals.anchorEvent(today: request.anchorDay), let due = anchor.dueDay,
              let days = StudioDay.days(from: request.startDay, to: due), days >= 0 else { return nil }
        return (anchor, days / 7)
    }

    /// The phases and their week counts.
    public static func season(request: StudioRequest) -> [PhaseShape] {
        let every = StudioConstants.lighterEveryWeeks(request.setup.experience)
        var shapes: [PhaseShape]
        if let (anchor, week) = anchorWeek(request) {
            let total = week + 1
            if anchor.isStrength {
                shapes = strengthBlocks(total: total, every: every, cycle: false)
            } else if anchor.isEndurance {
                shapes = enduranceSeason(total: total, taperWeeks: taperWeeks(anchor, profile: request.profile),
                                         every: every)
            } else {
                shapes = baseBuild(total: total, every: every)
            }
            var start = 0
            for i in shapes.indices {
                shapes[i].weeksToEvent = week - start
                start += shapes[i].weeks
            }
        } else {
            let total = request.openEndedWeeks
            if let sport = request.goals.primary, sport.kind == .sport, sport.seasonStart != nil {
                return withTests(seasonShapes(goal: sport, today: request.startDay, total: total, every: every))
            }
            switch request.goals.primary?.kind {
            case .strength?: shapes = strengthBlocks(total: total, every: every, cycle: true)
            case .muscle?: shapes = [PhaseShape(kind: .accumulation, weeks: total, lighterEvery: every)]
            case .maintain?: shapes = [PhaseShape(kind: .maintenance, weeks: total, lighterEvery: every)]
            default: shapes = baseBuild(total: total, every: every)
            }
        }
        return withTests(shapes)
    }

    /// Race week, taper, then peak, build and base by the running plan's weeks-to-race rule.
    static func enduranceSeason(total: Int, taperWeeks: Int, every: Int) -> [PhaseShape] {
        let taper = min(total - 1, taperWeeks)
        let pre = total - 1 - taper
        // Distance d from the taper's first week (d = 1 is the week before it) reads as d + 1 weeks to the race in
        // `RunWeekPlanner.phase`, whose taper is one week: its peak and build windows carry over unchanged.
        var kinds: [StudioPhase.Kind] = []
        for d in stride(from: pre, through: 1, by: -1) {
            switch RunWeekPlanner.phase(weeksToRace: d + 1) {
            case .peak?: kinds.append(.peak)
            case .build?: kinds.append(.build)
            default: kinds.append(.base)
            }
        }
        var shapes: [PhaseShape] = []
        for kind in kinds {
            if let last = shapes.last, last.kind == kind { shapes[shapes.count - 1].weeks += 1; continue }
            let grows = kind == .base || kind == .build
            shapes.append(PhaseShape(kind: kind, weeks: 1, lighterEvery: grows ? every : 0, enduranceGrows: grows))
        }
        if taper > 0 { shapes.append(PhaseShape(kind: .taper, weeks: taper)) }
        shapes.append(PhaseShape(kind: .race, weeks: 1))
        return shapes
    }

    /// Accumulation, intensification and realisation. `cycle`: repeat blocks of `every` weeks (an open-ended plan);
    /// otherwise the weeks are split in thirds ending on the event.
    static func strengthBlocks(total: Int, every: Int, cycle: Bool) -> [PhaseShape] {
        let order: [StudioPhase.Kind] = [.accumulation, .intensification, .realization]
        if cycle {
            var shapes: [PhaseShape] = []
            var left = total
            var i = 0
            while left > 0 {
                let weeks = min(every, left)
                shapes.append(PhaseShape(kind: order[i % 3], weeks: weeks, lighterEvery: every,
                                         enduranceGrows: order[i % 3] == .accumulation))
                left -= weeks; i += 1
            }
            return shapes
        }
        let third = total / 3
        let parts = [total - 2 * third, third, third]
        return zip(order, parts).filter { $0.1 > 0 }.map { kind, weeks in
            PhaseShape(kind: kind, weeks: weeks, lighterEvery: kind == .realization ? 0 : every,
                       enduranceGrows: kind == .accumulation)
        }
    }

    /// Weeks of pre-season before a season starts (slice 4b, NOOP: the usual six-week preparation of club sport).
    static let preSeasonWeeks = 6
    /// Weeks of easy, active rest right after a season ends before the general base (slice 4b, NOOP).
    static let offSeasonRestWeeks = 2

    /// The season parts over `total` weeks from `today`: base until six weeks before the start, pre-season up to the
    /// start, in-season until the end, then two weeks of active rest and base again. A season that already ended
    /// starts with the rest; one without an end runs in-season to the plan's end.
    static func seasonShapes(goal: StudioGoal, today: String, total: Int, every: Int) -> [PhaseShape] {
        guard let start = goal.seasonStart, let toStart = StudioDay.days(from: today, to: start) else {
            return baseBuild(total: total, every: every)
        }
        let startWeek = toStart >= 0 ? toStart / 7 : -((-toStart + 6) / 7)
        var endWeek = total
        if let end = goal.seasonEnd, let toEnd = StudioDay.days(from: today, to: end) {
            endWeek = toEnd >= 0 ? toEnd / 7 + 1 : 0
        }
        var parts: [(StudioPhase.Kind, StudioSeasonPart, Int)] = []
        func push(_ kind: StudioPhase.Kind, _ part: StudioSeasonPart, _ from: Int, _ to: Int) {
            let a = max(0, from), b = min(total, to)
            if b > a { parts.append((kind, part, b - a)) }
        }
        if endWeek <= 0 || (endWeek <= startWeek && goal.seasonEnd != nil) {
            // The season is over: rest, then the general base.
            push(.recovery, .offSeason, 0, offSeasonRestWeeks)
            push(.base, .offSeason, offSeasonRestWeeks, total)
        } else {
            push(.base, .offSeason, 0, startWeek - preSeasonWeeks)
            push(.build, .preSeason, startWeek - preSeasonWeeks, startWeek)
            push(.maintenance, .inSeason, startWeek, endWeek)
            push(.recovery, .offSeason, endWeek, endWeek + offSeasonRestWeeks)
            push(.base, .offSeason, endWeek + offSeasonRestWeeks, total)
        }
        if parts.isEmpty { return baseBuild(total: total, every: every) }
        return parts.map { kind, part, weeks in
            let grows = kind == .base || kind == .build
            return PhaseShape(kind: kind, weeks: weeks, lighterEvery: kind == .recovery ? 0 : every,
                              enduranceGrows: grows, season: part)
        }
    }

    /// Base for the first half, build for the second, each with its lighter weeks.
    static func baseBuild(total: Int, every: Int) -> [PhaseShape] {
        let base = (total + 1) / 2
        var shapes = [PhaseShape(kind: .base, weeks: base, lighterEvery: every, enduranceGrows: true)]
        if total - base > 0 {
            shapes.append(PhaseShape(kind: .build, weeks: total - base, lighterEvery: every, enduranceGrows: true))
        }
        return shapes
    }

    /// Field tests every `testEveryWeeks`: the first lighter week once the window's lower end is reached, else the
    /// week at its upper end. Never in a taper or a race week.
    static func withTests(_ shapes: [PhaseShape]) -> [PhaseShape] {
        let window = StudioConstants.testEveryWeeks
        var out = shapes
        var sinceLast = 0
        for p in out.indices {
            for n in 0..<out[p].weeks {
                sinceLast += 1
                guard out[p].kind != .taper && out[p].kind != .race else { continue }
                if (sinceLast >= window.lowerBound && out[p].isLighter(n)) || sinceLast >= window.upperBound {
                    out[p].testWeeks.append(n)
                    sinceLast = 0
                }
            }
        }
        return out
    }

    // MARK: Conflicts

    /// Weeks a build needs before the taper so the long session can grow from what the wearer has done to what the
    /// distance asks, one single-session step (`singleSessionCap`) a week, with the fixed lighter weeks in between.
    static func minimalBuildWeeks(goal: StudioGoal, profile: AthleteProfile, experience: TrainingExperience) -> Int {
        if let several = goal.multisport {
            // The sport that needs the longest build decides.
            return several.format.families.map {
                buildWeeks(to: several.format.longestMinutes($0), family: $0, profile: profile, experience: experience)
            }.max() ?? 0
        }
        guard let target = longSessionGoalMinutes(goal, profile: profile) else { return 0 }
        return buildWeeks(to: target, family: goal.family ?? .running, profile: profile, experience: experience)
    }

    private static func buildWeeks(to target: Int, family: PlannedDay.Family, profile: AthleteProfile,
                                   experience: TrainingExperience) -> Int {
        let start = Double(max(LadderProgress.capFloorMinutes, profile.longestRecentMinutes[family] ?? 0))
        guard Double(target) > start else { return 0 }
        let steps = Int((log(Double(target) / start) / log(StudioConstants.singleSessionCap)).rounded(.up))
        let every = StudioConstants.lighterEveryWeeks(experience)
        return steps + steps / max(1, every - 1)
    }

    /// `dateTooClose` when the anchor event is nearer than a minimal build from the current fitness, and for every
    /// event before the plan's first day, which no plan can prepare for.
    public static func dateConflicts(request: StudioRequest) -> [StudioGoalConflict] {
        let before = request.goals.goals.filter {
            guard $0.kind == .race || $0.isStrength, let due = $0.dueDay else { return false }
            return due >= request.today && due < request.startDay
        }.map { StudioGoalConflict(code: .dateTooClose, goalIds: [$0.id]) }
        guard let (anchor, week) = anchorWeek(request) else { return before }
        let total = week + 1
        let available: Int
        let needed: Int
        if anchor.isEndurance {
            available = total - 1 - min(total - 1, taperWeeks(anchor, profile: request.profile))
            needed = minimalBuildWeeks(goal: anchor, profile: request.profile, experience: request.setup.experience)
        } else if anchor.isStrength {
            // One full block before the day (NOOP: the smallest block that has a lighter week in it).
            available = total
            needed = StudioConstants.lighterEveryWeeks(request.setup.experience)
        } else {
            return []
        }
        return before + (available < needed ? [StudioGoalConflict(code: .dateTooClose, goalIds: [anchor.id])] : [])
    }
}
