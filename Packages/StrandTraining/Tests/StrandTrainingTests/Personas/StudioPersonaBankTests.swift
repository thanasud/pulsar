import XCTest
@testable import StrandTraining

/// The persona bank (S27): eight typical wearers whose three strategies are frozen as readable golden plans. Any
/// change to the solver's output shows here as a diff a person can read. When the change is intended, bump
/// `StudioEngine.version` and rewrite the goldens:
///
///     cd Packages/StrandTraining && NOOP_WRITE_PERSONAS=1 swift test --filter StudioPersonaBankTests
///
/// The writer refuses while the goldens already carry the current engine version, so a plan change cannot slip
/// through without the bump; `NOOP_PERSONAS_SAME_ENGINE=1` overrides that for output no stored plan holds.
/// Besides the golden, every persona and strategy must keep the hard rules (the invariants below).
final class StudioPersonaBankTests: XCTestCase {

    struct Persona {
        let id: String
        let note: String
        let request: StudioRequest
    }

    static let start = PlanSolverTests.start

    static func days(_ list: [(TrainingWeekday, Int)]) -> StudioAvailability {
        StudioAvailability(days: list.map { StudioAvailability.Day(weekday: $0.0, minutes: $0.1) })
    }

    static func request(_ goals: [StudioGoal], _ availability: StudioAvailability, _ setup: StudioSetup,
                        _ profile: AthleteProfile, weeks: Int = 12) -> StudioRequest {
        StudioRequest(goals: StudioGoalStack(goals), availability: availability, setup: setup, profile: profile,
                      limits: .init(), startDay: start, today: start, openEndedWeeks: weeks)
    }

