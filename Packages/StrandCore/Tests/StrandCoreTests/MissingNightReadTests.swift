import XCTest
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import StrandCore

/// Why a night is missing, read from what the strap handed over (`MissingNightRead`).
final class MissingNightReadTests: XCTestCase {
    private let id = "my-whoop"
    private let window = SleepWindow(bedtimeMinute: 23 * 60, wakeMinute: 7 * 60, source: .standard)
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c
    }()
    /// 2026-12-22 00:00 UTC.
    private let midnight = 1_797_897_600
    private var now: Int { midnight + 10 * 3600 }

    private func reason(_ streams: Streams) async throws -> MissingNightRule.Reason? {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: id, mac: nil, name: nil)
        try await store.insert(streams, deviceId: id)
        let reader = StoreReader(store: store, activeDeviceId: id, registeredWhoopIds: [id])
        return await MissingNightRead.reason(reader: reader, now: now, window: window, calendar: calendar)
    }

    private func history(_ ranges: [ClosedRange<Int>], events: [WhoopEvent] = []) -> Streams {
        let times = ranges.flatMap { Array(stride(from: midnight + $0.lowerBound * 60, through: midnight + $0.upperBound * 60, by: 60)) }
        return Streams(hr: times.map { HRSample(ts: $0, bpm: 60) }, gravity: times.map { GravitySample(ts: $0, x: 0, y: 0, z: 1) },
                       events: events)
    }

    func testFragmentsWithTheMorningArrivedAreHardlyRecorded() async throws {
        let r = try await reason(history([-60 ... -50, 200...215, 540...560]))
        XCTAssertEqual(r, .hardlyRecorded)
    }

    func testAnOffWristReportNamesTheWrist() async throws {
        let off = WhoopEvent(ts: midnight - 10 * 3600, kind: "WRIST_OFF(10)", payload: [:])
        let r = try await reason(history([200...215, 540...560], events: [off]))
        XCTAssertEqual(r, .offWrist)
    }

    func testALiveHeartRateDoesNotProveTheNightArrived() async throws {
        var s = history([-60 ... -50])
        s.hr += (540...560).map { HRSample(ts: midnight + $0 * 60, bpm: 70) }
        let r = try await reason(s)
        XCTAssertNil(r)
    }

    func testAFullNightGetsNoReason() async throws {
        let r = try await reason(history([-60...560]))
        XCTAssertNil(r)
    }

    /// Back from days without the phone: the strap hands over its oldest data first, so the nights are on their way.
    func testNothingIsMissingWhileTheStrapCatchesUp() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: id, mac: nil, name: nil)
        let bed = midnight - 5 * 86_400 - 3600
        try await store.upsertSleepSessions([CachedSleepSession(startTs: bed, endTs: bed + 8 * 3600, efficiency: nil, restingHr: nil,
                                                                avgHrv: nil, stagesJSON: nil)], deviceId: id)
        try await store.insert(history([-4 * 1440 ... -4 * 1440 + 60]), deviceId: id)
        let reader = StoreReader(store: store, activeDeviceId: id, registeredWhoopIds: [id])
        func finding() async -> MissingNightRule.Finding? {
            await MissingNightRead.check(reader: reader, now: now, window: window, calendar: calendar)?.finding
        }
        guard case .notWorn? = await finding() else { return XCTFail("the control: several nights are missing") }
        try await store.setCursor(WhoopStore.historyArrivedCursor(deviceId: id), now - 60)
        let arriving = await finding()
        XCTAssertNil(arriving)
        try await store.setCursor(WhoopStore.historyArrivedCursor(deviceId: id), now - 7200)
        let stopped = await finding()
        XCTAssertNotNil(stopped, "said once nothing more comes in")
    }
}
