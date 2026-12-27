import XCTest
@testable import StrandCore
import StrandTraining

/// The reader under the coach's door into the Training Studio: each scalar it accepts, each spelling it forgives
/// and the path-prefixed problem it reports instead, collecting every problem rather than stopping at the first.
final class StudioCoachReaderTests: XCTestCase {

    private func reader() -> StudioCoachReader {
        StudioCoachReader(catalog: TrainingStarterCatalog.exercises,
                          defaults: StudioCoachBridge.Defaults(today: "2026-12-10"))
    }

    func testNumbersComeFromIntsDoublesAndTrimmedStringsButNeverFromNonFiniteValues() {
        let r = reader()
        XCTAssertEqual(r.number(3), 3)
        XCTAssertEqual(r.number(2.5), 2.5)
        XCTAssertEqual(r.number(" 7.25 "), 7.25)
        XCTAssertNil(r.number(Double.nan))
        XCTAssertNil(r.number(Double.infinity))
        XCTAssertNil(r.number("inf"))
        XCTAssertNil(r.number("seven"))
        XCTAssertNil(r.number(true))
        XCTAssertEqual(r.errors, [], "number() only reads; it reports nothing")
    }

    func testStringsAreTrimmedAndBlankIsAbsent() {
        let r = reader()
        XCTAssertEqual(r.string("  squat \n"), "squat")
        XCTAssertNil(r.string("   "))
        XCTAssertNil(r.string(5))
    }

    func testRangesReportThePathTheValueAndTheBounds() {
        let r = reader()
        XCTAssertEqual(r.double(1.5, "a", in: 0...2), 1.5)
        XCTAssertNil(r.double(3, "b", in: 0...2))
        XCTAssertNil(r.double("x", "c", in: 0...2))
        XCTAssertNil(r.double(nil, "d", in: 0...2))
        XCTAssertNil(r.double(NSNull(), "e", in: 0...2, required: true))
        XCTAssertEqual(r.errors, ["b: 3 is outside 0...2", "c: expected a number", "e: missing"],
                       "an absent optional value is no problem; an absent required one is")
    }

    func testWholeNumbersRoundAndKeepTheirRange() {
        let r = reader()
        XCTAssertEqual(r.int(4.4, "sets", in: 1...10), 4)
        XCTAssertEqual(r.int("6", "reps", in: 1...30), 6)
        XCTAssertNil(r.int(0, "sets", in: 1...10))
        XCTAssertNil(r.int(nil, "rir", in: 0...5, required: true))
        XCTAssertEqual(r.errors, ["sets: 0 is outside 1...10", "rir: missing"])
    }

    func testBooleansAcceptTheUsualWordsAndNothingElse() {
        let r = reader()
        XCTAssertEqual(r.bool(true), true)
        XCTAssertEqual(r.bool("Yes"), true)
        XCTAssertEqual(r.bool("1"), true)
        XCTAssertEqual(r.bool("no"), false)
        XCTAssertEqual(r.bool("FALSE"), false)
        XCTAssertNil(r.bool("maybe"))
        XCTAssertNil(r.bool(1))
    }

    func testListsAndObjectsNameWhatWasExpected() {
        let r = reader()
        XCTAssertEqual(r.array([1, 2], "days")?.count, 2)
        XCTAssertNil(r.array(nil, "days"))
        XCTAssertNil(r.array(nil, "goals", required: true))
        XCTAssertNil(r.array("monday", "days"))
        XCTAssertNil(r.object([1], "goals[0]"))
        XCTAssertEqual(r.errors, ["goals: missing", "days: expected a list", "goals[0]: expected an object"])
    }

    func testClockTimesReadHoursAndMinutesOrMinutesAfterMidnight() {
        let r = reader()
        XCTAssertEqual(r.clock("18:00", "start"), 18 * 60)
        XCTAssertEqual(r.clock(" 6 : 05 ", "start"), 6 * 60 + 5)
        XCTAssertEqual(r.clock(90, "start"), 90)
        XCTAssertNil(r.clock(nil, "start"), "no time is no problem")
        XCTAssertNil(r.clock("24:00", "start"))
        XCTAssertNil(r.clock("7pm", "start"))
        XCTAssertNil(r.clock(1440, "start"))
        XCTAssertEqual(r.errors, Array(repeating: "start: expected a time \"HH:mm\"", count: 3))
    }

    func testDurationsReadSecondsMinutesAndHours() {
        let r = reader()
        XCTAssertEqual(r.duration(45, "rest_s"), 45)
        XCTAssertEqual(r.duration("2:00", "rest"), 120)
        XCTAssertEqual(r.duration("1:55:00", "target_time"), 6_900)
        XCTAssertNil(r.duration("1:2:3:4", "rest"))
        XCTAssertNil(r.duration(0, "rest"), "a zero duration is no duration")
        XCTAssertNil(r.duration("-1:00", "rest"))
        XCTAssertEqual(r.errors.count, 3)
        XCTAssertTrue(r.errors.allSatisfy { $0 == "rest: expected a duration \"m:ss\" or seconds" }, "\(r.errors)")
    }

