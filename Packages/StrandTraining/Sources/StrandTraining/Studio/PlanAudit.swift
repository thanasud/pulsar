import Foundation

// MARK: - Training Studio: the audit, a coach-grade look at a plan
//
// What a coach would check before handing a plan over: where the endurance minutes sit by effort, how many hard sets
// each region gets, how the planned load climbs, how far apart the hard sessions are, how much of each goal's demand
// the plan supplies, and what stands out. The audit only shows; it never repairs (that is `PlanValidator`). Its
// findings are `.info` or `.notice` codes with their numbers, for the screens to word and the coach to read.
//
// The weekly load is a planning proxy, not the app's training-load score: minutes times the effort's zone (1 to 5),
// the zone-weighted minutes of Edwards' summated heart-rate-zone method, read from the plan instead of a heart rate.
// Goal coverage is a share of a demand defined from docs/fork/training-studio/science.md topics 1, 2, 5, 6 and 11;
// it says what the plan supplies, never what it will achieve.
//
// Analysis migration required: no. Read-only over the wearer's plan; nothing is stored.

public enum PlanAudit {

    /// Mobility sessions a week a mobility goal asks for: the low end of "two to three". NOOP practice; a candidate
    /// for `StudioConstants`.
    static let mobilitySessionsPerWeek = 2
    /// Weeks in a row without a lighter week before the audit notes it. NOOP practice; a candidate for
    /// `StudioConstants`.
    static let weeksWithoutLighterWeek = 6
    /// Weeks in a row with every session at one effort before the audit calls the plan monotonous.
    static let monotonousWeeks = 4
    /// The regions a muscle goal without named regions is measured on.
    static let majorRegions: [TrainingBodyRegion] = [.chest, .back, .shoulders, .arms, .legs]

    public static func audit(_ plan: StudioPlan, context: ValidationContext) -> StudioAudit {
        var context = context
        context.profile = context.profile.map(plan.setup.effectiveProfile)?.read(forEngine: plan.engineVersion)
        let catalogue = StudioCatalogue(context.catalogue)
        let profile = context.profile
        let experience = profile?.experience ?? plan.setup.experience
        let weeks = (0..<plan.totalWeeks).map(plan.week)

        var seconds: [[StudioEffort: Double]] = []
        var sets: [[TrainingBodyRegion: Double]] = []
        var load: [Double] = []
        var rampLoad: [Double] = []
        var spacing: [[Int]] = []
        let legLoad = weeks.map { StudioLegLoad.week($0, catalogue: catalogue, profile: profile) }
        for (i, week) in weeks.enumerated() {
            var bySeconds: [StudioEffort: Double] = [:]
            for s in week {
                for (effort, x) in StudioDuration.effortSeconds(s, profile: profile) { bySeconds[effort, default: 0] += x }
            }
            seconds.append(bySeconds)
            sets.append(catalogue.hardSets(week))
            load.append(week.map { sessionLoad($0, profile: profile) }.reduce(0, +))
            rampLoad.append(week.filter { !$0.isRace }.map { sessionLoad($0, profile: profile) }.reduce(0, +))
            let hard = StudioTimeline.events(plan, weeks: [i])
                .filter { isHard($0.session) && $0.session.brickAfter == nil }
            spacing.append(zip(hard, hard.dropFirst()).map { Int(StudioTimeline.hours($0, $1).rounded()) })
        }

        var coverage: [String: Double] = [:]
        for goal in plan.goals.goals {
            let perWeek = weeks.map {
                Self.coverage(goal, week: $0, plan: plan, catalogue: catalogue, context: context, experience: experience)
            }
            coverage[goal.id] = perWeek.isEmpty ? 0 : perWeek.reduce(0, +) / Double(perWeek.count)
        }

        var check = AuditFindings(plan: plan, weeks: weeks, catalogue: catalogue, context: context,
                                  experience: experience, seconds: seconds, sets: sets, load: rampLoad,
                                  legLoad: legLoad)
        check.run(coverage: coverage)

        return StudioAudit(effortMinutes: seconds.map { $0.mapValues { Int(($0 / 60).rounded()) } },
                           hardSets: sets.map { $0.filter { $0.value > 0 } },
                           weeklyLoad: load, hardSpacingHours: spacing, goalCoverage: coverage,
                           findings: check.findings, weeklyLegLoad: legLoad)
    }

    // MARK: Load and hardness

    /// The planning proxy: endurance minutes per effort times its zone; any other session its length times the
    /// zone of its effort. Rest is zero.
    static func sessionLoad(_ s: StudioSession, profile: AthleteProfile?) -> Double {
        switch s.content {
        case .rest: return 0
        case .endurance:
            return StudioDuration.effortSeconds(s, profile: profile).map { $0.value / 60 * Double($0.key.zone) }
                .reduce(0, +)
        default: return StudioDuration.minutes(s, profile: profile) * Double(s.effort.zone)
        }
    }

    /// A session counted on the spacing map: hard by intent, or a key endurance session.
    static func isHard(_ s: StudioSession) -> Bool { s.intent == .hard || s.isHardEndurance }

