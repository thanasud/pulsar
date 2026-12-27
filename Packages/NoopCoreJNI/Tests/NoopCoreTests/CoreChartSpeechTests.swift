import Foundation
import XCTest
@testable import NoopCore

/// The sentence a chart says to VoiceOver and TalkBack (`ChartSpeech`), asked the way Android asks it.
final class CoreChartSpeechTests: XCTestCase {
    override func tearDown() {
        CoreLocalization.load(nil, language: nil)
        super.tearDown()
    }

    private func speech(_ args: [String: Any]) async throws -> String {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self)
        let answer = await CoreCall.run("read.chartSpeech", json)
        let object = try JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: String]
        return try XCTUnwrap(object?["text"])
    }

    /// A figure with the decimal mark of the machine the test runs on.
    private func mark(_ number: String) -> String { UnitFormatter.localizedMark(number) }

    func testRangeLatestAndDirection() async throws {
        let up = try await speech(["values": [41, 50, 60, 72, 88], "figure": "number", "unit": "bpm"])
        XCTAssertEqual(up, "Lowest 41 bpm, highest 88 bpm, latest 88 bpm, rising")
        let mixed = try await speech(["values": [41, 88, 60, 50, 72]])
        XCTAssertEqual(mixed, "Lowest 41, highest 88, latest 72, no clear direction")
        // Two bars have no direction to speak of.
        let two = try await speech(["values": [41, 88]])
        XCTAssertEqual(two, "Lowest 41, highest 88, latest 88")
    }

    func testOneReadingAFlatLineAndNothing() async throws {
        let one = try await speech(["values": [41]])
        XCTAssertEqual(one, "One reading: 41")
        // Values that read the same are said as one, not as a range from 60 to 60.
        let flat = try await speech(["values": [60.1, 59.9, 60.2]])
        XCTAssertEqual(flat, "Steady at 60")
        let none = try await speech(["values": []])
        XCTAssertEqual(none, "No data")
    }

    func testFiguresAndTheLineTheyAreMeasuredAgainst() async throws {
        let sleep = try await speech(["values": [420, 505], "figure": "duration", "reference": "need", "referenceValue": 480])
        XCTAssertEqual(sleep, "Lowest 7 h, highest 8 h 25 min, latest 8 h 25 min, need 8 h")
        let kg = try await speech(["values": [80, 81.5], "figure": "mass", "reference": "goal", "referenceValue": 78])
        XCTAssertEqual(kg, "Lowest \(mark("80.0")) kg, highest \(mark("81.5")) kg, latest \(mark("81.5")) kg, goal \(mark("78.0")) kg")
        let lb = try await speech(["values": [100], "figure": "mass", "pounds": true])
        XCTAssertEqual(lb, "One reading: \(mark("220.5")) lb")
        let percent = try await speech(["values": [14.6, 21], "figure": "percent", "reference": "usual", "referenceValue": 18])
        XCTAssertEqual(percent, "Lowest 15%, highest 21%, latest 21%, usually 18%")
        let tenths = try await speech(["values": [12.34, 13], "decimals": 1])
        XCTAssertEqual(tenths, "Lowest \(mark("12.3")), highest \(mark("13.0")), latest \(mark("13.0"))")
    }

    func testSeveralLinesSayTheirNames() async throws {
        let weeks = try await speech(["series": [["name": "This week", "values": [60, 72]], ["name": "Last week", "values": [55]],
                                                 ["name": "Before", "values": []]]])
        XCTAssertEqual(weeks, "This week: Lowest 60, highest 72, latest 72. Last week: One reading: 55")
    }

    /// The sentence's keys are the catalogue's, so Android's table finds them. Asked of the shim itself: on the Mac
    /// `String(localized:)` is Apple's own and does not read that table, so the whole call stays English here.
    func testTheKeysAreTheCataloguesOnes() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("l10n-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(["Lowest %@, highest %@, latest %@": "Niedrigster Wert %1$@, höchster %2$@, zuletzt %3$@"])
            .write(to: file)
        CoreLocalization.load(file, language: "de")
        let low = "1,0", high = "5,5"
        XCTAssertEqual(AndroidLocalizedString("Lowest \(low), highest \(high), latest \(high)").resolved,
                       "Niedrigster Wert 1,0, höchster 5,5, zuletzt 5,5")
    }
}
