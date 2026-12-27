import XCTest
@testable import Strand

final class PhoneAlarmTests: XCTestCase {
    private func ring(_ weekday: Int, _ hour: Int, _ minute: Int) -> PhoneAlarmPlan.Ring {
        PhoneAlarmPlan.Ring(weekday: weekday, minute: hour * 60 + minute)
    }

    private func slots(_ minutes: Int, _ weekdays: Set<Int>, _ overrides: [Int: Int] = [:]) -> [Int: PhoneAlarmPlan.Ring] {
        PhoneAlarmPlan.slots(minutes: minutes, weekdays: weekdays, overrides: overrides, delay: 2)
    }

    func testEveryDay() {
        XCTAssertEqual(slots(450, []), Dictionary(uniqueKeysWithValues: (1...7).map { ($0, ring($0, 7, 32)) }))
    }

    func testChosenDays() {
        XCTAssertEqual(slots(360, [2, 4, 6]), [2: ring(2, 6, 2), 4: ring(4, 6, 2), 6: ring(6, 6, 2)])
    }

    func testOverrides() {
        let plan = slots(420, [], [3: 480])
        XCTAssertEqual(plan.count, 7)
        XCTAssertEqual(plan[3], ring(3, 8, 2))
        XCTAssertEqual(plan[1], ring(1, 7, 2))
        XCTAssertEqual(slots(420, [2], [2: 540, 3: 600]), [2: ring(2, 9, 2)], "a day that is off stays off")
    }

    func testPastMidnightRingsOnTheNextDayAndKeepsThatDaysOwnAlarm() {
        XCTAssertEqual(slots(1439, [7]), [7: ring(1, 0, 1)], "Saturday to Sunday")
        XCTAssertEqual(slots(420, [1, 2], [1: 1439]), [1: ring(2, 0, 1), 2: ring(2, 7, 2)])
    }

    func testBadInput() {
        XCTAssertEqual(slots(-1, []), [:])
        XCTAssertEqual(slots(1440, [1]), [:])
        XCTAssertEqual(slots(420, [0, 8, 9]), [:])
        XCTAssertEqual(slots(420, [2, 99], [2: 1440, 0: 100]), [2: ring(2, 7, 2)])
        XCTAssertEqual(slots(420, [2], [2: -1]), [2: ring(2, 7, 2)])
    }
}
