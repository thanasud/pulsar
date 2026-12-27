import Foundation
import StrandCore
import WhoopStore

// The app's door into the core's `TodaySnapshot`: one clock, one read of the Rest series, the repository's days,
// imports and stored Rest traits. Forge Today, the home screen widget and the watch build their rings from this.

extension TodaySnapshot {
    /// The stored `sleep_performance` window Today's Rest carries from while its night is fresh.
    static let restSeriesDays = 30

    /// Reads the Rest series and builds the snapshot for `now`.
    @MainActor
    static func read(repo: Repository, now: Date) async -> TodaySnapshot {
        let series = await repo.exploreSeries(key: "sleep_performance", source: Repository.whoopSource,
                                              days: restSeriesDays)
        return make(repo: repo, now: now, restSeries: series)
    }

    /// The snapshot for `now` over a Rest series the caller already read.
    @MainActor
    static func make(repo: Repository, now: Date, restSeries: [(day: String, value: Double)]) -> TodaySnapshot {
        let key = Repository.logicalDayKey(now)
        return TodaySnapshot(days: repo.days, logicalKey: key, localKey: Repository.localDayKey(now),
                             importedRest: repo.importedSleep[key]?.performancePct, restTraits: repo.restTraits,
                             restSeries: restSeries)
    }

    /// Today's Charge ring with the carried night's caption.
    var chargeDisplay: ChargeDisplay { ChargeDisplay(charge) }
}
