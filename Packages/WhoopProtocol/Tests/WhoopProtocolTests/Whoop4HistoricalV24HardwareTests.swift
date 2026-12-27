import XCTest
@testable import WhoopProtocol

/// type-47 HISTORICAL_DATA from a **real WHOOP 4** (firmware 41.17.6.0), captured over BlueZ on
/// 2026-06-08 with the tool's new 4.0 offload handshake (`whoop_capture.py --model whoop4
/// --history-ack`, which walks the trim cursor by echoing each HISTORY_END as a
/// HISTORICAL_DATA_RESULT(23) — the 4.0 image of the whoop5 handshake).
///
/// **Firmware-drift check (the point of this test):** the WHOOP 5 surprised us by emitting a
/// version-18 historical record, not the documented v24 (see `Whoop5HistoricalTests`). The question
/// was whether this older-firmware WHOOP 4 still emits the documented **v24**, or had likewise drifted.
/// It has NOT: all 1704 type-47 frames in the capture decoded as v24, CRC-valid, so the documented
/// decoder is confirmed on a second device + generation. `HistoricalV24Tests` proves the v24 layout
/// against a synthetic record; this proves the same decoder on a real on-wrist frame.
///
/// Real type-47 records carry no device name / serial / session token (only biometrics + timestamp),
/// so a real frame is a safe committed fixture.
final class Whoop4HistoricalV24HardwareTests: XCTestCase {

    // Real on-wrist v24 record: version 24, HR 109, two R-R intervals, gravity ~1 g.
    private let realV24Hex =
        "aa6400a12f18054c1c0a023ed0266a5037805418016d022b0234020000000000006b07ff00" +
        "85593c1f65cebed7b3e63eb85a5f3f000080401f65cebed7b3e63eb85a5f3f500264025d03" +
        "640229014009010c020c00000000000f0001c4020000000000008fdeb278"

