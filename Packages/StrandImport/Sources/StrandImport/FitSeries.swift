import Foundation
import StrandTraining

/// The measured values of FIT `record` messages: which field means what, by the public FIT profile, and what they mean
/// for the sport of the file. Garmin and Stryd watches write running power into the same field a bicycle computer uses,
/// and count strides instead of steps on foot, so the sport decides at the end, when it is known.
struct FitSeries {
    /// One record's values in the units of `MeasuredKind`, before the sport is known. nil for an absent or "invalid" one.
    struct Values {
        var power: Double?
        var cadence: Double?
        var fraction = 0.0
        var speed: Double?, enhancedSpeed: Double?
        var altitude: Double?, enhancedAltitude: Double?
        var groundContact: Double?, oscillation: Double?, stepLength: Double?

        mutating func read(field: Int, size: Int, raw: UInt64) {
            // Every unsigned FIT type marks "no value" with all bits set.
            guard size < 8, raw != (UInt64(1) << UInt64(size * 8)) - 1 else { return }
            let v = Double(raw)
            switch field {
            case 7: power = v                               // power, W
            case 4: cadence = v                             // cadence, rpm (or strides a minute)
            case 53: fraction = v / 128                     // fractional_cadence
            case 6: speed = v / 1_000                       // speed, m/s
            case 73: enhancedSpeed = v / 1_000              // enhanced_speed
            case 2: altitude = v / 5 - 500                  // altitude, m
            case 78: enhancedAltitude = v / 5 - 500         // enhanced_altitude
            case 41: groundContact = v / 10                 // stance_time, ms
            case 39: oscillation = v / 100                  // vertical_oscillation, 0.1 mm to cm
            case 85: stepLength = v / 10_000                // step_length, 0.1 mm to m
            default: break
            }
        }
    }

    private var samples: [MeasuredKind: [MeasuredSample]] = [:]

    mutating func add(_ v: Values, at ts: Double) {
        func put(_ kind: MeasuredKind, _ value: Double?) {
            guard let value, samples[kind, default: []].count < ActivityFileImporter.maxPoints else { return }
            samples[kind, default: []].append(MeasuredSample(ts: ts, value: value))
        }
        put(.power, v.power)
        put(.cadence, v.cadence.map { $0 + v.fraction })
        put(.speed, v.enhancedSpeed ?? v.speed)
        put(.altitude, v.enhancedAltitude ?? v.altitude)
        put(.groundContact, v.groundContact)
        put(.verticalOscillation, v.oscillation)
        put(.stepLength, v.stepLength)
    }

    /// The series of the file. On foot power is running power and cadence is doubled to steps. In the water and in a boat
    /// both count strokes, which no series here means, so they are left out; so are running values off the feet.
    func series(sport: String?) -> [SessionSeries] {
        let foot = ["running", "walking", "hiking"].contains(sport?.lowercased() ?? "")
        let strokes = ["swimming", "rowing"].contains(sport?.lowercased() ?? "")
        return samples.compactMap { kind, values -> SessionSeries? in
            switch kind {
            case .power:
                return strokes ? nil : SessionSeries(kind: foot ? .runningPower : .power, source: .file, samples: values)
            case .cadence:
                if strokes { return nil }
                let factor = foot ? 2.0 : 1
                return SessionSeries(kind: .cadence, source: .file,
                                     samples: values.map { MeasuredSample(ts: $0.ts, value: $0.value * factor) })
            case .groundContact, .verticalOscillation, .stepLength:
                return foot ? SessionSeries(kind: kind, source: .file, samples: values) : nil
            case .speed, .altitude, .runningPower:
                return SessionSeries(kind: kind, source: .file, samples: values)
            }
        }.sorted { $0.kind.rawValue < $1.kind.rawValue }
    }
}
