import Foundation
import StrandAnalytics
import StrandTraining

/// The words of `SessionTakeaway` and the sentence for a strength or cardio session, shared with the Android core.
///
/// Analysis migration required: no.
enum SessionTakeawayText {
    static func line(_ takeaway: SessionTakeaway) -> String {
        switch takeaway {
        case .firstStrength:
            return String(localized: "Your first strength session is in the log. From now on you see what grows.")
        case .back(let days):
            return String(localized: "Back after \(days) days. That was the hardest part.")
        case .best(let exercise, 0):
            return String(localized: "\(exercise): your best so far.")
        case .best(let exercise, let more):
            return String(localized: "\(exercise): your best so far. More bests today: \(more).")
        case .stronger(let up, let compared):
            return up == compared ? String(localized: "More than last time on every exercise.")
                : String(localized: "More than last time on \(up) of \(compared) exercises.")
        case .held:
            return String(localized: "The same as last time. Holding it is part of getting stronger.")
        case .lighter:
            return String(localized: "A little less than last time. One session says little, the weeks count.")
        case .sets(let count):
            return String(localized: "Sets done: \(count). Next time you can see how it compares.")
        case .easyMinutes(let minutes):
            return String(localized: "\(minutes) minutes, mostly easy. That is how endurance grows.")
        case .hardMinutes(let minutes):
            return String(localized: "\(minutes) hard minutes. The next session can be an easy one.")
        case .steadyMinutes(let minutes):
            return String(localized: "\(minutes) minutes at a steady effort, between easy and hard.")
        case .minutes(let minutes):
            return String(localized: "\(minutes) minutes done. They count for your week.")
        }
    }

    /// A finished strength session against the log before it.
    static func strength(workout: NativeWorkout, exercises: [String: TrainingExercise],
                         history: TrainingPerformanceHistory) -> String? {
        let highlights = StrengthSessionHighlights.make(workout: workout, exercises: exercises, history: history)
        var bests: [String] = []
        for record in highlights.records where !bests.contains(record.exerciseTitle) { bests.append(record.exerciseTitle) }
        let compared = Set(workout.exercises.filter { exercise in
            exercise.sets.contains { $0.phase == .work && $0.isCompleted }
                && history.entries(for: exercise.exerciseId).contains { $0.startTs < workout.startedAt }
        }.map(\.exerciseId)).count
        let sets = workout.exercises.flatMap(\.sets).filter { $0.phase == .work && $0.isCompleted }.count
        return SessionTakeaway.strength(
            daysSinceLast: history.lastStart(before: workout.startedAt).map { days(from: $0, to: workout.startedAt) },
            bests: bests, up: highlights.changes.filter { $0.direction > 0 }.count,
            down: highlights.changes.filter { $0.direction < 0 }.count, compared: compared, sets: sets).map(line)
    }

    /// A finished recording by its time and its seconds in the five heart-rate zones.
    static func cardio(sport: String, seconds: Double, zoneSeconds: [Double]) -> String? {
        let kind = TrainingActivityClassifier.kind(forStoredName: sport)
        return SessionTakeaway.cardio(seconds: seconds, zoneSeconds: zoneSeconds,
                                      endurance: kind == .endurance || kind == .multisport).map(line)
    }

    private static func days(from: Int, to: Int) -> Int {
        let calendar = Calendar.current
        func day(_ ts: Int) -> Date { calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(ts))) }
        return calendar.dateComponents([.day], from: day(from), to: day(to)).day ?? 0
    }
}
