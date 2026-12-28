import XCTest
@testable import StrandAnalytics

/// A one-line Momentum row shows its figure only when the headline does not already say it.
final class MomentumCompactDeltaTests: XCTestCase {
    private func message(_ headline: String, delta: String?) -> MomentumMessage {
        MomentumMessage(kind: .hrvTrend, tone: .positive, headline: headline, detail: "", deltaText: delta)
    }

    func testAFigureTheHeadlineStatesIsNotRepeated() {
        XCTAssertNil(message("HRV 27% über der Basislinie", delta: "HRV +27%").compactDelta)
        XCTAssertNil(message("Sleep 1,5 h short", delta: "−1.5 h").compactDelta)
    }

    func testAFigureTheHeadlineLacksStays() {
        XCTAssertEqual(message("HRV above your baseline", delta: "+27%").compactDelta, "+27%")
        XCTAssertEqual(message("HRV 127 ms today", delta: "+27%").compactDelta, "+27%", "27 inside 127 is another number")
    }

    func testNoDeltaOrNoFigure() {
        XCTAssertNil(message("Rest day", delta: nil).compactDelta)
        XCTAssertEqual(message("Rest day", delta: "new").compactDelta, "new")
    }

    func testThePageRowAlsoReadsTheDetail() {
        let row = MomentumMessage(kind: .hrvTrend, tone: .caution, headline: "HRV is down",
                                  detail: "HRV 36% under your usual", deltaText: "HRV -36%")
        XCTAssertNil(row.pageDelta)
        XCTAssertEqual(row.compactDelta, "HRV -36%")
    }
}
