import GRDB
import WhoopProtocol
import XCTest
@testable import WhoopStore

/// `insertSamples` writes 32 rows per statement. Everything a reader can see must be what one row per statement
/// writes: the rows, the counts, the days marked for a new analysis and the push's insert counters.
final class BatchedSampleInsertTests: XCTestCase {
    private let id = "whoop-test"

    /// Every value depends on `i`, so a swapped column or a skipped row shows.
    private func add(_ ts: Int, _ i: Int, to s: inout Streams) {
        s.hr.append(.init(ts: ts, bpm: 50 + i % 90))
        s.resp.append(.init(ts: ts, raw: i))
        s.spo2.append(.init(ts: ts, red: i, ir: 900 + i))
        s.skinTemp.append(.init(ts: ts, raw: 300 + i, aux1Raw: i % 3 == 0 ? nil : i, aux2Raw: i % 4 == 0 ? nil : 2 * i))
        s.gravity.append(.init(ts: ts, x: Double(i) / 512, y: 0.25, z: -Double(i) / 256, dynAccel: i % 5 == 0 ? nil : 0.5))
    }

    private func streams(_ stamps: [Int]) -> Streams {
        var s = Streams()
        for (i, ts) in stamps.enumerated() { add(ts, i, to: &s) }
        return s
    }

    private func contents(_ store: WhoopStore) async throws -> [String] {
        try await store.dbWriter.read { db in
            try ["hrSample", "respSample", "spo2Sample", "skinTempSample", "gravitySample", "rawStreamBucket"].flatMap { table in
                try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY 1, 2, 3").map { "\(table) \($0)" }
            }
        }
    }

    private func revisions(_ store: WhoopStore, days: Range<Int>) async throws -> [Int] {
        var out: [Int] = []
        for d in days {
            out.append(try await store.analysisInputRevision(deviceId: id, from: d * 86_400, to: d * 86_400 + 1).inputRevision)
        }
        return out
    }

    func testBatchesStoreWhatSingleRowsStore() async throws {
        let midnight = 1_000 * 86_400
        let cases: [String: [Int]] = [
            "whole batches": Array(0..<64), "a short end": Array(0..<71), "one row": [5],
            "across midnight": Array((midnight - 40)..<(midnight + 40)),
            "each second twice": (0..<80).map { $0 / 2 },
            "backwards over midnight": Array(((midnight - 33)..<(midnight + 33)).reversed()),
            "two days in turn": (0..<70).map { $0 % 2 == 0 ? $0 : midnight + $0 },
            "before 1970": Array(-40..<40),
        ]
        for (name, stamps) in cases {
            let batched = try await WhoopStore.inMemory(), single = try await WhoopStore.inMemory()
            for round in 0..<2 {   // the second round is a strap sending the same chunk again
                let all = streams(stamps)
                let got = try await batched.insert(all, deviceId: id)
                var want = [0, 0, 0, 0, 0]
                for i in stamps.indices {
                    let one = try await single.insert(Streams(hr: [all.hr[i]], spo2: [all.spo2[i]], skinTemp: [all.skinTemp[i]],
                                                              resp: [all.resp[i]], gravity: [all.gravity[i]]), deviceId: id)
                    for (k, n) in [one.hr, one.resp, one.spo2, one.skinTemp, one.gravity].enumerated() { want[k] += n }
                }
                XCTAssertEqual([got.hr, got.resp, got.spo2, got.skinTemp, got.gravity], want, "\(name), round \(round)")
            }
            let (a, b) = (try await contents(batched), try await contents(single))
            // `rawStreamBucket.seq` counts inserts over all streams, whose order differs between the two stores.
            func rows(_ c: [String]) -> [String] { c.filter { !$0.hasPrefix("rawStreamBucket") } }
            XCTAssertEqual(rows(a), rows(b), name)
            XCTAssertEqual(a.count, b.count, name)
        }
    }

    /// A chunk that repeats one day's rows and brings the next day's marks only the next day for a new analysis.
    func testARepeatedDayIsNotMarkedChangedByTheNextDay() async throws {
        let store = try await WhoopStore.inMemory()
        let midnight = 1_000 * 86_400
        let evening = Array((midnight - 40)..<midnight)
        try await store.insert(streams(evening), deviceId: id)
        let before = try await revisions(store, days: 999..<1_001)
        try await store.insert(streams(evening + Array(midnight..<(midnight + 40))), deviceId: id)
        let after = try await revisions(store, days: 999..<1_001)
        XCTAssertEqual(after[0], before[0])
        XCTAssertGreaterThan(after[1], before[1])
        try await store.insert(streams(evening + Array(midnight..<(midnight + 40))), deviceId: id)
        let again = try await revisions(store, days: 999..<1_001)
        XCTAssertEqual(again, after, "a repeated chunk marks nothing")
    }

    /// A failure in a later batch leaves nothing of the earlier ones, so the strap's chunk can be sent again.
    func testAFailedBatchLeavesNothing() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.dbWriter.write { db in
            try db.execute(sql: """
                CREATE TRIGGER rejectSample BEFORE INSERT ON hrSample WHEN NEW.ts = 50
                BEGIN SELECT RAISE(ABORT, 'test failure'); END
                """)
        }
        do {
            try await store.insert(streams(Array(0..<64)), deviceId: id)
            XCTFail("expected the trigger's failure")
        } catch let error as DatabaseError {
            XCTAssertTrue(error.description.contains("test failure"))
        }
        let left = try await contents(store)
        XCTAssertEqual(left, [])
        try await store.dbWriter.write { try $0.execute(sql: "DROP TRIGGER rejectSample") }
        let retried = try await store.insert(streams(Array(0..<64)), deviceId: id)
        XCTAssertEqual(retried.hr, 64)
    }
}
