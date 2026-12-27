import XCTest
@testable import StrandCore

/// The food block's specification is its test (plan "Topf aus Zutaten", Q8): every example in
/// `docs/FOOD_BLOCK_FORMAT.md` is read by the parser and must give the expectation written below it, and the
/// template the app offers is the one the document quotes. A change of format without the document fails here.
final class FoodBlockFormatDocTests: XCTestCase {
    static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func document() throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent("docs/FOOD_BLOCK_FORMAT.md"), encoding: .utf8)
    }

    /// The fenced blocks of the document with their info string, in order. A fence of four backticks may hold
    /// one of three, as the Markdown example does.
    static func fences(_ text: String) -> [(info: String, body: String)] {
        var out: [(String, String)] = []
        var open: (fence: String, info: String, lines: [String])?
        for line in text.components(separatedBy: "\n") {
            if var current = open {
                if line.trimmingCharacters(in: .whitespaces) == current.fence {
                    out.append((current.info, current.lines.joined(separator: "\n")))
                    open = nil
                } else {
                    current.lines.append(line)
                    open = current
                }
            } else if line.hasPrefix("```") {
                let fence = String(line.prefix { $0 == "`" })
                open = (fence, String(line.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces), [])
            }
        }
        return out
    }

    /// What the parser read, in the expectation's own shape: only the fields a line has.
    static func summary(_ parse: FoodBlockFormat.Parse) -> [String: Any] {
        let blocks: [[String: Any]] = parse.blocks.map { block in
            var out: [String: Any] = ["name": block.name, "servings": block.servings]
            if !block.servingsStated { out["servingsStated"] = false }
            if let eaten = block.eaten {
                let time = String(format: "%02d:%02d", eaten.hour, eaten.minute)
                if let date = eaten.date { out["eaten"] = "\(date) \(time)" }
                else if let ago = eaten.daysAgo, ago > 0 { out["eaten"] = "-\(ago)d \(time)" }
                else { out["eaten"] = time }
            }
            if let meal = block.meal { out["meal"] = meal.rawValue }
            out["lines"] = block.lines.map { line -> [String: Any] in
                var l: [String: Any] = ["original": line.original]
                if let v = line.search { l["search"] = v }
                if let v = line.amount { l["amount"] = v }
                if let v = line.unit { l["unit"] = v.rawValue }
                if let v = line.pieceWord { l["pieceWord"] = v }
                if let v = line.state { l["state"] = v.rawValue }
                if let v = line.brand { l["brand"] = v }
                if let v = line.product { l["product"] = v }
                if let v = line.check?.kcal { l["kcal"] = v }
                if let v = line.check?.proteinG { l["protein"] = v }
                if let v = line.check?.fatG { l["fat"] = v }
                if let v = line.check?.carbsG { l["carbs"] = v }
                return l
            }
            return out
        }
        let issues: [String] = parse.issues.map { issue in
            switch issue {
            case .noHeader: return "noHeader"
            case .unsupportedVersion(let v): return "unsupportedVersion \(v)"
            case .noIngredients(let name): return "noIngredients \(name)"
            }
        }
        return ["blocks": blocks, "issues": issues]
    }

    func testEveryExampleInTheDocumentReadsAsItsExpectation() throws {
        let fences = Self.fences(try Self.document())
        var checked = 0
        for (index, fence) in fences.enumerated() where fence.info == "noop-example" {
            guard index + 1 < fences.count, fences[index + 1].info == "noop-expect" else {
                XCTFail("example \(checked + 1) has no noop-expect block after it")
                continue
            }
            let expected = try JSONSerialization.jsonObject(with: Data(fences[index + 1].body.utf8)) as? NSDictionary
            let actual = Self.summary(FoodBlockFormat.parse(fence.body)) as NSDictionary
            XCTAssertEqual(actual, expected, "example \(checked + 1):\n\(fence.body)")
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 10, "the document's examples are the format's tests")
    }

    func testTheTemplateIsTheOneTheDocumentQuotes() throws {
        let document = try Self.document()
        for language in ["de", "en"] {
            guard let start = document.range(of: "<!-- template:\(language) -->"),
                  let end = document.range(of: "<!-- /template:\(language) -->") else {
                XCTFail("no \(language) template in the document"); continue
            }
            let quoted = Self.fences(String(document[start.upperBound..<end.lowerBound])).first?.body
            XCTAssertEqual(quoted, FoodBlockFormat.template(language: language), language)
        }
        XCTAssertEqual(FoodBlockFormat.template(language: "fr"), FoodBlockFormat.template(language: "en"))
    }

    /// The template's own example line is a block NOOP reads: a chat that copies it does not fail on the format.
    func testTheTemplateReadsAsABlock() {
        for language in ["de", "en"] {
            let parse = FoodBlockFormat.parse(FoodBlockFormat.template(language: language))
            XCTAssertEqual(parse.blocks.count, 1, language)
            XCTAssertEqual(parse.blocks.first?.lines.count, 1, language)
        }
    }

    // MARK: Cases the examples do not show

    func testAPieceAmountIsNeverGrams() {
        let line = FoodBlockFormat.ingredient("- Öl | 1 EL")
        XCTAssertEqual(line?.unit, .piece)
        XCTAssertNil(line?.grams)
    }

    func testABareHourIsNoTime() {
        XCTAssertNil(FoodBlockFormat.eaten("bald"))
        XCTAssertNil(FoodBlockFormat.eaten("7"))
        XCTAssertEqual(FoodBlockFormat.eaten("19 Uhr"), FoodBlock.Eaten(daysAgo: 0, hour: 19, minute: 0))
        XCTAssertEqual(FoodBlockFormat.eaten("yesterday 7:30 pm"), FoodBlock.Eaten(daysAgo: 1, hour: 19, minute: 30))
        XCTAssertEqual(FoodBlockFormat.eaten("15.12.2026 19:00"),
                       FoodBlock.Eaten(daysAgo: nil, date: "2026-12-15", hour: 19, minute: 0))
    }

    func testEatenResolvesInTheWearersCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = Date(timeIntervalSince1970: 1_797_000_000)   // 2026-12-12 in Berlin
        let yesterday = FoodBlock.Eaten(daysAgo: 1, hour: 19, minute: 0).resolved(now: now, calendar: calendar)!
        let parts = calendar.dateComponents([.day, .hour, .minute], from: yesterday)
        let today = calendar.component(.day, from: now)
        XCTAssertEqual(parts.hour, 19)
        XCTAssertEqual(parts.minute, 0)
        XCTAssertEqual(parts.day, calendar.component(.day, from: calendar.date(byAdding: .day, value: -1, to: now)!))
        XCTAssertNotEqual(parts.day, today)
    }
}
