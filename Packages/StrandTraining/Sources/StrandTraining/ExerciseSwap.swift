import Foundation

/// Swap suggestions and "this joint hurts" (Training Load plan §9.3 Paket 2, Q24, Q25, Q73).
///
/// A swap is suggested by movement pattern first, then by how many of the exercise's main muscles the other one
/// also trains, then by whether the wearer has its equipment, from the reviewed anatomy (`TrainingMuscleProjection`).
/// An exercise the wearer said hurts a joint is left out of the suggestions until two weeks have passed. When the
/// same exercise is reported again within two weeks, the app says once that it is worth having it looked at; it
/// never names a cause or a diagnosis.
///
/// Analysis migration required: no. Settings and suggestions only, no derived value is stored.
public enum ExerciseSwap {

    /// One "this joint hurts" report: the exercise and the day.
    public struct PainReport: Codable, Equatable, Sendable {
        public let exerciseId: String
        public let day: String
        public init(exerciseId: String, day: String) { self.exerciseId = exerciseId; self.day = day }
    }

    /// The settings key the reports live under (both platforms, in the backup list).
    public static let settingsKey = "training.jointPainReports"
    /// How long a report keeps an exercise out of the suggestions, and the window for "again".
    public static let holdDays = 14

    public static func decode(_ json: String?) -> [PainReport] {
        guard let json, let data = json.data(using: .utf8),
              let list = try? JSONDecoder().decode([PainReport].self, from: data) else { return [] }
        return list
    }

    public static func encode(_ reports: [PainReport]) -> String {
        (try? JSONEncoder().encode(reports)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    /// Adds a report and keeps only the last 60 days of them.
    public static func report(_ exerciseId: String, on day: String, to reports: [PainReport]) -> [PainReport] {
        let kept = reports.filter { (TrainingBlockState.dayDifference(from: $0.day, to: day) ?? 0) <= 60 }
        return kept + [PainReport(exerciseId: exerciseId, day: day)]
    }

    /// The exercises reported within the last `holdDays`.
    public static func held(_ reports: [PainReport], today: String) -> Set<String> {
        Set(reports.filter { (TrainingBlockState.dayDifference(from: $0.day, to: today) ?? .max) < holdDays }
            .map(\.exerciseId))
    }

    /// Whether `exerciseId` was reported at least twice within two weeks up to today, the moment to suggest
    /// having it looked at.
    public static func recurring(_ exerciseId: String, in reports: [PainReport], today: String) -> Bool {
        reports.filter { $0.exerciseId == exerciseId
            && (TrainingBlockState.dayDifference(from: $0.day, to: today) ?? .max) < holdDays }.count >= 2
    }

    /// Up to `limit` exercises to swap `exercise` for, best first. `equipment` is what the wearer has (empty means
    /// no filter, as the library's own setting); `held` are exercises a joint report keeps out.
    public static func suggestions(for exercise: TrainingExercise, library: [TrainingExercise],
                                   equipment: Set<String> = [], held: Set<String> = [],
                                   limit: Int = 5) -> [TrainingExercise] {
        Array(ranked(for: exercise, library: library, equipment: equipment, leavingOut: held).prefix(limit).map(\.exercise))
    }

    /// Up to `limit` exercises to do while the station of `exercise` is taken, best first: the same movement with
    /// other equipment, since a taken rack or cable is taken for every exercise that needs it, reviewed entries before
    /// guessed ones and one the wearer has done before ahead of a new one. Only then the same equipment, for a gym with
    /// two of them. `leavingOut` holds the exercises of a joint report and those already in the workout.
    ///
    /// It asks for nothing and records nothing: a full gym is no pain report.
    public static func whileTaken(_ exercise: TrainingExercise, library: [TrainingExercise],
                                  equipment: Set<String> = [], leavingOut: Set<String> = [],
                                  doneBefore: Set<String> = [], limit: Int = 4) -> [TrainingExercise] {
        // A bench or the wearer's own body is never what is taken.
        func station(_ e: TrainingExercise) -> Set<String> {
            Set(e.equipmentIds.map(TrainingEquipmentCatalog.canonical)).subtracting(["bench", "bodyweight"])
        }
        let own = station(exercise)
        func tier(_ r: Ranked) -> Int {
            (r.samePattern ? 0 : 4) + (own.isDisjoint(with: station(r.exercise)) ? 0 : 2)
        }
        return ranked(for: exercise, library: library, equipment: equipment, leavingOut: leavingOut).enumerated()
            .sorted { a, b in
                let (x, y) = (a.element, b.element)
                if tier(x) != tier(y) { return tier(x) < tier(y) }
                let (doneX, doneY) = (doneBefore.contains(x.exercise.id), doneBefore.contains(y.exercise.id))
                if doneX != doneY { return doneX }
                if x.reviewed != y.reviewed { return x.reviewed }
                return a.offset < b.offset
            }
            .prefix(limit).map(\.element.exercise)
    }

    private struct Ranked {
        let exercise: TrainingExercise
        let score: Int
        let samePattern: Bool
        let reviewed: Bool
    }

    private static func ranked(for exercise: TrainingExercise, library: [TrainingExercise], equipment: Set<String>,
                               leavingOut: Set<String>) -> [Ranked] {
        guard let anatomy = TrainingMuscleProjection.anatomy(for: exercise) else { return [] }
        let main = Set(anatomy.primaryMuscleIds)
        let scored: [Ranked] = library.compactMap { other in
            guard other.id != exercise.id, !leavingOut.contains(other.id),
                  let a = TrainingMuscleProjection.anatomy(for: other) else { return nil }
            let samePattern = a.movementPattern == anatomy.movementPattern && anatomy.movementPattern != .other
            let shared = main.intersection(a.primaryMuscleIds).count
            guard samePattern || shared > 0 else { return nil }
            let hasGear = equipment.isEmpty || other.equipmentIds.allSatisfy { equipment.contains($0.lowercased()) }
            guard hasGear else { return nil }
            return Ranked(exercise: other,
                          score: (samePattern ? 100 : 0) + shared * 10 + (other.mode == exercise.mode ? 1 : 0),
                          samePattern: samePattern, reviewed: a.confidence == .reviewed)
        }
        // Two catalogues can hold the same exercise under two ids (`ExerciseIdentity`): an exercise already
        // offered, or the exercise itself, is offered once at most, as its preferred entry, since two rows saying
        // the same thing are no choice.
        var seen: Set<String> = [ExerciseIdentity.key(exercise)]
        return scored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.exercise.title != $1.exercise.title { return $0.exercise.title < $1.exercise.title }
            return ExerciseIdentity.preferred($0.exercise, over: $1.exercise)
        }
        .filter { seen.insert(ExerciseIdentity.key($0.exercise)).inserted }
    }
}
