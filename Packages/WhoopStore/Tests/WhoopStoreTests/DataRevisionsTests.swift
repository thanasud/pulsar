import XCTest
import GRDB
@testable import WhoopStore

final class DataRevisionsTests: XCTestCase {
    private func queue() throws -> (DatabaseQueue, DataRevisionObserver) {
        let db = try DatabaseQueue()
        try db.write { db in
            for table in ["sleepSession", "hrSample", "foodLogEntry", "hevyWorkout", "muscleRecoveryFeedback"] {
                try db.execute(sql: "CREATE TABLE \(table) (id INTEGER PRIMARY KEY, v INTEGER)")
            }
        }
        let observer = DataRevisionObserver()
        db.add(transactionObserver: observer, extent: .databaseLifetime)
        return (db, observer)
    }

    func testACommitBumpsOnlyTheKindsItWrote() throws {
        let (db, observer) = try queue()
        try db.write { db in
            try db.execute(sql: "INSERT INTO sleepSession (v) VALUES (1)")
            try db.execute(sql: "INSERT INTO sleepSession (v) VALUES (2)")
            try db.execute(sql: "INSERT INTO foodLogEntry (v) VALUES (3)")
        }
        var expected = DataRevisions()
        expected.sleep = 1
        expected.food = 1
        XCTAssertEqual(observer.revisions, expected, "one bump per kind and commit, however many rows")
    }

    func testRawStreamsAndRollbacksCountNothing() throws {
        let (db, observer) = try queue()
        try db.write { db in try db.execute(sql: "INSERT INTO hrSample (v) VALUES (1)") }
        XCTAssertEqual(observer.revisions, DataRevisions())
        try? db.write { db in
            try db.execute(sql: "INSERT INTO hevyWorkout (v) VALUES (1)")
            throw DatabaseError(resultCode: .SQLITE_ABORT)
        }
        XCTAssertEqual(observer.revisions, DataRevisions())
    }

    func testAKeyMovesOnlyWithItsOwnKinds() throws {
        let (db, observer) = try queue()
        let before = observer.revisions.key(.strength, .soreness)
        try db.write { db in try db.execute(sql: "INSERT INTO sleepSession (v) VALUES (1)") }
        XCTAssertEqual(observer.revisions.key(.strength, .soreness), before)
        try db.write { db in try db.execute(sql: "INSERT INTO muscleRecoveryFeedback (v) VALUES (1)") }
        XCTAssertNotEqual(observer.revisions.key(.strength, .soreness), before)
    }

    func testDerivedJournalTablesCountAndRawSleepStatesDoNot() {
        XCTAssertEqual(DataRevisions.kind(ofTable: "behaviourEffect"), .journal)
        XCTAssertEqual(DataRevisions.kind(ofTable: "hiddenPattern"), .journal)
        XCTAssertEqual(DataRevisions.kind(ofTable: "patternExperiment"), .journal)
        XCTAssertNil(DataRevisions.kind(ofTable: "sleepStateSample"))
    }

    func testTableKinds() {
        XCTAssertEqual(DataRevisions.kind(ofTable: "foodMealItem"), .food)
        XCTAssertEqual(DataRevisions.kind(ofTable: "liftSet"), .strength)
        XCTAssertEqual(DataRevisions.kind(ofTable: "trainingWorkoutSet"), .strength)
        XCTAssertEqual(DataRevisions.kind(ofTable: "workoutSourceMetadata"), .workouts)
        XCTAssertEqual(DataRevisions.kind(ofTable: "whoopEnergyBucket"), .energy)
        XCTAssertEqual(DataRevisions.kind(ofTable: "dailyMetric"), .daily)
        XCTAssertNil(DataRevisions.kind(ofTable: "rrInterval"))
        XCTAssertNil(DataRevisions.kind(ofTable: "cursors"))
    }

    func testTheRunningWorkoutCountsAsNoKindAndFinishedOnesAsStrength() {
        XCTAssertNil(DataRevisions.kind(ofTable: "trainingWorkoutDraft"))
        for table in ["trainingWorkout", "trainingWorkoutExercise", "trainingWorkoutSet"] {
            XCTAssertEqual(DataRevisions.kind(ofTable: table), .strength, table)
        }
    }

    func testTheStoreCountsItsOwnWrites() async throws {
        let store = try await WhoopStore.inMemory()
        let before = store.dataRevisions
        try await store.saveMuscleRecoveryFeedback(.init(muscleGroup: .chest, ts: 1_000, feeling: 1))
        XCTAssertEqual(store.dataRevisions.soreness, before.soreness + 1)
        XCTAssertEqual(store.dataRevisions.sleep, before.sleep)
    }
}
