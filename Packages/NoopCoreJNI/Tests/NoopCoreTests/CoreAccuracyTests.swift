import XCTest
import StrandCore
@testable import NoopCore

/// "How accurate is Forge?" on Android: the op answers with the page the iPhone draws (`AccuracyText` over
/// `AccuracyClaims`), every sleep figure carries its lab set, and no sentence names another app or calls the
/// strap's blood oxygen an estimate.
final class CoreAccuracyTests: XCTestCase {
    func testTheOperationAnswersWithTheFourSections() async throws {
        let json = await CoreCall.run("accuracy.page", "{}")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let sections = try XCTUnwrap(object["sections"] as? [[String: Any]])
        XCTAssertEqual(sections.compactMap { $0["id"] as? String }, ["sleep", "heart", "unknowns", "yourData"])
        XCTAssertEqual(object["title"] as? String, "How accurate is Forge?")
        let rows = sections.flatMap { $0["rows"] as? [[String: Any]] ?? [] }
        XCTAssertEqual(rows.count, AccuracyClaims.Claim.allCases.count)
    }

    func testEverySleepRowNamesItsLabSetsWithTheirSize() {
        let sleep = AccuracyText.section(.sleep)
        for row in sleep.rows {
            let claim = try! XCTUnwrap(AccuracyClaims.Claim(rawValue: row.id))
            XCTAssertEqual(row.basis.count, claim.datasets.count, row.id)
            for (line, set) in zip(row.basis, claim.datasets) {
                XCTAssertTrue(line.contains(set.name), "\(row.id): \(line)")
                XCTAssertTrue(line.contains("\(set.nights)"), "\(row.id) names no size: \(line)")
            }
        }
        XCTAssertEqual(AccuracyText.basis(.sleepAccel), "Lab set: sleep-accel (PhysioNet), 31 people, one night each")
        XCTAssertEqual(AccuracyText.basis(.wearanize), "Lab set: Wearanize+ (Radboud University), 88 nights")
    }

    /// The lab sets stand once per section (not under every row) and every line names the rows it stands behind, so
    /// each figure still says what it rests on.
    func testEachSectionNamesItsLabSetsOnceWithTheRowsBehindThem() {
        let sleep = AccuracyText.section(.sleep)
        XCTAssertEqual(sleep.sources, [
            "Lab set: sleep-accel (PhysioNet), 31 people, one night each. Used for: Falling asleep, Waking up, Time asleep, Deep sleep",
            "Lab set: Wearanize+ (Radboud University), 88 nights. Used for: Falling asleep, Waking up, Time asleep, Awake in the night, Dream sleep",
        ])
        XCTAssertEqual(AccuracyText.section(.heart).sources, [])
        XCTAssertEqual(AccuracyText.section(.yourData).sources, [])
        XCTAssertEqual(AccuracyText.section(.unknowns).sources.count, 2)
    }

    /// The sentences round the written figures and nothing else.
    func testTheSentencesSayTheWrittenFiguresRounded() {
        func text(_ claim: AccuracyClaims.Claim) -> String { AccuracyText.row(claim).text }
        XCTAssertTrue(text(.sleepStart).contains("about 9 minutes earlier"))
        XCTAssertTrue(text(.sleepTime).contains("8 to 22 minutes more sleep"))
        XCTAssertTrue(text(.sleepTime).contains("about 25 minutes"))
        XCTAssertTrue(text(.awakeInNight).contains("about 5 minutes in every 100"))
        XCTAssertTrue(text(.deepSleep).contains("about 15 minutes in every 100"))
        XCTAssertTrue(text(.deepSleep).contains("about 8 minutes in every 100"))
        XCTAssertTrue(text(.remSleep).contains("about 6 minutes in every 100"))
        XCTAssertTrue(text(.heartRateVariability).contains("20 percent"))
        XCTAssertTrue(text(.restingHeartRate).contains("5 minutes"))
        XCTAssertTrue(text(.smallGroups).contains("31 people"))
        XCTAssertTrue(text(.smallGroups).contains("88 nights"))
    }

    /// Not a jab at others: no other app or wearable brand on the page, and the strap's blood oxygen is a reading.
    func testThePageNamesNoOtherAppAndCallsNoReadingAnEstimate() {
        let page = AccuracyText.page()
        var parts: [String] = [page.title, page.intro, page.footer]
        for section in page.sections {
            parts += [section.title, section.note ?? ""]
            parts += section.sources
            for row in section.rows {
                parts += [row.title, row.text, row.limit ?? ""]
                parts += row.basis
            }
        }
        let words = parts.joined(separator: "\n")
        for other in ["WHOOP app", "Apple Watch", "Oura", "Garmin", "Fitbit", "Polar", "Empatica", "better than"] {
            XCTAssertFalse(words.localizedCaseInsensitiveContains(other), "the page names \(other)")
        }
        XCTAssertFalse(AccuracyText.row(.bloodOxygen).text.localizedCaseInsensitiveContains("estimate"))
        XCTAssertEqual(AccuracyText.row(.openSource).link, AccuracyClaims.sourceURL)
    }
}
