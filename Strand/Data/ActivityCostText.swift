import Foundation
import StrandAnalytics
import StrandCore

/// The words for what a sport usually does to the next morning (`ActivityCostEngine`). Compiled into the shared core
/// too, so the journal's cards and the workout page say the same sentence on the iPhone and on Android.
enum ActivityCostText {
    /// The sport as a heading; the bucket of unnamed activities in the wearer's language too.
    static func name(_ cost: ActivityCost) -> String {
        WorkoutSource.sportKey(cost.sport) == WorkoutSource.sportKey("detected")
            ? WorkoutSource.displaySport("detected") : WorkoutSource.localizedDisplaySport(cost.sport)
    }

    /// The journal's card, under a heading that already names the sport.
    static func card(_ cost: ActivityCost) -> String {
        let points = Int(abs(cost.delta).rounded())
        if abs(cost.delta) < ActivityCostEngine.barelyMovesPoints {
            return String(localized: "Sessions like this barely move the next morning's Charge.")
        }
        return cost.delta >= 0
            ? String(localized: "Sessions like this usually cost about \(points) Charge points the next morning.")
            : String(localized: "Sessions like this usually lift the next morning's Charge by about \(points) points.")
    }

    /// One line on a workout's own page: "After football your Charge is usually 9 lower, back after 2 days
    /// (12 sessions)." The caller passes only a figure `ActivityCostRead.usual` vouches for.
    static func line(_ cost: ActivityCost) -> String {
        let sport = sportInSentence(cost.sport)
        let points = Int(abs(cost.delta).rounded())
        if abs(cost.delta) < ActivityCostEngine.barelyMovesPoints {
            return String(localized: "After \(sport) your Charge is usually about the same the next morning (\(cost.n) sessions).")
        }
        if cost.delta < 0 {
            return String(localized: "After \(sport) your Charge is usually \(points) higher the next morning (\(cost.n) sessions).")
        }
        guard let days = cost.daysToBaseline else {
            return String(localized: "After \(sport) your Charge is usually \(points) lower and takes more than a week to come back (\(cost.n) sessions).")
        }
        // Within the engine's margin of the usual on the very next morning: there is nothing to come back from.
        if days <= 1 {
            return String(localized: "After \(sport) your Charge is usually \(points) lower the next morning (\(cost.n) sessions).")
        }
        return String(localized: "After \(sport) your Charge is usually \(points) lower, back after \(days) days (\(cost.n) sessions).")
    }

    /// The sport's name as it stands inside a sentence. German keeps its capital; elsewhere a sport from the list is
    /// an ordinary word ("After football"). A name with a capital of its own further in (HIIT, CrossFit) stays as it
    /// is, and so does one the wearer typed.
    static func sportInSentence(_ sport: String, locale: Locale = AppLanguage.activeLocale) -> String {
        let name = WorkoutSource.localizedDisplaySport(sport)
        let isListed = WorkoutSource.traceSportKey(sport) != "custom" || importedSports.contains(WorkoutSource.sportKey(sport))
        guard !locale.identifier.hasPrefix("de"), isListed else { return name }
        let words = name.split(whereSeparator: { !$0.isLetter })
        let ownCapital = words.contains { $0.dropFirst().contains(where: \.isUppercase) }
            || (locale.identifier.hasPrefix("en") && words.first.map { properNames.contains(String($0)) } == true)
        return ownCapital ? name : name.lowercased(with: locale)
    }

    /// Sports that imports name and the picker's own list does not, as `WorkoutSource.sportKey` writes them.
    private static let importedSports: Set<String> = [
        "football", "swimming", "strengthtraining", "functionalstrengthtraining", "traditionalstrengthtraining",
    ]
    /// The first words of listed sports that English writes with a capital everywhere.
    private static let properNames: Set<String> = ["American", "Australian", "Gaelic", "Muay", "Nordic"]
}
