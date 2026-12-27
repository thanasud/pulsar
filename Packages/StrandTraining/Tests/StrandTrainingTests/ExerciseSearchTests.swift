import XCTest
@testable import StrandTraining

/// Finding exercises by abbreviation, in any word order and with typos, against the shipped catalogue (S2.5), and the
/// endurance template's own ids (S2.6).
final class ExerciseSearchTests: XCTestCase {
    private static let catalog = (BundledExerciseCatalog.exercises)
    private func titles(_ query: String) -> [String] { ExerciseSearch.ranked(query, in: Self.catalog, limit: 5).map(\.title) }

    override func tearDown() { ExerciseTitles.reset() }

    func testAbbreviationsFindTheirExercise() {
        XCTAssertEqual(titles("db rdl").first, "Dumbbell Romanian Deadlift")
        XCTAssertEqual(titles("bb bench press").first, "Barbell Bench Press")
        XCTAssertTrue(titles("pullup").first?.contains("Pull-Up") == true, "\(titles("pullup"))")
    }

    func testAnyOrderAndTheShortestNameFirst() {
        XCTAssertEqual(titles("press bench barbell").first, "Barbell Bench Press")
        XCTAssertEqual(titles("dumbbell squat").first, "Dumbbell Squat")
    }

    func testATypoStillFindsItAndOnlyWhenNothingElseDoes() {
        XCTAssertEqual(titles("barbell benhc press").first, "Barbell Bench Press")
        XCTAssertTrue(titles("romanain deadlfit").first?.contains("Romanian Deadlift") == true)
        XCTAssertEqual(titles("xqzw"), [])
        XCTAssertTrue(titles("squat").allSatisfy { $0.localizedCaseInsensitiveContains("squat") })
    }

    func testWhatTheWearerTrainsWinsBetweenEquals() {
        let all = ExerciseSearch.ranked("squat", in: Self.catalog, limit: 40)
        let picked = all[20]
        let again = ExerciseSearch.ranked("squat", in: Self.catalog, recent: [picked.id], limit: 40)
        XCTAssertLessThan(again.firstIndex { $0.id == picked.id }!, 20)
    }

    func testTheFilterLearnsAbbreviationsAndOrderButNoTypos() {
        let bench = TrainingExercise(id: "x", title: "Barbell Bench Press", mode: .weightReps, equipmentIds: ["barbell"])
        XCTAssertTrue(ExerciseTitles.matches(bench, query: "press bench"))
        XCTAssertTrue(ExerciseTitles.matches(bench, query: "bb bench"))
        XCTAssertTrue(ExerciseTitles.matches(bench, query: "ell Ben"), "what matched before still does")
        XCTAssertFalse(ExerciseTitles.matches(bench, query: "db bench"))
        XCTAssertFalse(ExerciseTitles.matches(bench, query: "benhc"))
        XCTAssertFalse(ExerciseTitles.matches(bench, query: "-"))
    }

    func testDistancesCountASwapAsOne() {
        XCTAssertEqual(ExerciseSearch.editDistance("benhc", "bench", limit: 2), 1)
        XCTAssertEqual(ExerciseSearch.editDistance("squad", "squat", limit: 1), 1)
        XCTAssertGreaterThan(ExerciseSearch.editDistance("press", "bench", limit: 2), 2)
    }

    // MARK: Endurance strength

    func testEveryExerciseOfTheEnduranceTemplateShips() {
        let ids = Set(Self.catalog.map(\.id))
        XCTAssertEqual(EnduranceStrength.allIds.subtracting(ids), [])
    }

    func testThePhasesOfASeason() {
        XCTAssertEqual([nil, 200, 100, 50, 14, 7, 0].map(EnduranceStrength.phase(daysToRace:)),
                       [.base, .base, .build, .specific, .taper, .raceWeek, .raceWeek])
        XCTAssertEqual(EnduranceStrength.prescription(.running, phase: .raceWeek).sessionsPerWeek, 0)
        XCTAssertEqual(EnduranceStrength.prescription(.cycling, phase: .build).jumpSets, 0)
        XCTAssertGreaterThan(EnduranceStrength.prescription(.running, phase: .build).jumpSets, 0)
    }

    func testTheTemplateMakesOrdinaryRoutines() throws {
        let library = Dictionary(uniqueKeysWithValues: Self.catalog.map { ($0.id, $0) })
        for sport in EnduranceStrength.Sport.allCases {
            for gear in EnduranceStrength.Gear.allCases {
                let two = EnduranceStrength.routines(sport, phase: .build, gear: gear, library: library, titles: ["A", "B"], now: 1)
                XCTAssertEqual(two.map(\.title), ["A", "B"])
                XCTAssertTrue(two.allSatisfy { $0.exercises.count >= 4 }, "\(sport) \(gear)")
                if gear == .none {
                    let needs = two.flatMap(\.exercises).flatMap { library[$0.exerciseId]!.equipmentIds }
                    XCTAssertEqual(Set(needs), ["bodyweight"], "\(sport)")
                }
            }
            XCTAssertEqual(EnduranceStrength.mobilityRoutine(sport, library: library, title: "", now: 1).exercises.count, 5)
        }
        let build = EnduranceStrength.routines(.running, phase: .build, gear: .gym, library: library, titles: [], now: 1)[0]
        XCTAssertEqual(build.exercises[1].sets.map(\.repsMax), [6, 6, 6])
        XCTAssertEqual(EnduranceStrength.routines(.running, phase: .raceWeek, gear: .gym, library: library, titles: [], now: 1), [])
    }
}
