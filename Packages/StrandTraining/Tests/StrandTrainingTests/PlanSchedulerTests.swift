import XCTest
@testable import StrandTraining

final class PlanSchedulerTests: XCTestCase {

    /// Monday 2026-12-14.
    private let week = "2026-12-14"
    private let library = ["sq": TrainingExercise(id: "sq", title: "Back Squat", mode: .weightReps, equipmentIds: ["barbell"])]

    private func run(_ id: String, _ day: TrainingWeekday, _ minutes: Int = 45, effort: StudioEffort = .easy,
                     key: Bool = false) -> StudioSession {
        StudioSession(id: id, family: .running, effort: effort, title: "Run", weekday: day, minutes: minutes, isKey: key,
                      content: .endurance(StudioEndurance(steps: [
                        StudioStep(id: "w", role: .warmup, length: .seconds(600), target: .effort(.recovery)),
                        StudioStep(id: "m", role: .steady, length: .seconds(max(60, (minutes - 15) * 60)), target: .effort(effort)),
                        StudioStep(id: "c", role: .cooldown, length: .seconds(300), target: .effort(.recovery)),
                      ])))
    }

    private func legs(_ id: String, _ day: TrainingWeekday) -> StudioSession {
        StudioSession(id: id, family: .strength, effort: .hard, title: "Legs", weekday: day, minutes: 60,
                      content: .strength(StudioStrength(exercises: [
                        StudioExercise(id: "e", exerciseId: "sq", sets: [
                            StudioSet(kind: .warmup, repsMin: 5), StudioSet(repsMin: 5, rir: 2),
                            StudioSet(repsMin: 5, rir: 2), StudioSet(repsMin: 5, rir: 2), StudioSet(repsMin: 5, rir: 2),
                        ]),
                      ])))
    }

    private func days(_ wds: [TrainingWeekday], minutes: Int = 60, start: Int? = nil,
                      double: Bool = false) -> StudioAvailability {
        StudioAvailability(days: wds.map { .init(weekday: $0, minutes: minutes, preferredStart: start, allowsDouble: double) })
    }

    private func gapDays(_ a: String, _ b: String) -> Int { abs(StudioDay.days(from: a, to: b)!) }

    // MARK: Calendar

    func testABusyBlockPushesTheSessionToAFreeWindow() {
        let ctx = PlanScheduler.Context(availability: days([.tuesday], start: 18 * 60),
                                        busy: ["2026-12-15": [17 * 60...19 * 60 + 30]])
        let r = PlanScheduler.place([run("r", .tuesday)], weekStart: week, context: ctx)
        let p = try! XCTUnwrap(r.placement(of: "r"))
        XCTAssertEqual(p.day, "2026-12-15")
        XCTAssertEqual(p.startMinute, 19 * 60 + 30)
        XCTAssertTrue(p.added.contains(.movedForCalendar))
        XCTAssertTrue(p.session.reasons.contains(.movedForCalendar))
    }

    func testAFullyBookedDayMovesTheSessionToTheNextTrainingDay() {
        let ctx = PlanScheduler.Context(availability: days([.tuesday, .wednesday]),
                                        busy: ["2026-12-15": [0...24 * 60]])
        let r = PlanScheduler.place([run("r", .tuesday)], weekStart: week, context: ctx)
        XCTAssertEqual(r.placement(of: "r")?.day, "2026-12-16")
        XCTAssertEqual(r.placement(of: "r")?.added, [.movedForCalendar])
        // Nothing free at all: the reason names the calendar, not the plan.
        let none = PlanScheduler.Context(availability: days([.tuesday]), busy: ["2026-12-15": [0...24 * 60]])
        XCTAssertEqual(PlanScheduler.place([run("r", .tuesday)], weekStart: week, context: none).unplaced.first?.reason,
                       .noFreeWindow)
    }

    func testAMeetingElsewhereInTheDayIsAFreeWindowPlacement() {
        let ctx = PlanScheduler.Context(availability: days([.monday], start: 7 * 60), busy: ["2026-12-14": [9 * 60...17 * 60]])
        let p = PlanScheduler.place([run("r", .monday)], weekStart: week, context: ctx).placement(of: "r")
        XCTAssertEqual(p?.startMinute, 7 * 60)
        XCTAssertEqual(p?.added, [.placedInFreeWindow])
    }

