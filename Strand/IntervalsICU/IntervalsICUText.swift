import Foundation
import StrandCore
import StrandImport

/// Every word the intervals.icu page, its preview and the workout button say. The core names fields, errors,
/// refusals and reasons by key only (`IntervalsICUWellnessField`, `IntervalsICUError`, ...); the wording in the app
/// language is here, Forge's own names for its values included.
///
/// Analysis migration required: no.
enum IntervalsICUText {
    // MARK: Fields

    /// The switch and preview label of a wellness field, with Forge's own score names (the Today rings' words).
    static func field(_ field: IntervalsICUWellnessField) -> String {
        switch field {
        case .hrv: return String(localized: "HRV")
        case .restingHR: return String(localized: "Resting heart rate")
        case .sleepSecs: return String(localized: "Sleep duration")
        case .sleepScore: return String(localized: "Rest")
        case .avgSleepingHR: return String(localized: "Heart rate asleep")
        case .spO2: return String(localized: "Blood oxygen")
        case .respiration: return String(localized: "Breathing rate")
        case .weight: return String(localized: "Weight")
        case .steps: return String(localized: "Steps")
        case .readiness:
            let charge = String(localized: "Charge")
            return String(localized: "\(charge) as readiness")
        case .kcalConsumed: return String(localized: "Calories eaten")
        }
    }

    /// The fields the page offers: every one the core can fill. `avgSleepingHR` is left out, Forge never fills it.
    static var offeredFields: [IntervalsICUWellnessField] {
        IntervalsICUWellnessField.allCases.filter { $0 != .avgSleepingHR }
    }

    /// A preview item's label from its wire name; the wire name itself for a key this build does not know.
    static func field(key: String) -> String {
        IntervalsICUWellnessField(rawValue: key).map { field($0) } ?? key
    }

    // MARK: Modes

    static func mode(_ mode: IntervalsICUMode, _ direction: IntervalsICUDirection) -> String {
        switch (mode, direction) {
        case (.onButton, _): return String(localized: "On button press")
        case (.automatic, .wellness): return String(localized: "Automatically every morning")
        case (.automatic, .upload): return String(localized: "Automatically after each workout")
        case (.automatic, _): return String(localized: "Automatically")
        }
    }

    // MARK: Errors

    /// An error from the lane as one sentence for the wearer.
    static func error(_ error: Error) -> String {
        guard let error = error as? IntervalsICUError else {
            return String(localized: "Something went wrong. Try again later.")
        }
        return self.error(code: error.rawValue)
    }

    /// A stored error code (`IntervalsICUDirectionStatus.lastError`) as one sentence.
    static func error(code: String) -> String {
        guard let known = IntervalsICUError(rawValue: code) else {
            return String(localized: "Something went wrong. Try again later.")
        }
        switch known {
        case .unauthorized: return String(localized: "The key or the athlete ID is not right.")
        case .network: return String(localized: "No connection. Try again later.")
        case .rateLimited: return String(localized: "intervals.icu asks for a pause. Forge tries again next time.")
        case .server: return String(localized: "intervals.icu did not answer.")
        case .decode: return String(localized: "intervals.icu sent an answer Forge cannot read.")
        case .notConnected: return String(localized: "Connect your intervals.icu account first.")
        }
    }

    // MARK: Workouts up

    /// Why a workout does not go up.
    static func refusal(_ refusal: IntervalsICUWorkoutExport.Refusal) -> String {
        switch refusal {
        case .fromIntervals: return String(localized: "It came from intervals.icu.")
        case .noTimeWindow: return String(localized: "Too short or too long to send.")
        case .noData: return String(localized: "No heart-rate data for this workout.")
        case .notFound: return String(localized: "This workout could not be found.")
        case .alreadySent: return String(localized: "Already sent to intervals.icu.")
        case .disabled: return String(localized: "Sending workouts is switched off.")
        }
    }

    // MARK: Plan

    /// Why a planned workout is listed but not guided.
    static func reason(_ reason: IntervalsICUPlannedWorkout.NotGuidedReason) -> String {
        switch reason {
        case .powerTargets: return String(localized: "Power targets only. Forge does not measure power.")
        case .paceTargets: return String(localized: "Pace targets only.")
        case .heartRateUnresolved: return String(localized: "Heart-rate targets Forge cannot convert.")
        case .noHeartRateZones: return String(localized: "Forge does not know your heart-rate zones yet.")
        case .nestedRepeats, .repeatShape: return String(localized: "A structure Forge cannot guide.")
        case .openEnded: return String(localized: "No fixed duration.")
        case .tooLong: return String(localized: "Too many repeats.")
        case .sport: return String(localized: "Forge does not guide this sport.")
        case .unreadable, .noSteps: return String(localized: "No steps Forge can read.")
        }
    }

    static var guidedByHeartRate: String { String(localized: "Forge guides it by heart rate") }

    /// A planned time: "45 min" or "1 h 05 min".
    static func duration(seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        let hours = minutes / 60
        guard hours > 0 else { return String(localized: "\(minutes) min") }
        let rest = String(format: "%02d", minutes % 60)
        return String(localized: "\(hours) h \(rest) min")
    }

    // MARK: Days

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// "Today", "Yesterday", "Tomorrow" or the date of a `yyyy-MM-dd` day key in the wearer's style.
    static func day(_ key: String, now: Date = Date()) -> String {
        guard let date = dayKeyFormatter.date(from: key) else { return key }
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "Yesterday")
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return String(localized: "Tomorrow")
        }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    // MARK: Inbox

    static func direction(_ direction: IntervalsICUDirection) -> String {
        switch direction {
        case .wellness: return String(localized: "Sending your values")
        case .upload: return String(localized: "Uploading workouts")
        case .download: return String(localized: "Fetching activities")
        case .plan: return String(localized: "Fetching your plan")
        }
    }

    static func inboxMessage(_ failing: [IntervalsICUDirection]) -> String {
        let names = failing.map(direction).joined(separator: ", ")
        return String(localized: "\(names) has kept failing. Open Data sources, intervals.icu to see why.")
    }
}
