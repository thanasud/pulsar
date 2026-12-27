import XCTest
@testable import WhoopProtocol

/// Event 32 on a WHOOP 4.0, the wear detector's report. Synthetic frames built to the layout measured on one strap
/// (firmware 41.17.6.0), both checksums computed, body length 32 declared at @14.
final class WearDetectEventTests: XCTestCase {
    /// State 1 -> 3 (off the body), reason 17, IR near 5, IR ratio 2, ambient 48, no touch, state count 300.
    private let wearOff = "aa3000f93001200080e14e6800002000010311050230000503040a00010228065a00000000002c01201c00000000803ea844aa5f"
    /// State 3 -> 2 (back on the body), reason 20, touch, state count 5.
    private let wearOn = "aa3000f93001200080e14e6800002000030214280902010503040a00000228065a00000000000500000000000000003f53150feb"
    /// The periodic 3 -> 3 report while off the body (reason 0, state count 7200).
    private let periodic = "aa3000f93001200080e14e680000200003030000001000050304000001000000000000000000201c4038000000000000a3c62ec4"
    /// wearOff declaring 16 body bytes at @14.
    private let declares16 = "aa3000f93001200080e14e6800001000010311050230000503040a00010228065a00000000002c01201c00000000803e4d6e7031"
    /// wearOff under event number 0x0120 (288).
    private let event288 = "aa3000f93001200180e14e6800002000010311050230000503040a00010228065a00000000002c01201c00000000803e09d4bdb7"
    /// wearOff with a NaN at f32@44.
    private let nanStab = "aa3000f93001200080e14e6800002000010311050230000503040a00010228065a00000000002c01201c00000000c07fab7a08ae"
    /// Declares 32 body bytes but carries 20.
    private let shortBody = "aa2400fa3001200080e14e68000020000000000000000000000000000000000000000000290d6ae4"

    private let keys = ["wear_state_from", "wear_state_to", "wear_off_body", "wear_reason", "wear_ir_near_x16",
                        "wear_ir_ratio_x4", "wear_ambient_x16", "wear_cap_touch", "wear_state_count"]

    private func bytes(_ s: String) -> [UInt8] {
        stride(from: 0, to: s.count, by: 2).map {
            let i = s.index(s.startIndex, offsetBy: $0)
            return UInt8(s[i..<s.index(i, offsetBy: 2)], radix: 16)!
        }
    }

    func testWearOffReportDecodes() {
        let f = parseFrame(bytes(wearOff))
        XCTAssertTrue(f.ok)
        let p = f.parsed
        XCTAssertEqual(p["wear_state_from"]?.intValue, 1)
        XCTAssertEqual(p["wear_state_to"]?.intValue, 3)
        XCTAssertEqual(p["wear_off_body"]?.intValue, 1)
        XCTAssertEqual(p["wear_reason"]?.intValue, 17)
        XCTAssertEqual(p["wear_ir_near_x16"]?.intValue, 5)
        XCTAssertEqual(p["wear_ir_ratio_x4"]?.intValue, 2)
        XCTAssertEqual(p["wear_ambient_x16"]?.intValue, 48)
        XCTAssertEqual(p["wear_cap_touch"]?.intValue, 0)
        XCTAssertEqual(p["wear_state_count"]?.intValue, 300)
    }

    func testWearOnReportIsNotOffBody() {
        let p = parseFrame(bytes(wearOn)).parsed
        XCTAssertEqual(p["wear_state_from"]?.intValue, 3)
        XCTAssertEqual(p["wear_state_to"]?.intValue, 2)
        XCTAssertEqual(p["wear_off_body"]?.intValue, 0)
        XCTAssertEqual(p["wear_cap_touch"]?.intValue, 1)
        XCTAssertEqual(p["wear_reason"]?.intValue, 20)
    }

    func testPeriodicOffBodyReport() {
        let p = parseFrame(bytes(periodic)).parsed
        XCTAssertEqual(p["wear_state_from"]?.intValue, 3)
        XCTAssertEqual(p["wear_state_to"]?.intValue, 3)
        XCTAssertEqual(p["wear_off_body"]?.intValue, 1)
        XCTAssertEqual(p["wear_reason"]?.intValue, 0)
        XCTAssertEqual(p["wear_state_count"]?.intValue, 7200)
    }

    func testTheFieldsRideTheStoredEventPayload() {
        let st = extractHistoricalStreams([parseFrame(bytes(wearOff))], deviceClockRef: 0, wallClockRef: 0)
        XCTAssertEqual(st.events.count, 1)
        XCTAssertEqual(st.events[0].payload["wear_state_to"]?.intValue, 3)
        XCTAssertEqual(Set(st.events[0].payload.keys), Set(keys), "only the decoded fields are stored")
    }

    func testMalformedFramesDecodeNoField() {
        for hex in [declares16, event288, nanStab, shortBody] {
            let f = parseFrame(bytes(hex))
            XCTAssertTrue(f.ok, "checksums valid")
            for k in keys { XCTAssertNil(f.parsed[k], "\(k) in \(hex.prefix(24))") }
        }
    }
}
