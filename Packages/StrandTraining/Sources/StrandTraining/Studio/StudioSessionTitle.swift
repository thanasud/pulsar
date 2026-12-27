import Foundation

// i18n: data: stored names matched back to the app's catalogue (`StudioSessionText`), never shown as is.

/// The names the engine gives the sessions it writes. The plan stores them in English, so a coach, an import and
/// the wearer read one plan the same way; a screen reads the name back through `match` and shows it in the
/// wearer's language. A title the wearer or the coach wrote matches none and is shown as written.
///
/// Analysis migration required: no. Plan text only.
public enum StudioSessionTitle: String, CaseIterable, Sendable {
    case long, easy, brisk, easyWithStrides, threshold, intervals, mobility, race, fieldTest, balance
    /// A pool session of drills and easy lengths (round-2 plan E slice 2).
    case technique
    /// The kinds of rides and runs of the session library (`StudioRideKind`, `StudioRunKind`; engine 4).
    case tempo, surges, shortIntervals, hardRepeats, sprints, heavyGear, strongFinish, fastLegs
    case hills, fartlek, progression
    /// A run straight after a ride, a swim outside the pool and one leg of a race of several sports.
    case offTheBike, openWater, raceLeg

    /// The stored English title for a session of `family`.
    public func english(_ family: PlannedDay.Family) -> String {
        let noun = Self.noun(family)
        switch self {
        case .long: return "Long \(noun)"
        case .easy: return "Easy \(noun)"
        case .brisk: return "Brisk \(noun)"
        case .easyWithStrides: return "Easy \(noun) with strides"
        case .threshold: return "Threshold \(noun)"
        case .intervals: return "Intervals"
        case .mobility: return "Mobility"
        case .race: return "Race"
        case .fieldTest: return "Field test"
        case .balance: return "Balance"
        case .technique: return "Technique \(noun)"
        case .tempo: return "Tempo \(noun)"
        case .surges: return "Threshold \(noun) with surges"
        case .shortIntervals: return "Short intervals"
        case .hardRepeats: return "Hard repeats"
        case .sprints: return "Sprints"
        case .heavyGear: return "Heavy gear \(noun)"
        case .strongFinish: return "Long \(noun) with a strong finish"
        case .fastLegs: return "Easy \(noun) with fast legs"
        case .hills: return "Hill \(noun)"
        case .fartlek: return "Fartlek \(noun)"
        case .progression: return "Progression \(noun)"
        case .offTheBike: return "Run off the bike"
        case .openWater: return "Open water swim"
        case .raceLeg: return "Race \(noun)"
        }
    }

    /// The day a strength session's engine name stands for (`PlanBuilder.split`), with its letter when the week
    /// repeats the day ("Full body A"). Nil for a title the wearer or the coach wrote.
    public enum StrengthDay: String, CaseIterable, Sendable { case fullBody, upper, lower, push, pull, legs }

    public static func strengthDay(_ session: StudioSession) -> (day: StrengthDay, letter: String?)? {
        guard session.family == .strength else { return nil }
        let names: [(String, StrengthDay)] = [("Full body", .fullBody), ("Upper", .upper), ("Lower", .lower),
                                              ("Push", .push), ("Pull", .pull), ("Legs", .legs)]
        for (name, day) in names {
            if session.title == name { return (day, nil) }
            for letter in ["A", "B", "C"] where session.title == "\(name) \(letter)" { return (day, letter) }
        }
        return nil
    }

    /// The engine's name a session still carries, if it carries one.
    public static func match(_ session: StudioSession) -> StudioSessionTitle? {
        allCases.first { $0.english(session.family) == session.title }
    }

    static func noun(_ f: PlannedDay.Family) -> String {
        switch f {
        case .running: return "run"
        case .cycling: return "ride"
        case .swimming: return "swim"
        case .rowing: return "row"
        case .walking: return "walk"
        case .hiking: return "hike"
        default: return "session"
        }
    }
}
