import XCTest
@testable import StrandAnalytics

final class SeriesDirectionTests: XCTestCase {
    func testTooFewValuesSayNothing() {
        XCTAssertNil(SeriesDirection.read([]))
        XCTAssertNil(SeriesDirection.read([1, 2, 3, 4]))
        XCTAssertNil(SeriesDirection.read([1, 2, 3, 4, .nan]))
    }

    func testAClearRunHasItsDirection() {
        XCTAssertEqual(SeriesDirection.read([1, 2, 3, 4, 5]), .rising)
        XCTAssertEqual(SeriesDirection.read([82.1, 81.9, 81.95, 81.4, 81.2, 80.9, 80.7]), .falling)
    }

    /// "Last minus first" would call this a rise of 60.
    func testOneOutlierAtTheEndNamesNoDirection() {
        XCTAssertEqual(SeriesDirection.read([50, 48, 51, 49, 50, 47, 110]), .unclear)
    }

    func testFlatAndThereAndBackAreUnclear() {
        XCTAssertEqual(SeriesDirection.read(Array(repeating: 60, count: 14)), .unclear)
        XCTAssertEqual(SeriesDirection.read((0..<15).map { Double(abs($0 - 7)) }), .unclear)
    }

    /// The published worked size: n = 10 without ties has variance 125, so S = 23 is just enough and S = 21 is not.
    func testTheThresholdFollowsTheVariance() {
        // 45 pairs; each neighbour swap turns one pair around, so 11 swaps give S = 23 and 12 give S = 21.
        XCTAssertEqual(SeriesDirection.read([6, 5, 4, 3, 2, 1, 7, 8, 9, 10]), .unclear) // 15 turned: S = 15
        XCTAssertEqual(SeriesDirection.read([5, 4, 3, 2, 1, 7, 6, 8, 9, 10]), .rising)  // 11 turned: S = 23
        XCTAssertEqual(SeriesDirection.read([5, 4, 3, 2, 1, 7, 6, 9, 8, 10]), .unclear) // 12 turned: S = 21
    }

    func testALongSeriesKeepsItsDirection() {
        // Typed and in steps: the pinned older compiler gives up on this as one expression.
        let year: [Double] = (0..<2_000).map { (day: Int) -> Double in
            let x = Double(day)
            let trend: Double = 60 - x * 0.004
            return trend + sin(x) * 3
        }
        XCTAssertEqual(SeriesDirection.read(year), .falling)
    }
}
