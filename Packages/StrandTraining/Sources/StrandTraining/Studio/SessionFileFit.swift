import Foundation

// MARK: - A planned session as a FIT workout file (training overhaul S5.3)
//
// Three kinds of message after the header, by the public FIT profile: `file_id` (0, type 5 = workout), `workout` (26)
// and one `workout_step` (27) per step. A repeated group is its steps followed by a repeat step that points back at the
// first of them, so nothing is unrolled. Offsets the profile asks for: watts + 1000, beats + 100; below that the
// number is a percentage. Speed is in millimetres per second and has no percentage.
//
// `RouteExporter` (StrandImport) writes recorded activities; it cannot be imported here, so the few byte helpers are
// repeated.
//
// Analysis migration required: no.

extension SessionFile {
    private static let unixToFit = 631_065_600
    private static let nameBytes = 32
    private static let stepNameBytes = 24

    static func fit(_ items: [Item], name: String, session: StudioSession, percent: Bool, options: Options,
                    maxHeartRate: Double?, notes: inout Set<Note>) throws -> [UInt8] {
        var steps: [[UInt8]] = []
        for item in items { try fitItem(item, percent: percent, maxHeartRate: maxHeartRate, into: &steps, notes: &notes) }
        guard steps.count <= 1_000 else { throw Refusal.tooLong }

        var body: [UInt8] = []
        define(&body, 0, global: 0, [(0, 1, 0x00), (1, 2, 0x84), (3, 4, 0x8C), (4, 4, 0x86)])
        body += [0x00, 5]
        put16(&body, 255)   // manufacturer "development"
        put32(&body, serial(session.id))
        put32(&body, min(max(options.createdAt - unixToFit, 0), Int(UInt32.max) - 1))

        let swim = session.family == .swimming
        var fields: [(Int, Int, UInt8)] = [(4, 1, 0x00), (11, 1, 0x00), (6, 2, 0x84), (8, nameBytes, 0x07)]
        if swim { fields += [(14, 2, 0x84), (15, 1, 0x00)] }
        define(&body, 1, global: 26, fields)
        let sport = fitSport(session.family)
        body += [0x01, sport.sport, sport.sub]
        put16(&body, steps.count)
        body += fixed(name, nameBytes)
        if swim {
            put16(&body, min(max(options.poolLengthM, 10), 100) * 100)
            body.append(0)   // metres
        }

        define(&body, 2, global: 27, [(254, 2, 0x84), (1, 1, 0x00), (2, 4, 0x86), (3, 1, 0x00), (4, 4, 0x86),
                                      (5, 4, 0x86), (6, 4, 0x86), (7, 1, 0x00), (0, stepNameBytes, 0x07)])
        for (i, step) in steps.enumerated() {
            body.append(0x02)
            put16(&body, i)
            body += step
        }

        var file: [UInt8] = [14, 0x20]
        put16(&file, 2_140)   // protocol 2.0 and this profile version, as in the activities RouteExporter writes
        put32(&file, body.count)
        file += Array(".FIT".utf8)
        put16(&file, crc(file))
        file += body
        put16(&file, crc(file))
        return file
    }

    /// Appends the bytes of `item`, each step without its index.
    private static func fitItem(_ item: Item, percent: Bool, maxHeartRate: Double?, into out: inout [[UInt8]],
                                notes: inout Set<Note>) throws {
        guard out.count <= 1_000 else { throw Refusal.tooLong }
        switch item {
        case .group(let repeats, let inner):
            let first = out.count
            for i in inner { try fitItem(i, percent: percent, maxHeartRate: maxHeartRate, into: &out, notes: &notes) }
            guard repeats > 1 else { return }
            // repeat_until_steps_cmplt: back to `first`, `repeats` rounds in all.
            out.append(fitStep(6, first, target: (2, min(repeats, 1_000), nil, nil), intensity: 0xFF, text: nil))
        case .step(let s):
            let length: (UInt8, Int)
            switch s.length {
            case .seconds(let n): length = (0, min(n, 4_000_000) * 1_000)
            case .meters(let m): length = (1, Int((min(m, 40_000_000) * 100).rounded()))
            case .untilHeartRateBelow(let bpm, _):
                length = (2, min(max(bpm, 0), 250) + 100)
                notes.insert(.recoveryWithoutLimit)
            case .open: length = (5, 0)
            }
            let intensity: UInt8
            switch s.role {
            case .warmup: intensity = 2
            case .cooldown: intensity = 3
            case .recover: intensity = 1
            case .work, .steady, .strides, .drill: intensity = 0
            }
            out.append(fitStep(length.0, length.1, target: fitTarget(s, percent: percent, maxHeartRate: maxHeartRate,
                                                                     notes: &notes),
                               intensity: intensity, text: s.text))
        }
    }

