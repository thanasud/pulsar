import Foundation
import StrandAnalytics
import StrandCore
import XCTest
@testable import NoopCore

/// The one-page goal editor on Android is `CoachGoalEditorView`: it loads a goal as typed, judges the draft with the
/// shared gates and saves through `CoachGoalStore.commit`, which keeps the goal's identity and route.
@MainActor
final class CoreGoalEditorTests: XCTestCase {
    private var saved: CoachGoalStore!

    // The async forms: Linux XCTest refuses a synchronous override in a main-actor class, Apple's takes either.
    override func setUp() async throws {
        try await super.setUp()
        saved = CoachGoalStore.shared
        CoachGoalStore.shared = CoachGoalStore(defaults: UserDefaults(suiteName: "goal-editor-\(UUID().uuidString)")!)
    }

    override func tearDown() async throws {
        CoachGoalStore.shared = saved
        try await super.tearDown()
    }

    private func pastDue() -> CoachGoal {
        CoachGoal(kind: .run, title: "5k without stopping", baseline: 3, target: 5,
                  targetDate: Date().addingTimeInterval(-86_400))
    }

    func testLoadFillsTheFieldsFromTheGoal() {
        let goal = pastDue()
        CoachGoalStore.shared.goals = [goal]
        let s = CoreGoalEditor.run("goals.editor.load", ["id": goal.id.uuidString], weightKg: 0)
        XCTAssertTrue(s.found)
        XCTAssertEqual(s.draft.title, "5k without stopping")
        XCTAssertEqual(s.draft.baseline, "3")
        XCTAssertEqual(s.draft.target, "5")
        XCTAssertTrue(s.draft.hasTargetDate)
        XCTAssertTrue(s.draft.targetDateTouched, "an existing goal's own answer counts as the wearer's choice")
        XCTAssertTrue(s.canSave)
        XCTAssertNil(s.limit, "editing a goal never collides with itself")
    }

