#if os(iOS)
import XCTest
import StrandCore
import WhoopStore
@testable import NOOP_Staging

/// `ForgeFoodModel`, the Food page's state, before anything is loaded: characterisation tests of the parts that need
/// no store (the shown day, the pins, the goal resolver without a goal, the evening's notes). They pin what the page
/// does today, so a change to these paths is seen here rather than on the phone.
@MainActor
final class ForgeFoodModelTests: XCTestCase {

    /// The keys the model reads from the standard defaults: emptied for the test and put back after it.
    private static let keys = [DietPlan.storageKey, FoodTargets.Keys.pinned, ForgeFoodModel.seenBadgesKey]

    /// A model on empty defaults for the keys above.
    private func makeModel() -> ForgeFoodModel {
        let snapshot = Self.keys.map { ($0, UserDefaults.standard.string(forKey: $0),
                                        UserDefaults.standard.stringArray(forKey: $0)) }
        addTeardownBlock {
            for (key, text, list) in snapshot {
                if let list { UserDefaults.standard.set(list, forKey: key) }
                else if let text { UserDefaults.standard.set(text, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        for key in Self.keys { UserDefaults.standard.removeObject(forKey: key) }
        return ForgeFoodModel()
    }

    private func entry(_ id: String, day: String = "2026-03-10", meal: String?, at loggedAt: Int = 0,
                       protein: Double = 0) -> FoodLogEntry {
        FoodLogEntry(id: id, loggedAt: loggedAt, day: day, meal: meal, foodId: nil, name: id, grams: nil,
                     per100g: nil, totals: ["protein_g": protein], origin: .quick, createdAt: 0, updatedAt: 0)
    }

    // MARK: The shown day

    func testAFreshModelShowsToday() {
        let model = makeModel()
        XCTAssertEqual(model.day, Repository.localDayKey(.now))
        XCTAssertTrue(model.isToday)
        XCTAssertFalse(model.loaded)
        XCTAssertTrue(model.week.isEmpty)
    }

    func testShiftDayMovesByCalendarDays() {
        let model = makeModel()
        model.day = "2026-02-28"
        model.shiftDay(by: 1)
        XCTAssertEqual(model.day, "2026-03-01", "2026 is no leap year")
        model.shiftDay(by: -1)
        XCTAssertEqual(model.day, "2026-02-28")
        XCTAssertFalse(model.isToday, "a day already past, so no calendar date makes this fail")
        model.day = "2028-02-28"
        model.shiftDay(by: 1)
        XCTAssertEqual(model.day, "2028-02-29")
        model.day = "2026-12-31"
        model.shiftDay(by: 1)
        XCTAssertEqual(model.day, "2027-01-01")
        model.shiftDay(by: -7)
        XCTAssertEqual(model.day, "2026-12-25")
    }

    func testShiftDayLeavesAnUnreadableDayAlone() {
        let model = makeModel()
        model.day = "not a day"
        model.shiftDay(by: 1)
        XCTAssertEqual(model.day, "not a day")
    }

    func testAnEntryForAnotherDayIsEatenAtNoon() throws {
        let model = makeModel()
        model.day = "2026-03-10"
        let time = model.defaultTime()
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: time)
        XCTAssertEqual([c.year, c.month, c.day, c.hour, c.minute, c.second], [2026, 3, 10, 12, 0, 0])
    }

    func testAnEntryForTodayIsEatenNow() {
        let model = makeModel()
        let before = Date()
        let time = model.defaultTime()
        XCTAssertGreaterThanOrEqual(time, before)
        XCTAssertLessThan(time.timeIntervalSince(before), 5)
    }

    // MARK: Pins

    func testWithoutPinsTheDefaultFourShow() {
        XCTAssertEqual(makeModel().pinned, [.fiberG, .epaG, .satFatG, .saltG])
    }

    func testAPinToggleAddsOrRemovesAndTheOldestGivesWay() {
        let model = makeModel()
        model.togglePin(.proteinG)
        XCTAssertEqual(model.pinned, [.epaG, .satFatG, .saltG, .proteinG], "a fifth pin pushes out the oldest")
        model.togglePin(.saltG)
        XCTAssertEqual(model.pinned, [.epaG, .satFatG, .proteinG])
        XCTAssertEqual(UserDefaults.standard.string(forKey: FoodTargets.Keys.pinned), "epa_g,sat_fat_g,protein_g")
        model.togglePin(.epaG)
        model.togglePin(.satFatG)
        model.togglePin(.proteinG)
        XCTAssertEqual(model.pinned, [.fiberG, .epaG, .satFatG, .saltG], "no pin left falls back to the default four")
    }

    // MARK: Goals without a plan

    func testWithoutAPlanOrAGoalNothingIsResolved() {
        let model = makeModel()
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.phase(for: model.day), .main)
        XCTAssertFalse(model.isTrainingDay(model.day))
        XCTAssertEqual(model.activeBonusKcal(for: model.day), 0)
        XCTAssertNil(model.planDay(model.day))
        XCTAssertNil(model.forecast())
        XCTAssertNil(model.result(for: model.day))
        XCTAssertNil(model.currentWeightKg)
        XCTAssertFalse(model.losingWeight)
        XCTAssertEqual(model.scoreOptions, .forDiet(nil))
        XCTAssertNil(model.burned)
        XCTAssertEqual(model.eatenKcal, 0)
    }

    /// Before `load` there is no energy plan and no fixed goal, so the page shows what was eaten and no goal at all
    /// (`FoodTargets.dayGoal` answers nil, which is not a goal of zero).
    func testBeforeLoadingTheDayHasNoGoal() {
        let model = makeModel()
        XCTAssertNil(model.dayGoal(for: model.day))
        XCTAssertNil(model.calories)
        XCTAssertNil(model.macroGoals)
        XCTAssertNil(model.goals(for: model.day))
    }

    // MARK: Evening notes

    func testNoSummaryMeansNoEveningWords() {
        let model = makeModel()
        model.day = "2026-03-10"
        let evening = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: .now) ?? .now
        XCTAssertTrue(model.sentence(now: evening).isEmpty)
        XCTAssertNil(model.offPlanSentence(now: evening))
    }

    func testEveningGapAsksForVegetablesWhenNoneWereEaten() throws {
        let model = makeModel()
        let gap = try XCTUnwrap(model.eveningGap(today: "2026-03-10"))
        XCTAssertNil(gap.proteinG, "no protein goal without a calorie goal")
        XCTAssertEqual(gap.vegetablePortions, FoodNotice.eveningVegetablePortions)
    }

    func testEveningGapReadsOnlyThatDaysEntries() throws {
        let model = makeModel()
        model.allEntries = [entry("a", day: "2026-03-09", meal: "lunch", protein: 80)]
        let gap = try XCTUnwrap(model.eveningGap(today: "2026-03-10"))
        XCTAssertEqual(gap.vegetablePortions, FoodNotice.eveningVegetablePortions)
    }

    // MARK: Names and badges

    func testAKeptMealIsOfferedUnderItsKind() {
        let model = makeModel()
        XCTAssertEqual(model.suggestedName(for: [entry("a", meal: "breakfast")]), FoodText.meal(.breakfast))
        XCTAssertEqual(model.suggestedName(for: [entry("a", meal: "dinner"), entry("b", meal: "lunch")]),
                       FoodText.meal(.dinner), "the first entry decides")
        XCTAssertEqual(model.suggestedName(for: []), FoodText.meal(.snack))
    }

    func testAMealWithoutAKindIsNamedByItsTime() throws {
        let model = makeModel()
        let noon = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        XCTAssertEqual(model.suggestedName(for: [entry("a", meal: nil, at: Int(noon.timeIntervalSince1970))]),
                       FoodText.meal(.lunch))
    }

    func testNoBadgesNothingUnseen() {
        let model = makeModel()
        XCTAssertNil(model.badges)
        XCTAssertTrue(model.unseenBadges.isEmpty)
    }

    func testWeekDayIsLoggedOnlyWithTotals() {
        XCTAssertFalse(ForgeFoodModel.WeekDay(day: "2026-03-10", totals: NutrientAmounts()).logged)
        XCTAssertTrue(ForgeFoodModel.WeekDay(day: "2026-03-10", totals: NutrientAmounts([.energyKcal: 500])).logged)
        XCTAssertEqual(ForgeFoodModel.WeekDay(day: "2026-03-10", totals: NutrientAmounts()).id, "2026-03-10")
    }
}
#endif
