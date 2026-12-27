import XCTest
import StrandImport
import WhoopStore
@testable import Strand

@MainActor
final class ReportReadingsTests: XCTestCase {
    private func setUpRepo() async throws -> (Repository, WhoopStore) {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "test-report-readings")
        repo.setStoreForTesting(store)
        return (repo, store)
    }

    func testWeightGoesToWeighInsNotMarkersAndIsIdempotent() async throws {
        let (repo, store) = try await setUpRepo()
        let day = "2025-03-25"
        let candidates = [
            LabReportTextCandidate(markerKey: WhoopStore.bodyWeightMetricKey, category: .bodyMeasurement, value: 70.0, unit: "kg"),
            LabReportTextCandidate(markerKey: "lean_mass", category: .bodyMeasurement, value: 50.0, unit: "kg"),
            LabReportTextCandidate(markerKey: "body_fat", category: .bodyMeasurement, value: 28.6, unit: "%"),
        ]

        let first = await repo.saveReportReadings(candidates, day: day)
        XCTAssertEqual(first, .saved(count: 3))

        let weightsAfterFirst = try await store.bodyWeights(deviceId: WhoopStore.noopWeightSourceId)
        XCTAssertEqual(weightsAfterFirst.count, 1)
        XCTAssertEqual(weightsAfterFirst.first?.weightKg, 70.0)
        XCTAssertEqual(weightsAfterFirst.first?.day, day)

        let weightMarkers = try await store.labMarkers(deviceId: repo.deviceId, markerKey: WhoopStore.bodyWeightMetricKey)
        XCTAssertTrue(weightMarkers.isEmpty)

        let leanMarkersFirst = try await store.labMarkers(deviceId: repo.deviceId, markerKey: "lean_mass")
        XCTAssertEqual(leanMarkersFirst.count, 1)
        XCTAssertEqual(leanMarkersFirst.first?.value, 50.0)

        let second = await repo.saveReportReadings(candidates, day: day)
        XCTAssertEqual(second, .saved(count: 3))

        let weightsAfterSecond = try await store.bodyWeights(deviceId: WhoopStore.noopWeightSourceId)
        XCTAssertEqual(weightsAfterSecond.count, 1)

        let leanMarkersSecond = try await store.labMarkers(deviceId: repo.deviceId, markerKey: "lean_mass")
        XCTAssertEqual(leanMarkersSecond.count, 1)

        let bodyFatMarkersSecond = try await store.labMarkers(deviceId: repo.deviceId, markerKey: "body_fat")
        XCTAssertEqual(bodyFatMarkersSecond.count, 1)
    }

    func testUppercaseKgUnitGoesToWeighIns() async throws {
        let (repo, store) = try await setUpRepo()
        let result = await repo.saveReportReadings([
            LabReportTextCandidate(markerKey: WhoopStore.bodyWeightMetricKey, category: .bodyMeasurement, value: 70.0, unit: "KG"),
        ], day: "2025-03-25")

        XCTAssertEqual(result, .saved(count: 1))
        let weights = try await store.bodyWeights(deviceId: WhoopStore.noopWeightSourceId)
        XCTAssertEqual(weights.count, 1)
        XCTAssertEqual(weights.first?.day, "2025-03-25")
        let weightMarkers = try await store.labMarkers(deviceId: repo.deviceId, markerKey: WhoopStore.bodyWeightMetricKey)
        XCTAssertTrue(weightMarkers.isEmpty)
    }

    func testNonKgWeightStaysAsMarker() async throws {
        let (repo, store) = try await setUpRepo()
        let result = await repo.saveReportReadings([
            LabReportTextCandidate(markerKey: WhoopStore.bodyWeightMetricKey, category: .bodyMeasurement, value: 154.0, unit: "lb"),
        ], day: "2025-03-25")

        XCTAssertEqual(result, .saved(count: 1))
        let weights = try await store.bodyWeights(deviceId: WhoopStore.noopWeightSourceId)
        XCTAssertTrue(weights.isEmpty)
        let weightMarkers = try await store.labMarkers(deviceId: repo.deviceId, markerKey: WhoopStore.bodyWeightMetricKey)
        XCTAssertEqual(weightMarkers.count, 1)
        XCTAssertEqual(weightMarkers.first?.value, 154.0)
        XCTAssertEqual(weightMarkers.first?.unit, "lb")
    }

    /// A scan from an earlier day moves the profile's weight, which then asks for today's weigh-in. Nobody stood on a
    /// scale today, so none is written; a weight typed into the profile still is one.
    func testAnEarlierWeighInAddsNoneForToday() async throws {
        let (repo, store) = try await setUpRepo()
        let day = Repository.localDayKey(Date().addingTimeInterval(-3 * 86_400))
        _ = await repo.saveReportReadings([
            LabReportTextCandidate(markerKey: WhoopStore.bodyWeightMetricKey, category: .bodyMeasurement, value: 70.0, unit: "kg"),
        ], day: day)

        let followed = await repo.setTodayWeight(kg: 70.0)
        XCTAssertFalse(followed)
        let afterScan = try await store.bodyWeights(deviceId: WhoopStore.noopWeightSourceId)
        XCTAssertEqual(afterScan.map(\.day), [day])

        let typed = await repo.setTodayWeight(kg: 71.0)
        XCTAssertTrue(typed)
        let afterEdit = try await store.bodyWeights(deviceId: WhoopStore.noopWeightSourceId)
        XCTAssertEqual(afterEdit.count, 2)
    }
}
