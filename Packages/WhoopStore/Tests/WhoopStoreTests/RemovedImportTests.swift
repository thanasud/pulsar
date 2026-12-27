import GRDB
import XCTest
@testable import WhoopStore

/// An imported workout the wearer removed stays away (DX23876/noop#73).
final class RemovedImportTests: XCTestCase {
    private func row(_ start: Int, _ sport: String, source: String) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 1_800, sport: sport, source: source, durationS: 1_800,
                   energyKcal: 100, avgHr: 120, maxHr: 150, strain: nil, distanceM: nil, zonesJSON: nil,
                   notes: nil, steps: nil)
    }

    func testARemovedImportDoesNotComeBackUnderAnySport() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertWorkouts([row(1_000, "Walking", source: "apple-health"),
                                            row(1_500, "Running", source: "apple-health")], deviceId: "apple-health")
        let removed = try await store.removeImportedWorkout(deviceId: "apple-health", startTs: 1_000)
        XCTAssertTrue(removed)
        _ = try await store.upsertWorkouts([row(1_000, "Walking", source: "apple-health"),
                                            row(1_000, "Hiking", source: "apple-health"),
                                            row(1_500, "Running", source: "apple-health")], deviceId: "apple-health")
        let left = try await store.workouts(deviceId: "apple-health", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(left.map(\.sport), ["Running"], "the overlapping session with another start stays")
    }

    func testTheSameStartFromAnotherSourceStays() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertWorkouts([row(1_000, "Walking", source: "apple-health")], deviceId: "apple-health")
        _ = try await store.removeImportedWorkout(deviceId: "apple-health", startTs: 1_000)
        _ = try await store.upsertWorkouts([row(1_000, "Walking", source: "manual")], deviceId: "my-whoop")
        let own = try await store.workouts(deviceId: "my-whoop", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(own.count, 1)
    }

    func testAWhoopImportCannotBeRemoved() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertWorkouts([row(1_000, "Walking", source: "whoop")], deviceId: "my-whoop")
        let removed = try await store.removeImportedWorkout(deviceId: "my-whoop", startTs: 1_000)
        XCTAssertFalse(removed)
        let kept = try await store.workouts(deviceId: "my-whoop", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(kept.count, 1)
    }

    func testAnImportedActivityFileCanBeRemovedAndStaysAwayOnReimport() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertWorkouts([row(1_000, "Cycling", source: "activity-file")], deviceId: "activity-file")
        let removed = try await store.removeImportedWorkout(deviceId: "activity-file", startTs: 1_000)
        XCTAssertTrue(removed)
        _ = try await store.upsertWorkouts([row(1_000, "Cycling", source: "activity-file")], deviceId: "activity-file")
        let left = try await store.workouts(deviceId: "activity-file", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(left, [], "importing the same file again does not bring the session back")
    }

    private func lift(_ id: String, _ start: Int, _ source: StrengthDataSource) -> HevyWorkout {
        HevyWorkout(id: id, title: "Push", routineId: nil, notes: nil, startTs: start, endTs: start + 1_800,
                    updatedAtTs: start, createdAtTs: start,
                    exercises: [HevyExercise(index: 0, title: "Bench Press", templateId: nil, supersetId: nil, notes: nil,
                                             sets: [HevySet(index: 0, type: .normal, weightKg: 60, reps: 8, distanceM: nil,
                                                            durationS: nil, rpe: nil, customMetric: nil)])],
                    source: source)
    }

    /// A session logged in Hevy as a test could only be copied, never deleted.
    func testAHevySessionLeavesWithItsSetsAndNoSyncBringsItBack() async throws {
        let store = try await WhoopStore.inMemory()
        func sync() async throws {
            _ = try await store.applyHevyImport(
                [lift("a", 1_000, .hevyAPI), lift("b", 9_000, .hevyAPI)],
                rows: [row(1_000, "Strength Training", source: "hevy"), row(9_000, "Strength Training", source: "hevy")],
                metadata: [("a", 1_000), ("b", 9_000)].map {
                    WorkoutSourceMetadataRow(componentKey: "hevy|\($0.0)", source: "hevy", startTs: $0.1,
                                             sport: "Strength Training", externalId: $0.0, sourceBundleId: nil,
                                             rawActivityType: nil, activitiesJSON: nil, updatedAtTs: 1)
                })
        }
        try await sync()
        let removed = try await store.removeImportedWorkout(deviceId: "hevy", startTs: 1_000)
        XCTAssertTrue(removed)
        try await sync()
        let rows = try await store.workouts(deviceId: "hevy", from: 0, to: 20_000, limit: 10)
        XCTAssertEqual(rows.map(\.startTs), [9_000])
        let sessions = try await store.strengthWorkouts(from: 0, to: 20_000)
        XCTAssertEqual(sessions.map(\.id), ["b"], "its sets leave the muscle map and the records too")
        let orphans = try await store.registryWriter.read { db in
            try Int.fetchOne(db, sql: """
                SELECT (SELECT COUNT(*) FROM hevySet WHERE workoutId = 'a')
                     + (SELECT COUNT(*) FROM workoutSourceMetadata WHERE componentKey = 'hevy|a')
                """)
        }
        XCTAssertEqual(orphans, 0)
    }

    /// The same session from a file and from the account is listed once; deleting it must not bring up the other half.
    func testASessionHeldByBothStrengthLanesLeavesBoth() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.applyHevyImport([lift("a", 1_000, .hevyAPI)],
                                            rows: [row(1_000, "Strength Training", source: "hevy")], metadata: [])
        let file = ([lift("csv", 1_000, .hevyCSV)], [row(1_000, "Strength Training", source: "lifting")])
        try await store.upsertLiftingHistory(file.0, rows: file.1)
        _ = try await store.removeImportedWorkout(deviceId: "lifting", startTs: 1_000)
        try await store.upsertLiftingHistory(file.0, rows: file.1)
        for lane in ["hevy", "lifting"] {
            let left = try await store.workouts(deviceId: lane, from: 0, to: 10_000, limit: 10)
            XCTAssertEqual(left, [], lane)
        }
        let sessions = try await store.strengthWorkouts(from: 0, to: 10_000)
        XCTAssertEqual(sessions, [])
    }

    func testDeletingAnImportKeepsASessionLoggedInNoopAtTheSameStart() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertStrengthWorkouts([lift("own", 1_000, .noopNative), lift("csv", 1_000, .hevyCSV)])
        _ = try await store.upsertWorkouts([row(1_000, "Strength Training", source: "lifting")], deviceId: "lifting")
        _ = try await store.removeImportedWorkout(deviceId: "lifting", startTs: 1_000)
        let left = try await store.strengthWorkouts(from: 0, to: 10_000)
        XCTAssertEqual(left.map(\.id), ["own"])
    }

    func testAHealthConnectImportNeitherStoresNorReportsARemovedSession() async throws {
        let store = try await WhoopStore.inMemory()
        let input: [String: [HealthConnectRows.Row]] = ["workout": [[
            "deviceId": "health-connect".databaseValue, "startTs": 1_000.databaseValue, "sport": "Walking".databaseValue,
            "endTs": 2_800.databaseValue, "source": "health-connect".databaseValue]]]
        let first = try await HealthConnectRows.store(input, in: store.registryWriter)
        XCTAssertEqual(first["workout"]?.count, 1)
        _ = try await store.removeImportedWorkout(deviceId: "health-connect", startTs: 1_000)
        let again = try await HealthConnectRows.store(input, in: store.registryWriter)
        XCTAssertNil(again["workout"])
        let left = try await store.workouts(deviceId: "health-connect", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(left, [])
    }
}
