import XCTest
@testable import StrandAnalytics

/// The climb and the profile of a route stored point by point (`WorkoutRecordingTimeline.fromRoute(fixes:)`).
final class WorkoutRouteHeightsTests: XCTestCase {
    private typealias Fix = WorkoutRecordingTimeline.RouteFix

    /// One fix every 2 s, about 6 m apart; `height` per index.
    private func route(_ count: Int, height: (Int) -> Double?) -> [Fix] {
        (0..<count).map { Fix(seconds: Double($0) * 2, lat: 47 + Double($0) * 0.00005, lon: 8, heightM: height($0)) }
    }

    func testASteadyClimbIsCountedAndDrawn() throws {
        let built = WorkoutRecordingTimeline.fromRoute(fixes: route(400) { 300 + Double($0) * 0.25 }, splitLengthM: 1000)
        // Counted in steps of three metres, so the last few are still open.
        XCTAssertEqual(built.timeline.ascentM ?? 0, 99.75, accuracy: 4)
        XCTAssertEqual(built.timeline.descentM, 0)
        let series = try XCTUnwrap(RouteElevationSeries.make(samples: built.heights))
        XCTAssertFalse(series.isAbsolute)
        XCTAssertEqual(series.heights.first, 0)
        XCTAssertEqual(series.heights.last ?? 0, 99.75, accuracy: 1e-6)
        let first = try XCTUnwrap(built.timeline.splits.first)
        XCTAssertGreaterThan(first.ascentM ?? 0, 30)
    }

    func testTheStepOfALateSeaLevelIsNoClimb() {
        let plain = WorkoutRecordingTimeline.fromRoute(fixes: route(200) { _ in 120 }, splitLengthM: 1000)
        let jump = WorkoutRecordingTimeline.fromRoute(fixes: route(200) { $0 < 20 ? 120 : 310 }, splitLengthM: 1000)
        XCTAssertEqual(plain.timeline.ascentM, 0)
        XCTAssertEqual(jump.timeline.ascentM, 0)
        XCTAssertEqual(jump.timeline.descentM, 0)
        XCTAssertEqual(Set(jump.heights.compactMap(\.baroM)), [120])
    }

    func testAStepAcrossAShortGapIsNoClimbEither() {
        let before = route(30) { _ in 120 }
        let after = route(30) { _ in 270 }.map { Fix(seconds: $0.seconds + 78, lat: $0.lat, lon: $0.lon, heightM: $0.heightM) }
        let built = WorkoutRecordingTimeline.fromRoute(fixes: before + after, splitLengthM: 1000)
        XCTAssertEqual(built.timeline.ascentM, 0)
        XCTAssertEqual(Set(built.heights.compactMap(\.baroM)), [120])
    }

    func testALiftDuringAPauseIsNoClimb() {
        let before = route(50) { _ in 100 }
        let after = route(50) { _ in 160 }.map { Fix(seconds: $0.seconds + 400, lat: $0.lat, lon: $0.lon, heightM: $0.heightM) }
        let built = WorkoutRecordingTimeline.fromRoute(fixes: before + after, splitLengthM: 1000)
        XCTAssertEqual(built.timeline.ascentM, 0)
        XCTAssertEqual(built.heights.last?.segment, 1)
    }

    func testARouteWithoutABarometerHasNoClimbAtAll() {
        let built = WorkoutRecordingTimeline.fromRoute(fixes: route(50) { _ in nil }, splitLengthM: 1000)
        XCTAssertNil(built.timeline.ascentM)
        XCTAssertTrue(built.heights.isEmpty)
        XCTAssertNil(RouteElevationSeries.make(samples: built.heights))
    }
}
