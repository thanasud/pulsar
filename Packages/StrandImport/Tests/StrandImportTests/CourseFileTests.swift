import XCTest
@testable import StrandImport

final class CourseFileTests: XCTestCase {
    private func gpx(_ body: String) -> Data { Data("<?xml version=\"1.0\"?><gpx version=\"1.1\">\(body)</gpx>".utf8) }

    func testReadsATrackAndAPlannedRouteWithoutTimes() throws {
        let track = try XCTUnwrap(CourseFile.read(gpx("<trk><trkseg><trkpt lat=\"48\" lon=\"11\"><ele>500</ele></trkpt><trkpt lat=\"48.01\" lon=\"11\"/></trkseg></trk>")))
        XCTAssertEqual(track.points.map(\.elevationM), [500, nil])
        let route = try XCTUnwrap(CourseFile.read(gpx("<rte><rtept lat=\"1\" lon=\"2\"/><rtept lat=\"1.1\" lon=\"2\"/><rtept lat=\"1.2\" lon=\"2\"/></rte>")))
        XCTAssertEqual(route.points.map(\.lat), [1, 1.1, 1.2])
    }

    func testWaypointsAloneOrAnotherFileAreNoCourse() {
        XCTAssertNil(CourseFile.read(gpx("<wpt lat=\"1\" lon=\"2\"/><wpt lat=\"1.1\" lon=\"2\"/>")))
        XCTAssertNil(CourseFile.read(Data("hello".utf8)))
    }
}
