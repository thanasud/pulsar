import Foundation
import StrandTraining

/// The words of the three levels of the logger and its summary (`WorkoutDetail`), and of the guided page, shared with
/// the Android core.
enum WorkoutDetailText {
    static var menu: String { String(localized: "How much to show") }

    static func title(_ level: WorkoutDetail) -> String {
        switch level {
        case .guided: return String(localized: "Guided")
        case .normal: return String(localized: "Normal")
        case .full: return String(localized: "Full")
        }
    }

    static func line(_ level: WorkoutDetail) -> String {
        switch level {
        case .guided: return String(localized: "One set at a time and one button")
        case .normal: return String(localized: "Your exercises and sets")
        case .full: return String(localized: "Also supersets, circuits and how hard each set was")
        }
    }

    /// Every level with its line, for the setting's explanation.
    static var all: String {
        WorkoutDetail.allCases.map { title($0) + ": " + line($0) }.joined(separator: "\n")
    }

    // MARK: The guided page

    /// "Set 2 of 3", "Warm-up", or what a segment is called.
    static func set(_ step: GuidedLogStep, in draft: WorkoutDraft) -> String {
        if let number = step.number { return String(localized: "Set \(number) of \(step.of)") }
        let sets = draft.exercises[step.exerciseIndex].sets
        switch WorkoutSetLabel.of(step.setIndex, in: sets) {
        case .restPause: return String(localized: "Rest-pause")
        case .dropSet: return String(localized: "Drop set")
        case .warmup, .working: return String(localized: "Warm-up")
        }
    }

    static func progress(_ step: GuidedLogStep) -> String { String(localized: "\(step.done) of \(step.total) sets") }
    static var done: String { String(localized: "Set done") }
    static var howTo: String { String(localized: "How to do it") }
    static func next(_ name: String) -> String { String(localized: "Next: \(name)") }
    static var allDone: String { String(localized: "That was the last set.") }
    static var finish: String { String(localized: "Finish workout") }
    static var everything: String { String(localized: "Show everything") }

    // MARK: The offers

    static func offerTitle(_ level: WorkoutDetail) -> String {
        level == .guided ? String(localized: "Shall NOOP lead you through?") : String(localized: "You know your way around now")
    }

    static func offerBody(_ level: WorkoutDetail) -> String {
        level == .guided
            ? String(localized: "You see one set at a time and one button. You can change this in the menu at any time.")
            : String(localized: "Shall NOOP show all exercises and sets of a workout at once?")
    }

    static func offerTake(_ level: WorkoutDetail) -> String {
        level == .guided ? String(localized: "Lead me through") : String(localized: "Show all at once")
    }

    static func offerLeave(_ level: WorkoutDetail) -> String {
        level == .guided ? String(localized: "Show everything") : String(localized: "Keep one at a time")
    }
}
