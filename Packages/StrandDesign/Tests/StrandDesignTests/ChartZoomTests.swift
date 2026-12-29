import XCTest
@testable import StrandDesign

/// The one pinch every graph shares (owner, 2026-12-29).
final class ChartZoomTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)
    private func window(_ from: Double, _ to: Double) -> ClosedRange<Date> {
        day.addingTimeInterval(from * 3_600)...day.addingTimeInterval(to * 3_600)
    }

    /// The full-day page shows one day and reaches three. Pinching out twice ended at the three days, which was taken for
    /// "not zoomed" and threw the page back to its one day.
    func testReachingTheLimitKeepsTheWindow() {
        let home = window(0, 24), bounds = window(-24, 48)
        var shown: ClosedRange<Date>?
        for _ in 0..<2 {
            shown = ChartZoom.kept(OverviewHRChart.zoomed(shown ?? home, scale: 0.4, anchorFraction: 0.5, bounds: bounds, minSpan: 600),
                                   home: home)
        }
        XCTAssertEqual(shown, bounds)
        // And back in from there.
        shown = ChartZoom.kept(OverviewHRChart.zoomed(bounds, scale: 2, anchorFraction: 0.5, bounds: bounds, minSpan: 600), home: home)
        XCTAssertEqual(shown, window(-6, 30))
    }

    func testBackAtItsOwnWindowTheGraphIsNotZoomed() {
        let home = window(0, 24)
        XCTAssertNil(ChartZoom.kept(home, home: home))
        XCTAssertNil(ChartZoom.kept(window(0.01, 23.99), home: home))
        XCTAssertNotNil(ChartZoom.kept(window(1, 24), home: home))
        XCTAssertNotNil(ChartZoom.kept(window(-2, 22), home: home))
    }

    /// What lies between the fingers stays between them.
    func testThePinchIsAboutTheFingers() {
        let home = window(0, 24)
        XCTAssertEqual(OverviewHRChart.zoomed(home, scale: 4, anchorFraction: 0.25, bounds: home, minSpan: 600), window(4.5, 10.5))
        XCTAssertEqual(OverviewHRChart.zoomed(home, scale: 1_000, anchorFraction: 0.5, bounds: home, minSpan: 3_600), window(11.5, 12.5))
    }

    func testADragStopsAtTheEdge() {
        XCTAssertEqual(OverviewHRChart.panned(window(2, 8), deltaSeconds: -5 * 3_600, bounds: window(0, 24)), window(0, 6))
        XCTAssertEqual(OverviewHRChart.panned(window(2, 8), deltaSeconds: 3_600, bounds: window(0, 24)), window(3, 9))
    }

    /// Day and hour under every tick lay over each other once several days were on screen.
    func testLabelsOverSeveralDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        let midnight = calendar.startOfDay(for: day)
        func ticks(_ hours: [Double]) -> [Date] { hours.map { midnight.addingTimeInterval($0 * 3_600) } }
        func format(_ hours: [Double], _ index: Int, to end: Double) -> Date.FormatStyle? {
            let all = ticks(hours)
            return ChartTickLabels(all, window: all[0]...midnight.addingTimeInterval(end * 3_600), calendar: calendar).format(all[index])
        }
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
        XCTAssertEqual(format([1, 6, 12, 18], 0, to: 24), .dateTime.hour())
        XCTAssertEqual(format([18, 24, 30], 0, to: 34), .dateTime.hour())
        XCTAssertEqual(format([18, 24, 30], 1, to: 34), day)
        XCTAssertNil(format([0, 12, 24, 36, 48], 1, to: 72))
        XCTAssertEqual(format([0, 12, 24, 36, 48], 2, to: 72), day)
        // No room for a label beside the last tick.
        XCTAssertNil(format([18, 24, 30], 2, to: 30.5))
    }

    /// A workout's axis counts from its start, also when only a part of it is shown.
    func testWorkoutTicksCountFromTheStart() {
        let start = Date(timeIntervalSince1970: 1_000_020)
        func minutes(_ from: Double, _ to: Double) -> [Double] {
            WorkoutTimeAxisModifier.ticks(over: start.addingTimeInterval(from * 60)...start.addingTimeInterval(to * 60), from: start)
                .map { $0.timeIntervalSince(start) / 60 }
        }
        XCTAssertEqual(minutes(0, 60), [0, 15, 30, 45, 60])
        XCTAssertEqual(minutes(12.5, 21), [14, 16, 18, 20])
        XCTAssertEqual(minutes(12.5, 14.5), [13, 14])
    }
}
