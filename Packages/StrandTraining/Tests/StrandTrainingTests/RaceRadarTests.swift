import XCTest
@testable import StrandTraining

/// The radar of a race: what it asks for, what the sessions show, and an empty spoke wherever they do not show it.
final class RaceRadarTests: XCTestCase {

    private let today = "2026-12-20"
    private func day(_ back: Int) -> String { PlannedWeek.addDays(today, -back) }

    private func session(_ back: Int, _ family: PlannedDay.Family, minutes: Int, distanceM: Double? = nil,
                         startOffset: Int = 0, heart: Double? = nil, series: [MeasuredKind: Double] = [:],
                         lengths: [PoolLength] = []) -> RadarSession {
        let start = 1_800_000_000 - back * 86_400 + startOffset, s = minutes * 60
        func grid(_ v: Double) -> SecondGrid { SecondGrid(firstTs: start, values: Array(repeating: v, count: s)) }
        return RadarSession(day: day(back), trace: SessionTrace(family: family, startTs: start, endTs: start + s,
                                                                heartRate: heart.map(grid), series: series.mapValues(grid)),
                            distanceM: distanceM, lengths: lengths)
    }

    private func value(_ r: Result<RadarMeasurement, RadarGap>?) -> Double? {
        if case .success(let m)? = r { return m.value } else { return nil }
    }
    private func gap(_ r: Result<RadarMeasurement, RadarGap>?) -> RadarGap? {
        if case .failure(let g)? = r { return g } else { return nil }
    }

    func testEverySportHasFiveAxes() {
        for sport in RadarSport.allCases { XCTAssertEqual(Set(sport.axes).count, 5, "\(sport)") }
    }

    /// The two measured points of Smyth and Muniz-Pumares 2020 and the full threshold of a short race.
    func testTheShareOfThresholdFollowsThePublishedPoints() {
        XCTAssertEqual(RaceRadar.raceShare(seconds: 150 * 60), 0.930, accuracy: 1e-12)
        XCTAssertEqual(RaceRadar.raceShare(seconds: 360 * 60), 0.789, accuracy: 1e-12)
        XCTAssertEqual(RaceRadar.raceShare(seconds: 1_200), 1)
        var last = 2.0
        for minutes in stride(from: 30, through: 3_000, by: 30) {
            let share = RaceRadar.raceShare(seconds: Double(minutes) * 60)
            XCTAssertLessThanOrEqual(share, last)
            last = share
        }
    }

    func testAFasterTargetAsksForMoreAndAFiveKilometreRaceForLessThanItsPace() throws {
        func threshold(_ seconds: Double, _ m: Double) -> Double {
            RaceRadar.needs(RadarRace(sport: .running, seconds: seconds, distanceM: m))[.threshold] ?? 0
        }
        XCTAssertGreaterThan(threshold(3 * 3_600, 42_195), threshold(4 * 3_600, 42_195))
        XCTAssertEqual(threshold(9_000, 42_195), 42_195 / 9_000 / 0.93, accuracy: 1e-9)
        // 5 km in 20 minutes is run above threshold; the two-parameter model takes the reserve off.
        XCTAssertLessThan(threshold(1_200, 5_000), 5_000.0 / 1_200)
        XCTAssertNil(RaceRadar.needs(RadarRace(sport: .cycling, seconds: 3_600, distanceM: 40_000))[.threshold],
                     "without the course in watts nobody knows")
    }

    func testAnAxisWithoutDataHasAReasonAndNoValue() {
        let now = RaceRadar.measure(.cycling, sessions: [session(3, .cycling, minutes: 60)], athlete: RadarAthlete(), today: today)
        XCTAssertEqual(gap(now[.threshold]), .notMeasured)
        XCTAssertEqual(gap(now[.volume]), .tooLittle, "one ride is no week")
        XCTAssertEqual(value(now[.longest]), 3_600)
        XCTAssertEqual(gap(now[.durability]), .notMeasured)
        let race = RadarRace(sport: .cycling, seconds: 5 * 3_600, distanceM: 150_000, watts: 180)
        let picture = RaceRadar.read(race, now: now)
        XCTAssertEqual(picture.axes.map(\.axis), RadarSport.cycling.axes)
        for axis in picture.axes { XCTAssertEqual(axis.ratio == nil, axis.gap != nil, "\(axis.axis)") }
        XCTAssertEqual(picture.focus, .longest)
    }

    func testAShortRaceLeavesEnduranceUnderFatigueOut() {
        let race = RadarRace(sport: .running, seconds: 1_500, distanceM: 5_000)
        let picture = RaceRadar.read(race, now: [.durability: .success(RadarMeasurement(value: 0.8))])
        XCTAssertEqual(picture.axes.first { $0.axis == .durability }?.gap, .notForThisRace)
        XCTAssertNil(picture.focus)
    }

