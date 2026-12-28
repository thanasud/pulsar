import XCTest
@testable import StrandTraining

final class ExerciseDisplayNameTests: XCTestCase {
    override func tearDown() {
        ExerciseTitles.reset()
        ExerciseDisplayName.resetCache()
        super.tearDown()
    }

    func testLeverBecomesMachineButFrontAndBackLeverStay() {
        XCTAssertEqual(ExerciseDisplayName.clean("Lever Chest Press"), "Machine Chest Press")
        XCTAssertEqual(ExerciseDisplayName.clean("Lever Alternate Leg Press"), "Machine Alternate Leg Press")
        XCTAssertEqual(ExerciseDisplayName.clean("Front Lever"), "Front Lever")
        XCTAssertEqual(ExerciseDisplayName.clean("Front Lever Reps"), "Front Lever Reps")
        XCTAssertEqual(ExerciseDisplayName.clean("Back Lever"), "Back Lever")
    }

    func testVersionAndSexSuffixesAreStripped() {
        XCTAssertEqual(ExerciseDisplayName.clean("Barbell Rear Lunge V. 2"), "Barbell Rear Lunge")
        XCTAssertEqual(ExerciseDisplayName.clean("Barbell Upright Row V. 3"), "Barbell Upright Row")
        XCTAssertEqual(ExerciseDisplayName.clean("Basic Toe Touch (Male)"), "Basic Toe Touch")
        XCTAssertEqual(ExerciseDisplayName.clean("Dumbbell Reverse Grip Row (Female)"), "Dumbbell Reverse Grip Row")
        XCTAssertEqual(ExerciseDisplayName.clean("Ez Barbell Spider Curl"), "EZ Barbell Spider Curl")
    }

    func testEveryBundledShownNameIsUniquePerEquipmentAndKeysAreUnchanged() {
        let exercises = TrainingStarterCatalog.exercises + BundledExerciseCatalog.exercises
        let keysBefore = exercises.map { ($0.id, ExerciseIdentity.key($0)) }
        let names = ExerciseDisplayName.map(for: exercises)

        var seen = Set<String>()
        for exercise in exercises {
            let shown = names[exercise.id] ?? ""
            XCTAssertFalse(shown.isEmpty, exercise.id)
            XCTAssertFalse(shown.hasPrefix("Lever "), "\(exercise.id): \(shown)")
            let bucket = "\(shown.lowercased())|\(exercise.equipmentIds.sorted().joined(separator: ","))"
            XCTAssertTrue(seen.insert(bucket).inserted, "duplicate shown name per equipment: \(bucket) for \(exercise.id)")
        }

        let keysAfter = exercises.map { ($0.id, ExerciseIdentity.key($0)) }
        XCTAssertEqual(keysBefore.map(\.0), keysAfter.map(\.0))
        XCTAssertEqual(keysBefore.map(\.1), keysAfter.map(\.1))
    }

    func testTheStarterEntryKeepsTheBareNameAndEnglishListsSortByShownName() {
        ExerciseDisplayName.resetCache()
        XCTAssertEqual(ExerciseDisplayName.title(id: "noop:barbell-curl", english: "Barbell Curl"), "Barbell Curl")
        ExerciseTitles.languageTag = "en"
        let list = [("exdb:1", "Landmine Press"), ("exdb:2", "Lever Row"), ("exdb:3", "Lunge")].map {
            TrainingExercise(id: $0.0, title: $0.1, mode: .weightReps, source: .exerciseDB)
        }
        XCTAssertEqual(ExerciseTitles.sortedByShownTitle(list).map(\.id), ["exdb:1", "exdb:3", "exdb:2"])
    }

    func testDuplicateChestPressEntriesAreToldApart() {
        let first = ExerciseDisplayName.title(id: "exdb:0576", english: "Lever Chest Press")
        let second = ExerciseDisplayName.title(id: "exdb:0577", english: "Lever Chest Press")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(Set([first, second]), Set(["Machine Chest Press", "Machine Chest Press (2)"]))
    }

    func testSearchFindsBothOldAndNewName() {
        ExerciseTitles.languageTag = "en"
        let press = TrainingExercise(id: "exdb:0576", title: "Lever Chest Press", mode: .weightReps,
                                     primaryMuscleId: "chest", equipmentIds: ["machine"], source: .exerciseDB)
        XCTAssertTrue(ExerciseTitles.matches(press, query: "lever chest press"))
        XCTAssertTrue(ExerciseTitles.matches(press, query: "machine chest press"))
        XCTAssertFalse(ExerciseSearch.ranked("machine chest press", in: [press]).isEmpty)
        XCTAssertFalse(ExerciseSearch.ranked("lever chest press", in: [press]).isEmpty)
    }

    func testCustomAndImportedExercisesKeepTheirStoredTitle() {
        let custom = TrainingExercise(id: "user:1", title: "Lever My Own V. 2", mode: .weightReps, source: .user)
        let imported = TrainingExercise(id: "imp:1", title: "Lever Imported (Male)", mode: .weightReps, source: .imported)
        XCTAssertEqual(ExerciseTitles.title(custom, languageTag: "en"), "Lever My Own V. 2")
        XCTAssertEqual(ExerciseTitles.title(imported, languageTag: "en"), "Lever Imported (Male)")
    }
}
