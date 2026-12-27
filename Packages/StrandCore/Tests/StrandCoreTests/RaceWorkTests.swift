import XCTest
import StrandAnalytics
import StrandTraining
import WhoopStore
@testable import StrandCore

/// The race page's snapshot and what it reads (GRDB v131).
final class RaceWorkTests: XCTestCase {

    private let today = "2027-03-01"
    private let now = 1_803_900_000

    /// 10 km along a road with one hill of 60 m in the middle, as a planned route without times.
    private func gpx(track: Bool = false, heights: Bool = true, km: Double = 10) -> Data {
        let n = Int(km * 20)
        let points = (0...n).map { i -> String in
            let x = Double(i) / Double(n), hill = max(0, 1 - abs(x - 0.5) * 8) * 60
            let ele = heights ? "<ele>\(100 + hill)</ele>" : ""
            return "<\(track ? "trkpt" : "rtept") lat=\"\(48.1 + x * km / 111.195)\" lon=\"11.5\">\(ele)</\(track ? "trkpt" : "rtept")>"
        }.joined()
        let body = track ? "<trk><trkseg>\(points)</trkseg></trk>" : "<rte>\(points)</rte>"
        return Data("<?xml version=\"1.0\"?><gpx version=\"1.1\"><wpt lat=\"50\" lon=\"8\"/>\(body)</gpx>".utf8)
    }

    private func profile(cs: Double? = 3.6, cp: Double? = nil) -> AthleteProfile {
        var p = AthleteProfile(computedFor: today)
        p.criticalSpeed = cs.map { StudioEstimate(value: $0, basis: .personal, observations: 12) }
        p.criticalPower = cp.map { StudioEstimate(value: $0, basis: .personal) }
        return p
    }

    private func race(_ family: PlannedDay.Family = .running, meters: Double? = 10_000, setup: RaceSetup? = nil) -> StudioGoal {
        StudioGoal(id: "r", kind: .race, dueDay: "2027-03-08", family: family, distanceM: meters, race: setup)
    }

    // MARK: Courses

    func testAPlannedRouteWithoutTimesIsACourseAndSurvivesStoring() async throws {
        let store = try await WhoopStore.inMemory()
        let course = try await RaceLibrary.addCourse(gpx(), name: "City_Run.GPX", store: store, now: now)
        XCTAssertEqual(course.name, "City Run")
        let read = await RaceLibrary.course(course.id, store: store)
        let back = try XCTUnwrap(read?.route)
        XCTAssertEqual(back.lengthM, 10_000, accuracy: 20)
        XCTAssertEqual(back.ascentM, 60, accuracy: 8)
        XCTAssertEqual(back.elevation, .complete)
        XCTAssertEqual(back.samples.count, try XCTUnwrap(course.route).samples.count)
        XCTAssertEqual(try CourseRoute.build(back.samples.map { CoursePoint(lat: $0.lat, lon: $0.lon) }).lengthM,
                       back.lengthM, accuracy: 20, "positions keep their place")
        do {
            _ = try await RaceLibrary.addCourse(Data("not a file".utf8), name: "x", store: store, now: now)
            XCTFail("a broken file is refused")
        } catch { XCTAssertEqual(error as? CourseFileError, .unreadable) }
    }

    func testACourseSetsPlaceAndDistanceButKeepsAnOfficialDistance() async throws {
        let store = try await WhoopStore.inMemory()
        let course = try await RaceLibrary.addCourse(gpx(track: true), name: "a", store: store, now: now)
        var goal = race(meters: 10_100)
        RaceLibrary.attach(course, to: &goal)
        XCTAssertEqual(goal.distanceM, 10_100)
        XCTAssertEqual(goal.race?.lat, 48.1)
        XCTAssertEqual(goal.race?.lon, 11.5)
        goal.distanceM = 5_000
        RaceLibrary.attach(course, to: &goal)
        XCTAssertEqual(goal.distanceM ?? 0, 10_000, accuracy: 20)
    }

