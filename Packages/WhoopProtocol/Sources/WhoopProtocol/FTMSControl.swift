import Foundation

// MARK: - FTMS trainer control: the bytes (training overhaul S5.2)
//
// What a smart trainer says about itself and what an app may ask of it over the Fitness Machine Service (0x1826):
//   Fitness Machine Feature        0x2ACC  read      two u32 bit fields: what it measures, what it can be told
//   Indoor Bike Data               0x2AD2  notify    decoded in full here; `FTMSDecode.indoorBike` keeps the live subset
//   Supported Power Range          0x2AD8  read      sint16 minimum, sint16 maximum, u16 step, watts
//   Supported Resistance Range     0x2AD6  read      sint16 minimum, sint16 maximum, u16 step, 0.1
//   Fitness Machine Control Point  0x2AD9  write with response, answers by indication: 0x80, request op code, result
//   Fitness Machine Status         0x2ADA  notify
//
// Follows the public Bluetooth SIG Fitness Machine Service specification; op codes, bit positions and field widths were
// checked against pycycling (MIT, Copyright (c) 2020 Zachary Bull, `ftms_parsers` at 7d80ae2), see ATTRIBUTION.md.
//
// SAFETY: these commands go to a trainer the wearer pairs, never to a strap. Only what the ERG mode needs can be
// written: ask for control, set watts, start or resume, pause, stop, and reset, which hands the trainer back. The
// op codes that change something lasting (wheel circumference, spin-down calibration) are named so an answer can be
// logged, and there is no way to encode them. All input is untrusted: every read is bounds-checked.
//
// Pure: no CoreBluetooth. Analysis migration required: no.

public enum FTMSUUID {
    public static let service = "1826"
    public static let feature = "2ACC"
    public static let indoorBikeData = "2AD2"
    public static let supportedResistanceRange = "2AD6"
    public static let supportedPowerRange = "2AD8"
    public static let controlPoint = "2AD9"
    public static let status = "2ADA"
}

private func le16(_ b: [UInt8], _ i: Int) -> Int? {
    guard i >= 0, i + 1 < b.count else { return nil }
    return Int(b[i]) | Int(b[i + 1]) << 8
}

private func les16(_ b: [UInt8], _ i: Int) -> Int? {
    le16(b, i).map { $0 >= 0x8000 ? $0 - 0x10000 : $0 }
}

private func le32(_ b: [UInt8], _ i: Int) -> UInt32? {
    guard i >= 0, i + 3 < b.count else { return nil }
    return UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
}

private func bytes16(_ v: Int) -> [UInt8] {
    let u = UInt16(truncatingIfNeeded: v)
    return [UInt8(u & 0xFF), UInt8(u >> 8)]
}

// MARK: - Feature

