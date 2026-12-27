import Foundation
import StrandCore
import StrandTraining

// The strip that stays in view while the wearer builds a plan (G38): what the answers so far add up to, for every kind
// of goal. It reads only the answers, so it changes with every tap; the plan itself is solved on its own card.
//
// Analysis migration required: no.

struct StudioBuilderPreview: Codable, Equatable {
    var title: String
    var value: String
    var detail: String?

    /// nil before the first goal, and once the solved plan stands on the page. `raceTimes` are the race page's.
    static func make(_ b: StudioBuilderState, today: String, raceTimes: [String: TimeRange]) -> StudioBuilderPreview? {
        guard let lead = b.goals.goals.first, b.card != .strategy, b.card != .review else { return nil }
        let days = b.isQuick ? b.quickDays : b.availability.days.filter { $0.minutes > 0 }.count
        let minutes = b.isQuick ? b.quickDays * b.quickMinutes : b.availability.weeklyMinutes
        let others = b.goals.goals.count - 1
        return StudioBuilderPreview(
            title: StudioGoalText.title(lead) + (others > 0 ? " +\(others)" : ""),
            value: String(localized: "\(days) days") + ", " + StudioWeekCardLogic.hoursAndMinutes(minutes),
            detail: detail(lead, b, minutes: minutes, today: today, raceTimes: raceTimes))
    }

    private static func detail(_ g: StudioGoal, _ b: StudioBuilderState, minutes: Int, today: String,
                               raceTimes: [String: TimeRange]) -> String? {
        switch g.kind {
        case .race:
            guard let day = g.dueDay, let left = StudioDay.days(from: today, to: day), left > 0 else {
                return String(localized: "Set the race day in its details.")
            }
            let when = left < 14 ? String(localized: "in \(left) days") : String(localized: "in \(left / 7) weeks")
            return raceTimes[g.id].map { String(localized: "Your race is \(when), today likely in \(RaceUnits.range($0)).") }
                ?? String(localized: "Your race is \(when).")
        case .health:
            // The WHO's 150 minutes of moderate activity a week (Bull et al. 2020, doi:10.1136/bjsports-2020-102955).
            return minutes >= 150 ? String(localized: "Enough time for the 150 active minutes a week health advice asks for.")
                                  : String(localized: "\(150 - minutes) min short of the 150 active minutes a week health advice asks for.")
        case .weightLoss: return b.foodLine
        case .sport:
            let played = b.playedDays(g.id).sorted { $0.rawValue < $1.rawValue }.map(StudioWeekdayText.short)
            return played.isEmpty ? String(localized: "Set the days you play in its details.")
                                  : String(localized: "The plan builds around \(played.joined(separator: ", ")).")
        case .endurance, .strength, .muscle, .mobility, .maintain:
            return String(localized: "Starts \(StudioDateText.dayOfMonth(b.begins == .today ? today : b.startDay(today: today)))")
        }
    }
}