    func testUnusedCoursesGoAndNamedOnesStay() async throws {
        let store = try await WhoopStore.inMemory()
        let kept = try await RaceLibrary.addCourse(gpx(), name: "kept", store: store, now: now - 200_000)
        let old = try await RaceLibrary.addCourse(gpx(), name: "old", store: store, now: now - 200_000)
        let fresh = try await RaceLibrary.addCourse(gpx(), name: "fresh", store: store, now: now - 100)
        let plan = StudioPlan(id: "p", title: "", goals: StudioGoalStack([race(setup: RaceSetup(courseId: kept.id))]),
                              availability: StudioAvailability(days: []), setup: StudioSetup(), startDay: today,
                              phases: [], createdAt: now, updatedAt: now)
        _ = try await store.saveStudioPlan(plan, status: .draft)
        await RaceLibrary.dropUnusedCourses(store: store, now: now)
        let left = try await store.raceRecords(.course).map(\.id)
        XCTAssertEqual(Set(left), [kept.id, fresh.id])
        XCTAssertFalse(left.contains(old.id))
    }

    // MARK: The snapshot

    func testAHillCostsTimeAndTheFlatRaceNeedsNoFile() async throws {
        let store = try await WhoopStore.inMemory()
        let course = try await RaceLibrary.addCourse(gpx(), name: "hill", store: store, now: now)
        let flat = RaceWork.snapshot(RaceSources(goal: race(), profile: profile(), weightKg: 75, today: today))
        XCTAssertTrue(flat.flat)
        XCTAssertNil(flat.problem)
        XCTAssertEqual(flat.daysLeft, 7)
        XCTAssertNil(flat.ifToday, "without weather today's time is the same number")
        let hilly = RaceWork.snapshot(RaceSources(goal: race(setup: RaceSetup(courseId: course.id)), profile: profile(),
                                                  weightKg: 75, course: course, today: today))
        XCTAssertFalse(hilly.flat)
        XCTAssertGreaterThan(hilly.plan!.course.finish.valueS, flat.plan!.course.finish.valueS + 10)
        // The forecast's number for a race without a file is the page's own.
        XCTAssertEqual(try XCTUnwrap(EnduranceRace.levelTime(race(), profile: profile())).valueS,
                       flat.plan!.course.finish.valueS, accuracy: 1e-6)
    }

    func testEveryReasonForNoPlanIsNamed() {
        func problem(_ goal: StudioGoal, _ profile: AthleteProfile, kg: Double? = 75,
                     safety: EnduranceSafety = EnduranceSafety()) -> RaceSnapshot.Problem? {
            RaceWork.snapshot(RaceSources(goal: goal, profile: profile, weightKg: kg, safety: safety, today: today)).problem
        }
        XCTAssertEqual(problem(race(), profile(cs: nil)), .noSpeed)
        XCTAssertNil(problem(race(setup: RaceSetup(known: RunReference(distanceM: 5_000, seconds: 1_500))), profile(cs: nil)))
        XCTAssertEqual(problem(race(.cycling), profile()), .noPower)
        XCTAssertEqual(problem(race(.cycling), profile(cp: 240), kg: nil), .noWeight)
        XCTAssertNil(problem(race(.cycling, meters: 90_000), profile(cp: 240)))
        XCTAssertEqual(problem(race(meters: nil), profile()), .noDistance)
        XCTAssertEqual(problem(race(setup: RaceSetup(courseId: "gone")), profile()), .courseLost)
        XCTAssertEqual(problem(race(.swimming), profile()), .otherSport)
        XCTAssertEqual(problem(race(), profile(), safety: EnduranceSafety(stop: true)), .stopped)
    }

