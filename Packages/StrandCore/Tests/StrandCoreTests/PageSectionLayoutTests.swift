import XCTest
@testable import StrandCore

/// Arranging a page by holding a card (package 9, Training since #96): one rule for every page and both phones. A
/// stored layout is read back leniently, new sections appear where the default puts them, moving works by drop and by
/// one step, hidden sections wait at the bottom, and Training keeps the keys its arrangement was stored under.
final class PageSectionLayoutTests: XCTestCase {
    func testNothingStoredGivesTheDefaultOrderAllShownOnEveryPage() {
        for page in ArrangeablePage.allCases {
            let layout = PageSectionLayout.resolve(page, order: nil, hidden: nil)
            XCTAssertEqual(layout.order, page.sections)
            XCTAssertEqual(layout.visible, page.sections)
            XCTAssertTrue(layout.isDefault)
            XCTAssertEqual(Set(page.sections).count, page.sections.count, "no doubled section on \(page)")
        }
    }

    func testTrainingKeepsItsKeysAndTheOthersHaveTheirOwn() {
        XCTAssertEqual(ArrangeablePage.training.orderKey, "forge.training.sectionOrder")
        XCTAssertEqual(ArrangeablePage.training.hiddenKey, "forge.training.hiddenSections")
        XCTAssertEqual(ArrangeablePage.sleep.orderKey, "forge.sleep.sectionOrder")
        XCTAssertEqual(ArrangeablePage.health.hiddenKey, "forge.health.hiddenSections")
        let keys = ArrangeablePage.allCases.flatMap { [$0.orderKey, $0.hiddenKey] }
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func testAStoredTrainingArrangementReadsAsBefore() {
        let layout = PageSectionLayout.resolve(.training, order: ["week", "muscles", "plans", "advice", "library", "body"],
                                               hidden: ["advice"])
        XCTAssertEqual(layout.order, ["week", "muscles", "plans", "advice", "library", "body"])
        XCTAssertEqual(layout.visible, ["week", "muscles", "plans", "library", "body"])
        XCTAssertEqual(layout.hiddenInOrder, ["advice"])
        XCTAssertFalse(layout.isDefault)
    }

    func testUnknownAndDoubledNamesAreDroppedAndMissingOnesFollowTheirDefaultNeighbour() {
        let layout = PageSectionLayout.resolve(.training, order: ["week", "gone", "plans", "week", "advice", "muscles"],
                                               hidden: ["gone"])
        XCTAssertEqual(layout.order, ["week", "plans", "library", "advice", "muscles", "body"])
        XCTAssertTrue(layout.hidden.isEmpty)
        let sleep = PageSectionLayout.resolve(.sleep, order: ["history"], hidden: nil)
        XCTAssertEqual(sleep.order, ["stages", "week", "night", "details", "tonight", "history"],
                       "every missing one goes before what follows it by default")
    }

    func testDroppingACardOnAnotherTakesItsPlace() {
        var layout = PageSectionLayout.standard(.health)
        layout.move("areas", onto: "vitals")
        XCTAssertEqual(layout.order, ["areas", "vitals", "cycle", "longTerm"])
        layout.move("areas", onto: "longTerm")
        XCTAssertEqual(layout.order, ["vitals", "cycle", "longTerm", "areas"])
        layout.move("areas", onto: "areas")
        layout.move("nothing", onto: "vitals")
        XCTAssertEqual(layout.order, ["vitals", "cycle", "longTerm", "areas"])
    }

    func testOneStepSkipsHiddenSectionsAndStopsAtTheEnds() {
        var layout = PageSectionLayout.standard(.sleep)
        // The week strip and the stages chart joined Sleep's sections (0c342167c); hidden here, so the steps
        // below still start from "tonight" as the first shown section.
        layout.setHidden("week", true)
        layout.setHidden("stages", true)
        layout.setHidden("details", true)
        layout.moveLater("night")
        XCTAssertEqual(layout.visible, ["tonight", "night", "history"])
        layout.moveEarlier("tonight")
        XCTAssertEqual(layout.visible, ["tonight", "night", "history"], "already first")
        layout.moveLater("history")
        XCTAssertEqual(layout.visible.last, "history", "already last")
        layout.moveEarlier("history")
        XCTAssertEqual(layout.visible, ["tonight", "history", "night"])
    }

    func testMovingAndHidingRoundTripThroughTheStoredForm() {
        for page in ArrangeablePage.allCases {
            var layout = PageSectionLayout.standard(page)
            layout.move(fromOffsets: IndexSet(integer: page.sections.count - 1), toOffset: 0)
            layout.setHidden(page.sections[0], true)
            layout.setHidden("unknown", true)
            let again = PageSectionLayout.resolve(page, order: layout.storedOrder, hidden: layout.storedHidden)
            XCTAssertEqual(again, layout)
            XCTAssertEqual(again.visible.first, page.sections.last)
            XCTAssertFalse(again.isVisible(page.sections[0]))
        }
    }

    func testTheLastShownSectionStaysAndEveryOtherComesBack() {
        // Review 2026-12-12: a page with every section hidden had nothing left to hold, for good.
        var layout = PageSectionLayout.standard(.training)
        for s in ArrangeablePage.training.sections { layout.setHidden(s, true) }
        XCTAssertEqual(layout.visible, ["week"], "the last shown section cannot be hidden")
        XCTAssertEqual(layout.hiddenInOrder, Array(ArrangeablePage.training.sections.dropLast()))
        for s in ArrangeablePage.training.sections { layout.setHidden(s, false) }
        XCTAssertTrue(layout.isDefault)
    }

    func testAStoredLayoutWithEverySectionHiddenShowsThemAll() {
        let layout = PageSectionLayout.resolve(.health, order: nil, hidden: ArrangeablePage.health.sections)
        XCTAssertEqual(layout.visible, ArrangeablePage.health.sections)
    }

    func testAMoveOntoASectionSkipsTheHiddenOneBetween() {
        var layout = PageSectionLayout.standard(.sleep)
        // The week strip and the stages chart joined Sleep's sections (0c342167c); hidden here, so the steps
        // below still start from "tonight" as the first shown section.
        layout.setHidden("week", true)
        layout.setHidden("stages", true)
        layout.setHidden("details", true)
        layout.moveLater("night")
        XCTAssertEqual(layout.visible, ["tonight", "night", "history"])
        XCTAssertEqual(layout.hiddenInOrder, ["stages", "week", "details"])
    }
}
