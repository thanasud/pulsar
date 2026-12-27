import StrandTraining
import XCTest
@testable import StrandImport

/// The measured series and pool lengths of a FIT file. Fields, scales and "invalid" markers from the public FIT profile.
final class FitSeriesTests: XCTestCase {

    private static let start: UInt32 = 1_000_000                       // FIT seconds
    private static let unix = 631_065_600 + 1_000_000

    /// A FIT file from definitions and records: `(global message, [(field, size)], [[raw values]])`.
    private func file(_ messages: [(global: Int, fields: [(Int, Int)], rows: [[UInt32]])]) -> Data {
        var body: [UInt8] = []
        func put(_ v: UInt32, _ size: Int) { for k in 0..<size { body.append(UInt8((v >> (8 * UInt32(k))) & 0xFF)) } }
        for (local, m) in messages.enumerated() {
            body += [UInt8(0x40 | local), 0, 0, UInt8(m.global & 0xFF), UInt8(m.global >> 8), UInt8(m.fields.count)]
            for (num, size) in m.fields { body += [UInt8(num), UInt8(size), 0x02] }
            for row in m.rows {
                body.append(UInt8(local))
                for (v, field) in zip(row, m.fields) { put(v, field.1) }
            }
        }
        var out: [UInt8] = [12, 0x10, 0, 0]
        let size = UInt32(body.count)
        out += (0..<4).map { UInt8((size >> (8 * UInt32($0))) & 0xFF) }
        out += Array(".FIT".utf8)
        return Data(out + body + [0, 0])
    }

    private func session(sport: UInt32, extra: [(Int, Int, UInt32)] = [])
        -> (global: Int, fields: [(Int, Int)], rows: [[UInt32]]) {
        (18, [(2, 4), (5, 1), (7, 4)] + extra.map { ($0.0, $0.1) },
         [[Self.start, sport, 60_000] + extra.map(\.2)])
    }

    private func series(_ data: Data) throws -> [MeasuredKind: SessionSeries] {
        let activity = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "a.fit").activity)
        return Dictionary(uniqueKeysWithValues: activity.series.map { ($0.kind, $0) })
    }

    func testARideKeepsPowerCadenceSpeedAndHeight() throws {
        let data = file([session(sport: 2), (20, [(253, 4), (7, 2), (4, 1), (53, 1), (6, 2), (2, 2)], [
            [Self.start, 250, 90, 64, 8_333, 2_600],
            [Self.start + 1, 0xFFFF, 0xFF, 0xFF, 0xFFFF, 0xFFFF],
            [Self.start + 2, 0, 0, 0, 9_000, 2_605],
        ])])
        let s = try series(data)
        XCTAssertEqual(s[.power]?.source, .file)
        XCTAssertEqual(s[.power]?.grid.firstTs, Self.unix)
        XCTAssertEqual(s[.power]?.grid.values, [250, nil, 0], "coasting is zero watts, a missing value is not")
        XCTAssertEqual(s[.cadence]?.grid.values, [90.5, nil, 0])
        XCTAssertEqual(s[.speed]?.grid.values, [8.333, nil, 9])
        XCTAssertEqual(s[.altitude]?.grid.values, [20, nil, 21])
        XCTAssertNil(s[.runningPower])
    }

    func testOnFootPowerIsRunningPowerAndStridesBecomeSteps() throws {
        let data = file([session(sport: 1), (20, [(253, 4), (7, 2), (4, 1), (73, 4), (78, 4), (41, 2), (39, 2), (85, 2)], [
            [Self.start, 280, 88, 3_500, 3_000, 2_450, 92, 11_900],
        ])])
        let s = try series(data)
        XCTAssertNil(s[.power])
        XCTAssertEqual(s[.runningPower]?.grid.values, [280])
        XCTAssertEqual(s[.cadence]?.grid.values, [176])
        XCTAssertEqual(s[.speed]?.grid.values, [3.5])
        XCTAssertEqual(s[.altitude]?.grid.values, [100])
        XCTAssertEqual(s[.groundContact]?.grid.values, [245])
        XCTAssertEqual(try XCTUnwrap(s[.verticalOscillation]?.grid.values[0]), 0.92, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(s[.stepLength]?.grid.values[0]), 1.19, accuracy: 1e-9)
    }

    func testAPoolSwimKeepsItsLengthsWithoutTheRests() throws {
        let lengths: [[UInt32]] = [
            [Self.start, 25_500, 18, 0, 1],
            [Self.start + 26, 20_000, 0xFFFF, 0xFF, 0],               // resting at the wall
            [Self.start + 46, 31_000, 0xFFFF, 2, 1],
        ]
        let data = file([(101, [(2, 4), (3, 4), (5, 2), (7, 1), (12, 1)], lengths),
                         session(sport: 5, extra: [(44, 2, 2_500)]),
                         (20, [(253, 4), (4, 1)], [[Self.start, 30]])])
        let activity = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "swim.fit").activity)
        let t = Double(Self.unix)
        XCTAssertEqual(activity.poolLengths, [
            PoolLength(startTs: t, seconds: 25.5, meters: 25, strokes: 18, style: .freestyle),
            PoolLength(startTs: t + 46, seconds: 31, meters: 25, strokes: nil, style: .breaststroke),
        ])
        XCTAssertEqual(activity.poolLengths.first?.swolf, 43.5)
        XCTAssertTrue(activity.series.isEmpty, "strokes a minute are not pedal turns")
    }

    func testWithoutAPoolLengthThereAreNoLengths() throws {
        let data = file([(101, [(2, 4), (3, 4), (12, 1)], [[Self.start, 25_000, 1]]), session(sport: 5)])
        let activity = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "swim.fit").activity)
        XCTAssertTrue(activity.poolLengths.isEmpty)
    }
}
