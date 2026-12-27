import Foundation

// MARK: - Training Studio: the planning engine
//
// `PlanSolver.solve` turns a request (goals in priority order, the wearer's days, setup, profile and safety limits)
// into three plans, one per `StudioStrategy.Kind`, each with honest trade-offs: what every goal gets against what it
// could use, what is given up and why. It is not "the optimal plan" (§9.2 rule 7): it is the best of a bounded search
// under the rules below, with weights that are NOOP choices and named as such. The coach calls the same function as
// a tool, so the coach and the screens can never offer different plans for the same answers.
//
// Method (deterministic: no randomness, fixed orders, bounded loops):
//
//  a. Demand per goal and week (`SolverDemands`): what each goal could use and the least it needs.
//     Race and endurance: weekly endurance minutes grown one `weeklyGrowth` step from the minutes the wearer
//     sustains in that sport, a long session within `singleSessionCap` of the longest recent one, key sessions up to
//     `maxHardEnduranceSessions`. Strength: `strengthFrequencyPerPattern` sessions and `strengthSetsPerPattern`
//     hard sets. Muscle: `hypertrophySetsPerMuscle`. Health: the WHO floor (`whoModerateMinutes`,
//     `whoStrengthDays`). Mobility: two to three short sessions. Maintain and every lower-ranked goal: the
//     maintenance doses (`maintainEnduranceSessions`, `maintainStrength`). Weight loss: activity minutes and
//     strength to keep muscle; calories belong to the diet plan, never here.
//  b. Supply (`SolverContext`): the available days and their minutes, double days, the fixed sessions the plan
//     works around. The calendar's busy times are the scheduler's job (`PlanScheduler`), not this one's.
//  c. Allocation (`SolverSearch`): candidate session sets are scored by Σ goal weight × coverage(goal) − penalties
//     (easy share under `easyShareFloor(weeklyEnduranceMinutes:)`, the wearer's own hard session the day before heavy
//     legs, heavy legs 72 h before a key session, two sessions on one day). Sessions are added greedily by marginal
//     value per minute, then a bounded local search removes or exchanges single sessions while the score rises.
//     Every candidate set is placed on the days by a node-bounded exhaustive search that never breaks a hard rule:
//     the day's minutes, one session a day unless the day allows two, `hoursBetweenHardEndurance` between key
//     endurance sessions, `maxHardEnduranceSessions`, `maxHardSessions` with the heavy leg days counted in, no
//     heavy-legs strength within `heavyLegsBeforeKeyRunHours` before a key session (the same day included), on the day
//     after a hard one or next to another leg day, and one day of the week without a session.
//     The strategies differ only in their weights: primaryFirst doubles the primary goal and counts the others only
//     up to their maintenance floor; balanced weighs every goal by rank (`StudioGoalStack.weight(of:)`) and keeps
//     the WHO floor as a lowest-ranked aim (science.md topic 11: the floor under every goal); minimal counts every
//     goal only up to its floor (the primary goal's minimum effective dose) and charges each minute, so it is the
//     smallest week that reaches them (the busy week).
//     Safety limits are never traded: `stop` gives no candidates, `noMaxStrength` keeps every working set at six or
//     more repetitions and `holdWeights` is reported (`notes(for:)`) through `PlanBuilder`, spared parts reach
//     `PlanBuilder` and hold the running and walking growth (`BodyCare.holdsSteps`).
//  d. Content and season (`SolverSeason`, `SolverContent`, `Periodization`): phases from the anchor event, strength
//     sessions from `PlanBuilder`, endurance sessions from `LadderCatalog`, growth checked week by week.
//  e. Outlooks per goal: coverage (supplied against demanded), `now` from the profile, `expected` only where the
//     profile supports a documented model, otherwise nil; sacrifices are goals under 0.8 of what they could use;
//     conflicts are the stack's own plus `tooLittleTime` and `dateTooClose`.
//
// Analysis migration required: no. Planning, not derived values.

public enum PlanSolver {

