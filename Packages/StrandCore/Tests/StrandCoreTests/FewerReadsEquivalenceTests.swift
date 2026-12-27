import StrandAnalytics
import WhoopStore
import XCTest
@testable import StrandCore

/// The metric and nutrition reads ask the store for less than they did. The former reads are kept here word for
/// word and held against the new ones over varied stores.
final class FewerReadsEquivalenceTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private let strap = "strap-2"
    private func day(_ n: Int) -> String { String(format: "2026-%02d-%02d", n / 28 + 1, n % 28 + 1) }

    private static let keys = ["recovery", "hrv", "rhr", "resting_hr", "strain", "resp_rate", "spo2", "skin_temp",
                               "sleep_total_min", "sleep_efficiency", "sleep_deep_min", "sleep_rem_min", "sleep_light_min",
                               "sleep_performance", "steps", "steps_est", "active_kcal", "vo2max", "stress", "weight"]

    private func filled(_ seed: UInt64) async throws -> WhoopStore {
        var g = Generator(state: seed)
        let store = try await WhoopStore.inMemory()
        let owners = [strap, "my-whoop", strap + "-noop", "my-whoop-noop", "apple-health", "health-connect"]
            + (seed % 2 == 0 ? [WatchParallelScoring.computedId] : [])
        for id in owners {
            var daily: [DailyMetric] = [], series: [MetricPoint] = [], apple: [AppleDaily] = []
            // Each source holds its own stretch, so days fall to every one of them.
            let first = Int.random(in: 0..<30, using: &g), last = first + Int.random(in: 5..<40, using: &g)
            for n in first..<last {
                func maybe(_ v: Double) -> Double? { Int.random(in: 0..<3, using: &g) == 0 ? nil : v + Double(n) }
                if Bool.random(using: &g) {
                    daily.append(DailyMetric(day: day(n), totalSleepMin: maybe(380), efficiency: maybe(0).map { _ in 0.9 },
                                             deepMin: maybe(60), remMin: maybe(80), lightMin: maybe(200), disturbances: 3,
                                             restingHr: 50 + n % 9, avgHrv: maybe(50), recovery: maybe(40), strain: maybe(5),
                                             exerciseCount: 0, spo2Pct: maybe(50), skinTempDevC: maybe(0), respRateBpm: maybe(12),
                                             steps: Bool.random(using: &g) ? 0 : 1000 + n))
                }
                for key in Self.keys + ["resting_hr", "asleep_min", "deep_min", "rem_min", "core_min", "sleep_need_min",
                                        "sleep_consistency"] where Int.random(in: 0..<4, using: &g) == 0 {
                    series.append(MetricPoint(day: day(n), key: key, value: Double(Int.random(in: 0..<500, using: &g))))
                }
                if Bool.random(using: &g) {
                    apple.append(AppleDaily(day: day(n), steps: Int.random(in: 0..<3, using: &g) * 1000, activeKcal: nil,
                                            basalKcal: nil, vo2max: nil, avgHr: nil, maxHr: nil, walkingHr: nil, weightKg: nil))
                }
            }
            _ = try await store.upsertDailyMetrics(daily, deviceId: id)
            _ = try await store.upsertMetricSeries(series, deviceId: id)
            _ = try await store.upsertAppleDaily(apple, deviceId: id)
        }
        for id in ["apple-health", "health-connect", NutritionReads.csvIntakeSource, WhoopStore.foodLogSourceId,
                   NutritionReads.manualIntakeSource] {
            var rows: [MetricPoint] = []
            for n in 0..<50 { for key in NutritionReads.keys where Bool.random(using: &g) {
                rows.append(MetricPoint(day: day(n), key: key, value: Double(Int.random(in: 0..<4, using: &g) * 40)))
            } }
            _ = try await store.upsertMetricSeries(rows, deviceId: id)
        }
        return store
    }

    func testTheResolverAnswersAsItDid() async throws {
        var points = 0, fromEarlierDevice = 0
        for seed in 1...8 as ClosedRange<UInt64> {
            let store = try await filled(seed)
            for (from, to) in [(day(0), day(70)), (day(12), day(25)), (day(20), day(20)), (day(30), "9999-12-31")] {
                for source in ["my-whoop", strap, "apple-health", "health-connect"] {
                    for key in Self.keys {
                        let new = await MetricResolver.resolve(store: store, key: key, preferredSource: source,
                            actualWhoopSource: strap, from: from, to: to, suppressedSleepWakeDays: [day(15)])
                        let old = await Former.resolve(store: store, key: key, preferredSource: source,
                            actualWhoopSource: strap, from: from, to: to, suppressedSleepWakeDays: [day(15)])
                        XCTAssertEqual(new, old, "seed \(seed) \(source) \(key) \(from)")
                        points += new.points.count
                        fromEarlierDevice += new.points.filter { $0.source == WatchParallelScoring.computedId }.count
                    }
                }
            }
        }
        XCTAssertGreaterThan(points, 1000)
        XCTAssertGreaterThan(fromEarlierDevice, 0, "the varied stores must reach the earlier device's days")
    }

    /// `rows` skips the daily read for keys outside `dailyColumnKeys`; the list has to name every key that answers.
    func testTheDailyColumnKeysAreTheKeysThatAnswer() {
        let full = DailyMetric(day: "2026-10-01", totalSleepMin: 400, efficiency: 0.9, deepMin: 60, remMin: 80, lightMin: 200,
                               disturbances: 1, restingHr: 50, avgHrv: 60, recovery: 70, strain: 10, exerciseCount: 1, spo2Pct: 96,
                               skinTempDevC: 0.1, respRateBpm: 14, steps: 900, activeKcalEst: 300, spo2Red: 1, spo2Ir: 1,
                               avgSdnn: 50, energyCoverageSeconds: 9, skinTempC: 33)
        let others = ["steps_est", "active_kcal", "energy_kcal", "vo2max", "stress", "weight", "avg_hr", "max_hr", "in_bed_min",
                      "sleep_need_min", "sleep_consistency", "sleep_debt_min", "bmi", "body_fat", ""]
        for key in MetricResolver.dailyColumnKeys {
            XCTAssertNotNil(MetricResolver.dailyColumn(key: key, day: full, restInputs: .coldStart), key)
        }
        for key in others {
            XCTAssertNil(MetricResolver.dailyColumn(key: key, day: full, restInputs: .coldStart), key)
            XCTAssertFalse(MetricResolver.dailyColumnKeys.contains(key), key)
        }
        // A case added to the switch without the list would go unread: count the switch's own labels.
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/StrandCore/MetricResolver.swift")
        guard let text = try? String(contentsOf: source, encoding: .utf8),
              let start = text.range(of: "public static func dailyColumn("),
              let end = text.range(of: "default:", range: start.upperBound..<text.endIndex) else { return XCTFail("source not found") }
        let labels = text[start.upperBound..<end.lowerBound].split(separator: "\n")
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("case ") }
            .flatMap { line in line.prefix(upTo: line.lastIndex(of: ":") ?? line.endIndex).split(separator: "\"")
                .enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) } }
        XCTAssertEqual(Set(labels), MetricResolver.dailyColumnKeys)
    }

    func testNutritionAnswersAsItDid() async throws {
        var days = 0
        for seed in 21...28 as ClosedRange<UInt64> {
            let store = try await filled(seed)
            for fields in [nil, [NutritionReads.caloriesKey], [NutritionReads.fatKey, NutritionReads.proteinKey], []] as [Set<String>?] {
                for (from, to) in [(day(0), day(60)), (day(7), day(7))] {
                    let names = [day(3): "Yazio"]
                    let new = await NutritionReads.nutritionByDay(store: store, from: from, to: to, healthSourceNames: names, fields: fields)
                    let old = await Former.nutritionByDay(store: store, from: from, to: to, healthSourceNames: names, fields: fields)
                    XCTAssertEqual(new, old, "seed \(seed) \(fields ?? [])")
                    days += new.count
                }
            }
        }
        XCTAssertGreaterThan(days, 300)
    }
}

