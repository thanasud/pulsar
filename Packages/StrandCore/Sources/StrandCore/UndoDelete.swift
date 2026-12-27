import Foundation

/// How a delete is taken back (decision 7, 2026-12-17): every delete shows one shared undo bar, and the delete is
/// written only once the bar has gone. A confirmation comes first only where one tap removes a lot at once: a whole
/// meal of several foods, or several workouts. Both phones read this one rule (iOS `ForgeUndoBar`, Android
/// `ForgeUndoBar.kt` through `undo.policy`), so the same delete asks on both or on neither.
public enum UndoDelete {
    /// How long the bar stands before the delete is written.
    public static let seconds: Double = 5
    /// How long it stands while a screen reader is on, so the bar can be found and read before it goes.
    public static let accessibleSeconds: Double = 10
    /// How long a failed delete's notice stands.
    public static let failureSeconds: Double = 4

    /// What is being deleted.
    public enum Kind: String, Sendable, CaseIterable {
        /// One logged food, or one pot portion (one dish).
        case foodEntry
        /// A whole meal; `count` is how many dishes it holds.
        case meal
        case weighIn
        /// Workouts; `count` is how many are deleted at once.
        case workout
        case journalIntake
        /// The answer to a missed goal's question.
        case goalAnswer
        /// One ended fast of the fasting timer.
        case fast
    }

    /// Whether `count` things of `kind` are confirmed before the bar. A meal of one dish is one entry, and one
    /// workout is one row: both go straight to the bar.
    public static func needsConfirmation(_ kind: Kind, count: Int) -> Bool {
        switch kind {
        case .meal, .workout: return count > 1
        case .foodEntry, .weighIn, .journalIntake, .goalAnswer, .fast: return false
        }
    }

    /// How long the bar stands.
    public static func duration(screenReader: Bool) -> Double { screenReader ? accessibleSeconds : seconds }
}
