import Foundation

/// The exclusive upper bound for reading a named inner field out of `frame` (D7), computed exactly as
/// the interpreter's own `payloadLimit`: the MINIMUM of where the CRC32 trailer starts and how many
/// bytes the frame actually has.
///
/// The post-hooks run on the parse path and read the schema-driven fields, so they need the same bound
/// the interpreter applies to the fields it reads itself — clamping only against the frame size lets a
/// frame near the family minimum have its own checksum trailer decoded as a metadata value. Neither
/// half may be dropped: the trailer start follows from the DECLARED length, which on a truncated frame
/// points past the last byte we hold, and reading to it alone would run off the end of the buffer.
/// A field counts as present when its start plus its length does not EXCEED this bound.
///
/// On WHOOP 4.0 — the only family whose parse dispatches through this registry — the trailer starts at
/// the declared length, which is exactly the `length` argument every hook is handed.
private func payloadLimit(_ frame: [UInt8], trailerStart: Int?) -> Int {
    guard let trailerStart = trailerStart else { return frame.count }
    return min(max(0, trailerStart), frame.count)
}

// Local LE readers mirroring interpreter._read (nil when out of range). `limit` is the D7 payload bound
// from `payloadLimit`; it is a required argument, never defaulted, so a field read added later cannot
// silently skip the decision about where its bytes may come from.
/// The 23 WHOOP 4.0 v24 @86 status bytes seen on one strap (41.17.6.0, 1,726 records, all with bit 0x40
/// clear). An explicit list: an unseen combination of bits is classed `unknown`, not `status`.
private let whoop4SpO2StatusBytes: Set<Int> = [
    0x01, 0x02, 0x03, 0x04, 0x08, 0x10, 0x14, 0x18, 0x20, 0x24, 0x28, 0x30,
    0x34, 0x38, 0x80, 0x84, 0x88, 0x90, 0x94, 0x98, 0xa0, 0xa4, 0xa8,
]

private func u8(_ f: [UInt8], _ off: Int, _ limit: Int) -> Int? {
    off >= 0 && off + 1 <= limit ? Int(f[off]) : nil
}
private func u16(_ f: [UInt8], _ off: Int, _ limit: Int) -> Int? {
    off >= 0 && off + 2 <= limit ? Int(f[off]) | (Int(f[off + 1]) << 8) : nil
}
private func u32(_ f: [UInt8], _ off: Int, _ limit: Int) -> UInt32? {
    guard off >= 0, off + 4 <= limit else { return nil }
    return UInt32(f[off]) | (UInt32(f[off + 1]) << 8) | (UInt32(f[off + 2]) << 16) | (UInt32(f[off + 3]) << 24)
}
/// signed 24-bit little-endian (mirrors interpreter._read "s24"); nil when out of range.
private func s24(_ f: [UInt8], _ off: Int, _ limit: Int) -> Int? {
    guard off >= 0, off + 3 <= limit else { return nil }
    let v = Int(f[off]) | (Int(f[off + 1]) << 8) | (Int(f[off + 2]) << 16)
    return (v & 0x800000) != 0 ? v - 0x1000000 : v
}
/// IEEE-754 float32 LE -> Double (exact, NO rounding). nil when out of range.
private func f32(_ f: [UInt8], _ off: Int, _ limit: Int) -> Double? {
    guard let bits = u32(f, off, limit) else { return nil }
    return Double(Float(bitPattern: bits))
}
/// Read an unsigned integer dtype (u8/u16/u32) as Int; nil when out of range.
private func readHistInt(_ f: [UInt8], _ off: Int, _ dtype: String, _ limit: Int) -> Int? {
    switch dtype {
    case "u8": return u8(f, off, limit)
    case "u16": return u16(f, off, limit)
    case "u32": return u32(f, off, limit).map { Int($0) }
    default: return nil
    }
}

/// Read `count` signed i16 LE starting at off, clamping count to the readable payload bytes
/// (mirrors interpreter._i16_block).
private func i16Block(_ frame: [UInt8], _ off: Int, _ count: Int, _ limit: Int) -> [Int] {
    guard off >= 0 else { return [] }
    var n = count
    if off + n * 2 > limit {
        n = max(0, (limit - off) / 2)
    }
    guard n > 0 else { return [] }
    var out: [Int] = []
    out.reserveCapacity(n)
    for i in 0..<n {
        let p = off + i * 2
        let raw = UInt16(frame[p]) | (UInt16(frame[p + 1]) << 8)
        out.append(Int(Int16(bitPattern: raw)))
    }
    return out
}

/// Error-free transformation of a * b into (product, error).
/// Uses Knuth / Dekker splitting so that a * b = product + error exactly.
private func twoProduct(_ a: Double, _ b: Double) -> (Double, Double) {
    let p = a * b
    let split = 134217729.0  // 2^27 + 1 (Dekker/Knuth constant)
    let ca = split * a;  let ah = ca - (ca - a);  let al = a - ah
    let cb = split * b;  let bh = cb - (cb - b);  let bl = b - bh
    let err = ((ah * bh - p) + ah * bl + al * bh) + al * bl
    return (p, err)
}

