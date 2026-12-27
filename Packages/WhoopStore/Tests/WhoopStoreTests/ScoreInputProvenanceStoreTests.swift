import XCTest
@testable import WhoopStore

final class ScoreInputProvenanceStoreTests: XCTestCase {
    func testMigrationCreatesMetricLevelTableAndIndex() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        let primaryKey = try await store.primaryKeyColumns("scoreInputProvenance")
        let indexes = try await store.indexNamesForTest(table: "scoreInputProvenance")
        XCTAssertTrue(tables.contains("scoreInputProvenance"))
        XCTAssertEqual(primaryKey, ["deviceId", "day", "key"])
        XCTAssertTrue(indexes.contains("idx_scoreInputProvenance_source"))
    }

    func testComputedScoresAndProvenancePersistTogether() async throws {
        let store = try await WhoopStore.inMemory()
        let daily = makeDaily(day: "2026-07-24", recovery: 71, strain: 42)
        let rest = MetricPoint(day: daily.day, key: "sleep_performance", value: 83)
        let provenance = [
            ScoreInputProvenanceRow(day: daily.day, key: "recovery", sourceId: "polar-1"),
            ScoreInputProvenanceRow(day: daily.day, key: "strain", sourceId: "polar-1"),
            ScoreInputProvenanceRow(day: daily.day, key: "sleep_performance", sourceId: "polar-1"),
        ]

        try await store.persistComputedScores(
            dailyMetrics: [daily],
            metricPoints: [rest],
            provenance: provenance,
            deviceId: "my-whoop-noop",
            from: daily.day,
            to: daily.day
        )

        let storedDaily = try await store.dailyMetrics(
            deviceId: "my-whoop-noop", from: daily.day, to: daily.day
        )
        let source = try await store.scoreInputSource(
            deviceId: "my-whoop-noop", day: daily.day, key: "recovery"
        )
        XCTAssertEqual(storedDaily.first?.recovery, 71)
        XCTAssertEqual(source, "polar-1")
    }

    /// One pass over three days: one derived, one reused, one it could not read. The derived day's old labels go; the
    /// reused day keeps a label only while its point is there, and never an old daily one; the unread day keeps all.
    func testEachKindOfDayKeepsTheLabelsItShould() async throws {
        let store = try await WhoopStore.inMemory()
        let id = "my-whoop-noop", derived = "2026-07-22", reused = "2026-07-23", unread = "2026-07-24"
        let days = [derived, reused, unread]
        let old = days.flatMap { day in
            ["active_min_light", "gone", "strain", "recovery"].map { ScoreInputProvenanceRow(day: day, key: $0, sourceId: "old") }
        }
        try await store.persistComputedScores(
            dailyMetrics: days.map { makeDaily(day: $0, recovery: 71, strain: 42) },
            metricPoints: days.map { MetricPoint(day: $0, key: "active_min_light", value: 12) },
            provenance: old, deviceId: id, from: derived, to: unread)
        try await store.persistComputedScores(
            dailyMetrics: [makeDaily(day: derived, recovery: nil, strain: 40), makeDaily(day: reused, recovery: nil, strain: 42)],
            metricPoints: [], provenance: [derived, reused].map { .init(day: $0, key: "strain", sourceId: "new") },
            deviceId: id, from: derived, to: unread, preservingDays: [unread], reusedDays: [reused])
        let expected: [String: [String: String]] = [
            derived: ["strain": "new"],
            reused: ["strain": "new", "active_min_light": "old"],
            unread: ["strain": "old", "active_min_light": "old", "gone": "old", "recovery": "old"],
        ]
        for day in days {
            for key in ["active_min_light", "gone", "strain", "recovery"] {
                let source = try await store.scoreInputSource(deviceId: id, day: day, key: key)
                XCTAssertEqual(source, expected[day]?[key], "\(day) \(key)")
            }
        }
    }

    func testSeriesProvenanceReadsEveryDayOfOneKeyAtOnce() async throws {
        let store = try await WhoopStore.inMemory()
        let days = [makeDaily(day: "2026-07-24", recovery: 71, strain: 42),
                    makeDaily(day: "2026-07-25", recovery: 60, strain: 30)]
        try await store.persistComputedScores(
            dailyMetrics: days,
            metricPoints: [],
            provenance: [
                ScoreInputProvenanceRow(day: "2026-07-24", key: "recovery", sourceId: "apple-watch"),
                ScoreInputProvenanceRow(day: "2026-07-25", key: "recovery", sourceId: "my-whoop"),
                ScoreInputProvenanceRow(day: "2026-07-25", key: "strain", sourceId: "apple-watch"),
            ],
            deviceId: "my-whoop-noop",
            from: "2026-07-24",
            to: "2026-07-25"
        )

        let recovery = try await store.scoreInputSources(deviceId: "my-whoop-noop", key: "recovery")
        XCTAssertEqual(recovery, ["2026-07-24": "apple-watch", "2026-07-25": "my-whoop"])
        let strain = try await store.scoreInputSources(deviceId: "my-whoop-noop", key: "strain")
        XCTAssertEqual(strain, ["2026-07-25": "apple-watch"])

        // The range answers for each of its days what the question for that day answers.
        for (from, to) in [("2026-07-24", "2026-07-24"), ("2026-07-25", "2026-08-01"), ("2026-07-01", "2026-08-01")] {
            for key in ["recovery", "strain", "vo2max_est"] {
                var each: [String: String] = [:]
                for day in ["2026-07-23", "2026-07-24", "2026-07-25"] where day >= from && day <= to {
                    each[day] = try await store.scoreInputSource(deviceId: "my-whoop-noop", day: day, key: key)
                }
                let ranged = try await store.scoreInputSources(deviceId: "my-whoop-noop", key: key, from: from, to: to)
                XCTAssertEqual(ranged, each)
            }
        }
    }

    func testReplacingWindowRemovesProvenanceForMissingMetric() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-07-24"
        try await store.persistComputedScores(
            dailyMetrics: [makeDaily(day: day, recovery: 71, strain: 42)],
            metricPoints: [],
            provenance: [
                .init(day: day, key: "recovery", sourceId: "polar-1"),
                .init(day: day, key: "strain", sourceId: "polar-1"),
            ],
            deviceId: "my-whoop-noop",
            from: day,
            to: day
        )
        try await store.persistComputedScores(
            dailyMetrics: [makeDaily(day: day, recovery: 72, strain: nil)],
            metricPoints: [],
            provenance: [.init(day: day, key: "recovery", sourceId: "oura-api")],
            deviceId: "my-whoop-noop",
            from: day,
            to: day
        )

        let recoverySource = try await store.scoreInputSource(
            deviceId: "my-whoop-noop", day: day, key: "recovery"
        )
        let strainSource = try await store.scoreInputSource(
            deviceId: "my-whoop-noop", day: day, key: "strain"
        )
        XCTAssertEqual(recoverySource, "oura-api")
        XCTAssertNil(strainSource)
    }

    func testEmptyPassDoesNotWipeExistingWindow() async throws {
        // #1196: a scoring pass that produced NO daily rows must not destructively rewrite the window.
        // Before the guard, an empty pass still ran the provenance wide-delete and blanked the window's
        // attribution; the guard makes an empty pass a no-op so recovery/strain/streak history survives a
        // transient/degenerate empty pass (the "0 days / lost streak" flicker during an offload storm).
        let store = try await WhoopStore.inMemory()
        let day = "2026-07-24"
        try await store.persistComputedScores(
            dailyMetrics: [makeDaily(day: day, recovery: 71, strain: 42)],
            metricPoints: [],
            provenance: [.init(day: day, key: "recovery", sourceId: "polar-1")],
            deviceId: "my-whoop-noop", from: day, to: day
        )
        // An EMPTY pass over the same window must leave the stored row + provenance untouched.
        try await store.persistComputedScores(
            dailyMetrics: [],
            metricPoints: [],
            provenance: [],
            deviceId: "my-whoop-noop", from: day, to: day
        )
        let storedDaily = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: day, to: day)
        let source = try await store.scoreInputSource(deviceId: "my-whoop-noop", day: day, key: "recovery")
        XCTAssertEqual(storedDaily.first?.recovery, 71)   // window not wiped
        XCTAssertEqual(source, "polar-1")                 // provenance not wiped
    }

    func testVo2MaxValueAndEstimatorPersistTogetherAndSurviveDailyRescore() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-07-25"
        try await store.persistMetricSeriesWithProvenance(
            points: [MetricPoint(day: day, key: "vo2max_est", value: 48)],
            provenance: [ScoreInputProvenanceRow(day: day, key: "vo2max_est", sourceId: "nes")],
            deviceId: "my-whoop-noop"
        )

        // A normal daily-score replacement spans this Saturday but does not own weekly VO₂max metadata.
        try await store.persistComputedScores(
            dailyMetrics: [makeDaily(day: day, recovery: 71, strain: 42)],
            metricPoints: [],
            provenance: [.init(day: day, key: "recovery", sourceId: "my-whoop")],
            deviceId: "my-whoop-noop",
            from: day,
            to: day
        )

        let points = try await store.metricSeries(
            deviceId: "my-whoop-noop", key: "vo2max_est", from: day, to: day)
        let estimator = try await store.scoreInputSource(
            deviceId: "my-whoop-noop", day: day, key: "vo2max_est")
        XCTAssertEqual(points.first?.value, 48)
        XCTAssertEqual(estimator, Vo2MaxEstimator.nes.rawValue)
    }

    func testMarkerRewriteSpansComputedOwnerNamespaces() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-07-24"
        _ = try await store.upsertMetricSeries([.init(day: day, key: "day_cycle_onset_ts", value: 1)],
                                               deviceId: "old-noop")
        try await store.persistComputedScores(
            dailyMetrics: [makeDaily(day: day, recovery: nil, strain: nil)], metricPoints: [], provenance: [],
            deviceId: "active-noop", from: day, to: day,
            replaceMetricKeys: ["day_cycle_onset_ts"],
            additionalMetricPoints: [.init(deviceId: "old-noop",
                point: .init(day: day, key: "day_cycle_onset_ts", value: 2))],
            replaceMetricSourceIds: ["old-noop"])
        let old = try await store.metricSeries(deviceId: "old-noop", key: "day_cycle_onset_ts",
                                               from: day, to: day)
        XCTAssertEqual(old.map(\.value), [2])
    }

    func testReusedDayKeepsOnlyUntouchedSeriesSources() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-07-24", device = "strap-noop"
        let daily = makeDaily(day: day, recovery: 71, strain: 42)
        let retained = MetricPoint(day: day, key: "rhr_primary_session", value: 55)
        let rest = MetricPoint(day: day, key: "sleep_performance", value: 80)
        let unknown = MetricPoint(day: day, key: "rhr_effort", value: 52)
        let keys = ["recovery", "strain", retained.key, rest.key, unknown.key]
        try await store.persistComputedScores(
            dailyMetrics: [daily], metricPoints: [retained, rest, unknown],
            provenance: keys.map { .init(day: day, key: $0, sourceId: "old") },
            deviceId: device, from: day, to: day)
        try await store.persistComputedScores(
            dailyMetrics: [makeDaily(day: day, recovery: nil, strain: 42)],
            metricPoints: [.init(day: day, key: rest.key, value: 82), unknown],
            provenance: ["strain", rest.key].map { .init(day: day, key: $0, sourceId: "new") },
            deviceId: device, from: day, to: day, reusedDays: [day])
        var sources: [String: String] = [:]
        for key in keys {
            sources[key] = try await store.scoreInputSource(deviceId: device, day: day, key: key)
        }
        XCTAssertEqual(sources, [retained.key: "old", rest.key: "new", "strain": "new"])
    }

    private func makeDaily(day: String, recovery: Double?, strain: Double?) -> DailyMetric {
        DailyMetric(
            day: day,
            totalSleepMin: nil,
            efficiency: nil,
            deepMin: nil,
            remMin: nil,
            lightMin: nil,
            disturbances: nil,
            restingHr: nil,
            avgHrv: nil,
            recovery: recovery,
            strain: strain,
            exerciseCount: nil
        )
    }
}
