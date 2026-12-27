import XCTest
@testable import StrandTraining

/// S1.3: every ride of the library and every kind of run stays inside the limits of its kind.
final class StudioSessionLibraryTests: XCTestCase {

    private let power = AthleteProfile(computedFor: PlanSolverTests.start,
                                       criticalPower: StudioEstimate(value: 250, basis: .personal))
    private let plain = AthleteProfile(computedFor: PlanSolverTests.start)

    private func seconds(_ steps: [StudioStep], where test: (StudioStep) -> Bool = { _ in true }) -> Int {
        steps.flatMap(\.flattened).filter(test).reduce(0) { sum, s in
            switch s.length {
            case .seconds(let x): return sum + x
            case .untilHeartRateBelow(_, let cap): return sum + cap
            default: return sum
            }
        }
    }

    // MARK: Rides

    func testEveryLineOfTheTableIsARide() {
        let lines = [StudioRideTable.adopted, StudioRideTable.own].flatMap { $0.split(separator: "\n") }
        XCTAssertEqual(StudioRides.all.count, lines.count)
        XCTAssertTrue((150...200).contains(StudioRides.all.count), "\(StudioRides.all.count)")
        XCTAssertEqual(Set(StudioRides.all.map(\.id)).count, lines.count, "a source twice")
        XCTAssertEqual(StudioRides.all.filter { !$0.isOwn }.count, 179)
        for kind in StudioRideKind.allCases { XCTAssertGreaterThanOrEqual(StudioRides.byKind[kind]?.count ?? 0, 6, "\(kind)") }
        for r in StudioRides.all {
            guard case .warmup? = r.parts.first, case .cooldown? = r.parts.last else {
                XCTFail("\(r.id): no warm-up or cool-down"); continue
            }
        }
    }

    func testEveryRideKeepsTheLimitsOfItsKind() {
        for r in StudioRides.all {
            guard let limits = r.kind.limits else { XCTAssertTrue(r.work.isEmpty, r.id); continue }
            for b in r.work {
                XCTAssertTrue(limits.share.contains(b.share), "\(r.id): \(b.share) %")
                XCTAssertTrue(limits.blockSeconds.contains(b.seconds), "\(r.id): \(b.seconds) s")
            }
            let total = Double(r.work.reduce(0) { $0 + $1.seconds }) / 60
            XCTAssertTrue(limits.workMinutes.contains(total), "\(r.id): \(total) minutes")
        }
    }

    func testHardRidesRestAndLateEffortsComeLate() {
        for r in StudioRides.all {
            for part in r.parts {
                guard case .blocks(let b, let n) = part, n > 1, b.count == 2 else { continue }
                let work = b.max { $0.share < $1.share }!, rest = b.min { $0.share < $1.share }!
                switch r.kind {
                case .hardRepeats: XCTAssertGreaterThanOrEqual(rest.seconds, work.seconds * 2, r.id)
                case .sprints: XCTAssertGreaterThanOrEqual(rest.seconds, 60, r.id)
                case .longIntervals: XCTAssertGreaterThanOrEqual(Double(rest.seconds), Double(work.seconds) * 0.4, r.id)
                default: break
                }
            }
            guard r.kind == .lateEfforts else { continue }
            var before = 0
            for part in r.parts {
                if case .blocks(let b, _) = part, b.contains(where: { $0.share > 75 }) { break }
                if case .warmup(let s) = part { before += s }
                if case .blocks(let b, let n) = part { before += n * b.reduce(0) { $0 + $1.seconds } }
            }
            XCTAssertGreaterThanOrEqual(before, 50 * 60, r.id)
        }
    }

    func testARideFillsItsDayAndReadsAsItsKind() throws {
        for p in [power, plain] {
            for r in StudioRides.all {
                for extra in [0, 3, 20] {
                    let s = StudioRides.session(r, id: "q", minutes: r.minutes + extra, weekday: .tuesday, profile: p,
                                                serves: [], reasons: [])
                    guard case .endurance(let e) = s.content else { return XCTFail(r.id) }
                    XCTAssertEqual(StudioDuration.minutes(s, profile: p), Double(r.minutes + extra), accuracy: 1, r.id)
                    let ids = e.steps.flatMap { [$0.id] + $0.children.map(\.id) }
                    XCTAssertEqual(Set(ids).count, ids.count, r.id)
                    let hardest = e.flattened.compactMap(\.target?.effort).max()
                    if [.tempo, .sweetSpot, .threshold].contains(r.kind) { XCTAssertEqual(hardest, r.kind.effort, r.id) }
                    if s.effort.isHard { XCTAssertTrue(hardest?.isHard ?? false, r.id) }
                    XCTAssertEqual(StudioRides.kind(of: s), r.kind)
                    XCTAssertFalse(e.steps.contains { $0.role == .strides })
                }
            }
        }
    }

    func testThePlannersRideFitsItsDay() {
        for phase in StudioPhase.Kind.allCases where phase != .race {
            for m in stride(from: 30, through: 180, by: 5) {
                for turn in 0...2 {
                    for nth in 0...1 {
                        let s = SolverContent.endurance(id: "q", kind: .quality, family: .cycling, minutes: m,
                                                        weekday: .tuesday, phase: phase, nth: nth, model: .pyramidal,
                                                        profile: power, serves: [], primaryId: nil,
                                                        setting: SolverContent.Setting(turn: turn))
                        XCTAssertLessThanOrEqual(StudioDuration.minutes(s, profile: power), Double(m) + 0.01, "\(phase) \(m)")
                        XCTAssertGreaterThanOrEqual(StudioDuration.minutes(s, profile: power), Double(m) - 1.01, "\(phase) \(m)")
                    }
                }
            }
        }
    }

