import XCTest
@testable import Strand

final class PhoneAlarmTests: XCTestCase {
    func testEveryDay() {
        let plan = PhoneAlarmPlan.slots(minutes: 7 * 60 + 30, weekdays: [], overrides: [:], delay: 2)
        XCTAssertEqual(plan, [
            1: 7 * 60 + 32,
            2: 7 * 60 + 32,
            3: 7 * 60 + 32,
            4: 7 * 60 + 32,
            5: 7 * 60 + 32,
            6: 7 * 60 + 32,
            7: 7 * 60 + 32,
        ])
    }

    func testChosenDays() {
        let plan = PhoneAlarmPlan.slots(minutes: 6 * 60, weekdays: [2, 4, 6], overrides: [:], delay: 2)
        XCTAssertEqual(plan, [
            2: 6 * 60 + 2,
            4: 6 * 60 + 2,
            6: 6 * 60 + 2,
        ])
    }

    func testOverrides() {
        let plan = PhoneAlarmPlan.slots(
            minutes: 7 * 60,
            weekdays: [],
            overrides: [3: 8 * 60],
            delay: 2)
        XCTAssertEqual(plan.count, 7)
        XCTAssertEqual(plan[3], 8 * 60 + 2)
        XCTAssertEqual(plan[1], 7 * 60 + 2)
        XCTAssertEqual(plan[7], 7 * 60 + 2)
    }

    func testOverrideOnlyAffectsItsWeekday() {
        let plan = PhoneAlarmPlan.slots(
            minutes: 7 * 60,
            weekdays: [2],
            overrides: [2: 9 * 60, 3: 10 * 60],
            delay: 2)
        XCTAssertEqual(plan, [2: 9 * 60 + 2])
    }

    func test2359ToTheNextDay() {
        let plan = PhoneAlarmPlan.slots(minutes: 23 * 60 + 59, weekdays: [1], overrides: [:], delay: 2)
        XCTAssertEqual(plan, [2: 1])
    }

    func testSaturdayToSunday() {
        let plan = PhoneAlarmPlan.slots(minutes: 23 * 60 + 59, weekdays: [7], overrides: [:], delay: 2)
        XCTAssertEqual(plan, [1: 1])
    }

    func testBadInput() {
        XCTAssertEqual(PhoneAlarmPlan.slots(minutes: -1, weekdays: [], overrides: [:], delay: 2), [:])
        XCTAssertEqual(PhoneAlarmPlan.slots(minutes: 1440, weekdays: [1], overrides: [:], delay: 2), [:])
        XCTAssertEqual(PhoneAlarmPlan.slots(minutes: 7 * 60, weekdays: [0, 8, 9], overrides: [:], delay: 2), [:])
        let ignoredOverride = PhoneAlarmPlan.slots(
            minutes: 7 * 60,
            weekdays: [2],
            overrides: [2: 1440, 0: 100, 8: 100],
            delay: 2)
        XCTAssertEqual(ignoredOverride, [2: 7 * 60 + 2])
        let negativeOverride = PhoneAlarmPlan.slots(
            minutes: 7 * 60,
            weekdays: [2],
            overrides: [2: -1],
            delay: 2)
        XCTAssertEqual(negativeOverride, [2: 7 * 60 + 2])
        let mixedDays = PhoneAlarmPlan.slots(minutes: 7 * 60, weekdays: [1, 99], overrides: [:], delay: 0)
        XCTAssertEqual(mixedDays, [1: 7 * 60])
    }
}