/// Round to 1 decimal place, matching Python's round(x, 1) exactly.
///
/// Python's round(x, 1) uses an internal error-correction step: after computing
/// z = rint(x * 10), it checks whether the true value of x * 10 (via an error-free
/// transformation) is above or below the half-integer z + 0.5, and adjusts if so.
/// This matches Python's behaviour for cases where x * 10 lands on an exact half-integer
/// in double arithmetic even though x is not mathematically at the midpoint.
private func round1(_ x: Double) -> Double {
    let y = x * 10.0
    let fl = y.rounded(.down)
    let frac = y - fl
    // Fast path: not at an exact half-integer → standard round-to-nearest-even is correct.
    guard abs(frac - 0.5) < 1e-14 else {
        return y.rounded(.toNearestOrEven) / 10.0
    }
    // y is exactly at a half-integer in double arithmetic.
    // Use the error-free transformation to determine whether the TRUE product x*10
    // is above or below the half-integer (i.e. whether x is above or below the midpoint).
    let (_, err) = twoProduct(x, 10.0)
    if err > 0 {
        return y.rounded(.up) / 10.0    // true product above half-int → ceiling
    } else if err < 0 {
        return fl / 10.0                // true product below half-int → floor
    } else {
        // Exactly at the mathematical half-integer: banker's rounding on fl.
        let z = Int(fl)
        return (z % 2 == 0 ? fl : fl + 1.0) / 10.0
    }
}

/// Format a rounded-to-1dp mean the way Python's str() renders a float.
/// Python str(round(x, 1)) always keeps one decimal: "62.9", "3637.8", "5.0".
func formatMean(_ x: Double) -> String {
    String(format: "%.1f", x)
}

private let utcRangeFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
    return f
}()