    /// Whether `me` is on the day after `hard`, a hard endurance session the plan placed. One reader for the validator
    /// and the audit; the planner reads the same rule by weekday (`SolverRules.dayAfterHard`). The wearer's own fixed
    /// sessions are theirs to follow with what they like, and a race has its own easy days.
    static func dayAfterHard(_ me: StudioTimeline.Event, hard e: StudioTimeline.Event) -> Bool {
        guard case .endurance = e.session.content, e.session.effort.isHard else { return false }
        return (1...StudioConstants.hoursAfterThreshold).contains((me.day - e.day) * 24)
    }

    // MARK: Strength balance

    /// Pulling at least this share of pushing in weekly hard sets (NOOP default, see `AuditFindings.balance`).
    public static let pullToPushFloor = 0.8

    /// A week's hard sets by kind of movement: pressing, pulling and single-leg work, and the sessions that load the
    /// legs with a squat, hinge or lunge.
    public struct StrengthBalance: Equatable, Sendable {
        public var push = 0, pull = 0, singleLeg = 0, legSessions = 0, strengthSessions = 0
    }

    /// The one reader of a week's balance, by each exercise's primary movement pattern; single-leg is a lunge or any
    /// unilateral lower-body exercise.
    static func strengthBalance(_ week: [StudioSession], catalogue: StudioCatalogue) -> StrengthBalance {
        var b = StrengthBalance()
        let lower: Set<TrainingMovementPattern> = [.squat, .hinge, .lunge, .kneeFlexion, .kneeExtension]
        for s in week {
            guard case .strength(let st) = s.content else { continue }
            b.strengthSessions += 1
            var legs = false
            for ex in st.exercises {
                let hard = ex.sets.filter(\.isHard).count
                guard hard > 0, let pattern = catalogue.anatomy(ex.exerciseId)?.movementPattern else { continue }
                switch pattern {
                case .horizontalPush, .verticalPush: b.push += hard
                case .horizontalPull, .verticalPull: b.pull += hard
                default: break
                }
                if pattern == .lunge || (lower.contains(pattern) && catalogue.byId[ex.exerciseId]?.isUnilateral == true) {
                    b.singleLeg += hard
                }
                if [.squat, .hinge, .lunge].contains(pattern) { legs = true }
            }
            if legs { b.legSessions += 1 }
        }
        return b
    }

    // MARK: Goal coverage

    /// Whether a session serves a goal: it names the goal, or it names none and is the kind of work the goal needs
    /// (an imported or hand-made plan rarely names goals).
    static func serves(_ s: StudioSession, _ goal: StudioGoal) -> Bool {
        if !s.serves.isEmpty { return s.serves.contains(goal.id) }
        switch (goal.kind, s.content) {
        case (_, .rest): return false
        case (.race, .endurance) where goal.multisport != nil: return goal.families.contains(s.family)
        case (.race, .endurance), (.endurance, .endurance): return goal.family == nil || goal.family == s.family
        case (.race, _), (.endurance, _): return false
        case (.strength, .strength), (.muscle, .strength): return true
        case (.strength, _), (.muscle, _): return false
        case (.mobility, .mobility): return true
        case (.mobility, _): return s.family == .mobility
        default: return true
        }
    }

