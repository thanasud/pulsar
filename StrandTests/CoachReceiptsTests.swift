import XCTest
@testable import Strand

/// The receipts under a coach reply (forge rounds 2026-12-17, package D item 1): their words, their one control,
/// and that they survive being stored with the conversation.
final class CoachReceiptsTests: XCTestCase {
    func testAHeldBackSuggestionSaysWhyAndOffersNotTrue() {
        let until = Date().addingTimeInterval(2 * 86_400)
        let r = CoachWriteReceipt(kind: .heldBack, at: until, name: "Running", ref: "plan.coolDown.running", count: 3)
        XCTAssertTrue(CoachReceiptText.line(r).contains("Running"))
        XCTAssertTrue(CoachReceiptText.line(r).contains("3"))
        XCTAssertEqual(CoachReceiptText.actionTitle(r), String(localized: "Not true"))
        XCTAssertTrue(CoachReceiptText.undoneLine(r).contains("Running"))
    }

    func testAWriteOffersUndoAndOnlyACoffeeCarriesItsTime() {
        let now = Date()
        let weight = CoachWriteReceipt(kind: .weight, at: now, day: nil, value: 82.4, ref: "w1")
        XCTAssertEqual(CoachReceiptText.actionTitle(weight), String(localized: "Undo"))
        XCTAssertEqual(CoachReceiptText.whenText(now, now: now, timed: false), String(localized: "today"))
        XCTAssertNotEqual(CoachReceiptText.whenText(now, now: now, timed: true), String(localized: "today"))
    }

    func testAReceiptKeepsItsUndoAcrossStorage() throws {
        var r = CoachWriteReceipt(kind: .caffeine, at: Date(timeIntervalSince1970: 1_800_000_000), value: 95, ref: "c1")
        r.undoneAt = Date(timeIntervalSince1970: 1_800_000_100)
        let back = try JSONDecoder().decode(CoachWriteReceipt.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
        XCTAssertTrue(back.isClosed)
    }
}
