import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The words of Today's illness hint (Forge round 2026-12-17, item 10), one text for both phones: the iPhone's Today
/// card reads `hint`, Android's banner asks the core op `today.illnessHint`, which reads the same function. Which
/// signals moved is the core's (`TodayIllnessHint.movedSignals`); the figures come from the same reading's deltas.
///
/// Worded as an observation: what moved and what it often goes together with, never what the wearer has.
enum IllnessHintText {
    /// The hint as a card shows it.
    struct Hint: Encodable, Equatable {
        let title: String
        /// One line per moved signal, in the core's fixed order.
        let signals: [String]
        let note: String
        let notDiagnosis: String
        let doesntFit: String
    }

    /// The hint for `days` (oldest first, the newest is today's) under the reading's `message`: `raised`, or
    /// `alreadyUnwell` / `alreadyUnwellAgree` when the wearer logged feeling unwell.
    static func hint(days: [DailyMetric], message: String?) -> Hint {
        let moved = TodayIllnessHint.movedSignals(days: days)
        let deltas = IllnessSignalReading.prepare(days)?.deltas
        let lines = moved.map { signal($0, deltas: deltas) }
        let unwell = message == IllnessSignalEngine.Message.alreadyUnwell.rawValue
            || message == IllnessSignalEngine.Message.alreadyUnwellAgree.rawValue
        let title = unwell ? String(localized: "You logged feeling unwell") : String(localized: "Your night looks different")
        let note: String
        if unwell {
            note = lines.isEmpty ? String(localized: "Take it easy today.")
                : String(localized: "Your night values moved too. Take it easy today.")
        } else {
            note = String(localized: "This often goes together with your body fighting something off. Stress, alcohol, a late workout or travel can do the same.")
        }
        return Hint(title: title, signals: lines, note: note, notDiagnosis: notDiagnosis, doesntFit: doesntFit)
    }

    /// One moved signal in everyday words, with its figure when the reading has one.
    static func signal(_ s: TodayIllnessHint.Signal, deltas: IllnessSignalReading.Deltas?) -> String {
        switch s {
        case .skinTemperature:
            return String(localized: "Skin temperature above your usual")
        case .restingHeartRate:
            guard let up = deltas?.restingHRUp, up > 0 else { return String(localized: "Resting heart rate above your usual") }
            return String(localized: "Resting heart rate \(up) beats above your usual")
        case .heartRateVariability:
            guard let down = deltas?.hrvDownPercent, down > 0 else {
                return String(localized: "Heart rate variability below your usual")
            }
            return String(localized: "Heart rate variability \(down) % below your usual")
        case .respiratoryRate:
            return String(localized: "Breathing rate above your usual")
        }
    }

    static var notDiagnosis: String { String(localized: "On-device estimate, not a diagnosis.") }
    static var doesntFit: String { String(localized: "Doesn't fit") }
}