    /// The share (0...1) of one week's demand for a goal that the sessions serving it supply.
    ///
    /// - race, endurance: endurance minutes against the WHO floor or the wearer's recent week in that sport, whichever
    ///   is more, and key sessions against the hard sessions the week's training days allow (topics 2, 3, 11).
    /// - strength: sessions a week holding each goal lift against `strengthFrequencyPerPattern` (topic 6); without
    ///   named lifts, strength sessions against the same.
    /// - muscle: hard sets per region against the low end of the hypertrophy range (topic 6).
    /// - health, weight loss: WHO minutes (easy and above count once, hard twice) and strength days (topic 11).
    /// - sport: the played days in the week, and the support sessions around them (S23).
    /// - mobility: mobility sessions against `mobilitySessionsPerWeek`.
    /// - maintain: endurance and strength sessions against the maintenance doses (topic 5).
    static func coverage(_ goal: StudioGoal, week: [StudioSession], plan: StudioPlan, catalogue: StudioCatalogue,
                         context: ValidationContext, experience: TrainingExperience) -> Double {
        let serving = week.filter { serves($0, goal) }
        let endurance = serving.filter(PlanRepair.isEndurance)
        let strength = serving.filter { if case .strength = $0.content { return true } else { return false } }
        func share(_ have: Double, _ need: Double) -> Double { need > 0 ? min(1, have / need) : 1 }
        switch goal.kind {
        case .race where goal.multisport != nil:
            // Every sport of the race against its own share of the week, so hours on the bike never make up for a sport
            // left out.
            let families = goal.families
            let recent = families.compactMap { context.profile?.weeklyMinutes($0) }.reduce(0, +)
            let need = Double(max(StudioConstants.whoModerateMinutes.lowerBound, recent))
            let shares = goal.multisport?.shares ?? [:]
            let legs = families.map { f in
                share(endurance.filter { $0.family == f }
                    .map { StudioDuration.minutes($0, profile: context.profile) }.reduce(0, +), need * (shares[f] ?? 0))
            }.reduce(0, +) / Double(max(1, families.count))
            let keys = Set(endurance.filter(\.isHardEndurance).map(\.weekday)).count
            let keyNeed = min(2, StudioConstants.maxHardEnduranceSessions(trainingDays: plan.availability.days.count))
            return (2 * legs + share(Double(keys), Double(keyNeed))) / 3
        case .race, .endurance:
            let recent = context.profile?.weeklyMinutes(goal.family ?? .running) ?? 0
            let need = Double(max(StudioConstants.whoModerateMinutes.lowerBound, recent))
            let minutes = endurance.map { StudioDuration.minutes($0, profile: context.profile) }.reduce(0, +)
            let keys = endurance.filter(\.isHardEndurance).count
            let keyNeed = StudioConstants.maxHardEnduranceSessions(trainingDays: plan.availability.days.count)
            return (share(minutes, need) + share(Double(keys), Double(keyNeed))) / 2
        case .strength:
            let need = Double(StudioConstants.strengthFrequencyPerPattern.lowerBound)
            let setsNeed = Double(StudioConstants.strengthSetsPerPattern.lowerBound)
            func hardSets(_ s: StudioSession, _ matches: (StudioExercise) -> Bool) -> Int {
                guard case .strength(let st) = s.content else { return 0 }
                return st.exercises.filter(matches).reduce(0) { $0 + $1.sets.filter(\.isHard).count }
            }
            // Without named lifts: sessions against the frequency, and all hard sets against the four main patterns.
            guard !goal.lifts.isEmpty else {
                let sets = strength.reduce(0) { $0 + hardSets($1) { _ in true } }
                return (share(Double(strength.count), need)
                        + share(Double(sets), setsNeed * Double(SolverDemands.strengthPatterns))) / 2
            }
            // A lift counts how often it comes up in the week and how many hard sets it gets (topic 6): two sessions
            // of one set each reach the frequency but only half the sets.
            return goal.lifts.map { lift in
                let key = catalogue.key(lift.exerciseId)
                func isLift(_ e: StudioExercise) -> Bool { catalogue.key(e.exerciseId) == key }
                let n = strength.filter { s in
                    guard case .strength(let st) = s.content else { return false }
                    return st.exercises.contains(where: isLift)
                }.count
                let sets = strength.reduce(0) { $0 + hardSets($1, isLift) }
                return (share(Double(n), need) + share(Double(sets), setsNeed)) / 2
            }.reduce(0, +) / Double(goal.lifts.count)
        case .muscle:
            let regions = goal.regions.isEmpty ? majorRegions : goal.regions
            let sets = catalogue.hardSets(serving)
            return regions.map { share(sets[$0] ?? 0, Double(StudioConstants.regionHardSets($0, experience).lowerBound)) }
                .reduce(0, +) / Double(regions.count)
        case .mobility:
            return share(Double(serving.count), Double(mobilitySessionsPerWeek))
        case .maintain:
            let dose = StudioConstants.maintainStrength(age: context.age).sessions
            return (share(Double(endurance.count), Double(StudioConstants.maintainEnduranceSessions))
                    + share(Double(strength.count), Double(dose))) / 2
        case .sport:
            // The sport itself is the wearer's own sessions on the days they play (S23): half the goal is that those
            // days are in the week, the other half the support around them (one mobility, one easy endurance
            // session and, unless the wearer said no, the strength days).
            let played: Double = serving.contains { if case .fixed = $0.content { return true }; return false } ? 1 : 0
            var support = [share(Double(serving.filter { $0.family == .mobility }.count), 1),
                           share(Double(endurance.count), 1)]
            if plan.setup.strengthDose(plan.goals) {
                support.append(share(Double(Set(strength.map(\.weekday)).count), Double(StudioConstants.whoStrengthDays)))
            }
            return (played + support.reduce(0, +) / Double(support.count)) / 2
        case .health, .weightLoss:
            let days = Set(strength.map(\.weekday)).count
            let minutes = share(whoMinutes(endurance, profile: context.profile),
                                Double(StudioConstants.whoModerateMinutes.lowerBound))
            // Without strength by the wearer's word (S23) the goal is measured on its minutes alone.
            guard plan.setup.strengthDose(plan.goals) else { return minutes }
            return (minutes + share(Double(days), Double(StudioConstants.whoStrengthDays))) / 2
        }
    }

    /// Moderate-equivalent minutes by the WHO rule: easy and above count once, hard (vigorous) twice.
    static func whoMinutes(_ sessions: [StudioSession], profile: AthleteProfile?) -> Double {
        sessions.flatMap { StudioDuration.effortSeconds($0, profile: profile) }.reduce(0) { total, item in
            guard item.key >= .easy else { return total }
            return total + item.value / 60 * (item.key.isHard ? 2 : 1)
        }
    }
}