    /// "Extend the date": a later date keeps the goal's id, history and creation date.
    func testExtendingTheDateKeepsTheGoal() throws {
        let goal = pastDue()
        CoachGoalStore.shared.goals = [goal]
        var s = CoreGoalEditor.run("goals.editor.load", ["id": goal.id.uuidString], weightKg: 0)
        let later = Date().addingTimeInterval(30 * 86_400).timeIntervalSince1970
        var draft = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s.draft)) as? [String: Any])
        draft["targetDate"] = later
        s = CoreGoalEditor.run("goals.editor.save", ["id": goal.id.uuidString, "draft": draft], weightKg: 0)
        XCTAssertTrue(s.saved)
        let stored = try XCTUnwrap(CoachGoalStore.shared.goal(id: goal.id))
        XCTAssertEqual(CoachGoalStore.shared.goals.count, 1)
        XCTAssertEqual(stored.targetDate?.timeIntervalSince1970 ?? 0, later, accuracy: 1)
        XCTAssertEqual(stored.createdAt, goal.createdAt)
        XCTAssertEqual(stored.history.last?.what, "Goal updated")
    }

    func testSameStartAndTargetBlocksSave() {
        let goal = pastDue()
        CoachGoalStore.shared.goals = [goal]
        let s = CoreGoalEditor.run("goals.editor", ["id": goal.id.uuidString,
            "draft": ["kind": "run", "title": "5k", "baseline": "4", "target": "4,0", "hasTargetDate": true,
                      "targetDateTouched": true, "targetDate": Date().timeIntervalSince1970 + 86_400]], weightKg: 0)
        XCTAssertFalse(s.rangeIsUsable)
        XCTAssertFalse(s.canSave)
    }

    func testKindFollowsTheDateDefaultUntilTouched() {
        let s = CoreGoalEditor.run("goals.editor.kind", ["draft": ["kind": "run", "title": "x", "hasTargetDate": true,
                                                                   "targetDateTouched": false], "to": "recovery"], weightKg: 0)
        XCTAssertEqual(s.draft.kind, "recovery")
        XCTAssertFalse(s.draft.hasTargetDate)
        XCTAssertNotNil(s.kindNote)
        let kept = CoreGoalEditor.run("goals.editor.kind", ["draft": ["kind": "run", "title": "x", "hasTargetDate": true,
                                                                      "targetDateTouched": true], "to": "recovery"], weightKg: 0)
        XCTAssertTrue(kept.draft.hasTargetDate)
    }

    /// Changing to a kind another active goal holds offers to replace that one, as the iOS editor does.
    func testAnotherActiveGoalOfTheKindOffersToReplace() {
        let goal = pastDue()
        let sleep = CoachGoal(kind: .sleep, title: "Sleep 8 h", baseline: 7, target: 8)
        CoachGoalStore.shared.goals = [goal, sleep]
        let s = CoreGoalEditor.run("goals.editor", ["id": goal.id.uuidString,
            "draft": ["kind": "sleep", "title": "Sleep", "baseline": "7", "target": "7.5"]], weightKg: 0)
        XCTAssertEqual(s.limit, "kind")
        XCTAssertEqual(s.replaceId, sleep.id.uuidString)
    }

    func testAMissingGoalIsNotSaved() {
        let s = CoreGoalEditor.run("goals.editor.save", ["id": UUID().uuidString,
            "draft": ["kind": "run", "title": "x", "baseline": "1", "target": "2"]], weightKg: 0)
        XCTAssertFalse(s.found)
        XCTAssertFalse(s.saved)
        XCTAssertTrue(CoachGoalStore.shared.goals.isEmpty)
    }

    // MARK: - A weight goal: its start and its unit

    private func weightGoal(band: Double? = nil) -> CoachGoal {
        CoachGoal(kind: .weight, title: "Down", baseline: 95, target: 85, targetDate: Date().addingTimeInterval(140 * 86_400),
                  templateId: GoalTemplateID.weightLose.rawValue, measure: .init(metric: .weight, band: band))
    }

    private func day(_ ago: Double) -> String { StoreReader.localDayKey(Date().addingTimeInterval(-ago * 86_400)) }

    private func weighIn(_ ago: Double, _ kg: Double) -> WeightEntry {
        WeightEntry(id: day(ago), day: day(ago), value: kg, source: .manual, takenAt: nil, note: nil)
    }

    private func object(_ d: CoreGoalEditor.Draft) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as? [String: Any])
    }

    private func imperial(_ body: () throws -> Void) rethrows {
        let before = UserDefaults.standard.string(forKey: UnitPrefs.systemKey)
        UserDefaults.standard.set(UnitSystem.imperial.rawValue, forKey: UnitPrefs.systemKey)
        defer { UserDefaults.standard.set(before, forKey: UnitPrefs.systemKey) }
        try body()
    }

    func testAStartDaySavesItsWeighInAsTheStart() throws {
        let goal = weightGoal()
        CoachGoalStore.shared.goals = [goal]
        let history = [weighIn(0, 90), weighIn(61, 98), weighIn(90, 99)]
        var d = try object(CoreGoalEditor.run("goals.editor.load", ["id": goal.id.uuidString], weightKg: 0, history: history).draft)
        d["startDay"] = day(60)
        let s = CoreGoalEditor.run("goals.editor.save", ["id": goal.id.uuidString, "draft": d], weightKg: 0, history: history)
        XCTAssertTrue(s.saved)
        XCTAssertEqual(s.startReadingKg, 98)
        XCTAssertEqual(s.startReadingDay, day(61))
        let stored = try XCTUnwrap(CoachGoalStore.shared.goal(id: goal.id))
        XCTAssertEqual(stored.baseline, 98)
        XCTAssertEqual(stored.target, 85)
        XCTAssertEqual(stored.measure?.startDay, day(60))
        XCTAssertEqual(StoreReader.localDayKey(stored.measurementStart), day(60))
        // Loading it again and going back to a typed start drops the day.
        var again = try object(CoreGoalEditor.run("goals.editor.load", ["id": goal.id.uuidString], weightKg: 0, history: history).draft)
        XCTAssertEqual(again["startDay"] as? String, day(60))
        again["startDay"] = nil
        again["baseline"] = "96"
        XCTAssertTrue(CoreGoalEditor.run("goals.editor.save", ["id": goal.id.uuidString, "draft": again], weightKg: 0, history: history).saved)
        XCTAssertNil(CoachGoalStore.shared.goal(id: goal.id)?.measure?.startDay)
        XCTAssertEqual(CoachGoalStore.shared.goal(id: goal.id)?.baseline, 96)
    }

    func testAStartBelowTheTargetIsSaidAndNotSaved() throws {
        let goal = weightGoal()
        CoachGoalStore.shared.goals = [goal]
        let history = [weighIn(0, 90), weighIn(60, 83)]
        var d = try object(CoreGoalEditor.draft(of: goal))
        d["startDay"] = day(60)
        let s = CoreGoalEditor.run("goals.editor.save", ["id": goal.id.uuidString, "draft": d], weightKg: 0, history: history)
        XCTAssertFalse(s.saved)
        XCTAssertFalse(s.canSave)
        XCTAssertNotNil(s.startProblem)
        XCTAssertEqual(CoachGoalStore.shared.goal(id: goal.id)?.baseline, 95)
        d["startDay"] = day(400)
        let none = CoreGoalEditor.run("goals.editor", ["id": goal.id.uuidString, "draft": d], weightKg: 0, history: history)
        XCTAssertFalse(none.canSave)
        XCTAssertNotNil(none.startProblem)
        XCTAssertNil(none.startReadingKg)
    }

    /// The review of a goal the coach drafted follows the unit too; a field left alone keeps its exact kilograms.
    func testAReviewedWeightDraftIsShownAndTypedInPounds() throws {
        try imperial {
            let goal = CoachGoal(kind: .weight, title: "Lighter", baseline: 95, target: 85)
            let proposal = CoachGoalSetupProposal(goal: .init(operation: .create, goal: goal), routines: [], rationale: "")
            CoachGoalSetupProposalStore.shared.propose(proposal)
            let opened = try XCTUnwrap(CoreGoalReview.run("coach.drafts.goal.open", ["id": proposal.id.uuidString]).goal)
            XCTAssertEqual(opened.baseline, "209.4")
            XCTAssertEqual(opened.target, "187.4")
            XCTAssertTrue(opened.targetLabel.hasSuffix("(lb)"))
            _ = CoreGoalReview.run("coach.drafts.goal.set", ["target": "187.4"])
            _ = CoreGoalReview.run("coach.drafts.goal.set", ["baseline": "220"])
            _ = CoreGoalReview.run("coach.drafts.goal.apply", ["stage": "start"])
            let saved = try XCTUnwrap(CoachGoalStore.shared.goals.first { $0.title == "Lighter" })
            XCTAssertEqual(saved.target, 85)
            XCTAssertEqual(try XCTUnwrap(saved.baseline), 99.79, accuracy: 0.01)
        }
    }

    func testPoundsAreShownTypedAndStoredAsKilograms() throws {
        try imperial {
            let goal = weightGoal()
            CoachGoalStore.shared.goals = [goal]
            let loaded = CoreGoalEditor.run("goals.editor.load", ["id": goal.id.uuidString], weightKg: 0)
            XCTAssertEqual(loaded.draft.baseline, "209.4")
            XCTAssertEqual(loaded.draft.target, "187.4")
            XCTAssertEqual(loaded.labels["from"], "From (lb)")
            XCTAssertEqual(loaded.kinds.first { $0.id == "weight" }?.unit, "lb")
            var d = try object(loaded.draft)
            d["baseline"] = "220"
            XCTAssertTrue(CoreGoalEditor.run("goals.editor.save", ["id": goal.id.uuidString, "draft": d], weightKg: 0).saved)
            let stored = try XCTUnwrap(CoachGoalStore.shared.goal(id: goal.id))
            XCTAssertEqual(try XCTUnwrap(stored.baseline), 99.79, accuracy: 0.01)
            XCTAssertEqual(stored.target, 85, "a field left alone keeps its stored value exactly")
        }
    }

    func testAPaceIsJudgedFromTodayAndInTheWearersUnit() throws {
        let goal = weightGoal()
        CoachGoalStore.shared.goals = [goal]
        var d = try object(CoreGoalEditor.draft(of: goal))
        d["startDay"] = day(120)
        d["targetDate"] = Date().addingTimeInterval(70 * 86_400).timeIntervalSince1970
        let args: [String: Any] = ["id": goal.id.uuidString, "draft": d]
        XCTAssertNil(CoreGoalEditor.run("goals.editor", args, weightKg: 90, history: [weighIn(0, 90), weighIn(120, 110)]).warning)
        try imperial {
            let brisk = CoreGoalEditor.run("goals.editor", args, weightKg: 100, history: [weighIn(0, 100), weighIn(120, 110)])
            XCTAssertTrue(try XCTUnwrap(brisk.warning).contains("lb/week"))
        }
    }

    /// The pace warning in full, in the wearer's unit and with the app's decimal mark.
    func testAPaceWarningNamesThePaceAndItsShareOfTheWeight() throws {
        var goal = weightGoal()
        goal.baseline = 100
        goal.target = 90
        goal.targetDate = Date().addingTimeInterval(70 * 86_400)
        let pace = GoalSafetyGate.assess(goal: goal, bodyWeightKg: 100)
        XCTAssertEqual(pace.verdict, .aggressive)
        let one = UnitFormatter.localizedMark("1.00"), share = UnitFormatter.percentText(UnitFormatter.localizedMark("1.0"))
        XCTAssertTrue(try XCTUnwrap(pace.warning)
            .hasPrefix("That's \(one) kg/week (\(share) of your body weight every week), on the brisk side."))
    }

    /// Android looks the same sentences up in the shipped translations. Asked of the shim itself: on the Mac
    /// `String(localized:)` is Apple's own and does not read that table.
    func testThePaceWarningIsInTheShippedTranslations() {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        defer { CoreLocalization.load(nil, language: nil) }
        CoreLocalization.load(root.appendingPathComponent("Tools/translations/de.json"), language: "de")
        let rate = "1,00 kg/Woche", share = "1,0 %"
        XCTAssertEqual(AndroidLocalizedString("\(rate) (\(share) of your body weight every week)").resolved,
                       "1,00 kg/Woche (1,0 % deines Körpergewichts jede Woche)")
        XCTAssertEqual(AndroidLocalizedString("That's \(rate), on the brisk side. Doable, but keep an eye on your recovery and remember that I plan your training, not your nutrition.").resolved,
                       "Das sind 1,00 kg/Woche, eher zügig. Machbar, aber achte auf deine Erholung und denk daran, dass ich dein Training plane, nicht deine Ernährung.")
    }

    func testAGoalThatKeepsAWeightHasNoStart() {
        let goal = weightGoal(band: 1)
        CoachGoalStore.shared.goals = [goal]
        XCTAssertFalse(CoreGoalEditor.run("goals.editor.load", ["id": goal.id.uuidString], weightKg: 0).allowsWeightStart)
    }
}
