import XCTest
@testable import StrandTraining

/// Triathlon and duathlon planning: how the hours divide, the run off the bike, the taper, race day.
final class StudioMultisportTests: XCTestCase {
    static let start = PlanSolverTests.start
    static let library = PlanSolverTests.library
    typealias Format = StudioMultisport.Format

    static func goal(_ f: Format, weeks: Int?, weak: PlannedDay.Family? = nil, openWater: Bool? = nil) -> StudioGoal {
        StudioGoal(id: "tri", kind: .race, dueDay: weeks.map { StudioDay.add(start, $0 * 7 - 1) }, tier: .a,
                   multisport: StudioMultisport(format: f, weakLeg: weak), openWater: openWater)
    }

    static func request(_ goals: [StudioGoal], _ availability: StudioAvailability,
                        experience: TrainingExperience = .intermediate, profile: AthleteProfile? = nil) -> StudioRequest {
        StudioRequest(goals: StudioGoalStack(goals), availability: availability,
                      setup: StudioSetup(experience: experience, addsStrength: false),
                      profile: profile ?? AthleteProfile(experience: experience, computedFor: start), startDay: start,
                      today: start)
    }

    /// Weeks from very little to a lot: days, minutes a day, minutes on the long day, whether two sessions fit a day.
    static let hours: [(name: String, availability: StudioAvailability)] = {
        func week(_ days: [TrainingWeekday], _ minutes: Int, long: Int, double: Bool = false) -> StudioAvailability {
            StudioAvailability(days: days.map {
                .init(weekday: $0, minutes: $0 == days.last ? long : minutes, allowsDouble: double)
            })
        }
        return [
            ("two short days", week([.wednesday, .sunday], 40, long: 60)),
            ("three days", week([.tuesday, .thursday, .sunday], 45, long: 90)),
            ("five days", week([.monday, .tuesday, .thursday, .friday, .sunday], 60, long: 150)),
            ("six days", week([.monday, .tuesday, .wednesday, .thursday, .saturday, .sunday], 75, long: 240)),
            ("seven days, twice", week(TrainingWeekday.allCases, 120, long: 330, double: true)),
        ]
    }()

    static let trained = AthleteProfile(experience: .intermediate, recentRunMinutesPerWeek: 150,
                                        longestRecentMinutes: [.running: 80, .cycling: 120, .swimming: 45],
                                        computedFor: start, recentMinutesPerWeek: [.cycling: 200, .swimming: 80])

    static func minutes(_ week: [StudioSession], _ f: PlannedDay.Family) -> Double {
        week.filter { $0.family == f && !$0.isRace && PlanRepair.isEndurance($0) }
            .reduce(0) { $0 + StudioDuration.minutes($1, profile: nil) }
    }

    // MARK: The last days

    /// The day before the race at most twenty easy minutes, two days before no endurance for a race over an hour,
    /// wherever the race lies in its week.
    func testTheLastTwoDaysBeforeTheRaceAreQuiet() throws {
        let marathon = PeriodizationTests.race(42_195, weeks: 16)
        for shift in [-6, -5, -1, 0] {
            for goal in [Self.goal(.triFull, weeks: 16), Self.goal(.triOlympic, weeks: 16), marathon] {
                var g = goal
                let due = StudioDay.add(goal.dueDay!, shift)
                g.dueDay = due
                for (name, availability) in Self.hours.suffix(2) {
                    for c in PlanSolver.solve(Self.request([g], availability, profile: Self.trained), catalog: Self.library) {
                        for back in [1, 2] {
                            let day = StudioDay.add(due, -back)
                            let offset = try XCTUnwrap(StudioDay.days(from: Self.start, to: day))
                            let sessions = c.plan.week(offset / 7).filter {
                                $0.weekday == StudioDay.weekday(day) && !$0.isRace && PlanRepair.isEndurance($0)
                            }
                            let tag = "\(g.id) \(due) \(name) \(c.strategy), \(back) before"
                            if back == 2 { XCTAssertTrue(sessions.isEmpty, tag); continue }
                            XCTAssertLessThanOrEqual(sessions.count, 1, tag)
                            XCTAssertTrue(sessions.allSatisfy { $0.minutes <= StudioConstants.looseningUpMinutes && $0.effort == StudioEffort.easy },
                                          "\(tag): \(sessions.map(\.minutes))")
                        }
                    }
                }
            }
        }
    }

