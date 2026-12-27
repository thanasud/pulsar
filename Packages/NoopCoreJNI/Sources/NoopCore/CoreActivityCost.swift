import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// What each sport usually does to the next morning, for Android: the journal's list, the note after logging a
/// workout and the line on a workout's page, from the read the iPhone uses (`ActivityCostRead`) and in its words
/// (`ActivityCostText`). Analysis migration required: no (read on demand, nothing stored).
enum CoreActivityCost {
    struct Cost: Encodable {
        let sport: String
        /// The sport in the wearer's language; `sport` stays the stable name the icon and a match go by.
        let name: String
        let delta: Double
        let nextMorning: Double
        let baseline: Double
        let daysToBaseline: Int?
        let sessions: Int
        let solid: Bool
        /// Whether the difference is large enough to speak of, by the engine's own bar.
        let moves: Bool
        let sentence: String
    }
    struct Line: Encodable { let line: String? }
    struct Echo: Encodable { let card: SessionEchoCard? }
    struct Morning: Encodable { let row: SessionEchoMorning? }

    static func run(_ op: String, args: [String: Any], reader: StoreReader, now: Date = Date()) async -> String? {
        switch op {
        case "activity.costs":
            return CoreRead.json(await costs(args: args, reader: reader, now: now).map {
                Cost(sport: $0.sport, name: ActivityCostText.name($0), delta: $0.delta, nextMorning: $0.meanNextMorning, baseline: $0.baselineMean,
                     daysToBaseline: $0.daysToBaseline, sessions: $0.n, solid: $0.confidence == .solid,
                     moves: abs($0.delta) >= ActivityCostEngine.barelyMovesPoints, sentence: ActivityCostText.card($0))
            })
        case "activity.usual":
            guard let sport = args["sport"] as? String else { return nil }
            return CoreRead.json(Line(line: ActivityCostRead.usual(
                sport: sport, in: await costs(args: args, reader: reader, now: now)).map(ActivityCostText.line)))
        case "activity.echo":
            guard let startTs = (args["startTs"] as? NSNumber)?.intValue else { return nil }
            return CoreRead.json(Echo(card: SessionEchoCard(startTs: startTs, days: await days(reader: reader, now: now), now: now)))
        case "activity.echoMorning":
            let workouts = await CoreRead.workouts(days: 3, dismissed: args["dismissedWorkouts"] as? [String] ?? [], reader: reader)
            return CoreRead.json(Morning(row: SessionEchoMorning(workouts: workouts, days: await days(reader: reader, now: now), now: now)))
        default:
            return nil
        }
    }

    /// The whole history, as the iPhone's journal reads it (`Repository.workoutRows`, 4000 days).
    static let historyDays = 4_000

    private static func costs(args: [String: Any], reader: StoreReader, now: Date) async -> [ActivityCost] {
        let workouts = await CoreRead.workouts(days: historyDays, dismissed: args["dismissedWorkouts"] as? [String] ?? [],
                                               reader: reader)
        return ActivityCostRead.costs(workouts: workouts, days: await days(reader: reader, now: now))
    }

    private static func days(reader: StoreReader, now: Date) async -> [DailyMetric] {
        let from = StoreReader.localDayKey(now.addingTimeInterval(-Double(historyDays) * 86_400))
        let to = StoreReader.localDayKey(now.addingTimeInterval(86_400))
        return StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: to),
                                      computed: await reader.unionComputedDailyMetrics(from: from, to: to))
    }
}