// MARK: - Findings

/// The audit's findings over the weeks already read.
private struct AuditFindings {
    let plan: StudioPlan
    let weeks: [[StudioSession]]
    let catalogue: StudioCatalogue
    let context: ValidationContext
    let experience: TrainingExperience
    let seconds: [[StudioEffort: Double]]
    let sets: [[TrainingBodyRegion: Double]]
    /// Weekly load without the race itself: the race is the goal, never a ramp to warn about.
    let load: [Double]
    /// Weekly leg load (`StudioLegLoad`).
    let legLoad: [Double]
    var findings: [StudioFinding] = []

    init(plan: StudioPlan, weeks: [[StudioSession]], catalogue: StudioCatalogue, context: ValidationContext,
         experience: TrainingExperience, seconds: [[StudioEffort: Double]], sets: [[TrainingBodyRegion: Double]],
         load: [Double], legLoad: [Double]) {
        self.legLoad = legLoad
        self.plan = plan; self.weeks = weeks; self.catalogue = catalogue; self.context = context
        self.experience = experience; self.seconds = seconds; self.sets = sets; self.load = load
    }

    private mutating func add(_ code: StudioFinding.Code, _ severity: StudioFinding.Severity, week: Int?,
                              session: String? = nil, _ values: [String: String]) {
        findings.append(StudioFinding(code: code, severity: severity, weekIndex: week, sessionId: session, values: values))
    }

    mutating func run(coverage: [String: Double]) {
        intensity()
        regions()
        for goal in plan.goals.goals where (coverage[goal.id] ?? 0) == 0 {
            add(.goalUncovered, .notice, week: nil, ["goal": goal.id, "kind": goal.kind.rawValue])
        }
        lighterWeeks()
        ramp()
        monotony()
        sameDay()
        restDays()
        legs()
        balance()
        balanceDays()
        matchDays()
        // Rules of engine 4: a plan from before is not measured by them.
        if plan.engineVersion >= 4 { together() }
    }

    /// The rules that count every sport together: the legs' load against its budget, the week's hard sessions, and
    /// heavy legs on the day after a hard session. Each is named once, at its first week.
    private mutating func together() {
        let today = context.today
        if let i = weeks.indices.first(where: { i in
            let ahead = StudioDay.days(from: today, to: plan.weekStart(i)) ?? 0
            return legLoad[i] > StudioLegLoad.budget(previous: Array(legLoad[PlanStart.weeksBefore(i, in: plan)]), daysAhead: ahead,
                                                     profile: context.profile) + 0.5
        }) {
            add(.legLoadSteep, .notice, week: i, ["value": "\(Int(legLoad[i].rounded()))"])
        }
        for i in weeks.indices {
            let planned = weeks[i].filter { StudioLegLoad.countsAsHard($0, catalogue: catalogue) }.count
            let own = weeks[i].filter { PlanRepair.isFixed($0) && $0.anchorsKeyDay }.count
            let days = Set(weeks[i].filter { PlanRepair.isPlanned($0, fixedToo: true) && $0.countsTowardDayLimit }
                .map(\.weekday)).count
            let limit = StudioConstants.maxHardSessions(trainingDays: days)
            guard planned > max(1, limit - own) else { continue }
            add(.tooManyHardSessions, .notice, week: i, ["value": "\(planned + own)", "limit": "\(limit)"])
            break
        }
        for i in weeks.indices {
            let all = StudioTimeline.events(plan, weeks: [i - 1, i])
            guard let me = all.first(where: { me in
                me.week == i && StudioLegLoad.isHeavy(me.session, catalogue: catalogue)
                    && all.contains { PlanAudit.dayAfterHard(me, hard: $0) }
            }) else { continue }
            add(.dayAfterHardNotEasy, .notice, week: i, session: me.session.id, [:])
            break
        }
    }

    /// A session too heavy for the day before or after a match (`StudioMatchRule`), named once per kind for the first
    /// week it happens. The solver avoids these when the week allows; the wearer's own edits may bring them back.
    private mutating func matchDays() {
        var eve = false, after = false
        for (i, week) in weeks.enumerated() {
            let matches = week.filter { $0.reasons.contains(.matchDay) }.map(\.weekday)
            guard !matches.isEmpty else { continue }
            for s in week where !StudioMatchRule.fitsNextToMatch(s) {
                let side = StudioMatchRule.neighbour(s.weekday, matches: matches)
                if side.eve && !eve {
                    eve = true
                    add(.matchEveTooHard, .notice, week: i, session: s.id,
                        ["limit": "\(StudioConstants.matchNeighbourMaxMinutes)"])
                }
                if side.after && !after {
                    after = true
                    add(.matchRecoveryShort, .notice, week: i, session: s.id,
                        ["limit": "\(StudioConstants.matchNeighbourMaxMinutes)"])
                }
            }
        }
    }