    // MARK: Rules for every format and amount of time

    func testEveryFormatAndEveryAmountOfTimeKeepsTheRules() throws {
        for f in Format.allCases {
            for (name, availability) in Self.hours {
                for profile in [AthleteProfile(experience: .intermediate, computedFor: Self.start), Self.trained] {
                    let request = Self.request([Self.goal(f, weeks: 16)], availability, profile: profile)
                    let candidates = PlanSolver.solve(request, catalog: Self.library)
                    XCTAssertEqual(candidates.count, 3)
                    let context = ValidationContext(catalogue: Self.library, profile: profile, today: Self.start)
                    for c in candidates {
                        let tag = "\(f) \(name) \(profile.recentRunMinutesPerWeek == nil ? "new" : "trained") \(c.strategy)"
                        let repaired = PlanValidator.validate(c.plan, context: context).findings.filter { $0.severity == .repaired }
                        XCTAssertTrue(repaired.isEmpty, "\(tag): \(repaired.map(\.code))")
                        XCTAssertEqual(c.plan.phases.last?.kind, .race, tag)
                        for w in 0..<c.plan.totalWeeks {
                            let week = c.plan.week(w)
                            XCTAssertEqual(PlanSolverTests.violations(week, availability: availability, profile: profile), [],
                                           "\(tag) week \(w + 1)")
                            for s in week where s.brickAfter != nil {
                                let before = week.first { $0.id == s.brickAfter }
                                XCTAssertEqual(before?.weekday, s.weekday, "\(tag) week \(w + 1): the run left its ride")
                            }
                        }
                        // Every sport of the race is trained from the first week, by a run off the bike if by nothing else.
                        if availability.days.count >= 3 {
                            XCTAssertEqual(Set(c.plan.week(0).filter(PlanRepair.isEndurance).map(\.family)), Set(f.families), tag)
                        }
                        XCTAssertTrue(c.plan.week(3).contains { $0.brickAfter != nil }, "\(tag): no run off the bike")
                        XCTAssertFalse(c.conflicts.contains { $0.code == .twoEnduranceSports }, tag)
                    }
                }
            }
        }
    }

    /// Two sessions on one day are two sports, and the season's work does not fall away once the harder weeks begin.
    func testNoSportComesTwiceADayAndTheBuildKeepsTheHoursOfTheBase() throws {
        for f in Format.allCases {
            for (name, availability) in Self.hours {
                for profile in [AthleteProfile(experience: .intermediate, computedFor: Self.start), Self.trained] {
                    let request = Self.request([Self.goal(f, weeks: 20)], availability, profile: profile)
                    for c in PlanSolver.solve(request, catalog: Self.library) {
                        let tag = "\(f) \(name) \(profile.recentRunMinutesPerWeek == nil ? "new" : "trained") \(c.strategy)"
                        var most: [StudioPhase.Kind: Double] = [:]
                        for w in 0..<c.plan.totalWeeks {
                            let week = c.plan.week(w).filter { !$0.isRace && $0.brickAfter == nil && PlanRepair.isEndurance($0) }
                            for (day, here) in Dictionary(grouping: week, by: \.weekday) {
                                XCTAssertEqual(Set(here.map(\.family)).count, here.count, "\(tag) week \(w + 1) day \(day)")
                            }
                            guard let kind = c.plan.phase(ofWeek: w)?.phase.kind else { continue }
                            most[kind] = max(most[kind] ?? 0, f.families.reduce(0) { $0 + Self.minutes(c.plan.week(w), $1) })
                        }
                        if let base = most[.base], let build = most[.build] {
                            XCTAssertGreaterThanOrEqual(build, base * 0.95, "\(tag): the build is smaller than the base")
                        }
                        if let build = most[.build], let peak = most[.peak] {
                            XCTAssertGreaterThanOrEqual(peak, build * 0.9, "\(tag): the last weeks are smaller than the build")
                        }
                    }
                }
            }
        }
    }

