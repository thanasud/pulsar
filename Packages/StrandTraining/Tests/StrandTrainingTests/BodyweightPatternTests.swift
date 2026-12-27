import XCTest
@testable import StrandTraining

/// Without equipment a planned session has something for the legs, and the added movements change no credit.
final class BodyweightPatternTests: XCTestCase {
    func testEveryNamedExerciseExistsNeedsNothingAndKeepsItsMuscles() throws {
        let byId = Dictionary(BundledExerciseCatalog.exercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, pattern) in TrainingMuscleProjection.bodyweightPatterns {
            let exercise = try XCTUnwrap(byId[id], id)
            XCTAssertEqual(exercise.equipmentIds, ["bodyweight"], id)
            let anatomy = try XCTUnwrap(TrainingMuscleProjection.anatomy(for: exercise))
            XCTAssertEqual(anatomy.movementPattern, pattern, id)
            XCTAssertEqual(anatomy.primaryMuscleIds, [try XCTUnwrap(exercise.primaryMuscleId)], id)
            XCTAssertEqual(Set(anatomy.secondaryMuscleIds), Set(exercise.secondaryMuscleIds), id)
            XCTAssertEqual(anatomy.confidence, .sourceFallback, "\(id): never ahead of a reviewed exercise")
        }
    }
}