    /// From 65 with a health goal or the wearer's yes to balance work: a week with fewer than three balance days is
    /// named once, for its first week (WHO 2020). Read at audit time; the age is never stored in the plan.
    private mutating func balanceDays() {
        guard let age = context.age, age >= StudioConstants.balanceOfferAge,
              plan.setup.wantsBalance || plan.goals.goals.contains(where: { $0.kind == .health }) else { return }
        for (i, week) in weeks.enumerated() where !week.contains(where: \.isRace) {
            let days = Set(week.filter { $0.reasons.contains(.balance) }.map(\.weekday)).count
            if days < StudioConstants.balanceDays {
                add(.balanceDaysShort, .notice, week: i,
                    ["value": "\(days)", "limit": "\(StudioConstants.balanceDays)"])
                return
            }
        }
    }

    /// Pulling below `pullToPushFloor` of pushing, and a week with two or more leg sessions without single-leg work
    /// in a week of three or more strength sessions (round-2 plan D.5). Both are information only: the 0.8 is a NOOP default from observational work on recreational
    /// lifters (Kolber 2009, 2010), and single-leg work is a help, not a need (Speirs 2016). Lighter weeks aside; one
    /// finding each, at the first week, with the number of weeks.
    private mutating func balance() {
        var uneven: [Int] = [], noSingle: [Int] = []
        var first: PlanAudit.StrengthBalance?
        // Body weight alone has no pull short of a bar the wearer did not list, so the note would ask for the
        // impossible (S47).
        let canPull = plan.setup.usableEquipment != ["bodyweight"]
        for i in weeks.indices where !isLighter(i) {
            let b = PlanAudit.strengthBalance(weeks[i], catalogue: catalogue)
            if canPull, b.push > 0, Double(b.pull) < PlanAudit.pullToPushFloor * Double(b.push) {
                if uneven.isEmpty { first = b }
                uneven.append(i)
            }
            // Two short full-body days have no room for a lunge as well; from three strength days on there is.
            if b.legSessions >= 2, b.strengthSessions >= 3, b.singleLeg == 0 { noSingle.append(i) }
        }
        if let week = uneven.first, let b = first {
            add(.pushPullUneven, .info, week: week, ["push": "\(b.push)", "pull": "\(b.pull)", "weeks": "\(uneven.count)"])
        }
        if let week = noSingle.first {
            add(.noSingleLegWork, .info, week: week, ["weeks": "\(noSingle.count)"])
        }
    }

    /// Easy share against the floor for the week's endurance volume (`easyShareFloor(weeklyEnduranceMinutes:)`);
    /// a build or peak week of an endurance goal with nothing above easy is noted as well.
    private mutating func intensity() {
        let enduranceGoal = plan.goals.goals.contains(where: \.isEndurance)
        for i in weeks.indices {
            let total = seconds[i].values.reduce(0, +)
            guard total > 0 else { continue }
            let share = seconds[i].filter { $0.key.isEasy }.values.reduce(0, +) / total
            let floor = StudioConstants.easyShareFloor(weeklyEnduranceMinutes: Int((total / 60).rounded()))
            let values = ["share": percent(share), "floor": percent(floor), "minutes": "\(Int((total / 60).rounded()))"]
            if share < floor - 1e-9 {
                add(.easyShareLow, .notice, week: i, values)
            } else if share > 1 - 1e-9, enduranceGoal,
                      let kind = plan.phase(ofWeek: i)?.phase.kind, kind == .build || kind == .peak {
                add(.easyShareHigh, .info, week: i, values)
            }
        }
    }

    /// Regions a muscle goal wants below the low end of the hypertrophy range (lighter weeks aside), and regions
    /// above the wearer's own tolerance (its point estimate) or, without one, above the top of the range. One finding
    /// per region, at the first week, with the number of weeks.
    private mutating func regions() {
        for goal in plan.goals.goals where goal.kind == .muscle {
            for r in goal.regions.isEmpty ? PlanAudit.majorRegions : goal.regions {
                let range = StudioConstants.regionHardSets(r, experience)
                let below = weeks.indices.filter { i in
                    !isLighter(i)
                        && (catalogue.hardSets(weeks[i].filter { PlanAudit.serves($0, goal) })[r] ?? 0) < Double(range.lowerBound)
                }
                guard let first = below.first else { continue }
                add(.regionUnderTarget, .info, week: first,
                    ["goal": goal.id, "region": r.rawValue, "value": PlanRepair.format(sets[first][r] ?? 0),
                     "target": "\(range.lowerBound)", "weeks": "\(below.count)"])
            }
        }
        // A region the wearer asked extra work for without a muscle goal (round-2 plan D.6) is held to the same floor.
        let muscleRegions = Set(plan.goals.goals.filter { $0.kind == .muscle }
            .flatMap { $0.regions.isEmpty ? PlanAudit.majorRegions : $0.regions })
        for r in plan.setup.strength?.focus ?? [] where !muscleRegions.contains(r) {
            let range = StudioConstants.regionHardSets(r, experience)
            let below = weeks.indices.filter { !isLighter($0) && (sets[$0][r] ?? 0) < Double(range.lowerBound) }
            guard let first = below.first else { continue }
            add(.regionUnderTarget, .info, week: first,
                ["region": r.rawValue, "value": PlanRepair.format(sets[first][r] ?? 0),
                 "target": "\(range.lowerBound)", "weeks": "\(below.count)"])
        }
        for r in TrainingBodyRegion.allCases where r != .other {
            let personal = context.profile?.volumeTolerance[r]?.value
            let limit = personal ?? Double(StudioConstants.regionHardSets(r, experience).upperBound)
            let over = weeks.indices.filter { (sets[$0][r] ?? 0) > limit + 1e-9 }
            guard let first = over.first else { continue }
            add(.regionOverTolerance, .notice, week: first,
                ["region": r.rawValue, "value": PlanRepair.format(sets[first][r] ?? 0), "limit": PlanRepair.format(limit),
                 "basis": personal == nil ? "range" : "personal", "weeks": "\(over.count)"])
        }
    }