    func testTheHoursEndUpDividedAsTheFormatAsks() throws {
        for (f, availability) in [(Format.triSprint, Self.hours[2]), (.triOlympic, Self.hours[3]), (.triHalf, Self.hours[4]),
                                  (.duStandard, Self.hours[3])] {
            let request = Self.request([Self.goal(f, weeks: 20)], availability.availability, profile: Self.trained)
            let plan = try XCTUnwrap(PlanSolver.solve(request, catalog: Self.library).first { $0.strategy == .balanced }).plan
            let peak = (0..<plan.totalWeeks).filter { plan.phase(ofWeek: $0)?.phase.kind == .peak }
            XCTAssertFalse(peak.isEmpty)
            for w in peak {
                let week = plan.week(w), all = f.families.reduce(0) { $0 + Self.minutes(week, $1) }
                for (family, share) in StudioMultisport(format: f).shares {
                    XCTAssertEqual(Self.minutes(week, family) / all, share, accuracy: 0.08, "\(f) week \(w + 1) \(family)")
                }
            }
        }
    }

    func testTheWeakSideGetsMoreTimeAndOneMoreSession() throws {
        for weak in [PlannedDay.Family.swimming, .cycling, .running] {
            let plain = StudioMultisport(format: .triHalf), leaning = StudioMultisport(format: .triHalf, weakLeg: weak)
            XCTAssertGreaterThan(leaning.shares[weak]!, plain.shares[weak]!)
            XCTAssertEqual(leaning.shares.values.reduce(0, +), 1, accuracy: 1e-9)
        }
        func swims(_ weak: PlannedDay.Family?) throws -> (count: Int, minutes: Double) {
            let request = Self.request([Self.goal(.triOlympic, weeks: 16, weak: weak)], Self.hours[2].availability,
                                       profile: Self.trained)
            let week = try XCTUnwrap(PlanSolver.solve(request, catalog: Self.library).first { $0.strategy == .balanced })
                .plan.week(8)
            return (week.filter { $0.family == .swimming }.count, Self.minutes(week, .swimming))
        }
        let plain = try swims(nil), leaning = try swims(.swimming)
        XCTAssertGreaterThan(leaning.count, plain.count)
        XCTAssertGreaterThan(leaning.minutes, plain.minutes)
        XCTAssertNil(StudioMultisport(format: .duSprint, weakLeg: .swimming).weakLeg, "a duathlon has no swim")
    }

    /// Someone who swims forty minutes a week and calls it their weak side swims clearly more by the last weeks, while
    /// the sports they already do a lot of stand still.
    func testTheWeakSideCatchesUpOverTheSeason() throws {
        let profile = AthleteProfile(experience: .intermediate, recentRunMinutesPerWeek: 150,
                                     longestRecentMinutes: [.running: 90, .cycling: 150, .swimming: 30],
                                     computedFor: Self.start, recentMinutesPerWeek: [.cycling: 240, .swimming: 40])
        let request = Self.request([Self.goal(.triHalf, weeks: 20, weak: .swimming)], Self.hours[3].availability, profile: profile)
        for c in PlanSolver.solve(request, catalog: Self.library) where c.strategy != .minimal {
            let first = Self.minutes(c.plan.week(0), .swimming)
            let most = (0..<c.plan.totalWeeks).filter { c.plan.phase(ofWeek: $0)?.phase.kind == .peak }
                .map { Self.minutes(c.plan.week($0), .swimming) }.max() ?? 0
            XCTAssertGreaterThanOrEqual(most, first * 1.5, "\(c.strategy): \(first) to \(most) minutes")
        }
    }

