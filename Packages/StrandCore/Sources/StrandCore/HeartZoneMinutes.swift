import Foundation

/// Minutes in the heart-rate zones per day, for the tiles, the measure's page and the coach.
///
/// Only a WHOOP export ever wrote `hr_zones13_min`, `hr_zones45_min` and `hr_zones_all_min`, so a wearer
/// without one read "No data yet" for good, and one with an import read it for every day after it. NOOP counts
/// the same minutes itself from every logged activity (`DailyAnalysis.healthspanZone13Key` and `…45Key`, the
/// figures behind AgeLess), so a day the import does not cover takes those. The import keeps its own days.
public enum HeartZoneMinutes {
    /// The daily series NOOP counts itself whose sum answers `key`; empty for every other measure.
    public static func countedKeys(for key: String) -> [String] {
        switch key {
        case "hr_zones13_min": return [DailyAnalysis.healthspanZone13Key]
        case "hr_zones45_min": return [DailyAnalysis.healthspanZone45Key]
        case "hr_zones_all_min": return [DailyAnalysis.healthspanZone13Key, DailyAnalysis.healthspanZone45Key]
        default: return []
        }
    }
}

extension StoreReader {
    /// The minutes NOOP counted per day for a zone measure, the active strap's figure over the canonical one's.
    /// Empty for a measure that is not a zone measure.
    func countedZoneMinutes(for key: String, from: String, to: String) async -> [String: Double] {
        var total: [String: Double] = [:]
        for counted in HeartZoneMinutes.countedKeys(for: key) {
            var byDay: [String: Double] = [:]
            for id in computedReadIds.reversed() {
                for p in (try? await store.metricSeries(deviceId: id, key: counted, from: from, to: to)) ?? [] {
                    byDay[p.day] = p.value
                }
            }
            total.merge(byDay, uniquingKeysWith: +)
        }
        return total
    }
}
