import Foundation
import WhoopStore

/// Where the scores a WHOOP export brought end and the ones calculated here begin, for the thin line on Trends. Both
/// are drawn as one curve, and the two scorings are not the same one, so a step at that day is not the wearer's.
///
/// Read from the source each day is stored under, never from a date of an import: the merge every trend reads
/// (`StoreReader.mergeDaily`, `exploreSeries`) takes an imported value wherever the export has one and lets a
/// calculated one fill the rest, value by value. So a day counts as imported for a score only when the import holds
/// that score, and an export with a gap in Charge still leaves that day's Charge calculated.
///
/// Nothing is stored. Analysis migration required: no.
public enum ImportedHistoryEnd {
    /// The scores of the Trends card, by the names its series carry.
    public enum Score: String, CaseIterable, Sendable { case recovery, strain, rest }

    /// The first calculated day after the last imported one, nil when there is no line to draw:
    /// - nothing imported, or nothing calculated after it (the line would have nothing on one side);
    /// - the days up to there are not mostly the import's own, as with a few imported days in the middle of a
    ///   calculated history. A line would then claim the left side for WHOOP. "Mostly" is half of the days, an
    ///   assumption, not a measured figure.
    public static func firstCalculatedDay(imported: Set<String>, calculated: Set<String>) -> String? {
        guard let last = imported.max() else { return nil }
        let own = calculated.subtracting(imported)
        guard let next = own.filter({ $0 > last }).min() else { return nil }
        return own.filter { $0 < last }.count < imported.count ? next : nil
    }

    /// The first calculated day of each score that has one, through `to`.
    public static func read(reader: StoreReader, to: String) async -> [Score: String] {
        let from = "2000-01-01"
        // A provider other than WHOOP can be the active device; its days sit in the same layer as the export's and
        // win over them, so the left side of a line would not be WHOOP's. No line then.
        let whoop = Set(reader.registeredWhoopIds + [MetricResolver.whoopSource])
        var importedDays: [DailyMetric] = [], importedRest: [MetricPoint] = []
        for id in reader.importedReadIds {
            let days = (try? await reader.store.dailyMetrics(deviceId: id, from: from, to: to)) ?? []
            let rest = (try? await reader.store.metricSeries(deviceId: id, key: "sleep_performance", from: from, to: to)) ?? []
            guard whoop.contains(id) || (days.isEmpty && rest.isEmpty) else { return [:] }
            importedDays += days
            importedRest += rest
        }
        guard !importedDays.isEmpty || !importedRest.isEmpty else { return [:] }
        let calculatedDays = await reader.unionComputedDailyMetrics(from: from, to: to)
        var calculatedRest: Set<String> = []
        for id in reader.computedReadIds {
            for p in (try? await reader.store.metricSeries(deviceId: id, key: "sleep_performance", from: from, to: to)) ?? [] {
                calculatedRest.insert(p.day)
            }
        }
        func days(_ rows: [DailyMetric], _ value: (DailyMetric) -> Double?) -> Set<String> {
            Set(rows.filter { value($0) != nil }.map(\.day))
        }
        var out: [Score: String] = [:]
        out[.recovery] = firstCalculatedDay(imported: days(importedDays, \.recovery), calculated: days(calculatedDays, \.recovery))
        out[.strain] = firstCalculatedDay(imported: days(importedDays, \.strain), calculated: days(calculatedDays, \.strain))
        out[.rest] = firstCalculatedDay(imported: Set(importedRest.map(\.day)), calculated: calculatedRest)
        return out
    }

    /// The day to draw the line at in a chart that shows `firstShown` to `lastShown`: only where both sides show.
    public static func line(at day: String?, firstShown: String?, lastShown: String?) -> String? {
        guard let day, let firstShown, let lastShown, day > firstShown, day <= lastShown else { return nil }
        return day
    }
}