    func testTheTaperFollowsTheFormat() {
        func weeks(_ f: Format) -> Int {
            Periodization.season(request: Self.request([Self.goal(f, weeks: 24)], Self.hours[3].availability))
                .first { $0.kind == .taper }?.weeks ?? 0
        }
        XCTAssertEqual([Format.triSprint, .triOlympic, .triHalf, .triFull].map(weeks), [1, 1, 1, 2])
    }

    func testTheWeekLeavesRoomForTheOtherGoal() throws {
        var request = Self.request([Self.goal(.triOlympic, weeks: 16), StudioGoal(id: "strength", kind: .strength)],
                                   Self.hours[3].availability, profile: Self.trained)
        request.setup.addsStrength = nil
        for c in PlanSolver.solve(request, catalog: Self.library) {
            XCTAssertTrue(c.plan.week(0).contains(where: PlanSolverTests.isStrength), "\(c.strategy)")
        }
    }

    func testATriathlonOnTheWayToAMarathonIsRacedNotTrainedFor() throws {
        var marathon = PeriodizationTests.race(42_195, weeks: 20)
        marathon.tier = .a
        var tri = Self.goal(.triSprint, weeks: 10); tri.tier = .b
        let request = Self.request([marathon, tri], Self.hours[2].availability, profile: Self.trained)
        let plan = try XCTUnwrap(PlanSolver.solve(request, catalog: Self.library).first).plan
        XCTAssertNil(MultisportWeek.leading(request))
        XCTAssertEqual(plan.week(9).filter(\.isRace).map(\.family), [.swimming, .cycling, .running])
        XCTAssertTrue(request.goals.intrinsicConflicts().contains { $0.code == .twoEnduranceSports })
    }

    // MARK: Sessions

    func testRaceDayHoldsEachLegInOrder() throws {
        for f in Format.allCases {
            let plan = try XCTUnwrap(PlanSolver.solve(Self.request([Self.goal(f, weeks: 12)], Self.hours[2].availability),
                                                      catalog: Self.library).first).plan
            let race = plan.week(plan.totalWeeks - 1).filter(\.isRace)
            XCTAssertEqual(race.map(\.family), f.legs.map(\.family), "\(f)")
            XCTAssertEqual(race.map(\.brickAfter), [nil] + race.dropLast().map(\.id), "\(f)")
            XCTAssertEqual(race.filter(\.countsTowardDayLimit).count, 1)
        }
    }

    func testTheRunOffTheBikeEndsAtRaceEffortOnlyLate() throws {
        let plan = try XCTUnwrap(PlanSolver.solve(Self.request([Self.goal(.triOlympic, weeks: 16)],
                                                               Self.hours[3].availability, profile: Self.trained),
                                                  catalog: Self.library).first { $0.strategy == .balanced }).plan
        for w in 0..<plan.totalWeeks {
            guard let run = plan.week(w).first(where: { $0.brickAfter != nil && !$0.isRace }) else { continue }
            guard case .endurance(let e) = run.content else { return XCTFail() }
            XCTAssertEqual(e.steps.first?.cue, StudioCue.offTheBike)
            XCTAssertTrue(e.steps.first?.target?.effort.isEasy ?? false)
            XCTAssertEqual(e.steps.contains { $0.cue == StudioCue.raceEffort }, plan.phase(ofWeek: w)?.phase.kind == .peak,
                           "week \(w + 1)")
            XCTAssertEqual(StudioSessionTitle.match(run), .offTheBike)
        }
    }