    static let personas: [Persona] = {
        let empty = AthleteProfile(computedFor: start)
        var out: [Persona] = []
        out.append(Persona(id: "beginner", note: "New to training, three short days, a health goal, strength offered and taken.",
                           request: request([StudioGoal(id: "health", kind: .health)],
                                            days([(.monday, 45), (.wednesday, 45), (.saturday, 45)]),
                                            StudioSetup(experience: .beginner, addsStrength: true), empty)))
        out.append(Persona(id: "hybrid", note: "Runs and lifts: endurance running first, then strength, five days.",
                           request: request([StudioGoal(id: "run", kind: .endurance, family: .running),
                                             StudioGoal(id: "strength", kind: .strength)],
                                            days([(.monday, 60), (.tuesday, 60), (.wednesday, 60), (.thursday, 60),
                                                  (.saturday, 90)]),
                                            StudioSetup(experience: .intermediate), PlanSolverTests.runner())))
        out.append(Persona(id: "cyclist", note: "Rides four days with a long weekend ride, declined strength.",
                           request: request([StudioGoal(id: "ride", kind: .endurance, family: .cycling),
                                             StudioGoal(id: "health", kind: .health)],
                                            days([(.tuesday, 60), (.thursday, 60), (.saturday, 180), (.sunday, 90)]),
                                            StudioSetup(experience: .intermediate, addsStrength: false),
                                            AthleteProfile(experience: .intermediate,
                                                           longestRecentMinutes: [.cycling: 120], computedFor: start))))
        var football = days([(.monday, 45), (.wednesday, 45), (.friday, 45)])
        football.setSportDays([.tuesday, .saturday], minutes: 90, title: "Football", goalId: "football")
        football.fixed.append(StudioSession(id: "club", family: .other, effort: .hard, title: "Club training",
                                            weekday: .thursday, minutes: 75, content: .fixed))
        out.append(Persona(id: "footballer", note: "Plays Tuesday and Saturday, a hard club training on Thursday.",
                           request: request([StudioGoal(id: "football", kind: .sport, sport: .football)], football,
                                            StudioSetup(experience: .intermediate, addsStrength: true), empty)))
        var over60 = request([StudioGoal(id: "health", kind: .health), StudioGoal(id: "mobility", kind: .mobility)],
                             days([(.monday, 40), (.wednesday, 40), (.friday, 40), (.sunday, 40)]),
                             StudioSetup(place: .home, experience: .intermediate, spare: [.knee]), empty)
        over60.age = 67
        out.append(Persona(id: "over60", note: "Health and mobility at home, spares a knee, age 67.", request: over60))
        var golf = days([(.monday, 60), (.tuesday, 45), (.thursday, 60), (.friday, 45)])
        golf.setSportDays([.wednesday, .saturday], minutes: 240, title: "Golf", goalId: "golf")
        var golfer = request([StudioGoal(id: "golf", kind: .sport, sport: .golf),
                              StudioGoal(id: "health", kind: .health)], golf,
                             StudioSetup(place: .home, experience: .beginner, addsBalance: true), empty)
        golfer.age = 68
        out.append(Persona(id: "golfer68", note: "Plays golf Wednesday and Saturday, health too, said yes to balance.",
                           request: golfer))
        out.append(Persona(id: "littleTime", note: "Two 30-minute days for strength and health.",
                           request: request([StudioGoal(id: "strength", kind: .strength),
                                             StudioGoal(id: "health", kind: .health)],
                                            days([(.tuesday, 30), (.saturday, 30)]),
                                            StudioSetup(experience: .intermediate), empty)))
        out.append(Persona(id: "weightLoss", note: "A beginner who wants to lose weight, four 45-minute days.",
                           request: request([StudioGoal(id: "weight", kind: .weightLoss)],
                                            days([(.monday, 45), (.tuesday, 45), (.thursday, 45), (.saturday, 45)]),
                                            StudioSetup(experience: .beginner, addsStrength: true), empty)))
        out.append(Persona(id: "lifter", note: "An experienced lifter in a gym: strength, then muscle, five 75-minute days.",
                           request: request([StudioGoal(id: "strength", kind: .strength),
                                             StudioGoal(id: "muscle", kind: .muscle)],
                                            days([(.monday, 75), (.tuesday, 75), (.thursday, 75), (.friday, 75),
                                                  (.saturday, 75)]),
                                            StudioSetup(experience: .advanced), AthleteProfile(experience: .advanced,
                                                                                               computedFor: start))))
        // Round-2 plan E slices 4 and 5.
        var season = days([(.monday, 60), (.wednesday, 60), (.friday, 45)])
        season.setSportDays([.tuesday, .thursday, .saturday], minutes: 90, title: "Football", goalId: "football",
                            matchDays: [.saturday])
        out.append(Persona(id: "footballSeason",
                           note: "Matches on Saturday, training Tuesday and Thursday, the season starts in eight weeks.",
                           request: request([StudioGoal(id: "football", kind: .sport, sport: .football,
                                                        seasonStart: StudioDay.add(start, 56),
                                                        seasonEnd: StudioDay.add(start, 56 + 200))],
                                            season, StudioSetup(experience: .intermediate, addsStrength: true), empty)))
        var wall = days([(.monday, 60), (.wednesday, 60), (.saturday, 60)])
        wall.setSportDays([.tuesday, .friday], minutes: 120, title: "Climbing", goalId: "climbing")
        out.append(Persona(id: "climber", note: "Climbs Tuesday and Friday at the wall, three free days, a full gym.",
                           request: request([StudioGoal(id: "climbing", kind: .sport, sport: .climbing)], wall,
                                            StudioSetup(experience: .intermediate, addsStrength: true), empty)))
        out.append(Persona(id: "hiker", note: "Hikes and wants the legs for it: four days, a long Sunday, a gym.",
                           request: request([StudioGoal(id: "hiking", kind: .sport, sport: .hiking),
                                             StudioGoal(id: "health", kind: .health)],
                                            days([(.tuesday, 45), (.thursday, 45), (.saturday, 60), (.sunday, 180)]),
                                            StudioSetup(experience: .beginner, addsStrength: true), empty)))
        // Round-2 plan E slice 1: a rider who states a critical power.
        out.append(Persona(id: "riderPower", note: "Rides four days with a stated critical power of 250 W, strength declined.",
                           request: request([StudioGoal(id: "ride", kind: .endurance, family: .cycling)],
                                            days([(.tuesday, 60), (.thursday, 60), (.saturday, 150), (.sunday, 90)]),
                                            {
                                                var s = StudioSetup(experience: .intermediate, addsStrength: false)
                                                s.statedCriticalPowerW = 250
                                                return s
                                            }(),
                                            AthleteProfile(experience: .intermediate,
                                                           longestRecentMinutes: [.cycling: 120], computedFor: start))))
        // Round-2 plan E slice 2: a swimmer with a stated 400/200 test (CSS about 1.1 m/s) in a 25 m pool.
        out.append(Persona(id: "swimmer", note: "Swims three days in a 25 m pool, a 400/200 test of 5:52 and 2:50.",
                           request: request([StudioGoal(id: "swim", kind: .endurance, family: .swimming)],
                                            days([(.monday, 45), (.wednesday, 45), (.saturday, 60)]),
                                            {
                                                var s = StudioSetup(experience: .intermediate, addsStrength: false)
                                                s.statedSwim400S = 352
                                                s.statedSwim200S = 170
                                                s.poolLengthM = 25
                                                return s
                                            }(),
                                            AthleteProfile(experience: .intermediate,
                                                           longestRecentMinutes: [.swimming: 45], computedFor: start))))
        // Triathlon and duathlon (science.md topics 40 to 44).
        func event(_ f: StudioMultisport.Format, weeks: Int, weak: PlannedDay.Family? = nil,
                   openWater: Bool? = nil) -> StudioGoal {
            StudioGoal(id: "tri", kind: .race, dueDay: StudioDay.add(start, weeks * 7 - 1), tier: .a,
                       multisport: StudioMultisport(format: f, weakLeg: weak), openWater: openWater)
        }
        out.append(Persona(id: "firstSprintTriathlon",
                           note: "A first sprint triathlon in twelve weeks, jogs a little, five days, about four hours.",
                           request: request([event(.triSprint, weeks: 12)],
                                            days([(.monday, 40), (.tuesday, 45), (.thursday, 45), (.friday, 40),
                                                  (.sunday, 90)]),
                                            StudioSetup(experience: .beginner, addsStrength: false),
                                            AthleteProfile(experience: .beginner, recentRunMinutesPerWeek: 60,
                                                           longestRecentMinutes: [.running: 30], computedFor: start))))
        out.append(Persona(id: "olympicTriathlonSevenHours",
                           note: "An Olympic distance in sixteen weeks on seven hours, all three sports known, open water.",
                           request: request([event(.triOlympic, weeks: 16, openWater: true)],
                                            days([(.monday, 45), (.tuesday, 60), (.wednesday, 60), (.thursday, 60),
                                                  (.saturday, 120), (.sunday, 75)]),
                                            {
                                                var s = StudioSetup(experience: .intermediate, addsStrength: false)
                                                s.statedCriticalPowerW = 230
                                                s.statedSwim400S = 400
                                                s.statedSwim200S = 190
                                                return s
                                            }(),
                                            AthleteProfile(experience: .intermediate, recentRunMinutesPerWeek: 100,
                                                           longestRecentMinutes: [.running: 60, .cycling: 90, .swimming: 45],
                                                           computedFor: start,
                                                           recentMinutesPerWeek: [.cycling: 130, .swimming: 60]))))
        var middle = days([(.monday, 60), (.tuesday, 75), (.wednesday, 75), (.thursday, 75), (.friday, 60), (.saturday, 210),
                           (.sunday, 120)])
        for i in middle.days.indices where [.monday, .wednesday, .friday].contains(middle.days[i].weekday) {
            middle.days[i].allowsDouble = true
            middle.days[i].minutes = 100
        }
        out.append(Persona(id: "halfTriathlonWeakSwim",
                           note: "A half distance in twenty weeks, rides and runs well, swims badly; strength once a week.",
                           request: request([event(.triHalf, weeks: 20, weak: .swimming),
                                             StudioGoal(id: "strength", kind: .strength)], middle,
                                            StudioSetup(experience: .intermediate),
                                            AthleteProfile(experience: .intermediate, recentRunMinutesPerWeek: 150,
                                                           longestRecentMinutes: [.running: 90, .cycling: 150, .swimming: 30],
                                                           computedFor: start,
                                                           recentMinutesPerWeek: [.cycling: 240, .swimming: 40]))))
        out.append(Persona(id: "duathlonLittleTime", note: "A sprint duathlon in ten weeks on three days.",
                           request: request([event(.duSprint, weeks: 10)],
                                            days([(.tuesday, 45), (.thursday, 45), (.sunday, 90)]),
                                            StudioSetup(experience: .intermediate, addsStrength: false),
                                            AthleteProfile(experience: .intermediate, recentRunMinutesPerWeek: 90,
                                                           longestRecentMinutes: [.running: 45, .cycling: 60],
                                                           computedFor: start, recentMinutesPerWeek: [.cycling: 60]))))
        return out
    }()

