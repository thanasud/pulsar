import XCTest
import WhoopStore
@testable import NoopCore

/// The one help source (onboarding round 7): every topic is complete, search finds by any word, and the coach's
/// "Show me" marker never reaches the screen.
final class HelpCatalogTests: XCTestCase {
    func testEveryTopicHasTextASectionAndMostATarget() {
        XCTAssertEqual(HelpTopic.allCases.count, 24)
        // The scan topic and its target exist only outside the shared core. Android has no such button.
        XCTAssertFalse(HelpTopic.allCases.contains { $0.rawValue == "bodyScan" })
        XCTAssertNil(HelpTarget(rawValue: "body"))
        for topic in HelpTopic.allCases {
            XCTAssertFalse(topic.title.isEmpty, topic.rawValue)
            XCTAssertFalse(topic.body.isEmpty, topic.rawValue)
            XCTAssertFalse(topic.symbol.isEmpty, topic.rawValue)
        }
        // Only the WHOOP warning is advice with no place of its own.
        XCTAssertEqual(HelpTopic.allCases.filter { $0.target == nil }, [.whoopApp])
    }

    func testSearchMatchesEveryWordIgnoringCase() {
        XCTAssertEqual(HelpCatalog.search("").count, HelpTopic.allCases.count)
        XCTAssertTrue(HelpCatalog.search("BACKUP folder").contains(.backup))
        XCTAssertFalse(HelpCatalog.search("backup zebra").contains(.backup))
    }

    func testSplitTakesTheMarkerOutAndNamesTheTopic() {
        let reply = "Open Sleep and pick the night.\n[[show:fixNight]]"
        let parts = HelpCatalog.split(reply)
        XCTAssertEqual(parts.text, "Open Sleep and pick the night.")
        XCTAssertEqual(parts.topic, .fixNight)
    }

    func testAnUnknownOrHalfStreamedMarkerIsHiddenToo() {
        XCTAssertEqual(HelpCatalog.split("Hi [[show:nothing]]").text, "Hi")
        XCTAssertNil(HelpCatalog.split("Hi [[show:nothing]]").topic)
        XCTAssertEqual(HelpCatalog.split("Hi\n[[show:fixN").text, "Hi")
        XCTAssertEqual(HelpCatalog.split("Plain reply").text, "Plain reply")
    }

    func testThePageGroupsBySectionAndCarriesItsLabels() {
        let page = CoreHelp.topics(query: "")
        XCTAssertEqual(page.sections.map(\.id), HelpTopic.Section.allCases.map(\.rawValue))
        XCTAssertEqual(page.sections.flatMap(\.topics).count, HelpTopic.allCases.count)
        XCTAssertEqual(page.labels["showMe"], "Show me")
        XCTAssertTrue(CoreHelp.topics(query: "zzzz").sections.isEmpty)
    }

    func testTheCoachClauseListsEveryTopicId() {
        for topic in HelpTopic.allCases { XCTAssertTrue(HelpCatalog.coachClause.contains("- \(topic.rawValue):")) }
    }

    /// The PAGES block is built from AppPages, stays under 2,500 characters, and does not promise a page
    /// that is an action, off by default, or (in the shared core) Apple Health or Siri.
    func testThePagesBlockNamesVisiblePagesAndStaysUnderTheCap() {
        let block = HelpCatalog.pagesBlock
        XCTAssertLessThan(block.count, 2_500)
        XCTAssertTrue(HelpCatalog.coachClause.contains(block))
        XCTAssertTrue(block.hasPrefix(String(localized: "PAGES")))
        let switches = AppPages.Switches()
        // This test links the shared core, which leaves Apple Health and Siri out of the block.
        for id in AppPages.ID.allCases where !id.isAction && switches.shows(id) && id != .appleHealth && id != .siri {
            XCTAssertTrue(block.contains(AppPages.title(id)), id.rawValue)
        }
        for id in AppPages.ID.allCases where id.isAction || !switches.shows(id) || id == .appleHealth || id == .siri {
            XCTAssertFalse(block.contains(AppPages.title(id)), id.rawValue)
        }
        XCTAssertEqual(block.split(separator: "\n").count, AppPages.Tab.allCases.count + 2)
    }

    // MARK: - The first-week line

    private func day(_ key: String, hrv: Double? = nil, recovery: Double? = nil) -> DailyMetric {
        DailyMetric(day: key, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: hrv, recovery: recovery, strain: nil,
                    exerciseCount: 0, steps: nil)
    }