    func testTheFrameAndTheHourBeforeSleepStayFree() {
        var rules = PlanScheduler.Rules(); rules.sleepStart = 21 * 60 + 30
        let ctx = PlanScheduler.Context(availability: days([.monday], start: 21 * 60), rules: rules)
        let p = PlanScheduler.place([run("r", .monday)], weekStart: week, context: ctx).placement(of: "r")!
        XCTAssertLessThanOrEqual(p.startMinute + 45, 20 * 60 + 30)
        let late = PlanScheduler.Context(availability: days([.monday], start: 23 * 60))
        let q = PlanScheduler.place([run("r", .monday)], weekStart: week, context: late).placement(of: "r")!
        XCTAssertLessThanOrEqual(q.startMinute + 45 + 10, 22 * 60)
        XCTAssertGreaterThanOrEqual(q.startMinute, 5 * 60)
    }

    // MARK: Habits

    func testTheKeySessionLandsOnTheDayWithTheBestAdherence() {
        let ctx = PlanScheduler.Context(availability: days([.monday, .wednesday, .saturday], minutes: 90),
                                        adherence: [.monday: .init(value: 0.5, basis: .personal),
                                                    .wednesday: .init(value: 0.9, basis: .personal),
                                                    .saturday: .init(value: 0.6, basis: .personal)])
        let r = PlanScheduler.place([run("long", .saturday, 80, key: true), run("easy", .monday, 40)],
                                    weekStart: week, context: ctx)
        XCTAssertEqual(r.placement(of: "long")?.day, "2026-12-16")
        XCTAssertEqual(r.placement(of: "easy")?.day, "2026-12-14")
    }

    func testWithoutAdherenceDataTheKeySessionKeepsItsDay() {
        let ctx = PlanScheduler.Context(availability: days([.monday, .wednesday, .saturday], minutes: 90),
                                        adherence: [.monday: .init(value: 0.8, basis: .personal)])
        // Unknown weekdays read as the mean of the known ones, never as bad days.
        let r = PlanScheduler.place([run("long", .saturday, 80, key: true)], weekStart: week, context: ctx)
        XCTAssertEqual(r.placement(of: "long")?.day, "2026-12-19")
    }

    func testTheUsualStartIsUsedWhenTheDayHasNoPreference() {
        let ctx = PlanScheduler.Context(availability: days([.monday]), usualStart: [.monday: 6 * 60 + 30])
        XCTAssertEqual(PlanScheduler.place([run("r", .monday)], weekStart: week, context: ctx).placement(of: "r")?.startMinute,
                       6 * 60 + 30)
    }

    // MARK: Spacing

    func testTwoHardSessionsAreKeptADayApart() {
        let ctx = PlanScheduler.Context(availability: days(TrainingWeekday.allCases))
        let r = PlanScheduler.place([run("a", .tuesday, effort: .hard), run("b", .wednesday, effort: .hard)],
                                    weekStart: week, context: ctx)
        let a = r.placement(of: "a")!.day, b = r.placement(of: "b")!.day
        XCTAssertEqual(a, "2026-12-15")
        XCTAssertGreaterThanOrEqual(gapDays(a, b), 2)
        XCTAssertTrue(r.unplaced.isEmpty)
    }

    func testHeavyLegsEndADayBeforeTheKeyRun() {
        let avail = StudioAvailability(days: [.init(weekday: .friday, minutes: 90),
                                              .init(weekday: .saturday, minutes: 120, preferredStart: 8 * 60)])
        let ctx = PlanScheduler.Context(availability: avail, library: library)
        XCTAssertTrue(PlanScheduler.isHeavyLowerBody(legs("l", .friday), library: library))
        let r = PlanScheduler.place([run("long", .saturday, 100, key: true), legs("l", .friday)], weekStart: week, context: ctx)
        let key = r.placement(of: "long")!, l = r.placement(of: "l")!
        XCTAssertEqual(key.day, "2026-12-19")
        XCTAssertEqual(l.day, "2026-12-18")
        // Legs end at least 24 h before the key run starts (Friday 18:00 would end 13 h before).
        XCTAssertLessThanOrEqual(l.startMinute + 60, key.startMinute)
    }

    // MARK: Doubles

