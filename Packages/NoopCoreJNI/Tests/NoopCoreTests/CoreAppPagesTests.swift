import XCTest
@testable import NoopCore

/// The one page table both phones read (`AppPages`), and its way to Android (`pages.all`).
final class CoreAppPagesTests: XCTestCase {
    private let everything = AppPages.Switches(cycle: true, ageless: true, dailyRhythm: true, beatToBeat: true, coach: true)

    func testEveryPageInAListIsFoundByTheSearch() {
        let found = Set(AppPages.searchable(everything))
        for tab in AppPages.Tab.allCases {
            for row in AppPages.list(tab, everything).flatMap(\.rows) where !row.id.isAction {
                XCTAssertTrue(found.contains(row.id), "\(row.id) stands under \(tab) and the search misses it")
            }
        }
    }

    func testEveryPageHasWordsOfItsOwnAndEveryNameIsUsedOnce() {
        let pages = AppPages.searchable(everything)
        for id in pages { XCTAssertFalse(AppPages.keywords(id).isEmpty, "\(id) is found by its title only") }
        XCTAssertEqual(Set(pages.map(AppPages.title)).count, pages.count, "two pages share a name")
    }

    /// The menus of 13.8.0 gave pages new names and new places. No two pages share a name, whichever phone shows them.
    func testEveryNameStandsForOnePage() {
        let names = AppPages.ID.allCases.filter { !$0.isAction || $0 == .addSleep }.map(AppPages.title)
        XCTAssertEqual(Set(names).count, names.count, "\(Dictionary(grouping: names, by: { $0 }).filter { $1.count > 1 }.keys)")
    }

    /// Whoever types the name a page had before 13.8.0 still finds it.
    func testOldNamesStillFindTheirPage() {
        let old: [(String, AppPages.ID)] = [
            ("momentum", .momentum), ("inbox", .messages), ("training studio", .trainingStudio), ("race", .race),
            ("plans and exercises", .routines), ("workouts", .workouts), ("endurance", .endurance),
            ("fitness and progress", .fitness), ("energy", .energyDay), ("energy plan", .energyPlan),
            ("hydration", .water), ("food data", .foodData), ("alarms", .alarms), ("night test", .alarms),
            ("live readings", .live), ("ageless", .ageless), ("what works", .whatWorks), ("all metrics", .allMetrics),
            ("compare", .compare), ("breathe", .breathe), ("body", .body), ("automations", .automations),
        ]
        for (name, page) in old {
            let words = AppPages.keywords(page).map { $0.lowercased() } + [AppPages.title(page).lowercased()]
            XCTAssertTrue(words.contains { $0.contains(name) }, "\(name) no longer finds \(page)")
        }
    }

    func testNoPageStandsTwiceAndNoColourTwiceInOneGroup() {
        let hue: [AppPages.Topic: AppPages.Hue] = [.heart: .red, .sleep: .indigo, .training: .orange, .food: .green, .water: .teal,
                                                   .coach: .purple, .body: .pink, .device: .blue, .mind: .mint, .journal: .brown,
                                                   .goals: .yellow, .neutral: .gray]
        let groups = AppPages.Tab.allCases.flatMap { AppPages.list($0, everything) }
        let rows = groups.flatMap(\.rows)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        for group in groups {
            let hues = group.rows.map { $0.hue ?? hue[$0.topic]! }
            XCTAssertEqual(Set(hues).count, hues.count, "a colour twice in \(group.title ?? "the list")")
        }
    }

    /// The two largest parts of Training were reached only through the followed plan's card (navigation round 2026-12-23).
    func testTheStudioAndTheRaceLeadTrainingsList() {
        XCTAssertEqual(AppPages.list(.training).first?.rows.prefix(2).map(\.id), [.trainingStudio, .race])
    }

    func testASwitchTakesItsRowOutOfTheListAndTheSearch() {
        let off = AppPages.Switches(cycle: false, ageless: false, dailyRhythm: false, beatToBeat: false, coach: false)
        let gone: Set<AppPages.ID> = [.cycle, .ageless, .dailyRhythm, .heartRhythm, .coach]
        XCTAssertTrue(gone.isDisjoint(with: AppPages.searchable(off)))
        XCTAssertTrue(gone.isDisjoint(with: AppPages.list(.health, off).flatMap(\.rows).map(\.id)))
    }

    func testAndroidGetsTheSameTable() async throws {
        let text = await CoreCall.run("pages.all", #"{"cycle":true,"dailyRhythm":true}"#)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let search = try XCTUnwrap(json["search"] as? [[String: Any]])
        XCTAssertEqual(search.compactMap { $0["id"] as? String }, AppPages.searchable(everything).map(\.rawValue))
        let lists = try XCTUnwrap(json["lists"] as? [String: [[String: Any]]])
        XCTAssertEqual(Set(lists.keys), Set(AppPages.Tab.allCases.map(\.rawValue)))
        let rows = try XCTUnwrap(lists["health"]).flatMap { $0["rows"] as? [[String: Any]] ?? [] }
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }, AppPages.list(.health, everything).flatMap(\.rows).map(\.id.rawValue))
        XCTAssertEqual(rows.first { $0["id"] as? String == "dailyRhythm" }?["subtitle"] as? String, "From the Lab · Your rhythm age")
    }
}
