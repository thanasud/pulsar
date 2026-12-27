import XCTest
import StrandTraining
import WhoopStore
@testable import StrandCore

/// The coach's Studio tools against a real store: drafts only, never an active plan, and nothing past the safety layer.
final class StudioCoachDeskTests: XCTestCase {

    private let catalog = TrainingStarterCatalog.exercises

    private func env(limits: PlanLimits = .init(), now: Int = 1_000) -> StudioCoachEnvironment {
        StudioCoachEnvironment(catalog: catalog, profile: AthleteProfile(experience: .intermediate, computedFor: "2026-12-10"),
                               limits: limits,
                               defaults: .init(today: "2026-12-10", weekStart: .monday, experience: .intermediate),
                               now: now)
    }

    private let plan: [String: Any] = [
        "title": "Base block",
        "goals": [["id": "fit", "kind": "health"]],
        "days": [["weekday": "monday", "minutes": 60], ["weekday": "thursday", "minutes": 45]],
        "phases": [["kind": "base", "weeks": 3, "sessions": [
            ["weekday": "monday", "exercises": [["exercise_id": "noop:back-squat", "sets": 3, "reps": 8, "rir": 2],
                                                ["exercise_id": "noop:push-up", "set_count": 3, "reps": "8-12", "rir": 2]]],
            ["weekday": "thursday", "family": "running", "minutes": 35, "effort": "easy"],
        ]]],
    ]

