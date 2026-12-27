import XCTest
@testable import StrandTraining

/// `SolverSeason` and `SolverStrength`, the step of `PlanSolver` that turns a placed week into phases: characterisation
/// tests that pin what the season builds today, so a change to it shows up here and not only in a whole-plan test.
final class PlanSolverSeasonTests: XCTestCase {

    // MARK: SolverStrength

    private func stack(_ kinds: [StudioGoal.Kind]) -> StudioGoalStack {
        StudioGoalStack(kinds.enumerated().map { StudioGoal(id: "g\($0.offset)", kind: $0.element) })
    }

    func testEmphasisFollowsTheHighestStrengthGoal() {
        XCTAssertEqual(SolverStrength.emphasis(stack([.strength])), .strength)
        XCTAssertEqual(SolverStrength.emphasis(stack([.muscle])), .hypertrophy)
        XCTAssertEqual(SolverStrength.emphasis(stack([.muscle, .strength])), .hypertrophy, "the first strength goal leads")
        XCTAssertEqual(SolverStrength.emphasis(StudioGoalStack([PeriodizationTests.race(21_097, weeks: 14),
                                                                StudioGoal(id: "s", kind: .strength)])), .strength)
        XCTAssertEqual(SolverStrength.emphasis(StudioGoalStack([PeriodizationTests.race(10_000, weeks: 8)])), .balanced)
    }

    private typealias Dose = SolverStrength.Dose

    private func dose(_ kinds: [StudioGoal.Kind], _ model: StudioPeriodization, _ phase: StudioPhase.Kind,
                      day: Int = 0) -> Dose {
        SolverStrength.dose(goals: stack(kinds), model: model, phase: phase, dayIndex: day)
    }

    /// Repetitions in reserve from `StudioConstants.targetRIRStrength` (1...3) and `targetRIRHypertrophy` (0...3).
    func testAMuscleGoalTrainsForSizeInEveryModelAndPhase() {
        for model in StudioPeriodization.allCases {
            for phase in StudioPhase.Kind.allCases {
                XCTAssertEqual(dose([.muscle], model, phase),
                               Dose(emphasis: .hypertrophy, rirMain: 2, rirAccessory: 1, setsDelta: 0), "\(model) \(phase)")
            }
        }
    }

    func testUndulatingStrengthTurnsHeavyVolumeAndLightDays() {
        let heavy = Dose(emphasis: .strength, rirMain: 2, rirAccessory: 2, setsDelta: 0)
        let volume = Dose(emphasis: .hypertrophy, rirMain: 2, rirAccessory: 2, setsDelta: 0)
        let light = Dose(emphasis: .balanced, rirMain: 3, rirAccessory: 3, setsDelta: 0)
        XCTAssertEqual((0..<6).map { dose([.strength], .undulating, .build, day: $0) },
                       [heavy, volume, light, heavy, volume, light])
    }

    func testBlockStrengthFollowsThePhase() {
        let strength = Dose(emphasis: .strength, rirMain: 2, rirAccessory: 2, setsDelta: 0)
        let realise = Dose(emphasis: .strength, rirMain: 1, rirAccessory: 2, setsDelta: -1)
        let accumulate = Dose(emphasis: .hypertrophy, rirMain: 3, rirAccessory: 3, setsDelta: 0)
        let expected: [StudioPhase.Kind: Dose] = [
            .intensification: strength, .build: strength,
            .realization: realise, .peak: realise, .taper: realise, .race: realise,
            .base: accumulate, .accumulation: accumulate, .recovery: accumulate, .maintenance: accumulate,
        ]
        XCTAssertEqual(Set(expected.keys), Set(StudioPhase.Kind.allCases), "every phase is pinned")
        for (phase, want) in expected {
            XCTAssertEqual(dose([.strength], .block, phase, day: 1), want, "\(phase)")
        }
    }