    /// A goal counts as given up when it gets less than this share of what it could use. Set by the brief.
    public static let sacrificeBelow = 0.8
    /// Smyth & Muniz-Pumares 2020 (science.md topic 7): recreational marathoners ran at 84.8 ± 13.6 % of critical
    /// speed. Only the calendar still uses it, to block enough time for a race; a race time that is shown comes from the
    /// course model (`EnduranceRace.levelTime`). Proposed for StudioConstants.
    static let marathonShareOfCS = (mean: 0.848, sd: 0.136)
    public static let marathonDistance: ClosedRange<Double> = 42_000...42_400
    /// The distances a plan title names a half marathon.
    public static let halfMarathonDistance: ClosedRange<Double> = 21_000...21_200

    /// The three plans, primaryFirst, balanced and minimal in that order; empty when the safety layer stops planning
    /// or there is no goal.
    public static func solve(_ request: StudioRequest, catalog: [TrainingExercise], now: Int = 0) -> [StudioCandidate] {
        guard !request.limits.stop, !request.goals.isEmpty else { return [] }
        var request = request
        request.profile = request.setup.effectiveProfile(request.profile)
        let ctx = SolverContext(request)
        let shapes = Periodization.season(request: request)
        let model = Periodization.resolved(request)
        var out: [StudioCandidate] = []
        let cache = SolverSeason.Cache()
        let usable = usableExercises(catalog, spare: request.setup.spare)
        for strategy in StudioStrategy.Kind.allCases {
            SolverMeter.box?.begin(strategy)
            let demands = SolverDemands.all(request, strategy: strategy)
            let layout = SolverSearch(ctx: ctx, demands: demands, strategy: strategy).run()
            let season = SolverSeason(ctx: ctx, layout: layout, strategy: strategy, demands: demands, shapes: shapes,
                                      catalog: usable, cache: cache).build()
            var plan = StudioPlan(id: planId(request, strategy), title: title(request.goals), goals: request.goals,
                                  availability: request.availability, setup: request.setup, periodization: model,
                                  startDay: request.startDay, phases: season.phases, overrides: season.overrides,
                                  origin: .engine, strategy: strategy, createdAt: now)
            plan.engine = StudioEngine.version
            var stats = SolverStats(layout.placed, fixed: ctx.fixed)
            stats.hardSets = hardSets(plan.week(0))
            // Goal coverage is the audit's, the one reader the plan check shows too, so the strategy grid and the
            // check never word one goal differently.
            let context = ValidationContext(catalogue: catalog, limits: request.limits, spared: request.setup.spare,
                                            profile: request.profile, age: request.age, today: request.today)
            SolverMeter.count { $0.auditRuns += 1 }
            let audited = PlanAudit.audit(plan, context: context).goalCoverage
            let outlooks = self.outlooks(request, demands: demands, stats: stats, weeks: plan.totalWeeks,
                                         audited: audited, catalog: catalog)
            out.append(StudioCandidate(strategy: strategy, plan: plan, outlooks: outlooks,
                                       weeklyMinutes: weeklyMinutes(plan),
                                       sacrifices: outlooks.filter { $0.coverage < sacrificeBelow }.map(\.goalId),
                                       conflicts: conflicts(request, demands: demands, stats: stats)))
        }
        return out
    }

    /// The exercises the plans may choose: none that loads a spared part, by the validator's own check
    /// (`StudioCatalogue.loads`, which reads `BodyCare.spares`), so no chosen exercise needs replacing.
    static func usableExercises(_ catalog: [TrainingExercise], spare: Set<BodyCare.Part>) -> [TrainingExercise] {
        guard !spare.isEmpty else { return catalog }
        let marks = BodyCare.Part.allCases.filter(spare.contains).map { BodyCare.Mark(part: $0, until: nil) }
        let catalogue = StudioCatalogue(catalog)
        return catalog.filter { !catalogue.loads($0.id, marks) }
    }