    func testTheFirstWeekLineFollowsTheFirstNights() {
        XCTAssertNil(FirstWeekLine.state(days: [], todayKey: "2026-11-28"))
        XCTAssertEqual(FirstWeekLine.state(days: [day("2026-11-28")], todayKey: "2026-11-28"), .waitingForFirstNight)
        XCTAssertEqual(FirstWeekLine.state(days: [day("2026-11-27", hrv: 60), day("2026-11-28", hrv: 62)],
                                           todayKey: "2026-11-28"), .learning(day: 2))
        let five = (22...26).map { day("2026-11-\($0)", hrv: 60) } + [day("2026-11-27", hrv: 61, recovery: 70)]
        XCTAssertEqual(FirstWeekLine.state(days: five, todayKey: "2026-11-27"), .settling(day: 6))
    }

    func testTheFirstWeekLineGoesAfterSevenDays() {
        let days = (20...28).map { day("2026-11-\($0)", hrv: 60, recovery: 70) }
        XCTAssertNotNil(FirstWeekLine.state(days: Array(days.dropFirst(2)), todayKey: "2026-11-28"))
        XCTAssertEqual(FirstWeekLine.state(days: days, todayKey: "2026-11-28"), .recap(nights: 7), "day 9 looks back once")
        XCTAssertNil(FirstWeekLine.state(days: days, todayKey: "2026-11-28", recapSeen: true))
        XCTAssertNil(FirstWeekLine.state(days: days, todayKey: "2026-12-01"), "the look back goes after day ten")
    }

    // MARK: - The tour and the tips

    private func freshDefaults() -> UserDefaults {
        let name = "help-tests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    func testTheTourWalksItsStepsByWhatTheWearerDid() {
        let d = freshDefaults()
        XCTAssertNil(HelpTour.current(coachAvailable: true, defaults: d), "the tour never starts by itself")
        HelpTour.mark(.editTiles, defaults: d)
        HelpTour.start(defaults: d)
        XCTAssertEqual(HelpTour.current(coachAvailable: true, defaults: d), .editTiles)
        HelpTour.mark(.bell, defaults: d)
        XCTAssertEqual(HelpTour.current(coachAvailable: true, defaults: d), .editTiles, "steps can be done in any order")
        HelpTour.mark(.editTiles, defaults: d)
        HelpTour.mark(.logEntry, coachAvailable: false, defaults: d)
        XCTAssertNil(HelpTour.current(coachAvailable: false, defaults: d), "without a coach three steps finish it")
        XCTAssertFalse(HelpTour.isActive(defaults: d))
    }

    func testInboxTipsComeOneADayThenOneAWeekNeverDuringTheTourAndNeverTwice() {
        let d = freshDefaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        HelpTour.start(defaults: d)
        XCTAssertNil(HelpTips.inboxTip(now: start, dayKey: "d0", defaults: d), "never during the tour")
        HelpTour.skip(defaults: d)
        let first = HelpTips.inboxTip(now: start, dayKey: "d0", defaults: d)
        XCTAssertEqual(first?.kind, .helpTip)
        XCTAssertFalse(HelpTour.steps.contains(first!.topic), "a tour step is never a tip")
        XCTAssertNotNil(first?.topic.target, "every tip leads somewhere")
        XCTAssertNil(HelpTips.inboxTip(now: start, dayKey: "d0", defaults: d), "one a day")
        let second = HelpTips.inboxTip(now: start.addingTimeInterval(86_400), dayKey: "d1", defaults: d)
        XCTAssertNotNil(second)
        XCTAssertNotEqual(second?.topic, first?.topic, "never twice")
        // After the first fourteen days: "Did you know?" at most once a week.
        let later = start.addingTimeInterval(15 * 86_400)
        XCTAssertEqual(HelpTips.inboxTip(now: later, dayKey: "d15", defaults: d)?.kind, .didYouKnow)
        XCTAssertNil(HelpTips.inboxTip(now: later.addingTimeInterval(6 * 86_400), dayKey: "d21", defaults: d))
        XCTAssertEqual(HelpTips.inboxTip(now: later.addingTimeInterval(7 * 86_400), dayKey: "d22", defaults: d)?.kind,
                       .didYouKnow)
        HelpTips.setEnabled(false, defaults: d)
        XCTAssertNil(HelpTips.inboxTip(now: later.addingTimeInterval(30 * 86_400), dayKey: "d45", defaults: d),
                     "the tips switch covers both")
    }

    func testATipMessageCarriesItsTopicInItsId() {
        let m = HelpTips.message(for: .backup, kind: .didYouKnow)
        XCTAssertEqual(m.id, "did-you-know:backup")
        XCTAssertEqual(m.body, HelpTopic.backup.body)
        var inbox = AppMessageInbox()
        _ = inbox.upsert(kind: .didYouKnow, id: m.id, title: m.title, body: m.body, now: 1_800_000_000)
        XCTAssertEqual(HelpTips.topic(ofMessage: inbox.messages[0]), .backup)
        XCTAssertEqual(AppMessageKind.didYouKnow.priority.notificationKind, nil, "a tip never notifies")
    }
}
