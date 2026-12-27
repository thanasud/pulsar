import XCTest
@testable import StrandTraining

final class PlanAdaptationTests: XCTestCase {

    /// Monday 2026-12-14.
    private let monday = "2026-12-14"

    private func run(_ id: String, _ day: TrainingWeekday, _ minutes: Int = 40, effort: StudioEffort = .easy,
                     key: Bool = false) -> StudioSession {
        StudioSession(id: id, family: .running, effort: effort, title: "Run", weekday: day, minutes: minutes, isKey: key,
                      content: .endurance(StudioEndurance(steps: [
                        StudioStep(id: "w", role: .warmup, length: .seconds(600), target: .effort(.recovery)),
                        StudioStep(id: "m", role: .steady, length: .seconds((minutes - 15) * 60), target: .effort(effort)),
                        StudioStep(id: "c", role: .cooldown, length: .seconds(300), target: .effort(.recovery)),
                      ])))
    }

    /// 15 min warm-up, 6 × (3 min hard, 2 min easy), 10 min cool-down: 55 minutes.
    private func intervals(_ id: String, _ day: TrainingWeekday, key: Bool = false) -> StudioSession {
        StudioSession(id: id, family: .running, effort: .hard, title: "Intervals", weekday: day, minutes: 55, isKey: key,
                      content: .endurance(StudioEndurance(steps: [
                        StudioStep(id: "w", role: .warmup, length: .seconds(900), target: .effort(.easy)),
                        StudioStep(id: "g", role: .work, length: .open, children: [
                            StudioStep(id: "h", role: .work, length: .seconds(180), target: .effort(.hard)),
                            StudioStep(id: "r", role: .recover, length: .seconds(120), target: .effort(.recovery)),
                        ], repeats: 6),
                        StudioStep(id: "c", role: .cooldown, length: .seconds(600), target: .effort(.recovery)),
                      ])))
    }

    private func sets(_ n: Int, rir: Double = 2, top: Bool = false) -> [StudioSet] {
        [StudioSet(kind: .warmup, repsMin: 8)] + (0..<n).map { i in
            StudioSet(kind: top && i == 0 ? .top : .working, repsMin: 5, rir: rir)
        }
    }

    /// Squat 4 sets, bench with a top set 3, curl 3, raise 3: 13 sets in 60 minutes.
    private func lift(_ id: String, _ day: TrainingWeekday) -> StudioSession {
        StudioSession(id: id, family: .strength, effort: .hard, title: "Full body", weekday: day, minutes: 60,
                      content: .strength(StudioStrength(exercises: [
                        StudioExercise(id: "sq", exerciseId: "sq", sets: Array(sets(4).dropFirst())),
                        StudioExercise(id: "bp", exerciseId: "bb", sets: Array(sets(3, top: true).dropFirst())),
                        StudioExercise(id: "cu", exerciseId: "curl", sets: Array(sets(3).dropFirst())),
                        StudioExercise(id: "ra", exerciseId: "raise", sets: Array(sets(3).dropFirst())),
                      ])))
    }

    private func plan(_ template: [StudioSession], days: [TrainingWeekday] = TrainingWeekday.allCases,
                      minutes: Int = 60, double: Bool = false, goal: StudioGoal.Kind = .endurance) -> StudioPlan {
        StudioPlan(title: "T", goals: StudioGoalStack([StudioGoal(id: "g", kind: goal)]),
                   availability: StudioAvailability(days: days.map { .init(weekday: $0, minutes: minutes, allowsDouble: double) }),
                   setup: StudioSetup(), startDay: monday,
                   phases: [StudioPhase(kind: .base, weeks: 3, template: template)], createdAt: 0)
    }

    private func steps(_ s: StudioSession) -> [StudioStep] {
        if case .endurance(let e) = s.content { return e.flattened }
        return []
    }

    private func exercises(_ s: StudioSession) -> [StudioExercise] {
        if case .strength(let st) = s.content { return st.exercises }
        return []
    }

    // MARK: Morning

