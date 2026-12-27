import Foundation
import StrandTraining
import WhoopProtocol

// SensorRecorder.swift: what the sensors around a workout say, kept until the workout is saved (training overhaul,
// stage 3). Power meter, footpod, cadence sensor, smart trainer and treadmill all send small Bluetooth packets. This
// decodes them with the package decoders, keeps the values per sensor and second, tells the screens what is fresh and
// hands one series per kind to `SessionMeasures.save` at the end.
//
// Two sensors may measure the same thing (a power meter on a smart trainer). They are kept apart while recording and one
// of them is chosen at the end; nothing is averaged across devices.
//
// Analysis migration required: no. New measurements; nothing stored before changes.

public struct SensorRecorder: Sendable {

    /// What the sensors say right now. Every value is at most `freshSeconds` old.
    public struct Live: Codable, Equatable, Sendable {
        public var watts: Double?
        /// Pedal revolutions a minute, steps a minute on foot, strokes a minute on a rower.
        public var cadence: Double?
        /// Metres per second.
        public var speed: Double?
        /// The speed was counted from wheel turns with the usual road wheel (2.105 m), so it is an estimate.
        public var speedFromWheel = false
        public init() {}
        public var isEmpty: Bool { watts == nil && cadence == nil && speed == nil }
    }

    /// A value older than this is not "now". Sensors send once a second or faster; assumption.
    public static let freshSeconds = 5.0
    /// Crank or wheel not turning for this long counts as standing still: 3 seconds a turn would be 20 a minute, slower
    /// than anyone pedals. Assumption.
    static let stillSeconds = 3.0

    /// Seconds of one kind from one sensor: sum and number of readings.
    private struct Track: Sendable {
        var seconds: [Int: (sum: Double, count: Int)] = [:]
        /// Sent by a machine that does many things, so a sensor made for this one thing goes first on a tie.
        var machine = false
        mutating func add(_ value: Double, at ts: Double) {
            let e = seconds[Int(ts)] ?? (0, 0)
            seconds[Int(ts)] = (e.sum + value, e.count + 1)
        }
    }

    private struct Sensor: Sendable {
        var rates = FitnessRateComputer()
        var crank: (revolutions: Int, since: Double)?
        var wheel: (revolutions: UInt32, since: Double)?
        /// Packets that can only come from a footpod counting one foot.
        var oneFootPackets = 0
        var tracks: [MeasuredKind: Track] = [:]
        var countsOneFoot: Bool { oneFootPackets >= 10 }
    }

    private var sensors: [String: Sensor] = [:]
    /// The latest value per kind, for the screens: value, when, and whether a machine sent it.
    private var latest: [MeasuredKind: (value: Double, at: Double, machine: Bool, wheel: Bool)] = [:]
    /// Values are kept only while a workout records and is not paused.
    public private(set) var isRecording: Bool
    public private(set) var isPaused = false

    public init(isRecording: Bool = false) { self.isRecording = isRecording }

    public mutating func setPaused(_ paused: Bool) { isPaused = paused }

    /// The connection of one sensor ended: counters start over with the next packet.
    public mutating func disconnected(_ sensor: String) {
        sensors[sensor]?.rates.reset()
        sensors[sensor]?.crank = nil; sensors[sensor]?.wheel = nil
    }

    /// One packet. `uuid16` is the characteristic it came from, `at` a unix second. Returns false for a characteristic
    /// or a packet this cannot read.
    @discardableResult
    public mutating func packet(sensor id: String, uuid16: String, _ bytes: [UInt8], at: Double) -> Bool {
        guard at.isFinite, at > 0, at < 1e11 else { return false }
        if let r = FitnessSensorDecode.decode(uuid16: uuid16, bytes) { fitness(id, r, at: at); return true }
        if let r = FTMSDecode.decode(uuid16: uuid16, bytes) { machine(id, r, at: at); return true }
        return false
    }

    private mutating func fitness(_ id: String, _ r: FitnessSensorReading, at: Double) {
        var s = sensors[id] ?? Sensor()
        if let w = r.instantaneousPowerWatts { keep(&s, .power, Double(w), at: at) }
        if r.kind == .runningSpeedCadence {
            if let v = r.speedMps { keep(&s, .speed, v, at: at) }
            if let c = r.runningCadenceSpm {
                // Nobody runs at 2 m/s with fewer than 110 steps a minute: such a pod counts one foot. Assumption, and
                // only after ten packets, so one odd packet does not double a whole run.
                if let v = r.speedMps, v >= 2, (50...110).contains(c) { s.oneFootPackets += 1 }
                keep(&s, .cadence, Double(c), at: at, shown: Double(s.countsOneFoot ? 2 * c : c))
            }
        } else {
            turning(&s, r, at: at)
        }
        sensors[id] = s
    }

