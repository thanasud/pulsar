import Foundation

/// The Lab switch for the daily-rhythm card (CosinorAge beta, WHOOP 5.0 and MG). Off by default.
enum RhythmAgeFeature {
    static let defaultsKey = "noopRhythmAge"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    /// Whether a door to the card is shown: the Lab switch is on and the active strap is a WHOOP 5.0 or MG, the
    /// only straps the switch's own text promises it for (decision 13). Every list and search reads this one rule.
    static func isShown(enabled: Bool, activeIsWhoop5: Bool) -> Bool { enabled && activeIsWhoop5 }

    /// `isShown` for the current switch and the registry's active strap.
    @MainActor static func isShown(repo: Repository, enabled: Bool = isEnabled) -> Bool {
        isShown(enabled: enabled, activeIsWhoop5: enabled && repo.activeStrapIsWhoop5())
    }
}
