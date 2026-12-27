import XCTest
@testable import NoopCore
import StrandCore
import StrandTraining
import WhoopStore

/// The set and exercise menu of the Android logger goes through `training.changeDraft`: a set's kind, a duplicate,
/// a warm-up ramp, an exercise moved or skipped. The rules are the engine's (`WorkoutSetMenuTests`); this pins that
/// the core op reaches them with the arguments Kotlin sends.
final class CoreTrainingSetMenuTests: XCTestCase {
    private func draftWithTwoLifts() async throws -> (WhoopStore, WorkoutDraft) {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "active", registeredWhoopIds: [])
        var ids: [String] = []
        for title in ["Synthetic press", "Synthetic row"] {
            let created = await CoreTrainingLibrary.create(store: store, title: title, mode: "weight_reps",
                primary: "chest", equipment: "", instruction: "", unilateral: false)
            ids.append(try XCTUnwrap(created))
        }
        _ = await CoreTraining.startDraft(reader: reader, routineIds: [], dismissedWorkoutSpans: [])
        var draft: WorkoutDraft?
        for id in ids { draft = await CoreTraining.changeDraft(store: store, args: ["change": "addExercise", "exerciseId": id]) }
        return (store, try XCTUnwrap(draft))
    }

    func testAnExerciseMovesDownAndBack() async throws {
        let (store, start) = try await draftWithTwoLifts()
        let first = start.exercises[0]
        let moved = await CoreTraining.changeDraft(store: store,
            args: ["change": "moveExercise", "exercise": first.id.uuidString, "offset": 1])
        XCTAssertEqual(moved?.exercises.map(\.id), [start.exercises[1].id, first.id])
        let back = await CoreTraining.changeDraft(store: store,
            args: ["change": "moveExercise", "exercise": first.id.uuidString, "offset": -1])
        XCTAssertEqual(back?.exercises.map(\.id), start.exercises.map(\.id))
    }

    func testASetTakesAKindAndIsDuplicated() async throws {
        let (store, start) = try await draftWithTwoLifts()
        let exercise = start.exercises[0]
        let set = try XCTUnwrap(exercise.sets.first)
        let kind = await CoreTraining.changeDraft(store: store, args: ["change": "setKind", "exercise": exercise.id.uuidString,
            "set": set.id.uuidString, "phase": "work", "intensifier": "amrap"])
        XCTAssertEqual(kind?.exercises[0].sets.first?.intensifier, .amrap)
        let count = exercise.sets.count
        let copied = await CoreTraining.changeDraft(store: store, args: ["change": "duplicateSet",
            "exercise": exercise.id.uuidString, "set": set.id.uuidString])
        XCTAssertEqual(copied?.exercises[0].sets.count, count + 1)
    }

    func testADropSetSegmentHangsOnItsParent() async throws {
        let (store, start) = try await draftWithTwoLifts()
        let exercise = start.exercises[0]
        let set = try XCTUnwrap(exercise.sets.first)
        let out = await CoreTraining.changeDraft(store: store, args: ["change": "technique",
            "exercise": exercise.id.uuidString, "set": set.id.uuidString, "intensifier": "drop_set"])
        let segment = try XCTUnwrap(out?.exercises[0].sets[1])
        XCTAssertEqual(segment.parentSetId, set.id)
        XCTAssertEqual(segment.intensifier, .dropSet)
    }

    func testSkippingMovesTheFocusToTheNextExerciseWithOpenSets() async throws {
        let (store, start) = try await draftWithTwoLifts()
        let out = await CoreTraining.changeDraft(store: store,
            args: ["change": "skipExercise", "exercise": start.exercises[0].id.uuidString])
        XCTAssertEqual(out?.cursor?.exerciseId, start.exercises[1].id)
    }

    func testAMissingLoadGivesNoWarmup() async throws {
        let (store, start) = try await draftWithTwoLifts()
        let exercise = start.exercises[0]
        let out = await CoreTraining.changeDraft(store: store,
            args: ["change": "addWarmup", "exercise": exercise.id.uuidString])
        // A custom exercise with no history starts without a load, so there is nothing to ramp up from.
        XCTAssertEqual(out?.exercises[0].sets.count, exercise.sets.count)
    }
}
