import Foundation

// MARK: - Measured series of a session (stage 3, S3.1)
//
// What a power meter, a footpod or a watch measured during one session, second by second: power, cadence, speed,
// altitude and the running form values. One series is one kind from one source on a 1 Hz grid that starts at an
// absolute unix second, so series of the same ride from two devices line up without knowing about each other.
//
// Size: every second costs two bytes, present or not. An hour of 1 Hz power is 7,200 bytes. The same hour as one table
// row per second, the way heart rate is kept, would cost more than ten times that (`SessionMeasureStoreTests` measures
// what the file really grows by).
//
// A second without a reading stays empty. Nothing is interpolated when a series is built or stored: what a gap means
// is for the reader to decide, because a coasting rider, a lost signal and a recorder that skips seconds all look the
// same from here.
//
// Analysis migration required: no. New measurements; no stored value is derived from them.

/// What a series holds. The raw value is the stored key and never changes.
public enum MeasuredKind: String, Codable, CaseIterable, Sendable {
    /// Cycling power, watts.
    case power
    /// Running power, watts. Its own kind: a footpod's watts are a model, not a torque measurement, and must never be
    /// compared with a bicycle's.
    case runningPower
    /// Pedal revolutions per minute on a bicycle, steps per minute on foot.
    case cadence
    /// Metres per second.
    case speed
    /// Metres above sea level.
    case altitude
    /// Time a foot stays on the ground, milliseconds.
    case groundContact
    /// How far the body rises and falls per step, centimetres.
    case verticalOscillation
    /// Length of one step, metres (Apple's `runningStrideLength` and FIT's `step_length` both mean one step).
    case stepLength

    /// Stored units per real unit. Two bytes hold -3,276.7 to 3,276.7 at 10 and -6,553.4 to 6,553.4 at 5.
    var scale: Double {
        switch self {
        case .power, .runningPower: return 1
        case .cadence, .groundContact, .verticalOscillation: return 10
        case .speed: return 100
        case .altitude: return 5
        case .stepLength: return 1_000
        }
    }

    /// Values a sensor can mean. Anything outside is a broken packet or an "invalid" marker and is left out. The
    /// limits are NOOP's, wide enough for the best athletes in the world.
    public var plausible: ClosedRange<Double> {
        switch self {
        case .power: return 0...2_500
        case .runningPower: return 0...1_500
        case .cadence: return 0...300
        case .speed: return 0...40
        case .altitude: return -500...6_500
        case .groundContact: return 50...1_000
        case .verticalOscillation: return 0...40
        case .stepLength: return 0.05...4
        }
    }

    /// The Apple Health quantity type this kind is read from. The caller passes values in this kind's own unit: W,
    /// count/min, m/s, ms, cm, m. Running cadence and altitude have no quantity type of their own.
    public var healthKitIdentifier: String? {
        switch self {
        case .power: return "HKQuantityTypeIdentifierCyclingPower"
        case .runningPower: return "HKQuantityTypeIdentifierRunningPower"
        case .cadence: return "HKQuantityTypeIdentifierCyclingCadence"
        case .speed: return "HKQuantityTypeIdentifierRunningSpeed"
        case .groundContact: return "HKQuantityTypeIdentifierRunningGroundContactTime"
        case .verticalOscillation: return "HKQuantityTypeIdentifierRunningVerticalOscillation"
        case .stepLength: return "HKQuantityTypeIdentifierRunningStrideLength"
        case .altitude: return nil
        }
    }
}

/// Who measured it. Stored with every series and every pool length.
public enum MeasureSource: String, Codable, CaseIterable, Sendable {
    /// A sensor NOOP listened to itself.
    case bluetooth
    /// A FIT, TCX or GPX file.
    case file
    case appleHealth = "apple-health"
    case healthConnect = "health-connect"

    /// Which of two sources is closer to the sensor, lower first. Only decides between series that cover the session
    /// about equally (`SessionSeries.better`).
    var distanceFromSensor: Int {
        switch self { case .bluetooth: return 0; case .file: return 1; case .appleHealth: return 2; case .healthConnect: return 3 }
    }

