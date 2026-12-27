import Foundation

// MARK: - What a training sensor said (stage 3, S3.5)
//
// The record behind "Check a sensor" in the Test Centre. A tester connects a sensor, moves it for a minute, and the
// record says what was heard: which services and characteristics, how many packets, which fields in them with which
// range, what could not be read, what went wrong and with which code. It claims nothing beyond that. A field counts as
// heard when it was decoded, a failure carries the raw code and where it came from, and a sensor that sent nothing reads
// as silent, not as broken.
//
// Pure value type: the Bluetooth code of each platform calls `sawService`, `packet`, `error` and so on with the time it
// happened; tests do the same with bytes from the specification. It holds no name, address or serial number, so the
// report can be sent as it is. It lives in memory while the page is open and is never stored.
//
// Reference: Bluetooth SIG "Fitness Machine Service" 1.0 (control point 0x2AD9: response op code 0x80 and its result
// codes) and the services named in `FitnessSensorDecode` and `FTMSDecode`.

public struct SensorDiagnosis: Codable, Equatable, Sendable {

    /// What the tester says it is. Decides which fields the verdict looks for.
    public enum Device: String, Codable, CaseIterable, Sendable {
        case heartRate, powerMeter, cyclingSensor, footpod, runningPower, trainer, treadmill, rower

        /// The fields this kind of sensor exists for.
        public var wanted: [Field] {
            switch self {
            case .heartRate: return [.heartRate]
            case .powerMeter: return [.power]
            case .cyclingSensor: return [.wheelRevolutions, .crankRevolutions]
            case .footpod: return [.speed, .cadence]
            case .runningPower: return [.power]
            case .trainer: return [.power, .speed]
            case .treadmill: return [.speed]
            case .rower: return [.cadence]
            }
        }

        /// The services a search for sensors looks for.
        public static let services = ["1814", "1816", "1818", "1826", "180D"]

        /// What a device most likely is, from what it advertises. `machine` is the service data of a gym machine: one
        /// byte of flags, then two with a bit per machine type (Fitness Machine Service 1.0, section 3.1). A power meter
        /// in a trainer advertises both, so the machine goes first. Nil when nothing of it is known here.
        public init?(advertised uuids: [String], machine: [UInt8]? = nil) {
            let ids = Set(uuids.map(SensorDiagnosis.short))
            if ids.contains("1826") {
                let types = machine.flatMap { $0.count >= 3 ? Int($0[1]) | Int($0[2]) << 8 : nil } ?? 0
                if types & 1 << 5 != 0 { self = .trainer }
                else if types & 1 << 0 != 0 { self = .treadmill }
                else if types & 1 << 4 != 0 { self = .rower }
                else { self = .trainer }
            } else if ids.contains("1818") { self = .powerMeter }
            else if ids.contains("1816") { self = .cyclingSensor }
            else if ids.contains("1814") { self = .footpod }
            else if ids.contains("180D") { self = .heartRate }
            else { return nil }
        }
    }

    /// A decoded field. The unit is fixed: bpm, W, revolutions or steps a minute, m/s, m, kcal, s, or a running count.
    public enum Field: String, Codable, CaseIterable, Sendable {
        case heartRate, power, cadence, speed, distance, strideLength, wheelRevolutions, crankRevolutions, energy, elapsedTime
    }

    /// Where in the connection something went wrong.
    public enum Stage: String, Codable, CaseIterable, Sendable {
        case scan, connect, discover, subscribe, read, write, disconnect
    }

    /// Whose number a code is. Two systems use the same small integers for different things, so a code never travels
    /// without this.
    public enum CodeDomain: String, Codable, CaseIterable, Sendable {
        /// iOS and macOS: `CBError`, `CBATTError`.
        case coreBluetooth, coreBluetoothATT
        /// Android: the status of a `BluetoothGattCallback`, and what a call of the platform returned.
        case androidGatt, androidCall
        /// The answer of a trainer's control point.
        case fitnessMachine
    }

    public struct Problem: Codable, Equatable, Hashable, Sendable {
        public var stage: Stage
        public var domain: CodeDomain
        public var code: Int
        /// The characteristic concerned, nil for the connection itself.
        public var characteristic: String?
        /// Seconds after the record began.
        public var after: Double
    }

    public struct Range: Codable, Equatable, Hashable, Sendable {
        public var count = 0
        public var low = Double.infinity
        public var high = -Double.infinity
        public var last = 0.0
        mutating func add(_ v: Double) { count += 1; low = min(low, v); high = max(high, v); last = v }
    }