    func testLockerTurnsIntervalsEasyAndShorter() throws {
        let p = plan([intervals("i", .monday), run("e", .wednesday)])
        let offer = try XCTUnwrap(PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: .easy,
                                                              illness: false))
        XCTAssertEqual(offer.kind, .lighterToday)
        XCTAssertEqual(offer.because, ["adviceEasy"])
        let s = try XCTUnwrap(offer.changes[monday]?.first)
        XCTAssertEqual(s.id, "i")
        XCTAssertEqual(s.family, .running)
        XCTAssertEqual(s.effort, .easy)
        XCTAssertEqual(s.minutes, 41)
        XCTAssertTrue(steps(s).allSatisfy { ($0.target?.effort ?? .easy) <= .easy })
        XCTAssertTrue(s.reasons.contains(.recoveryDay))
        // Applying the tapped offer changes Monday of week 0 only.
        let applied = PlanAdaptation.apply(offer, to: p)
        XCTAssertEqual(applied.week(0).first { $0.id == "i" }?.effort, .easy)
        XCTAssertEqual(applied.week(0).first { $0.id == "e" }, p.week(0).first { $0.id == "e" })
        XCTAssertEqual(applied.week(1), p.week(1))
    }

    func testTheLighterStrengthVariantKeepsRepsInReserveAndDropsASet() {
        let l = PlanAdaptation.lighter(lift("l", .monday))
        let ex = exercises(l)
        XCTAssertEqual(ex.map(\.sets.count), [3, 2, 2, 2])
        XCTAssertTrue(ex.flatMap(\.sets).allSatisfy { ($0.rir ?? 0) >= 3 })
        XCTAssertLessThanOrEqual(l.effort, .steady)
        XCTAssertLessThan(l.minutes, 60)
    }

    func testASparedBodyPartLeavesItsExercisesOutOfTheLighterDay() {
        let lib = ["sq": TrainingExercise(id: "sq", title: "Back Squat", mode: .weightReps, equipmentIds: ["barbell"])]
        let l = PlanAdaptation.lighter(lift("l", .monday), spare: [.knee], library: lib)
        XCTAssertFalse(exercises(l).contains { $0.exerciseId == "sq" })
        let p = plan([lift("l", .monday)])
        let offer = PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: .easy,
                                                bodyCareSpared: [.knee], illness: false, library: lib)
        XCTAssertEqual(offer?.because, ["adviceEasy", "bodyCareSpared"])
    }

    func testSignalsFromTheAppOfferALighterDayButNeverSoftenARest() throws {
        let p = plan([intervals("i", .monday), run("e", .wednesday)])
        let offer = try XCTUnwrap(PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: .steady,
                                                              illness: false, signals: [.journalAlcohol]))
        XCTAssertEqual(offer.kind, .lighterToday)
        XCTAssertEqual(offer.because, ["journalAlcohol"])
        let easy = try XCTUnwrap(PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: .easy,
                                                             illness: false, signals: [.cycleSymptoms]))
        XCTAssertEqual(easy.because, ["adviceEasy", "cycleSymptoms"])
        let rest = PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: .rest, illness: false,
                                               signals: [.sleepDebt])
        XCTAssertNotEqual(rest?.kind, .lighterToday, "a rest advice stays a rest advice")
    }

    func testNoOfferWhenTheAdviceIsNormalOrPushAndNothingWasMissed() {
        let p = plan([intervals("i", .monday)])
        for advice in [MorningAdviceLevel.steady, .push] {
            XCTAssertNil(PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: advice, illness: false))
        }
        // Locker on a day that is already easy changes nothing.
        XCTAssertNil(PlanAdaptation.morningOffer(today: monday, plan: plan([run("e", .monday)]), weekIndex: 0,
                                                 advice: .easy, illness: false))
        // A limited lane leaves the other lane alone.
        XCTAssertNil(PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: .easy, illness: false,
                                                 lane: .strength))
        // The mirror enum shares the stance's raw values.
        XCTAssertEqual(MorningAdviceLevel.allCases.map(\.rawValue), ["push", "steady", "easy", "rest"])
    }

    func testSchonenSwapsWithALaterEasyDayOrCompresses() throws {
        let p = plan([intervals("i", .monday), run("e", .wednesday)], days: [.monday, .wednesday, .friday])
        let offer = try XCTUnwrap(PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: .rest,
                                                              illness: false))
        XCTAssertEqual(offer.kind, .swap)
        XCTAssertEqual(offer.changes[monday]?.map(\.id), ["e"])
        XCTAssertEqual(offer.changes["2026-12-16"]?.map(\.id), ["i"])
        XCTAssertEqual(offer.changes["2026-12-16"]?.first?.weekday, .wednesday)

        let alone = plan([intervals("i", .monday)], days: [.monday])
        let c = try XCTUnwrap(PlanAdaptation.morningOffer(today: monday, plan: alone, weekIndex: 0, advice: .rest,
                                                          illness: false))
        XCTAssertEqual(c.kind, .compress)
        XCTAssertEqual(c.because, ["adviceRest", "noSwapDay"])
        XCTAssertLessThan(c.changes[monday]!.first!.minutes, 30)
    }

    func testIllnessOffersTheComebackWeek() throws {
        let p = plan([intervals("i", .monday), intervals("j", .thursday), run("e", .saturday)])
        let offer = try XCTUnwrap(PlanAdaptation.morningOffer(today: monday, plan: p, weekIndex: 0, advice: .push,
                                                              illness: true))
        XCTAssertEqual(offer.kind, .comeback)
        XCTAssertEqual(offer.because, ["illness", "comeback"])
        XCTAssertEqual(offer.changes[monday], [])
        XCTAssertEqual(offer.changes["2026-12-17"]?.first?.effort, .easy)
        // The comeback week is lighter as a whole: the easy run is shorter too.
        XCTAssertEqual(offer.changes["2026-12-19"]?.first?.minutes, 30)
        // A pause shorter than seven days is no comeback.
        XCTAssertNil(PlanAdaptation.comeback(plan: p, weekIndex: 0, today: monday, illness: false, daysSinceLastSession: 6))
        XCTAssertNotNil(PlanAdaptation.comeback(plan: p, weekIndex: 0, today: monday, illness: false, daysSinceLastSession: 7))
    }

    // MARK: Missed

    func testAMissedKeySessionMovesAndAnEasyOneIsDropped() throws {
        let p = plan([intervals("k", .tuesday, key: true), run("e", .wednesday), run("t", .saturday, effort: .threshold)])
        let offer = try XCTUnwrap(PlanAdaptation.replanMissed(plan: p, weekIndex: 0, missed: "k", today: "2026-12-16",
                                                              doneIds: []))
        XCTAssertEqual(offer.kind, .replanMissed)
        XCTAssertEqual(offer.because, ["missedSession", "keyKept", "easyDropped"])
        XCTAssertEqual(offer.changes["2026-12-16"]?.map(\.id), ["k@2026-12-16"])
        XCTAssertEqual(offer.changes["2026-12-15"], [])
        // The threshold run on Saturday stays three days away from the moved key session.
        let applied = PlanAdaptation.apply(offer, to: p)
        XCTAssertEqual(Set(applied.week(0).map(\.id)), ["k@2026-12-16", "t"])
    }

    func testWithMoreRoomTheEasySessionIsShortenedInstead() throws {
        let p = plan([intervals("k", .tuesday, key: true), run("e", .wednesday)], minutes: 90, double: true)
        let offer = try XCTUnwrap(PlanAdaptation.replanMissed(plan: p, weekIndex: 0, missed: "k", today: "2026-12-16",
                                                              doneIds: []))
        XCTAssertEqual(offer.because, ["missedSession", "keyKept", "easyShortened"])
        let wed = offer.changes["2026-12-16"]!
        XCTAssertEqual(wed.map(\.id), ["e", "k@2026-12-16"])
        XCTAssertEqual(wed.reduce(0) { $0 + $1.minutes }, 90)
        XCTAssertGreaterThanOrEqual(wed[0].minutes, 28)
    }

    func testAMissedKeySessionKeepsTheHardDaySpacing() throws {
        // A hard session done Monday and one planned Thursday leave Saturday as the first day two days from both.
        let p = plan([intervals("m", .monday), intervals("k", .tuesday, key: true), intervals("t", .thursday)])
        let offer = try XCTUnwrap(PlanAdaptation.replanMissed(plan: p, weekIndex: 0, missed: "k", today: "2026-12-16",
                                                              doneIds: ["m"]))
        XCTAssertEqual(offer.changes["2026-12-19"]?.map(\.id), ["k@2026-12-19"])
        XCTAssertEqual(offer.because, ["missedSession", "keyKept"])
    }

    // MARK: What was missed

    private func row(_ p: StudioPlan, _ id: String, day: String, status: PlannedDay.Status = .planned) -> PlannedDay {
        PlannedDay(id: StudioMaterialize.rowId(planId: p.id, week: 0, sessionId: id), day: day, source: .studio,
                   intent: .easy, family: .running, title: "", status: status, createdAt: 0, updatedAt: 0)
    }

    func testTheNewestOpenSessionIsAskedAboutAndAKeyOneFirst() {
        let p = plan([intervals("k", .monday, key: true), run("e", .tuesday), run("f", .wednesday)])
        func missed(_ rows: [PlannedDay], today: String = "2026-12-17", trained: Set<String> = []) -> String? {
            PlanAdaptation.missedSession(rows: rows, plan: p, today: today, trainedDays: trained)?.sessionId
        }
        let k = row(p, "k", day: "2026-12-14"), e = row(p, "e", day: "2026-12-15"), f = row(p, "f", day: "2026-12-16")
        XCTAssertEqual(missed([k, e, f]), "k")
        XCTAssertEqual(missed([e, f]), "f")
        XCTAssertEqual(missed([k, e, f], trained: ["2026-12-14"]), "f", "the wearer trained that day")
        XCTAssertEqual(missed([k], today: "2026-12-18"), nil, "older than the window")
        XCTAssertNil(missed([row(p, "k", day: "2026-12-14", status: .done), row(p, "e", day: "2026-12-15", status: .skipped)]))
        XCTAssertNil(missed([k], today: "2026-12-14"), "today is still open")
    }

    /// Three chosen days, each with its session: the one missed yesterday is offered for today, though the plan has no
    /// time on Thursdays, and taking it survives the check of the plan.
    func testAMissedSessionIsOfferedTodayWhenThePlansDaysAreFull() throws {
        let p = plan([lift("a", .monday), lift("b", .wednesday), run("w", .saturday)], days: [.monday, .wednesday, .saturday])
        let offer = try XCTUnwrap(PlanAdaptation.replanMissed(plan: p, weekIndex: 0, missed: "b", today: "2026-12-17", doneIds: ["a"]))
        XCTAssertEqual(offer.values["to"], "2026-12-17")
        let after = PlanValidator.validate(PlanAdaptation.apply(offer, to: p), context: .init(catalogue: PlanSolverTests.library, today: "2026-12-17")).plan
        let today = after.datedWeek(0).filter { $0.day == "2026-12-17" }.map(\.session)
        XCTAssertEqual(today.map(\.id), ["b@2026-12-17"])
        XCTAssertEqual(today.map(\.minutes), [60])
        // Monday's session is not put right before Wednesday's: hard work keeps its distance.
        XCTAssertNil(PlanAdaptation.replanMissed(plan: p, weekIndex: 0, missed: "a", today: "2026-12-15", doneIds: []))
    }

    /// A race happens once and a fixed date belongs to others: neither is offered for another day.
    func testARaceAndAFixedDateAreNotMadeUp() throws {
        var race = intervals("r", .monday, key: true)
        race.reasons.append(.raceDay)
        var match = run("m", .tuesday)
        match.content = .fixed
        let p = plan([race, match, run("e", .wednesday)])
        let rows = [row(p, "r", day: "2026-12-14"), row(p, "m", day: "2026-12-15")]
        XCTAssertNil(PlanAdaptation.missedSession(rows: rows, plan: p, today: "2026-12-17", trainedDays: []))
        for id in ["r", "m"] {
            XCTAssertNil(PlanAdaptation.replanMissed(plan: p, weekIndex: 0, missed: id, today: "2026-12-17", doneIds: []), id)
        }
    }

    func testAnAnsweredOfferKeepsItsNameTheNextDay() throws {
        let p = plan([intervals("k", .tuesday, key: true)])
        let one = try XCTUnwrap(PlanAdaptation.replanMissed(plan: p, weekIndex: 0, missed: "k", today: "2026-12-16", doneIds: []))
        let two = try XCTUnwrap(PlanAdaptation.replanMissed(plan: p, weekIndex: 0, missed: "k", today: "2026-12-17", doneIds: []))
        XCTAssertEqual(one.id, two.id)
        XCTAssertEqual(one.values, ["session": "k@2026-12-16", "from": "2026-12-15", "to": "2026-12-16"])
    }

    // MARK: Variants

    func testCompressKeepsTheMainStimulus() {
        let c = PlanAdaptation.compress(intervals("i", .monday), toMinutes: 35)
        guard case .endurance(let e) = c.content else { return XCTFail() }
        let group = e.steps.first { $0.isGroup }!
        XCTAssertEqual(group.repeats, 5)
        XCTAssertEqual(group.children.first?.target, .effort(.hard))
        XCTAssertEqual(e.steps.first?.length, .seconds(300))
        XCTAssertLessThanOrEqual(c.minutes, 35)
        // The minimum keeps a third of the repeats at full intensity.
        let floor = PlanAdaptation.compress(intervals("i", .monday), toMinutes: 0)
        guard case .endurance(let f) = floor.content else { return XCTFail() }
        XCTAssertEqual(f.steps.first { $0.isGroup }?.repeats, 2)
        XCTAssertEqual(floor.minutes, 18)

        let s = PlanAdaptation.compress(lift("l", .monday), toMinutes: 40)
        XCTAssertEqual(exercises(s).map(\.exerciseId), ["sq", "bb"])
        XCTAssertEqual(exercises(s).map(\.sets.count), [4, 3])
        XCTAssertEqual(PlanAdaptation.compress(lift("l", .monday), toMinutes: 0), s)
    }

    func testPlanBKeepsKeySessionsAndTheHealthFloor() {
        let week = [lift("s1", .monday), intervals("k1", .tuesday, key: true), run("e", .thursday),
                    lift("s2", .friday), run("k2", .saturday, 90, key: true)]
        let b = PlanAdaptation.planB(week: week)
        XCTAssertEqual(b.map(\.id), ["k1", "k2"])
        XCTAssertTrue(zip(b, [week[1], week[4]]).allSatisfy { $0.minutes < $1.minutes })

        let health = PlanAdaptation.planB(week: week, healthFloor: true)
        XCTAssertGreaterThanOrEqual(PlanAdaptation.whoMinutes(health), 150)
        XCTAssertEqual(Set(health.filter { $0.family == .strength }.map(\.weekday)).count, 2)
        XCTAssertLessThan(health.reduce(0) { $0 + $1.minutes }, week.reduce(0) { $0 + $1.minutes })
    }

    // MARK: Weekly and travel

    func testWeeklyOffersComeFromTheChecks() {
        let p = plan([intervals("k", .tuesday, key: true), run("e", .thursday)])
        let lighter = LighterWeekOffer.Offer(lifts: ["sq"], throughDay: "2026-12-18")
        let review = WeekReview.make(done: 0, planned: 2, intent: nil, today: "2026-12-20")
        let offers = PlanAdaptation.weeklyOffer(plan: p, weekIndex: 1, review: review, lighterWeek: lighter)
        XCTAssertEqual(offers.map(\.kind), [.lighterWeek, .nextWeek])
        XCTAssertEqual(offers[0].because, ["lighterWeekSignal"])
        XCTAssertLessThan(offers[0].changes["2026-12-22"]!.first!.minutes, 55)
        XCTAssertEqual(offers[1].because, ["fitToWeek"])
        XCTAssertEqual(offers[1].changes.values.flatMap { $0 }.map(\.id), ["k"])
        XCTAssertTrue(offers.allSatisfy { !$0.because.contains { $0.lowercased().contains("miss") } })
        XCTAssertTrue(PlanAdaptation.weeklyOffer(plan: p, weekIndex: 1).isEmpty)
    }

    func testTravelSwapsExercisesToTheEquipmentAtHand() throws {
        let bench = TrainingExercise(id: "bb", title: "Barbell Bench Press", mode: .weightReps, equipmentIds: ["barbell"])
        let db = TrainingExercise(id: "db", title: "Dumbbell Bench Press", mode: .weightReps, equipmentIds: ["dumbbell"])
        var s = lift("l", .monday)
        s.content = .strength(StudioStrength(exercises: [
            StudioExercise(id: "x", exerciseId: "bb", sets: [StudioSet(repsMin: 8, weightKg: 80)])]))
        let swapped = PlanAdaptation.travel(week: [s], equipment: ["dumbbell"], library: [bench, db])
        XCTAssertEqual(exercises(swapped[0]).map(\.exerciseId), ["db"])
        XCTAssertNil(exercises(swapped[0]).first?.sets.first?.weightKg)
        XCTAssertEqual(PlanAdaptation.travel(week: [s], equipment: [], library: [bench, db]), [s])

        let offer = try XCTUnwrap(PlanAdaptation.travel(plan: plan([s]), weekIndex: 0, today: monday,
                                                        equipment: ["dumbbell"], library: [bench, db]))
        XCTAssertEqual(offer.kind, .travel)
        XCTAssertEqual(offer.because, ["travel", "equipmentSwapped"])
    }
}
