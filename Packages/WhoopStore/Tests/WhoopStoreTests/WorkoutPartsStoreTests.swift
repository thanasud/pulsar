import XCTest
import GRDB
@testable import WhoopStore

final class WorkoutPartsStoreTests: XCTestCase {
    private let device = "my-whoop"

    private func makeRow(start: Int, end: Int, sport: String = "soccer", source: String = "manual",
                         durationS: Double? = nil, kcal: Double? = nil, avgHr: Int? = nil,
                         maxHr: Int? = nil, strain: Double? = nil, notes: String? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source,
                   durationS: durationS ?? Double(end - start), energyKcal: kcal,
                   avgHr: avgHr, maxHr: maxHr, strain: strain, distanceM: nil,
                   zonesJSON: nil, notes: notes, steps: nil)
    }

    func testV122MigrationFromV121WithExistingData() async throws {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue, upTo: "v121-interval-templates-and-laps")
        try await queue.write { db in
            try db.execute(sql: """
                INSERT INTO workout (deviceId, startTs, endTs, sport, source, durationS, energyKcal, avgHr, maxHr, strain)
                VALUES ('my-whoop', 1000, 2140, 'soccer', 'detected-confirmed', 1140, 210, 152, 176, 9.5)
                """)
            try db.execute(sql: """
                INSERT INTO workoutHeartRateFill (deviceId, startTs, sport, avgHr, maxHr, strain, hrSource, restingHrUsed, coveredMinutes, possibleMinutes, updatedAtTs)
                VALUES ('my-whoop', 1000, 'soccer', 152, 176, 9.5, 'band', 55, 19, 19, 2200)
                """)
            try db.execute(sql: """
                INSERT INTO workoutEnergySource (deviceId, startTs, sport, kind, updatedAtTs)
                VALUES ('my-whoop', 1000, 'soccer', 'computed', 2200)
                """)
            try db.execute(sql: """
                INSERT INTO trainingSessionLink (componentKey, sessionId, origin, updatedAtTs)
                VALUES ('comp-1', 'sess-1', 'auto', 2200)
                """)
        }

        try WhoopStore.makeMigrator().migrate(queue)

        try await queue.read { db in
            XCTAssertTrue(try db.tableExists("workoutPart"))
            let indexes = try db.indexes(on: "workoutPart")
            XCTAssertTrue(indexes.contains { $0.name == "idx_workoutPart_groupId" && $0.columns == ["groupId"] })
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workoutPart"), 0)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workout"), 1)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workoutHeartRateFill"), 1)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workoutEnergySource"), 1)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM trainingSessionLink"), 1)
        }
    }

    /// A phone on Pulsar 13.1.4 to 13.1.6 ran our table before Forge's v122 to v133 existed.
    func testAStoreThatAlreadyHasThePartsTableStillGetsForgesLaterMigrations() async throws {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue, upTo: "v121-interval-templates-and-laps")
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE workoutPart (
                  deviceId TEXT NOT NULL, startTs INTEGER NOT NULL, sport TEXT NOT NULL, groupId TEXT NOT NULL,
                  PRIMARY KEY (deviceId, startTs, sport)
                )
                """)
            try db.execute(sql: "CREATE INDEX idx_workoutPart_groupId ON workoutPart (groupId)")
            try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v122-workout-parts')")
            try db.execute(sql: "INSERT INTO workoutPart VALUES ('my-whoop', 1000, 'soccer', 'g1')")
        }
        let done = try await queue.read { try WhoopStore.makeMigrator().hasCompletedMigrations($0) }
        XCTAssertFalse(done)
        try WhoopStore.makeMigrator().migrate(queue)
        try await queue.read { db in
            XCTAssertTrue(try WhoopStore.makeMigrator().hasCompletedMigrations(db))
            XCTAssertTrue(try db.tableExists("coreSetting"))
            XCTAssertTrue(try db.tableExists("sessionSeries"))
            XCTAssertEqual(try String.fetchOne(db, sql: "SELECT groupId FROM workoutPart"), "g1")
        }
    }

    func testDeviceScopedTablesIncludesWorkoutPart() {
        XCTAssertTrue(DeviceRegistryStore.deviceScopedTables.contains("workoutPart"))
    }

    func testReplaceWorkoutPartsWritesAndLinksAndAppliesR6() async throws {
        let store = try await WhoopStore.inMemory()
        let p1 = makeRow(start: 1000, end: 2140, kcal: 200, avgHr: 150, maxHr: 175, strain: 9.0)
        let p2 = makeRow(start: 3160, end: 4480, kcal: 240, avgHr: 158, maxHr: 180, strain: 10.5)
        let p2New = makeRow(start: 3200, end: 4480, kcal: nil, avgHr: nil, maxHr: nil, strain: nil)
        let p3 = makeRow(start: 5740, end: 6940, kcal: 210, avgHr: 155, maxHr: 178, strain: 9.8)
        let k1 = WorkoutKey(deviceId: device, startTs: p1.startTs, sport: p1.sport)
        let k2 = WorkoutKey(deviceId: device, startTs: p2.startTs, sport: p2.sport)
        let k2New = WorkoutKey(deviceId: device, startTs: p2New.startTs, sport: p2New.sport)
        let k3 = WorkoutKey(deviceId: device, startTs: p3.startTs, sport: p3.sport)

        try await store.upsertWorkouts([p1, p2], deviceId: device)
        try await store.replaceWorkoutHeartRateFills([
            WorkoutHeartRateFillRow(key: k1, avgHr: 150, maxHr: 175, strain: 9.0, hrSource: "band",
                                    restingHrUsed: 55, coveredMinutes: 19, possibleMinutes: 19, updatedAtTs: 2200),
            WorkoutHeartRateFillRow(key: k2, avgHr: 158, maxHr: 180, strain: 10.5, hrSource: "band",
                                    restingHrUsed: 55, coveredMinutes: 22, possibleMinutes: 22, updatedAtTs: 4500),
        ], keys: [k1, k2])
        try await store.setWorkoutEnergySource(.entered, for: k1, at: 2200)
        try await store.setWorkoutEnergySource(.computed, for: k2, at: 4500)

        // Seed initial 2-part link.
        try await store.replaceWorkoutParts(
            upserts: [], groupId: "g1", groupKeys: [k1, k2], removeLinkKeys: [], deleteWorkouts: [])

        // Re-key p2 -> p2New (times changed, clear HR fill and energy source), add p3, keep p1 untouched.
        try await store.replaceWorkoutParts(
            upserts: [
                WorkoutPartWrite(deviceId: device, row: p2New, clearHeartRateFill: true, energyAction: .clear),
                WorkoutPartWrite(deviceId: device, row: p3, clearHeartRateFill: true,
                                 energyAction: .set(kind: "entered", updatedAtTs: 7000)),
            ],
            groupId: "g1",
            groupKeys: [k1, k2New, k3],
            removeLinkKeys: [k2],
            deleteWorkouts: [k2]
        )

        let links = try await store.workoutParts(keys: [k1, k2, k2New, k3])
        XCTAssertEqual(links, [k1: "g1", k2New: "g1", k3: "g1"])
        let groupKeys = try await store.workoutPartKeys(groupId: "g1")
        XCTAssertEqual(groupKeys, [k1, k2New, k3])

        let rows = try await store.workouts(deviceId: device, from: 0, to: 10_000, limit: 100)
        XCTAssertEqual(rows.map(\.startTs).sorted(), [1000, 3200, 5740])

        let fills = try await store.workoutHeartRateFills(deviceId: device, from: 0, to: 10_000)
        XCTAssertNotNil(fills[k1])
        XCTAssertNil(fills[k2])
        XCTAssertNil(fills[k2New])

        let sources = try await store.workoutEnergySources(deviceId: device, from: 0, to: 10_000)
        XCTAssertEqual(sources[k1], .entered)
        XCTAssertNil(sources[k2])
        XCTAssertEqual(sources[k3], .entered)
    }

    func testReplaceWorkoutPartsClearHeartRateFillOnSameKey() async throws {
        let store = try await WhoopStore.inMemory()
        let p1 = makeRow(start: 1000, end: 2140, kcal: 200, avgHr: 150, maxHr: 175, strain: 9.0)
        let p1Edited = makeRow(start: 1000, end: 2500, kcal: nil, avgHr: nil, maxHr: nil, strain: nil)
        let k1 = WorkoutKey(deviceId: device, startTs: 1000, sport: "soccer")

        try await store.upsertWorkouts([p1], deviceId: device)
        try await store.replaceWorkoutHeartRateFills([
            WorkoutHeartRateFillRow(key: k1, avgHr: 150, maxHr: 175, strain: 9.0, hrSource: "band",
                                    restingHrUsed: 55, coveredMinutes: 19, possibleMinutes: 19, updatedAtTs: 2200),
        ], keys: [k1])
        try await store.setWorkoutEnergySource(.computed, for: k1, at: 2200)

        try await store.replaceWorkoutParts(
            upserts: [WorkoutPartWrite(deviceId: device, row: p1Edited, clearHeartRateFill: true, energyAction: .clear)],
            groupId: "g1",
            groupKeys: [k1],
            removeLinkKeys: [],
            deleteWorkouts: []
        )

        let remainingFills = try await store.workoutHeartRateFills(deviceId: device, from: 0, to: 10_000)
        let remainingSources = try await store.workoutEnergySources(deviceId: device, from: 0, to: 10_000)
        let remainingKeys = try await store.workoutPartKeys(groupId: "g1")
        XCTAssertTrue(remainingFills.isEmpty)
        XCTAssertTrue(remainingSources.isEmpty)
        XCTAssertTrue(remainingKeys.isEmpty)
    }

    func testReplaceWorkoutPartsIsAllOrNothingOnFailure() async throws {
        let store = try await WhoopStore.inMemory()
        let p1 = makeRow(start: 1000, end: 2140, kcal: 200)
        let p2 = makeRow(start: 3160, end: 4480, kcal: 240)
        let p3 = makeRow(start: 5740, end: 6940, kcal: 210)
        let k1 = WorkoutKey(deviceId: device, startTs: p1.startTs, sport: p1.sport)
        let k2 = WorkoutKey(deviceId: device, startTs: p2.startTs, sport: p2.sport)
        let k3 = WorkoutKey(deviceId: device, startTs: p3.startTs, sport: p3.sport)

        try await store.upsertWorkouts([p1, p2], deviceId: device)
        try await store.replaceWorkoutParts(
            upserts: [], groupId: "g1", groupKeys: [k1, k2], removeLinkKeys: [], deleteWorkouts: [])

        try await store.dbWriter.write { db in
            try db.execute(sql: """
                CREATE TRIGGER fail_part_insert BEFORE INSERT ON workoutPart
                WHEN NEW.startTs = 5740
                BEGIN SELECT RAISE(ABORT, 'forced failure'); END
                """)
        }

        do {
            try await store.replaceWorkoutParts(
                upserts: [WorkoutPartWrite(deviceId: device, row: p3)],
                groupId: "g1",
                groupKeys: [k1, k3],
                removeLinkKeys: [k2],
                deleteWorkouts: [k2]
            )
            XCTFail("Expected trigger failure")
        } catch {}

        // Original two rows and links remain intact.
        let rows = try await store.workouts(deviceId: device, from: 0, to: 10_000, limit: 100)
        XCTAssertEqual(rows.map(\.startTs).sorted(), [1000, 3160])
        let keptKeys = try await store.workoutPartKeys(groupId: "g1")
        XCTAssertEqual(keptKeys, [k1, k2])
    }

    func testWorkoutPartsFromToIncludesWholeGroupAndDeleteGroupClearsAll() async throws {
        let store = try await WhoopStore.inMemory()
        let p1 = makeRow(start: 1000, end: 2000)
        let p2 = makeRow(start: 5000, end: 6000)
        let k1 = WorkoutKey(deviceId: device, startTs: p1.startTs, sport: p1.sport)
        let k2 = WorkoutKey(deviceId: device, startTs: p2.startTs, sport: p2.sport)

        try await store.upsertWorkouts([p1, p2], deviceId: device)
        try await store.replaceWorkoutHeartRateFills([
            WorkoutHeartRateFillRow(key: k1, avgHr: 150, maxHr: 170, strain: 8.0, hrSource: "band",
                                    restingHrUsed: 55, coveredMinutes: 16, possibleMinutes: 16, updatedAtTs: 2100),
        ], keys: [k1])
        try await store.setWorkoutEnergySource(.entered, for: k2, at: 6100)
        try await store.replaceWorkoutLaps([
            StoredWorkoutLap(index: 0, kind: "work", seconds: 60, meters: 0, skipped: false, targetZone: 4)
        ], key: k1)
        try await store.replaceWorkoutParts(
            upserts: [], groupId: "g1", groupKeys: [k1, k2], removeLinkKeys: [], deleteWorkouts: [])

        // Query touching only p2 still returns p1 too.
        let range = try await store.workoutParts(from: 4500, to: 7000)
        XCTAssertEqual(range, [k1: "g1", k2: "g1"])

        let deleted = try await store.deleteWorkoutPartGroup("g1")
        XCTAssertEqual(deleted, [k1, k2])
        let remainingRows = try await store.workouts(deviceId: device, from: 0, to: 10_000, limit: 100)
        let afterKeys = try await store.workoutPartKeys(groupId: "g1")
        let afterFills = try await store.workoutHeartRateFills(deviceId: device, from: 0, to: 10_000)
        let afterSources = try await store.workoutEnergySources(deviceId: device, from: 0, to: 10_000)
        let afterLaps = try await store.workoutLaps(key: k1)
        XCTAssertTrue(remainingRows.isEmpty)
        XCTAssertTrue(afterKeys.isEmpty)
        XCTAssertTrue(afterFills.isEmpty)
        XCTAssertTrue(afterSources.isEmpty)
        XCTAssertTrue(afterLaps.isEmpty)
    }

    func testDeleteWorkoutsRemovesWorkoutPart() async throws {
        let store = try await WhoopStore.inMemory()
        let p1 = makeRow(start: 1000, end: 2000)
        let p2 = makeRow(start: 3000, end: 4000)
        let k1 = WorkoutKey(deviceId: device, startTs: 1000, sport: "soccer")
        let k2 = WorkoutKey(deviceId: device, startTs: 3000, sport: "soccer")
        try await store.upsertWorkouts([p1, p2], deviceId: device)
        try await store.replaceWorkoutParts(
            upserts: [], groupId: "g1", groupKeys: [k1, k2], removeLinkKeys: [], deleteWorkouts: [])

        _ = try await store.deleteWorkouts(deviceId: device, sport: "soccer", from: 1000, to: 1000)
        let remaining = try await store.workoutPartKeys(groupId: "g1")
        XCTAssertEqual(remaining, [k2])
    }
}
