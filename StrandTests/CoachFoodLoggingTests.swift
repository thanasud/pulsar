import XCTest
import StrandCore
import WhoopStore
@testable import Strand

/// Describing a meal: the search words the coach is given exist in the food table, and one unknown word does not
/// lose the food.
final class CoachFoodLoggingTests: XCTestCase {
    override func setUp() async throws { try await FoodCatalog.shared.prepareBundled() }

    func testEverySearchWordInThePromptFindsAFood() async throws {
        let store = try await WhoopStore.inMemory()
        let prompt = CoachFoodLogging.identifySystem
        let list = try XCTUnwrap(prompt.range(of: "Its words:\n")), end = try XCTUnwrap(prompt.range(of: "- Leave out what"))
        let words = prompt[list.upperBound..<end.lowerBound].split(separator: "\"", omittingEmptySubsequences: false)
            .enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
        XCTAssertGreaterThan(words.count, 15)
        for word in words {
            let found = await FoodLibrary.search(store: store, query: word, limit: 8)
            XCTAssertFalse(found.isEmpty, word)
        }
    }

    func testAWordTheTableDoesNotUseIsDropped() async throws {
        let store = try await WhoopStore.inMemory()
        var asked = ""
        let result = await CoachFoodLogging.match([.init(name: "บรอกโคลี", grams: 100, search: "Broccoli gegart")], store: store) { _, user in
            asked = user
            return #"{"picks":[0]}"#
        }
        XCTAssertTrue(asked.contains("0: "), asked)
        XCTAssertEqual(result.lines.map(\.grams), [100])
        XCTAssertTrue(result.unmatched.isEmpty)
    }
}