    /// Whether `a` is closer to the sensor than `b`.
    public static func closer(_ a: MeasureSource, _ b: MeasureSource) -> Bool { a.distanceFromSensor < b.distanceFromSensor }
}

/// One reading: a unix second (fractions allowed) and its value in the kind's unit.
public struct MeasuredSample: Codable, Equatable, Hashable, Sendable {
    public var ts: Double
    public var value: Double
    public init(ts: Double, value: Double) { self.ts = ts; self.value = value }
}

/// Values on a 1 Hz grid with an absolute start; nil where nothing was measured. The form every analysis here reads:
/// the measured series, and heart rate, which is kept in its own table and only put on the grid to be compared.
public struct SecondGrid: Equatable, Sendable {
    /// Unix second of the first value.
    public let firstTs: Int
    public let values: [Double?]

    /// The longest grid: three days, longer than any race this app plans for. A crafted file with two far-apart
    /// timestamps must not allocate years of seconds.
    public static let maxSeconds = 72 * 3_600

    public init(firstTs: Int, values: [Double?]) { self.firstTs = firstTs; self.values = values }

    /// Readings of any rate and order. Several in one second are averaged (a power meter may notify four times a
    /// second); values outside `plausible` are left out. nil when nothing is left or the readings span more than
    /// `maxSeconds`. Starts and ends with a value.
    public init?(_ samples: [MeasuredSample], plausible: ClosedRange<Double>) {
        var sums: [Int: (sum: Double, count: Int)] = [:]
        for s in samples where s.value.isFinite && s.ts.isFinite && s.ts > 0 && s.ts < 1e11
            && plausible.contains(s.value) {
            let entry = sums[Int(s.ts)] ?? (0, 0)
            sums[Int(s.ts)] = (entry.sum + s.value, entry.count + 1)
        }
        guard let first = sums.keys.min(), let last = sums.keys.max(), last - first < Self.maxSeconds else { return nil }
        var values = [Double?](repeating: nil, count: last - first + 1)
        for (second, entry) in sums { values[second - first] = entry.sum / Double(entry.count) }
        self.init(firstTs: first, values: values)
    }

    /// Heart rate for the analyses here, 25 to 250 bpm.
    public static func heartRate(_ samples: [MeasuredSample]) -> SecondGrid? { SecondGrid(samples, plausible: 25...250) }

    public var endTs: Int { firstTs + values.count }
    /// Seconds that carry a reading.
    public var measuredSeconds: Int { values.reduce(0) { $0 + ($1 == nil ? 0 : 1) } }

    public func value(at ts: Int) -> Double? { ts >= firstTs && ts < endTs ? values[ts - firstTs] : nil }

    /// The measured values in `[from, to)`.
    public func measured(from: Int, to: Int) -> [Double] {
        let a = max(firstTs, from), b = min(endTs, to)
        return a < b ? values[(a - firstTs)..<(b - firstTs)].compactMap { $0 } : []
    }

    /// Mean of the measured seconds in `[from, to)`. nil when fewer than `share` of the seconds carry one.
    public func mean(from: Int, to: Int, share: Double = 0) -> Double? {
        let xs = measured(from: from, to: to)
        guard !xs.isEmpty, Double(xs.count) >= share * Double(to - from) else { return nil }
        return xs.reduce(0, +) / Double(xs.count)
    }

    /// The highest mean over any `seconds` in a row, and where it began. A window counts only when at least `share` of
    /// its seconds were measured: the mean of the few seconds a recorder happened to write is not an effort.
    /// `from` limits the windows to those starting at or after a second.
    public func best(seconds: Int, share: Double = 0.95, from: Int? = nil) -> (mean: Double, startTs: Int)? {
        guard seconds > 0, values.count >= seconds else { return nil }
        let skip = max(0, (from ?? firstTs) - firstTs)
        guard skip + seconds <= values.count else { return nil }
        var sum = 0.0, n = 0
        for v in values[skip..<(skip + seconds)] { if let v { sum += v; n += 1 } }
        let need = Int((share * Double(seconds)).rounded(.up))
        var best: (Double, Int)? = n >= need ? (sum / Double(n), firstTs + skip) : nil
        for i in stride(from: skip + seconds, to: values.count, by: 1) {
            if let v = values[i] { sum += v; n += 1 }
            if let v = values[i - seconds] { sum -= v; n -= 1 }
            if n >= need, n > 0, best.map({ sum / Double(n) > $0.0 + 1e-9 }) ?? true {
                best = (sum / Double(n), firstTs + i - seconds + 1)
            }
        }
        return best.map { (mean: $0.0, startTs: $0.1) }
    }
}

