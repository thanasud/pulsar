import XCTest
@testable import StrandTraining

/// The planning engine (`PlanSolver`) on synthetic athletes: the strategies, the hard rules, the season.
final class PlanSolverTests: XCTestCase {

    static let library: [TrainingExercise] = TrainingStarterCatalog.exercises + BundledExerciseCatalog.exercises
    static let anatomy: [String: TrainingMovementPattern] = Dictionary(
        library.compactMap { e in TrainingMuscleProjection.anatomy(for: e).map { (e.id, $0.movementPattern) } },
        uniquingKeysWith: { a, _ in a })
    static let start = PeriodizationTests.start

    // MARK: Builders

    static func days(_ list: [TrainingWeekday], minutes: Int, double: Bool = false) -> StudioAvailability {
        StudioAvailability(days: list.map { StudioAvailability.Day(weekday: $0, minutes: minutes, allowsDouble: double) })
    }

    static func runner(_ experience: TrainingExperience = .intermediate) -> AthleteProfile {
        AthleteProfile(experience: experience, recentRunMinutesPerWeek: 150,
                       longestRecentMinutes: [.running: 60, .walking: 60], computedFor: start)
    }

    static func request(_ goals: [StudioGoal], availability: StudioAvailability,
                        experience: TrainingExperience = .intermediate, profile: AthleteProfile? = nil,
                        spare: Set<BodyCare.Part> = [], limits: PlanLimits = .init(), weeks: Int = 12) -> StudioRequest {
        StudioRequest(goals: StudioGoalStack(goals), availability: availability,
                      setup: StudioSetup(experience: experience, spare: spare),
                      profile: profile ?? runner(experience), limits: limits, startDay: start, today: start,
                      openEndedWeeks: weeks)
    }

    static func halfMarathonRequest() -> StudioRequest {
        request([PeriodizationTests.race(21_097, weeks: 14), StudioGoal(id: "strength", kind: .strength)],
                availability: days([.monday, .wednesday, .friday, .sunday], minutes: 60))
    }

    static func allWeeks(_ plan: StudioPlan) -> [[StudioSession]] { (0..<plan.totalWeeks).map(plan.week) }

    static func isStrength(_ s: StudioSession) -> Bool { if case .strength = s.content { return true }; return false }
    static func isFixed(_ s: StudioSession) -> Bool { if case .fixed = s.content { return true }; return false }
    static func isRace(_ s: StudioSession) -> Bool { s.isRace }

    static func patterns(_ s: StudioSession) -> [TrainingMovementPattern] {
        guard case .strength(let st) = s.content else { return [] }
        return st.exercises.compactMap { anatomy[$0.exerciseId] }
    }

    static func loadsLegs(_ s: StudioSession) -> Bool {
        patterns(s).contains { SolverStrength.legPatterns.contains($0) }
    }

    static func keyEndurance(_ s: StudioSession) -> Bool {
        if case .endurance = s.content { return s.isKey } else { return false }
    }