    /// A lighter week: the phase's rhythm says so, the phase is recovery, taper or race, or the planned load falls
    /// at least as far as the steepest rise the plan allows (`weeklyCeiling`) would lift it.
    private func isLighter(_ i: Int) -> Bool {
        if plan.isLighterWeek(i) || (i == 0 && PlanStart.hasStartWeek(plan)) { return true }
        if let kind = plan.phase(ofWeek: i)?.phase.kind, [.recovery, .taper, .race].contains(kind) { return true }
        return i > 0 && load[i - 1] > 0 && load[i] * StudioConstants.weeklyCeiling <= load[i - 1]
    }

    private mutating func lighterWeeks() {
        for run in runs(where: { !isLighter($0) }) where run.count > PlanAudit.weeksWithoutLighterWeek {
            add(.noLighterWeek, .info, week: run.lowerBound + PlanAudit.weeksWithoutLighterWeek,
                ["weeks": "\(run.count)", "limit": "\(PlanAudit.weeksWithoutLighterWeek)"])
        }
    }

    /// Planned load above `weeklyCeiling` times the most of the four weeks before (the validator's reference, so a
    /// week after a lighter one is measured against the weeks before it).
    private mutating func ramp() {
        for i in weeks.indices.dropFirst() {
            let ref = load[PlanStart.weeksBefore(i, in: plan)].max() ?? 0
            guard ref > 0, load[i] > ref * StudioConstants.weeklyCeiling + 1e-9 else { continue }
            add(.loadRampSteep, .notice, week: i,
                ["value": PlanRepair.format(load[i].rounded()), "reference": PlanRepair.format(ref.rounded()),
                 "limit": percent(StudioConstants.weeklyCeiling - 1)])
        }
    }

    /// Every session of the week at one effort, for `monotonousWeeks` weeks or more in a row.
    private mutating func monotony() {
        func effort(_ i: Int) -> StudioEffort? {
            let planned = weeks[i].filter { PlanRepair.isPlanned($0) }
            let efforts = Set(planned.map(\.effort))
            return planned.count >= 2 && efforts.count == 1 ? efforts.first : nil
        }
        var i = 0
        while i < weeks.count {
            guard let e = effort(i) else { i += 1; continue }
            var end = i
            while end + 1 < weeks.count, effort(end + 1) == e { end += 1 }
            if end - i + 1 >= PlanAudit.monotonousWeeks {
                add(.monotonousWeek, .info, week: i + PlanAudit.monotonousWeeks - 1,
                    ["effort": e.rawValue, "weeks": "\(end - i + 1)"])
            }
            i = end + 1
        }
    }

    /// Strength and hard endurance on one day less than `concurrentPreferredGapHours` apart, when both start times
    /// are known.
    private mutating func sameDay() {
        let limit = StudioConstants.concurrentPreferredGapHours
        for (i, week) in weeks.enumerated() {
            for s in week {
                guard case .strength = s.content, let a = s.startMinute else { continue }
                for e in week where e.weekday == s.weekday && e.isHardEndurance {
                    guard let b = e.startMinute, abs(b - a) < limit * 60 else { continue }
                    add(.interferenceSameDay, .info, week: i, session: s.id,
                        ["other": e.id, "gapHours": PlanRepair.format(Double(abs(b - a)) / 60), "limit": "\(limit)"])
                }
            }
        }
    }

    private mutating func restDays() {
        for (i, week) in weeks.enumerated()
        where Set(week.filter { PlanRepair.isPlanned($0, fixedToo: true) }.map(\.weekday)).count == 7 {
            add(.noRestDay, .notice, week: i, [:])
        }
    }

