import Foundation
import StrandAnalytics
import WhoopStore

/// "Like on Tuesday: cycling?" (plan 2026-12-12, package 4, idea 5.2): a detected activity takes the kind of the
/// wearer's own most similar confirmed suggestions ("other" never, it names nothing), by length, heart rate and time of day (`SimilarDays`). It learns with
/// every confirmation and trains nothing. Advisory only: it orders the answers a suggestion offers and never saves
/// anything by itself. Analysis migration required: no (read when suggestions resolve, nothing stored).
public enum ActivityLikeBefore {
    public struct Hint: Equatable, Sendable {
        public let kind: ActivityDetectionScore.Kind
        /// Start of the closest confirmed session of that kind, for "like on Tuesday".
        public let exampleStart: Int
        /// How many of the good neighbours had that kind, out of how many.
        public let agreeing: Int
        public let neighbours: Int
    }

    static let dimensions: [SimilarDays.Dimension] = [
        .init("minutes"), .init("bpm", weight: 1.5), .init("startMinute", weight: 0.75, period: 1440),
    ]
    /// Confirmed sessions needed before any hint, the neighbours asked and how many must agree.
    public static let minimumExamples = 5
    public static let neighbourCount = 5
    public static let minimumAgreeing = 3
    /// How far back confirmed sessions are read.
    public static let historyDays = 180

    /// The suggestions the wearer confirmed, as rows: the same kind of span the hint is for. Checked on the owner's
    /// data (2026-12-12): learning from these named 74 of 75 confirmed spans right, while learning from every workout
    /// (imports, hand-logged sessions, many filed as "other") named fewer than half right. Never what a detector saved
    /// by itself.
    static func examples(_ workouts: [WorkoutRow], calendar: Calendar) -> [(row: SimilarDays.Row, kind: ActivityDetectionScore.Kind, start: Int)] {
        workouts.compactMap { w in
            guard w.endTs > w.startTs, WorkoutSource.classify(w.source) == .confirmed else { return nil }
            return (row(start: w.startTs, end: w.endTs, avgBpm: w.avgHr, key: "\(w.startTs)", calendar: calendar),
                    ActivityDetectionScore.Kind.of(sport: w.sport), w.startTs)
        }
    }

    static func row(start: Int, end: Int, avgBpm: Int?, key: String, calendar: Calendar) -> SimilarDays.Row {
        let date = Date(timeIntervalSince1970: TimeInterval(start))
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        return SimilarDays.Row(key: key, values: [Double(end - start) / 60, avgBpm.map(Double.init), minute])
    }

    /// The learned page's line for this (`LearnedAboutYou`): "Not true" or "Forget" on it drops the sessions confirmed
    /// so far from the hints, and sessions started after that teach again (forge rounds 2026-12-17, item 4).
    public static let learnedLineId = "activity.confirmed"

    /// `history` without what a learned mark discarded.
    public static func trusted(_ history: [WorkoutRow], preferences: [String: String]) -> [WorkoutRow] {
        guard let cut = LearnedAboutYou.cut(learnedLineId, marks: LearnedAboutYou.marks(preferences),
                                            times: LearnedAboutYou.markTimes(preferences)) else { return history }
        return history.filter { $0.startTs > cut }
    }

    /// The hint for a span, or nil when too few confirmed sessions exist, too few of them are close or they disagree.
    public static func hint(start: Int, end: Int, avgBpm: Int?, history: [WorkoutRow],
                            calendar: Calendar = .current) -> Hint? {
        let examples = examples(history.filter { $0.startTs < start }, calendar: calendar)
        guard examples.count >= minimumExamples else { return nil }
        let rows = examples.map(\.row)
        let target = row(start: start, end: end, avgBpm: avgBpm, key: "target", calendar: calendar)
        let found = SimilarDays.neighbors(of: target, in: rows, dimensions: dimensions,
                                          spreads: SimilarDays.spreads(rows, dimensions: dimensions),
                                          limit: neighbourCount, minimumShared: 2)
            .filter { $0.distance <= SimilarDays.goodDistance }
        guard found.count >= minimumAgreeing else { return nil }
        let byKey = Dictionary(examples.map { ($0.row.key, $0) }, uniquingKeysWith: { a, _ in a })
        let kinds = found.compactMap { byKey[$0.key]?.kind }
        let tally = Dictionary(kinds.map { ($0, 1) }, uniquingKeysWith: +)
        guard let best = tally.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key.rawValue > $1.key.rawValue }),
              best.key != .other, best.value >= minimumAgreeing, best.value * 2 > found.count,
              let example = found.first(where: { byKey[$0.key]?.kind == best.key }).flatMap({ byKey[$0.key] }) else {
            return nil
        }
        return Hint(kind: best.key, exampleStart: example.start, agreeing: best.value, neighbours: found.count)
    }
}
