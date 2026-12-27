import XCTest
@testable import StrandTraining

/// Synthetic courses for all endurance tests: a straight line north, one point every `step` metres.
enum TestCourse {
    static let metresPerDegree = 6_371_000.0 * .pi / 180

    static func points(_ lengthM: Double, step: Double = 20, lat: Double = 47,
                       height: (Double) -> Double?) -> [CoursePoint] {
        stride(from: 0, through: lengthM, by: step).map {
            CoursePoint(lat: lat + $0 / metresPerDegree, lon: 11, elevationM: height($0))
        }
    }

    static func route(_ lengthM: Double, step: Double = 20, height: (Double) -> Double?) -> CourseRoute {
        try! CourseRoute.build(points(lengthM, step: step, height: height))
    }

    /// Flat, a climb of `gain` over `length` starting at `start`, flat again.
    static func ramp(start: Double, length: Double, gain: Double) -> (Double) -> Double {
        { d in 500 + gain * min(1, max(0, (d - start) / length)) }
    }
}

final class EnduranceCourseTests: XCTestCase {

    // MARK: Building

    func testEmptyAndTinyCoursesAreRefusedByName() {
        func error(_ p: [CoursePoint]) -> CourseRouteError? {
            do { _ = try CourseRoute.build(p); return nil } catch { return error as? CourseRouteError }
        }
        XCTAssertEqual(error([]), .empty)
        XCTAssertEqual(error([CoursePoint(lat: 0, lon: 0), CoursePoint(lat: .nan, lon: 3), CoursePoint(lat: 91, lon: 3)]),
                       .empty)
        XCTAssertEqual(error([CoursePoint(lat: 47, lon: 11)]), .tooShort)
        XCTAssertEqual(error(Array(repeating: CoursePoint(lat: 47, lon: 11, elevationM: 5), count: 50)), .tooShort)
        XCTAssertEqual(error([CoursePoint(lat: 47, lon: 11), CoursePoint(lat: -40, lon: 170)]), .tooLong)
        XCTAssertNil(error(TestCourse.points(120) { _ in 500 }))
    }

    func testDistanceIsTheImportersHaversine() {
        // Berlin to Munich, the haversine on a 6,371 km sphere evaluated outside this code.
        XCTAssertEqual(CourseGeo.distanceM(CoursePoint(lat: 52.52, lon: 13.405), CoursePoint(lat: 48.137, lon: 11.575)),
                       504_337.899, accuracy: 0.01)
        XCTAssertEqual(CourseGeo.bearingDeg(CoursePoint(lat: 0, lon: 10), CoursePoint(lat: 0, lon: 11)), 90, accuracy: 1e-9)
        XCTAssertEqual(CourseGeo.bearingDeg(CoursePoint(lat: 1, lon: 10), CoursePoint(lat: 0, lon: 10)), 180, accuracy: 1e-9)
    }

    func testLengthAndAscentFollowTheInput() {
        for gain in [0.0, 100, 400] {
            let r = TestCourse.route(10_000, height: TestCourse.ramp(start: 2_000, length: 5_000, gain: gain))
            XCTAssertEqual(r.lengthM, 10_000, accuracy: 1)
            XCTAssertEqual(r.ascentM, gain, accuracy: 1)
            XCTAssertEqual(r.descentM, 0, accuracy: 0.5)
            XCTAssertEqual(r.elevation, .complete)
        }
    }

    func testNoiseIsNotAscentAndAnUphillStaysOne() {
        // Barometer noise of two metres on a 4 percent slope.
        let r = TestCourse.route(5_000) { 100 + 0.04 * $0 + (Int($0 / 20) % 2 == 0 ? 1.0 : -1.0) }
        XCTAssertEqual(r.ascentM, 200, accuracy: 6)
        let mid = r.samples[r.samples.count / 2].gradient
        XCTAssertEqual(mid, 0.04, accuracy: 0.006)
        let flat = TestCourse.route(5_000) { 100 + (Int($0 / 20) % 2 == 0 ? 1.0 : -1.0) }
        XCTAssertEqual(flat.ascentM, 0, accuracy: 0.01)
    }

