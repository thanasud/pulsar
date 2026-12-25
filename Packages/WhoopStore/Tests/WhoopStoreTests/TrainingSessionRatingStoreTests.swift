import XCTest
import GRDB
@testable import WhoopStore

final class TrainingSessionRatingStoreTests: XCTestCase {
    func testRatingRoundTripPreservesWhenAndWhereItWasRecorded() async throws {
        let store = try await WhoopStore.inMemory()
        let rating = TrainingSessionRating(
            id: "session-rpe-100", sessionId: "session|abc", workoutStartTs: 100,
            ratedAtTs: 2_000, rpe: 8, sport: "Strength Training", source: "manual-session-rpe")
        try await store.upsertTrainingSessionRating(rating)

        let stored = try await store.trainingSessionRatings(from: 0, to: 500)
        XCTAssertEqual(stored, [rating])
    }

    func testLegacyLabBookRatingsMigrateWithoutInventingARatingTime() async throws {
        let queue = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(queue, upTo: "v61-native-training")
        try await queue.write { db in
            try db.execute(sql: """
                INSERT INTO labMarker
                  (id, deviceId, markerKey, category, day, takenAt, value, valueText, unit, source, note)
                VALUES ('session-rpe-100', 'training-load', 'session_rpe', 'trainingLoad',
                        '1970-01-01', 100, 7, 'session|legacy', 'RPE', 'manual-session-rpe', 'Run')
                """)
        }
        try WhoopStore.makeMigrator().migrate(queue)
        try await queue.read { db in
            let row = try XCTUnwrap(Row.fetchOne(db, sql: "SELECT * FROM trainingSessionRating"))
            XCTAssertEqual(row["workoutStartTs"] as Int, 100)
            XCTAssertNil(row["ratedAtTs"] as Int?)
            XCTAssertEqual(row["source"] as String, "manual-session-rpe")
        }
    }
    func testCanonicalEditsAndRemovalDoNotLeaveAnOlderRatingBehind() async throws {
        let store = try await WhoopStore.inMemory()
        for (id, start, source) in [("old-a", 100, "manual"), ("old-b", 101, "manual"), ("imported", 100, "imported")] {
            try await store.upsertTrainingSessionRating(.init(id: id, sessionId: "session-a", workoutStartTs: start,
                ratedAtTs: 200, rpe: 5, sport: "Run", source: source))
        }
        let edited = TrainingSessionRating(id: "new", sessionId: "session-a", workoutStartTs: 102,
            ratedAtTs: 300, rpe: 8, sport: "Run", source: "manual")
        let replaced = try await store.replaceTrainingSessionRating(edited)
        XCTAssertTrue(replaced)
        var rows = try await store.trainingSessionRatings(from: 0, to: 1_000)
        XCTAssertEqual(Set(rows.map(\.id)), ["new", "imported"])
        let removed = try await store.deleteTrainingSessionRatings(sessionId: "session-a", startTs: 102, source: "manual")
        XCTAssertTrue(removed)
        rows = try await store.trainingSessionRatings(from: 0, to: 1_000)
        XCTAssertEqual(rows.map(\.id), ["imported"])
    }

    func testAnIdCollisionDoesNotOverwriteAnotherCanonicalSession() async throws {
        let store = try await WhoopStore.inMemory()
        let previous = TrainingSessionRating(id: "shared-time", sessionId: "session-a", workoutStartTs: 100,
            ratedAtTs: 200, rpe: 5, sport: "Run", source: "manual")
        try await store.upsertTrainingSessionRating(previous)
        var different = previous; different.sessionId = "session-b"; different.rpe = 9
        let replaced = try await store.replaceTrainingSessionRating(different)
        XCTAssertFalse(replaced)
        let rows = try await store.trainingSessionRatings(from: 0, to: 1_000)
        XCTAssertEqual(rows, [previous])
    }

