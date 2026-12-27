import XCTest
@testable import WhoopProtocol

/// DX23876/noop#134: a WHOOP 4.0 v24 record holds exactly 333, 500 or 2400 ms, with bit 0 of @32 set, where it has
/// no beat. Synthetic frames only.
final class Whoop4RRStandInTests: XCTestCase {
    /// The synthetic v24 record of `HistoricalV24Tests` with its intervals, flag byte and version replaced.
    static func frame(version: UInt8 = 24, unix: Int = 1_700_000_000, hr: UInt8 = 63, rr: [Int], flag: UInt8) -> [UInt8] {
        let hex = "aa5a008e2f18000000000000f153650000000000003f0152030000000000000000dc053075"
            + "000000cdcc4c3dcdcccc3d5a657e3f00000040cdcc4c3dcdcccc3d5a657e3f504668428403"
            + "200364006400b80bb80b000000000000c25c1a88"
        var f = stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
            let a = hex.index(hex.startIndex, offsetBy: i)
            return UInt8(hex[a..<hex.index(a, offsetBy: 2)], radix: 16)!
        }
        f[5] = version
        for k in 0..<4 { f[11 + k] = UInt8((unix >> (8 * k)) & 0xFF) }
        f[21] = hr
        f[22] = UInt8(rr.count)
        for i in 0..<4 {
            let v = i < rr.count ? rr[i] : 0
            f[23 + 2 * i] = UInt8(v & 0xFF); f[24 + 2 * i] = UInt8(v >> 8)
        }
        f[32] = flag
        let length = Int(f[1]) | Int(f[2]) << 8
        let crc = crc32(Array(f[4..<length]))
        for k in 0..<4 { f[length + k] = UInt8((crc >> (8 * UInt32(k))) & 0xFF) }
        return f
    }

    private func decoded(_ frame: [UInt8]) -> ParsedFrame { parseFrame(frame, collectFields: true) }

    func testEachStandInIsLeftOutOfTheBeatsAndStaysVisible() {
        for value in [333, 500, 2400] {
            let out = decoded(Self.frame(rr: [850, value, 900], flag: 0x01))
            XCTAssertTrue(out.ok)
            XCTAssertEqual(out.parsed["rr_intervals"]?.intArrayValue, [850, 900], "\(value)")
            XCTAssertEqual(out.parsed["rr_as_read"]?.intArrayValue, [850, value, 900])
            XCTAssertEqual(out.fields.first { $0.name == "rr[1]" }?.value?.intValue, value)
        }
    }

    func testTheSameValuesWithoutTheBitAreBeats() {
        for flag: UInt8 in [0x00, 0xFE] {
            let out = decoded(Self.frame(rr: [333, 500, 2400], flag: flag))
            XCTAssertEqual(out.parsed["rr_intervals"]?.intArrayValue, [333, 500, 2400])
            XCTAssertNil(out.parsed["rr_as_read"])
        }
    }

    func testOtherIntervalsOfAFlaggedRecordAreBeats() {
        let out = decoded(Self.frame(rr: [334, 499, 501, 2399], flag: 0xFF))
        XCTAssertEqual(out.parsed["rr_intervals"]?.intArrayValue, [334, 499, 501, 2399])
        XCTAssertNil(out.parsed["rr_as_read"])
    }

    /// 12 shares the layout, 5/7/9 are the short records, 40 is unmapped and read through the v24 fallback. None of
    /// them was measured, so none of them loses an interval.
    func testOtherVersionsKeepEveryInterval() {
        for version: UInt8 in [5, 7, 9, 12, 40] {
            let out = decoded(Self.frame(version: version, rr: [333, 500, 2400], flag: 0x01))
            XCTAssertEqual(out.parsed["rr_intervals"]?.intArrayValue, [333, 500, 2400], "v\(version)")
        }
    }

    /// The beats beside a stand-in keep the second they were stored under before, so a re-sent chunk dedupes.
    func testStreamsCarryTheStandInApartAndKeepTheBeatsInPlace() {
        let flagged = extractHistoricalStreams([decoded(Self.frame(rr: [900, 500, 950], flag: 1))],
                                               deviceClockRef: 0, wallClockRef: 0)
        let unflagged = extractHistoricalStreams([decoded(Self.frame(rr: [900, 500, 950], flag: 0))],
                                                 deviceClockRef: 0, wallClockRef: 0)
        XCTAssertEqual(flagged.rr.map(\.rrMs), [900, 950])
        XCTAssertEqual(flagged.rr.map(\.ts), [unflagged.rr[0].ts, unflagged.rr[2].ts])
        XCTAssertEqual(flagged.rrStandIns.intervals, [unflagged.rr[1]])
        XCTAssertTrue(unflagged.rrStandIns.intervals.isEmpty)
        // A record that holds nothing but stand-ins still counts as data: the heart rate is there.
        let only = extractHistoricalStreams([decoded(Self.frame(rr: [500], flag: 1))], deviceClockRef: 0, wallClockRef: 0)
        XCTAssertTrue(only.rr.isEmpty)
        XCTAssertEqual(only.hr.count, 1)
    }
}
