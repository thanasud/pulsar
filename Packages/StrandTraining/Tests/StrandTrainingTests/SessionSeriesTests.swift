import XCTest
@testable import StrandTraining

/// Measured series on their 1 Hz grid, what of them is stored, and the counted lengths of a pool swim.
final class SessionSeriesTests: XCTestCase {

    private func series(_ kind: MeasuredKind = .power, _ source: MeasureSource = .bluetooth, _ from: Int,
                        _ values: [Double?]) -> SessionSeries {
        SessionSeries(kind: kind, source: source, grid: SecondGrid(firstTs: from, values: values))
    }

    func testReadingsBecomeOneValueASecondWithHolesWhereNothingWasMeasured() throws {
        let s = try XCTUnwrap(SessionSeries(kind: .power, source: .bluetooth, samples: [
            .init(ts: 103.2, value: 300), .init(ts: 100.1, value: 200), .init(ts: 100.6, value: 220),
            .init(ts: 101, value: 65_535), .init(ts: 101.5, value: .nan),
        ]))
        XCTAssertEqual(s.grid.firstTs, 100)
        XCTAssertEqual(s.grid.values, [210, nil, nil, 300])
        XCTAssertEqual(s.grid.measuredSeconds, 2)
        XCTAssertNil(SessionSeries(kind: .power, source: .file, samples: [.init(ts: 100, value: 9_999)]))
        let eightyHoursLater: Double = 100 + 80 * 3_600
        XCTAssertNil(SessionSeries(kind: .power, source: .file, samples: [
            .init(ts: 100, value: 1), .init(ts: eightyHoursLater, value: 1)]), "a broken clock must not fill memory")
    }

    func testEveryKindSurvivesStorageAtItsOwnPrecision() throws {
        let values: [MeasuredKind: [Double?]] = [
            .power: [0, nil, 2_500], .runningPower: [312, nil, 0], .cadence: [90.5, nil, 184.2],
            .speed: [3.47, nil, 39.99], .altitude: [-412.4, nil, 6_499.8], .groundContact: [243.6, nil, 999.9],
            .verticalOscillation: [8.7, nil, 40], .stepLength: [1.234, nil, 0.05],
        ]
        for kind in MeasuredKind.allCases {
            let s = series(kind, .file, 1_700_000_000, try XCTUnwrap(values[kind]))
            let back = try XCTUnwrap(SessionSeries(kind: kind, source: .file, firstTs: 1_700_000_000, packed: s.packed))
            for (a, b) in zip(s.grid.values, back.grid.values) {
                XCTAssertEqual(a == nil, b == nil)
                if let a, let b { XCTAssertEqual(a, b, accuracy: 0.51 / kind.scale, "\(kind)") }
            }
        }
        XCTAssertNil(SessionSeries(kind: .power, source: .file, firstTs: 1, packed: Data([1])))
        XCTAssertNil(SessionSeries(kind: .power, source: .file, firstTs: 1, packed: Data()))
    }

    func testBestEffortFindsTheHardestStretchAndIgnoresOnesFullOfHoles() throws {
        var values = [Double?](repeating: 100, count: 600)
        for i in 200..<260 { values[i] = 300 }
        for i in 400..<460 { values[i] = i % 10 == 0 ? 900 : nil }
        let grid = SecondGrid(firstTs: 1_000, values: values)
        let best = try XCTUnwrap(grid.best(seconds: 60))
        XCTAssertEqual(best.mean, 300, accuracy: 1e-6)
        XCTAssertEqual(best.startTs, 1_200)
        XCTAssertEqual(try XCTUnwrap(grid.best(seconds: 60, from: 1_260)).mean, 100, accuracy: 20)
        XCTAssertNil(grid.best(seconds: 601))
    }

    func testOfTwoSourcesTheFullerOneCountsAndOtherwiseTheOneClosestToTheSensor() {
        let live = series(.power, .bluetooth, 0, [Double?](repeating: 200, count: 1_000))
        let file = series(.power, .file, 0, [Double?](repeating: 201, count: 1_010))
        XCTAssertEqual(SessionSeries.better(live, file), live)
        XCTAssertEqual(SessionSeries.better(file, live), live)
        let lost = series(.power, .bluetooth, 0, [Double?](repeating: 200, count: 400))
        XCTAssertEqual(SessionSeries.better(lost, file), file)
    }

    func testTwoPartsJoinWithoutInventingTheBreak() throws {
        let joined = try XCTUnwrap(series(.power, .file, 10, [1, 2]).joined(with: series(.power, .file, 14, [5])))
        XCTAssertEqual(joined.grid.firstTs, 10)
        XCTAssertEqual(joined.grid.values, [1, 2, nil, nil, 5])
        XCTAssertNil(series(.power, .file, 10, [1]).joined(with: series(.cadence, .file, 11, [1])))
    }

    func testSwimLengthsAddUpWithSwolfAndRests() throws {
        let swim = try XCTUnwrap(PoolSwim([
            PoolLength(startTs: 100, seconds: 25, meters: 25, strokes: 18, style: .freestyle),
            PoolLength(startTs: 125, seconds: 27, meters: 25, strokes: 20, style: .freestyle),
            PoolLength(startTs: 172, seconds: 35, meters: 25, strokes: nil, style: .breaststroke),
            PoolLength(startTs: 210, seconds: 1, meters: 25),
        ]))
        XCTAssertEqual(swim.lengths, 3, "a length in one second is a counting error")
        XCTAssertEqual(swim.meters, 75)
        XCTAssertEqual(swim.swimSeconds, 87)
        XCTAssertEqual(swim.restSeconds, 20)
        XCTAssertEqual(swim.secondsPer100, 116, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(swim.swolf), 45, accuracy: 1e-9)       // (43 + 47) / 2
        XCTAssertEqual(swim.styles.map(\.style), [.freestyle, .breaststroke])
        XCTAssertNil(swim.styles[1].swolf)
        let twoPools = try XCTUnwrap(PoolSwim([PoolLength(startTs: 1, seconds: 25, meters: 25, strokes: 18),
                                               PoolLength(startTs: 30, seconds: 50, meters: 50, strokes: 36)]))
        XCTAssertNil(twoPools.swolf, "SWOLF of two pools is no number")
        XCTAssertNil(PoolSwim([]))
    }
}