    /// Every hard rule of a week; returns the broken ones.
    static func violations(_ week: [StudioSession], availability: StudioAvailability,
                           profile: AthleteProfile? = nil) -> [String] {
        var out: [String] = []
        let planned = week.filter { !isFixed($0) && !isRace($0) }
        for day in TrainingWeekday.allCases {
            let here = planned.filter { $0.weekday == day }
            guard !here.isEmpty else { continue }
            guard let avail = availability.day(day) else { out.append("session on unavailable \(day)"); continue }
            let fixedMinutes = availability.fixed.filter { $0.weekday == day }.reduce(0) { $0 + $1.minutes }
            let minutes = here.reduce(0.0) { $0 + StudioDuration.minutes($1, profile: profile) }
            if minutes > Double(avail.minutes - fixedMinutes) + 0.5 {
                out.append("\(day) \(minutes) > \(avail.minutes - fixedMinutes)")
            }
            let sessions = here.filter(\.countsTowardDayLimit).count
                + availability.fixed.filter { $0.weekday == day && $0.countsTowardDayLimit }.count
            if sessions > (avail.allowsDouble ? 2 : 1) { out.append("\(day) holds \(sessions) sessions") }
        }
        // The legs of one race are one hard day.
        let keys = week.filter { keyEndurance($0) && !(isRace($0) && $0.brickAfter != nil) }
        for (i, a) in keys.enumerated() {
            for b in keys.dropFirst(i + 1) where SolverRules.distance(a.weekday, b.weekday) * 24
                < StudioConstants.hoursBetweenHardEndurance {
                out.append("key sessions \(a.weekday) and \(b.weekday) too close")
            }
        }
        let enduranceDays = Set(week.filter { if case .endurance = $0.content { return true }; return false }
            .map(\.weekday))
        let hard = week.filter { if case .endurance = $0.content { return $0.effort.isHard && !isRace($0) }
            return false }.count
        if hard > StudioConstants.maxHardEnduranceSessions(trainingDays: enduranceDays.count) {
            out.append("\(hard) hard sessions on \(enduranceDays.count) days")
        }
        for s in week where isStrength(s) && loadsLegs(s) {
            if SolverRules.legsTooClose(s.weekday, keys: keys.map(\.weekday)) {
                out.append("heavy legs on \(s.weekday) before a key session")
            }
        }
        return out
    }

    /// The growth limits across the plan, read by `StudioGrowthCaps` (the validator's reader) on `StudioDuration`
    /// minutes: no family week above `weeklyCeiling` times its reference, no session above `singleSessionCap` times
    /// the longest before.
    static func capViolations(_ plan: StudioPlan, profile: AthleteProfile) -> [String] {
        let weeks = allWeeks(plan)
        var out: [String] = []
        for (i, week) in weeks.enumerated() {
            let previous = Array(weeks[max(0, i - 4)..<i])
            let ahead = StudioDay.days(from: start, to: plan.weekStart(i)) ?? 0
            var families: [PlannedDay.Family: Double] = [:]
            for s in week where PlanRepair.grows(s) {
                let m = StudioDuration.minutes(s, profile: profile)
                families[s.family, default: 0] += m
                if let cap = StudioGrowthCaps.limits(family: s.family, previous: previous, daysAhead: ahead,
                                                     profile: profile).session, m > cap + 0.5 {
                    out.append("week \(i) \(s.title) \(Int(m)) > \(Int(cap))")
                }
            }
            for (f, total) in families {
                if let cap = StudioGrowthCaps.limits(family: f, previous: previous, daysAhead: ahead,
                                                     profile: profile).week, total > cap + 0.5 {
                    out.append("week \(i) \(f) \(Int(total)) > \(Int(cap))")
                }
            }
        }
        return out
    }

    // MARK: Synthetic athletes

