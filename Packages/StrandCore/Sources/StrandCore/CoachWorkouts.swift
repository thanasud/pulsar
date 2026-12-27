import Foundation
import WhoopStore

/// The workouts the coach may see. Strava's API agreement bars its data from AI models, so nothing that came from
/// Strava goes to the coach's provider (owner decision G8). The rule is in the type: the coach's reader
/// (`CoachDataReading.coachWorkouts`) answers this and there is no way to make one except through the filter.
///
/// What counts as Strava's: a row filed under a source named after it, and an Apple Health workout Strava's app wrote
/// (Health names the writer, `workoutSourceMetadata.sourceBundleId`). When the writers cannot be read, no Apple Health
/// workout passes. A Health Connect workout passes only with a known writer that is not Strava: rows from before
/// 2026-12-22 name none until the next import, which reads the whole import window again and fills it in. They stay in
/// the app the whole time; only the coach does not see them.
///
/// Analysis migration required: no. Nothing stored changes.
public struct CoachWorkouts: Equatable, Sendable {
    public let rows: [WorkoutRow]
    /// How many were held back, for a line in the log; never which.
    public let withheld: Int

    private init(rows: [WorkoutRow], withheld: Int) { self.rows = rows; self.withheld = withheld }

    /// `writers` are the metadata rows of the same span, nil when they could not be read.
    public init(_ all: [WorkoutRow], writers: [WorkoutSourceMetadataRow]?) {
        var fromStrava: Set<String> = [], named: Set<String> = []
        for w in writers ?? [] {
            if Self.isStrava(w.sourceBundleId) || Self.isStrava(w.source) { fromStrava.insert(Self.key(w.startTs, w.sport)) }
            if w.source == WorkoutSource.healthConnectSource, w.sourceBundleId?.isEmpty == false {
                named.insert(Self.key(w.startTs, w.sport))
            }
        }
        let kept = all.filter { row in
            if Self.isStrava(row.source) { return false }
            if row.source.lowercased() == WorkoutSource.healthConnectSource {
                let key = Self.key(row.startTs, row.sport)
                return named.contains(key) && !fromStrava.contains(key)
            }
            guard WorkoutSource.classify(row.source) == .apple else { return true }
            return writers != nil && !fromStrava.contains(Self.key(row.startTs, row.sport))
        }
        self.init(rows: kept, withheld: all.count - kept.count)
    }

    /// Reads who wrote the Apple Health and Health Connect workouts among `all`, then filters.
    public static func read(_ all: [WorkoutRow], store: WhoopStore?) async -> CoachWorkouts {
        let apple = all.filter {
            WorkoutSource.classify($0.source) == .apple || $0.source.lowercased() == WorkoutSource.healthConnectSource
        }.map(\.startTs)
        guard let first = apple.min(), let last = apple.max() else { return CoachWorkouts(all, writers: []) }
        return CoachWorkouts(all, writers: try? await store?.workoutSourceMetadata(from: first, to: last))
    }

    static func isStrava(_ source: String?) -> Bool {
        guard let source else { return false }
        return source.lowercased().split { !$0.isLetter && !$0.isNumber }.contains("strava")
    }

    private static func key(_ startTs: Int, _ sport: String) -> String { "\(startTs)|\(sport)" }
}
