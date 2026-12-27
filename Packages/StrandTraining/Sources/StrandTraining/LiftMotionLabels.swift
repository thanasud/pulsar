import Foundation

/// Labels for one lift recording. `update` is the only place a tick time is chosen: a set's
/// `completedAtTs` is stamped once, when it first becomes completed, and later edits keep it.
public struct LiftMotionLabels: Codable, Equatable, Sendable {
    public struct Label: Codable, Equatable, Sendable {
        public var setId: UUID
        public var exerciseId: String
        public var exerciseTitle: String
        public var phase: TrainingSetPhase
        public var completedAtTs: Int
        public var reps: Int?
        public var leftReps: Int?
        public var rightReps: Int?
        public var weightKg: Double?
        public var durationS: Int?

        public init(setId: UUID, exerciseId: String, exerciseTitle: String, phase: TrainingSetPhase,
                    completedAtTs: Int, reps: Int? = nil, leftReps: Int? = nil, rightReps: Int? = nil,
                    weightKg: Double? = nil, durationS: Int? = nil) {
            self.setId = setId
            self.exerciseId = exerciseId
            self.exerciseTitle = exerciseTitle
            self.phase = phase
            self.completedAtTs = completedAtTs
            self.reps = reps
            self.leftReps = leftReps
            self.rightReps = rightReps
            self.weightKg = weightKg
            self.durationS = durationS
        }
    }

    public var sessionId: String
    public var startedAtTs: Int
    public var endedAtTs: Int?
    public var batteryStart: Int?
    public var batteryEnd: Int?
    public var coveredSeconds: Int?
    public var sets: [Label]

    public init(sessionId: String, startedAtTs: Int, endedAtTs: Int? = nil,
                batteryStart: Int? = nil, batteryEnd: Int? = nil,
                coveredSeconds: Int? = nil, sets: [Label] = []) {
        self.sessionId = sessionId
        self.startedAtTs = startedAtTs
        self.endedAtTs = endedAtTs
        self.batteryStart = batteryStart
        self.batteryEnd = batteryEnd
        self.coveredSeconds = coveredSeconds
        self.sets = sets
    }

    /// Completed sets only, in draft order. A newly ticked set is stamped `now`. A set that is still
    /// ticked keeps that stamp and takes the latest identity and numbers. An unticked or removed set
    /// drops out. Returns whether `sets` changed.
    public mutating func update(from draft: WorkoutDraft, titles: [String: String], now: Int) -> Bool {
        var existing: [UUID: Label] = [:]
        existing.reserveCapacity(sets.count)
        for label in sets { existing[label.setId] = label }

        var next: [Label] = []
        next.reserveCapacity(sets.count)
        for exercise in draft.exercises {
            let title = titles[exercise.exerciseId] ?? exercise.exerciseId
            for set in exercise.sets where set.isCompleted {
                if var label = existing[set.id] {
                    label.exerciseId = exercise.exerciseId
                    label.exerciseTitle = title
                    label.phase = set.phase
                    label.reps = set.reps
                    label.leftReps = set.leftReps
                    label.rightReps = set.rightReps
                    label.weightKg = set.weightKg
                    label.durationS = set.durationS
                    next.append(label)
                } else {
                    next.append(Label(
                        setId: set.id, exerciseId: exercise.exerciseId, exerciseTitle: title,
                        phase: set.phase, completedAtTs: now, reps: set.reps, leftReps: set.leftReps,
                        rightReps: set.rightReps, weightKg: set.weightKg, durationS: set.durationS))
                }
            }
        }
        guard next != sets else { return false }
        sets = next
        return true
    }
}