    private func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    func testProposeStoresADraftOfTheCoachAndNeverActivates() async throws {
        let store = try await WhoopStore.inMemory()
        let reply = await StudioCoachDesk.propose(
            ["plan": plan, "coach_notes": "Two days to start.",
             "critiques": [["wish": "Five days", "recommendation": "Two days", "why": "Start where the week has room."]]],
            store: store, env: env(), wearerMessage: "I want to get fit")
        XCTAssertTrue(json(reply)["status"].map { "\($0)".contains("DRAFT") } ?? false, reply)
        let rows = try await store.studioPlans()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.status, .draft)
        let stored = try XCTUnwrap(rows.first?.plan)
        XCTAssertEqual(stored.origin, .coach)
        XCTAssertEqual(stored.coachNotes, "Two days to start.")
        XCTAssertEqual(stored.critiques.first?.recommendation, "Two days")
        XCTAssertEqual(stored.wearerMessage, "I want to get fit")
        let active = try await store.activeStudioPlan()
        XCTAssertNil(active)
    }

    func testProposeFromACandidateWithChanges() async throws {
        let store = try await WhoopStore.inMemory()
        let request: [String: Any] = ["goals": [["kind": "health"]],
                                      "days": [["weekday": "tue", "minutes": 45], ["weekday": "sat", "minutes": 60]]]
        let reply = await StudioCoachDesk.propose(
            ["candidate": "balanced", "request": request, "changes": [["op": "set_title", "title": "My week"]]],
            store: store, env: env(), wearerMessage: nil)
        let stored = try await store.studioPlans().first?.plan
        XCTAssertEqual(stored?.title, "My week", reply)
        XCTAssertEqual(stored?.origin, .coach)
        XCTAssertEqual(stored?.strategy, .balanced)
        XCTAssertTrue(stored?.id.hasPrefix("coach-") ?? false)
    }

    func testRevisingTheFollowedPlanMakesANewDraftAndLeavesItAlone() async throws {
        let store = try await WhoopStore.inMemory()
        _ = await StudioCoachDesk.propose(["plan": plan], store: store, env: env(), wearerMessage: nil)
        let first = try await store.studioPlans().first?.id
        let id = try XCTUnwrap(first)
        _ = try await store.setStudioPlanStatus(id: id, .active, now: 2_000)

        let reply = await StudioCoachDesk.revise(
            ["plan_id": id, "changes": [["op": "move_session", "week": 2, "session_id": "p1-s2", "weekday": "friday"]]],
            store: store, env: env(now: 3_000))
        let rows = try await store.studioPlans()
        XCTAssertEqual(rows.count, 2, reply)
        let followed = try XCTUnwrap(rows.first { $0.id == id })
        XCTAssertEqual(followed.status, .active)
        XCTAssertNil(followed.plan?.overrides[1], "the followed plan is unchanged")
        let draft = try XCTUnwrap(rows.first { $0.id != id })
        XCTAssertEqual(draft.status, .draft)
        XCTAssertEqual(draft.plan?.week(1).first { $0.id == "p1-s2" }?.weekday, .friday)
        XCTAssertTrue(reply.contains("is unchanged"), reply)
    }

    /// Plan S5.6: what the coach changed in a draft can be taken back, until the wearer starts the plan.
    func testACoachChangeIsTakenBack() async throws {
        let store = try await WhoopStore.inMemory()
        _ = await StudioCoachDesk.propose(["plan": plan], store: store, env: env(now: 1_000), wearerMessage: nil)
        let first = try await store.studioPlans().first
        let before = try XCTUnwrap(first)
        _ = await StudioCoachDesk.revise(
            ["plan_id": before.id, "changes": [["op": "move_session", "week": 2, "session_id": "p1-s2", "weekday": "friday"]]],
            store: store, env: env(now: 3_000))
        let changes = try await store.trainingChanges()
        XCTAssertEqual(changes.map(\.source), [.coach, .coach])
        let revision = try XCTUnwrap(changes.first)
        XCTAssertEqual(revision.planBefore, before.json)
        let undone = try await store.undoTrainingChange(id: revision.id, now: 4_000)
        XCTAssertTrue(undone)
        let restored = try await store.studioPlan(id: before.id)
        XCTAssertEqual(restored?.json, before.json)

        _ = try await store.setStudioPlanStatus(id: before.id, .active, now: 5_000)
        let made = try XCTUnwrap(changes.last)
        let refused = try await store.undoTrainingChange(id: made.id, now: 6_000)
        XCTAssertFalse(refused, "a started plan is the wearer's")
    }

    func testImportKeepsTheSourceTextAndMarksTheOrigin() async throws {
        let store = try await WhoopStore.inMemory()
        _ = await StudioCoachDesk.importPlan(["plan": plan, "source_text": "Mon: squats 3x8\nThu: easy run 35'"],
                                             store: store, env: env())
        let stored = try await store.studioPlans().first?.plan
        XCTAssertEqual(stored?.origin, .imported)
        XCTAssertEqual(stored?.wearerMessage, "Mon: squats 3x8\nThu: easy run 35'")
        XCTAssertTrue(stored?.phases.first?.template.allSatisfy { $0.reasons.contains(.keptFromImport) } ?? false)
    }

    func testTheSafetyStopStoresNothing() async throws {
        let store = try await WhoopStore.inMemory()
        let reply = await StudioCoachDesk.propose(["plan": plan], store: store, env: env(limits: PlanLimits(stop: true)),
                                                  wearerMessage: nil)
        XCTAssertTrue(reply.hasPrefix("No plan"), reply)
        let rows = try await store.studioPlans()
        XCTAssertTrue(rows.isEmpty)
        XCTAssertTrue(StudioCoachDesk.solve(["goals": [["kind": "health"]]], env: env(limits: PlanLimits(stop: true)))
            .hasPrefix("No plan"))
    }

    func testAnInvalidPlanIsNotStored() async throws {
        let store = try await WhoopStore.inMemory()
        var bad = plan
        bad["phases"] = [["kind": "base", "weeks": 2, "sessions": [
            ["weekday": "monday", "exercises": [["exercise_id": "squat", "sets": 3, "reps": 8]]]]]]
        let reply = await StudioCoachDesk.propose(["plan": bad], store: store, env: env(), wearerMessage: nil)
        XCTAssertTrue(reply.contains("find_exercises"), reply)
        let rows = try await store.studioPlans()
        XCTAssertTrue(rows.isEmpty)
    }

    func testContextAndAuditReadWithoutWriting() async throws {
        let store = try await WhoopStore.inMemory()
        _ = await StudioCoachDesk.propose(["plan": plan], store: store, env: env(), wearerMessage: nil)
        let context = json(await StudioCoachDesk.context(store: store, env: env()))
        XCTAssertEqual((context["drafts"] as? [Any])?.count, 1)
        let first = try await store.studioPlans().first?.id
        let id = try XCTUnwrap(first)
        let audit = json(await StudioCoachDesk.audit(["plan_id": id], store: store, env: env()))
        XCTAssertEqual(audit["status"] as? String, "draft")
        XCTAssertNotNil(audit["audit"])
        let unknown = await StudioCoachDesk.audit(["plan_id": "nope"], store: store, env: env())
        XCTAssertTrue(unknown.contains(id), unknown)
        let rows = try await store.studioPlans()
        XCTAssertEqual(rows.count, 1)
    }
}