    private func bytes(_ s: String) -> [UInt8] {
        var out = [UInt8](); out.reserveCapacity(s.count / 2); var i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!); i = j }
        return out
    }

    func testRealWhoop4RecordIsV24() {
        let out = parseFrame(bytes(realV24Hex))
        XCTAssertTrue(out.ok)
        XCTAssertEqual(out.typeName, "HISTORICAL_DATA")
        XCTAssertEqual(out.crcOK, true)                       // real captured frame, CRC intact
        XCTAssertEqual(out.parsed["hist_version"]?.intValue, 24)   // NOT drifted (cf. WHOOP 5 → v18)
    }

    func testRealWhoop4BiometricsCrossCheck() {
        let p = parseFrame(bytes(realV24Hex)).parsed
        XCTAssertEqual(p["unix"]?.intValue, 1780928574)      // real unix, 2026-06-08
        XCTAssertEqual(p["heart_rate"]?.intValue, 109)
        XCTAssertEqual(p["rr_count"]?.intValue, 2)
        let rr = p["rr_intervals"]?.intArrayValue ?? []
        XCTAssertEqual(rr, [555, 564])
        // Physiological cross-check: 60000 / mean(R-R) ≈ heart_rate.
        let mean = Double(rr.reduce(0, +)) / Double(rr.count)
        XCTAssertEqual(60000.0 / mean, 109, accuracy: 3)
    }

    func testRealWhoop4QualityMotionAndCoarseTemp() {
        // The real worn record: two R-R at full beat confidence, awake motion, coarse temperature 28.0 °C.
        let p = parseFrame(bytes(realV24Hex)).parsed
        XCTAssertEqual(p["beat_confidence"]?.intValue, 255)
        XCTAssertEqual(p["coarse_temp"]?.intValue, 280)
        guard case .double(let m)? = p["motion_intensity"] else { return XCTFail("motion_intensity must be .double") }
        XCTAssertEqual(m, 0.013276338577270508)
        // gravity2 is a byte-identical copy of gravity; "skin_contact" is the top byte of the f32 @52 (4.0 here).
        XCTAssertEqual(p["gravity2_x"], p["gravity_x"]); XCTAssertEqual(p["gravity2_z"], p["gravity_z"])
        XCTAssertEqual(p["skin_contact"]?.intValue, 64)
    }

    /// Skin temp on a real frame: `@76` is a decidegree register (297 = 29.7 °C), and it agrees with the strap's
    /// own whole-degree temperature at `@19` (u16, tenths: 280 = 28 °C) to within 2 °C. `@72`, read as skin temp
    /// before, holds 861 here, which the old per-device anchor turned into 34.75 °C (826 ↔ 33.0, 0.05/count) —
    /// a reading this frame cannot confirm, because nothing else in the record is on that scale.
    func testRealWhoop4SkinTempIsDecidegreesAtFrame76() {
        let b = bytes(realV24Hex)
        let p = parseFrame(b).parsed
        XCTAssertEqual(p["skin_temp_raw"]?.intValue, 297)
        XCTAssertEqual(skinTempCelsius(raw: 297, family: .whoop4), 29.7, accuracy: 1e-9)
        XCTAssertEqual(parseFrame(b, collectFields: true).fields.first { $0.name == "cap_counts_1" }?.value?.intValue, 861)
        let wholeDegreeTenths = Int(b[19]) | Int(b[20]) << 8
        XCTAssertEqual(wholeDegreeTenths, 280)
        XCTAssertEqual(wholeDegreeTenths % 10, 0)
        XCTAssertEqual(Double(297 - wholeDegreeTenths) / 10.0, 0.0, accuracy: 2.0)
        let st = extractHistoricalStreams([parseFrame(b)], deviceClockRef: 0, wallClockRef: 0)
        XCTAssertEqual(st.skinTemp, [SkinTempSample(ts: 1780928574, raw: 297)])
    }

    func testRealWhoop4GravityIsUnitVector() {
        let p = parseFrame(bytes(realV24Hex)).parsed
        guard case .double(let gx)? = p["gravity_x"],
              case .double(let gy)? = p["gravity_y"],
              case .double(let gz)? = p["gravity_z"] else {
            return XCTFail("gravity components must decode as unrounded .double")
        }
        let mag = (gx * gx + gy * gy + gz * gz).squareRoot()
        XCTAssertEqual(mag, 1.0, accuracy: 0.1)              // |g| ≈ 1 g confirms the accel mapping
    }

    func testRealWhoop4FeedsHistoricalStreams() {
        let out = parseFrame(bytes(realV24Hex))
        let st = extractHistoricalStreams([out], deviceClockRef: 0, wallClockRef: 0)
        XCTAssertEqual(st.hr, [HRSample(ts: 1780928574, bpm: 109)])
        XCTAssertEqual(st.rr.map { $0.rrMs }, [555, 564])
        XCTAssertEqual(st.gravity.first?.unit, "g")
    }

    /// #85: the real record's @35, @36, @19 and @86 reach `Streams.whoop4Aux` for its second, raw. Its @86 is 0
    /// (outside a measurement window) and is KEPT, where `v18Aux.auxByte82` banks only a nonzero value.
    func testRealWhoop4FeedsWhoop4AuxFields() {
        let st = extractHistoricalStreams([parseFrame(bytes(realV24Hex))], deviceClockRef: 0, wallClockRef: 0)
        XCTAssertEqual(st.whoop4Aux, [Whoop4AuxSample(ts: 1780928574, beatConfidence: 255,
                                                      motionIntensity: 0.013276338577270508,
                                                      coarseTemp: 280, byte86: 0)])
        XCTAssertTrue(st.v18Aux.isEmpty, "a zero @86 still banks no v18Aux row")
        XCTAssertFalse(st.isEmpty)
    }

    /// #85: the fields round-trip through `Streams`' Codable, and a fixture without the key still decodes.
    func testWhoop4AuxCodableAndOlderFixtures() throws {
        let st = Streams(whoop4Aux: [Whoop4AuxSample(ts: 1, beatConfidence: 200, motionIntensity: 0.5,
                                                     coarseTemp: 330, byte86: 97),
                                     Whoop4AuxSample(ts: 2, beatConfidence: 180)])
        let back = try JSONDecoder().decode(Streams.self, from: JSONEncoder().encode(st))
        XCTAssertEqual(back.whoop4Aux, st.whoop4Aux)
        XCTAssertEqual(try JSONDecoder().decode(Streams.self, from: Data("{}".utf8)).whoop4Aux, [])
    }

    // MARK: - Band sleep_state at @84 bits 4-5 (WHOOP 4.0 v24)

    // MARK: - @86 byte class (WHOOP 4.0 v24)

    /// The real record with @81 / @83 / @86 set and the CRC32 trailer recomputed.
    private func v24With(_ edits: [Int: UInt8], version: UInt8 = 24) -> [UInt8] {
        var f = bytes(realV24Hex)
        f[5] = version
        for (k, v) in edits { f[k] = v }
        let length = Int(f[1]) | Int(f[2]) << 8
        let crc = crc32(f, 4, length)
        for i in 0..<4 { f[length + i] = UInt8((crc >> (8 * UInt32(i))) & 0xFF) }
        return f
    }

    func testRealWhoop4SpO2ByteZeroEmitsNoClass() {
        // The real record is outside a measurement window: @86 = 0, so no class and no status bits.
        let p = parseFrame(bytes(realV24Hex)).parsed
        XCTAssertEqual(p["spo2_candidate_86"]?.intValue, 0)
        XCTAssertNil(p["spo2_byte_class"])
        XCTAssertNil(p["spo2_status_bits"])
    }

    func testWhoop4SpO2ByteClasses() {
        // (drive @81, drive @83, @86) -> class, status bits
        let cases: [(UInt8, UInt8, UInt8, String, Int?)] = [
            (0x0B, 0x06, 97, "percent_like", nil),
            (0x0B, 0x0B, 77, "percent_like", nil),
            (0x0B, 0x09, 100, "percent_like", nil),
            (0x0B, 0x08, 0x20, "status", 0x20),
            (0x0B, 0x0A, 0xA8, "status", 0xA8),
            (0x0B, 0x07, 0x14, "status", 0x14),
            (0x0B, 0x08, 0x48, "unknown", nil),   // bit 0x40 set, below 77: neither
            (0x0B, 0x06, 0x05, "unknown", nil),   // 0x40 clear but never seen
            (0x0B, 0x06, 101, "unknown", nil),
            (0x0B, 0x05, 97, "unknown", nil),     // unlisted pair 11/5
            (0x0B, 0x0C, 0x20, "unknown", nil),   // idle code 12 on slot 3
            (0x0A, 0x06, 97, "unknown", nil),     // unlisted pair 10/6
            (0x9B, 0x86, 97, "percent_like", nil) // the high nibbles (flags) do not gate
        ]
        for (d2, d3, v, cls, bits) in cases {
            let out = parseFrame(v24With([81: d2, 83: d3, 86: v]))
            XCTAssertEqual(out.crcOK, true)
            let tag = "\(d2)/\(d3) @86=\(v)"
            XCTAssertEqual(out.parsed["spo2_byte_class"]?.stringValue, cls, tag)
            XCTAssertEqual(out.parsed["spo2_status_bits"]?.intValue, bits, tag)
            XCTAssertEqual(out.parsed["spo2_candidate_86"]?.intValue, Int(v), tag)  // raw byte unchanged
        }
    }

    func testWhoop4SpO2ByteClassOnlyOnV24() {
        for version: UInt8 in [12, 99] {
            let out = parseFrame(v24With([81: 0x0B, 83: 0x06, 86: 97], version: version))
            XCTAssertEqual(out.parsed["heart_rate"]?.intValue, 109)
            XCTAssertNil(out.parsed["spo2_byte_class"], "v\(version)")
            XCTAssertNil(out.parsed["spo2_status_bits"], "v\(version)")
        }
    }

    func testRealWhoop4BandSleepStateIsWakeAndMatchesAt34() {
        // This real record is a worn, awake second (HR 109). @84 = 0x00 → state 0 (wake). The strap keeps the
        // same state in @34 bits 5-6; they agree here as in every record of the capture set behind this decode.
        let f = bytes(realV24Hex)
        let p = parseFrame(f).parsed
        XCTAssertEqual(p["sleep_state"]?.intValue, 0)
        XCTAssertEqual(p["sleep_state_byte"]?.intValue, 0)
        XCTAssertEqual(Int((f[34] >> 5) & 3), 0)
    }

    func testWhoop4BandSleepStateCodesAndStreams() {
        // The real record with only @84 changed, one per state: low bits ride in the raw byte only. The CRC32
        // trailer (over frame[4..<length], at frame[length]) is recomputed so the stream extractor keeps it.
        for (byte, state) in [(UInt8(0x00), 0), (0x1C, 1), (0x20, 2), (0x30, 3), (0x2D, 2)] {
            var f = bytes(realV24Hex)
            f[84] = byte
            let length = Int(f[1]) | Int(f[2]) << 8
            let crc = crc32(f, 4, length)
            for i in 0..<4 { f[length + i] = UInt8((crc >> (8 * UInt32(i))) & 0xFF) }
            XCTAssertEqual(parseFrame(f).crcOK, true)
            let out = parseFrame(f)
            XCTAssertEqual(out.parsed["sleep_state"]?.intValue, state, "byte 0x\(String(byte, radix: 16))")
            XCTAssertEqual(out.parsed["sleep_state_byte"]?.intValue, Int(byte))
            let st = extractHistoricalStreams([out], deviceClockRef: 0, wallClockRef: 0)
            XCTAssertEqual(st.sleepState, [SleepStateSample(ts: 1780928574, state: state, rawByte: Int(byte))])
        }
    }

    func testWhoop4BandSleepStateOnlyOnV24() {
        // v12 shares the v24 map by reference but has no measured records; the unmapped-version fallback
        // likewise. Neither emits a band state.
        for version: UInt8 in [12, 99] {
            var f = bytes(realV24Hex)
            f[5] = version
            f[84] = 0x20
            let out = parseFrame(f)
            XCTAssertEqual(out.parsed["heart_rate"]?.intValue, 109)     // the record itself still decodes
            XCTAssertNil(out.parsed["sleep_state"], "v\(version)")
            XCTAssertNil(out.parsed["sleep_state_byte"], "v\(version)")
            XCTAssertTrue(extractHistoricalStreams([out], deviceClockRef: 0, wallClockRef: 0).sleepState.isEmpty)
        }
    }

    // MARK: - Optical control byte @79 (WHOOP 4.0 v24, #87)

    func testRealWhoop4OpticalControlByte() {
        // This real record has @79 = 0x09: preset 9 (slot-1 drive 2200 on the next R11 frame), no lane clipped.
        let p = parseFrame(bytes(realV24Hex)).parsed
        XCTAssertEqual(p["optical_preset_next"]?.intValue, 9)
        XCTAssertEqual(p["optical_clip_a"]?.intValue, 0)
        XCTAssertEqual(p["optical_clip_b"]?.intValue, 0)
        XCTAssertEqual(p["optical_ctl_79"]?.intValue, 0x09)
    }

    func testWhoop4OpticalControlBitsSplit() {
        // The real record with only @79 changed. Bits 4/6 are the clip flags; bits 5/7 (lane running low) are
        // not interpreted, so 0xA6 clears both flags and leaves preset 6. The CRC32 trailer is recomputed.
        for (byte, preset, clipA, clipB) in [(UInt8(0x5B), 11, 1, 1), (0x13, 3, 1, 0), (0x48, 8, 0, 1), (0xA6, 6, 0, 0)] {
            var f = bytes(realV24Hex)
            f[79] = byte
            let length = Int(f[1]) | Int(f[2]) << 8
            let crc = crc32(f, 4, length)
            for i in 0..<4 { f[length + i] = UInt8((crc >> (8 * UInt32(i))) & 0xFF) }
            let out = parseFrame(f)
            XCTAssertEqual(out.crcOK, true)
            let tag = "byte 0x\(String(byte, radix: 16))"
            XCTAssertEqual(out.parsed["optical_preset_next"]?.intValue, preset, tag)
            XCTAssertEqual(out.parsed["optical_clip_a"]?.intValue, clipA, tag)
            XCTAssertEqual(out.parsed["optical_clip_b"]?.intValue, clipB, tag)
            XCTAssertEqual(out.parsed["optical_ctl_79"]?.intValue, Int(byte), tag)
        }
    }

    func testWhoop4OpticalControlOnlyOnV24() {
        for version: UInt8 in [12, 99] {
            var f = bytes(realV24Hex)
            f[5] = version
            f[79] = 0x5B
            let out = parseFrame(f)
            XCTAssertEqual(out.parsed["heart_rate"]?.intValue, 109)     // the record itself still decodes
            for key in ["optical_preset_next", "optical_clip_a", "optical_clip_b", "optical_ctl_79"] {
                XCTAssertNil(out.parsed[key], "v\(version) \(key)")
            }
        }
    }

    // MARK: - Unmapped-firmware-version fallback (#30: no-sleep on unsupported firmware)

    func testUnmappedVersionFallsBackToV24WhenPhysicallyValid() {
        // The same real record, but with its version byte (frame[5]) relabeled to one the schema does
        // NOT map (99 — matching the Android HistoricalFallbackTest stand-in; 25 is now a real mapped
        // layout, see Whoop4HistoricalV25Tests). Because firmware versions overwhelmingly share the v24
        // DSP layout, the fallback should decode it via that layout — and accept it, since the result is
        // physically valid (|gravity| ≈ 1 g, HR plausible). Without this, the record yields no gravity → no sleep.
        var f = bytes(realV24Hex)
        f[5] = 99
        let p = parseFrame(f).parsed
        XCTAssertEqual(p["hist_version"]?.intValue, 99)
        XCTAssertEqual(p["heart_rate"]?.intValue, 109)            // decoded via the v24 fallback
        XCTAssertEqual(p["rr_intervals"]?.intArrayValue ?? [], [555, 564])
        guard case .double(let gx)? = p["gravity_x"],
              case .double(let gy)? = p["gravity_y"],
              case .double(let gz)? = p["gravity_z"] else { return XCTFail("gravity must decode") }
        XCTAssertEqual((gx * gx + gy * gy + gz * gz).squareRoot(), 1.0, accuracy: 0.1)
    }

    func testUnmappedVersionRejectedWhenV24LayoutDoesNotFit() {
        // Unmapped version AND the v24 gravity offsets (40/44/48) wiped → |gravity| = 0, not ~1 g, so the
        // v24 layout clearly doesn't fit this firmware. The fallback must REJECT it (store nothing
        // garbage) while still surfacing the version, so the Backfiller can log it for manual mapping.
        var f = bytes(realV24Hex)
        f[5] = 99
        for i in 40..<52 { f[i] = 0 }
        let p = parseFrame(f).parsed
        XCTAssertEqual(p["hist_version"]?.intValue, 99)          // version still surfaced (diagnostic)
        XCTAssertNil(p["heart_rate"])                            // rejected → nothing decoded
        XCTAssertNil(p["gravity_x"])
    }

    // MARK: - FIX #72: stale-strap-RTC clock correction (snapped, dedup-stable)

    func testZeroedStrapRtcKeepsRealUnixInsteadOfFutureDating() {
        // FIELD BUG (#471): a fully-drained strap whose RTC reset to ~epoch reports a near-zero
        // deviceClockRef while its frames still carry the true-unix rawTs. clockOffset is then
        // ~decades, and the naive correction hurled every historical sample to year 2081 — silently
        // killing sleep & recovery (the night never lands on the right day). The guard must keep the
        // already-correct rawTs rather than date it into the future.
        let out = parseFrame(bytes(realV24Hex))
        let rawTs = 1_780_928_574                                // real unix in the frame (2026-06-08)
        let wall = rawTs + 7 * 86_400                            // offloaded a week later
        let st = extractHistoricalStreams([out], deviceClockRef: 31_500_000, wallClockRef: wall) // RTC ~1971
        XCTAssertEqual(st.hr.first?.ts, rawTs)                   // kept; not rawTs + ~55 years
    }

    func testStaleClockShiftsHistoricalTimestampForwardAndSnaps() {
        // Strap RTC reads ~60 days behind real phone time. offset = wall - device must be ADDED to the
        // raw record ts, snapped to a 5-min grid so re-syncs land on the same corrected ts.
        // device >= rawTs keeps the record in the strap's past (corrected <= wall), so the
        // never-date-into-the-future guard leaves this genuine stale-clock correction unchanged.
        let device = 1_780_930_000
        let wall   = device + 60 * 86_400 + 137                  // ~60 days ahead, +137s exercises snapping
        let out = parseFrame(bytes(realV24Hex))
        let st = extractHistoricalStreams([out], deviceClockRef: device, wallClockRef: wall)
        let rawTs = 1_780_928_574
        let snapped = (wall - device + 150) / 300 * 300          // round-half-up; offset > 0
        XCTAssertEqual(st.hr.first?.ts, rawTs + snapped)
        XCTAssertEqual((st.hr.first!.ts - rawTs) % 300, 0)       // landed on the 5-min grid
    }

    func testStaleClockCorrectionIsDedupStableAcrossResync() {
        // The offset is the INSTANTANEOUS phone-vs-strap difference (captured together at GET_CLOCK), so
        // across two connects the real elapsed time cancels in (wall - device) — the offset is stable to
        // ~1s. The 5-min snap absorbs that jitter, so the same record re-syncs to the SAME corrected ts
        // and the re-offload dedupes by (deviceId, ts). (Records whose offset sits within ~1s of a snap
        // boundary are the only residual edge — accepted; they'd re-insert a few HR samples, not corrupt.)
        let device = 1_780_930_000
        let out = parseFrame(bytes(realV24Hex))
        let a = extractHistoricalStreams([out], deviceClockRef: device, wallClockRef: device + 60*86_400 + 10)
        let b = extractHistoricalStreams([out], deviceClockRef: device, wallClockRef: device + 60*86_400 + 13)
        XCTAssertEqual(a.hr.first?.ts, b.hr.first?.ts)
    }

    func testNormalClockLeavesHistoricalTimestampUnchanged() {
        // A healthy strap (offset within 1 day, or an identity ref) → raw unix untouched (no dedup churn).
        let out = parseFrame(bytes(realV24Hex))
        XCTAssertEqual(extractHistoricalStreams([out], deviceClockRef: 0, wallClockRef: 0).hr.first?.ts,
                       1_780_928_574)
        let drift = extractHistoricalStreams([out], deviceClockRef: 1_780_000_000, wallClockRef: 1_780_003_600) // 1h
        XCTAssertEqual(drift.hr.first?.ts, 1_780_928_574)
    }
}