    func testAHalfMarathonWithStrengthKept() {
        let request = Self.halfMarathonRequest()
        let candidates = PlanSolver.solve(request, catalog: Self.library)
        XCTAssertEqual(candidates.map(\.strategy), StudioStrategy.Kind.allCases)
        for c in candidates {
            let plan = c.plan
            XCTAssertEqual(plan.totalWeeks, 14)
            XCTAssertEqual(plan.origin, .engine)
            XCTAssertEqual(plan.strategy, c.strategy)
            XCTAssertEqual(plan.title, "Half marathon and Strength")
            XCTAssertEqual(plan.phases.map(\.kind), [.base, .build, .peak, .taper, .race])
            XCTAssertEqual(plan.phases.first { $0.kind == .taper }?.weeks, 1)
            let weeks = Self.allWeeks(plan)
            // The race in the last week, on its day.
            XCTAssertTrue(weeks[13].contains { Self.isRace($0) && $0.weekday == .sunday })
            // Without a target time or critical speed the race blocks its calendar time at the conservative pace.
            XCTAssertEqual(weeks[13].first(where: Self.isRace)?.minutes, 10 + 148)
            for (i, week) in weeks.enumerated() {
                XCTAssertEqual(Self.violations(week, availability: request.availability), [], "\(c.strategy) week \(i)")
                guard i < 13 else { continue }
                // A key long run every week before the race week.
                XCTAssertTrue(week.contains { $0.reasons.contains(.keyLongSession) && $0.isKey }, "\(c.strategy) \(i)")
                // Strength at least at its maintenance dose.
                XCTAssertGreaterThanOrEqual(week.filter(Self.isStrength).count,
                                            Periodization.maintenanceDose(age: nil).strengthSessions,
                                            "\(c.strategy) week \(i)")
                let share = SolverContent.easyShare(week)
                XCTAssertGreaterThanOrEqual(share.share + 1e-9,
                                            StudioConstants.easyShareFloor(weeklyEnduranceMinutes: share.minutes),
                                            "\(c.strategy) week \(i)")
            }
            XCTAssertEqual(Self.capViolations(plan, profile: request.profile), [], "\(c.strategy)")
            // The taper cuts the volume by 41 to 60 %.
            let peak = plan.phases.firstIndex { $0.kind == .peak }!
            let peakEnd = plan.phases[0...peak].reduce(0) { $0 + $1.weeks } - 1
            let minutes = { (w: [StudioSession]) in
                w.filter { if case .endurance = $0.content { return !Self.isRace($0) }; return false }
                    .reduce(0) { $0 + $1.minutes }
            }
            let cut = 1 - Double(minutes(weeks[13])) / Double(minutes(weeks[peakEnd]))
            XCTAssertGreaterThanOrEqual(cut, StudioConstants.taperVolumeCut.lowerBound - 0.05, "\(c.strategy)")
            XCTAssertTrue(c.outlooks.contains { $0.goalId == "race" })
            XCTAssertTrue(c.outlooks.allSatisfy { $0.expected == nil }, "no personal number without a model")
        }
        XCTAssertGreaterThanOrEqual(candidates[0].outlooks.first { $0.goalId == "race" }!.coverage,
                                    candidates[2].outlooks.first { $0.goalId == "race" }!.coverage)
    }

    func testMusclePrimaryWithHealthSecondaryOnThreeDays() {
        let request = Self.request([StudioGoal(id: "muscle", kind: .muscle), StudioGoal(id: "health", kind: .health)],
                                   availability: Self.days([.monday, .wednesday, .friday], minutes: 60))
        let c = PlanSolver.solve(request, catalog: Self.library)
        XCTAssertEqual(c.count, 3)
        func cov(_ i: Int, _ id: String) -> Double { c[i].outlooks.first { $0.goalId == id }!.coverage }
        XCTAssertGreaterThanOrEqual(cov(0, "muscle"), cov(1, "muscle"))
        XCTAssertGreaterThanOrEqual(cov(1, "health") + 1e-9, cov(0, "health"))
        for candidate in c {
            XCTAssertGreaterThanOrEqual(candidate.plan.week(0).filter(Self.isStrength).count, 2, "\(candidate.strategy)")
            for week in Self.allWeeks(candidate.plan) {
                XCTAssertEqual(Self.violations(week, availability: request.availability), [])
                for s in week where Self.isStrength(s) {
                    guard case .strength(let st) = s.content else { continue }
                    for set in st.exercises.flatMap(\.sets) where set.kind != .warmup {
                        XCTAssertTrue(StudioConstants.targetRIRHypertrophy.contains(set.rir ?? -1))
                        XCTAssertTrue(set.isHard)
                    }
                }
            }
        }
    }

    /// Every endurance, mobility or race session the engine writes carries a name the screens can translate.
    func testEveryEngineSessionNameIsOneTheScreensKnow() {
        let goals = [StudioGoal(id: "race", kind: .race, dueDay: StudioDay.add(Self.start, 70), tier: .a,
                                family: .running, distanceM: 10_000),
                     StudioGoal(id: "move", kind: .mobility)]
        let request = Self.request(goals, availability: Self.days([.monday, .wednesday, .friday, .saturday], minutes: 60))
        for candidate in PlanSolver.solve(request, catalog: Self.library) {
            for week in 0..<candidate.plan.totalWeeks {
                for s in candidate.plan.week(week) where s.family != .strength {
                    XCTAssertNotNil(StudioSessionTitle.match(s), "\(candidate.strategy) week \(week): \(s.title)")
                }
            }
        }
    }