    /// One characteristic that notified.
    public struct Channel: Codable, Equatable, Sendable {
        public var uuid: String
        public var packets = 0
        /// Packets no field came out of.
        public var unread = 0
        /// Packet lengths and how often each came.
        public var lengths: [Int: Int] = [:]
        /// The flag words seen (the first one or two bytes, by the specification of the characteristic).
        public var flags: Set<Int> = []
        public var fields: [Field: Range] = [:]
        /// The first few packets as hex, and one for every flag word not seen before.
        public var examples: [String] = []
        public var firstAt = 0.0
        public var lastAt = 0.0
        /// The longest silence between two packets, seconds.
        public var longestGap = 0.0

        /// Packets a second; nil for a single packet.
        public var perSecond: Double? { packets > 1 && lastAt > firstAt ? Double(packets - 1) / (lastAt - firstAt) : nil }
    }

    /// Enough to see a pattern, few enough to paste into a message.
    static let maxExamples = 8, maxProblems = 40, maxFlags = 64

    public let device: Device
    /// Unix second the record began.
    public let startedAt: Double
    /// 16-bit services and characteristics the sensor listed, upper case.
    public private(set) var services: Set<String> = []
    public private(set) var characteristics: Set<String> = []
    public private(set) var channels: [String: Channel] = [:]
    public private(set) var problems: [Problem] = []
    public private(set) var connected = false
    /// Time of the last event, so a report made twice does not depend on when it is read.
    public private(set) var endedAt: Double

    public init(device: Device, startedAt: Double) {
        self.device = device; self.startedAt = startedAt; endedAt = startedAt
    }

    // MARK: Events

    public mutating func didConnect(at ts: Double) { connected = true; touch(ts) }

    public mutating func sawService(_ uuid: String, characteristics list: [String] = [], at ts: Double) {
        services.insert(Self.short(uuid))
        characteristics.formUnion(list.map(Self.short))
        touch(ts)
    }

    public mutating func error(_ stage: Stage, _ domain: CodeDomain, _ code: Int, characteristic: String? = nil,
                               at ts: Double) {
        touch(ts)
        guard problems.count < Self.maxProblems else { return }
        problems.append(Problem(stage: stage, domain: domain, code: code, characteristic: characteristic.map(Self.short),
                                after: ts - startedAt))
    }

    /// One notification or read value.
    public mutating func packet(_ uuid: String, _ bytes: [UInt8], at ts: Double) {
        touch(ts)
        let id = Self.short(uuid)
        var c = channels[id] ?? Channel(uuid: id, firstAt: ts, lastAt: ts)
        c.longestGap = max(c.longestGap, ts - c.lastAt)
        c.lastAt = ts
        c.packets += 1
        c.lengths[bytes.count, default: 0] += 1
        let flags = Self.flags(id, bytes)
        let isNew = flags.map { !c.flags.contains($0) } ?? false
        if let flags, c.flags.count < Self.maxFlags { c.flags.insert(flags) }
        if c.examples.count < 3 || (isNew && c.examples.count < Self.maxExamples) {
            c.examples.append(bytes.prefix(64).map { String(format: "%02x", $0) }.joined())
        }
        let fields = Self.fields(id, bytes)
        if fields.isEmpty { c.unread += 1 }
        for (field, value) in fields { c.fields[field, default: Range()].add(value) }
        channels[id] = c
        if id == "2AD9", let failed = Self.controlPointFailure(bytes) {
            error(.write, .fitnessMachine, failed, characteristic: id, at: ts)
        }
    }

    private mutating func touch(_ ts: Double) { endedAt = max(endedAt, ts) }

    // MARK: What it means

    public enum Verdict: String, Codable, CaseIterable, Sendable {
        /// Every field this kind of sensor exists for was read.
        case works
        /// Some were read, `missing` were not.
        case partly
        /// Packets came, but none of the wanted fields was in them.
        case notUnderstood
        /// Connected, nothing was sent.
        case silent
        case neverConnected
    }

    public var heard: Set<Field> { Set(channels.values.flatMap { $0.fields.keys }) }

    /// Wanted fields that never came. A speed and cadence sensor measures one of the two or both, so one is enough.
    public var missing: [Field] {
        let absent = device.wanted.filter { !heard.contains($0) }
        return device == .cyclingSensor && absent.count < device.wanted.count ? [] : absent
    }

    public var verdict: Verdict {
        if channels.values.contains(where: { $0.packets > 0 }) {
            if missing.isEmpty { return .works }
            return missing.count < device.wanted.count ? .partly : .notUnderstood
        }
        return connected ? .silent : .neverConnected
    }