    /// The gap this mapping closes: without it "all out" is offered to people it must not be offered to.
    func testTheSafetyRecordDecidesTheStrategies() {
        func offered(_ s: TrainingSafety.Settings, age: Int? = 40) -> [PaceStrategy] { EnduranceSafety(s, age: age).strategies }
        XCTAssertEqual(offered(.init()), PaceStrategy.allCases)
        XCTAssertEqual(offered(.init(warningSigns: [.chestPain])), [])
        XCTAssertEqual(offered(.init(lifeState: .pregnant)), [.safe])
        XCTAssertEqual(offered(.init(lifeState: .postpartum)), [.safe, .steady])
        XCTAssertEqual(offered(.init(knownCondition: true)), [.safe, .steady])
        XCTAssertEqual(offered(.init(pulseMedication: true)), [.safe, .steady])
        XCTAssertEqual(offered(.init(), age: 16), [.safe, .steady])
        // A choice made before the answer changed is not carried out.
        let s = RaceSources(goal: race(setup: RaceSetup(strategy: .allOut)), profile: profile(), weightKg: 75,
                            safety: EnduranceSafety(.init(knownCondition: true), age: 40), today: today)
        XCTAssertEqual(RaceWork.snapshot(s).plan?.course.strategy, .steady)
    }

    // MARK: Weather

    private func answer(day: String, temperature: Double) -> Data {
        let times = (0..<24).map { "\"\(day)T\(String(format: "%02d", $0)):00\"" }.joined(separator: ",")
        let list = { (v: Double) in Array(repeating: String(v), count: 24).joined(separator: ",") }
        return Data("""
            {"utc_offset_seconds":3600,"hourly":{"time":[\(times)],"temperature_2m":[\(list(temperature))],
            "dew_point_2m":[\(list(temperature - 8))],"precipitation":[\(list(0))],"wind_speed_10m":[\(list(4))],
            "wind_direction_10m":[\(list(180))]}}
            """.utf8)
    }

    func testNothingIsAskedBeforeAYesAndNothingStaysAfterANo() async throws {
        let store = try await WhoopStore.inMemory()
        let wish = WeatherWish(id: "r", lat: 48.1374, lon: 11.5755, day: "2027-03-08")
        XCTAssertEqual(wish.lat, 48.1)
        XCTAssertEqual(wish.lon, 11.6)
        var consent = await RaceWeatherKeeper.consent(store)
        XCTAssertNil(consent)
        XCTAssertTrue(RaceWeatherKeeper.due(wish, saved: nil, consent: nil, today: today, now: now).isEmpty)
        let early = await RaceWeatherKeeper.store([answer(day: wish.day, temperature: 20)], for: wish, kind: .forecast,
                                                  store: store, now: now)
        XCTAssertFalse(early)

        await RaceWeatherKeeper.setConsent(true, store: store)
        consent = await RaceWeatherKeeper.consent(store)
        let requests = RaceWeatherKeeper.due(wish, saved: nil, consent: consent, today: today, now: now)
        XCTAssertEqual(requests.count, 1)
        let url = requests[0].url.absoluteString
        XCTAssertTrue(url.hasPrefix("https://api.open-meteo.com/v1/forecast?latitude=48.1&longitude=11.6&"), url)
        let stored = await RaceWeatherKeeper.store([answer(day: wish.day, temperature: 27)], for: wish, kind: .forecast,
                                                   store: store, now: now)
        XCTAssertTrue(stored)
        let saved = await RaceWeatherKeeper.saved("r", store: store)
        // Good for six hours in race week, then asked again; another day or place is asked at once.
        XCTAssertTrue(RaceWeatherKeeper.due(wish, saved: saved, consent: true, today: today, now: now + 3_600).isEmpty)
        XCTAssertFalse(RaceWeatherKeeper.due(wish, saved: saved, consent: true, today: today, now: now + 22_000).isEmpty)
        let moved = WeatherWish(id: "r", lat: 50, lon: 8, day: wish.day)
        XCTAssertFalse(RaceWeatherKeeper.due(moved, saved: saved, consent: true, today: today, now: now + 60).isEmpty)
        XCTAssertTrue(RaceWeatherKeeper.due(wish, saved: saved, consent: true, today: "2027-03-09", now: now).isEmpty)

        // A failed try keeps the old answer and waits.
        _ = await RaceWeatherKeeper.store([nil], for: wish, kind: .forecast, store: store, now: now + 22_000)
        let kept = await RaceWeatherKeeper.saved("r", store: store)
        XCTAssertEqual(kept?.answers.count, 1)
        XCTAssertEqual(kept?.failed, true)
        XCTAssertTrue(RaceWeatherKeeper.due(wish, saved: kept, consent: true, today: today, now: now + 22_060).isEmpty)
        XCTAssertFalse(RaceWeatherKeeper.due(wish, saved: kept, consent: true, today: today, now: now + 24_000).isEmpty)

        await RaceWeatherKeeper.setConsent(false, store: store)
        let gone = await RaceWeatherKeeper.saved("r", store: store)
        XCTAssertNil(gone)
    }