    private typealias FitTarget = (type: UInt8, value: Int, low: Int?, high: Int?)
    private static let openTarget: FitTarget = (2, 0, nil, nil)

    /// Speed (0), pulse (1), power (4) or open (2). A target of 0 with a low and a high value is a range.
    private static func fitTarget(_ s: Step, percent: Bool, maxHeartRate: Double?,
                                  notes: inout Set<Note>) -> FitTarget {
        if s.untargeted { return openTarget }
        func pulse(_ band: ClosedRange<Int>) -> FitTarget {
            if percent, let top = maxHeartRate {
                func share(_ v: Int) -> Int { min(max(Int((Double(v) / top * 100).rounded()), 1), 100) }
                return (1, 0, share(band.lowerBound), share(band.upperBound))
            }
            if percent { notes.insert(.staysAbsolute) }
            return (1, 0, band.lowerBound + 100, band.upperBound + 100)
        }
        if s.pulseFirst, let band = s.pulse { return pulse(band) }
        if s.watts != nil || (percent && s.onBike && s.share != nil) {
            noteShare(s, &notes)
            if percent, s.onBike, let share = s.share {
                return (4, 0, Int((share.lowerBound * 100).rounded()), Int((share.upperBound * 100).rounded()))
            }
            if let watts = s.watts {
                if percent { notes.insert(.staysAbsolute) }
                return (4, 0, watts.lowerBound + 1_000, watts.upperBound + 1_000)
            }
        }
        if let pace = s.pace, pace.lowerBound > 0 {
            noteShare(s, &notes)
            if percent { notes.insert(.staysAbsolute) }
            func speed(_ secondsPerKm: Int) -> Int { Int((1_000_000 / Double(secondsPerKm)).rounded()) }
            return (0, 0, speed(pace.upperBound), speed(pace.lowerBound))
        }
        if let band = s.pulse { return pulse(band) }
        notes.insert(.targetLeftOut)
        return openTarget
    }

    private static func fitStep(_ durationType: UInt8, _ duration: Int, target: FitTarget, intensity: UInt8,
                                text: String?) -> [UInt8] {
        var b: [UInt8] = [durationType]
        if durationType == 5 { b += [0xFF, 0xFF, 0xFF, 0xFF] } else { put32(&b, duration) }
        b.append(target.type)
        put32(&b, target.value)
        for v in [target.low, target.high] { if let v { put32(&b, v) } else { b += [0xFF, 0xFF, 0xFF, 0xFF] } }
        b.append(intensity)
        return b + fixed(text ?? "", stepNameBytes)
    }

    private static func fitSport(_ family: PlannedDay.Family) -> (sport: UInt8, sub: UInt8) {
        switch family {
        case .running: return (1, 0)
        case .cycling: return (2, 0)
        case .swimming: return (5, 17)   // lap swimming
        case .walking: return (11, 0)
        case .rowing: return (15, 0)
        case .hiking: return (17, 0)
        case .strength, .mobility, .hiit, .other: return (0, 0)
        }
    }

    // MARK: Bytes

    private static func put16(_ b: inout [UInt8], _ v: Int) {
        b += [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)]
    }

    private static func put32(_ b: inout [UInt8], _ v: Int) {
        for shift in [0, 8, 16, 24] { b.append(UInt8(truncatingIfNeeded: v >> shift)) }
    }

    private static func define(_ b: inout [UInt8], _ local: UInt8, global: Int, _ fields: [(Int, Int, UInt8)]) {
        b += [0x40 | local, 0, 0]
        put16(&b, global)
        b.append(UInt8(fields.count))
        for f in fields { b += [UInt8(f.0), UInt8(f.1), f.2] }
    }

    /// UTF-8 in a field of `size` bytes, cut at a whole character and closed by at least one zero.
    private static func fixed(_ text: String, _ size: Int) -> [UInt8] {
        var out: [UInt8] = []
        for c in text {
            let next = Array(String(c).utf8)
            if out.count + next.count >= size { break }
            out += next
        }
        return out + [UInt8](repeating: 0, count: size - out.count)
    }

    /// A number the device can tell two sessions apart by: FNV-1a over the session's id, never 0 (invalid).
    static func serial(_ id: String) -> Int {
        var h: UInt32 = 2_166_136_261
        for byte in id.utf8 { h = (h ^ UInt32(byte)) &* 16_777_619 }
        return h == 0 ? 1 : Int(h)
    }

    /// The FIT CRC-16.
    static func crc(_ data: [UInt8]) -> Int {
        var crc: UInt16 = 0
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xA001 : crc >> 1 }
        }
        return Int(crc)
    }
}
