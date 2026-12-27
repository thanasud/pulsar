import XCTest
@testable import NoopCore

final class CoreSearchTests: XCTestCase {
    private struct Wire: Decodable { let hits: [Int] }

    private func hits(_ query: String, _ rows: [[String]]) async throws -> [Int] {
        let args = try JSONSerialization.data(withJSONObject: ["query": query, "rows": rows])
        let text = await CoreCall.run("search.hits", String(decoding: args, as: UTF8.self))
        return try JSONDecoder().decode(Wire.self, from: Data(text.utf8)).hits
    }

    func testRowsAreFoundByAWordInAnotherLanguage() async throws {
        let rows = [["Lab book", "blood pressure"], ["Energy", "calories"], ["Settings", "options"]]
        let pressure = try await hits("Blutdruck", rows)
        XCTAssertEqual(pressure, [0])
        let calories = try await hits("calorías", rows)
        XCTAssertEqual(calories, [1])
        let none = try await hits("qwertyuiop", rows)
        XCTAssertEqual(none, [])
    }
}