    func testMissingElevationIsSaidNotGuessed() {
        for h: (Double) -> Double? in [{ _ in nil }, { _ in 0 }, { $0 < 5_000 ? 100 : nil }] {
            let r = TestCourse.route(10_000, height: h)
            XCTAssertEqual(r.elevation, .missing)
            XCTAssertFalse(r.hasElevation)
            XCTAssertNil(r.highestM); XCTAssertNil(r.meanElevationM)
            XCTAssertTrue(CourseSections.climbs(r, sport: .cycling).isEmpty)
            XCTAssertEqual(r.lengthM, 10_000, accuracy: 1)
        }
        // A short gap is filled along the slope.
        let filled = TestCourse.route(10_000) { $0 > 4_000 && $0 < 5_000 ? nil : 0.05 * $0 + 10 }
        XCTAssertEqual(filled.elevation, .filled)
        XCTAssertEqual(filled.ascentM, 500, accuracy: 2)
    }

    func testAJumpOfTheReceiverIsDropped() {
        var p = TestCourse.points(5_000) { _ in 100 }
        p[60].lon += 0.05                                    // about 3.8 km to the side and back
        let r = try! CourseRoute.build(p)
        XCTAssertEqual(r.lengthM, 5_000, accuracy: 2)
        XCTAssertEqual(r.droppedPoints, 1)
    }

    func testAWildHeightIsNotAClimb() {
        let r = TestCourse.route(5_000, step: 25) { $0 == 2_500 ? 400 : 100 }
        XCTAssertLessThan(r.ascentM, 1)
    }

    func testLongCoursesStayBounded() {
        let r = TestCourse.route(400_000, step: 100) { 100 + 50 * sin($0 / 3_000) }
        XCTAssertLessThanOrEqual(r.samples.count, CourseRoute.maximumSamples)
        XCTAssertEqual(r.samples.last!.distanceM, r.lengthM)
    }

    func testDateLineCourse() throws {
        let r = try CourseRoute.build([CoursePoint(lat: -17, lon: 179.99, elevationM: 3),
                                       CoursePoint(lat: -17, lon: -179.99, elevationM: 3)])
        XCTAssertEqual(r.lengthM, 2_127, accuracy: 5)
        XCTAssertTrue(r.samples.allSatisfy { abs($0.lon) > 179.9 })
    }

    // MARK: Climbs

    func testOneClimbIsFoundWhereItIs() {
        for (length, gain) in [(2_000.0, 120.0), (5_000, 300), (12_000, 960)] {
            let r = TestCourse.route(length + 8_000, height: TestCourse.ramp(start: 4_000, length: length, gain: gain))
            let c = CourseSections.climbs(r, sport: .cycling)
            XCTAssertEqual(c.count, 1)
            XCTAssertEqual(c[0].startM, 4_000, accuracy: 60)
            XCTAssertEqual(c[0].endM, 4_000 + length, accuracy: 60)
            XCTAssertEqual(c[0].gainM, gain, accuracy: 4)
        }
    }

    func testCategoriesFollowThePublishedThresholds() {
        // Strava and Garmin: length in metres times gradient in percent.
        XCTAssertEqual(ClimbGrade.cycling(lengthM: 1_000, gradient: 0.07), .uncategorised)
        XCTAssertEqual(ClimbGrade.cycling(lengthM: 2_000, gradient: 0.05), .category4)
        XCTAssertEqual(ClimbGrade.cycling(lengthM: 4_000, gradient: 0.05), .category3)
        XCTAssertEqual(ClimbGrade.cycling(lengthM: 6_000, gradient: 0.07), .category2)
        XCTAssertEqual(ClimbGrade.cycling(lengthM: 10_000, gradient: 0.07), .category1)
        XCTAssertEqual(ClimbGrade.cycling(lengthM: 13_800, gradient: 0.081), .beyondCategory)
    }