    /// The lines the board shows for what the plans were built under (holding weights, no maximal strength, a
    /// doctor's clearance), the same ones `PlanBuilder` gives.
    public static func notes(for request: StudioRequest) -> [PlanNote] { PlanBuilder.notes(request.limits) }

    // MARK: Plan facts

    static func planId(_ request: StudioRequest, _ strategy: StudioStrategy.Kind) -> String {
        "engine-\(strategy.rawValue)-\(request.startDay)-" + request.goals.goals.map(\.id).joined(separator: "+")
    }

    /// Minutes of planned sessions in the first week (fixed sessions are the wearer's own and not counted).
    static func weeklyMinutes(_ plan: StudioPlan) -> Int {
        plan.week(0).filter { if case .fixed = $0.content { return false }; return true }.reduce(0) { $0 + $1.minutes }
    }

    /// The plan's name from its first two goals.
    public static func title(_ goals: StudioGoalStack) -> String {
        let names = goals.goals.prefix(2).map(name)
        return names.isEmpty ? "Training plan" : names.joined(separator: " and ")
    }

    static func name(_ goal: StudioGoal) -> String {
        switch goal.kind {
        case .race:
            if let several = goal.multisport { return several.format.englishName }
            guard let d = goal.distanceM else { return "Race" }
            if marathonDistance.contains(d) { return "Marathon" }
            if halfMarathonDistance.contains(d) { return "Half marathon" }
            return "\(Int((d / 1000).rounded())) km race"
        case .strength: return "Strength"
        case .muscle: return "Muscle"
        case .endurance: return "Endurance"
        case .weightLoss: return "Weight loss"
        case .health: return "Health"
        case .mobility: return "Mobility"
        case .sport: return "Sport"
        case .maintain: return "Maintain"
        }
    }

    /// Hard sets a week holds (working sets within `hardSetRIRMax` of failure, `StudioSet.isHard`).
    static func hardSets(_ week: [StudioSession]) -> Double {
        week.reduce(0.0) { total, s in
            guard case .strength(let st) = s.content else { return total }
            return total + Double(st.exercises.flatMap(\.sets).filter(\.isHard).count)
        }
    }

    // MARK: Outlooks

    static func outlooks(_ request: StudioRequest, demands: [SolverDemand], stats: SolverStats,
                         weeks: Int, audited: [String: Double] = [:],
                         catalog: [TrainingExercise] = []) -> [StudioGoalOutlook] {
        demands.compactMap { d -> StudioGoalOutlook? in
            guard let id = d.goalId, let goal = request.goals.goals.first(where: { $0.id == id }) else { return nil }
            let coverage = audited[id] ?? stats.coverage(d.full, family: d.family)
            let profile = request.profile
            // Critical speed is a running measure (the athlete model reads it from runs only): a ride, swim or row
            // goal shows no running number, only its coverage, until that sport has a model of its own.
            let runs = goal.multisport == nil && (goal.family ?? .running) == .running
            switch goal.kind {
            case .race where !runs, .endurance where !runs:
                return StudioGoalOutlook(goalId: id, measure: .activeMinutesPerWeek, now: nil, expected: nil,
                                         coverage: coverage)
            case .race:
                // Today's speed through the course model on a level course; the plan's effect on it is not modelled.
                if let time = EnduranceRace.levelTime(goal, profile: profile) {
                    let band = EnduranceRace.estimate(time, goal: goal, profile: profile)
                    return StudioGoalOutlook(goalId: id, measure: .raceTimeS, now: band.value, expected: band,
                                             coverage: coverage)
                }
                return StudioGoalOutlook(goalId: id, measure: .criticalSpeed, now: profile.criticalSpeed?.value,
                                         expected: nil, coverage: coverage)
            case .endurance:
                return StudioGoalOutlook(goalId: id, measure: .criticalSpeed, now: profile.criticalSpeed?.value,
                                         expected: nil, coverage: coverage)
            case .strength:
                let lifts = goal.lifts.compactMap { profile.oneRepMax(ofExercise: $0.exerciseId, catalog: catalog)?.value }
                let now = !goal.lifts.isEmpty && lifts.count == goal.lifts.count ? lifts.reduce(0, +) : nil
                var expected: StudioEstimate?
                // The wearer's own weekly gain carried forward, only when the plan gives the goal what it could use
                // (as in the block the gain was measured over); never a population number.
                if let now, let g = profile.strengthGainPerWeek, g.basis != .population, coverage >= sacrificeBelow {
                    let w = Double(weeks)
                    expected = StudioEstimate(value: now * (1 + g.value * w), low: now * (1 + g.low * w),
                                              high: now * (1 + g.high * w), basis: g.basis,
                                              observations: g.observations)
                }
                return StudioGoalOutlook(goalId: id, measure: .oneRepMaxKg, now: now, expected: expected,
                                         coverage: coverage)
            case .muscle:
                return StudioGoalOutlook(goalId: id, measure: .hardSetsPerWeek, now: nil, expected: nil,
                                         coverage: coverage)
            case .health, .weightLoss, .mobility, .sport, .maintain:
                return StudioGoalOutlook(goalId: id, measure: .activeMinutesPerWeek, now: nil, expected: nil,
                                         coverage: coverage)
            }
        }
    }

