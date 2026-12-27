import XCTest
import StrandCore

final class CoachCatalogueTests: XCTestCase {
    private var catalogue = CoachCatalogue()

    func testDailyChecksRequireConsentAndWaitADayAfterSuccess() {
        let start = Date(timeIntervalSince1970: 1)
        XCTAssertFalse(catalogue.isDue(at: start))
        catalogue.setDaily(true)
        XCTAssertTrue(catalogue.isDue(at: start))
        catalogue.update(["a"], recommended: nil, at: start)
        XCTAssertFalse(catalogue.isDue(at: start.addingTimeInterval(86_399)))
        XCTAssertTrue(catalogue.isDue(at: start.addingTimeInterval(86_400)))
    }

    func testFollowTurnsOnTheChecksItNeedsAndEndsWithThem() {
        catalogue.setFollow(true)
        XCTAssertTrue(catalogue.follow)
        XCTAssertTrue(catalogue.daily)
        catalogue.setDaily(false)
        XCTAssertFalse(catalogue.follow)
    }

    func testFollowingMovesUpWithinTheFamilyOnly() {
        catalogue.update(["gpt-6.3-astra", "gpt-6.2-terra", "gpt-6.1-terra", "gpt-6.4-sol"], recommended: "gpt-6.3-astra")
        XCTAssertNil(catalogue.followed(from: "gpt-6.1-terra"), "following is off")
        catalogue.setFollow(true)
        XCTAssertEqual(catalogue.followed(from: "gpt-6.1-terra"), "gpt-6.2-terra")
        XCTAssertNil(catalogue.followed(from: "gpt-6.2-terra"), "already the newest Terra; never Astra or Sol")
        XCTAssertNil(catalogue.followed(from: "my-local-model"))
    }

    func testANewConnectionFollowsByDefaultAndAPlainCatalogueDoesNot() {
        XCTAssertTrue(CoachCatalogue.newConnection.daily)
        XCTAssertTrue(CoachCatalogue.newConnection.follow)
        XCTAssertFalse(CoachCatalogue().follow)
        XCTAssertNotEqual(CoachCatalogue.newConnection, CoachCatalogue(), "a new connection is saved, not dropped as empty")
    }

    func testOnlyNewAvailableModelsStayUnreadUntilDismissed() {
        catalogue.update(["a"], recommended: nil)
        XCTAssertEqual(catalogue.additions, [])
        catalogue.update(["a", "b", "b", "c"], recommended: nil)
        XCTAssertEqual(catalogue.additions, ["b", "c"])
        catalogue.update(["a", "b", "d"], recommended: nil)
        XCTAssertEqual(catalogue.additions, ["b", "d"])
        catalogue.dismiss()
        catalogue.update(["a", "b", "d"], recommended: nil)
        XCTAssertEqual(catalogue.additions, [])
    }

    func testEmptyResultPreservesLastSuccessAndClock() {
        catalogue.update(["a"], recommended: "a")
        let saved = catalogue
        XCTAssertFalse(catalogue.update(["  "], recommended: nil))
        XCTAssertEqual(catalogue, saved)
    }

    func testLiveListReplacesFallbackAndPreservesManualSelection() {
        XCTAssertEqual(catalogue.picker(fallback: ["a"], selected: ""), ["a"])
        catalogue.update(["b", "b"], recommended: nil)
        XCTAssertEqual(catalogue.picker(fallback: ["a"], selected: "custom"), ["b", "custom"])
    }

    func testResetOnlyForgetsOneProvider() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        catalogue.setDaily(true)
        catalogue.update(["a"], recommended: "a")
        catalogue.save("one", to: defaults)
        catalogue.save("two", to: defaults)
        CoachCatalogue().save("one", to: defaults)
        XCTAssertEqual(CoachCatalogue.load("one", from: defaults), CoachCatalogue())
        XCTAssertEqual(CoachCatalogue.load("two", from: defaults), catalogue)
    }
}
