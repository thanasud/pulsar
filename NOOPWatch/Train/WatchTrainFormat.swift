import Foundation
import SwiftUI
import StrandTraining

// MARK: - Formatting shared by the training screens
//
// One place for how the wrist writes a clock, a distance, a pace and a weight, so the live screen, the
// summary and the list rows cannot write the same number two ways.
enum WatchTrainFormat {
    /// m:ss, or h:mm:ss past the hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// Distances and paces follow the unit chosen on the phone; until it has said, the watch's region.
    static var usesMiles: Bool {
        if let unit = WatchLink.shared.bundle?.profile?.distanceUnit { return unit == "mi" }
        return Locale.current.measurementSystem != .metric
    }

    static let metersPerMile = 1609.344
    static let feetPerMeter = 3.28084

    /// The distance number in the wearer's unit, two decimals.
    static func distanceValue(_ meters: Double) -> String {
        let value = usesMiles ? meters / metersPerMile : meters / 1000
        // The watch's locale writes the decimal separator ("5,24" in German).
        return value.formatted(.number.precision(.fractionLength(2)))
    }

    static var distanceUnit: String { usesMiles ? String(localized: "mi") : String(localized: "km") }

    /// Average pace per kilometre or mile as 5'12", nil before 50 m so the first seconds show no
    /// absurd pace.
    static func pace(elapsed: TimeInterval, meters: Double?) -> String? {
        guard let meters, meters >= 50, elapsed > 0 else { return nil }
        let perUnit = elapsed / (usesMiles ? meters / metersPerMile : meters / 1000)
        guard perUnit.isFinite, perUnit < 60 * 60 else { return nil }
        let total = Int(perUnit.rounded())
        return String(format: "%d'%02d\"", total / 60, total % 60)
    }

    /// Metres in the wearer's distance unit: a kilometre, or a mile.
    static var metersPerUnit: Double { usesMiles ? metersPerMile : 1000 }

    /// A pace in seconds per unit as 5'12".
    static func pace(secondsPerUnit: TimeInterval?) -> String? {
        guard let secondsPerUnit, secondsPerUnit.isFinite, secondsPerUnit > 0, secondsPerUnit < 60 * 60 else { return nil }
        let total = Int(secondsPerUnit.rounded())
        return String(format: "%d'%02d\"", total / 60, total % 60)
    }

    static var paceUnit: String { usesMiles ? String(localized: "/mi") : String(localized: "/km") }

    static func elevationValue(_ meters: Double) -> String {
        String(Int((usesMiles ? meters * feetPerMeter : meters).rounded()))
    }

    static var elevationUnit: String { usesMiles ? String(localized: "ft") : String(localized: "m") }

    /// A stored weight in the wearer's training unit, without the unit: 60 -> "60", 102.06 kg -> "225".
    static func weightValue(_ kg: Double, pounds: Bool) -> String {
        let display = TrainingWeightDisplay.display(fromKilograms: kg, pounds: pounds)
        let value = pounds ? (display * 2).rounded() / 2 : display
        // Same rounding as the phone's trim (two decimals, no trailing zeros), in the watch's locale.
        return ((value * 100).rounded() / 100).formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    static func weightUnit(pounds: Bool) -> String { pounds ? String(localized: "lb") : String(localized: "kg") }

    /// "60 kg × 8", "8 reps", "45 s", or the parts a set holds, for a "last time" line or a list row.
    static func setLine(_ set: NativeWorkoutSet, pounds: Bool) -> String {
        var parts: [String] = []
        if let kg = set.weightKg { parts.append("\(weightValue(kg, pounds: pounds)) \(weightUnit(pounds: pounds))") }
        if let reps = set.reps {
            parts.append(parts.isEmpty ? String(localized: "\(reps) reps") : "× \(reps)")
        } else if set.leftReps != nil || set.rightReps != nil {
            parts.append(String(localized: "L \(set.leftReps ?? 0) · R \(set.rightReps ?? 0)"))
        }
        if let seconds = set.durationS { parts.append(clock(TimeInterval(seconds))) }
        if let meters = set.distanceM { parts.append("\(Int(meters.rounded())) \(String(localized: "m"))") }
        return parts.isEmpty ? "–" : parts.joined(separator: " ")
    }
}

extension View {
    /// The watchOS 11 double tap (`handGestureShortcut(.primaryAction)`) on the screen's main button;
    /// nothing on watchOS 10.
    @ViewBuilder
    func watchPrimaryHandGesture() -> some View {
        if #available(watchOS 11.0, *) {
            self.handGestureShortcut(.primaryAction)
        } else {
            self
        }
    }
}