    /// Heavy legs before a key endurance session: inside the hard 48 hours (the validator moves it when a day is
    /// free), or inside the soft 72 hours when the leg session goes to failure (owner, 2026-12-10).
    private mutating func legs() {
        let hard = Double(StudioConstants.heavyLegsBeforeKeyRunHours)
        let soft = Double(StudioConstants.heavyLegsToFailureClearHours)
        for i in weeks.indices {
            let all = StudioTimeline.events(plan, weeks: [i - 1, i, i + 1])
            for me in all where me.week == i && catalogue.heavyLegs(me.session) {
                let limit = toFailure(me.session) ? soft : hard
                guard let key = all.first(where: { e in
                    let h = StudioTimeline.hours(me, e)
                    return e.session.anchorsKeyDay && h >= 0 && h < limit
                }) else { continue }
                add(.legsBeforeKeySession, .notice, week: i, session: me.session.id,
                    ["keySession": key.session.id, "hours": "\(Int(StudioTimeline.hours(me, key).rounded()))",
                     "limit": "\(Int(limit))"])
            }
        }
    }

    private func toFailure(_ s: StudioSession) -> Bool {
        guard case .strength(let st) = s.content else { return false }
        return st.exercises.contains { $0.sets.contains { $0.isHard && ($0.rir ?? 2) <= 0 } }
    }

    private func runs(where keep: (Int) -> Bool) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        var start: Int?
        for i in weeks.indices {
            if keep(i) { start = start ?? i } else if let s = start { out.append(s...(i - 1)); start = nil }
        }
        if let s = start, !weeks.isEmpty { out.append(s...(weeks.count - 1)) }
        return out
    }

    private func percent(_ x: Double) -> String { "\(Int((x * 100).rounded()))" }
}

// MARK: - Durations and times, read the same way by the validator and the audit

/// How long a session and its steps take. One reader, so the validator's cuts and the audit's minutes agree.
public enum StudioDuration {

    /// Default paces in seconds per kilometre for distance steps when no critical speed applies: an easy runner's
    /// 6:00/km, a brisk walk 10:00/km, hiking 12:00/km, cycling 30 km/h, swimming 2:00/100 m, rowing 2:30/500 m.
    /// NOOP's round planning figures, candidates for `StudioConstants`.
    static let defaultPaceSPerKm: [PlannedDay.Family: Double] = [
        .running: 360, .walking: 600, .hiking: 720, .cycling: 120, .swimming: 1200, .rowing: 300,
    ]
    static let fallbackPaceSPerKm = 360.0

    /// Planned minutes: endurance from its steps (the declared length when the steps hold no time), strength and
    /// mobility the longer of the declared length and what their sets or drills take, anything else as declared.
    public static func minutes(_ s: StudioSession, profile: AthleteProfile?) -> Double {
        switch s.content {
        case .endurance: return effortSeconds(s, profile: profile).values.reduce(0, +) / 60
        case .strength: return max(Double(s.minutes), (strengthSeconds(s) ?? 0) / 60)
        case .mobility(let drills): return max(Double(s.minutes), drillSeconds(drills) / 60)
        default: return Double(s.minutes)
        }
    }

    /// Seconds per effort of an endurance session, groups unrolled.
    static func effortSeconds(_ s: StudioSession, profile: AthleteProfile?) -> [StudioEffort: Double] {
        guard case .endurance(let e) = s.content else { return [:] }
        var out: [StudioEffort: Double] = [:]
        for step in e.flattened {
            let effort = self.effort(step, session: s, profile: profile)
            out[effort, default: 0] += seconds(step, effort: effort, session: s, profile: profile)
        }
        if out.values.reduce(0, +) <= 0 { return s.minutes > 0 ? [s.effort: Double(s.minutes) * 60] : [:] }
        return out.filter { $0.value > 0 }
    }

    /// The effort a step is done at: its target's, a pace target read against critical speed for runs, else by
    /// role (warm-up, recovery and cool-down very easy, strides all out, the rest the session's effort).
    static func effort(_ step: StudioStep, session s: StudioSession, profile: AthleteProfile?) -> StudioEffort {
        switch step.target {
        case .effort?, .zone?, .criticalSpeedShare?, .criticalPowerShare?, .cssShare?: return step.target!.effort
        case .power?:
            if s.family == .cycling,
               let e = StudioTargetResolver.effort(of: step.target!, profile: profile, family: .cycling) { return e }
        case .pace(let fast, let slow)?:
            if s.family == .running, let cs = profile?.criticalSpeed?.value, cs > 0, fast + slow > 0 {
                let share = 2000 / Double(fast + slow) / cs
                return StudioTarget.criticalSpeedShare(low: share, high: share).effort
            }
        default: break
        }
        switch step.role {
        case .warmup, .cooldown, .recover: return .recovery
        case .strides: return .sprint
        case .drill: return .easy
        case .work, .steady: return s.effort
        }
    }

    static func seconds(_ step: StudioStep, session s: StudioSession, profile: AthleteProfile?) -> Double {
        seconds(step, effort: effort(step, session: s, profile: profile), session: s, profile: profile)
    }