    func testTheUndulatingHeavyDayFollowsTheBlock() {
        XCTAssertEqual(dose([.strength], .undulating, .accumulation, day: 0),
                       Dose(emphasis: .strength, rirMain: 2, rirAccessory: 2, setsDelta: 0, repsDelta: 2))
        XCTAssertEqual(dose([.strength], .undulating, .realization, day: 0),
                       Dose(emphasis: .strength, rirMain: 1, rirAccessory: 2, setsDelta: 0))
    }

    /// The weeks a beginner sees as "More reps" have more repetitions than the ones called "Heavier" and "Heaviest",
    /// with the same lifts and rests.
    func testTheMoreRepsWeeksOfABeginnerHoldMoreReps() {
        let r = PlanSolverTests.request([StudioGoal(id: "s", kind: .strength)],
                                        availability: PlanSolverTests.days([.monday, .wednesday, .friday], minutes: 45),
                                        experience: .beginner)
        guard let plan = PlanSolver.solve(r, catalog: PlanSolverTests.library).first?.plan else { return XCTFail("no plan") }
        func lead(_ kind: StudioPhase.Kind) -> (id: String, low: Int?, high: Int?, rest: Int?)? {
            var start = 0
            for phase in plan.phases {
                defer { start += phase.weeks }
                guard phase.kind == kind else { continue }
                for case .strength(let s) in plan.week(start).map(\.content) {
                    guard let e = s.exercises.first, let set = e.sets.first(where: { $0.kind == .working }) else { continue }
                    return (e.exerciseId, set.repsMin, set.repsMax, e.restSeconds)
                }
            }
            return nil
        }
        let more = lead(.accumulation), heavier = lead(.intensification)
        XCTAssertEqual([more?.low, more?.high], [6, 8])
        XCTAssertEqual([heavier?.low, heavier?.high], [4, 6])
        XCTAssertEqual(more?.id, heavier?.id)
        XCTAssertEqual(more?.rest, heavier?.rest)
    }

    func testOtherModelsHoldTheStrengthDoseAfterTheGroundwork() {
        let strength = Dose(emphasis: .strength, rirMain: 2, rirAccessory: 2, setsDelta: 0)
        let ground = Dose(emphasis: .strength, rirMain: 3, rirAccessory: 3, setsDelta: 0, repsDelta: 2)
        for model in [StudioPeriodization.linear, .polarized, .pyramidal, .automatic] {
            for phase in StudioPhase.Kind.allCases {
                XCTAssertEqual(dose([.strength], model, phase, day: 2),
                               phase == .base || phase == .accumulation ? ground : strength, "\(model) \(phase)")
            }
        }
    }

    func testWithoutAStrengthGoalStrengthStaysWellShortOfFailure() {
        let health = Dose(emphasis: .balanced, rirMain: 3, rirAccessory: 3, setsDelta: 0)
        for kinds: [StudioGoal.Kind] in [[], [.health], [.mobility]] {
            for model in StudioPeriodization.allCases {
                XCTAssertEqual(dose(kinds, model, .build), health, "\(kinds) \(model)")
            }
        }
    }

    func testHeavyLegsMeansACompoundLegSlot() {
        let templates = PlanBuilder.split(days: 3, emphasis: .balanced)
        XCTAssertFalse(templates.isEmpty)
        for t in templates {
            let expected = t.slots.contains { $0.isCompound && [.squat, .hinge, .lunge].contains($0.pattern) }
            XCTAssertEqual(SolverStrength.heavyLegs(t), expected)
        }
        XCTAssertTrue(templates.contains(where: SolverStrength.heavyLegs), "a three-day split has a leg day")
    }

    // MARK: SolverSeason.build

    /// The season of one strategy, built the way `PlanSolver.solve` builds it.
    private struct Built {
        let shapes: [PhaseShape]
        let phases: [StudioPhase]
        let overrides: [Int: [StudioSession]]
        let layout: SolverLayout
    }