    func testABusyWeekReachesTheWHOFloorOnlyWhenItCan() {
        let health = [StudioGoal(id: "health", kind: .health)]
        let busy = PlanSolver.solve(Self.request(health, availability: Self.days([.tuesday, .thursday], minutes: 30)),
                                    catalog: Self.library)
        let minimal = busy[2]
        XCTAssertEqual(minimal.strategy, .minimal)
        XCTAssertLessThanOrEqual(minimal.weeklyMinutes, 60)
        XCTAssertTrue(minimal.conflicts.contains { $0.code == .tooLittleTime && $0.goalIds == ["health"] })

        let roomy = PlanSolver.solve(Self.request(health, availability: Self.days(
            [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday], minutes: 45)), catalog: Self.library)
        let small = roomy[2]
        XCTAssertFalse(small.conflicts.contains { $0.code == .tooLittleTime })
        // Lighter weeks hold a little less than the floor; the coverage is the plan check's, its one reader.
        XCTAssertGreaterThanOrEqual(small.outlooks.first?.coverage ?? 0, 0.95)
        let request = Self.request(health, availability: Self.days(
            [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday], minutes: 45))
        let context = ValidationContext(catalogue: Self.library, limits: request.limits, spared: request.setup.spare,
                                        profile: request.profile, today: request.today)
        XCTAssertEqual(small.outlooks.first?.coverage ?? 0,
                       PlanAudit.audit(small.plan, context: context).goalCoverage["health"] ?? -1, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(small.plan.week(0).filter(Self.isStrength).count, StudioConstants.whoStrengthDays)
        XCTAssertLessThanOrEqual(small.weeklyMinutes, roomy[1].weeklyMinutes)
    }

    func testABeginnerGetsALinearPlanWithALighterThirdWeek() {
        let request = Self.request([StudioGoal(id: "health", kind: .health)],
                                   availability: Self.days([.monday, .wednesday, .friday, .saturday], minutes: 60),
                                   experience: .beginner, profile: Self.runner(.beginner))
        for c in PlanSolver.solve(request, catalog: Self.library) {
            XCTAssertEqual(c.plan.periodization, .linear)
            XCTAssertTrue(c.plan.phases.allSatisfy { $0.growth.lighterEvery == 3 })
            XCTAssertTrue(c.plan.isLighterWeek(2))
            XCTAssertFalse(c.plan.isLighterWeek(1))
        }
    }

    func testOpenWarningSignsGiveNoPlans() {
        var request = Self.halfMarathonRequest()
        request.limits = PlanLimits(stop: true)
        XCTAssertTrue(PlanSolver.solve(request, catalog: Self.library).isEmpty)
    }

    func testNoMaximalStrengthKeepsEverySetAtSixOrMore() {
        let request = Self.request([StudioGoal(id: "s", kind: .strength)],
                                   availability: Self.days([.monday, .wednesday, .friday], minutes: 75),
                                   experience: .advanced, limits: PlanLimits(noMaxStrength: true))
        XCTAssertEqual(PlanSolver.notes(for: request), [.noMaxStrength])
        for c in PlanSolver.solve(request, catalog: Self.library) {
            for week in Self.allWeeks(c.plan) {
                for s in week {
                    guard case .strength(let st) = s.content else { continue }
                    for set in st.exercises.flatMap(\.sets) where set.kind != .warmup {
                        XCTAssertGreaterThanOrEqual(set.repsMin ?? PlanLimits.minimumReps, PlanLimits.minimumReps)
                    }
                }
            }
        }
    }

    func testASparedKneeGetsNoHeavyKneeWork() {
        let request = Self.request([StudioGoal(id: "s", kind: .strength), StudioGoal(id: "e", kind: .endurance)],
                                   availability: Self.days([.monday, .tuesday, .thursday, .saturday], minutes: 60),
                                   spare: [.knee])
        let catalogue = StudioCatalogue(Self.library)
        let marks = [BodyCare.Mark(part: .knee, until: nil)]
        for c in PlanSolver.solve(request, catalog: Self.library) {
            XCTAssertTrue(c.plan.phases.allSatisfy { $0.growth.enduranceStep == 0 }, "a spared knee holds the runs")
            for week in Self.allWeeks(c.plan) {
                for s in week {
                    guard case .strength(let st) = s.content else { continue }
                    XCTAssertTrue(s.reasons.contains(.sparesBodyPart))
                    for ex in st.exercises {
                        guard let pattern = Self.anatomy[ex.exerciseId] else { continue }
                        // The validator's own check (`BodyCare.spares` through `StudioCatalogue`): nothing chosen
                        // loads the knee, and nothing near it is taken heavy or all-out.
                        XCTAssertFalse(catalogue.loads(ex.exerciseId, marks), ex.exerciseId)
                        XCTAssertNotEqual(pattern, .kneeExtension, ex.exerciseId)
                        guard BodyCare.Part.knee.gentle.contains(pattern) else { continue }
                        XCTAssertFalse(ex.sets.contains { $0.kind == .amrap }, "no all-out set near a spared knee")
                        for set in ex.sets where set.kind != .warmup {
                            XCTAssertGreaterThanOrEqual(set.repsMin ?? 99, StudioConstants.hypertrophyReps.lowerBound)
                            XCTAssertEqual(set.rir, StudioConstants.targetRIRStrength.upperBound)
                        }
                    }
                }
            }
        }
    }

    func testTheSameAnswersGiveTheSamePlans() {
        let a = PlanSolver.solve(Self.halfMarathonRequest(), catalog: Self.library, now: 5)
        let b = PlanSolver.solve(Self.halfMarathonRequest(), catalog: Self.library, now: 5)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.map { $0.plan.encoded() }, b.map { $0.plan.encoded() })
    }