    func testOpenWaterComesOnlyWhenAskedAndLooksAhead() throws {
        func long(_ open: Bool?) throws -> [StudioSession] {
            let plan = try XCTUnwrap(PlanSolver.solve(
                Self.request([Self.goal(.triOlympic, weeks: 16, openWater: open)], Self.hours[3].availability,
                             profile: Self.trained), catalog: Self.library).first { $0.strategy == .balanced }).plan
            return (0..<plan.totalWeeks).flatMap(plan.week).filter { $0.reasons.contains(.openWater) }
        }
        XCTAssertTrue(try long(nil).isEmpty)
        let swims = try long(true)
        XCTAssertFalse(swims.isEmpty)
        for s in swims {
            guard case .endurance(let e) = s.content else { return XCTFail() }
            XCTAssertTrue(e.flattened.contains { $0.cue == StudioCue.sighting })
            XCTAssertTrue(e.flattened.allSatisfy { if case .seconds = $0.length { return true }; return false },
                          "nobody counts lengths in a lake")
            XCTAssertTrue(e.flattened.allSatisfy { if case .effort = $0.target { return true }; return false })
        }
    }

    func testASwimRaceMayPractiseOutsideThePool() throws {
        let swim = StudioGoal(id: "swim", kind: .race, dueDay: StudioDay.add(Self.start, 14 * 7 - 1), family: .swimming,
                              distanceM: 3_000, openWater: true)
        let plan = try XCTUnwrap(PlanSolver.solve(Self.request([swim], Self.hours[1].availability), catalog: Self.library)
            .first { $0.strategy == .balanced }).plan
        XCTAssertTrue((0..<plan.totalWeeks).flatMap(plan.week).contains { $0.reasons.contains(.openWater) })
    }

    // MARK: The living plan

    func testTheRunFollowsItsRideAndLeavesItOnlyWhenTheWearerSaysSo() throws {
        let request = Self.request([Self.goal(.triOlympic, weeks: 16)], Self.hours[3].availability, profile: Self.trained)
        let plan = try XCTUnwrap(PlanSolver.solve(request, catalog: Self.library).first).plan
        let run = try XCTUnwrap(plan.week(2).first { $0.brickAfter != nil })
        let ride = try XCTUnwrap(plan.week(2).first { $0.id == run.brickAfter })
        let other: TrainingWeekday = ride.weekday == .monday ? .tuesday : .monday

        let together = plan.moving(sessionId: ride.id, inWeek: 2, to: other, now: 1)
        XCTAssertEqual(together.week(2).first { $0.id == run.id }?.weekday, other)
        let apart = plan.moving(sessionId: run.id, inWeek: 2, to: other, now: 1)
        let alone = try XCTUnwrap(apart.week(2).first { $0.id == run.id })
        XCTAssertEqual(alone.weekday, other)
        XCTAssertNil(alone.brickAfter)
        XCTAssertEqual(alone.title, "Easy run")
        XCTAssertNil(plan.removing(sessionId: ride.id, inWeek: 2, now: 1).week(2).first { $0.id == run.id }?.brickAfter)

        let placed = PlanScheduler.place(plan: plan, weekIndex: 2)
        let a = try XCTUnwrap(placed.placement(of: ride.id)), b = try XCTUnwrap(placed.placement(of: run.id))
        XCTAssertEqual(a.day, b.day)
        XCTAssertEqual(b.startMinute, a.startMinute + ride.minutes)
        XCTAssertTrue(placed.unplaced.isEmpty, "\(placed.unplaced)")
    }