    private func build(_ original: StudioRequest, strategy: StudioStrategy.Kind,
                       cache: SolverSeason.Cache = .init()) -> Built {
        var request = original
        request.profile = request.setup.effectiveProfile(request.profile)
        let ctx = SolverContext(request)
        let shapes = Periodization.season(request: request)
        let demands = SolverDemands.all(request, strategy: strategy)
        let layout = SolverSearch(ctx: ctx, demands: demands, strategy: strategy).run()
        let usable = PlanSolver.usableExercises(PlanSolverTests.library, spare: request.setup.spare)
        let season = SolverSeason(ctx: ctx, layout: layout, strategy: strategy, demands: demands, shapes: shapes,
                                  catalog: usable, cache: cache).build()
        return Built(shapes: shapes, phases: season.phases, overrides: season.overrides, layout: layout)
    }

    private var strengthRequest: StudioRequest {
        PlanSolverTests.request([StudioGoal(id: "strength", kind: .strength)],
                                availability: PlanSolverTests.days([.monday, .wednesday, .friday], minutes: 60))
    }

    func testOnePhasePerShapeWithItsKindLengthAndId() {
        for request in [PlanSolverTests.halfMarathonRequest(), strengthRequest] {
            for strategy in StudioStrategy.Kind.allCases {
                let b = build(request, strategy: strategy)
                XCTAssertFalse(b.shapes.isEmpty)
                XCTAssertEqual(b.phases.map(\.kind), b.shapes.map(\.kind), "\(strategy)")
                XCTAssertEqual(b.phases.map(\.weeks), b.shapes.map { $0.kind == .race ? 1 : $0.weeks }, "\(strategy)")
                XCTAssertEqual(b.phases.map(\.id), b.phases.indices.map { "\(strategy.rawValue)-p\($0)" })
                XCTAssertEqual(b.phases.map(\.season), b.shapes.map(\.season))
            }
        }
    }

    func testSessionIdsNameTheirPhaseAndPlacedSlot() {
        let b = build(PlanSolverTests.halfMarathonRequest(), strategy: .balanced)
        for phase in b.phases {
            for s in phase.template where !PlanSolverTests.isFixed(s) {
                XCTAssertTrue(s.id.hasPrefix(phase.id + "-"), s.id)
                if s.isRace {
                    XCTAssertEqual(s.id, phase.id + "-race")
                } else {
                    let slot = Int(s.id.dropFirst(phase.id.count + 2))
                    XCTAssertNotNil(slot, s.id)
                    XCTAssertLessThan(slot ?? .max, b.layout.placed.count, s.id)
                }
            }
        }
    }

    func testTheRaceWeekCarriesTheRaceOnItsDayAndNothingAfterIt() throws {
        let request = PlanSolverTests.halfMarathonRequest()
        let b = build(request, strategy: .balanced)
        XCTAssertEqual(b.phases.last?.kind, .race)
        let race = try XCTUnwrap(b.phases.last)
        let races = race.template.filter(\.isRace)
        XCTAssertEqual(races.count, 1)
        let raceDay = try XCTUnwrap(request.goals.goals.first { $0.kind == .race }?.dueDay.flatMap(StudioDay.weekday))
        XCTAssertEqual(races.first?.weekday, raceDay)
        let start = try XCTUnwrap(StudioDay.weekday(request.startDay))
        for s in race.template where !s.isRace && !PlanSolverTests.isFixed(s) {
            XCTAssertLessThan(SolverRules.forward(start, s.weekday), SolverRules.forward(start, raceDay), s.id)
        }
        XCTAssertTrue(b.phases.dropLast().allSatisfy { !$0.template.contains(where: \.isRace) })
    }