public struct SessionSeries: Equatable, Sendable {
    public let kind: MeasuredKind
    public let source: MeasureSource
    public let grid: SecondGrid

    public init(kind: MeasuredKind, source: MeasureSource, grid: SecondGrid) {
        self.kind = kind; self.source = source; self.grid = grid
    }

    /// Readings of any rate and order. nil when none of them is plausible for the kind.
    public init?(kind: MeasuredKind, source: MeasureSource, samples: [MeasuredSample]) {
        guard let grid = SecondGrid(samples, plausible: kind.plausible) else { return nil }
        self.init(kind: kind, source: source, grid: grid)
    }

    // MARK: Two sources

    /// The better of two series of one kind over the same session: the one that measured clearly more seconds, else the
    /// one closer to the sensor. "Clearly" is a tenth (NOOP): a file and a live recording of the same power meter differ
    /// by a few lost packets, a watch that sampled every five seconds by far more.
    public static func better(_ a: SessionSeries, _ b: SessionSeries) -> SessionSeries {
        let (x, y) = (a.grid.measuredSeconds, b.grid.measuredSeconds)
        if Double(min(x, y)) < 0.9 * Double(max(x, y)) { return x > y ? a : b }
        if a.source != b.source { return MeasureSource.closer(a.source, b.source) ? a : b }
        return x >= y ? a : b
    }

    /// Two pieces of one kind and source as one series (a workout that was merged or recorded in two parts). Where both
    /// hold a second, `self` stands. nil when they lie further apart than `SecondGrid.maxSeconds`.
    public func joined(with other: SessionSeries) -> SessionSeries? {
        guard kind == other.kind else { return nil }
        let from = min(grid.firstTs, other.grid.firstTs), to = max(grid.endTs, other.grid.endTs)
        guard to - from <= SecondGrid.maxSeconds else { return nil }
        let joined = (from..<to).map { grid.value(at: $0) ?? other.grid.value(at: $0) }
        return SessionSeries(kind: kind, source: source, grid: SecondGrid(firstTs: from, values: joined))
    }

    // MARK: Stored form

    /// Marks a second without a reading.
    static let missing = Int16.min

    /// Two bytes per second, little-endian, in `kind.scale` units.
    public var packed: Data {
        var out = Data(capacity: grid.values.count * 2)
        for v in grid.values {
            let raw: Int16
            if let v {
                let scaled = (v * kind.scale).rounded()
                raw = Int16(min(Double(Int16.max), max(Double(Int16.min + 1), scaled)))
            } else { raw = Self.missing }
            let bits = UInt16(bitPattern: raw)
            out.append(UInt8(bits & 0xFF)); out.append(UInt8(bits >> 8))
        }
        return out
    }

    /// Reads `packed` back. nil for an odd, empty or oversized blob.
    public init?(kind: MeasuredKind, source: MeasureSource, firstTs: Int, packed: Data) {
        guard !packed.isEmpty, packed.count % 2 == 0, packed.count / 2 <= SecondGrid.maxSeconds else { return nil }
        let bytes = [UInt8](packed)
        let values: [Double?] = stride(from: 0, to: bytes.count, by: 2).map { i in
            let raw = Int16(bitPattern: UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8)
            return raw == Self.missing ? nil : Double(raw) / kind.scale
        }
        self.init(kind: kind, source: source, grid: SecondGrid(firstTs: firstTs, values: values))
    }
}
