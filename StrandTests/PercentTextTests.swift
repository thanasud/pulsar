import XCTest
@testable import Strand

/// A percentage is written as the app language writes it, and never with the device region's spacing.
final class PercentTextTests: XCTestCase {
    func testTheSpacingIsTheLanguages() {
        XCTAssertEqual("30" + UnitFormatter.percentSuffix(language: "en"), "30%")
        let german = UnitFormatter.percentSuffix(language: "de")
        XCTAssertTrue(german.hasSuffix("%"))
        XCTAssertEqual(german.count, 2, "a space before the sign")
        XCTAssertEqual(UnitFormatter.percentSuffix(language: "zh"), "%")
    }

    func testAnUnusableFigureIsADash() {
        XCTAssertEqual(UnitFormatter.percent(.nan), "—")
        XCTAssertEqual(UnitFormatter.percent(.infinity), "—")
    }
}
