import Foundation

/// How the wearer said they feel, from a tagged answer under a coach note.
enum DayFeeling: String {
    case fresh, tired, sick
}

/// The feeling of one day in UserDefaults, as day + feeling: another tap replaces it. The day is the advice's own
/// (`StoreReader.localDayKey`), so yesterday's feeling says nothing about today.
///
/// Analysis migration required: no. A wearer input to the day's advice; no stored score changes meaning.
enum DayFeelingStore {
    static let key = "today.dayFeeling"

    static func save(_ feeling: DayFeeling, day: String, defaults: UserDefaults = .standard) {
        defaults.set("\(day)|\(feeling.rawValue)", forKey: key)
    }

    static func load(day: String, defaults: UserDefaults = .standard) -> DayFeeling? {
        let parts = (defaults.string(forKey: key) ?? "").split(separator: "|").map(String.init)
        guard parts.count == 2, parts[0] == day else { return nil }
        return DayFeeling(rawValue: parts[1])
    }
}
