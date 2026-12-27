@testable import StrandCore
import WhoopStore
import XCTest

/// How the Today hero names the provider of a score, on both platforms (`ScoreProvenance.label`).
final class ScoreProvenanceTests: XCTestCase {
    func testAProviderIsNamedByItsStableIdOrItsBrand() {
        XCTAssertEqual(ScoreProvenance.label(sourceId: "apple-health", brand: nil), .name("Apple Watch"))
        XCTAssertEqual(ScoreProvenance.label(sourceId: "oura-api", brand: nil), .name("Oura"))
        XCTAssertEqual(ScoreProvenance.label(sourceId: "my-whoop", brand: nil), .name("WHOOP"))
        XCTAssertEqual(ScoreProvenance.label(sourceId: "whoop-AB12", brand: "whoop"), .name("WHOOP"),
                       "the registry brand wins, spelled as the product spells it")
        XCTAssertEqual(ScoreProvenance.label(sourceId: "polar-1", brand: "Polar"), .name("Polar"))
    }

    func testTheWordsEachPlatformTranslatesStayTokens() {
        XCTAssertEqual(ScoreProvenance.label(sourceId: "activity-file", brand: nil), .workoutFiles)
    }

    func testAnUnknownIdStaysVisibleRatherThanClaimingWhoop() {
        XCTAssertEqual(ScoreProvenance.label(sourceId: "something-new", brand: nil), .name("something-new"))
    }

    /// A watch's own rows and the scores computed from them name the watch, in the hero and in row lists,
    /// and nothing else is claimed as one (NOOP without a strap).
    func testAWatchAndItsComputedScoresAreNamedByTheWatch() {
        for id in ["apple-watch", "apple-watch-noop"] {
            XCTAssertEqual(ScoreProvenance.healthPlatformName(sourceId: id), "Apple Watch")
            XCTAssertEqual(ScoreProvenance.label(sourceId: id, brand: nil), .name("Apple Watch"))
        }
        for id in ["health-connect-watch", "health-connect-watch-noop"] {
            XCTAssertEqual(ScoreProvenance.healthPlatformName(sourceId: id), "Health Connect")
            XCTAssertEqual(ScoreProvenance.label(sourceId: id, brand: nil), .name("Health Connect"))
        }
        for id in ["my-whoop", "my-whoop-noop", "apple-health", "oura-import"] {
            XCTAssertNil(ScoreProvenance.healthPlatformName(sourceId: id))
        }
    }

    /// The readings table (Explorer on iOS, the vital detail on Android) names a computed day by the watch its
    /// inputs came from, and keeps every other day's own source.
    func testTheReadingsTableNamesAComputedWatchDayByTheWatch() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.persistMetricSeriesWithProvenance(
            points: [MetricPoint(day: "2026-12-01", key: "recovery", value: 70),
                     MetricPoint(day: "2026-12-02", key: "recovery", value: 64)],
            provenance: [ScoreInputProvenanceRow(day: "2026-12-01", key: "recovery", sourceId: "my-whoop"),
                         ScoreInputProvenanceRow(day: "2026-12-02", key: "recovery",
                                                 sourceId: HealthPlatformDevice.healthConnectWatch),
                         ScoreInputProvenanceRow(day: "2026-12-03", key: "strain",
                                                 sourceId: HealthPlatformDevice.healthConnectWatch)],
            deviceId: "my-whoop-noop")
        let points: [(day: String, source: String)] = [
            ("2026-11-30", "my-whoop"),          // imported strap day
            ("2026-12-01", "my-whoop-noop"),     // computed from the strap
            ("2026-12-02", "my-whoop-noop"),     // computed from the watch
            ("2026-12-02", "apple-health"),      // a second point for the same day: the first one counts
            ("2026-12-03", "my-whoop-noop"),     // provenance stored for another key only
            ("2026-12-04", "my-whoop-noop"),     // no provenance at all (older than its storage)
        ]
        let shown = await ScoreProvenance.readingsSources(points: points, metricKey: "recovery", store: store)
        XCTAssertEqual(shown, ["2026-11-30": "my-whoop", "2026-12-01": "my-whoop-noop",
                               "2026-12-02": HealthPlatformDevice.healthConnectWatch,
                               "2026-12-03": "my-whoop-noop", "2026-12-04": "my-whoop-noop"])
        XCTAssertEqual(ScoreProvenance.healthPlatformName(sourceId: shown["2026-12-02"] ?? ""), "Health Connect")
    }
}