    static let goldenDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("golden")

    // MARK: Rendering

    static func render(_ persona: Persona, _ candidates: [StudioCandidate]) -> String {
        var lines = ["# Persona \(persona.id)", "engine \(StudioEngine.version)", persona.note, ""]
        for c in candidates {
            lines.append("## \(c.strategy.rawValue): \(c.weeklyMinutes) min a week, \(c.plan.totalWeeks) weeks")
            lines.append("phases " + c.plan.phases.map { "\($0.kind.rawValue)×\($0.weeks)" }.joined(separator: " "))
            lines.append("coverage " + c.outlooks.map { "\($0.goalId) \(String(format: "%.2f", $0.coverage))" }
                .joined(separator: ", "))
            if !c.sacrifices.isEmpty { lines.append("gives up " + c.sacrifices.joined(separator: ", ")) }
            if !c.conflicts.isEmpty { lines.append("conflicts " + c.conflicts.map { "\($0.code.rawValue) \($0.goalIds.joined(separator: "+"))" }.joined(separator: "; ")) }
            for w in 0..<c.plan.totalWeeks {
                let week = c.plan.week(w)
                let minutes = week.reduce(0) { $0 + ($1.content.isFixedOrRest ? 0 : $1.minutes) }
                lines.append("week \(w + 1): \(minutes) min")
                for s in week.sorted(by: { ($0.weekday.rawValue, $0.startMinute ?? 0, $0.id) < ($1.weekday.rawValue, $1.startMinute ?? 0, $1.id) }) {
                    lines.append("  " + line(s))
                }
            }
            lines.append("content \(hash(c.plan))")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    static func line(_ s: StudioSession) -> String {
        let head = "\(s.weekday.rawValue) \(s.family.rawValue) \(s.effort.rawValue) \(s.minutes)'\(s.isKey ? " key" : "") \(s.title)"
        switch s.content {
        case .strength(let st):
            return head + " | " + st.exercises.map { e in
                let reps = e.sets.first { $0.kind != .warmup }.map { set -> String in
                    let r = [set.repsMin, set.repsMax].map { $0.map(String.init) ?? "?" }.joined(separator: "-")
                    let s = set.durationS.map { "\($0)s" }
                    return (s ?? r) + (set.rir.map { "@\(String(format: "%.0f", $0))" } ?? "")
                } ?? "-"
                return "\(e.exerciseId) \(e.sets.filter { $0.kind != .warmup }.count)×\(reps)"
            }.joined(separator: ", ")
        case .endurance(let en):
            return head + " | " + en.steps.map(step).joined(separator: ", ")
        case .mobility(let drills):
            return head + " | \(drills.count) drills"
        default:
            return head
        }
    }

    static func step(_ s: StudioStep) -> String {
        if !s.children.isEmpty { return "\(s.repeats)×(" + s.children.map(step).joined(separator: ", ") + ")" }
        return "\(s.role.rawValue) \(s.length)".replacingOccurrences(of: "seconds(", with: "s(")
    }

    /// FNV-1a over the plan's weeks as sorted JSON: catches any change the readable lines leave out.
    static func hash(_ plan: StudioPlan) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for w in 0..<plan.totalWeeks {
            for byte in (try? encoder.encode(plan.week(w))) ?? Data() {
                h ^= UInt64(byte); h = h &* 0x100_0000_01b3
            }
        }
        return String(h, radix: 16)
    }

    // MARK: The golden comparison

    func testEveryPersonaMatchesItsGolden() throws {
        let write = ProcessInfo.processInfo.environment["NOOP_WRITE_PERSONAS"] == "1"
        let sameEngine = ProcessInfo.processInfo.environment["NOOP_PERSONAS_SAME_ENGINE"] == "1"
        for persona in Self.personas {
            let text = Self.render(persona, PlanSolver.solve(persona.request, catalog: PlanSolverTests.library))
            let url = Self.goldenDir.appendingPathComponent("\(persona.id).txt")
            let stored = try? String(contentsOf: url, encoding: .utf8)
            if stored == text { continue }
            if write {
                let storedEngine = stored?.split(separator: "\n").dropFirst().first
                if stored != nil, storedEngine == "engine \(StudioEngine.version)", !sameEngine {
                    XCTFail("\(persona.id): the plan changed but StudioEngine.version did not. Bump it, or set NOOP_PERSONAS_SAME_ENGINE=1 for output no stored plan holds.")
                    continue
                }
                try FileManager.default.createDirectory(at: Self.goldenDir, withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
                continue
            }
            let a = (stored ?? "").split(separator: "\n", omittingEmptySubsequences: false)
            let b = text.split(separator: "\n", omittingEmptySubsequences: false)
            let diff = zip(a, b).enumerated().filter { $0.element.0 != $0.element.1 }.prefix(12)
                .map { "line \($0.offset + 1):\n  golden: \($0.element.0)\n  now:    \($0.element.1)" }
            XCTFail("Solver output changed for \(persona.id). If intended, bump StudioEngine.version and rewrite with NOOP_WRITE_PERSONAS=1.\n" + diff.joined(separator: "\n") + (a.count != b.count ? "\n(\(a.count) lines golden, \(b.count) now)" : ""))
        }
    }

    // MARK: How much work the search takes (round-2 plan A.6)

    /// Every persona's search work per strategy is pinned in `golden/meters.txt`, compared exactly: the counts are
    /// deterministic, so a change that makes the search explode shows here. They are not the plan, so rewriting them
    /// (NOOP_WRITE_PERSONAS=1) needs no engine bump. Wall time is printed for the summary, never compared.
    func testEveryPersonasSearchWorkMatchesItsGolden() throws {
        let write = ProcessInfo.processInfo.environment["NOOP_WRITE_PERSONAS"] == "1"
        var lines: [String] = []
        var largest = 0
        for persona in Self.personas {
            let started = Date()
            let meters = PlanSolver.measure(persona.request, catalog: PlanSolverTests.library)
            let seconds = Date().timeIntervalSince(started)
            print("persona \(persona.id): \(Int(seconds * 1000)) ms")
            XCTAssertLessThan(seconds, 20, "\(persona.id): the solve took \(seconds) s, far past any phone's budget")
            for kind in StudioStrategy.Kind.allCases {
                guard let m = meters[kind] else { XCTFail("\(persona.id) \(kind): not measured"); continue }
                lines.append("\(persona.id) \(kind.rawValue): \(m.line)")
                largest = max(largest, m.nodes)
                XCTAssertLessThanOrEqual(m.nodes, SolverWeights.nodeBudget, "\(persona.id) \(kind)")
            }
        }
        let text = lines.joined(separator: "\n") + "\n"
        let url = Self.goldenDir.appendingPathComponent("meters.txt")
        let stored = try? String(contentsOf: url, encoding: .utf8)
        if stored == text { return }
        if write {
            try text.write(to: url, atomically: true, encoding: .utf8)
            print("largest per-strategy nodes: \(largest)")
            return
        }
        let a = (stored ?? "").split(separator: "\n"), b = text.split(separator: "\n")
        let diff = zip(a, b).filter { $0.0 != $0.1 }.prefix(8).map { "golden: \($0.0)\nnow:    \($0.1)" }
        XCTFail("The solver's search work changed. If intended, rewrite with NOOP_WRITE_PERSONAS=1.\n"
                + diff.joined(separator: "\n"))
    }

    // MARK: Invariants for every persona and strategy

    func testEveryPersonaKeepsTheHardRules() {
        for persona in Self.personas {
            let request = persona.request
            let candidates = PlanSolver.solve(request, catalog: PlanSolverTests.library)
            XCTAssertEqual(candidates.count, StudioStrategy.Kind.allCases.count, persona.id)
            let context = ValidationContext(catalogue: PlanSolverTests.library, limits: request.limits,
                                            spared: request.setup.spare, profile: request.profile, today: request.today)
            for c in candidates {
                let tag = "\(persona.id)/\(c.strategy.rawValue)"
                XCTAssertEqual(c.plan.engineVersion, StudioEngine.version, tag)
                let (_, findings) = PlanValidator.validate(c.plan, context: context)
                XCTAssertTrue(findings.filter { $0.severity == .repaired }.isEmpty,
                              "\(tag) needed repair (S15): \(findings.filter { $0.severity == .repaired }.map(\.code))")
                for w in 0..<c.plan.totalWeeks {
                    let week = c.plan.week(w)
                    // Measured as the validator measures: with the wearer's stated values (a swim test, a pace).
                    XCTAssertEqual(PlanSolverTests.violations(week, availability: request.availability,
                                                              profile: request.setup.effectiveProfile(request.profile)),
                                   [], "\(tag) week \(w + 1)")
                    XCTAssertFalse(week.contains { $0.title.localizedCaseInsensitiveContains("optimal") }, tag)
                }
                // Solving twice gives the same plan.
                let again = PlanSolver.solve(request, catalog: PlanSolverTests.library).first { $0.strategy == c.strategy }
                XCTAssertEqual(again?.plan, c.plan, "\(tag) is not deterministic")
            }
        }
    }

    /// No persona's plan presses more than it pulls or lacks single-leg work (D.5); the lifter's five-day week no longer holds 4 hard chest sets
    /// against 15 or more for the back (S37).
    func testNoPersonaPlanPressesMoreThanItPulls() {
        for persona in Self.personas {
            let request = persona.request
            let context = ValidationContext(catalogue: PlanSolverTests.library, limits: request.limits,
                                            spared: request.setup.spare, profile: request.profile, today: request.today)
            for c in PlanSolver.solve(request, catalog: PlanSolverTests.library) {
                let codes = PlanAudit.audit(c.plan, context: context).findings.map(\.code)
                XCTAssertFalse(codes.contains(.pushPullUneven), "\(persona.id)/\(c.strategy.rawValue)")
                XCTAssertFalse(codes.contains(.noSingleLegWork), "\(persona.id)/\(c.strategy.rawValue)")
            }
        }
    }

    func testTheFootballersStrengthNeverLoadsTheLegsBeforeAPlayedOrHardDay() {
        let persona = Self.personas.first { $0.id == "footballer" }!
        for c in PlanSolver.solve(persona.request, catalog: PlanSolverTests.library) {
            for w in 0..<c.plan.totalWeeks {
                let legs = c.plan.week(w).filter { PlanSolverTests.isStrength($0) && PlanSolverTests.loadsLegs($0) }
                XCTAssertFalse(legs.contains { [.wednesday, .thursday, .friday, .saturday, .monday].contains($0.weekday) },
                               "\(c.strategy) week \(w + 1): legs on \(legs.map(\.weekday))")
            }
        }
    }

    func testTheFootballerWhoSaidYesGetsStrengthWithoutHeavyLegs() throws {
        let persona = Self.personas.first { $0.id == "footballer" }!
        let balanced = try XCTUnwrap(PlanSolver.solve(persona.request, catalog: PlanSolverTests.library)
            .first { $0.strategy == .balanced })
        let strength = balanced.plan.week(0).filter(PlanSolverTests.isStrength)
        XCTAssertFalse(strength.isEmpty, "every free day comes before a key day; an upper-body day still fits (S28)")
        XCTAssertFalse(strength.contains(where: PlanSolverTests.loadsLegs))
        XCTAssertFalse(balanced.conflicts.contains { $0.code == .tooLittleTime })
    }

    func testTheCyclistWhoDeclinedStrengthGetsNone() {
        let persona = Self.personas.first { $0.id == "cyclist" }!
        for c in PlanSolver.solve(persona.request, catalog: PlanSolverTests.library) {
            XCTAssertFalse((0..<c.plan.totalWeeks).contains { c.plan.week($0).contains(where: PlanSolverTests.isStrength) },
                           "\(c.strategy)")
        }
    }

    func testAPlanWithoutAnEngineVersionReadsAsTheFirst() throws {
        let persona = Self.personas[0]
        var plan = try XCTUnwrap(PlanSolver.solve(persona.request, catalog: PlanSolverTests.library).first?.plan)
        plan.engine = nil
        let data = try JSONEncoder().encode(plan)
        let decoded = try XCTUnwrap(try? JSONDecoder().decode(StudioPlan.self, from: data))
        XCTAssertNil(decoded.engine)
        XCTAssertEqual(decoded.engineVersion, 1)
    }
}

private extension StudioContent {
    var isFixedOrRest: Bool {
        switch self {
        case .fixed, .rest: return true
        default: return false
        }
    }
}