    func testTheThreeStrategiesDiffer() {
        let scenarios: [StudioRequest] = [
            Self.halfMarathonRequest(),
            Self.request([StudioGoal(id: "m", kind: .muscle), StudioGoal(id: "h", kind: .health)],
                         availability: Self.days([.monday, .wednesday, .friday, .saturday], minutes: 60)),
            Self.request([StudioGoal(id: "m", kind: .muscle), StudioGoal(id: "h", kind: .health)],
                         availability: Self.days([.monday, .wednesday, .friday], minutes: 60)),
            Self.request([StudioGoal(id: "s", kind: .strength)],
                         availability: Self.days([.monday, .tuesday, .thursday, .friday, .saturday], minutes: 60)),
            Self.request([StudioGoal(id: "e", kind: .endurance), StudioGoal(id: "mob", kind: .mobility)],
                         availability: Self.days([.monday, .wednesday, .thursday, .saturday, .sunday], minutes: 50)),
        ]
        for request in scenarios {
            let c = PlanSolver.solve(request, catalog: Self.library)
            let shapes = c.map { ($0.weeklyMinutes, $0.outlooks.map(\.coverage)) }
            for i in 0..<3 {
                for j in (i + 1)..<3 {
                    XCTAssertTrue(shapes[i].0 != shapes[j].0 || shapes[i].1 != shapes[j].1,
                                  "\(c[i].strategy) and \(c[j].strategy) are the same plan for \(request.goals.goals.map(\.kind))")
                }
            }
            XCTAssertLessThanOrEqual(c[2].weeklyMinutes, c[1].weeklyMinutes)
        }
    }

    func testEveryWeekIsWhatTheGrowthRuleMakes() {
        for c in PlanSolver.solve(Self.halfMarathonRequest(), catalog: Self.library) {
            let plan = c.plan
            for i in 0..<plan.totalWeeks where plan.overrides[i] == nil {
                let (phase, n) = plan.phase(ofWeek: i)!
                XCTAssertEqual(plan.week(i), StudioGrowthRule.apply(phase.growth, to: phase.template, weekInPhase: n))
            }
            // Override weeks are field tests built on the same rule.
            for (i, week) in plan.overrides {
                XCTAssertTrue(week.contains { $0.reasons.contains(.fieldTest) }, "week \(i)")
            }
            let grows = plan.phases.first { $0.kind == .build }!.growth
            XCTAssertLessThanOrEqual(grows.enduranceStep, StudioConstants.weeklyGrowth - 1 + 1e-9)
        }
    }

