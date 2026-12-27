import XCTest
import StrandAnalytics
import WhoopStore
@testable import StrandCore

final class WatchEffortActivityTests: XCTestCase {
    override func tearDown() { SparseHeartRateFill.setEnabled(false) }

    func testOnlyAWatchDayWithTheLabSwitchOnReadsMovement() async throws {
        let store = try await WhoopStore.inMemory()
        let start = 1_795_219_200
        _ = try await store.upsertHealthEnergyBuckets([
            HealthEnergyBucketRow(deviceId: MetricResolver.appleHealthSource, sourceId: "watch",
                                  sourceKind: .appleWatch, bucketStart: start, activeKcal: 12, basalKcal: nil,
                                  averageHr: nil, steps: 300, distanceM: nil, strideM: nil, workout: false,
                                  coverageSeconds: 300, sampleCount: 3, quality: 1),
            HealthEnergyBucketRow(deviceId: MetricResolver.appleHealthSource, sourceId: "iphone",
                                  sourceKind: .iPhone, bucketStart: start, activeKcal: nil, basalKcal: nil,
                                  averageHr: nil, steps: 280, distanceM: nil, strideM: nil, workout: false,
                                  coverageSeconds: 300, sampleCount: 3, quality: 1),
        ])
        let off = await WatchEffortActivity.read(store: store, owner: HealthPlatformDevice.appleWatch,
                                                 from: start, to: start + 3_600)
        XCTAssertNil(off, "the Lab switch is off by default")
        SparseHeartRateFill.setEnabled(true)
        let strap = await WatchEffortActivity.read(store: store, owner: "my-whoop", from: start, to: start + 3_600)
        XCTAssertNil(strap, "a strap day is never filled")
        let watch = await WatchEffortActivity.read(store: store, owner: HealthPlatformDevice.appleWatch,
                                                   from: start, to: start + 3_600)
        XCTAssertEqual(watch, [.init(start: start, seconds: 300, activeKcal: 12, steps: 300)], "the phone's steps stay out")
    }
}

/// A Health Connect wearable's steps and energy records become five-minute movement buckets under its own device,
/// which the hourly stress and Effort's fill read; a wearable with no movement stored gets no hourly stress.
final class HealthConnectMovementTests: XCTestCase {
    /// Local midnight: only a wearable with heart rate between 00:00 and 06:00 local is read (`HealthWearableSource`).
    private let start = Int(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_795_219_200)).timeIntervalSince1970)

    func testARecordSpreadsOverTheBucketsItCoversInProportion() {
        let rows = HealthPlatformIngest.movementBuckets([
            .init(start: Double(start + 150), end: Double(start + 750), steps: 600, kcal: 30, src: 0),
        ], deviceId: HealthPlatformDevice.healthConnectWatch, sourceId: "garmin", from: start, to: start + 3_600)
        XCTAssertEqual(rows.map(\.bucketStart), [start, start + 300, start + 600])
        XCTAssertEqual(rows.map(\.steps), [150, 300, 150])
        XCTAssertEqual(rows.map { $0.activeKcal ?? -1 }, [7.5, 15, 7.5])
        XCTAssertEqual(rows.map(\.coverageSeconds), [150, 300, 150])
    }

    func testTheIngestStoresTheChosenWearablesMovementForStress() async throws {
        let store = try await WhoopStore.inMemory()
        let device = HealthPlatformDevice.healthConnectWatch
        var input = HealthPlatformIngest.Input(windowStart: start, windowEnd: start + 86_400)
        input.sources = [.init(key: "garmin", name: "Garmin", kind: "watch"),
                         .init(key: "phone", name: "Phone", kind: "phone")]
        input.hr = (0..<24).map { [Double(start + $0 * 300), 64, 0] }
        input.movement = [.init(start: Double(start), end: Double(start + 300), steps: 400, kcal: nil, src: 0),
                          .init(start: Double(start), end: Double(start + 300), steps: 900, kcal: nil, src: 1)]
        _ = try await HealthPlatformIngest.ingest(input, deviceId: device, store: store)
        let movement = await WatchMovement.forStress(store: store, owner: device, from: start, to: start + 3_600)
        XCTAssertEqual(movement?.map(\.steps), [400], "only the chosen wearable's steps, never the phone's")
        let none = await WatchMovement.forStress(store: store, owner: device, from: start + 7_200,
                                                 to: start + 10_800)
        XCTAssertNil(none, "no movement stored, no hourly stress")
    }
}
