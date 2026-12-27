import XCTest
import GRDB
@testable import WhoopStore

/// The intervals.icu ledger (v127): one row per (kind, local key), replaced by a second write, read by kind and by
/// kind and day, and gone as a whole when the wearer disconnects.
final class IntervalsICULinkStoreTests: XCTestCase {
    func testMigrationCreatesTheLedgerWithItsKeyAndIndex() async throws {
        let store = try await WhoopStore.inMemory()
        let schema = try await store.liveSchemaForTest()
        let table = try XCTUnwrap(schema["intervals_icu_link"])
        XCTAssertEqual(table.columns.map(\.name),
                       ["kind", "local_key", "remote_id", "day", "payload_hash", "updated_at"])
        XCTAssertEqual(table.primaryKey, ["kind", "local_key"])
        XCTAssertEqual(table.indices.map(\.name), ["idx_intervals_icu_link_kind_day"])
    }

    func testUpsertReplacesByKindAndLocalKey() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertIntervalsICULink(kind: .wellness, localKey: "2026-12-17", remoteID: "2026-12-17",
                                               day: "2026-12-17", payloadHash: "a", updatedAt: 100)
        try await store.upsertIntervalsICULink(kind: .wellness, localKey: "2026-12-17", remoteID: "2026-12-17",
                                               day: "2026-12-17", payloadHash: "b", updatedAt: 200)
        // The same local key under another kind is its own row.
        try await store.upsertIntervalsICULink(kind: "upload", localKey: "2026-12-17", remoteID: "i55",
                                               day: nil, payloadHash: nil, updatedAt: 300)

        let wellness = try await store.intervalsICULink(kind: .wellness, localKey: "2026-12-17")
        XCTAssertEqual(wellness, IntervalsICULinkRow(kind: .wellness, localKey: "2026-12-17", remoteID: "2026-12-17",
                                                     day: "2026-12-17", payloadHash: "b", updatedAt: 200))
        let upload = try await store.intervalsICULink(kind: .upload, localKey: "2026-12-17")
        XCTAssertEqual(upload?.remoteID, "i55")
        XCTAssertNil(upload?.day)
        let missing = try await store.intervalsICULink(kind: .download, localKey: "2026-12-17")
        XCTAssertNil(missing)
    }

    func testListsByKindAndByDayAndForgetsEverything() async throws {
        let store = try await WhoopStore.inMemory()
        for (day, at) in [("2026-12-15", 10), ("2026-12-16", 20), ("2026-12-17", 30)] {
            try await store.upsertIntervalsICULink(kind: .wellness, localKey: day, remoteID: day, day: day,
                                                   payloadHash: "h", updatedAt: at)
        }
        try await store.upsertIntervalsICULink(kind: .download, localKey: "i9", remoteID: "i9", day: "2026-12-16",
                                               payloadHash: nil, updatedAt: 40)

        let wellness = try await store.intervalsICULinks(kind: .wellness)
        XCTAssertEqual(wellness.map(\.localKey), ["2026-12-17", "2026-12-16", "2026-12-15"])
        let downloadsThatDay = try await store.intervalsICULinks(kind: .download, day: "2026-12-16")
        XCTAssertEqual(downloadsThatDay.map(\.localKey), ["i9"])
        let wellnessThatDay = try await store.intervalsICULinks(kind: .wellness, day: "2026-12-16")
        XCTAssertEqual(wellnessThatDay.map(\.localKey), ["2026-12-16"])

        let removed = try await store.deleteAllIntervalsICULinks()
        XCTAssertEqual(removed, 4)
        let left = try await store.intervalsICULinks(kind: .wellness)
        XCTAssertEqual(left, [])
    }
}
