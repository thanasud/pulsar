import Foundation

/// The newest two body scans of one source, measure by measure. Masses are judged in kilograms.
///
/// A scan is a day and source with `fat_mass` and at least one of `skeletal_muscle` or `lean_mass`; with several on
/// one day, the latest `takenAt` counts. Two methods measure differently, so sources are never compared with each other.
public struct BodyScanChange: Equatable, Sendable {

    /// The smallest difference that counts as a change. Cautious first values, not measured ones: they are to be set
    /// from the wearer's own scans.
    public static let weightLimitKg = 1.5
    public static let leanMassLimitKg = 1.5
    public static let fatMassLimitKg = 1.5
    public static let skeletalMuscleLimitKg = 1.0
    public static let bodyFatLimitPoints = 2.0

    public enum Measure: String, CaseIterable, Sendable {
        case weight
        case skeletalMuscle = "skeletal_muscle"
        case leanMass = "lean_mass"
        case fatMass = "fat_mass"
        case bodyFat = "body_fat"

        public var limit: Double {
            switch self {
            case .weight:         return BodyScanChange.weightLimitKg
            case .skeletalMuscle: return BodyScanChange.skeletalMuscleLimitKg
            case .leanMass:       return BodyScanChange.leanMassLimitKg
            case .fatMass:        return BodyScanChange.fatMassLimitKg
            case .bodyFat:        return BodyScanChange.bodyFatLimitPoints
            }
        }
    }

    public struct Row: Equatable, Sendable {
        public let measure: Measure
        /// Kilograms, or percent for body fat.
        public let before: Double
        public let now: Double

        public var delta: Double { now - before }
        /// Exactly at the limit counts; the tolerance absorbs binary rounding (31.2 − 30.2 is under 1).
        public var isChange: Bool { abs(delta) >= measure.limit - 1e-9 }
    }

    public let source: String
    public let beforeDay: String
    public let nowDay: String
    /// Only the measures both scans hold.
    public let rows: [Row]

    /// Nil until one source has two scans. With several such sources, the one scanned most recently.
    public static func latest(_ metrics: BodyMetrics) -> BodyScanChange? {
        let muscle = metrics.series(Measure.skeletalMuscle.rawValue) + metrics.series(Measure.leanMass.rawValue)
        // source → day → the instant of that day's latest scan. `series` is oldest first, so the last write wins.
        var scans: [String: [String: Int]] = [:]
        for fat in metrics.series(Measure.fatMass.rawValue)
        where muscle.contains(where: { $0.day == fat.day && $0.source == fat.source && $0.takenAt == fat.takenAt }) {
            scans[fat.source, default: [:]][fat.day] = fat.takenAt
        }
        let pairs = scans.compactMap { source, days -> (source: String, before: String, now: String)? in
            let sorted = days.keys.sorted()
            guard sorted.count >= 2 else { return nil }
            return (source, sorted[sorted.count - 2], sorted[sorted.count - 1])
        }
        guard let pair = pairs.max(by: { ($0.now, $0.source) < ($1.now, $1.source) }) else { return nil }

        func value(_ measure: Measure, on day: String) -> Double? {
            metrics.series(measure.rawValue).last {
                $0.day == day && $0.source == pair.source
                    // A weigh-in carries its own instant, not the scan's.
                    && (measure == .weight || $0.takenAt == scans[pair.source]?[day])
            }?.value
        }
        let rows = Measure.allCases.compactMap { measure -> Row? in
            guard let before = value(measure, on: pair.before), let now = value(measure, on: pair.now) else { return nil }
            return Row(measure: measure, before: before, now: now)
        }
        return BodyScanChange(source: pair.source, beforeDay: pair.before, nowDay: pair.now, rows: rows)
    }
}