    func testWeekdaysTakeNamesShortNamesAndNumbers() {
        let r = reader()
        XCTAssertEqual(r.weekday("Monday", "d"), .monday)
        XCTAssertEqual(r.weekday("thurs", "d"), .thursday)
        XCTAssertEqual(r.weekday("SUN", "d"), .sunday)
        XCTAssertEqual(r.weekday(TrainingWeekday.friday.rawValue, "d"), .friday)
        XCTAssertNil(r.weekday(nil, "d", required: false))
        XCTAssertNil(r.weekday("someday", "d"))
        XCTAssertNil(r.weekday(nil, "e"))
        XCTAssertEqual(r.errors, ["d: unknown weekday someday; monday ... sunday", "e: missing; monday ... sunday"])
    }

    func testDaysMustBeRealCalendarDates() {
        let r = reader()
        XCTAssertEqual(r.day("2026-12-14", "start_day"), "2026-12-14")
        XCTAssertNil(r.day(nil, "start_day"))
        XCTAssertNil(r.day("2026-13-01", "a"), "the calendar would roll this into January 2027")
        XCTAssertNil(r.day("14.12.2026", "b"))
        XCTAssertNil(r.day(20261214, "c"))
        XCTAssertEqual(r.errors, ["a: \"2026-13-01\" is not a date yyyy-MM-dd",
                                  "b: \"14.12.2026\" is not a date yyyy-MM-dd",
                                  "c: expected a date yyyy-MM-dd"])
    }

    func testFixedOptionsForgiveCaseSpacingAndAliasesAndListTheChoicesOtherwise() {
        let r = reader()
        XCTAssertEqual(StudioCoachReader.folded("Weight_Loss -1"), "weightloss1")
        XCTAssertEqual(r.pick(StudioEffort.self, "VO2 max", "effort", aliases: StudioCoachReader.effortAliases), .hard)
        XCTAssertEqual(r.pick(PlannedDay.Family.self, "Ride", "family", aliases: StudioCoachReader.familyAliases),
                       .cycling)
        XCTAssertEqual(r.pick(PlanIntent.Place.self, "outdoors", "place", aliases: StudioCoachReader.placeAliases),
                       .outside)
        let first = StudioEffort.allCases[0]
        XCTAssertEqual(r.pick(StudioEffort.self, first.rawValue.uppercased(), "effort"), first)
        XCTAssertEqual(r.errors, [])

        XCTAssertNil(r.pick(StudioEffort.self, "brutal", "effort"))
        XCTAssertNil(r.pick(StudioEffort.self, 3, "effort"))
        XCTAssertNil(r.pick(StudioEffort.self, nil, "effort", required: true))
        let choices = StudioEffort.allCases.map(\.rawValue).joined(separator: ", ")
        XCTAssertEqual(r.errors, ["effort: unknown value \"brutal\"; one of \(choices)",
                                  "effort: expected one of \(choices)",
                                  "effort: missing; one of \(choices)"])
    }

    func testPickedListsDropDuplicatesAndReportEachBadEntryByIndex() {
        let r = reader()
        let all = PlannedDay.Family.allCases
        let picked = r.picks(PlannedDay.Family.self, ["run", all[0].rawValue, "run", "chess"], "families",
                             aliases: StudioCoachReader.familyAliases)
        XCTAssertEqual(picked, all[0] == .running ? [.running] : [.running, all[0]])
        XCTAssertEqual(r.errors.count, 1)
        XCTAssertTrue(r.errors[0].hasPrefix("families[3]: unknown value \"chess\""), r.errors[0])
    }

    func testExerciseIdsMustComeFromTheWearersCatalogue() {
        let r = reader()
        let known = TrainingStarterCatalog.exercises[0].id
        XCTAssertEqual(r.exerciseId(" \(known) ", "exercises[0].exercise_id"), known)
        XCTAssertNil(r.exerciseId("noop:made-up-lift", "exercises[1].exercise_id"))
        XCTAssertNil(r.exerciseId(nil, "exercises[2].exercise_id"))
        XCTAssertNil(r.exerciseId(nil, "exercises[3].exercise_id", required: false))
        XCTAssertEqual(r.errors, [
            "exercises[1].exercise_id: \"noop:made-up-lift\" is not an exercise id in the wearer's catalogue; "
                + "take ids only from find_exercises",
            "exercises[2].exercise_id: missing; take the id from find_exercises",
        ])
    }

    func testAnEmptyPathReportsTheBareMessageAndNotesStayApartFromErrors() {
        let r = reader()
        r.fail("", "the plan has no sessions")
        r.note("goals: only the first 3 are kept")
        XCTAssertEqual(r.errors, ["the plan has no sessions"])
        XCTAssertEqual(r.notes, ["goals: only the first 3 are kept"])
    }

    func testTheIdentityKeysCoverEveryCatalogueId() {
        let catalog = TrainingStarterCatalog.exercises
        let r = reader()
        XCTAssertEqual(Set(r.keyById.keys), Set(catalog.map(\.id)))
        XCTAssertEqual(r.catalogIds, Set(catalog.map(\.id)))
        for e in catalog.prefix(20) { XCTAssertEqual(r.keyById[e.id], ExerciseIdentity.key(e), e.id) }
    }
}
