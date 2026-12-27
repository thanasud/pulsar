import Foundation
import StrandAnalytics
import WhoopStore

/// What the strap energy model charged for the workouts that recorded no energy of their own, for every page that
/// shows one (`Repository.strapSessionEnergy` on Apple, `workout.shownEnergy` on Android).
///
/// Analysis migration required: no. Read from stored buckets, nothing written.
public enum StrapSessionEnergy {
    /// Identity of one session for the lookup. The window is part of it: an edited start or end is a different
    /// window, and must not inherit the old one's figure.
    public static func key(_ row: WorkoutRow) -> String { "\(row.source)|\(row.startTs)|\(row.endTs)|\(row.sport)" }

    /// Keyed by `key(_:)`. Sessions it cannot answer for are absent; the page then falls back to the heart-rate and
    /// activity-table estimates.
    ///
    /// Only days whose stored model row is the CURRENT generation are read: a superseded day still holds buckets
    /// priced under the previous inclusion rules, which is the exact disagreement this exists to remove. `maxDays`
    /// bounds the bucket reads for a long list: rows arrive newest first, so it is the oldest sessions that keep
    /// their fallback. `activeFactor` is the active Apple Watch reference's multiplier, 1 without one.
    /// `partWindows` holds, by `key(_:)`, the played parts of a session made of several: the rests between them are
    /// not charged to it.
    public static func kcal(for rows: [WorkoutRow], store: WhoopStore, deviceId: String, activeFactor: Double,
                            maxDays: Int = 120,
                            partWindows: [String: [(start: Int, end: Int)]] = [:]) async -> [String: Double] {
        let candidates = rows.filter { row in
            row.endTs > row.startTs && !(row.energyKcal.map { $0.isFinite && $0 > 0 } ?? false)
        }
        guard let earliest = candidates.map(\.startTs).min(),
              let latest = candidates.map({ $0.endTs - 1 }).max() else { return [:] }
        func dayKey(_ ts: Int) -> String { StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(ts))) }
        let current = Set(((try? await store.whoopDailyEnergy(
            deviceId: deviceId, from: dayKey(earliest), to: dayKey(latest))) ?? [])
            .filter { $0.modelVersion == WhoopDailyEnergyEstimate.modelVersion }
            .map(\.day))
        guard !current.isEmpty else { return [:] }

        var bucketsByDay: [String: [WorkoutEnergyEstimate.StrapBucket]] = [:]
        var result: [String: Double] = [:]
        for row in candidates {
            let days = Array(Set([dayKey(row.startTs), dayKey(row.endTs - 1)])).sorted()
            guard days.allSatisfy(current.contains) else { continue }
            var buckets: [WorkoutEnergyEstimate.StrapBucket] = []
            for day in days {
                if bucketsByDay[day] == nil {
                    guard bucketsByDay.count < maxDays else { break }
                    let stored = (try? await store.whoopEnergyBuckets(deviceId: deviceId, day: day)) ?? []
                    bucketsByDay[day] = stored.map {
                        WorkoutEnergyEstimate.StrapBucket(
                            start: $0.bucketStart, durationSeconds: $0.durationSeconds,
                            basalKcal: $0.basalKcal, activeKcal: $0.activeKcal,
                            context: EnergyContext(rawValue: $0.context))
                    }
                }
                buckets += bucketsByDay[day] ?? []
            }
            let priced = (partWindows[key(row)] ?? [(row.startTs, row.endTs)]).compactMap {
                WorkoutEnergyEstimate.strapWindowKcal(buckets: buckets, startTs: $0.start, endTs: $0.end,
                                                      activeFactor: activeFactor)
            }
            if !priced.isEmpty { result[key(row)] = priced.reduce(0, +) }
        }
        return result
    }
}
