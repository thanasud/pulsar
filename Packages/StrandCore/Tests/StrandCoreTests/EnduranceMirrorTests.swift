import XCTest
import StrandAnalytics
@testable import StrandCore
@testable import StrandTraining

/// StrandTraining cannot import StrandAnalytics, so its endurance models carry small copies of two rules. These tests
/// hold each copy to its original.
final class EnduranceMirrorTests: XCTestCase {

    func testGradientsAreTheRecordedRunsRule() {
        var d: [Double] = [0], e: [Double] = [300]
        for i in 1..<400 {
            d.append(d[i - 1] + 5 + Double(i * 37 % 60))
            e.append(e[i - 1] + 6 * sin(Double(i) / 9) + Double(i * 13 % 7) - 3)
        }
        XCTAssertEqual(CourseGeo.grades(distancesM: d, elevationsM: e), ElevationProfile.grades(distancesM: d, elevationsM: e))
        XCTAssertEqual(CourseGeo.grades(distancesM: [], elevationsM: []), [])
        XCTAssertEqual(CourseGeo.grades(distancesM: [0], elevationsM: [4]), ElevationProfile.grades(distancesM: [0], elevationsM: [4]))
    }

    /// Up to the half marathon the course model and the running planner's anchor give one time for one effort.
    func testRaceTimeFromCriticalSpeedMatchesTheRunningPlanner() throws {
        for cs in [2.6, 3.4, 4.5] { for m in [5_000.0, 10_000, 21_097.5] {
            let ref = try XCTUnwrap(RunReference.criticalSpeed(StudioEstimate(value: cs, basis: .personal)))
            let mine = try XCTUnwrap(RunTime.predict(distanceM: m, from: ref)).valueS
            let anchor = RunAnchor.Performance(day: "", meters: cs * 1_800, seconds: 1_800, source: .test)
            XCTAssertEqual(mine, RunAnchor.riegelSeconds(from: anchor, toMeters: m), accuracy: 0.01)
        } }
    }
}
