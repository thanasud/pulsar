import Foundation
import StrandCore

// The localized side of `WorkoutCatalog` (StrandCore): sport names in the wearer's language and the search
// over them. Kept in the app so the string catalogue keeps extracting them.
extension WorkoutCatalog.Sport {
    /// The name in the wearer's language. `name` stays the stored, locale-stable key.
    var displayName: String { WorkoutSource.localizedDisplaySport(name) }
}

extension WorkoutCatalog {
    /// Search-only aliases (never stored as sport names).
    private static let searchAliases: [String: [String]] = [
        "Soccer": ["football", "futsal", "ฟุตบอล"],
        "Strength": ["gym", "weights", "เวท"]
    ]

    /// Catalogue filtered by a search query (empty → the whole list).
    /// Aliases apply only to a typed search; exact name or alias matches come first.
    static func matching(_ query: String) -> [Sport] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var exact: [Sport] = []
        var partial: [Sport] = []
        for sport in all {
            let aliases = searchAliases[sport.name] ?? []
            // Matches the stored English key, the translated name (so "Laufen" finds Running), and search aliases.
            let isExact = sport.name.compare(q, options: options) == .orderedSame
                || sport.displayName.compare(q, options: options) == .orderedSame
                || aliases.contains { $0.compare(q, options: options) == .orderedSame }
            if isExact {
                exact.append(sport)
                continue
            }
            let isPartial = sport.name.range(of: q, options: options) != nil
                || sport.displayName.range(of: q, options: options) != nil
                || aliases.contains { $0.range(of: q, options: options) != nil }
            if isPartial {
                partial.append(sport)
            }
        }
        return exact + partial
    }
}