    /// Seconds of one plain step. A distance step is converted with its pace target, else (runs) the wearer's
    /// critical speed (easy to steady at `easyCeilingFractionOfCS` of it, harder at it), else the default pace.
    static func seconds(_ step: StudioStep, effort: StudioEffort, session s: StudioSession,
                        profile: AthleteProfile?) -> Double {
        switch step.length {
        case .seconds(let x): return Double(max(0, x))
        case .untilHeartRateBelow(_, let maxSeconds): return Double(max(0, maxSeconds))
        case .open: return 0
        case .meters(let m):
            guard m > 0 else { return 0 }
            if case .pace(let fast, let slow)? = step.target, fast + slow > 0 { return m / 1000 * Double(fast + slow) / 2 }
            if s.family == .swimming, let css = profile?.criticalSwimSpeed?.value, css > 0 {
                // Swim lengths at the critical swim speed's shares (S15: the validator and the audit read one rule).
                return swimSeconds(m, step: step, effort: effort, css: css)
            }
            if s.family == .running, let cs = profile?.criticalSpeed?.value, cs > 0 {
                if case .criticalSpeedShare(let low, let high)? = step.target, low + high > 0 {
                    return m / (cs * (low + high) / 2)
                }
                return m / (effort <= .steady ? cs * StudioConstants.easyCeilingFractionOfCS : cs)
            }
            return m / 1000 * (defaultPaceSPerKm[s.family] ?? fallbackPaceSPerKm)
        }
    }

    /// Seconds of `m` metres swum at the critical swim speed's share for the step's target or effort.
    static func swimSeconds(_ m: Double, step: StudioStep, effort: StudioEffort, css: Double) -> Double {
        if case .cssShare(let low, let high)? = step.target, low + high > 0 { return m / (css * (low + high) / 2) }
        let share = StudioTargetResolver.cssShare[effort].map { ($0.lowerBound + $0.upperBound) / 2 } ?? 0.84
        return m / (css * share)
    }

    /// Seconds each step of a swim is drawn with in its bars, groups unrolled: the duration rule above, a swim without
    /// a swim test at `typicalCriticalSwimSpeed` by effort (so harder lengths draw shorter), an open step as five
    /// minutes and every step at least a second wide. Nil for anything but a swim, which the screen draws by its own
    /// typical paces.
    public static func drawnSwimSeconds(_ s: StudioSession, profile: AthleteProfile?) -> [Double]? {
        guard s.family == .swimming, case .endurance(let e) = s.content else { return nil }
        let css = profile?.criticalSwimSpeed?.value ?? StudioConstants.typicalCriticalSwimSpeed
        return e.flattened.map { step in
            switch step.length {
            case .open: return 300
            case .untilHeartRateBelow(_, let cap): return Double(max(cap, 30))
            case .seconds(let x): return Double(max(x, 1))
            case .meters(let m):
                if case .pace(let fast, let slow)? = step.target, fast + slow > 0 {
                    return max(1, m / 1000 * Double(fast + slow) / 2)
                }
                return max(1, swimSeconds(m, step: step, effort: effort(step, session: s, profile: profile),
                                          css: css > 0 ? css : StudioConstants.typicalCriticalSwimSpeed))
            }
        }
    }

    /// Seconds a strength session takes by the one estimator (`SessionEstimate`), nil for other content.
    static func strengthSeconds(_ s: StudioSession) -> Double? {
        StudioMaterialize.routine(for: s, planId: "estimate", week: 0, now: 0).map { Double(SessionEstimate.seconds($0)) }
    }

    static func drillSeconds(_ drills: [StudioDrill]) -> Double {
        drills.reduce(0) { $0 + Double($1.seconds * $1.rounds * ($1.perSide ? 2 : 1)) }
    }
}

/// Sessions placed in time across weeks, for spacing rules that cross a week's edge.
enum StudioTimeline {
    struct Event {
        let week: Int
        /// Days from the plan's start.
        let day: Int
        let order: Int
        let session: StudioSession
    }

    /// The non-rest sessions of `weeks` (indices outside the plan are skipped) in time order; `replacing` stands in
    /// for one week's sessions (a move being tried).
    static func events(_ plan: StudioPlan, weeks: [Int], replacing: (Int, [StudioSession])? = nil) -> [Event] {
        let start = StudioDay.weekday(plan.startDay)?.rawValue ?? 1
        var out: [Event] = []
        for w in weeks where w >= 0 && w < plan.totalWeeks {
            let list = replacing.flatMap { $0.0 == w ? $0.1 : nil } ?? plan.week(w)
            for (k, s) in list.enumerated() {
                if case .rest = s.content { continue }
                out.append(Event(week: w, day: w * 7 + (s.weekday.rawValue - start + 7) % 7, order: k, session: s))
            }
        }
        return out.sorted { ($0.day, $0.session.startMinute ?? 0, $0.order) < ($1.day, $1.session.startMinute ?? 0, $1.order) }
    }

    /// Hours from `a` to `b`: exact when both start times are known, else whole days.
    static func hours(_ a: Event, _ b: Event) -> Double {
        if let x = a.session.startMinute, let y = b.session.startMinute {
            return Double((b.day - a.day) * 24 * 60 + y - x) / 60
        }
        return Double((b.day - a.day) * 24)
    }
}
