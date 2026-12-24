import XCTest
@testable import StrandCore
import WhoopStore

final class JournalExportTests: XCTestCase {

    func testImportedRowsKeepTheirWordingAndOwnAnswersAreNamedInEnglish() {
        let wording = JournalWordingTable.entries.first { $0.target.behaviourId == "alcohol" }!.wording
        let imported = [JournalEntry(day: "2026-12-01", question: wording, answeredYes: true, notes: nil)]
        let observations = [
            JournalObservation(day: "2026-12-01", behaviourId: "alcohol", answer: true, amount: 2, unit: "drinks",
                               provenance: .imported),
            JournalObservation(day: "2026-12-02", behaviourId: "magnesium", answer: true, amount: 300, unit: "mg",
                               provenance: .wearer),
            JournalObservation(day: "2026-12-02", behaviourId: "mood", answer: nil, scale: 4, provenance: .wearer),
            JournalObservation(day: "2026-12-02", behaviourId: "custom.walk", answer: false, provenance: .wearer),
        ]
        let settings = ["custom.walk": JournalBehaviourSetting(id: "custom.walk", custom: true, nameOverride: "Walk", updatedTs: 1)]
        let rows = JournalExport.whoopRows(imported: imported, observations: observations, settings: settings)
        XCTAssertEqual(rows.map(\.question), [wording, "Walk", "Magnesium"])
        XCTAssertEqual(rows.first { $0.question == "Walk" }?.answeredYes, false)
        // NOOP's English names resolve back to their entries on re-import.
        XCTAssertEqual(JournalWordingResolver(decisions: []).resolve("Magnesium"), .behaviour("magnesium", nil))

        let csv = JournalExport.eventsCSV(observations, settings: settings, timeZone: TimeZone(identifier: "UTC")!)
        let lines = csv.split(separator: "\r\n")
        XCTAssertEqual(lines.count, 5)
        XCTAssertTrue(lines[0].hasPrefix("Day,Entry key,Entry,Answer,Amount,Unit"))
        XCTAssertTrue(csv.contains("2026-12-02,mood,Mood,,,,,,,,4,wearer"))
        XCTAssertTrue(csv.contains("2026-12-02,magnesium,Magnesium,true,300,mg"))
    }

    func testGoalLabelsAndHabitKeys() {
        _ = JournalBook.entries(settings: [JournalBehaviourSetting(id: "custom.walk", custom: true, nameOverride: "Walk",
                                                                   active: true, updatedTs: 1)],
                                languageTag: "en")
        let wording = JournalWordingTable.entries.first { $0.target.behaviourId == "magnesium" }!.wording
        XCTAssertEqual(JournalAnswers.stableKey(wording), "magnesium")
        XCTAssertEqual(JournalAnswers.label(forStored: wording, languageTag: "de"),
                       JournalBehaviourNames.name("magnesium", languageTag: "de"))
        XCTAssertEqual(JournalAnswers.label(forStored: "custom.walk", languageTag: "de"), "Walk")
        XCTAssertEqual(JournalAnswers.label(forStored: "Something old?", languageTag: "en"), "Something old?")
        XCTAssertEqual(JournalBook.habitKey(named: "Walk"), "custom.walk")
        XCTAssertEqual(JournalBook.habitKey(named: "Sauna"), "sauna")
        XCTAssertNil(JournalBook.habitKey(named: "Juggling"))
        XCTAssertTrue(JournalBook.latestHabits.contains("custom.walk"))
        XCTAssertFalse(JournalBook.latestHabits.contains("mood"))
    }
}