/// The reads as they were before 2026-12-22, one query per source and key.
private enum Former {
    static func resolve(store: WhoopStore, key: String, preferredSource: String, actualWhoopSource: String, from: String,
                        to: String, suppressedSleepWakeDays: Set<String>) async -> MetricSeriesResolution {
        let candidates = MetricResolver.sourceCandidates(forKey: key, preferredSource: preferredSource,
                                                         actualWhoopSource: actualWhoopSource)
        var byDay: [String: ResolvedMetricPoint] = [:]
        for candidate in candidates {
            for row in await rows(store: store, candidate: candidate, from: from, to: to) where byDay[row.day] == nil {
                byDay[row.day] = ResolvedMetricPoint(day: row.day, value: row.value, source: candidate.source, sourceKey: candidate.key)
            }
        }
        var resolvedCandidates = candidates
        if preferredSource == MetricResolver.whoopSource || preferredSource == actualWhoopSource {
            let strapDays = await MetricResolver.strapDays(store: store, actualWhoopSource: actualWhoopSource, from: from, to: to)
            for source in MetricResolver.deviceFallbackSources {
                let candidate = MetricSourceCandidate(source: source, key: key)
                let rows = await rows(store: store, candidate: candidate, from: from, to: to)
                guard !rows.isEmpty else { continue }
                resolvedCandidates.append(candidate)
                for row in rows where byDay[row.day] == nil && !strapDays.contains(row.day) {
                    byDay[row.day] = ResolvedMetricPoint(day: row.day, value: row.value, source: candidate.source, sourceKey: candidate.key)
                }
            }
        }
        let suppressed = MetricResolver.isSleepDayMetricKey(key) ? suppressedSleepWakeDays : Set<String>()
        let points = byDay.values.filter { !suppressed.contains($0.day) }.sorted { $0.day < $1.day }
        return MetricSeriesResolution(requestedSource: preferredSource, candidates: resolvedCandidates, points: points)
    }

