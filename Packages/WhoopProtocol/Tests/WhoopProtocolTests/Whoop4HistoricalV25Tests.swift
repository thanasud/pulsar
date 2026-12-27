import XCTest
@testable import WhoopProtocol

/// WHOOP 4.0 **v25** (issue #30, DX23876/noop_forge#87): one of a burst of 40 optical windows the strap writes
/// beside its per-second v24 records. Real records from two user reports. NOOP read @73/75/77 as a gravity vector until
/// 2026-12-24; `testTheOldGravityWasAFloatAndAControlWord` holds what those bytes are.
final class Whoop4HistoricalV25Tests: XCTestCase {

    private func bytes(_ s: String) -> [UInt8] {
        var out = [UInt8](); out.reserveCapacity(s.count / 2); var i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!); i = j }
        return out
    }

    // Real v25 records (faklei, App 1.92, 2026-06-11), 84 bytes each.
    private lazy var records = [
        "aa50000c2f1900006800007dff2a6a20430900433103007e026502ba026c022eff70f996f879fad6fd8300d6017e0267027201be00290258030e05c507f00c030ead11cb15791500d2553c9003000000d6393716",
        "aa50000c2f1900016800007eff2a6a283e0900a0ad03007a0e880698018bfff5fb61eee9f2a7fa2bfe1af5fdf618fdf0f9c2fb0804510a14046a004dffd0ff6dfdddfd670183014e071a3f9003000000587bbabf",
        "aa50000c2f1900026800007fff2a6a38390900729103003608a2fd0104850d4f1bd21aa60f080d850edb116b0f160b7d063f06ab04d5041704a4045f04f003f5ffd7ff7efe73ffa8b2333e9003010000fa54e5e9",
    ].map { bytes($0) }

    /// Three records of another strap, also consecutive (`RawHistoryArchiveReplayTests` replays the same ones).
    private lazy var otherStrap = [
        "aa50000c2f190013390000140d2b6a4075010068a2010032fdbcfd98fdd3fdccfd47ffb00366064f073e06c103d3016cffa2fc87fa2ffae5fdbe03140675060c0510012dff1bfec0018f3c500500010068dc8f44",
        "aa50000c2f190014390000150d2b6a487001003ab301008dfd6afdaffda9fdaffd68fddbfb0dfc09fd77fe89fe62febffec9fe91ff0bff81ff5fff3e00d600790078ff3dff4bff801d553c5005010000d7c016b3",
        "aa50000c2f190015390000160d2b6a586b01006d8f0100a3ff94ffc4ffbcffbeff22004a009400cb0048005d006b004400d700130115013301f20088001d0031ffd9fe5eff75ff0048933c50050001008bdf2c2c",
    ].map { bytes($0) }

    private func window(_ rec: [UInt8]) -> [Int]? {
        let p = parseFrame(rec, family: .whoop4).parsed
        guard let deltas = p["ppg_waveform"]?.intArrayValue else { return nil }
        return ppgWaveformAbsolute(baseCode: p["ppg_base_code"]?.intValue, deltas: deltas)
    }

    func testV25DecodesAnOpticalWindow() throws {
        let p = parseFrame(records[0], family: .whoop4)
        XCTAssertTrue(p.ok)
        XCTAssertEqual(p.parsed["hist_version"]?.intValue, 25)
        XCTAssertEqual(p.parsed["unix"]?.intValue, 1_781_202_813)
        XCTAssertEqual(p.parsed["subseconds"]?.intValue, 17_184)
        XCTAssertEqual(p.parsed["burst_index"]?.intValue, 9)
        XCTAssertEqual(try XCTUnwrap(p.parsed["motion_intensity"]?.doubleValue), 0.0130506, accuracy: 1e-6)
        let samples = try XCTUnwrap(window(records[0]))
        XCTAssertEqual(samples.count, 25)
        XCTAssertEqual(samples.first, 209_219)
        XCTAssertEqual(samples.last, 235_637)
    }

    /// The offsets hold only if one record runs on into the next: on both straps the step across each record
    /// boundary is no larger than the steps inside the two records beside it.
    func testWindowsRunOnAcrossConsecutiveRecords() throws {
        for strap in [records, otherStrap] {
            let windows = try strap.map { try XCTUnwrap(window($0)) }
            for (a, b) in zip(windows, windows.dropFirst()) {
                let largest = [a, b].flatMap { w in zip(w, w.dropFirst()).map { abs($1 - $0) } }.max() ?? 0
                XCTAssertLessThanOrEqual(abs(b[0] - a[24]), largest)
            }
        }
    }

    /// What `gravity_x/y/z` used to be: x is the exponent half of `motion_intensity`, so it reads 0.94-0.99 whatever
    /// the wrist does; y is an optical control word;
    /// z is a pair of flag bytes, so 0, 1 or 256.
    func testTheOldGravityWasAFloatAndAControlWord() throws {
        for strap in [records, otherStrap] {
            for rec in strap {
                let p = parseFrame(rec, family: .whoop4).parsed
                for axis in ["gravity_x", "gravity_y", "gravity_z"] { XCTAssertNil(p[axis]) }
                let motion = Float(try XCTUnwrap(p["motion_intensity"]?.doubleValue))
                XCTAssertEqual(Int(motion.bitPattern >> 16), Int(rec[73]) | Int(rec[74]) << 8)
            }
        }
        XCTAssertEqual((records + otherStrap).map { Int($0[75]) | Int($0[76]) << 8 }, [912, 912, 912, 1360, 1360, 1360])
        XCTAssertEqual((records + otherStrap).map { [$0[77], $0[78]] }, [[0, 0], [0, 0], [1, 0], [0, 1], [1, 0], [0, 1]])
    }

    /// A real record with bytes changed and its CRC32 made right again.
    private func edited(_ rec: [UInt8], _ changes: [Int: UInt8]) -> [UInt8] {
        var out = rec
        for (offset, value) in changes { out[offset] = value }
        let c = crc32(Array(out[4..<(out.count - 4)]))
        for i in 0..<4 { out[out.count - 4 + i] = UInt8((c >> (8 * UInt32(i))) & 0xFF) }
        return out
    }

    /// The control word can change inside a burst (5 of 20 measured) and either flag byte can be set, the old z of
    /// 0, 1 and 256. None of them may move the window or bring a gravity back.
    func testTheControlWordAndFlagsNeverTouchTheWindow() {
        let plain = parseFrame(records[0], family: .whoop4).parsed
        for (word, flags) in [([0xB0, 0x0B], [0, 0]), ([0xB0, 0x2B], [1, 0]), ([0xF0, 0xAB], [0, 1])] as [([UInt8], [UInt8])] {
            let rec = edited(records[0], [75: word[0], 76: word[1], 77: flags[0], 78: flags[1]])
            let p = parseFrame(rec, family: .whoop4)
            XCTAssertTrue(p.ok)
            XCTAssertEqual(p.parsed, plain)
            XCTAssertTrue(rejectedHistoricalRecords([rec], family: .whoop4).isEmpty)
        }
    }

    /// Both records of one second, v25 first: the only gravity is the v24 record's own. The first row of a second
    /// is the one kept, so a false one in front of it would have won.
    func testAV25RecordAheadOfItsV24AddsNoGravity() throws {
        let v24 = bytes("aa6400a12f18054c1c0a023ed0266a5037805418016d022b0234020000000000006b07ff0085593c1f65cebed7b3e63eb85a5f3f000080401f65cebed7b3e63eb85a5f3f500264025d03640229014009010c020c00000000000f0001c4020000000000008fdeb278")
        let v25 = edited(records[0], Dictionary(uniqueKeysWithValues: (11..<17).map { ($0, v24[$0]) }))
        let streams = extractHistoricalStreams([v25, v24].map { parseFrame($0, family: .whoop4) },
                                               deviceClockRef: 0, wallClockRef: 0, family: .whoop4)
        let own = extractHistoricalStreams([parseFrame(v24, family: .whoop4)],
                                           deviceClockRef: 0, wallClockRef: 0, family: .whoop4)
        XCTAssertEqual(own.gravity.count, 1)
        XCTAssertEqual(streams.gravity, own.gravity)
        XCTAssertEqual(streams.hr, own.hr)
        XCTAssertEqual(streams.ppgWaveform.map(\.ts), own.gravity.map(\.ts))
    }

    /// Records are 0.96 s apart, so two can start in one second. The decoder reports both, in order, with their
    /// subseconds; it is the table's key that keeps one (`PpgWaveformSampleTests`).
    func testTwoWindowsOfOneSecondAreBothDecoded() {
        let first = edited(records[0], [15: 0x10, 16: 0x00])
        let second = edited(records[1], [11: first[11], 15: 0x20, 16: 0x7B])
        let parsed = [first, second].map { parseFrame($0, family: .whoop4) }
        XCTAssertEqual(parsed.map { $0.parsed["subseconds"]?.intValue }, [16, 31_520])
        let windows = extractHistoricalStreams(parsed, deviceClockRef: 0, wallClockRef: 0, family: .whoop4).ppgWaveform
        XCTAssertEqual(windows.map(\.ts), [1_781_202_813, 1_781_202_813])
        XCTAssertEqual(windows.map(\.baseCode), [209_219, 241_056])
    }

    /// An intact window is banked, so the archive does not keep a second copy; a broken record is still archived.
    func testAnIntactRecordIsNotArchivedAndABrokenOneIs() {
        XCTAssertTrue(rejectedHistoricalRecords(records, family: .whoop4).isEmpty)
        var broken = records[0]
        broken[30] ^= 0xFF
        XCTAssertEqual(rejectedHistoricalRecords([broken], family: .whoop4), [broken])
    }

    /// Banked with its base, and nothing else: no motion for the sleep stager, no heart rate from the estimator (#194).
    func testV25BanksItsWindowAndNoMotionOrHeartRate() {
        let parsed = records.map { parseFrame($0, family: .whoop4) }
        let ref = parsed[0].parsed["unix"]?.intValue ?? 0
        let streams = extractHistoricalStreams(parsed, deviceClockRef: ref, wallClockRef: ref, family: .whoop4)
        XCTAssertEqual(streams.ppgWaveform.map(\.ts), [ref, ref + 1, ref + 2])
        XCTAssertEqual(streams.ppgWaveform.map(\.baseCode), [209_219, 241_056, 233_842])
        XCTAssertEqual(streams.ppgWaveform.map(\.burstIndex), [9, 9, 9])
        XCTAssertTrue(streams.gravity.isEmpty)
        XCTAssertTrue(streams.hr.isEmpty)
        XCTAssertTrue(streams.ppgHr.isEmpty)
    }

    /// Long enough for the estimator to answer: twelve seconds of a clean pulse.
    func testALongRunOfWindowsNeverReachesTheHeartRateEstimator() {
        let real = parseFrame(records[0], family: .whoop4)
        func run(version: Int) -> Streams {
            let parsed = (0..<12).map { second -> ParsedFrame in
                var fields = real.parsed
                fields["hist_version"] = .int(version)
                fields["unix"] = .int(1_781_202_813 + second)
                fields["ppg_waveform"] = .intArray((0..<24).map { sample in
                    // 75 bpm, so the estimator cannot mistake it for its own one-record period.
                    Int(1_000 * sin(2 * Double.pi * Double(second * 24 + sample) * 75 / 60 / 24))
                })
                return ParsedFrame(ok: true, typeName: real.typeName, seq: real.seq, cmdName: real.cmdName, crcOK: true,
                                   lenBytes: real.lenBytes, rawHex: real.rawHex, fields: real.fields, parsed: fields)
            }
            return extractHistoricalStreams(parsed, deviceClockRef: 0, wallClockRef: 0)
        }
        XCTAssertFalse(run(version: 26).ppgHr.isEmpty, "the same samples do give a v26 strap a heart rate")
        XCTAssertEqual(run(version: 25).ppgWaveform.count, 12)
        XCTAssertTrue(run(version: 25).ppgHr.isEmpty)
    }
}