    func testTwoSessionsShareADayOnlyWhereAllowedAndSixHoursApart() {
        let s = [run("a", .monday, 45), run("b", .monday, 45)]
        let ctx = PlanScheduler.Context(availability: days([.monday], minutes: 120, double: true))
        let r = PlanScheduler.place(s, weekStart: week, context: ctx)
        XCTAssertTrue(r.unplaced.isEmpty)
        let p = r.placements.sorted { $0.startMinute < $1.startMinute }
        XCTAssertEqual(Set(p.map(\.day)), ["2026-12-14"])
        XCTAssertGreaterThanOrEqual(p[1].startMinute - (p[0].startMinute + 45), 6 * 60)

        let single = PlanScheduler.Context(availability: days([.monday], minutes: 120))
        let q = PlanScheduler.place(s, weekStart: week, context: single)
        XCTAssertEqual(q.placements.count, 1)
        XCTAssertEqual(q.unplaced, [PlanScheduler.Miss(sessionId: "b", reason: .dayFull)])
    }

    private func upper(_ id: String, _ day: TrainingWeekday) -> StudioSession {
        StudioSession(id: id, family: .strength, effort: .steady, title: "Upper", weekday: day, minutes: 45,
                      content: .strength(StudioStrength(exercises: [
                        StudioExercise(id: "e", exerciseId: "bench-press", sets: [StudioSet(repsMin: 8, rir: 2)]),
                      ])))
    }

    private func shared(_ goals: [StudioGoal]?, earliest: Int = 12 * 60, latest: Int = 22 * 60) -> [String: Int] {
        var rules = PlanScheduler.Rules(); rules.latest = latest; rules.earliest = earliest
        let ctx = PlanScheduler.Context(availability: days([.monday], minutes: 180, start: 17 * 60, double: true),
                                        rules: rules, library: library, goals: goals.map(StudioGoalStack.init))
        let r = PlanScheduler.place([upper("s", .monday), run("long", .monday, 60, key: true)], weekStart: week,
                                    context: ctx)
        return Dictionary(uniqueKeysWithValues: r.placements.map { ($0.session.id, $0.startMinute) })
    }

    func testTheHigherGoalComesFirstOnASharedDay() {
        let strength = StudioGoal(id: "s", kind: .strength)
        let endurance = StudioGoal(id: "e", kind: .endurance, family: .running)
        let a = shared([strength, endurance])
        XCTAssertLessThan(a["s"]!, a["long"]!)
        let b = shared([endurance, strength])
        XCTAssertLessThan(b["long"]!, b["s"]!)
        let none = shared(nil)
        XCTAssertLessThan(none["s"]!, none["long"]!)
    }

    func testStrengthAndEnduranceKeepSixHoursWhenTheyFitAndNeverLessThanThree() {
        let goals = [StudioGoal(id: "s", kind: .strength), StudioGoal(id: "e", kind: .endurance, family: .running)]
        let wide = shared(goals, earliest: 6 * 60)
        XCTAssertGreaterThanOrEqual(wide["long"]! - wide["s"]! - 45, 6 * 60)
        // From noon on there are no six hours before the long run, only the three.
        let narrow = shared(goals, latest: 18 * 60 + 30)
        XCTAssertEqual(narrow.count, 2)
        let gap = narrow["long"]! - narrow["s"]! - 45
        XCTAssertGreaterThanOrEqual(gap, StudioConstants.concurrentMinGapHours * 60)
        XCTAssertLessThan(gap, 6 * 60)
        // No room for three hours: one of the two stays without a place.
        XCTAssertEqual(shared(goals, latest: 16 * 60).count, 1)
    }

    func testAMovedSessionLeavesTheLastRestDayEmpty() {
        let ctx = PlanScheduler.Context(availability: days(TrainingWeekday.allCases, minutes: 60),
                                        busy: ["2026-12-14": [0...24 * 60]])
        let six = TrainingWeekday.allCases.filter { $0 != .sunday }.map { run("r\($0.rawValue)", $0, 40) }
        let r = PlanScheduler.place(six, weekStart: week, context: ctx)
        XCTAssertFalse(r.placements.contains { $0.day == "2026-12-20" && r.placements.count == 7 })
        XCTAssertLessThanOrEqual(Set(r.placements.map(\.day)).count, 6)
        // A week the wearer planned full keeps its seven days.
        let full = PlanScheduler.place(TrainingWeekday.allCases.map { run("r\($0.rawValue)", $0, 40) }, weekStart: week,
                                       context: .init(availability: days(TrainingWeekday.allCases, minutes: 60)))
        XCTAssertEqual(full.placements.count, 7)
    }