    func testAPlanFromBeforeReadsAndWritesAsBefore() throws {
        let old = #"{"id":"g","kind":"race","dueDay":"2027-05-02","family":"running","distanceM":10000,"lifts":[],"regions":[]}"#
        let goal = try JSONDecoder().decode(StudioGoal.self, from: Data(old.utf8))
        XCTAssertNil(goal.multisport); XCTAssertNil(goal.openWater)
        let again = String(decoding: try JSONEncoder().encode(goal), as: UTF8.self)
        XCTAssertFalse(again.contains("multisport") || again.contains("openWater"))
        let session = StudioSession(id: "s", family: .running, effort: .easy, title: "Easy run", weekday: .monday,
                                    minutes: 30, content: .rest)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(session), as: UTF8.self).contains("brickAfter"))
        let tri = Self.goal(.triHalf, weeks: 10, weak: .running, openWater: true)
        XCTAssertEqual(try JSONDecoder().decode(StudioGoal.self, from: JSONEncoder().encode(tri)), tri)
        XCTAssertNil(tri.family); XCTAssertNil(tri.distanceM, "nobody may read a triathlon as one long run")
    }

    func testASpeedLearnedInThePoolSetsThePaces() throws {
        // `ThresholdOffers.applied` puts the learned speed into the profile; it wins over an older stated test.
        var request = Self.request([Self.goal(.triOlympic, weeks: 16)], Self.hours[3].availability, profile: Self.trained)
        request.profile.criticalSwimSpeed = StudioEstimate(value: 1.2, basis: .personal, observations: 6)
        request.setup.statedSwim400S = 480; request.setup.statedSwim200S = 220
        XCTAssertEqual(request.setup.effectiveProfile(request.profile).criticalSwimSpeed?.value, 1.2)
        let swims = PlanSolver.solve(request, catalog: Self.library)[0].plan.week(0).filter { $0.family == .swimming }
        XCTAssertFalse(swims.isEmpty)
        for s in swims {
            guard case .endurance(let e) = s.content else { return XCTFail() }
            XCTAssertTrue(e.flattened.contains { if case .cssShare = $0.target { return true }; return false })
        }
    }

    // MARK: Race day per discipline

    static let athlete = MultisportRaceInput(
        format: .triOlympic, swimThreshold: StudioEstimate(value: 1.1, low: 1.07, high: 1.13, basis: .personal),
        rideThreshold: StudioEstimate(value: 230, low: 222, high: 238, basis: .personal),
        run: RunReference(distanceM: 10_000, seconds: 48 * 60), rider: Rider(weightKg: 75, position: .drops),
        fuel: FuelInput(seconds: 0, sport: .cycling, weightKg: 75))

    func testRaceDayAddsUpAndComesAsARange() throws {
        for f in Format.allCases {
            var x = Self.athlete; x.format = f
            let plan = try XCTUnwrap(MultisportRace.plan(x))
            XCTAssertEqual(plan.legs.map(\.family), f.legs.map(\.family))
            XCTAssertTrue(plan.missing.isEmpty, "\(f)")
            let finish = try XCTUnwrap(plan.finish)
            let sum = plan.legs.compactMap { $0.time?.valueS }.reduce(0, +) + plan.changes.reduce(0) { $0 + $1.valueS }
            XCTAssertEqual(finish.valueS, sum, accuracy: 0.001)
            XCTAssertLessThan(finish.lowS, finish.valueS); XCTAssertGreaterThan(finish.highS, finish.valueS)
            XCTAssertEqual(plan.radarRace == nil, !f.isTriathlon)
            // The run after the ride is slower than the same runner fresh.
            let last = f.legs.last!, alone = try XCTUnwrap(RunTime.predict(distanceM: last.distanceM, from: x.run!))
            XCTAssertGreaterThan(plan.legs.last!.time!.valueS, alone.valueS)
        }
        // A plausible Olympic distance for this athlete: between 2:20 and 3:00.
        let olympic = try XCTUnwrap(MultisportRace.plan(Self.athlete)?.finish)
        XCTAssertTrue((8_400...10_800).contains(olympic.valueS), "\(olympic.valueS / 60) min")
    }

    func testTheLongerTheRaceTheCalmerTheRideAndNeverMoreThanTheLegsHold() throws {
        var last = 1.0
        for f in [Format.triSprint, .triOlympic, .triHalf, .triFull] {
            var x = Self.athlete; x.format = f
            let ride = try XCTUnwrap(MultisportRace.plan(x)).legs[1]
            let share = try XCTUnwrap(ride.thresholdShare)
            XCTAssertLessThan(share, last); last = share
            let held = RidePower(critical: x.rideThreshold!).sustainable(seconds: ride.time!.valueS)
            XCTAssertLessThanOrEqual(Double(ride.watts!.upperBound), held * 1.04)
        }
    }

    func testWhatIsNotKnownIsNamedAndNotGuessed() throws {
        let bare = try XCTUnwrap(MultisportRace.plan(MultisportRaceInput(format: .triSprint)))
        XCTAssertEqual(bare.missing, [.swimThreshold, .rideThreshold, .runThreshold])
        XCTAssertNil(bare.finish); XCTAssertNil(bare.fuel)
        XCTAssertTrue(bare.legs.allSatisfy { $0.time == nil && $0.watts == nil })
        XCTAssertEqual(bare.legs[1].thresholdShare, 0.85)
        var noWeight = Self.athlete; noWeight.rider = nil
        let plan = try XCTUnwrap(MultisportRace.plan(noWeight))
        XCTAssertEqual(plan.missing, [.bodyWeight])
        XCTAssertNotNil(plan.legs[1].watts, "the watts need no weight")
        XCTAssertNil(plan.finish)
        XCTAssertNil(MultisportRace.plan(MultisportRaceInput(format: .triSprint, safety: EnduranceSafety(stop: true))))
    }

    func testARaceOfSeveralSportsIsNeverTimedAsOneRun() {
        let goal = StudioGoal(id: "tri", kind: .race, dueDay: "2027-06-06", multisport: StudioMultisport(format: .triOlympic))
        XCTAssertNil(RaceSetup().sport(of: goal))
        XCTAssertEqual(RaceSetup().sport(of: StudioGoal(id: "run", kind: .race)), .running)
    }

    func testFoodGoesOntoTheBike() throws {
        var x = Self.athlete; x.format = .triHalf
        let legs = try XCTUnwrap(MultisportRace.plan(x)).legs
        XCTAssertEqual(legs[0].carbsG, 0)
        let perHour = legs.dropFirst().map { Double($0.carbsG!) / $0.time!.valueS }
        XCTAssertGreaterThan(perHour[0], perHour[1])
        x.format = .triSprint
        x.run = RunReference(distanceM: 10_000, seconds: 38 * 60); x.rideThreshold = StudioEstimate(value: 300, basis: .personal)
        XCTAssertEqual(try XCTUnwrap(MultisportRace.plan(x)).legs[1].carbsG, 0, "a race of an hour needs no food")
    }

    func testHeatMakesTheRunLongerAndTheDrinkMore() throws {
        var hot = Self.athlete
        hot.conditions = RaceConditions(temperatureC: 32, dewPointC: 20)
        let cool = try XCTUnwrap(MultisportRace.plan(Self.athlete)), warm = try XCTUnwrap(MultisportRace.plan(hot))
        XCTAssertGreaterThan(warm.legs[2].time!.valueS, cool.legs[2].time!.valueS)
        XCTAssertGreaterThanOrEqual(warm.fuel!.drinkMlPerHour.upperBound, cool.fuel!.drinkMlPerHour.upperBound)
    }

    func testTheWearersAnswersMoveOnlyWhatTheyAreAbout() throws {
        let usual = try XCTUnwrap(MultisportRace.plan(Self.athlete))
        var x = Self.athlete
        x.changeS = [90, nil]
        let quick = try XCTUnwrap(MultisportRace.plan(x))
        XCTAssertEqual(quick.changes[0].valueS, 90)
        XCTAssertEqual(quick.changes[1], usual.changes[1], "the other change keeps its usual time")
        XCTAssertEqual(quick.legs[0].time, usual.legs[0].time)
        XCTAssertEqual(usual.finish!.valueS - quick.finish!.valueS, usual.changes[0].valueS - 90, accuracy: 0.001)

        x = Self.athlete; x.wetsuit = true
        let suit = try XCTUnwrap(MultisportRace.plan(x)?.legs[0])
        XCTAssertEqual(suit.time!.valueS / usual.legs[0].time!.valueS, 0.97, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(suit.time!.highS, usual.legs[0].time!.valueS, "it may also bring nothing")
        x.poolSwim = true
        let pool = try XCTUnwrap(MultisportRace.plan(x)?.legs[0])
        XCTAssertEqual(pool.time!.valueS, usual.legs[0].time!.valueS, accuracy: 0.001, "no wetsuit in a pool")
        XCTAssertLessThan(pool.time!.highS, usual.legs[0].time!.highS, "and no way around the buoys")
    }

    func testTheRunTakesTheHourItFallsInto() throws {
        // Cool until the third hour, then hot: the Olympic run starts after about two hours.
        let cool = RaceConditions(temperatureC: 12, dewPointC: 6), hot = RaceConditions(temperatureC: 33, dewPointC: 20)
        var x = Self.athlete
        x.weather = RaceWeather(kind: .forecast, hours: [cool, cool, hot, hot])
        let late = try XCTUnwrap(MultisportRace.plan(x))
        x.weather = RaceWeather(kind: .forecast, hours: [hot, cool, cool, cool])
        let early = try XCTUnwrap(MultisportRace.plan(x))
        XCTAssertGreaterThan(late.legs[2].time!.valueS, early.legs[2].time!.valueS * 1.02)
        XCTAssertEqual(late.heat, early.heat, "eating and drinking go by the hottest hour")
    }

    func testTheDaysAroundTheRace() throws {
        for f in Format.allCases {
            var x = Self.athlete; x.format = f; x.startMinute = 9 * 60; x.travelMinutes = 30
            let plan = try XCTUnwrap(MultisportRace.plan(x))
            XCTAssertEqual(plan.week.filter { $0.kind == .practiseChanges }.map(\.daysBefore), [4], "\(f)")
            XCTAssertEqual(plan.week.map(\.daysBefore), plan.week.map(\.daysBefore).sorted(by: >), "\(f)")
            let place = try XCTUnwrap(plan.day.first { $0.kind == .setUpPlace }), leave = try XCTUnwrap(plan.day.first { $0.kind == .leave })
            XCTAssertGreaterThanOrEqual(place.offset, leave.offset + 30, "there before the place is set up")
            XCTAssertEqual(plan.day.map(\.offset), plan.day.map(\.offset).sorted())
            XCTAssertNotNil(plan.basics)
        }
        func hardDay(_ f: Format) throws -> Int {
            var x = Self.athlete; x.format = f
            return try XCTUnwrap(MultisportRace.plan(x)).recovery.firstHardDay
        }
        let days = try [Format.triSprint, .triOlympic, .triHalf, .triFull].map(hardDay)
        XCTAssertEqual(days, days.sorted())
        XCTAssertGreaterThanOrEqual(days[3], RaceRecovery.after(sport: .running, seconds: 4 * 3_600).firstHardDay)
    }

    func testAGoalsAnswersReachTheRace() throws {
        var profile = AthleteProfile(computedFor: Self.start)
        profile.criticalPower = StudioEstimate(value: 230, basis: .personal)
        var race = RaceSetup(known: RunReference(distanceM: 10_000, seconds: 2_880), position: .aeroBars)
        race.swimPace100S = 100; race.firstChangeS = 120; race.wetsuit = true
        let goal = StudioGoal(id: "t", kind: .race, multisport: StudioMultisport(format: .triOlympic), race: race)
        let x = try XCTUnwrap(MultisportRaceInput(goal: goal, profile: profile, weightKg: 75))
        XCTAssertEqual(x.swimThreshold?.value, 1)
        XCTAssertEqual(x.rider?.position, .aeroBars)
        XCTAssertNotNil(MultisportRace.plan(x)?.finish)
        // A speed learned in the pool goes before the typed one.
        profile.criticalSwimSpeed = StudioEstimate(value: 1.2, basis: .personal)
        XCTAssertEqual(MultisportRaceInput(goal: goal, profile: profile, weightKg: 75)?.swimThreshold?.value, 1.2)
        XCTAssertNil(MultisportRaceInput(goal: StudioGoal(id: "r", kind: .race, family: .running), profile: profile, weightKg: 75))
        // The answers survive storing.
        let back = try JSONDecoder().decode(StudioGoal.self, from: JSONEncoder().encode(goal))
        XCTAssertEqual(back.race, race)
    }
}