    static func rows(store: WhoopStore, candidate: MetricSourceCandidate, from: String, to: String) async -> [(day: String, value: Double)] {
        let metricRows = (try? await store.metricSeries(deviceId: candidate.source, key: candidate.key, from: from, to: to)) ?? []
        var byDay = Dictionary(metricRows.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        if let dailyRows = try? await store.dailyMetrics(deviceId: candidate.source, from: from, to: MetricResolver.dayAfter(to)) {
            let traits = candidate.key == "sleep_performance"
                ? await RestTraitLookup.read(store: store, deviceIds: [candidate.source], from: from, to: MetricResolver.dayAfter(to))
                : RestTraitLookup.empty
            for row in dailyRows where byDay[row.day] == nil {
                if let value = MetricResolver.dailyColumn(key: candidate.key, day: row, restInputs: traits.inputs(forDay: row.day)) {
                    byDay[row.day] = value
                }
            }
        }
        return byDay.keys.sorted().compactMap { day in byDay[day].map { (day, $0) } }
    }

    static func nutritionByDay(store: WhoopStore, from: String, to: String, healthSourceNames: [String: String],
                               fields: Set<String>?) async -> [String: NutritionDay] {
        let sources: [(id: String, source: NutritionDay.Source)] = [
            (MetricResolver.appleHealthSource, .appleHealth), (MetricResolver.healthConnectSource, .healthConnect),
            (NutritionReads.csvIntakeSource, .csv), (WhoopStore.foodLogSourceId, .foodLog), (NutritionReads.manualIntakeSource, .manual),
        ]
        let wanted = [NutritionReads.caloriesKey, NutritionReads.proteinKey, NutritionReads.carbsKey, NutritionReads.fatKey]
            .filter { fields?.contains($0) ?? true }
        var byDay: [String: NutritionDay] = [:]
        for candidate in sources {
            let markerDays = candidate.source != .manual ? Set<String>()
                : Set(((try? await store.metricSeries(deviceId: candidate.id, key: NutritionReads.loggedKey, from: from, to: to)) ?? []).map(\.day))
            for key in wanted {
                let rows = (try? await store.metricSeries(deviceId: candidate.id, key: key, from: from, to: to)) ?? []
                for row in rows where row.value > 0 || candidate.source == .foodLog
                    || (candidate.source == .manual && markerDays.contains(row.day)) {
                    var entry = byDay[row.day] ?? NutritionDay(day: row.day, calories: nil, proteinG: nil, carbsG: nil, fatG: nil,
                        caloriesSource: nil, macrosSource: nil, healthSourceName: healthSourceNames[row.day], isConfirmedNoIntake: false)
                    switch key {
                    case NutritionReads.caloriesKey:
                        entry.calories = row.value
                        entry.caloriesSource = candidate.source
                        entry.isConfirmedNoIntake = candidate.source == .manual && row.value == 0
                    case NutritionReads.proteinKey: entry.proteinG = row.value; entry.macrosSource = candidate.source
                    case NutritionReads.carbsKey: entry.carbsG = row.value; entry.macrosSource = candidate.source
                    default: entry.fatG = row.value; entry.macrosSource = candidate.source
                    }
                    byDay[row.day] = entry
                }
            }
        }
        return byDay
    }
}