    // MARK: Conflicts

    /// The stack's own conflicts, `dateTooClose`, and `tooLittleTime` for goals the week cannot give even their floor.
    static func conflicts(_ request: StudioRequest, demands: [SolverDemand], stats: SolverStats) -> [StudioGoalConflict] {
        var out = request.goals.intrinsicConflicts() + Periodization.dateConflicts(request: request)
        // Only when the week is really full: a plan that leaves offered minutes free is held by the safe ramp, not by
        // time, and saying "too little time" there would be wrong (persona bank finding 4).
        let offered = request.availability.days.reduce(0) { $0 + $1.minutes }
        let full = offered == 0 || Double(stats.planMinutes) >= 0.9 * Double(offered)
        let short = !full ? [] : demands.filter {
            $0.goalId != nil && stats.coverage($0.floor, family: $0.family) < 0.999
        }.compactMap(\.goalId)
        if !short.isEmpty { out.append(StudioGoalConflict(code: .tooLittleTime, goalIds: short)) }
        return out
    }
}

// MARK: - The recommendation first (round-2 plan B.4.4)

extension PlanSolver {
    /// Coverage values this close count as the same.
    static let recommendationTie = 0.02

    /// The strategy the Studio suggests first: the best coverage over all goals, each weighted by its rank (the stack's
    /// own weights, so the first goal counts most). Every candidate already fits the wearer's minutes. Near ties go to
    /// the shorter week (the same effect for less time), and at the same length to Balanced. Nil without candidates.
    public static func recommended(_ candidates: [StudioCandidate], goals: StudioGoalStack) -> StudioStrategy.Kind? {
        func score(_ c: StudioCandidate) -> Double {
            let total = c.outlooks.reduce(0) { $0 + goals.weight(of: $1.goalId) }
            guard total > 0 else { return 0 }
            return c.outlooks.reduce(0) { $0 + goals.weight(of: $1.goalId) * $1.coverage } / total
        }
        guard let best = candidates.map(score).max() else { return nil }
        let near = candidates.filter { score($0) >= best - recommendationTie }
        guard let shortest = near.map(\.weeklyMinutes).min() else { return nil }
        let shortestWays = near.filter { $0.weeklyMinutes == shortest }
        if let balanced = shortestWays.first(where: { $0.strategy == .balanced }) { return balanced.strategy }
        return shortestWays.max { score($0) < score($1) }?.strategy
    }

    /// Whether the candidate gives every goal most of what it could use (coverage of at least 0.65, the word "Most").
    public static func coversEveryGoal(_ candidate: StudioCandidate) -> Bool {
        !candidate.outlooks.isEmpty && candidate.outlooks.allSatisfy { $0.coverage >= 0.65 }
    }
}