    func testVolumeAndLongestCountOnlyThisSportAndTheRightWeeks() {
        let sessions = [session(1, .running, minutes: 60), session(8, .running, minutes: 90), session(15, .running, minutes: 50),
                        session(30, .running, minutes: 100), session(50, .running, minutes: 200), session(2, .cycling, minutes: 300)]
        let now = RaceRadar.measure(.running, sessions: sessions, athlete: RadarAthlete(criticalSpeed: 3.6), today: today)
        XCTAssertEqual(value(now[.volume]), 200 * 60 / 4)
        XCTAssertEqual(value(now[.longest]), 100 * 60)
        XCTAssertEqual(value(now[.threshold]), 3.6)
    }

    func testTheCeilingNeedsAHardPulse() {
        func ceiling(_ heart: Double) -> Result<RadarMeasurement, RadarGap>? {
            RaceRadar.measure(.cycling, sessions: [session(5, .cycling, minutes: 10, heart: heart, series: [.power: 320])],
                              athlete: RadarAthlete(maxHeartRate: 190), today: today)[.ceiling]
        }
        XCTAssertEqual(value(ceiling(180)), 320)
        XCTAssertEqual(gap(ceiling(140)), .tooLittle)
    }

    func testARunStraightAfterARideCountsForTheTriathlon() {
        let ride = session(4, .cycling, minutes: 60), brick = session(4, .running, minutes: 20, distanceM: 4_200, startOffset: 3_900)
        let fresh = session(6, .running, minutes: 20, distanceM: 5_000)
        let now = RaceRadar.measure(.triathlon, sessions: [ride, brick, fresh], athlete: RadarAthlete(), today: today)
        XCTAssertEqual(value(now[.runOffBike]) ?? 0, 3.5, accuracy: 1e-9)
    }

    func testTheEarlierPictureShowsOnlyBeyondTheNoise() {
        let race = RadarRace(sport: .running, seconds: 3 * 3_600, distanceM: 42_195)
        func read(_ before: Double) -> RadarReading? {
            RaceRadar.read(race, now: [.threshold: .success(RadarMeasurement(value: 3.6))],
                           before: [.threshold: .success(RadarMeasurement(value: before))]).axes.first
        }
        XCTAssertNil(read(3.55)?.before)
        XCTAssertNotNil(read(3.3)?.before)
    }

    /// The biggest gap steers, unless the race is too close for it to move.
    func testTheFocusWeighsTheGapWithTheTimeLeft() {
        let race = RadarRace(sport: .running, seconds: 3 * 3_600, distanceM: 42_195)
        let needs = RaceRadar.needs(race)
        let now: [RadarAxis: Result<RadarMeasurement, RadarGap>] = [
            .threshold: .success(RadarMeasurement(value: 0.70 * needs[.threshold]!)),
            .longest: .success(RadarMeasurement(value: 0.75 * needs[.longest]!)),
        ]
        XCTAssertEqual(RaceRadar.read(race, now: now).focus, .threshold)
        XCTAssertEqual(RaceRadar.read(race, now: now, weeksLeft: 4).focus, .longest)
    }

    func testClimbingIsReadFromSlopesNotFromTheWholeOuting() {
        func outing(_ back: Int, rate: Double) -> RadarSession {
            let start = 1_800_000_000 - back * 86_400, s = 3_600
            // Half an hour up at `rate` m/h and 15 % grade, half an hour flat.
            let altitude = (0..<s).map { Double?(500 + rate / 3_600 * Double(min($0, 1_800))) }
            let speed = (0..<s).map { Double?($0 < 1_800 ? rate / 3_600 / 0.15 : 3) }
            return RadarSession(day: day(back), trace: SessionTrace(
                family: .running, startTs: start, endTs: start + s, series: [
                    .altitude: SecondGrid(firstTs: start, values: altitude), .speed: SecondGrid(firstTs: start, values: speed)]))
        }
        for rate in [600.0, 900] {
            let now = RaceRadar.measure(.trail, sessions: [outing(3, rate: rate), outing(9, rate: rate - 100)],
                                        athlete: RadarAthlete(), today: today)
            XCTAssertEqual(value(now[.climbing]) ?? 0, rate, accuracy: 0.02 * rate)
            XCTAssertEqual(gap(now[.descending]), .notMeasured)
        }
        let one = RaceRadar.measure(.trail, sessions: [outing(3, rate: 700)], athlete: RadarAthlete(), today: today)
        XCTAssertEqual(gap(one[.climbing]), .tooLittle)
    }

    func testTheLongestSwimIsTheLongestUnbrokenOne() {
        let set = (0..<20).map { PoolLength(startTs: 1_000 + Double($0) * 25, seconds: 25, meters: 25) }
            + (0..<4).map { PoolLength(startTs: 1_600 + Double($0) * 25, seconds: 25, meters: 25) }
        let now = RaceRadar.measure(.swimming, sessions: [session(2, .swimming, minutes: 60, lengths: set)],
                                    athlete: RadarAthlete(), today: today)
        XCTAssertEqual(value(now[.longest]), 500)
        XCTAssertEqual(value(now[.sprint]), 1)
        XCTAssertEqual(gap(now[.efficiency]), .notMeasured)
    }
}
