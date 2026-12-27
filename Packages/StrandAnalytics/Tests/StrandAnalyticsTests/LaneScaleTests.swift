import XCTest
@testable import StrandAnalytics

/// The dot of a lane stands in the part its band names, whatever the ratio says.
final class LaneScaleTests: XCTestCase {
    private let own = LaneThresholds(below: 0.8, above: 1.2, wellAbove: 1.4, isPersonal: true)

    func testThePartsFillTheScale() {
        XCTAssertEqual(LaneScale.segmentWidths.count, LaneScale.bands.count)
        XCTAssertEqual(LaneScale.segmentWidths.reduce(0, +), 1, accuracy: 1e-9)
    }

    func testTheDotFollowsTheLanesOwnEdges() throws {
        XCTAssertEqual(try XCTUnwrap(LaneScale.position(ratio: 0.4, thresholds: own, band: .below)), 0.12, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(LaneScale.position(ratio: 1.0, thresholds: own, band: .usual)), 0.38, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(LaneScale.position(ratio: 1.3, thresholds: own, band: .higher)), 0.63, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(LaneScale.position(ratio: 9, thresholds: own, band: .muchHigher)), 1, accuracy: 1e-9)
    }

    /// A lane with little volume is capped at "more" even when its ratio lies far beyond.
    func testACappedLaneStaysInItsPart() throws {
        XCTAssertEqual(try XCTUnwrap(LaneScale.position(ratio: 2.5, thresholds: nil, band: .higher)), 0.74, accuracy: 1e-9)
    }

    func testNoDotWithoutARatioOrABand() {
        XCTAssertNil(LaneScale.position(ratio: nil, thresholds: own, band: .usual))
        XCTAssertNil(LaneScale.position(ratio: 1, thresholds: own, band: nil))
        XCTAssertNil(LaneScale.position(ratio: .nan, thresholds: own, band: .usual))
    }
}