    func testTheNextPhaseBringsAnotherRide() {
        func title(_ turn: Int) -> String {
            SolverContent.endurance(id: "q", kind: .quality, family: .cycling, minutes: 75, weekday: .tuesday, phase: .build,
                                    nth: 0, model: .pyramidal, profile: power, serves: [], primaryId: nil,
                                    setting: SolverContent.Setting(turn: turn)).title
        }
        XCTAssertEqual(title(0), "Threshold ride")
        XCTAssertEqual(title(1), "Threshold ride with surges")
    }

    func testTheHeavyGearIsOfferedButNeverPlanned() {
        for phase in StudioPhase.Kind.allCases {
            for model in StudioPeriodization.allCases {
                for nth in 0...1 { for turn in 0...1 {
                    XCTAssertFalse(StudioRides.kinds(phase: phase, nth: nth, turn: turn, model: model, goalMinutes: 300)
                        .contains(.heavyGear))
                } }
            }
        }
        let ride = SolverContent.endurance(id: "q", kind: .quality, family: .cycling, minutes: 75, weekday: .tuesday,
                                           phase: .build, nth: 0, model: .pyramidal, profile: power, serves: ["g"], primaryId: nil)
        let others = StudioRides.alternatives(for: ride, profile: power)
        XCTAssertGreaterThanOrEqual(others.count, 4)
        XCTAssertTrue(others.contains { $0.title == "Heavy gear ride" })
        for o in others {
            XCTAssertEqual(o.id, ride.id); XCTAssertEqual(o.weekday, ride.weekday); XCTAssertEqual(o.serves, ["g"])
            XCTAssertNotEqual(o.content, ride.content)
            XCTAssertLessThanOrEqual(StudioDuration.minutes(o, profile: power), Double(ride.minutes) + 0.01)
        }
    }

    // MARK: Runs

    func testEveryRunFillsItsDayAndKeepsItsVolumeLimit() {
        for kind in StudioRunKind.allCases {
            for m in 25...120 {
                for week in [60.0, 150, 300, 600] {
                    guard let steps = StudioRuns.steps(kind, id: "q", minutes: m, weekMinutes: week, profile: plain) else {
                        XCTAssertLessThan(m, 40, "\(kind) needs no more than 40 minutes")
                        continue
                    }
                    XCTAssertEqual(Double(seconds(steps)) / 60, Double(m), accuracy: 0.6, "\(kind) \(m)")
                    let fast = Double(seconds(steps) { ($0.target?.effort ?? .easy) > .easy }) / 60
                    XCTAssertLessThanOrEqual(fast, kind.most(weekMinutes: week) + 0.01, "\(kind) \(m) \(week)")
                    XCTAssertGreaterThan(fast, 0)
                    if kind == .intervals {
                        XCTAssertLessThanOrEqual(steps.flatMap(\.flattened).filter { $0.role == .work }
                            .map { seconds([$0]) }.max() ?? 0, 5 * 60)
                    }
                }
            }
        }
    }

    func testThresholdWorkStaysNearATenthOfTheWeek() {
        XCTAssertEqual(StudioRunKind.threshold.most(weekMinutes: 300), 30)
        XCTAssertEqual(StudioRunKind.threshold.most(weekMinutes: 60), 12)
        XCTAssertEqual(StudioRunKind.threshold.most(weekMinutes: 900), 40)
    }

    func testARunOnTheTreadmillKeepsItsShape() throws {
        let hills = SolverContent.endurance(id: "q", kind: .quality, family: .running, minutes: 50, weekday: .tuesday,
                                            phase: .build, nth: 1, model: .pyramidal, profile: plain, serves: [], primaryId: nil)
        XCTAssertEqual(hills.title, "Hill run")
        let belt = StudioRuns.onTreadmill(hills)
        XCTAssertEqual(StudioDuration.minutes(belt, profile: plain), StudioDuration.minutes(hills, profile: plain))
        guard case .endurance(let e) = belt.content else { return XCTFail("no steps") }
        XCTAssertEqual(Set(e.flattened.compactMap(\.cue)), [StudioCue.treadmill, StudioCue.treadmillHill])
        XCTAssertEqual(StudioRuns.onTreadmill(belt), belt)
        XCTAssertTrue(StudioRuns.isOnTreadmill(belt))
        XCTAssertFalse(StudioRuns.isOnTreadmill(hills))
        XCTAssertEqual(StudioRuns.outside(belt), hills)
        let ride = StudioRides.session(StudioRides.all[0], id: "r", minutes: 60, weekday: .monday, profile: plain, serves: [], reasons: [])
        XCTAssertEqual(StudioRuns.onTreadmill(ride), ride)
    }

    func testSparedLegsGetNoHills() {
        for turn in 0...1 {
            XCTAssertFalse(StudioRuns.kinds(phase: .build, nth: 1, turn: turn, model: .pyramidal, flat: true).contains(.hills))
        }
        XCTAssertTrue(StudioRuns.kinds(phase: .build, nth: 1, turn: 0, model: .pyramidal, flat: false).contains(.hills))
    }

    func testEveryTitleReadsBack() {
        for family in [PlannedDay.Family.running, .cycling, .walking, .swimming, .rowing] {
            let titles = StudioSessionTitle.allCases.map { $0.english(family) }
            XCTAssertEqual(Set(titles).count, titles.count, "\(family)")
        }
    }
}
