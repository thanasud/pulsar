import XCTest
import NoopCore

/// Android arranges Sleep, Training and Health through the core (`page.layout.*`, package 9), so a layout stored on
/// one phone reads the same as `PageSectionLayout` on the iPhone. Runs through `CoreCall.run`, so an op name the
/// dispatcher does not know fails here too.
final class CorePageLayoutTests: XCTestCase {
    private struct Answer: Decodable, Equatable {
        let order: [String]
        let hidden: [String]
        let visible: [String]
        let isDefault: Bool
        let orderKey: String
        let hiddenKey: String
    }

    private func call(_ op: String, _ args: [String: Any]) async throws -> Answer {
        let json = await CoreCall.run(op, String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self))
        XCTAssertFalse(json.contains("error"), "\(op) answered \(json)")
        return try JSONDecoder().decode(Answer.self, from: Data(json.utf8))
    }

    func testResolveFillsInTheDefaultOfEachPage() async throws {
        let training = try await call("page.layout.resolve", ["page": "training"])
        XCTAssertEqual(training.order, ["advice", "plans", "library", "muscles", "body", "week"])
        XCTAssertEqual(training.orderKey, "forge.training.sectionOrder")
        XCTAssertTrue(training.isDefault)
        let sleep = try await call("page.layout.resolve", ["page": "sleep"])
        XCTAssertEqual(sleep.visible, ["stages", "week", "night", "details", "tonight", "history"])
        let health = try await call("page.layout.resolve", ["page": "health"])
        XCTAssertEqual(health.hiddenKey, "forge.health.hiddenSections")
    }

    func testSavedWeekFirstSleepLayoutSurvivesNewDefault() async throws {
        let saved = ["week", "stages", "night", "details", "tonight", "history"]
        let result = try await call("page.layout.resolve", ["page": "sleep", "order": saved])
        XCTAssertEqual(result.visible, saved)
        XCTAssertFalse(result.isDefault)
    }

    func testMoveStepAndHide() async throws {
        let moved = try await call("page.layout.move", ["page": "health", "section": "areas", "onto": "vitals"])
        XCTAssertEqual(moved.order, ["areas", "vitals", "cycle", "longTerm"])
        XCTAssertFalse(moved.isDefault)
        let stepped = try await call("page.layout.step", ["page": "health", "order": moved.order, "hidden": moved.hidden,
                                                         "section": "areas", "earlier": false])
        XCTAssertEqual(stepped.order, ["vitals", "areas", "cycle", "longTerm"])
        let hidden = try await call("page.layout.hide", ["page": "health", "order": stepped.order, "section": "cycle",
                                                        "hidden_": true])
        XCTAssertEqual(hidden.hidden, ["cycle"])
        XCTAssertEqual(hidden.visible, ["vitals", "areas", "longTerm"])
        let shown = try await call("page.layout.hide", ["page": "health", "order": hidden.order, "hidden": hidden.hidden,
                                                       "section": "cycle", "hidden_": false])
        XCTAssertEqual(shown.hidden, [])
    }

    func testAnUnknownPageIsAnError() async {
        let json = await CoreCall.run("page.layout.resolve", #"{"page":"food"}"#)
        XCTAssertTrue(json.contains("error"))
    }
}