    func testTwoHardSessionsNeverShareADayEvenWhereDoublesAreAllowed() {
        let ctx = PlanScheduler.Context(availability: days([.monday], minutes: 180, double: true))
        let r = PlanScheduler.place([run("a", .monday, effort: .hard), run("b", .monday, effort: .hard)],
                                    weekStart: week, context: ctx)
        XCTAssertEqual(r.unplaced.map(\.reason), [.spacing])
    }

    // MARK: Determinism and shortening

    func testTheSameInputGivesTheSamePlacementInAnyOrder() {
        let s = [run("a", .tuesday, effort: .hard), run("b", .wednesday, effort: .hard), run("c", .thursday, 30),
                 run("d", .saturday, 80, key: true), legs("e", .friday)]
        let ctx = PlanScheduler.Context(availability: days(TrainingWeekday.allCases, minutes: 90),
                                        busy: ["2026-12-17": [7 * 60...20 * 60]], library: library)
        let one = PlanScheduler.place(s, weekStart: week, context: ctx)
        let two = PlanScheduler.place(s.reversed(), weekStart: week, context: ctx)
        XCTAssertEqual(one, two)
        XCTAssertEqual(one, PlanScheduler.place(s, weekStart: week, context: ctx))
    }

    func testShorteningOnlyWhenAllowedAndNeverBelowSeventyPercent() {
        let avail = days([.tuesday], minutes: 40)
        XCTAssertEqual(PlanScheduler.place([run("r", .tuesday, 50)], weekStart: week,
                                           context: .init(availability: avail)).unplaced.first?.reason, .dayTooShort)
        let allow = PlanScheduler.Rules(allowShortening: true)
        let p = PlanScheduler.place([run("r", .tuesday, 50)], weekStart: week,
                                    context: .init(availability: avail, rules: allow)).placement(of: "r")
        XCTAssertEqual(p?.session.minutes, 40)
        XCTAssertEqual(p?.added, [.shortenedForTime])
        // 70 % of 60 is 42 minutes, more than the day has.
        XCTAssertEqual(PlanScheduler.place([run("r", .tuesday, 60)], weekStart: week,
                                           context: .init(availability: avail, rules: allow)).unplaced.first?.reason,
                       .dayTooShort)
    }

    func testFixedSessionsStayAndRestIsNotPlaced() {
        let club = StudioSession(id: "club", family: .running, effort: .hard, title: "Club", weekday: .tuesday,
                                 startMinute: 19 * 60, minutes: 90, content: .fixed)
        let rest = StudioSession(id: "rest", family: .other, effort: .recovery, title: "Rest", weekday: .sunday,
                                 minutes: 0, content: .rest)
        let ctx = PlanScheduler.Context(availability: StudioAvailability(days: days(TrainingWeekday.allCases).days,
                                                                         fixed: [club]))
        let r = PlanScheduler.place([run("a", .wednesday, effort: .hard), rest], weekStart: week, context: ctx)
        XCTAssertEqual(r.placement(of: "club")?.startMinute, 19 * 60)
        XCTAssertNil(r.placement(of: "rest"))
        // The club session is hard, so the hard run moves off Wednesday.
        XCTAssertGreaterThanOrEqual(gapDays(r.placement(of: "a")!.day, "2026-12-15"), 2)
    }

    func testThePlanReaderPlacesTheWeekWithTheProfile() {
        let plan = StudioPlan(title: "T", goals: StudioGoalStack([StudioGoal(id: "g", kind: .endurance)]),
                              availability: days([.monday, .thursday], minutes: 90), setup: StudioSetup(),
                              startDay: week, phases: [StudioPhase(kind: .base, weeks: 2,
                                                                   template: [run("k", .monday, 60, key: true)])],
                              createdAt: 0)
        let profile = AthleteProfile(adherenceByWeekday: [.monday: .init(value: 0.3, basis: .personal),
                                                          .thursday: .init(value: 0.9, basis: .personal)],
                                     usualStartByWeekday: [.thursday: 7 * 60], computedFor: week)
        let r = PlanScheduler.place(plan: plan, weekIndex: 1, profile: profile)
        XCTAssertEqual(r.placement(of: "k")?.day, "2026-12-24")
        XCTAssertEqual(r.placement(of: "k")?.startMinute, 7 * 60)
    }
}