    func testATaperCutsTheEnduranceMinutesOfThePhaseBefore() throws {
        let b = build(PlanSolverTests.halfMarathonRequest(), strategy: .balanced)
        let taper = try XCTUnwrap(b.phases.firstIndex { $0.kind == .taper })
        XCTAssertGreaterThan(taper, 0)
        func endurance(_ p: StudioPhase) -> Int {
            p.template.filter { if case .endurance = $0.content { return true }; return false }.map(\.minutes).reduce(0, +)
        }
        XCTAssertGreaterThan(endurance(b.phases[taper - 1]), 0)
        XCTAssertLessThan(endurance(b.phases[taper]), endurance(b.phases[taper - 1]))
    }

    func testOverridesFallInsideTheSeason() {
        for request in [PlanSolverTests.halfMarathonRequest(), strengthRequest] {
            for strategy in StudioStrategy.Kind.allCases {
                let b = build(request, strategy: strategy)
                let total = b.phases.map(\.weeks).reduce(0, +)
                XCTAssertTrue(b.overrides.keys.allSatisfy { (0..<total).contains($0) }, "\(strategy) \(b.overrides.keys)")
                XCTAssertTrue(b.overrides.values.allSatisfy { !$0.isEmpty })
            }
        }
    }

    /// Three days of an hour for a strength goal (intermediate): three four-week strength blocks of strength sessions
    /// only, three a week, two in the minimal week, and a field test in week 8. Pinned from the engine as it builds
    /// them on 2026-12-17.
    func testAStrengthGoalAloneBuildsThreeStrengthBlocks() {
        for strategy in StudioStrategy.Kind.allCases {
            let b = build(strengthRequest, strategy: strategy)
            XCTAssertEqual(b.phases.map(\.kind), [.accumulation, .intensification, .realization], "\(strategy)")
            XCTAssertEqual(b.phases.map(\.weeks), [4, 4, 4], "\(strategy)")
            // One field-test week, the last of the intensification block, written as an override.
            XCTAssertEqual(b.overrides.keys.sorted(), [7], "\(strategy)")
            XCTAssertTrue(b.overrides[7]?.allSatisfy(PlanSolverTests.isStrength) ?? false, "\(strategy)")
            XCTAssertEqual(b.overrides[7]?.count, strategy == .minimal ? 2 : 3, "\(strategy)")
            for phase in b.phases {
                XCTAssertTrue(phase.template.allSatisfy(PlanSolverTests.isStrength), "\(strategy) \(phase.kind)")
                XCTAssertEqual(phase.template.count, strategy == .minimal ? 2 : 3, "\(strategy) \(phase.kind)")
                XCTAssertEqual(Set(phase.template.map(\.weekday)).count, phase.template.count, "one a day")
            }
        }
    }

    func testTheBuildIsDeterministicAndTheCacheChangesNothing() {
        let request = PlanSolverTests.halfMarathonRequest()
        let shared = SolverSeason.Cache()
        for strategy in StudioStrategy.Kind.allCases {
            let fresh = build(request, strategy: strategy)
            let first = build(request, strategy: strategy, cache: shared)
            let again = build(request, strategy: strategy, cache: shared)
            XCTAssertEqual(first.phases, fresh.phases, "\(strategy)")
            XCTAssertEqual(again.phases, fresh.phases, "\(strategy)")
            XCTAssertEqual(again.overrides, fresh.overrides, "\(strategy)")
        }
        XCTAssertFalse(shared.strength.isEmpty, "strength sessions are kept for the growth search's rebuilds")
    }

    func testTheSeasonIsWhatPlanSolverHandsThePlan() {
        let request = PlanSolverTests.halfMarathonRequest()
        let candidates = PlanSolver.solve(request, catalog: PlanSolverTests.library)
        XCTAssertEqual(candidates.map(\.strategy), StudioStrategy.Kind.allCases)
        for c in candidates {
            let b = build(request, strategy: c.strategy)
            XCTAssertEqual(c.plan.phases, b.phases, "\(c.strategy)")
            XCTAssertEqual(c.plan.overrides, b.overrides, "\(c.strategy)")
        }
    }
}