/// What the trainer measures (`machine`) and what it can be told (`targets`).
public struct FTMSFeatures: Equatable, Sendable {
    public struct Machine: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let averageSpeed = Machine(rawValue: 1 << 0)
        public static let cadence = Machine(rawValue: 1 << 1)
        public static let totalDistance = Machine(rawValue: 1 << 2)
        public static let resistanceLevel = Machine(rawValue: 1 << 7)
        public static let expendedEnergy = Machine(rawValue: 1 << 9)
        public static let heartRate = Machine(rawValue: 1 << 10)
        public static let elapsedTime = Machine(rawValue: 1 << 12)
        public static let powerMeasurement = Machine(rawValue: 1 << 14)
    }

    public struct Targets: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let speed = Targets(rawValue: 1 << 0)
        public static let inclination = Targets(rawValue: 1 << 1)
        public static let resistance = Targets(rawValue: 1 << 2)
        public static let power = Targets(rawValue: 1 << 3)
        public static let heartRate = Targets(rawValue: 1 << 4)
        public static let indoorBikeSimulation = Targets(rawValue: 1 << 13)
        public static let wheelCircumference = Targets(rawValue: 1 << 14)
        public static let spinDown = Targets(rawValue: 1 << 15)
        public static let cadence = Targets(rawValue: 1 << 16)
    }

    public var machine: Machine
    public var targets: Targets

    public init(machine: Machine, targets: Targets) { self.machine = machine; self.targets = targets }

    /// Nil for fewer than the eight bytes the characteristic has.
    public init?(_ data: [UInt8]) {
        guard let m = le32(data, 0), let t = le32(data, 4) else { return nil }
        self.init(machine: Machine(rawValue: m), targets: Targets(rawValue: t))
    }

    public var encoded: [UInt8] {
        [machine.rawValue, targets.rawValue].flatMap { v in (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
    }

    /// Whether the trainer can hold a number of watts (ERG).
    public var holdsPower: Bool { targets.contains(.power) }
}

// MARK: - Supported ranges

/// The watts a trainer says it can hold, and the step between them.
public struct FTMSPowerRange: Equatable, Codable, Sendable {
    public let minimum: Int
    public let maximum: Int
    public let step: Int

    /// Nil for a range nothing can be held in: a maximum of zero or less, or a minimum above it. A negative minimum
    /// reads as 0 (no trainer is asked to brake below nothing), a step of 0 as 1.
    public init?(minimum: Int, maximum: Int, step: Int) {
        guard maximum > 0, minimum <= maximum else { return nil }
        self.minimum = max(0, minimum); self.maximum = maximum; self.step = max(1, step)
    }

    public init?(_ data: [UInt8]) {
        guard let low = les16(data, 0), let high = les16(data, 2), let step = le16(data, 4) else { return nil }
        self.init(minimum: low, maximum: high, step: step)
    }

    public var encoded: [UInt8] { bytes16(minimum) + bytes16(maximum) + bytes16(step) }

    /// How many watts one press on plus or minus moves: ten, or more on a trainer that only knows larger steps.
    public var press: Int { Int((10 / Double(step)).rounded(.up)) * step }

    /// The nearest watts the trainer states it can hold: inside the range and on its step.
    public func clamp(_ watts: Int) -> Int {
        let inside = min(max(watts, minimum), maximum)
        let steps = (Double(inside - minimum) / Double(step)).rounded()
        let stepped = minimum + Int(steps) * step
        return stepped > maximum ? stepped - step : stepped
    }
}

/// The resistance levels a trainer states, unitless in steps of 0.1. Read for the diagnosis; nothing sets one.
public struct FTMSResistanceRange: Equatable, Sendable {
    public let minimum: Double
    public let maximum: Double
    public let step: Double

    public init?(_ data: [UInt8]) {
        guard let low = les16(data, 0), let high = les16(data, 2), let step = le16(data, 4), low <= high else {
            return nil
        }
        minimum = Double(low) / 10; maximum = Double(high) / 10; self.step = Double(step) / 10
    }
}

// MARK: - Control point

/// Every op code of the control point, so any answer can be named in the log. `FTMSCommand` says which can be sent.
public enum FTMSOpCode: UInt8, Codable, CaseIterable, Sendable {
    case requestControl = 0x00, reset, setTargetSpeed, setTargetInclination, setTargetResistance, setTargetPower
    case setTargetHeartRate, startOrResume, stopOrPause, setTargetedEnergy, setTargetedSteps, setTargetedStrides
    case setTargetedDistance, setTargetedTime, setTimeInTwoZones, setTimeInThreeZones, setTimeInFiveZones
    case setBikeSimulation, setWheelCircumference, spinDownControl, setTargetedCadence
    case response = 0x80
}

/// The whole list of things NOOP can ask of a trainer.
public enum FTMSCommand: Equatable, Codable, Sendable {
    case requestControl
    /// Gives the trainer back: its settings return to their defaults and the control ends.
    case reset
    case setTargetPower(Int)
    case startOrResume
    case stop
    case pause

    public var opCode: FTMSOpCode {
        switch self {
        case .requestControl: return .requestControl
        case .reset: return .reset
        case .setTargetPower: return .setTargetPower
        case .startOrResume: return .startOrResume
        case .stop, .pause: return .stopOrPause
        }
    }

    public var encoded: [UInt8] {
        switch self {
        case .requestControl, .reset, .startOrResume: return [opCode.rawValue]
        case .setTargetPower(let watts):
            return [opCode.rawValue] + bytes16(min(max(watts, 0), Int(Int16.max)))
        case .stop: return [opCode.rawValue, 0x01]
        case .pause: return [opCode.rawValue, 0x02]
        }
    }

    /// Reads a written command back, for tests and replayed logs; nil for anything NOOP cannot send.
    public init?(_ data: [UInt8]) {
        guard let first = data.first, let op = FTMSOpCode(rawValue: first) else { return nil }
        switch (op, data.count) {
        case (.requestControl, 1): self = .requestControl
        case (.reset, 1): self = .reset
        case (.startOrResume, 1): self = .startOrResume
        case (.setTargetPower, 3):
            guard let watts = les16(data, 1) else { return nil }
            self = .setTargetPower(watts)
        case (.stopOrPause, 2) where data[1] == 1: self = .stop
        case (.stopOrPause, 2) where data[1] == 2: self = .pause
        default: return nil
        }
    }
}

/// What a trainer answered to one command.
public enum FTMSResult: Equatable, Sendable {
    case success
    case notSupported
    case invalidParameter
    case failed
    /// Another app holds the trainer, or the control was never given.
    case controlNotPermitted
    /// A code the specification does not name, kept as it came.
    case unknown(UInt8)

    public init(code: UInt8) {
        switch code {
        case 0x01: self = .success
        case 0x02: self = .notSupported
        case 0x03: self = .invalidParameter
        case 0x04: self = .failed
        case 0x05: self = .controlNotPermitted
        default: self = .unknown(code)
        }
    }

    public var code: UInt8 {
        switch self {
        case .success: return 0x01
        case .notSupported: return 0x02
        case .invalidParameter: return 0x03
        case .failed: return 0x04
        case .controlNotPermitted: return 0x05
        case .unknown(let raw): return raw
        }
    }

    /// The fixed word a screen looks its sentence up by.
    public var name: String {
        switch self {
        case .success: return "success"
        case .notSupported: return "notSupported"
        case .invalidParameter: return "invalidParameter"
        case .failed: return "failed"
        case .controlNotPermitted: return "controlNotPermitted"
        case .unknown: return "unknown"
        }
    }
}

/// An indication of the control point: `0x80`, the op code it answers, the result.
public struct FTMSControlResponse: Equatable, Sendable {
    public let requestCode: UInt8
    public let result: FTMSResult

    public init(requestCode: UInt8, result: FTMSResult) { self.requestCode = requestCode; self.result = result }

    public init?(_ data: [UInt8]) {
        guard data.count >= 3, data[0] == FTMSOpCode.response.rawValue else { return nil }
        self.init(requestCode: data[1], result: FTMSResult(code: data[2]))
    }

    public var opCode: FTMSOpCode? { FTMSOpCode(rawValue: requestCode) }
    public var encoded: [UInt8] { [FTMSOpCode.response.rawValue, requestCode, result.code] }
}

// MARK: - Status

/// What the trainer reports on its own about its state.
public enum FTMSStatus: Equatable, Sendable {
    case reset
    /// Stopped or paused on the trainer.
    case stopped
    case paused
    case safetyKey
    case started
    /// The watts it now holds, whoever set them.
    case targetPower(Int)
    /// The trainer took the control back (another app asked for it).
    case controlLost
    /// Anything else, by its op code.
    case other(UInt8)

    /// Nil for an empty packet or one cut short before its value.
    public init?(_ data: [UInt8]) {
        guard let op = data.first else { return nil }
        switch op {
        case 0x01: self = .reset
        case 0x02:
            guard data.count >= 2 else { return nil }
            switch data[1] {
            case 0x01: self = .stopped
            case 0x02: self = .paused
            default: self = .other(op)
            }
        case 0x03: self = .safetyKey
        case 0x04: self = .started
        case 0x08:
            guard let watts = les16(data, 1) else { return nil }
            self = .targetPower(watts)
        case 0xFF: self = .controlLost
        default: self = .other(op)
        }
    }

    public var encoded: [UInt8] {
        switch self {
        case .reset: return [0x01]
        case .stopped: return [0x02, 0x01]
        case .paused: return [0x02, 0x02]
        case .safetyKey: return [0x03]
        case .started: return [0x04]
        case .targetPower(let watts): return [0x08] + bytes16(watts)
        case .controlLost: return [0xFF]
        case .other(let op): return [op]
        }
    }
}

// MARK: - Indoor Bike Data, every field

/// One Indoor Bike Data notification with all fields the characteristic defines. `FTMSDecode.indoorBike` reads the
/// subset the live readout shows; this one also writes the packet, so a recorded or simulated ride can be replayed.
public struct FTMSIndoorBikeData: Equatable, Sendable {
    public var speedKmh: Double?
    public var averageSpeedKmh: Double?
    public var cadence: Double?
    public var averageCadence: Double?
    public var distanceM: Int?
    public var resistanceLevel: Int?
    public var powerWatts: Int?
    public var averagePowerWatts: Int?
    /// The energy block is written as one: total, per hour and per minute. 0xFFFF and 0xFF mean "not available".
    public var energyKcal: Int?
    public var energyPerHourKcal: Int?
    public var energyPerMinuteKcal: Int?
    public var heartRate: Int?
    public var metabolicEquivalent: Double?
    public var elapsedS: Int?
    public var remainingS: Int?

    public init() {}

    /// Nil without the two flag bytes. A packet cut short keeps the fields that fit.
    public init?(_ data: [UInt8]) {
        guard let flags = le16(data, 0) else { return nil }
        var i = 2
        func has(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        func u8() -> Int? { guard i < data.count else { return nil }; defer { i += 1 }; return Int(data[i]) }
        func u16() -> Int? { guard let v = le16(data, i) else { i = data.count; return nil }; i += 2; return v }
        func s16() -> Int? { guard let v = les16(data, i) else { i = data.count; return nil }; i += 2; return v }
        func u24() -> Int? {
            guard i + 2 < data.count else { i = data.count; return nil }
            defer { i += 3 }
            return Int(data[i]) | Int(data[i + 1]) << 8 | Int(data[i + 2]) << 16
        }
        self.init()
        // Bit 0 is "more data": the instantaneous speed is there when it is clear.
        if !has(0) { speedKmh = u16().map { Double($0) / 100 } }
        if has(1) { averageSpeedKmh = u16().map { Double($0) / 100 } }
        if has(2) { cadence = u16().map { Double($0) / 2 } }
        if has(3) { averageCadence = u16().map { Double($0) / 2 } }
        if has(4) { distanceM = u24() }
        if has(5) { resistanceLevel = s16() }
        if has(6) { powerWatts = s16() }
        if has(7) { averagePowerWatts = s16() }
        if has(8) {
            energyKcal = u16().flatMap { $0 == 0xFFFF ? nil : $0 }
            energyPerHourKcal = u16().flatMap { $0 == 0xFFFF ? nil : $0 }
            energyPerMinuteKcal = u8().flatMap { $0 == 0xFF ? nil : $0 }
        }
        if has(9) { heartRate = u8() }
        if has(10) { metabolicEquivalent = u8().map { Double($0) / 10 } }
        if has(11) { elapsedS = u16() }
        if has(12) { remainingS = u16() }
    }

    public var encoded: [UInt8] {
        var flags = 0
        var body: [UInt8] = []
        func scaled(_ v: Double, _ factor: Double) -> Int {
            v.isFinite ? Int(min(max((v * factor).rounded(), 0), 65_535)) : 0
        }
        if let speedKmh { body += bytes16(scaled(speedKmh, 100)) } else { flags |= 1 << 0 }
        if let averageSpeedKmh { flags |= 1 << 1; body += bytes16(scaled(averageSpeedKmh, 100)) }
        if let cadence { flags |= 1 << 2; body += bytes16(scaled(cadence, 2)) }
        if let averageCadence { flags |= 1 << 3; body += bytes16(scaled(averageCadence, 2)) }
        if let distanceM {
            flags |= 1 << 4
            let d = min(max(distanceM, 0), 0xFF_FFFF)
            body += [UInt8(d & 0xFF), UInt8(d >> 8 & 0xFF), UInt8(d >> 16 & 0xFF)]
        }
        if let resistanceLevel { flags |= 1 << 5; body += bytes16(resistanceLevel) }
        if let powerWatts { flags |= 1 << 6; body += bytes16(powerWatts) }
        if let averagePowerWatts { flags |= 1 << 7; body += bytes16(averagePowerWatts) }
        if energyKcal != nil || energyPerHourKcal != nil || energyPerMinuteKcal != nil {
            flags |= 1 << 8
            body += bytes16(energyKcal ?? 0xFFFF) + bytes16(energyPerHourKcal ?? 0xFFFF)
            body.append(UInt8(min(max(energyPerMinuteKcal ?? 0xFF, 0), 0xFF)))
        }
        if let heartRate { flags |= 1 << 9; body.append(UInt8(min(max(heartRate, 0), 255))) }
        if let metabolicEquivalent { flags |= 1 << 10; body.append(UInt8(min(scaled(metabolicEquivalent, 10), 255))) }
        if let elapsedS { flags |= 1 << 11; body += bytes16(min(max(elapsedS, 0), 65_535)) }
        if let remainingS { flags |= 1 << 12; body += bytes16(min(max(remainingS, 0), 65_535)) }
        return bytes16(flags) + body
    }
}
