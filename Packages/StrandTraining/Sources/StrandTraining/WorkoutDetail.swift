import Foundation

/// How much the strength logger and the summary after it show (training plan, idea 3): one set and one button, the
/// exercises with their sets, or everything. The wearer sets it; the app only offers a level once and changes nothing by
/// itself. Without a choice everything stays as it was before the levels existed.
///
/// Analysis migration required: no. It decides what is drawn, never what is stored.
public enum WorkoutDetail: String, CaseIterable, Sendable {
    /// One set at a time with one button.
    case guided
    /// Exercises and sets, without supersets, circuits, holds, set kinds and the effort column.
    case normal
    /// Everything.
    case full

    public static let key = "training.detail"
    /// The levels already offered, comma separated: an offer is made once, whatever the answer was.
    public static let offeredKey = "training.detailOffered"

    /// When the wearer's first workout under the guided level began, so "eight guided ones" are counted from there.
    public static let guidedSinceKey = "training.detailGuidedSince"

    public static func resolve(_ raw: String?) -> WorkoutDetail { raw.flatMap(WorkoutDetail.init) ?? .full }

    /// Up to this many finished strength workouts the logger offers to guide.
    static let newUntil = 2
    /// From this many guided ones on the logger offers to show more.
    static let settledFrom = 8

    /// What to keep under `guidedSinceKey` when a workout that began at `start` opens: nil unless it is guided.
    public static func guidedSince(stored: String?, kept: Int?, start: Int) -> Int? {
        guard resolve(stored) == .guided else { return nil }
        return kept.flatMap { $0 > 0 ? $0 : nil } ?? start
    }

    /// The level to offer now, or nil. `starts` are the start times of the finished strength workouts of this phone.
    public static func offer(stored: String?, offered: String?, starts: [Int], guidedSince: Int?) -> WorkoutDetail? {
        let asked = Set((offered ?? "").split(separator: ",").map(String.init))
        let level: WorkoutDetail
        switch stored.flatMap(WorkoutDetail.init) {
        case nil where starts.count <= newUntil: level = .guided
        case .guided? where starts.filter({ $0 >= guidedSince ?? .max }).count >= settledFrom: level = .normal
        default: return nil
        }
        return asked.contains(level.rawValue) ? nil : level
    }

    public static func adding(_ level: WorkoutDetail, to offered: String?) -> String {
        var all = (offered ?? "").split(separator: ",").map(String.init)
        if !all.contains(level.rawValue) { all.append(level.rawValue) }
        return all.joined(separator: ",")
    }
}

/// The one set the guided logger shows, and what comes after it.
public struct GuidedLogStep: Equatable, Sendable {
    public let exerciseIndex: Int
    public let setIndex: Int
    /// The working set's number and how many the exercise has; nil for a warm-up or a segment.
    public let number: Int?
    public let of: Int
    public let done: Int
    public let total: Int
    /// The exercise after this one with open sets, nil for the last.
    public let next: Int?

    /// Nil when every set is done.
    public init?(_ draft: WorkoutDraft) {
        guard let at = NativeWorkoutEngine.nextOpenSet(in: draft) else { return nil }
        let exercises = draft.exercises, sets = exercises[at.exercise].sets
        exerciseIndex = at.exercise
        setIndex = at.set
        number = NativeWorkoutEngine.workingSetNumber(of: at.set, in: sets)
        of = sets.indices.compactMap { NativeWorkoutEngine.workingSetNumber(of: $0, in: sets) }.max() ?? 0
        done = exercises.reduce(0) { $0 + $1.sets.filter(\.isCompleted).count }
        total = exercises.reduce(0) { $0 + $1.sets.count }
        next = (1..<max(1, exercises.count)).map { (at.exercise + $0) % exercises.count }
            .first { exercises[$0].sets.contains { !$0.isCompleted } }
    }

    /// Whether the guided page can lead through the workout: a circuit runs on its own card and clock, and a workout
    /// without a set has nothing to lead to yet.
    public static func leads(_ draft: WorkoutDraft) -> Bool {
        (draft.circuits ?? []).isEmpty && draft.exercises.contains { !$0.sets.isEmpty }
    }
}
