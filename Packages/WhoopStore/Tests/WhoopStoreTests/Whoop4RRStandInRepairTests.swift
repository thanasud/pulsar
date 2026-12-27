import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// AI-42, DX23876/noop#134: WHOOP 4.0 stand-ins stored before the decoder left them out are marked where the
/// store still shows them, never deleted, and everything without evidence stays a beat. Synthetic data only.
final class Whoop4RRStandInRepairTests: XCTestCase {
    private let device = "my-whoop"
    private let t0 = 1_790_000_000

    /// One v24 second as an older build stored it: heart rate, the layout's own `respSample` and the intervals.
    private func seconds(_ list: [(ts: Int, bpm: Int, rr: [Int])], channel: RRSourceChannel? = .whoop4Historical,
                         resp: Bool = true) -> Streams {
        Streams(hr: list.map { HRSample(ts: $0.ts, bpm: $0.bpm) },
                rr: list.flatMap { s in s.rr.map { RRInterval(ts: s.ts, rrMs: $0, srcChannel: channel,
                                                               transport: channel == nil ? nil : .whoopHistorical) } },
                resp: resp ? list.map { RespSample(ts: $0.ts, raw: 3000) } : [])
    }

    private func marked(_ store: WhoopStore) async throws -> [[Int]] {
        try await store.asyncRead { db in
            try Row.fetchAll(db, sql: "SELECT ts, rrMs FROM rrInterval WHERE tsSuspect = 1 ORDER BY ts, rrMs")
                .map { [$0["ts"] as Int, $0["rrMs"] as Int] }
        }
    }
    private func count(_ store: WhoopStore) async throws -> Int {
        try await store.asyncRead { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM rrInterval") ?? 0 }
    }

    func testAPileContradictedByTheHeartRateIsMarkedOnce() async throws {
        let store = try await WhoopStore.inMemory()
        var night: [(ts: Int, bpm: Int, rr: [Int])] = (0..<600).map { (t0 + $0, 62, [900 + $0 % 60]) }
        for i in 0..<40 { night[i * 10].rr = [500] }                 // stand-ins asleep
        for i in 0..<30 { night[i * 10 + 5].rr = [333] }
        for i in 0..<25 { night[i * 10 + 3].rr = [2400] }
        // An hour of exercise where 500 ms is an ordinary beat.
        let run: [(ts: Int, bpm: Int, rr: [Int])] = (0..<300).map { (t0 + 5000 + $0, 120, [480 + $0 % 40]) }
        try await store.insert(seconds(night + run), deviceId: device)
        let before = try await count(store)

        let first = try await store.repairWhoop4StandInBeats()
        XCTAssertEqual(first.markedFromRecords, 95)
        XCTAssertEqual(first.markedFromFrames, 0)
        XCTAssertEqual(first.leftAsBeats, run.filter { $0.rr == [500] }.count, "a beat at 120 bpm stays a beat")
        let rows = try await marked(store)
        XCTAssertEqual(rows.count, 95)
        XCTAssertTrue(rows.allSatisfy { $0[0] < t0 + 600 && [333, 500, 2400].contains($0[1]) })
        let after = try await count(store)
        XCTAssertEqual(after, before, "marked, never deleted")

        let second = try await store.repairWhoop4StandInBeats()
        XCTAssertEqual(second.marked, 0, "a second run changes nothing")
        let again = try await marked(store)
        XCTAssertEqual(again, rows)
        let read = try await store.rrIntervals(deviceId: device, from: t0, to: t0 + 599, limit: 10_000)
        XCTAssertFalse(read.contains { [333, 500, 2400].contains($0.rrMs) })
    }

    /// The value alone is no evidence: a strap whose 500 ms rows do not pile up loses none of them.
    func testNoPileMeansNoMark() async throws {
        let store = try await WhoopStore.inMemory()
        // Ectopic-looking short beats spread evenly over 480 to 519 ms at a resting heart rate.
        try await store.insert(seconds((0..<1200).map { (t0 + $0, 62, [480 + $0 % 40]) }), deviceId: device)
        let report = try await store.repairWhoop4StandInBeats()
        XCTAssertEqual(report.marked, 0)
        XCTAssertEqual(report.leftAsBeats, 30)
    }

    func testAFewRowsAreNoPile() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.insert(seconds((0..<19).map { (t0 + $0, 62, [500]) }), deviceId: device)
        let report = try await store.repairWhoop4StandInBeats()
        XCTAssertEqual(report, Whoop4RRStandInRepair(leftAsBeats: 19))
    }

