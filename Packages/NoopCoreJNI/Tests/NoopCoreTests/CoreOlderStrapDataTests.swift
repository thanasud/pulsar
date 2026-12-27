import XCTest
import GRDB
@testable import NoopCore
import StrandCore
import WhoopProtocol
import WhoopStore

/// Records from before a strap was paired, on Android: the core's own offload sets them aside, no pass scores them,
/// and the question, Keep and Delete go over the bridge. Synthetic frames only.
final class CoreOlderStrapDataTests: XCTestCase {
    private let strap = WhoopRowFold.canonicalId
    private let profile = CoreAnalysis.Profile(age: 40, sex: "male", weightKg: 80, heightCm: 180, hrMaxOverride: 0)
    private lazy var now = Int(Date().timeIntervalSince1970)
    /// Eight hours, two days ago.
    private lazy var start = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970) - 2 * 86_400 + 8 * 3600

    private func startSession(pairedAt: Int?) throws -> WhoopStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("older-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { ShadowSession.stop(); try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(ShadowSession.start(path: dir.appendingPathComponent("core.sqlite").path, deviceId: strap), 0)
        let store = try XCTUnwrap(ShadowSession.storeAndPath?.store)
        if let pairedAt {
            _ = try WhoopRowFold.takeOver(writer: store.registryWriter, peripheralId: "AA:01", model: "4.0", nickname: nil,
                                          makeActive: true)
            try store.registryWriter.write { try $0.execute(sql: "UPDATE strapPairing SET pairedAt = ?", arguments: [pairedAt]) }
        }
        return store
    }

    private func frame(_ unix: Int, hr: UInt8) -> [UInt8] {
        let hex = "aa5a008e2f18000000000000f153650000000000003f0152030000000000000000dc053075"
            + "000000cdcc4c3dcdcccc3d5a657e3f00000040cdcc4c3dcdcccc3d5a657e3f504668428403"
            + "200364006400b80bb80b000000000000c25c1a88"
        var f = stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
            let a = hex.index(hex.startIndex, offsetBy: i)
            return UInt8(hex[a..<hex.index(a, offsetBy: 2)], radix: 16)!
        }
        for k in 0..<4 { f[11 + k] = UInt8((unix >> (8 * k)) & 0xFF) }
        f[21] = hr
        let crc = crc32(f, 4, 90)
        for k in 0..<4 { f[90 + k] = UInt8((crc >> (8 * UInt32(k))) & 0xFF) }
        return f
    }

    private func historyEnd(trim: UInt32) -> [UInt8] {
        func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> ($0 * 8)) & 0xFF) } }
        return frameFromPayload(le32(1_700_000_000) + [0, 0] + le32(0) + le32(trim), type: 49, seq: 0, cmd: 2)
    }

    private func settle() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { _ = ShadowSession.awaitQueuedEvents(); c.resume() }
        }
    }

    /// Eight hours of records and one from just now, then the pass.
    private func syncAndScore() async throws -> Bool {
        ShadowSession.send(.family(whoop5: false))
        ShadowSession.send(.offloadBegin(continuedAfterRows: false))
        for i in 0..<5760 { ShadowSession.send(.offload(frame(start + i * 5, hr: UInt8(60 + (i / 120) % 60)))) }
        ShadowSession.send(.offload(historyEnd(trim: 1)))
        ShadowSession.send(.offload(frame(now - 30, hr: 70)))
        let end = historyEnd(trim: 2)
        ShadowSession.send(.offload(end))
        ShadowSession.send(.analyze(profile, .standard))
        await settle()
        let data = await MainActor.run { Backfiller.endData(from: end, family: .whoop4) }
        return ShadowSession.awaitBanked(endData: try XCTUnwrap(data), timeout: 1)
    }

    private func scoredDays(_ store: WhoopStore) async throws -> Int {
        try await store.registryWriter.read {
            try Int.fetchOne($0, sql: """
                SELECT COUNT(DISTINCT day) FROM dailyMetric
                WHERE COALESCE(totalSleepMin, restingHr, avgHrv, recovery, strain) IS NOT NULL AND day < date('now', '-1 day', 'localtime')
                """) ?? 0
        }
    }

    private func answer(_ op: String, _ args: String = "{}") async throws -> [String: Any] {
        let raw = await CoreCall.run(op, args)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any], "\(op) answered \(raw)")
    }

    func testTheSameRecordsAreScoredWithoutAPairingAndSetAsideWithOne() async throws {
        let before = try startSession(pairedAt: nil)
        let bankedBefore = try await syncAndScore()
        XCTAssertTrue(bankedBefore)
        let scored = try await scoredDays(before)
        XCTAssertGreaterThan(scored, 0, "the control: these records do make a day")
        ShadowSession.stop()

        let store = try startSession(pairedAt: now - 3600)
        let banked = try await syncAndScore()
        XCTAssertTrue(banked, "acknowledged all the same, so newer history keeps coming")
        let none = try await scoredDays(store)
        XCTAssertEqual(none, 0)

        let status = try await answer("older.status")
        let questions = try XCTUnwrap(status["questions"] as? [[String: Any]])
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(questions.first?["phase"] as? String, "ask")
        let words = try XCTUnwrap(questions.first?["words"] as? [String: Any])
        XCTAssertNotNil(words["keep"]); XCTAssertNotNil(words["delete"])
        let detail = try XCTUnwrap(words["detail"] as? String)
        XCTAssertTrue(detail.contains("Days: 1"), detail)
        let lines = try await answer("analysis.passLog")["lines"] as? [String] ?? []
        XCTAssertEqual(lines.filter { $0.hasPrefix("Older strap records: 5760 set aside") }.count, 2, "\(lines)")

        // Keep, then a pass over the filled day, which is what Kotlin runs in between.
        let id = try XCTUnwrap((questions.first?["id"] as? NSNumber)?.int64Value)
        let kept = try await answer("older.keep", #"{"id":\#(id)}"#)
        XCTAssertEqual(kept["text"] as? String, "Days added: 1.")
        var due = try await answer("older.toScore")
        XCTAssertEqual(due["due"] as? Bool, true)
        var whole = CoreAnalysis.Settings.standard
        whole.historyRescore = true
        ShadowSession.send(.analyze(profile, whole))
        await settle()
        let after = try await scoredDays(store)
        XCTAssertEqual(after, scored, "a kept day is scored like any other")
        due = try await answer("older.toScore")
        XCTAssertEqual(due["due"] as? Bool, false, "the pass notes the days itself")
        let done = try await answer("older.status")
        XCTAssertEqual((done["questions"] as? [Any])?.count, 0)
    }

    func testDeleteOverTheBridgeAndWhichFramesAreSetAside() async throws {
        let store = try startSession(pairedAt: now - 3600)
        let found = try await store.strapPairing(strapId: strap)
        let pairing = try XCTUnwrap(found)
        try await store.holdOlderStrapRecords(
            [HeldStrapRecords(firstTs: start, lastTs: start, family: "whoop4", deviceClockRef: 0, wallClockRef: 0,
                              frames: [frame(start, hr: 60)])], pairingId: pairing.id, now: now)
        // The app's archive of undecodable records asks which of its frames are among them.
        func hex(_ f: [UInt8]) -> String { f.map { String(format: "%02x", $0) }.joined() }
        let frames = #"["\#(hex(frame(now, hr: 60)))","\#(hex(frame(start, hr: 60)))","abc"]"#
        func held(_ id: Int64?) async throws -> [Int]? {
            let asked = id.map { #","id":\#($0)"# } ?? ""
            return try await answer("older.held", #"{"frames":\#(frames)\#(asked)}"#)["held"] as? [Int]
        }
        let any = try await held(nil), own = try await held(pairing.id), other = try await held(pairing.id + 1)
        XCTAssertEqual(any, [1])
        XCTAssertEqual(own, [1])
        XCTAssertEqual(other, [])
        let deleted = try await answer("older.delete", #"{"id":\#(pairing.id)}"#)
        XCTAssertNil(deleted["error"])
        let left = try await store.heldStrapSpans(pairingId: pairing.id)
        XCTAssertEqual(left, [])
        let none = try await held(nil)
        XCTAssertEqual(none, [])
        let status = try await answer("older.status")
        let confirm = try XCTUnwrap(status["confirm"] as? [String: Any])
        XCTAssertEqual(confirm["word"] as? String, "DELETE")
    }
}
