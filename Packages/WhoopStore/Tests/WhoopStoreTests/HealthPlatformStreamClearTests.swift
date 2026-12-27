import XCTest
import WhoopProtocol
@testable import WhoopStore

final class HealthPlatformStreamClearTests: XCTestCase {
    func testClearingRemovesOnlyTheWindowOfAHealthPlatformDevice() async throws {
        let store = try await WhoopStore.inMemory()
        let watch = HealthPlatformDevice.appleWatch
        _ = try await store.insert(Streams(hr: [HRSample(ts: 100, bpm: 50), HRSample(ts: 200, bpm: 51),
                                                HRSample(ts: 300, bpm: 52)]), deviceId: watch)
        _ = try await store.insert(Streams(hr: [HRSample(ts: 200, bpm: 60)]), deviceId: "strap")

        let removed = try await store.clearHealthPlatformStreams(deviceId: watch, from: 150, to: 300)
        XCTAssertEqual(removed, 1)
        let left = try await store.hrSamples(deviceId: watch, from: 0, to: 1_000, limit: 100).map(\.ts)
        XCTAssertEqual(left, [100, 300])
        let strap = try await store.hrSamples(deviceId: "strap", from: 0, to: 1_000, limit: 100)
        XCTAssertEqual(strap.count, 1)
    }

    func testAStrapsSamplesCanNeverBeClearedThisWay() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(hr: [HRSample(ts: 200, bpm: 60)]), deviceId: "strap")
        let removed = try await store.clearHealthPlatformStreams(deviceId: "strap", from: 0, to: 1_000)
        XCTAssertEqual(removed, 0)
        let strap = try await store.hrSamples(deviceId: "strap", from: 0, to: 1_000, limit: 100)
        XCTAssertEqual(strap.count, 1)
    }
}
