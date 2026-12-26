import XCTest
@testable import StrandCore

final class CoachReplyTextTests: XCTestCase {
    private func flatten(_ lines: [CoachReplyText.Line]) -> String {
        lines.map { $0.runs.map(\.string).joined() }.joined(separator: "\n")
    }

    func testBoldClosedAndUnclosed() {
        let closed = CoachReplyText.live("Go **easy** today.")
        XCTAssertEqual(closed, [
            CoachReplyText.Line(runs: [
                .init(.text, "Go "),
                .init(.bold, "easy"),
                .init(.text, " today."),
            ]),
        ])

        let unclosed = CoachReplyText.live("Go **easy")
        XCTAssertEqual(unclosed, [
            CoachReplyText.Line(runs: [
                .init(.text, "Go "),
                .init(.bold, "easy"),
            ]),
        ])

        let danglingStar = CoachReplyText.live("Go **easy*")
        XCTAssertEqual(danglingStar, [
            CoachReplyText.Line(runs: [
                .init(.text, "Go "),
                .init(.bold, "easy"),
            ]),
        ])
    }

    func testHeadingStripsHashesAndMarksLineHeading() {
        let lines = CoachReplyText.live("### Plan today")
        XCTAssertEqual(lines, [
            CoachReplyText.Line(isHeading: true, runs: [
                .init(.heading, "Plan today"),
            ]),
        ])

        let partial = CoachReplyText.live("###")
        XCTAssertEqual(partial, [])
    }

    func testBulletsUseBulletGlyph() {
        let lines = CoachReplyText.live("- First\n* **Second**")
        XCTAssertEqual(lines, [
            CoachReplyText.Line(runs: [
                .init(.text, "• First"),
            ]),
            CoachReplyText.Line(runs: [
                .init(.text, "• "),
                .init(.bold, "Second"),
            ]),
        ])
    }

    func testTableRowsJoinCellsAndDropSeparator() {
        let lines = CoachReplyText.live("""
        | Day | Session |
        | --- | --- |
        | Tue | Legs |
        """)
        XCTAssertEqual(lines, [
            CoachReplyText.Line(runs: [.init(.text, "Day, Session")]),
            CoachReplyText.Line(runs: [.init(.text, "Tue, Legs")]),
        ])
    }

    func testLinksShowLabelIncludingHalfArrivedTarget() {
        let closed = CoachReplyText.live("Read [the guide](https://example.com/a).")
        XCTAssertEqual(flatten(closed), "Read the guide.")

        let partial = CoachReplyText.live("Read [the guide](https://ex")
        XCTAssertEqual(flatten(partial), "Read the guide")
    }

    func testEveryPrefixShowsNoRawMarkdownMarks() {
        let sample = """
        ### Plan today

        Go **easy** on legs today. HRV 98, your usual is 85.

        - **Tue** Legs, 50 min
        - Read [the guide](https://example.com/guide)

        | Day | Session |
        | --- | --- |
        | Tue | Legs |
        """

        var prefix = ""
        for ch in sample {
            prefix.append(ch)
            let rendered = flatten(CoachReplyText.live(prefix))
            XCTAssertFalse(rendered.contains("**"), "prefix leaked **: \(String(reflecting: prefix)) -> \(String(reflecting: rendered))")
            XCTAssertFalse(rendered.contains("###"), "prefix leaked ###: \(String(reflecting: prefix)) -> \(String(reflecting: rendered))")
            XCTAssertFalse(rendered.contains("|"), "prefix leaked |: \(String(reflecting: prefix)) -> \(String(reflecting: rendered))")
        }
    }

    func testFinishedInsertsHairSpaceForThaiClosingDelimiterAfterPunctuation() {
        let input = "**8 ชม.**ขึ้นไป"
        XCTAssertEqual(CoachReplyText.finished(input), "**8 ชม.**\u{200A}ขึ้นไป")
    }

    func testFinishedInsertsHairSpaceForThaiOpeningDelimiterBeforePunctuation() {
        let input = "เฉลี่ย**(8 ชม.)**"
        XCTAssertEqual(CoachReplyText.finished(input), "เฉลี่ย\u{200A}**(8 ชม.)**")
    }

    func testFinishedLeavesBoldInsideBracketsAlone() {
        let input = "ต้องการ (**8 ชม. 38 นาที**) และเฉลี่ย (**7 ชม.**) ทำให้มี **sleep debt 0.6 ชม.** ค้าง"
        XCTAssertEqual(CoachReplyText.finished(input), input)
    }

    func testFinishedGivesAirToBoldThatStartsWithASign() {
        XCTAssertEqual(CoachReplyText.finished("เพิ่มขึ้น**+7%**จากเดิม"), "เพิ่มขึ้น\u{200A}**+7%**\u{200A}จากเดิม")
    }

    func testFinishedLeavesCodeSpansFencedBlocksAndPlainTextUntouched() {
        let codeSpan = "Use `**8 ชม.**ขึ้นไป` as shown."
        XCTAssertEqual(CoachReplyText.finished(codeSpan), codeSpan)

        let fenced = """
        ```
        **8 ชม.**ขึ้นไป
        ```
        """
        XCTAssertEqual(CoachReplyText.finished(fenced), fenced)

        let plain = "นอน 8 ชม. ขึ้นไป"
        XCTAssertEqual(CoachReplyText.finished(plain), plain)
    }
}