    /// The record as text for a bug report: facts and codes in a fixed order and in English, like the strap log.
    public var report: String {
        func n(_ v: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }
        var out = ["sensor diagnosis v1", "device: \(device.rawValue)", "verdict: \(verdict.rawValue)",
                   "seconds: \(n(endedAt - startedAt))",
                   "services: \(services.sorted().joined(separator: " "))",
                   "characteristics: \(characteristics.sorted().joined(separator: " "))"]
        if !missing.isEmpty { out.append("missing: \(missing.map(\.rawValue).joined(separator: " "))") }
        for c in channels.values.sorted(by: { $0.uuid < $1.uuid }) {
            let rate = c.perSecond.map { "\(n($0))/s" } ?? "-"
            out.append("\(c.uuid): packets \(c.packets), unread \(c.unread), rate \(rate), longest gap \(n(c.longestGap)) s")
            out.append("  lengths: " + c.lengths.sorted { $0.key < $1.key }.map { "\($0.key)x\($0.value)" }.joined(separator: " "))
            if !c.flags.isEmpty {
                out.append("  flags: " + c.flags.sorted().map { String(format: "0x%04x", $0) }.joined(separator: " "))
            }
            for (field, r) in c.fields.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                out.append("  \(field.rawValue): \(r.count) values, \(n(r.low)) to \(n(r.high)), last \(n(r.last))")
            }
            for e in c.examples { out.append("  hex \(e)") }
        }
        for p in problems {
            let name = p.domain == .fitnessMachine ? Self.controlPointResult(p.code).map { " (\($0))" } ?? "" : ""
            out.append("error after \(n(p.after)) s: \(p.stage.rawValue) \(p.domain.rawValue) \(p.code)\(name)"
                + (p.characteristic.map { " at \($0)" } ?? ""))
        }
        return out.joined(separator: "\n")
    }

    // MARK: Reading a packet

    /// "00002A63-0000-1000-8000-00805F9B34FB" and "2a63" both read "2A63"; a vendor's own UUID stays whole.
    static func short(_ uuid: String) -> String {
        let u = uuid.uppercased()
        let base = "-0000-1000-8000-00805F9B34FB"
        return u.count == 36 && u.hasPrefix("0000") && u.hasSuffix(base) ? String(u.dropFirst(4).prefix(4)) : u
    }

    /// The flag word in front of the fields: 8 bits for heart rate, speed and cadence, 16 for power and gym machines, 24
    /// for the elliptical.
    static func flags(_ uuid: String, _ b: [UInt8]) -> Int? {
        let size: Int
        switch uuid {
        case "2A37", "2A53", "2A5B": size = 1
        case "2A63", "2ACD", "2AD1", "2AD2": size = 2
        case "2ACE": size = 3
        default: return nil
        }
        return b.count >= size ? (0..<size).reduce(0) { $0 | Int(b[$1]) << (8 * $1) } : nil
    }

    static func fields(_ uuid: String, _ b: [UInt8]) -> [Field: Double] {
        var out: [Field: Double] = [:]
        if uuid == "2A37" {
            // Heart Rate Measurement: bit 0 of the flags says whether the value takes one byte or two.
            if let flags = b.first, flags & 0x01 == 0, b.count > 1 { out[.heartRate] = Double(b[1]) }
            else if b.count > 2 { out[.heartRate] = Double(Int(b[1]) | Int(b[2]) << 8) }
        } else if let r = FitnessSensorDecode.decode(uuid16: uuid, b) {
            out[.speed] = r.speedMps
            out[.cadence] = r.runningCadenceSpm.map(Double.init)
            out[.distance] = r.totalDistanceM
            out[.strideLength] = r.strideLengthM
            out[.power] = r.instantaneousPowerWatts.map(Double.init)
            out[.wheelRevolutions] = r.cumulativeWheelRevolutions.map(Double.init)
            out[.crankRevolutions] = r.cumulativeCrankRevolutions.map(Double.init)
        } else if let r = FTMSDecode.decode(uuid16: uuid, b) {
            out[.speed] = r.speedKmh.map { $0 / 3.6 }
            out[.cadence] = r.cadence
            out[.power] = r.powerWatts.map(Double.init)
            out[.distance] = r.distanceM.map(Double.init)
            out[.energy] = r.totalEnergyKcal.map(Double.init)
            out[.heartRate] = r.heartRate.map(Double.init)
            out[.elapsedTime] = r.elapsedTimeSec.map(Double.init)
        }
        return out
    }

    // MARK: A trainer's control point

    /// The result of a control point answer (0x80, the request it answers, the result) when it is not "success".
    static func controlPointFailure(_ b: [UInt8]) -> Int? {
        b.count >= 3 && b[0] == 0x80 && b[2] != 0x01 ? Int(b[2]) : nil
    }

    /// The names the specification gives the result codes.
    public static func controlPointResult(_ code: Int) -> String? {
        switch code {
        case 0x01: return "success"
        case 0x02: return "op code not supported"
        case 0x03: return "invalid parameter"
        case 0x04: return "operation failed"
        case 0x05: return "control not permitted"
        default: return nil
        }
    }
}
