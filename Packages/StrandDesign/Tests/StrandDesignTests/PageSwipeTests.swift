import XCTest
@testable import StrandDesign

/// The same cases as Android's `ForgePageSwipeTest`.
final class PageSwipeTests: XCTestCase {
    func testLeftGoesOnAndRightGoesBackByOnePage() {
        XCTAssertEqual(PageSwipe.target(page: 0, count: 3, dx: -80, dy: 5), 1)
        XCTAssertEqual(PageSwipe.target(page: 2, count: 3, dx: 80, dy: 5), 1)
        XCTAssertEqual(PageSwipe.target(page: 0, count: 3, dx: -2000, dy: 0), 1, "a long swipe is still one page")
    }

    func testNoWrapAtTheEnds() {
        XCTAssertNil(PageSwipe.target(page: 0, count: 3, dx: 80, dy: 0))
        XCTAssertNil(PageSwipe.target(page: 2, count: 3, dx: -80, dy: 0))
    }

    func testAShortOrSlantedDragIsNoPageTurn() {
        XCTAssertNil(PageSwipe.target(page: 1, count: 3, dx: 49, dy: 0))
        XCTAssertNil(PageSwipe.target(page: 1, count: 3, dx: -80, dy: 60))
        XCTAssertNil(PageSwipe.target(page: 1, count: 3, dx: 10, dy: 300))
    }
}