    func testNoHardRuleBreaksForAnyWeek() {
        let goalSets: [[StudioGoal]] = [
            [PeriodizationTests.race(21_097, weeks: 12), StudioGoal(id: "strength", kind: .strength)],
            [StudioGoal(id: "muscle", kind: .muscle), StudioGoal(id: "race", kind: .endurance),
             StudioGoal(id: "mob", kind: .mobility)],
        ]
        let weekdays = TrainingWeekday.allCases
        var checked = 0
        for mask in stride(from: 3, to: 128, by: 9) {
            let chosen = weekdays.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            guard chosen.count >= 2 else { continue }
            for (m, minutes) in [30, 45, 75].enumerated() {
                let double = (mask + m) % 2 == 0
                var availability = Self.days(chosen, minutes: minutes, double: double)
                if mask % 3 == 0 {
                    availability.fixed = [StudioSession(id: "club", family: .other, effort: .steady, title: "Football",
                                                        weekday: .tuesday, minutes: 60, content: .fixed)]
                }
                for goals in goalSets {
                    let request = Self.request(goals, availability: availability, weeks: 8)
                    for c in PlanSolver.solve(request, catalog: Self.library) {
                        for (i, week) in Self.allWeeks(c.plan).enumerated() {
                            XCTAssertEqual(Self.violations(week, availability: availability), [],
                                           "\(chosen) \(minutes) \(c.strategy) week \(i)")
                        }
                        XCTAssertEqual(Self.capViolations(c.plan, profile: request.profile), [],
                                       "\(chosen) \(minutes) \(c.strategy)")
                        checked += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 60)
    }
    // MARK: Long run

    func testALongRunIsLongerThanTheEasyRunsOfItsWeek() {
        // A new runner: no running history, so the single-session cap holds every run at the floor at first.
        let fresh = AthleteProfile(experience: .beginner, computedFor: Self.start)
        let request = Self.request([PeriodizationTests.race(10_000, weeks: 12)],
                                   availability: Self.days([.monday, .wednesday, .saturday], minutes: 45),
                                   experience: .beginner, profile: fresh)
        for candidate in PlanSolver.solve(request, catalog: Self.library) {
            for week in Self.allWeeks(candidate.plan) {
                let runs = week.filter { $0.family == .running && !$0.isRace }
                let minutes = { (s: StudioSession) in StudioDuration.minutes(s, profile: fresh) }
                for long in runs where long.reasons.contains(.keyLongSession) {
                    for other in runs where other.id != long.id && !other.reasons.contains(.keyLongSession) {
                        XCTAssertGreaterThan(minutes(long), minutes(other), "\(candidate.strategy)")
                    }
                }
            }
        }
    }


    // MARK: A start without recorded runs

    static func coldTenK() -> StudioRequest {
        let goals = [PeriodizationTests.race(10_000, weeks: 12), StudioGoal(id: "strength", kind: .strength)]
        let week = StudioAvailability(days: [.init(weekday: .monday, minutes: 45), .init(weekday: .wednesday, minutes: 45),
                                             .init(weekday: .saturday, minutes: 60)])
        return request(goals, availability: week, profile: AthleteProfile(experience: .intermediate, computedFor: start))
    }

    static func longMinutes(_ plan: StudioPlan, profile: AthleteProfile) -> [Int] {
        (0..<plan.totalWeeks).map { w in
            Int(plan.week(w).filter { StudioSessionTitle.match($0) == .long }
                .map { StudioDuration.minutes($0, profile: profile) }.max() ?? 0)
        }
    }

    func testRecordedRunsWinOverWhatTheWearerStates() {
        let setup = StudioSetup(experience: .intermediate, statedLongestRunMinutes: 45, statedWeeklyRunMinutes: 120)
        let cold = AthleteProfile(experience: .intermediate, computedFor: Self.start)
        XCTAssertEqual(setup.effectiveProfile(cold).longestRecentMinutes[.running], 45)
        XCTAssertEqual(setup.effectiveProfile(cold).recentRunMinutesPerWeek, 120)
        XCTAssertTrue(StudioSetup.needsStatedRunning(cold))
        let measured = Self.runner()
        XCTAssertEqual(setup.effectiveProfile(measured), measured)
        XCTAssertFalse(StudioSetup.needsStatedRunning(measured))
    }

    func testAStatedStartGivesARaceItsLongRunWhereNoRunsAreRecorded() {
        let cold = Self.coldTenK()
        var stated = cold
        stated.setup.statedLongestRunMinutes = 45
        stated.setup.statedWeeklyRunMinutes = 120
        let before = PlanSolver.solve(cold, catalog: Self.library).first { $0.strategy == .balanced }!
        let after = PlanSolver.solve(stated, catalog: Self.library).first { $0.strategy == .balanced }!
        let race = { (c: StudioCandidate) in c.outlooks.first { $0.goalId == "race" }!.coverage }
        XCTAssertGreaterThan(race(after), race(before) + 0.3)
        XCTAssertFalse(after.conflicts.contains { $0.code == .dateTooClose })
        XCTAssertGreaterThanOrEqual(Self.longMinutes(after.plan, profile: cold.profile).first ?? 0, 45)
        // The audit reads the same stated start the plan was built from.
        let context = ValidationContext(catalogue: Self.library, limits: stated.limits, spared: [], profile: cold.profile,
                                        today: Self.start)
        XCTAssertEqual(PlanAudit.audit(after.plan, context: context).goalCoverage["race"] ?? -1, race(after), accuracy: 1e-9)
    }

    func testTheLongRunTakesTheDayItCanGrowOn() {
        var r = Self.coldTenK()
        r.setup.statedLongestRunMinutes = 45
        r.setup.statedWeeklyRunMinutes = 120
        let plan = PlanSolver.solve(r, catalog: Self.library).first { $0.strategy == .balanced }!.plan
        let longDays = Set((0..<4).flatMap { plan.week($0) }.filter { StudioSessionTitle.match($0) == .long }.map(\.weekday))
        XCTAssertEqual(longDays, [.saturday])
        let long = Self.longMinutes(plan, profile: r.profile)
        XCTAssertGreaterThan(long[3], long[0], "the long run grows through the build")
        XCTAssertLessThanOrEqual(long.max() ?? 0, 60, "never past the day")
    }

    /// A key session squeezed below its warm-up and cool-down becomes easy, never one cold block at threshold (found on
    /// the owner's data, 2026-12-11: a 13-minute "threshold ride" in a small week).
    func testASqueezedKeySessionTurnsEasy() throws {
        let profile = AthleteProfile(computedFor: Self.start,
                                     criticalPower: StudioEstimate(value: 230, basis: .personal))
        let ride = SolverContent.endurance(id: "q", kind: .quality, family: .cycling, minutes: 40, weekday: .thursday,
                                           phase: .build, nth: 0, model: .pyramidal, profile: profile, serves: [],
                                           primaryId: nil)
        XCTAssertTrue(ride.effort.isHard, "the unsqueezed session is the threshold ride")
        let short = SolverContent.fitted(ride, to: 13, profile: profile)
        guard case .endurance(let e) = short.content else { return XCTFail("not endurance") }
        XCTAssertEqual(e.flattened.count, 1)
        XCTAssertEqual(e.flattened.first?.target?.effort, .easy)
        XCTAssertEqual(short.effort, .easy)
        XCTAssertFalse(short.isKey)
        XCTAssertFalse(short.reasons.contains(.keyIntervals))
        XCTAssertEqual(short.title, StudioSessionTitle.easy.english(.cycling))
        // Room for the warm-up keeps the work hard.
        let room = SolverContent.fitted(ride, to: 35, profile: profile)
        XCTAssertTrue(room.effort.isHard)
    }
}