    /// Live beats, another strap generation, a second without a heart rate and one without a v24 record keep theirs.
    func testRowsWithoutTheEvidenceStay() async throws {
        let store = try await WhoopStore.inMemory()
        func block(_ offset: Int) -> [(ts: Int, bpm: Int, rr: [Int])] { (0..<30).map { (t0 + offset + $0, 62, [500]) } }
        try await store.insert(seconds(block(0)), deviceId: device)                             // the pile itself
        try await store.insert(seconds(block(100), channel: nil), deviceId: device)             // stored before labels
        try await store.insert(seconds(block(200), channel: .whoop4Standard), deviceId: device) // live
        try await store.insert(seconds(block(300), channel: .whoop5Realtime), deviceId: device)
        try await store.insert(seconds(block(400), resp: false), deviceId: device)
        try await store.insert(Streams(rr: block(500).map { RRInterval(ts: $0.ts, rrMs: 500, srcChannel: .whoop4Historical) },
                                       resp: block(500).map { RespSample(ts: $0.ts, raw: 1) }), deviceId: device)
        let report = try await store.repairWhoop4StandInBeats()
        XCTAssertEqual(report.markedFromRecords, 60)
        let rows = try await marked(store)
        XCTAssertTrue(rows.allSatisfy { $0[0] < t0 + 130 })
        XCTAssertEqual(report.leftAsBeats, 60, "history rows without a v24 record or a heart rate")
    }

    func testARingIsNotTouched() async throws {
        let store = try await WhoopStore.inMemory()
        try DeviceRegistryStore(dbQueue: store.registryWriter).add(PairedDevice(
            id: "oura-1", brand: "Oura", model: "Ring", sourceKind: .liveBLE,
            capabilities: [], status: .active, addedAt: t0, lastSeenAt: t0))
        try await store.insert(seconds((0..<60).map { (t0 + $0, 62, [500]) }, channel: nil), deviceId: "oura-1")
        let report = try await store.repairWhoop4StandInBeats()
        XCTAssertEqual(report, Whoop4RRStandInRepair())
    }

    #if canImport(Compression)
    /// A kept frame decides by its bit: a stand-in is marked even where the heart rate says nothing, and a beat the
    /// frame shows as real is kept inside a pile.
    func testAKeptFrameOutranksTheInference() async throws {
        let store = try await WhoopStore.inMemory()
        var night: [(ts: Int, bpm: Int, rr: [Int])] = (0..<40).map { (t0 + $0, 62, [500]) }
        night.append((t0 + 100, 130, [500]))
        try await store.insert(seconds(night), deviceId: device)
        let frames = [v24Frame(unix: t0 + 5, hr: 62, rr: [500], flag: 0),
                      v24Frame(unix: t0 + 100, hr: 130, rr: [500], flag: 1)]
        try await store.enqueueRawBatch(RawBatchMeta(batchId: "b", deviceId: device, clockRef: ClockRef(device: t0, wall: t0),
                                                     capturedAt: t0, startTs: t0, endTs: t0 + 100, frameCount: 2,
                                                     byteSize: 188), frames: frames)
        for run in 0..<2 {
            let report = try await store.repairWhoop4StandInBeats()
            XCTAssertEqual(report.markedFromFrames, run == 0 ? 1 : 0)
            XCTAssertEqual(report.markedFromRecords, run == 0 ? 39 : 0)
            let rows = try await marked(store).map { $0[0] - t0 }
            XCTAssertEqual(rows, (0..<40).filter { $0 != 5 } + [100])
        }
        let kept = try await store.rawFrames(batchId: "b")
        XCTAssertEqual(kept, frames, "raw frames are read, never changed")
    }

    private func v24Frame(unix: Int, hr: UInt8, rr: [Int], flag: UInt8) -> [UInt8] {
        let hex = "aa5a008e2f18000000000000f153650000000000003f0152030000000000000000dc053075"
            + "000000cdcc4c3dcdcccc3d5a657e3f00000040cdcc4c3dcdcccc3d5a657e3f504668428403"
            + "200364006400b80bb80b000000000000c25c1a88"
        var f = stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
            let a = hex.index(hex.startIndex, offsetBy: i)
            return UInt8(hex[a..<hex.index(a, offsetBy: 2)], radix: 16)!
        }
        for k in 0..<4 { f[11 + k] = UInt8((unix >> (8 * k)) & 0xFF) }
        f[21] = hr
        f[22] = UInt8(rr.count)
        for (i, v) in rr.enumerated() { f[23 + 2 * i] = UInt8(v & 0xFF); f[24 + 2 * i] = UInt8(v >> 8) }
        f[32] = flag
        let crc = crc32(f, 4, 90)
        for k in 0..<4 { f[90 + k] = UInt8((crc >> (8 * UInt32(k))) & 0xFF) }
        return f
    }
    #endif
}