    func testRekeyTrainingSessionRatingCoversAllFourMoves() async throws {
        let store = try await WhoopStore.inMemory()
        let other = TrainingSessionRating(id: "other", sessionId: "session|other", workoutStartTs: 500,
                                          ratedAtTs: 900, rpe: 4, sport: "Walk",
                                          source: TrainingSessionRating.manualSource)
        try await store.upsertTrainingSessionRating(other)

        let r1 = TrainingSessionRating(id: "r1", sessionId: "session|old", workoutStartTs: 1000,
                                       ratedAtTs: 2000, rpe: 7, sport: "Soccer",
                                       source: TrainingSessionRating.manualSource)
        try await store.upsertTrainingSessionRating(r1)

        // 1. Single moved
        let moved1 = try await store.rekeyTrainingSessionRating(
            fromSessionId: "session|old", fromStartTs: 1000,
            toSessionId: "session|new", toStartTs: 1200)
        XCTAssertEqual(moved1, 1)
        var found = try await store.trainingSessionRatings(from: 0, to: 5000).first { $0.id == "r1" }
        XCTAssertEqual(found?.sessionId, "session|new")
        XCTAssertEqual(found?.workoutStartTs, 1200)

        // 2. Single becomes parts
        let moved2 = try await store.rekeyTrainingSessionRating(
            fromSessionId: "session|new", fromStartTs: 1200,
            toSessionId: "parts|g1", toStartTs: 1200)
        XCTAssertEqual(moved2, 1)
        found = try await store.trainingSessionRatings(from: 0, to: 5000).first { $0.id == "r1" }
        XCTAssertEqual(found?.sessionId, "parts|g1")
        XCTAssertEqual(found?.workoutStartTs, 1200)

        // 3. First part moved
        let moved3 = try await store.rekeyTrainingSessionRating(
            fromSessionId: "parts|g1", fromStartTs: 1200,
            toSessionId: "parts|g1", toStartTs: 1100)
        XCTAssertEqual(moved3, 1)
        found = try await store.trainingSessionRatings(from: 0, to: 5000).first { $0.id == "r1" }
        XCTAssertEqual(found?.sessionId, "parts|g1")
        XCTAssertEqual(found?.workoutStartTs, 1100)

        // 4. Parts become single
        let moved4 = try await store.rekeyTrainingSessionRating(
            fromSessionId: "parts|g1", fromStartTs: 1100,
            toSessionId: "session|single", toStartTs: 1100)
        XCTAssertEqual(moved4, 1)
        found = try await store.trainingSessionRatings(from: 0, to: 5000).first { $0.id == "r1" }
        XCTAssertEqual(found?.sessionId, "session|single")
        XCTAssertEqual(found?.workoutStartTs, 1100)

        // Unrelated rating stays untouched.
        let keptOther = try await store.trainingSessionRatings(from: 0, to: 5000).first { $0.id == "other" }
        XCTAssertEqual(keptOther, other)
    }


    /// An ordinary session's id is derived from its start and sport, so its rating is found by the start alone.
    func testRekeyFindsAnOrdinarySessionByItsStart() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertTrainingSessionRating(.init(id: "a", sessionId: "session|manual|1000|soccer", workoutStartTs: 1000,
                                                          ratedAtTs: 1, rpe: 7, sport: nil, source: TrainingSessionRating.manualSource))
        try await store.upsertTrainingSessionRating(.init(id: "b", sessionId: "parts|x", workoutStartTs: 1000,
                                                          ratedAtTs: 1, rpe: 5, sport: nil, source: TrainingSessionRating.manualSource))
        let moved = try await store.rekeyTrainingSessionRating(fromSessionId: nil, fromStartTs: 1000,
                                                               toSessionId: "parts|g1", toStartTs: 1000)
        XCTAssertEqual(moved, 1)
        let ratings = try await store.trainingSessionRatings(from: 0, to: 5000)
        XCTAssertEqual(ratings.first { $0.id == "a" }?.sessionId, "parts|g1")
        XCTAssertEqual(ratings.first { $0.id == "b" }?.sessionId, "parts|x")
        // A rating that already sits there counts as found, so no second one is moved onto it.
        let stays = try await store.rekeyTrainingSessionRating(fromSessionId: "parts|g1", fromStartTs: 1000,
                                                               toSessionId: "parts|g1", toStartTs: 1000)
        XCTAssertEqual(stays, 1)
    }
}
