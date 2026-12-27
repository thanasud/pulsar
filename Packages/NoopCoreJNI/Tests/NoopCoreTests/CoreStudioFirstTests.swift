import XCTest
@testable import NoopCore
import StrandCore
import StrandTraining
import WhoopStore

/// Train first, plan afterwards through the bridge the Android pages use: three answers, the workout, the question for
/// the days, the four weeks and what stands after them.
final class CoreStudioFirstTests: XCTestCase {
    private func call(_ op: String, _ args: [String: Any] = [:], _ reader: StoreReader) async throws -> [String: Any] {
        let text = await CoreStudio.run(op, args, reader: reader)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    private func reader() async throws -> StoreReader {
        let r = StoreReader(store: try await WhoopStore.inMemory(), activeDeviceId: "my-whoop", registeredWhoopIds: [])
        try await r.store.upsertTrainingExercises(TrainingStarterCatalog.exercises + BundledExerciseCatalog.exercises, nowTs: 1)
        _ = try await call("studio.load", [:], r)
        return r
    }

    private func active(_ reader: StoreReader) async throws -> StudioPlan? { try await reader.store.activeStudioPlan()?.plan }

    func testFromThreeAnswersToFourWeeks() async throws {
        let r = try await reader()
        let none = try await call("studio.first.state", [:], r)
        XCTAssertEqual(none["standing"] as? String, "none")

        let found = try await call("studio.first.workout", ["wish": "strength", "minutes": 30, "place": "gym"], r)
        let card = try XCTUnwrap(found["card"] as? [String: Any], "\(found)")
        XCTAssertEqual(card["content"] as? String, "strength")
        let before = try await active(r)
        XCTAssertNil(before, "looking at a workout takes up no plan")

        let started = try await call("studio.first.start", ["plan": try XCTUnwrap(found["plan"])], r)
        XCTAssertEqual(started["start"] as? String, "routine")
        let routineId = try XCTUnwrap((started["routineId"] as? String).flatMap(UUID.init(uuidString:)))
        let waiting = try await call("studio.first.state", [:], r)
        XCTAssertEqual(waiting["standing"] as? String, "workout")
        // Starting it again from the card gives the same routine.
        let again = try await call("studio.first.start", [:], r)
        XCTAssertEqual(again["routineId"] as? String, routineId.uuidString)

        // The workout is logged: the days are asked for.
        let first = try await active(r)
        let plan = try XCTUnwrap(first)
        let rows = try await r.store.plannedDays(source: .studio)
        var row = try XCTUnwrap(rows.first { StudioMaterialize.belongs($0, to: plan.id) })
        row.status = .done
        try await r.store.upsertPlannedDays([row])
        let ask = try await call("studio.first.state", [:], r)
        XCTAssertEqual(ask["standing"] as? String, "askDays")
        let days = try XCTUnwrap(ask["suggested"] as? [Int])
        XCTAssertEqual(days.count, 3)

        let made = try await call("studio.first.weeks", ["days": days], r)
        XCTAssertEqual(made["made"] as? Bool, true)
        let next = try await active(r)
        let weeks = try XCTUnwrap(next)
        XCTAssertEqual(weeks.firstSteps?.stage, .weeks)
        XCTAssertEqual(weeks.totalWeeks, 4)
        XCTAssertEqual(weeks.firstSteps?.startedOn, plan.firstSteps?.startedOn)
        let week = try await call("studio.first.state", [:], r)
        XCTAssertEqual(week["standing"] as? String, "week")
        let page = try await call("studio.entry.activeCard", [:], r)
        XCTAssertEqual(page["title"] as? String, StudioFirstText.planWeeks)

        // Going on opens the quick builder on the same goal, days and time.
        let builder = try await call("studio.builder.open", ["quick": true, "afterFirst": true], r)
        XCTAssertEqual(builder["isQuick"] as? Bool, true)
        XCTAssertEqual(builder["canAdvance"] as? Bool, true, "nothing is left to answer")
    }

    /// The plan after the four weeks stands on the weekdays the wearer picked and keeps how they lift.
    func testGoingOnKeepsTheDaysAndTheMachines() async throws {
        let r = try await reader()
        let found = try await call("studio.first.workout", ["wish": "strength", "minutes": 45, "place": "gym"], r)
        _ = try await call("studio.first.start", ["plan": try XCTUnwrap(found["plan"], "\(found)")], r)
        let picked: [TrainingWeekday] = [.tuesday, .thursday, .sunday]
        let made = try await call("studio.first.weeks", ["days": picked.map(\.rawValue)], r)
        XCTAssertEqual(made["made"] as? Bool, true)
        let followed = try await active(r)
        var weeks = try XCTUnwrap(followed)
        XCTAssertEqual(weeks.setup.strength?.style, .machines)
        weeks.setup.avoided = ["left-out"]

        var b = StudioBuilderState(quick: true)
        b.open(experience: .beginner, motivationTags: [], today: "2026-01-05", after: weeks)
        XCTAssertEqual(b.quickDays, 3)
        XCTAssertEqual(b.go(1, profile: AthleteProfile(computedFor: "2026-01-05")), .solveAndReview)
        XCTAssertEqual(b.availability.days.map(\.weekday), picked)
        XCTAssertEqual(b.setup.strength?.style, .machines)
        XCTAssertEqual(b.setup.avoided, ["left-out"])

        // Another place: machines stay behind, the days do not.
        _ = b.go(-1, profile: AthleteProfile(computedFor: "2026-01-05"))
        b.quickPlace = .home
        _ = b.go(1, profile: AthleteProfile(computedFor: "2026-01-05"))
        XCTAssertNil(b.setup.strength)
        XCTAssertEqual(b.availability.days.map(\.weekday), picked)
    }

    /// A try saved after two minutes is no first workout, so the card still offers it: its button must start it again.
    func testABrokenOffTryCanBeStartedAgain() async throws {
        let r = try await reader()
        let found = try await call("studio.first.workout", ["wish": "strength", "minutes": 30, "place": "gym"], r)
        let started = try await call("studio.first.start", ["plan": try XCTUnwrap(found["plan"], "\(found)")], r)
        let routineId = try XCTUnwrap((started["routineId"] as? String).flatMap(UUID.init(uuidString:)))
        let now = Int(Date().timeIntervalSince1970)
        let short = NativeWorkout(id: UUID(), title: "Try", startedAt: now, endedAt: now + 120,
                                  plannedDay: StoreReader.localDayKey(Date()), routineIds: [routineId], exercises: [], tracker: nil)
        try await r.store.completeNativeWorkout(short)
        _ = try await call("studio.load", [:], r)
        let state = try await call("studio.first.state", [:], r)
        XCTAssertEqual(state["standing"] as? String, "workout")
        let again = try await call("studio.first.start", [:], r)
        XCTAssertEqual(again["routineId"] as? String, routineId.uuidString, "\(again)")
    }

    /// Given out yesterday and not done: today it still starts, though yesterday's row stays where it is.
    func testAWorkoutNotDoneStartsTheNextDay() async throws {
        let r = try await reader()
        let found = try await call("studio.first.workout", ["wish": "strength", "minutes": 30, "place": "gym"], r)
        let json = try JSONSerialization.data(withJSONObject: try XCTUnwrap(found["plan"], "\(found)"))
        var plan = try JSONDecoder().decode(StudioPlan.self, from: json)
        let today = StoreReader.localDayKey(Date()), yesterday = StudioDay.add(today, -1)
        plan.startDay = yesterday
        plan.phases[0].template[0].weekday = try XCTUnwrap(StudioDay.weekday(yesterday))
        _ = try await r.store.saveStudioPlan(plan)
        _ = try await StudioPlanSync.activate(store: r.store, planId: plan.id, today: yesterday)
        _ = try await call("studio.load", [:], r)
        let started = try await call("studio.first.start", [:], r)
        XCTAssertEqual(started["start"] as? String, "routine", "\(started)")
        XCTAssertNotNil(started["routineId"])
        let again = try await call("studio.first.start", [:], r)
        XCTAssertEqual(again["routineId"] as? String, started["routineId"] as? String)
    }

    func testTheWayInIsForThoseWhoHardlyTrain() async throws {
        let r = try await reader()
        func newcomer() async throws -> Bool? { try await call("studio.load", [:], r)["newcomer"] as? Bool }
        let now = Int(Date().timeIntervalSince1970)
        func row(_ sport: String, _ ago: Int) -> WorkoutRow {
            WorkoutRow(startTs: now - ago * 86_400, endTs: now - ago * 86_400 + 1_800, sport: sport, source: "manual", durationS: 1_800,
                       energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        }
        try await r.store.upsertWorkouts((1...6).map { row("Walking", $0) } + [row("Running", 2), row("Running", 4)], deviceId: "my-whoop")
        let few = try await newcomer()
        XCTAssertEqual(few, true)
        try await r.store.upsertWorkouts([row("Running", 8)], deviceId: "my-whoop")
        let trains = try await newcomer()
        XCTAssertEqual(trains, false)
    }

    func testAWalkStartsAsAGuidedSessionAndCanBePutAside() async throws {
        let r = try await reader()
        let found = try await call("studio.first.workout", ["wish": "walking", "minutes": 20, "place": "gym"], r)
        let started = try await call("studio.first.start", ["plan": try XCTUnwrap(found["plan"], "\(found)")], r)
        XCTAssertEqual(started["start"] as? String, "guided")
        _ = try await call("studio.first.rest", [:], r)
        let gone = try await active(r)
        XCTAssertNil(gone)
        let state = try await call("studio.first.state", [:], r)
        XCTAssertEqual(state["standing"] as? String, "none")
    }

    func testAFirstWorkoutWhoseWeekWentByIsPutAsideWithoutAWord() async throws {
        let r = try await reader()
        let found = try await call("studio.first.workout", ["wish": "both", "minutes": 45, "place": "home"], r)
        let json = try JSONSerialization.data(withJSONObject: try XCTUnwrap(found["plan"], "\(found)"))
        var plan = try JSONDecoder().decode(StudioPlan.self, from: json)
        plan.startDay = StudioDay.add(plan.startDay, -14)
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan))
        _ = try await call("studio.activate", ["plan": old], r)
        let state = try await call("studio.first.state", [:], r)
        XCTAssertEqual(state["standing"] as? String, "none")
        let gone = try await active(r)
        XCTAssertNil(gone)
    }
}
