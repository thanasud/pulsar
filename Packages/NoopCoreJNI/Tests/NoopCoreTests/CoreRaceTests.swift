import Foundation
import StrandCore
import StrandTraining
import WhoopStore
import XCTest
@testable import NoopCore

/// The race page and its setup as Android calls them (`studio.race.*`).
@MainActor
final class CoreRaceTests: XCTestCase {

    private func reader() async throws -> StoreReader {
        StoreReader(store: try await WhoopStore.inMemory(), activeDeviceId: "race-\(UUID().uuidString)", registeredWhoopIds: [])
    }

    private func run(_ op: String, _ args: [String: Any], _ reader: StoreReader) async throws -> [String: Any] {
        var all = args
        all["age"] = 40
        let text = await CoreStudio.run(op, all, reader: reader)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    private func plan(_ family: PlannedDay.Family = .running, race: RaceSetup? = nil) -> StudioPlan {
        let today = StoreReader.localDayKey(Date())
        let goal = StudioGoal(id: "r", kind: .race, dueDay: StudioDay.add(today, 30), family: family, distanceM: 10_000, race: race)
        return StudioPlan(id: "p", title: "", goals: StudioGoalStack([goal]), availability: StudioAvailability(days: []),
                          setup: StudioSetup(), startDay: today, phases: [], createdAt: 1, updatedAt: 1)
    }

    private func wire(_ plan: StudioPlan) throws -> Any { try XCTUnwrap(CoreStudio.encode(plan)) }

    private func cards(_ out: [String: Any]) throws -> [String] {
        let page = try XCTUnwrap(out["page"] as? [String: Any])
        return try XCTUnwrap(page["cards"] as? [[String: Any]]).compactMap { $0["kind"] as? String }
    }

    func testWithoutASpeedThePageSaysWhatIsMissing() async throws {
        let out = try await run("studio.race.page", ["plan": try wire(plan())], try await reader())
        XCTAssertEqual(try cards(out).first, "missing")
    }

    func testAnAnsweredSetupIsStoredAndGivesTheWholePage() async throws {
        let reader = try await reader()
        let open = try await run("studio.race.open", ["plan": try wire(plan()), "goalId": "r", "step": 2], reader)
        let id = try XCTUnwrap(open["id"] as? String)
        _ = try await run("studio.race.set", ["id": id, "field": "known", "value": "true"], reader)
        let form = try await run("studio.race.set", ["id": id, "field": "knownMinutes", "value": "50"], reader)
        let preview = try XCTUnwrap((form["form"] as? [String: Any])?["preview"] as? [String: Any])
        XCTAssertNotEqual(preview["value"] as? String, "–")
        let saved = try await run("studio.race.save", ["id": id], reader)
        let stored = try XCTUnwrap(CoreStudio.decode(StudioPlan.self, saved["plan"]))
        XCTAssertEqual(stored.goals.goals.first?.race?.known?.seconds, 3_000)
        let page = try await run("studio.race.page", ["plan": try wire(stored)], reader)
        let kinds = try cards(page)
        XCTAssertEqual(Array(kinds.prefix(3)), ["time", "weather", "course"])
        for k in ["pacing", "food", "radar", "sheet", "week", "day", "recovery", "shoes"] { XCTAssertTrue(kinds.contains(k), k) }
    }

    func testWeatherIsOnlyDueAfterAYes() async throws {
        let reader = try await reader()
        var race = RaceSetup()
        race.setPlace(lat: 48.1371, lon: 11.5754)
        _ = try await reader.store.saveStudioPlan(plan(race: race), status: .active)
        _ = try await run("studio.load", [:], reader)
        let before = try await run("studio.race.weatherDue", [:], reader)
        XCTAssertEqual((before["jobs"] as? [Any])?.count, 0)
        _ = try await run("studio.race.weatherConsent", ["on": true], reader)
        let after = try await run("studio.race.weatherDue", [:], reader)
        let urls = try XCTUnwrap((after["jobs"] as? [[String: Any]])?.first?["urls"] as? [String])
        XCTAssertTrue(urls.allSatisfy { $0.contains("open-meteo.com") && !$0.contains("48.13") }, "the place is rounded")
    }

    /// The race page of its own opens on the plan's race, until a month after it, and on none without a race.
    func testTheLoadNamesTheRaceForItsOwnPage() async throws {
        let reader = try await reader()
        let none = try await run("studio.load", [:], reader)
        XCTAssertNil(none["race"] as? String)
        var stored = plan()
        _ = try await reader.store.saveStudioPlan(stored, status: .active)
        let coming = try await run("studio.load", [:], reader)
        XCTAssertEqual(coming["race"] as? String, "r")
        var old = stored.goals.goals[0]
        old.dueDay = StudioDay.add(StoreReader.localDayKey(Date()), -31)
        stored.goals = StudioGoalStack([old])
        _ = try await reader.store.saveStudioPlan(stored, status: .active)
        let past = try await run("studio.load", [:], reader)
        XCTAssertNil(past["race"] as? String)
    }

    func testPlanARaceOpensTheBuilderWithARace() async throws {
        let page = try await run("studio.builder.open", ["fromRace": true], try await reader())
        let state = try XCTUnwrap(CoreStudioBuilder.builders[try XCTUnwrap(page["id"] as? String)])
        XCTAssertEqual(state.goals.goals.map(\.kind), [.race])
        XCTAssertEqual(state.goals.goals.first?.id, StudioBuilderState.raceGoalId)
        XCTAssertEqual(state.card, .goals)
    }

    func testABuilderRaceKeepsItsAnswersWithoutAStoredPlan() async throws {
        let reader = try await reader()
        let page = try await run("studio.builder.open", [:], reader)
        let builder = try XCTUnwrap(page["id"] as? String)
        CoreStudioBuilder.builders[builder]?.goals = plan().goals
        let open = try await run("studio.race.open", ["builder": builder, "goalId": "r"], reader)
        let id = try XCTUnwrap(open["id"] as? String)
        _ = try await run("studio.race.set", ["id": id, "field": "distance", "value": "21097.5"], reader)
        let back = try await run("studio.race.save", ["id": id], reader)
        XCTAssertNotNil(back["preview"] as? [String: Any])
        XCTAssertEqual(CoreStudioBuilder.builders[builder]?.goals.goals.first?.distanceM, 21_097.5)
    }

    /// The demo person's race over a demo account written three weeks ago, as an older simulator holds it: its workouts have
    /// no heart rate, so the cardio record is the empty days since. The page said "you would start tired" from that.
    func testTheDemoRaceIsNotCalledTiredFromAnEmptyRecord() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: DemoDataset.deviceId, registeredWhoopIds: [DemoDataset.deviceId])
        try await DemoDataset.seed(store: store, today: Date().addingTimeInterval(-20 * 86_400))
        _ = try await run("studio.load", [:], reader)
        _ = try await run("studio.race.demo", [:], reader)
        let (studio, _) = await CoreStudio.studio(reader: reader, args: ["age": 40])
        let plan = try XCTUnwrap(studio.active)
        let day = try XCTUnwrap(plan.goals.goals.first?.dueDay)
        let forecast = PlanSimulation.run(plan: plan, profile: studio.profile, history: studio.history, from: studio.today)
        XCTAssertTrue(forecast.days.contains { $0.day == day && $0.fatigue > 0 }, "the plan itself has load")
        XCTAssertNotEqual(RaceDayForm.read(forecast, raceDay: day, today: studio.today)?.freshness, .tired)
    }

    func testShoesAreAddedAndPutAway() async throws {
        let reader = try await reader()
        let added = try await run("studio.race.shoesSet", ["field": "add", "value": ""], reader)
        let id = try XCTUnwrap(added["open"] as? String)
        let named = try await run("studio.race.shoesSet", ["field": "name.\(id)", "value": "Blue ones", "open": id], reader)
        XCTAssertTrue("\(named)".contains("Blue ones"))
        _ = try await run("studio.race.shoesSet", ["field": "retire.\(id)", "value": "", "open": id], reader)
        let shoes = await RaceLibrary.shoes(reader.store)
        XCTAssertEqual(shoes.map(\.retired), [true])
    }

    // MARK: Triathlon and duathlon

    private func several(_ f: StudioMultisport.Format, race: RaceSetup? = nil) -> StudioPlan {
        var p = plan()
        p.goals = StudioGoalStack([StudioGoal(id: "r", kind: .race, dueDay: StudioDay.add(StoreReader.localDayKey(Date()), 30),
                                              targetTimeS: 9_600, multisport: StudioMultisport(format: f), race: race)])
        return p
    }

    private func page(_ f: StudioMultisport.Format, answered: Bool, days: Int = 30) -> RacePageModel {
        let today = "2027-03-01"
        var profile = AthleteProfile(computedFor: today), race = RaceSetup()
        if answered {
            profile.criticalPower = StudioEstimate(value: 230, basis: .personal)
            race.known = RunReference(distanceM: 10_000, seconds: 2_880)
            race.swimPace100S = 110; race.startMinute = 540; race.firstChangeS = 150
        }
        let goal = StudioGoal(id: "r", kind: .race, dueDay: StudioDay.add(today, days), multisport: StudioMultisport(format: f), race: race)
        return RacePage.model(RaceWork.snapshot(RaceSources(goal: goal, profile: profile, weightKg: answered ? 75 : nil, today: today)))
    }

    func testATriathlonWithEveryAnswerHasTheWholePage() throws {
        let page = page(.triOlympic, answered: true)
        XCTAssertEqual(page.cards.map(\.kind), [.time, .weather, .pacing, .food, .radar, .sheet, .week, .day, .recovery, .shoes])
        XCTAssertEqual(page.cards.first?.lines.map(\.id), ["part0", "change0", "part1", "change1", "part2"])
        XCTAssertEqual(page.cards.first?.lines[1].value, "2:30")
        let pacing = try XCTUnwrap(page.cards.first { $0.kind == .pacing })
        XCTAssertEqual(pacing.lines.count, 3)
        XCTAssertTrue(pacing.choices.isEmpty, "the way to race follows from the distance")
        XCTAssertTrue(pacing.lines[0].value?.contains("/100 m") == true)
        let food = try XCTUnwrap(page.cards.first { $0.kind == .food })
        XCTAssertEqual(food.lines.prefix(2).map(\.id), ["eat1", "eat2"], "nothing in the water")
        let sheet = try XCTUnwrap(page.sheet)
        XCTAssertEqual(sheet.rows.count, 5)
        XCTAssertFalse(sheet.strip)
        // In race week the calendar comes first, afterwards the rest.
        XCTAssertEqual(self.page(.triOlympic, answered: true, days: 3).cards.prefix(4).map(\.kind), [.time, .weather, .week, .day])
        XCTAssertEqual(self.page(.triOlympic, answered: true, days: -2).cards.map(\.kind), [.recovery, .time, .shoes])
    }

    func testATriathlonWithoutAnswersSaysEverythingItNeeds() throws {
        let page = page(.triHalf, answered: false)
        XCTAssertEqual(page.cards.map(\.kind), [.missing, .weather, .pacing, .shoes])
        XCTAssertEqual(page.cards[0].lines.count, 3)
        XCTAssertEqual(page.cards[0].actions.first?.step, RaceSetupStep.you.rawValue)
        XCTAssertNil(page.sheet)
    }

    func testADuathlonHasNoRadarAndNoSwim() throws {
        let page = page(.duStandard, answered: true)
        XCTAssertEqual(page.cards.map(\.kind), [.time, .weather, .pacing, .food, .sheet, .week, .day, .recovery, .shoes])
        let food = try XCTUnwrap(page.cards.first { $0.kind == .food })
        XCTAssertEqual(food.lines.prefix(3).map(\.id), ["eat0", "eat1", "eat2"])
        XCTAssertEqual(self.page(.duSprint, answered: false).cards[0].lines.map(\.id), ["runThreshold", "rideThreshold"], "in the order of the race")
    }

    func testATriathlonsSetupAsksItsOwnQuestionsAndIsStored() async throws {
        let reader = try await reader(), today = StoreReader.localDayKey(Date())
        _ = try await reader.store.upsertMetricSeries([MetricPoint(day: today, key: "weight", value: 75)], deviceId: "apple-health")
        func fields(_ out: [String: Any]) throws -> [String] {
            let form = try XCTUnwrap(out["form"] as? [String: Any])
            return try XCTUnwrap(form["sections"] as? [[String: Any]]).flatMap { ($0["fields"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }
        }
        let open = try await run("studio.race.open", ["plan": try wire(several(.triOlympic)), "goalId": "r"], reader)
        let id = try XCTUnwrap(open["id"] as? String)
        XCTAssertEqual(try fields(open), ["poolSwim", "wetsuit", "change1", "change2"])
        XCTAssertEqual((open["form"] as? [String: Any])?["steps"] as? Int, 4)
        _ = try await run("studio.race.set", ["id": id, "field": "wetsuit", "value": "true"], reader)
        _ = try await run("studio.race.set", ["id": id, "field": "change1", "value": "120"], reader)
        // A sport or a distance is not its to change.
        _ = try await run("studio.race.set", ["id": id, "field": "family", "value": "running"], reader)
        _ = try await run("studio.race.go", ["id": id, "by": 1], reader)
        let you = try await run("studio.race.go", ["id": id, "by": 1], reader)
        XCTAssertEqual(try fields(you), ["swimPace", "power", "position", "surface", "gear", "known"])
        _ = try await run("studio.race.set", ["id": id, "field": "swimPace", "value": "110"], reader)
        _ = try await run("studio.race.set", ["id": id, "field": "power", "value": "230"], reader)
        let form = try await run("studio.race.set", ["id": id, "field": "known", "value": "true"], reader)
        XCTAssertNotEqual(((form["form"] as? [String: Any])?["preview"] as? [String: Any])?["value"] as? String, "–")
        let last = try await run("studio.race.go", ["id": id, "by": 1], reader)
        XCTAssertEqual((last["form"] as? [String: Any])?["step"] as? Int, 3, "the last step is where the phone saves")
        let saved = try await run("studio.race.save", ["id": id], reader)
        let stored = try XCTUnwrap(CoreStudio.decode(StudioPlan.self, saved["plan"])), goal = try XCTUnwrap(stored.goals.goals.first)
        XCTAssertNil(goal.family)
        XCTAssertEqual(goal.race?.firstChangeS, 120)
        XCTAssertEqual(goal.race?.wetsuit, true)
        let page = try await run("studio.race.page", ["plan": try wire(stored)], reader)
        XCTAssertEqual(try cards(page).first, "time")
        XCTAssertTrue(try cards(page).contains("radar"))
    }

    func testTheDemoTriathlonRaceHasItsWholePage() async throws {
        let reader = try await reader()
        _ = try await reader.store.upsertMetricSeries([MetricPoint(day: StoreReader.localDayKey(Date()), key: "weight", value: 75)], deviceId: "apple-health")
        let demo = try await run("studio.race.demo", ["page": "triathlonRace"], reader)
        XCTAssertEqual(demo["goalId"] as? String, "demo-triathlon-race")
        let plan = try await run("studio.entry.demoPage", ["page": "triathlonRace"], reader)
        let page = try await run("studio.race.page", ["plan": try XCTUnwrap(plan["plan"]), "goalId": "demo-triathlon-race"], reader)
        XCTAssertEqual(try cards(page).first, "time")
        XCTAssertFalse(try cards(page).contains("missing"))
    }
}
