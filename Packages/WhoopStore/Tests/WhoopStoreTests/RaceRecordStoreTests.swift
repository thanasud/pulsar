import XCTest
@testable import WhoopStore

/// Courses, shoes, sweat tests and weather answers in the one document table (v131).
final class RaceRecordStoreTests: XCTestCase {
    func testKindsStayApartAndAWriteReplaces() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertRaceRecord(.shoe, RaceRecord(id: "a", json: "1", updatedAt: 1))
        try await store.upsertRaceRecord(.course, RaceRecord(id: "a", json: "2", updatedAt: 1))
        try await store.upsertRaceRecord(.shoe, RaceRecord(id: "a", json: "3", updatedAt: 2))
        let shoe = try await store.raceRecord(.shoe, id: "a"), course = try await store.raceRecord(.course, id: "a")
        XCTAssertEqual(shoe?.json, "3")
        XCTAssertEqual(course?.json, "2")
        try await store.deleteRaceRecords(.shoe)
        let shoes = try await store.raceRecords(.shoe), courses = try await store.raceRecords(.course)
        XCTAssertTrue(shoes.isEmpty)
        XCTAssertEqual(courses.count, 1)
        try await store.deleteRaceRecord(.course, id: "a")
        let gone = try await store.raceRecord(.course, id: "a")
        XCTAssertNil(gone)
    }
}