    /// Cadence and wheel speed out of turn counters. The sensor repeats its last count while nothing turns, which after
    /// `stillSeconds` is a measured zero, not a missing value.
    private mutating func turning(_ s: inout Sensor, _ r: FitnessSensorReading, at: Double) {
        let crankStood = s.crank.map { at - $0.since > Self.stillSeconds } ?? false
        let wheelStood = s.wheel.map { at - $0.since > Self.stillSeconds } ?? false
        let crankMoved = r.cumulativeCrankRevolutions.map { $0 != s.crank?.revolutions } ?? false
        let wheelMoved = r.cumulativeWheelRevolutions.map { $0 != s.wheel?.revolutions } ?? false
        // The sensor's clock wraps after 64 (or 32) seconds, so the first turn after a stop has no usable interval.
        let rates = s.rates.update(r)
        if let n = r.cumulativeCrankRevolutions {
            if crankMoved {
                if !crankStood, let c = rates.crankRpm { keep(&s, .cadence, c, at: at) }
                s.crank = (n, at)
            } else if crankStood { keep(&s, .cadence, 0, at: at) }
        }
        if let n = r.cumulativeWheelRevolutions {
            if wheelMoved {
                // Shown, not stored: NOOP does not know the wheel, and a saved speed would be read as a measured one.
                if !wheelStood, let v = rates.speedMps { show(.speed, v, at: at, machine: false, wheel: true) }
                s.wheel = (n, at)
            } else if wheelStood { show(.speed, 0, at: at, machine: false, wheel: true) }
        }
    }

    private mutating func machine(_ id: String, _ r: FTMSReading, at: Double) {
        var s = sensors[id] ?? Sensor()
        if let w = r.powerWatts { keep(&s, .power, Double(w), at: at, machine: true) }
        if let c = r.cadence { keep(&s, .cadence, c, at: at, machine: true) }
        if let v = r.speedKmh { keep(&s, .speed, v / 3.6, at: at, machine: true) }
        sensors[id] = s
    }

    private mutating func keep(_ s: inout Sensor, _ kind: MeasuredKind, _ value: Double, at: Double,
                               shown: Double? = nil, machine: Bool = false) {
        guard kind.plausible.contains(value) else { return }
        show(kind, shown ?? value, at: at, machine: machine, wheel: false)
        guard isRecording, !isPaused else { return }
        s.tracks[kind, default: Track()].machine = machine
        s.tracks[kind, default: Track()].add(value, at: at)
    }

    private mutating func show(_ kind: MeasuredKind, _ value: Double, at: Double, machine: Bool, wheel: Bool) {
        guard kind.plausible.contains(value) else { return }
        // While a sensor of its own is fresh, the machine (or a counted wheel) does not overwrite it.
        if let old = latest[kind], at - old.at < Self.freshSeconds, (machine && !old.machine) || (wheel && !old.wheel) { return }
        latest[kind] = (value, at, machine, wheel)
    }

    public func live(at now: Double) -> Live {
        var out = Live()
        func fresh(_ kind: MeasuredKind) -> Double? {
            latest[kind].flatMap { abs(now - $0.at) <= Self.freshSeconds ? $0.value : nil }
        }
        out.watts = fresh(.power); out.cadence = fresh(.cadence); out.speed = fresh(.speed)
        out.speedFromWheel = out.speed != nil && latest[.speed]?.wheel == true
        return out
    }

    /// One series per kind: the sensor that measured clearly more seconds (a tenth, as `SessionSeries.better`), else the
    /// one made for it, else the first by name so the choice never changes between two reads. Where it measured nothing
    /// another one fills in, if their times do not overlap: after a crash of the app the same sensor has a new number.
    public func readings() -> [MeasuredKind: [MeasuredSample]] {
        var out: [MeasuredKind: [MeasuredSample]] = [:]
        for kind in MeasuredKind.allCases {
            let all = sensors.sorted { $0.key < $1.key }.compactMap { id, s in s.tracks[kind].map { (id: id, sensor: s, track: $0) } }
                .filter { !$0.track.seconds.isEmpty }
            guard var best = all.first else { continue }
            for next in all.dropFirst() {
                let (x, y) = (Double(best.track.seconds.count), Double(next.track.seconds.count))
                if min(x, y) < 0.9 * max(x, y) { if y > x { best = next } }
                else if best.track.machine && !next.track.machine { best = next }
            }
            let rest = all.filter { $0.id != best.id }.sorted {
                ($0.track.machine ? 1 : 0, -$0.track.seconds.count, $0.id) < ($1.track.machine ? 1 : 0, -$1.track.seconds.count, $1.id)
            }
            var spans: [ClosedRange<Int>] = [], samples: [MeasuredSample] = []
            for part in [best] + rest {
                let span = part.track.seconds.keys.min()!...part.track.seconds.keys.max()!
                guard !spans.contains(where: { $0.overlaps(span) }) else { continue }
                spans.append(span)
                let factor = kind == .cadence && part.sensor.countsOneFoot ? 2.0 : 1.0
                samples += part.track.seconds.map {
                    MeasuredSample(ts: Double($0.key), value: factor * $0.value.sum / Double($0.value.count))
                }
            }
            out[kind] = samples.sorted { $0.ts < $1.ts }
        }
        return out
    }
}