    func testAHotForecastSlowsTheRaceAndTodayStaysNeutral() async throws {
        let store = try await WhoopStore.inMemory()
        await RaceWeatherKeeper.setConsent(true, store: store)
        var setup = RaceSetup(startMinute: 9 * 60)
        setup.setPlace(lat: 48.1374, lon: 11.5755)
        let goal = race(meters: 21_097.5, setup: setup)
        let wish = try XCTUnwrap(RaceWork.wish(goal))
        _ = await RaceWeatherKeeper.store([answer(day: wish.day, temperature: 31)], for: wish, kind: .forecast, store: store, now: now)
        let sources = await RaceWork.load(RaceSources(goal: goal, profile: profile(), weightKg: 75, today: today),
                                          store: store, runs: [], now: now)
        let hot = RaceWork.snapshot(sources)
        let expected = try XCTUnwrap(hot.plan?.course.finish), today = try XCTUnwrap(hot.ifToday)
        XCTAssertGreaterThan(expected.valueS, today.valueS + 60)
        XCTAssertNil(hot.weather?.hours.first?.windFromDeg, "a level stand-in has no direction")
        XCTAssertNotNil(hot.sun)
        XCTAssertEqual(RaceWork.times([sources])["r"], expected)
    }

    // MARK: Shoes and sweat

    /// A pair keeps every kilometre: the runs are read back to its first day, however long ago that was.
    func testAnOldPairReadsAllItsRuns() {
        let day = 86_400, now = 2_000 * day
        let old = RaceShoe(id: "a", name: "Road", addedAt: 500 * day, everydaySince: 600 * day)
        XCTAssertGreaterThan(RaceLibrary.runDays([old], uses: [:], now: now), 1_500)
        XCTAssertGreaterThan(RaceLibrary.runDays([old], uses: [100 * day: "a"], now: now), 1_900, "a run named for it counts too")
        XCTAssertEqual(RaceLibrary.runDays([RaceShoe(id: "b", name: "New", addedAt: now)], uses: [:], now: now), 730)
        XCTAssertEqual(RaceLibrary.runDays([], uses: [:], now: now), 730)
    }

    func testShoesCountTheirOwnRunsAndAChangeOfPairRewritesNothing() async throws {
        let store = try await WhoopStore.inMemory()
        let a = RaceShoe(id: "a", name: " Road ", startM: 100_000, addedAt: 1_000, everydaySince: 1_000)
        let b = RaceShoe(id: "b", name: "Fast", kind: .race, addedAt: 2_000)
        await RaceLibrary.save(a, store: store, now: 1_000)
        await RaceLibrary.save(b, store: store, now: 2_000)
        let runs = [ShoeRun(startTs: 500, distanceM: 9_000), ShoeRun(startTs: 1_500, distanceM: 10_000),
                    ShoeRun(startTs: 3_000, distanceM: 5_000)]
        await RaceLibrary.use("b", forRun: 3_000, store: store, now: 3_100)
        func metres(_ more: [ShoeRun] = []) async -> [String: Double] {
            RaceLibrary.mileage(await RaceLibrary.shoes(store), uses: await RaceLibrary.shoeUses(store), runs: runs + more)
        }
        var m = await metres()
        XCTAssertEqual(m, ["a": 110_000, "b": 5_000], "the run before the pair was added does not count")
        await RaceLibrary.setEveryday("b", store: store, runs: runs, now: 4_000)
        m = await metres()
        XCTAssertEqual(m, ["a": 110_000, "b": 5_000])
        m = await metres([ShoeRun(startTs: 5_000, distanceM: 7_000)])
        XCTAssertEqual(m, ["a": 110_000, "b": 12_000])
        await RaceLibrary.deleteShoe("b", store: store)
        let shoes = await RaceLibrary.shoes(store)
        XCTAssertEqual(shoes.map(\.name), ["Road"])
        let uses = await RaceLibrary.shoeUses(store)
        XCTAssertEqual(uses, [1_500: "a"])
    }

