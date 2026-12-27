import Foundation
import XCTest
import StrandCore
import WhoopStore
@testable import NoopCore

/// Android's side of decision 7 (2026-12-17): the undo bar's rule, the day without a delete that waits on its bar,
/// and an amount from a photo that stays marked through `food.logCart` and `food.day`.
@MainActor
final class CoreUndoDeleteTests: XCTestCase {
    /// Noon local: a fixed UTC time fell before 04:00 in some zones, where the entry belongs to the day before.
    private let at = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_762_600_000)).addingTimeInterval(12 * 3_600)
    private let oats = FoodItem(id: "bls:C133000", source: .bls, name: "Haferflocken",
                                per100g: NutrientAmounts([.energyKcal: 370, .proteinG: 13]))

    private func object(_ answer: String?) throws -> [String: Any] {
        let text = try XCTUnwrap(answer)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    private func line(grams: Double, estimated: Bool) throws -> [String: Any] {
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(oats)) as? [String: Any])
        return ["item": json, "grams": grams, "amountEstimated": estimated]
    }

    func testThePolicyIsTheCoresRule() throws {
        let meal = try object(CoreUndoDelete.run("undo.policy", ["kind": "meal", "count": 3]))
        XCTAssertEqual(meal["confirm"] as? Bool, true)
        XCTAssertEqual((meal["seconds"] as? NSNumber)?.doubleValue, UndoDelete.seconds)
        let one = try object(CoreUndoDelete.run("undo.policy", ["kind": "workout", "count": 1]))
        XCTAssertEqual(one["confirm"] as? Bool, false)
        let read = try object(CoreUndoDelete.run("undo.policy", ["kind": "weighIn", "screenReader": true]))
        XCTAssertEqual((read["seconds"] as? NSNumber)?.doubleValue, UndoDelete.accessibleSeconds)
        XCTAssertNil(CoreUndoDelete.run("undo.other", [:]))
    }

    func testTheDayLeavesOutAnEntryWaitingOnItsBar() async throws {
        let store = try await WhoopStore.inMemory()
        let logged = try object(await CoreFood.run("food.logCart", args: [
            "items": [try line(grams: 50, estimated: false), try line(grams: 100, estimated: true)],
            "at": at.timeIntervalSince1970], store: store))
        let ids = try XCTUnwrap(logged["entries"] as? [[String: Any]]).compactMap { $0["id"] as? String }
        XCTAssertEqual(ids.count, 2)
        let day = StoreReader.localDayKey(at)
        let full = try object(await CoreFood.run("food.day", args: ["day": day], store: store))
        let hidden = try object(await CoreFood.run("food.day", args: ["day": day, "hidden": [ids[0]]], store: store))
        func kcal(_ json: [String: Any]) -> Double? { ((json["totals"] as? [String: Any])?["energy_kcal"] as? NSNumber)?.doubleValue }
        XCTAssertEqual(try XCTUnwrap(kcal(full)), 555, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(kcal(hidden)), 370, accuracy: 0.01)
        let kept = (hidden["meals"] as? [[String: Any]])?.flatMap { ($0["entries"] as? [[String: Any]]) ?? [] } ?? []
        XCTAssertEqual(kept.compactMap { $0["id"] as? String }, [ids[1]])
        XCTAssertEqual(kept.first?["amountEstimated"] as? Bool, true, "the photo's estimate stays marked on the row")
        // Nothing was deleted: the store still holds both.
        let stored = try await store.foodLogEntries(from: day, to: day)
        XCTAssertEqual(stored.count, 2)
    }
}