func registerPostHooks() {
    postHooks["realtime_data"] = { fb, frame, length, _ in
        let limit = payloadLimit(frame, trailerStart: length)
        // D7: the R-R count is a named inner field, so it comes from payload bytes only. On a frame
        // whose record is cut short, the byte at 13 is part of the CRC32 trailer — reading it as a
        // count made the trailer dictate how many "intervals" to decode out of the trailer itself.
        let rrn = u8(frame, 13, limit) ?? 0
        var rrs: [Int] = []
        for i in 0..<rrn {
            // Drop 0 ms intervals here too, matching the historical path (Streams.extractStreams);
            // a 0 ms R-R is a placeholder, not a beat-to-beat interval.
            if let v = u16(frame, 14 + i * 2, limit), v > 0 {
                fb.add(14 + i * 2, 2, "rr[\(i)]", "rr", value: .int(v), note: "ms")
                rrs.append(v)
            }
        }
        fb.parsed["rr_intervals"] = .intArray(rrs)
    }

    postHooks["event"] = { fb, frame, length, schema in
        let limit = payloadLimit(frame, trailerStart: length)
        let evVal = u8(frame, 6, limit)
        let evName = evVal.flatMap { schema.enums["EventNumber"]?[String($0)] }
        guard let length = length else { return }
        if evName == "BATTERY_LEVEL" {
            // Fixed layout, empirically verified against captured frames (matches the WHOOP
            // Payload-slice offsets 1/5/10 after our SOF/len/crc8 prefix +
            // u32 event_timestamp@8). Emitted ~every 8 min → a DENSE battery series.
            //   soc% = u16@17/10 · mV = u16@21 · charging = u8@26 bit0
            fb.region(7, length, "BATTERY_LEVEL payload", "battery", note: "soc@17(/10) mv@21 charge@26")
            if let raw = u16(frame, 17, limit), raw <= 1100 {
                fb.parsed["battery_pct"] = .double(Double(raw) / 10)
            }
            if let mv = u16(frame, 21, limit), (3000...4300).contains(mv) {
                fb.parsed["battery_mV"] = .int(mv)
            }
            if let ch = u8(frame, 26, limit), ch <= 1 {
                fb.parsed["battery_charging"] = .int(ch & 1)
            }
        } else if evName == "STRAP_CONDITION_REPORT" {
            // Event 29 (#87), WHOOP 4.0, about every 10 min. A 12-byte body at @16, measured on one strap (firmware
            // 41.17.6.0) against its own history ACKs, GET_DATA_RANGE replies and events 3, 9 and 10:
            //   u32@16 history pages written and not yet trimmed (= GET_DATA_RANGE write_page - trim_page; only
            //          an acknowledged offload lowers it), u16@20 the same as a share of the flash in 0.1 %
            //          (floor(pages x 1000 / 131072)), u16@22 battery 0.1 %, u8@25 charging, u8@26 worn (the
            //          latest event 9/10). @24 and @27 are not interpreted.
            // u16@14 declares the body length: every event 29 seen (2,425 frames) declares 12 and carries 12. A frame
            // declaring another length, or ending before its body does, decodes no field rather than reading past it.
            // The event number is the u16 at @6: this branch is chosen on its low byte, so @7 must be 0 (a 285
            // is not a 29). No inspection region is added: its label would ride into the stored event payload.
            if u8(frame, 7, limit) == 0, u16(frame, 14, limit) == 12, limit >= 28 {
                if let pages = u32(frame, 16, limit), pages <= 131_072 { fb.parsed["pending_pages"] = .int(Int(pages)) }
                if let pm = u16(frame, 20, limit), pm <= 1000 { fb.parsed["pending_permille"] = .int(pm) }
                if let raw = u16(frame, 22, limit), raw <= 1100 { fb.parsed["battery_pct"] = .double(Double(raw) / 10) }
                if let ch = u8(frame, 25, limit), ch <= 1 { fb.parsed["battery_charging"] = .int(ch) }
                if let on = u8(frame, 26, limit), on <= 1 { fb.parsed["wrist_on"] = .int(on) }
            }
        } else if evName == "CAPTOUCH_AUTOTHRESHOLD_ACTION" {
            // Event 32 on a WHOOP 4.0 (firmware 41.17.6.0) is the wear detector's report: a 32-byte body at @16 sent
            // at every wear-detector state change and, while the strap is off the body, as a 3 -> 3 report every
            // ~6,921 s (7,200 record periods). Measured on one strap: the strap's own console line "SIGPROC-WEAR-DETECT
            // V5: moving from state a to state b (debug = d)" pairs one-to-one with an event 32 (31/31, clock fit RMS
            // 7 ms), and the scaled inputs below match that line's values, floored (31/31). Entering state 3 came with
            // a WRIST_OFF (event 10) within 2 s in 46 of 49 changes and leaving it with a WRIST_ON (event 9) in 47 of
            // 49. States 1, 2, 4, 5 and 6 are not named; the reason code is not decoded; what the optical inputs
            // measure physically is not established. The enum name is kept: it may describe event 32 on other
            // families. u16@14 declares the body length (32 in all 349 distinct frames seen); a frame declaring
            // another length, ending early, numbered 288, or with a non-finite f32@44 decodes no field.
            if u8(frame, 7, limit) == 0, u16(frame, 14, limit) == 32, limit >= 48,
               let stab = f32(frame, 44, limit), stab.isFinite,
               let from = u8(frame, 16, limit), let to = u8(frame, 17, limit) {
                fb.parsed["wear_state_from"] = .int(from)
                fb.parsed["wear_state_to"] = .int(to)
                fb.parsed["wear_off_body"] = .int(to == 3 ? 1 : 0)
                if let r = u8(frame, 18, limit) { fb.parsed["wear_reason"] = .int(r) }
                if let v = u8(frame, 19, limit) { fb.parsed["wear_ir_near_x16"] = .int(v) }
                if let v = u8(frame, 20, limit) { fb.parsed["wear_ir_ratio_x4"] = .int(v) }
                if let v = u8(frame, 21, limit) { fb.parsed["wear_ambient_x16"] = .int(v) }
                if let v = u8(frame, 22, limit) { fb.parsed["wear_cap_touch"] = .int(v != 0 ? 1 : 0) }
                if let v = u16(frame, 38, limit) { fb.parsed["wear_state_count"] = .int(v) }
            }
        } else if evName == "EXTENDED_BATTERY_INFORMATION" {
            // Not decoded by the WHOOP app; keep the heuristic mV scan only.
            let payEnd = limit
            guard 7 < payEnd else { return }
            let pay = Array(frame[7..<payEnd])
            fb.region(7, length, "EXTENDED_BATTERY_INFORMATION payload", "battery", note: "mV (heuristic scan)")
            if pay.count >= 2 {
                for o in 0..<(pay.count - 1) {
                    let v = Int(pay[o]) | (Int(pay[o + 1]) << 8)
                    if 3000 <= v && v <= 4300 {
                        fb.parsed["battery_mV?"] = .int(v)
                        break
                    }
                }
            }
        }
    }

    postHooks["command_response"] = { fb, frame, length, schema in
        guard let length = length else { return }
        // Already the D7 bound: `payloadLimit` is exactly this minimum, so the response payload was
        // never read out of the CRC32 trailer. Kept as the shared helper so the rule has one spelling.
        let payEnd = payloadLimit(frame, trailerStart: length)
        guard 7 <= payEnd else { return }
        let pay = Array(frame[7..<payEnd])
        fb.region(7, length, "response payload", "cmd")
        // The origin-seq echo and the result code (#894). Kotlin has published both on this family since
        // #791 and on 5/MG since the port; Swift published neither, so an Apple strap log could not say
        // whether a command the app sent succeeded — and every probe that needed the answer re-derived
        // this byte privately (FeatureFlagProbe.resultLabel, DeviceConfigReadProbe, BodyLocationProbe).
        //
        // Read from `pay`, not the raw frame, so a response too short to carry them decodes nothing
        // rather than reporting CRC32 bytes as a result code. Same offsets and the same
        // `"NAME(raw)"` rendering as the Kotlin twin, so the two platforms' logs are comparable.
        if pay.count >= 1 { fb.add(7, 1, "resp_seq", "cmd", value: .int(Int(pay[0]))) }
        if pay.count >= 2 {
            fb.add(8, 1, "result", "cmd", value: .string(schema.enumName("CommandResult", Int(pay[1]))))
        }
        let cmd = u8(frame, 6, payEnd)
        let name = cmd.flatMap { schema.enums["CommandNumber"]?[String($0)] }
        switch name {
        case "GET_BATTERY_LEVEL" where pay.count >= 4:
            let v = Int(pay[2]) | (Int(pay[3]) << 8)
            fb.parsed["battery_pct"] = .double(Double(v) / 10)
        case "GET_CLOCK" where pay.count >= 6:
            let v = UInt32(pay[2]) | (UInt32(pay[3]) << 8) | (UInt32(pay[4]) << 16) | (UInt32(pay[5]) << 24)
            fb.parsed["clock"] = .int(Int(v))
        case "GET_EXTENDED_BATTERY_INFO" where pay.count >= 9:
            let v = Int(pay[7]) | (Int(pay[8]) << 8)
            fb.parsed["battery_mV"] = .int(v)
        case "REPORT_VERSION_INFO" where pay.count >= 31:
            // "<BBBLLLLLLLL" = 3 + 8*4 = 35 bytes; pad short payloads to 35.
            var buf: [UInt8]
            if pay.count >= 35 {
                buf = Array(pay[0..<35])
            } else {
                buf = Array(pay[0..<31])
                buf.append(contentsOf: [UInt8](repeating: 0, count: 4))
            }
            // struct '<BBBLLLLLLLL': B[0], B[1], B[2], then 8 LE u32 at bytes 3, 7, 11, 15, 19, 23, 27, 31
            func le32(_ at: Int) -> UInt32 {
                UInt32(buf[at]) | (UInt32(buf[at + 1]) << 8) | (UInt32(buf[at + 2]) << 16) | (UInt32(buf[at + 3]) << 24)
            }
            // u[3..6] = fw_harvard (a.b.c.d), u[7..10] = fw_boylston
            let h0 = le32(3), h1 = le32(7), h2 = le32(11), h3 = le32(15)
            let b0 = le32(19), b1 = le32(23), b2 = le32(27), b3 = le32(31)
            fb.parsed["fw_harvard"] = .string("\(h0).\(h1).\(h2).\(h3)")
            fb.parsed["fw_boylston"] = .string("\(b0).\(b1).\(b2).\(b3)")
        case "GET_DATA_RANGE":
            // Set membership instead of an O(n) linear scan inside a byte-by-byte sliding window
            // over the whole payload (was O(n^2)).
            var seen = Set<UInt32>()
            var o = 3
            while o < pay.count - 3 {
                let v = UInt32(pay[o]) | (UInt32(pay[o + 1]) << 8)
                    | (UInt32(pay[o + 2]) << 16) | (UInt32(pay[o + 3]) << 24)
                if v >= 1_600_000_000 && v <= 1_800_000_000 {
                    seen.insert(v)
                }
                o += 1
            }
            if let lo = seen.min(), let hi = seen.max() {
                fb.parsed["history_oldest"] = .string(
                    utcRangeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(lo))))
                fb.parsed["history_newest"] = .string(
                    utcRangeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(hi))))
            }
        default:
            break
        }
    }

    postHooks["raw_data"] = { fb, frame, length, schema in
        guard let length = length else { return }
        let limit = payloadLimit(frame, trailerStart: length)
        let spec = schema.packet(forType: Int(frame[4]))
        let dataLen = length - 7
        guard let variant = spec?.variants[String(dataLen)] else {
            fb.region(21, length, "sensor payload (short/alt subtype)", "unknown")
            return
        }
        if variant.kind == "imu" {
            guard let hrOff = variant.hrOff,
                  let rrCountOff = variant.rrCountOff,
                  let rrFirstOff = variant.rrFirstOff,
                  let samples = variant.samples,
                  let tailFrom = variant.tailFrom else { return }
            let hr = u8(frame, hrOff, limit)
            let rrn = u8(frame, rrCountOff, limit) ?? 0
            fb.add(hrOff, 1, "heart_rate", "hr", value: hr.map { .int($0) }, note: "bpm")
            fb.add(rrCountOff, 1, "rr_count", "rr", value: .int(rrn))
            var rrVals: [Int] = []
            for i in 0..<min(rrn, 4) {
                let off = rrFirstOff + i * 2
                fb.add(off, 2, "rr[\(i)]", "rr", value: u16(frame, off, limit).map { .int($0) }, note: "ms")
                if let v = u16(frame, off, limit) { rrVals.append(v) }
            }
            fb.parsed["heart_rate"] = hr.map { .int($0) }
            fb.parsed["rr_intervals"] = .intArray(rrVals)
            for axis in variant.axes {
                let vals = i16Block(frame, axis.off, samples, limit)
                let mean: Double? = vals.isEmpty ? nil
                    : round1(Double(vals.reduce(0, +)) / Double(vals.count))
                let text: ParsedValue? = mean.map { .string("mean=\(formatMean($0)) (\(vals.count)xi16)") }
                fb.add(axis.off, samples * 2, axis.name, axis.cat, value: text, note: variant.note)
                if let mean = mean {
                    // Python's round() returns a float, but Python's JSON encoder writes
                    // integral floats (e.g. 3644.0) without a decimal suffix in some JSON
                    // serialisers, and Swift's JSONDecoder decodes bare integers as Int.
                    // Golden.json uses json.dumps which writes 3644.0 as "3644.0", and
                    // ParsedValue decodes that as .int(3644) because Int.self is tried first
                    // and 3644.0 is representable as Int. Mirror that: store integral means
                    // as .int so the ParsedValue round-trip is consistent.
                    if mean == mean.rounded() && !mean.isNaN {
                        fb.parsed["\(axis.name)_mean"] = .int(Int(mean))
                    } else {
                        fb.parsed["\(axis.name)_mean"] = .double(mean)
                    }
                }
            }
            fb.region(tailFrom, length, "tail (optical? - not parsed by app)", "unknown")
        } else if variant.kind == "optical" {
            // WHOOP 4.0 R11 (#87): four slots, each a descriptor and two lanes of s24 samples (see the schema note).
            // A lane is read only when the frame holds all of it; a slot whose lanes are all zero is inactive.
            // Every R11 frame seen carries record subtype 11 at @5; another subtype is not read as this layout.
            guard u8(frame, 5, limit) == 11 else {
                fb.region(17, length, "optical payload, subtype not 11 (not decoded)", "unknown")
                return
            }
            guard let ppgStride = variant.ppgStride,
                  let ppgSamples = variant.ppgSamples,
                  let slotFrom = variant.slotFrom,
                  let slotStride = variant.slotStride,
                  let slots = variant.slots,
                  let descLen = variant.slotDescLen,
                  !variant.laneOffs.isEmpty else { return }
            // Same integral-mean rule used for IMU axis means above.
            func meanValue(_ mean: Double) -> ParsedValue {
                mean == mean.rounded() && !mean.isNaN ? .int(Int(mean)) : .double(mean)
            }
            var active: [Int] = []
            for k in 0..<slots {
                let slot = slotFrom + k * slotStride
                let n = k + 1
                guard slot + slotStride <= limit else { break }
                let desc = frame[slot..<(slot + descLen)].map { String(format: "%02x", $0) }.joined()
                fb.add(slot, descLen, "r11_slot\(n)_desc", "unknown", value: .string(desc),
                       note: n == 1 ? variant.note : "descriptor, not decoded")
                fb.parsed["r11_slot\(n)_desc"] = .string(desc)   // `add` keeps "unknown" fields out of parsed
                var anyNonZero = false
                for (laneIndex, laneOff) in variant.laneOffs.enumerated() {
                    let lane = laneIndex == 0 ? "a" : "b"
                    var vals: [Int] = []
                    for i in 0..<ppgSamples {
                        guard let v = s24(frame, slot + laneOff + i * ppgStride, limit) else { break }
                        vals.append(v)
                    }
                    guard vals.count == ppgSamples else { continue }
                    if vals.contains(where: { $0 != 0 }) { anyNonZero = true }
                    let mean = round1(Double(vals.reduce(0, +)) / Double(vals.count))
                    fb.add(slot + laneOff, ppgSamples * ppgStride, "r11_slot\(n)_\(lane)", "ppg",
                           value: .string("mean=\(formatMean(mean)) (\(vals.count)xs24)"))
                    fb.parsed["r11_slot\(n)_\(lane)_mean"] = meanValue(mean)
                    if n == 1, laneIndex == 0 {
                        fb.parsed["ppg_sample_count"] = .int(vals.count)
                        fb.parsed["ppg_mean"] = meanValue(mean)
                    }
                }
                if anyNonZero { active.append(n) }
            }
            fb.parsed["r11_active_slots"] = .intArray(active)
            if let trailerFrom = variant.trailerFrom {
                fb.region(trailerFrom, limit, "r11 trailer (constant in every frame seen)", "unknown")
            }
        }
    }

    postHooks["historical_data"] = { fb, frame, length, schema in
        guard let length = length else { return }
        let limit = payloadLimit(frame, trailerStart: length)
        let spec = schema.packet(forType: Int(frame[4]))
        // The layout version is the inner record's seq slot — a named inner field, bounded like any
        // other. Out of the payload it stays -1, which routes the record to the unmapped branch instead
        // of letting a checksum byte choose a field map. Mirrors the 5/MG twin in the interpreter.
        let version = u8(frame, 5, limit) ?? -1
        fb.parsed["hist_version"] = .int(version)

        // WHOOP 4.0 **v25** historical layout (issue #30, DX23876/noop_forge#87): 84 bytes, one of a burst of 40 the
        // strap writes about every 20 minutes BESIDE its per-second v24 records. It is an optical window in the
        // encoding 5/MG v26 uses: one absolute i32 code @19 and 24 saturating i16 deltas @23...70, so 25 samples
        // (about 26 per second). Evidence: on one 4.0 (41.17.6.0) 739 records had a live R11 frame of the same
        // clock tick; 734 equal samples 0, 2, ..., 48 of that frame's slot 1 lane A exactly, and the other five
        // differ only through deltas at the i16 rail.
        //
        // There is NO gravity in this record. @73/75/77 used to be read as 3 x i16 / 16384, and its "|g| of
        // 0.94-0.99 on 45/45 records" is the exponent of a small float: @71 is the f32 the v24 record of the same
        // tick carries as `motion_intensity@36`, and the upper half of any f32 from 0.008 to 0.5 is
        // 0x3C00...0x3F00, which over 16384 reads 0.94 to 0.98. @75 is an optical control word (v24 @78), the
        // supposed y axis; it can change inside a burst. @77 and @78, the supposed z, are two flag bytes that are
        // not decoded (docs/PROTOCOL_SENSORS.md has what they go with). No heart rate either, and
        // `extractHistoricalStreams` keeps the window out of the PPG heart-rate estimator (#194).
        if version == 25, frame.count >= 79 {
            if let unix = u32(frame, 11, limit) {
                fb.add(11, 4, "unix", "time", value: .int(Int(unix)), note: "real unix seconds")
                fb.parsed["unix"] = .int(Int(unix))
            }
            if let sub = u16(frame, 15, limit) {
                fb.add(15, 2, "subseconds", "time", value: .int(sub), note: "1/32768 s")
                fb.parsed["subseconds"] = .int(sub)
            }
            if let burst = u8(frame, 17, limit), burst > 0 {
                fb.add(17, 1, "burst_index", "ppg", value: .int(burst), note: "counts the bursts, not a channel id")
                fb.parsed["burst_index"] = .int(burst)
            }
            let deltas = stride(from: 23, to: 71, by: 2).compactMap { u16(frame, $0, limit) }
                .map { $0 >= 32768 ? $0 - 65536 : $0 }
            // The whole window or nothing: a shortened one would bank as a real window with fewer samples.
            if let base = u32(frame, 19, limit), deltas.count == 24 {
                let code = Int(Int32(truncatingIfNeeded: base))
                fb.add(19, 4, "ppg_base_code", "ppg", value: .int(code),
                       note: "absolute optical ADC code (signed), the window's first sample")
                fb.parsed["ppg_base_code"] = .int(code)
                fb.add(23, 48, "ppg_waveform", "ppg", value: .intArray(deltas),
                       note: "optical deltas, LE-i16; sample i+1 = base + running sum")
                fb.parsed["ppg_waveform"] = .intArray(deltas)
            }
            if let bits = u32(frame, 71, limit) {
                let motion = Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits)))
                if motion.isFinite, motion >= 0 {
                    fb.add(71, 4, "motion_intensity", "motion", value: .double(motion),
                           note: "the same second's v24 motion_intensity@36")
                    fb.parsed["motion_intensity"] = .double(motion)
                }
            }
            fb.parsed["rr_intervals"] = .intArray([])
            return
        }

        let mapped = spec.flatMap { schema.resolveVersion($0.versions, version) }
        // Unmapped firmware version: instead of dropping the whole record (→ no HR/R-R/GRAVITY → sleep
        // can never compute from the strap, issue #30), fall back to the canonical v24 DSP layout —
        // firmware versions overwhelmingly share it (the schema notes V12 == V24). We then accept it
        // ONLY if it decodes to something physically real (validated after the field decode below): a
        // wrong layout yields random f32 gravity whose magnitude is nowhere near 1 g, so it's rejected
        // and the record is left raw. Mapped versions are unaffected.
        let usingFallback = (mapped == nil)
        guard let entry = mapped ?? spec.flatMap({ schema.resolveVersion($0.versions, 24) }) else {
            fb.region(7, length, "HISTORICAL_DATA v\(version) (unmapped layout)", "unknown")
            return
        }
        for fld in entry.fields {
            guard let dtype = fld.dtype else { continue }
            let value: ParsedValue
            switch dtype {
            case "u8", "u16", "u32":
                guard let v = readHistInt(frame, fld.off, dtype, limit) else { continue }
                if let enumKey = fld.`enum` {
                    value = .string(schema.enumName(enumKey, v))
                } else {
                    value = .int(v)
                }
            case "f32":
                guard let d = f32(frame, fld.off, limit) else { continue }
                value = .double(d)  // NO rounding — float32->Double is exact.
            default:
                continue
            }
            fb.add(fld.off, fld.len, fld.name, fld.cat, value: value, note: fld.note)
        }
        // `rr_intervals` holds beats. A v24 stand-in (`Whoop4RRStandIn`: exactly 333, 500 or 2400 ms while bit 0
        // of @32 is set) stays in the decode as its `rr[i]` entry and, when a record carries one, the whole list as
        // the strap wrote it stays under `rr_as_read`. Version 24 only, never the fallback.
        var rrVals: [Int] = []
        var rrAsRead: [Int] = []
        let standInFlag = version == 24 && !usingFallback ? u8(frame, Whoop4RRStandIn.flagOffset, limit) : nil
        if let rrFirst = entry.rrFirstOff {
            let rrn = fb.parsed["rr_count"]?.intValue ?? 0
            for i in 0..<min(rrn, 4) {
                let o = rrFirst + i * 2
                if let v = u16(frame, o, limit), v != 0 {
                    let standIn = Whoop4RRStandIn.isStandIn(rrMs: v, flagByte: standInFlag)
                    fb.add(o, 2, "rr[\(i)]", "rr", value: .int(v),
                           note: standIn ? "ms, a stand-in and not a beat (@32 bit 0)" : "ms")
                    rrAsRead.append(v)
                    if !standIn { rrVals.append(v) }
                }
            }
        }
        fb.parsed["rr_intervals"] = .intArray(rrVals)
        if rrAsRead.count != rrVals.count { fb.parsed["rr_as_read"] = .intArray(rrAsRead) }

        // WHOOP 4.0 v24 @86 (`spo2_candidate_86`) carries two kinds of output, and reading bits out of a
        // percent-like value would invent flags (97 = 0x61 would look like 0x01). On one WHOOP 4.0 (41.17.6.0,
        // 170,111 records) @86 was 0 outside measurement windows in every record; inside them (3,059 records,
        // slot drive codes @81/@83 low nibbles 11/6 to 11/11) it was 77-100 in 1,332 records and one of 23
        // status bytes, all with bit 0x40 clear, in 1,726; one record held 0x48, which fits neither. So when
        // @86 is non-zero, `spo2_byte_class` says which kind it is and `spo2_status_bits` repeats a status byte
        // as a bit set (bit meanings not established). The value stays unvalidated as SpO2; the raw byte is
        // unchanged in `spo2_candidate_86`. Nothing is emitted for 0. Version 24 only, never the fallback.
        if version == 24, !usingFallback, let v = u8(frame, 86, limit), v != 0,
           let d2 = u8(frame, 81, limit), let d3 = u8(frame, 83, limit) {
            let listedPair = (d2 & 0x0F) == 11 && (6...11).contains(d3 & 0x0F)
            let cls: String
            if listedPair && (77...100).contains(v) {
                cls = "percent_like"
            } else if listedPair && whoop4SpO2StatusBytes.contains(v) {
                cls = "status"
            } else {
                cls = "unknown"
            }
            fb.add(86, 1, "spo2_byte_class", "spo2", value: .string(cls),
                   note: "percent_like (77-100) / status (one of 23 seen status bytes) / unknown, under drive pairs 11/6-11/11 (WHOOP 4.0 41.17.6.0)")
            if cls == "status" {
                fb.add(86, 1, "spo2_status_bits", "spo2", value: .int(v),
                       note: "the @86 status byte as a bit set; bit meanings not established")
            }
        }

        // WHOOP 4.0 v24 band sleep_state: bits 4-5 of @84 carry the strap's own state machine, 0 wake /
        // 1 still / 2 asleep / 3 up — the same codes and bit position as the 5/MG v18 @81 byte, so it feeds the
        // same `sleep_state` key, persist path and H7/H9 guards. Measured on a WHOOP 4.0 (41.17.6.0): equal to
        // @34 bits 5-6 in 114,971/114,971 records, and every firmware console "SLEEPFLAG: moving from state A
        // to B" line (15/15) has a record transition with the same A→B. Version 24 only: v12 and the
        // unmapped-version fallback have no measured records. `sleep_state_byte` keeps the whole byte; its
        // other bits are not interpreted on a WHOOP 4.0 (the 5/MG b0-1 / b2-3 meanings are not assumed).
        if version == 24, !usingFallback, let sb = u8(frame, 84, limit) {
            fb.add(84, 1, "sleep_state", "sleep", value: .int((sb >> 4) & 3),
                   note: "0 wake/1 still/2 asleep/3 up (WHOOP 4.0 band state, bits 4-5; not deep/REM/light)")
            fb.add(84, 1, "sleep_state_byte", "sleep", value: .int(sb),
                   note: "the RAW @84 byte, all 8 bits (b4-5 sleep_state; other bits not interpreted on a WHOOP 4.0)")
        }

        // WHOOP 4.0 v24 @79, the high byte of the @78 slot-control word (#87). Measured on one strap
        // (41.17.6.0) against live R11 frames joined at the exact device tick:
        // - bits 0-3 are the optical preset of the NEXT R11 frame: preset p gives slot-1 drive (descriptor
        //   u16 @3) 3:600, 5:900, 6:1150, 7:1400, 8:1750, 9:2200, 10:2750, 11:3350, in 24,219/24,219 pairs;
        // - bit 4 / bit 6: slot 1 lane A / lane B clipped high (more than 40 of its 50 samples at the
        //   positive rail, 2^19 - 1), same record: 23 / 36 cases, 0 disagreements in 24,219 frames. Lane B pins
        //   the cutoff at 41 (a frame with 40 samples at the rail is unflagged); lane A only bounds it to 36-41;
        // - bits 5 / 7 go with lane A / B running low: ">= 41 of 50 samples <= -131072" fits 24 / 27 cases with
        //   0 errors (any count 36-44 also fits), but the positives come from 3 runs, so they stay in the raw byte.
        // Version 24 only, never the fallback.
        if version == 24, !usingFallback, let c = u8(frame, 79, limit) {
            fb.add(79, 1, "optical_preset_next", "ppg", value: .int(Int(c & 0x0F)),
                   note: "optical preset of the next R11 frame (bits 0-3 of @79); slot-1 drive 3:600 5:900 6:1150 7:1400 8:1750 9:2200 10:2750 11:3350 (WHOOP 4.0 41.17.6.0; units unknown)")
            fb.add(79, 1, "optical_clip_a", "quality", value: .int(Int((c >> 4) & 1)),
                   note: "1 = slot-1 lane A clipped high (bit 4 of @79; >40 of 50 samples at 2^19-1, 23/23, 0 false in 24,219 frames)")
            fb.add(79, 1, "optical_clip_b", "quality", value: .int(Int((c >> 6) & 1)),
                   note: "1 = slot-1 lane B clipped high (bit 6 of @79; >40 of 50 samples at 2^19-1, 36/36, 0 false in 24,219 frames)")
            fb.add(79, 1, "optical_ctl_79", "ppg", value: .int(Int(c)),
                   note: "the RAW @79 byte (bits 0-3 preset, 4/6 clip A/B; bits 5/7 lane A/B running low, candidate only, not interpreted)")
        }

        // Validate the v24-layout guess for an unmapped version: gravity is the DSP-separated
        // orientation vector, so |gravity| ≈ 1 g on a real record regardless of motion. If the magnitude
        // isn't ~1 g (or HR is implausible), the layout doesn't fit this firmware — drop the decoded
        // biometrics so nothing garbage is stored, and leave the record raw (the Backfiller then logs the
        // unmapped version, issue #30). Mapped versions skip this entirely.
        if usingFallback {
            let gx = fb.parsed["gravity_x"]?.doubleValue ?? Double.nan
            let gy = fb.parsed["gravity_y"]?.doubleValue ?? Double.nan
            let gz = fb.parsed["gravity_z"]?.doubleValue ?? Double.nan
            let mag = (gx * gx + gy * gy + gz * gz).squareRoot()
            let hr = fb.parsed["heart_rate"]?.intValue ?? 0
            if !((0.8...1.2).contains(mag) && (25...230).contains(hr)) {
                for k in ["heart_rate", "rr_count", "rr_intervals",
                          "gravity_x", "gravity_y", "gravity_z", "unix", "subseconds"] {
                    fb.parsed.removeValue(forKey: k)
                }
                fb.region(7, length, "HISTORICAL_DATA v\(version) (unmapped; v24 layout rejected)", "unknown")
            }
        }
    }

    postHooks["metadata"] = { fb, frame, length, _ in
        guard let length = length else { return }
        // The metadata TYPE byte is read by the interpreter's schema pass, which is bounded there; this
        // hook only reads the timestamp/trim block, and `payloadLimit` is the same minimum the previous
        // `min(length, count)` computed — so no metadata value has ever come out of the CRC32 trailer.
        let payEnd = payloadLimit(frame, trailerStart: length)
        guard 7 < payEnd else { return }
        let pay = Array(frame[7..<payEnd])
        if pay.count >= 14 {
            // struct '<LHLL': u32, u16, u32, u32
            let unix = UInt32(pay[0]) | (UInt32(pay[1]) << 8) | (UInt32(pay[2]) << 16) | (UInt32(pay[3]) << 24)
            let ss = Int(pay[4]) | (Int(pay[5]) << 8)
            let unk0 = UInt32(pay[6]) | (UInt32(pay[7]) << 8) | (UInt32(pay[8]) << 16) | (UInt32(pay[9]) << 24)
            let trim = UInt32(pay[10]) | (UInt32(pay[11]) << 8) | (UInt32(pay[12]) << 16) | (UInt32(pay[13]) << 24)
            fb.add(7, 4, "unix", "time", value: .int(Int(unix)))
            fb.add(11, 2, "subsec", "time", value: .int(ss))
            fb.add(13, 4, "unk0", "meta", value: .int(Int(unk0)))
            fb.add(17, 4, "trim_cursor", "meta", value: .int(Int(trim)), note: "ack with this to advance")
        }
    }

    postHooks["console_logs"] = { fb, frame, length, _ in
        guard let length = length else { return }
        var txt = ""
        let lo = 11
        // The log text ends one byte before the CRC32 trailer, and never past the bytes we hold: the
        // same D7 minimum, so a truncated frame yields a shorter string instead of no string at all.
        let hi = min(length - 1, payloadLimit(frame, trailerStart: length))
        if lo < hi && hi <= frame.count {
            txt = String(decoding: Array(frame[lo..<hi]), as: UTF8.self)
        }
        let head = String(txt.prefix(80))
        fb.region(7, length, "console log text", "text", note: head)
        // Cap the stored value: a garbled/malicious peer could otherwise pin up to ~64 KB of
        // arbitrary bytes per frame as a String on the parse path. A log line is never this long.
        fb.parsed["log"] = .string(String(txt.prefix(2048)))
    }
}