    func testQualificationMatchesNavigo() {
        // navigo's own test (MIT): of these six length and height pairs only 0.8 km with 48 m counts.
        let pairs = [(0.4, 40.0), (0.5, 14), (0.8, 48), (1.0, 20), (0.6, 18), (1.1, 33)]
        XCTAssertEqual(pairs.filter { CourseSections.qualifiesForCycling(lengthM: $0.0 * 1_000,
                                                                         gradient: $0.1 / ($0.0 * 1_000)) }.map(\.0), [0.8])
    }

    func testAShortDipDoesNotSplitButALongFlatDoes() {
        func climb(gap: Double, drop: Double) -> Int {
            let r = TestCourse.route(9_000 + gap) { d in
                if d < 1_000 { return 200 }
                if d < 4_000 { return 200 + 0.06 * (d - 1_000) }
                if d < 4_000 + gap { return 380 - drop * (d - 4_000) / gap }
                return min(380 - drop + 0.06 * (d - 4_000 - gap), 560 - drop)
            }
            return CourseSections.climbs(r, sport: .cycling).count
        }
        XCTAssertEqual(climb(gap: 150, drop: 3), 1)
        XCTAssertEqual(climb(gap: 2_000, drop: 0), 2)
        XCTAssertEqual(climb(gap: 500, drop: 40), 2)
    }

    func testRunnersSeeHillsCyclistsDoNot() {
        let r = TestCourse.route(3_000, height: TestCourse.ramp(start: 1_000, length: 300, gain: 21))
        XCTAssertTrue(CourseSections.climbs(r, sport: .cycling).isEmpty)
        XCTAssertEqual(CourseSections.climbs(r, sport: .running).map(\.grade), [.moderate])
        XCTAssertEqual(ClimbGrade.running(gradient: 0.17), .verySteep)
    }

    // MARK: Sections

    func testSectionsCoverTheCourseWithoutGaps() {
        let shapes: [(Double) -> Double?] = [
            { 300 + 200 * sin($0 / 2_000) }, { _ in nil }, { _ in 50 }, { 100 + 0.3 * $0 }, { 9_000 - 0.4 * $0 },
            TestCourse.ramp(start: 100, length: 2_000, gain: 150),
        ]
        for h in shapes { for sport in CourseSport.allCases {
            let r = TestCourse.route(18_000, height: h), s = CourseSections.sections(r, sport: sport)
            XCTAssertEqual(s.first?.startM, 0)
            XCTAssertEqual(s.last?.endM ?? 0, r.lengthM, accuracy: 0.001)
            for (a, b) in zip(s, s.dropFirst()) { XCTAssertEqual(a.endM, b.startM) }
            XCTAssertEqual(s.map(\.id), Array(s.indices))
        } }
    }

    func testAHillHasAClimbAndADescent() {
        let r = TestCourse.route(10_000) { d in 100 + max(0, 200 - abs(d - 5_000) * 0.08) }
        let s = CourseSections.sections(r, sport: .running)
        XCTAssertEqual(s.map(\.kind), [.rolling, .climb, .descent, .rolling])
        XCTAssertEqual(s[2].descentM, 200, accuracy: 6)
    }

    func testTerrainWithoutAMarkCostsNothing() {
        let marks = [TerrainMark(startM: 3_000, endM: 2_000, difficulty: .technical),
                     TerrainMark(startM: 2_500, endM: 2_600, difficulty: .veryTechnical)]
        XCTAssertEqual(CourseSections.terrainSurcharge([], at: 10), 0)
        XCTAssertEqual(CourseSections.terrainSurcharge(marks, at: 1_999), 0)
        XCTAssertEqual(CourseSections.terrainSurcharge(marks, at: 2_100), 0.15)
        XCTAssertEqual(CourseSections.terrainSurcharge(marks, at: 2_550), 0.30)
        let r = TestCourse.route(8_000) { _ in 100 }
        XCTAssertEqual(CourseSections.sections(r, sport: .trail, terrain: marks).map(\.terrain), [.veryTechnical, nil])
        XCTAssertTrue(CourseSections.sections(r, sport: .trail).allSatisfy { $0.terrain == nil })
    }
}
