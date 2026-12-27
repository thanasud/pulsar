import XCTest
@testable import WhoopStore

/// `DayKeyNumbers.of` reads only real days, so no caller can roll an impossible one into the next month.
final class DayKeyNumbersTests: XCTestCase {
    func testReadsAStoredKey() {
        XCTAssertEqual(DayKeyNumbers.of("2026-12-17"), [2026, 12, 17])
        XCTAssertEqual(DayKeyNumbers.of("2026-3-5"), [2026, 3, 5])
        XCTAssertEqual(DayKeyNumbers.of(Substring("2024-02-29")), [2024, 2, 29])
    }

    func testRefusesDaysThatDoNotExist() {
        for key in ["2026-02-29", "2026-02-30", "2026-04-31", "1900-02-29", "2026-13-01", "2026-00-10",
                    "2026-01-00", "2026-01-32"] {
            XCTAssertEqual(DayKeyNumbers.of(key), [], key)
        }
        XCTAssertEqual(DayKeyNumbers.of("2000-02-29"), [2000, 2, 29])
    }

    func testRefusesAnythingThatIsNotThreeNumbers() {
        for key in ["", "2026-12", "2026-12-17-01", "2026-12-17T00", "2026--17", "+2026-12-17", "2026-1x-05",
                    " 2026-12-17", "2026-12-"] {
            XCTAssertEqual(DayKeyNumbers.of(key), [], key)
        }
    }

    /// A year has four digits and a month or a day one or two, so a padded or truncated field is no day.
    /// One-digit months and days stay readable: a coach writes "2026-3-5" as often as "2026-03-05".
    func testRefusesFieldsOfTheWrongLength() {
        for key in ["02026-12-17", "226-12-17", "26-12-17", "2026-012-17", "2026-12-017", "2026-0012-0017",
                    "99999-01-01"] {
            XCTAssertEqual(DayKeyNumbers.of(key), [], key)
        }
        XCTAssertEqual(DayKeyNumbers.of("2026-1-05"), [2026, 1, 5])
        XCTAssertEqual(DayKeyNumbers.of("2026-01-5"), [2026, 1, 5])
    }

    func testLeapDayOnlyInLeapYears() {
        XCTAssertEqual(DayKeyNumbers.of("2028-02-29"), [2028, 2, 29], "divisible by 4")
        XCTAssertEqual(DayKeyNumbers.of("2400-02-29"), [2400, 2, 29], "divisible by 400")
        XCTAssertEqual(DayKeyNumbers.of("2100-02-29"), [], "divisible by 100, not by 400")
        XCTAssertEqual(DayKeyNumbers.of("2027-02-29"), [])
        XCTAssertEqual(DayKeyNumbers.of("2027-02-28"), [2027, 2, 28])
    }

    func testMonthEnds() {
        for (month, last) in [(1, 31), (3, 31), (4, 30), (5, 31), (6, 30), (7, 31), (8, 31), (9, 30), (10, 31),
                              (11, 30), (12, 31)] {
            let key = String(format: "2026-%02d-%02d", month, last)
            XCTAssertEqual(DayKeyNumbers.of(key), [2026, month, last], key)
            XCTAssertEqual(DayKeyNumbers.of(String(format: "2026-%02d-%02d", month, last + 1)), [], key)
        }
    }
}