    func testTheNewestSweatTestSetsTheDrink() async throws {
        let store = try await WhoopStore.inMemory()
        let result = try await RaceLibrary.save(SavedSweatTest(day: "2027-02-01", test: SweatTest(beforeKg: 75, afterKg: 74, minutes: 60)),
                                                store: store, now: now)
        XCTAssertEqual(result.litresPerHour, 1, accuracy: 1e-9)
        do {
            try await RaceLibrary.save(SavedSweatTest(day: "2027-02-02", test: SweatTest(beforeKg: 75, afterKg: 74, minutes: 10)),
                                       store: store, now: now)
            XCTFail("too short")
        } catch { XCTAssertEqual(error as? SweatTest.Problem, .tooShort) }
        let sources = await RaceWork.load(RaceSources(goal: race(meters: 42_195), profile: profile(), weightKg: 75, today: today),
                                          store: store, runs: [], now: now)
        XCTAssertEqual(RaceWork.snapshot(sources).plan?.fuel?.drinkMlPerHour, 500...800)
    }

    func testAnOlderPlanWithoutRaceAnswersStillReads() throws {
        let old = #"{"id":"g","kind":"race","distanceM":42195,"lifts":[],"regions":[]}"#
        let goal = try JSONDecoder().decode(StudioGoal.self, from: Data(old.utf8))
        XCTAssertNil(goal.race)
        // Answers of a later version keep what is understood.
        let later = #"{"trail":true,"strategy":"heroic","startMinute":480,"newField":{"a":1}}"#
        let setup = try JSONDecoder().decode(RaceSetup.self, from: Data(later.utf8))
        XCTAssertTrue(setup.trail)
        XCTAssertEqual(setup.strategy, .steady)
        XCTAssertEqual(setup.startMinute, 480)
    }

    // MARK: Several sports

    private func several(_ f: StudioMultisport.Format, setup: RaceSetup? = nil) -> StudioGoal {
        StudioGoal(id: "r", kind: .race, dueDay: "2027-03-08", multisport: StudioMultisport(format: f), race: setup)
    }

    func testATriathlonNamesWhatItLacksAndIsTimedOnceItIsKnown() {
        let bare = RaceWork.snapshot(RaceSources(goal: several(.triOlympic), profile: profile(cs: nil), weightKg: nil, today: today))
        XCTAssertNil(bare.problem)
        XCTAssertEqual(bare.multisport?.missing, [.swimThreshold, .rideThreshold, .runThreshold])
        XCTAssertNil(bare.basics)
        XCTAssertNil(bare.plan, "never a run")

        var setup = RaceSetup()
        setup.swimPace100S = 110; setup.startMinute = 9 * 60
        let sources = RaceSources(goal: several(.triOlympic, setup: setup), profile: profile(cp: 230), weightKg: 75, today: today)
        let known = RaceWork.snapshot(sources)
        XCTAssertEqual(known.multisport?.missing, [])
        XCTAssertNotNil(known.basics?.fuel)
        XCTAssertFalse(known.basics?.day.isEmpty ?? true)
        XCTAssertNil(known.ifToday, "without weather today is the same as the day")
        XCTAssertEqual(RaceWork.times([sources])["r"], known.multisport?.finish)
        var stopped = sources
        stopped.safety = EnduranceSafety(stop: true)
        XCTAssertEqual(RaceWork.snapshot(stopped).problem, .stopped)
    }

    func testADuathlonNeedsNoSwim() {
        let s = RaceWork.snapshot(RaceSources(goal: several(.duStandard), profile: profile(cp: 230), weightKg: 75, today: today))
        XCTAssertEqual(s.multisport?.missing, [])
        XCTAssertEqual(s.multisport?.legs.map(\.family), [.running, .cycling, .running])
    }
}
