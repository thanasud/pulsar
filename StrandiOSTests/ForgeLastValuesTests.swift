#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// The tab cache holds one day of each card, however long the app stays in memory.
@MainActor
final class ForgeLastValuesTests: XCTestCase {
    private let monday = Date(timeIntervalSince1970: 1_790_000_000)
    private var tuesday: Date { monday.addingTimeInterval(86_400) }

    func testANewDayReplacesTheDayBefore() {
        let old = ForgeLastValues.dayKey("test.card", now: monday), new = ForgeLastValues.dayKey("test.card", now: tuesday)
        XCTAssertNotEqual(old, new)
        ForgeLastValues.keep([1, 2, 3], old)
        XCTAssertEqual(ForgeLastValues.value(old), [1, 2, 3])
        XCTAssertNil(ForgeLastValues.value(new) as [Int]?, "yesterday's figure never opens today's card")
        ForgeLastValues.keep([4], new)
        XCTAssertEqual(ForgeLastValues.value(new), [4])
        XCTAssertNil(ForgeLastValues.value(old) as [Int]?, "yesterday's values are let go")
        ForgeLastValues.keep(nil as [Int]?, new)
    }

    func testOtherCardsStay() {
        let card = ForgeLastValues.dayKey("test.card", now: monday)
        let longer = ForgeLastValues.dayKey("test.card.week", now: monday)
        ForgeLastValues.keep(1, card)
        ForgeLastValues.keep(2, longer)
        ForgeLastValues.keep(3, "test.card")
        ForgeLastValues.keep(4, ForgeLastValues.dayKey("test.card", now: tuesday))
        XCTAssertEqual(ForgeLastValues.value(longer), 2)
        XCTAssertEqual(ForgeLastValues.value("test.card"), 3)
        for key in [longer, "test.card", ForgeLastValues.dayKey("test.card", now: tuesday)] {
            ForgeLastValues.keep(nil as Int?, key)
        }
    }
}
#endif
