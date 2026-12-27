import XCTest
@testable import StrandTraining

/// The one resolver for how an exercise is done (`ExerciseInstructions`) and the tables that ship.
final class ExerciseInstructionsTests: XCTestCase {
    private var english: [String: [String]] { ExerciseInstructions.table(code: "en") }

    func testEveryLanguageCoversTheSameExercisesWithAsManySteps() {
        XCTAssertGreaterThan(english.count, 80)
        for code in ExerciseInstructions.tableCodes {
            let table = ExerciseInstructions.table(code: code)
            XCTAssertEqual(Set(table.keys), Set(english.keys), code)
            for (id, steps) in table {
                XCTAssertEqual(steps.count, english[id]?.count, "\(code) \(id)")
                XCTAssertTrue(steps.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }, "\(code) \(id)")
            }
        }
    }

    func testATableOnlyNamesExercisesTheAppShips() {
        let known = Set(BundledExerciseCatalog.exercises.map(\.id)).union(TrainingStarterCatalog.exercises.map(\.id))
        XCTAssertEqual(Set(english.keys).subtracting(known), [])
        XCTAssertEqual(Set(TrainingStarterCatalog.exercises.map(\.id)).subtracting(english.keys), [], "a starter without steps")
    }

    func testTheLanguageDecidesAndEnglishIsTheFallback() throws {
        let starter = try XCTUnwrap(TrainingStarterCatalog.exercises.first)
        let german = ExerciseInstructions.steps(starter, languageTag: "de-AT")
        XCTAssertEqual(german, ExerciseInstructions.table(code: "de")[starter.id])
        XCTAssertNotEqual(german, english[starter.id])
        XCTAssertEqual(ExerciseInstructions.steps(starter, languageTag: "ja"), english[starter.id])
    }

    func testTheWearersOwnTextStays() {
        let id = english.keys.sorted()[0]
        let own = TrainingExercise(id: id, title: "Mine", mode: .weightReps, instructions: ["My way."], source: .user)
        XCTAssertEqual(ExerciseInstructions.steps(own, languageTag: "de"), ["My way."])
        let other = TrainingExercise(id: "exdb:none", title: "Other", mode: .weightReps, instructions: ["As written."],
                                     source: .exerciseDB)
        XCTAssertEqual(ExerciseInstructions.steps(other, languageTag: "de"), ["As written."])
    }
}
