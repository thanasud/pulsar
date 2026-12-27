import Foundation
import XCTest
import StrandCore
import WhoopStore
@testable import NoopCore

/// The core answers behind the Android follow-ups of wave 2: the missed-goals question and the widgets' score age.
@MainActor
final class CoreFollowUpTests: XCTestCase {
    /// A ticked-by-hand goal left open yesterday is asked about once; Yes ticks it late and the question goes.
    func testMissedGoalIsAskedAndYesTicksItLate() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "owned-strap", registeredWhoopIds: [])
        let now = Date()
        let settings = CoreGoals.Settings(profileSex: "male", lastSync: nil, agelessEnabled: false, dismissedWorkoutSpans: [])
        let action = GoalAction(title: "Stretch", requirement: .manual, goalIds: [],
                                createdAt: now.addingTimeInterval(-5 * 86_400))
        try await CoreGoalState.change(store: store) { $0.actions.upsert(action) }
        let before = try await CoreGoals.snapshot(reader: reader, settings: settings, now: now)
        let asked = try XCTUnwrap(before.missed.first { $0.actionId == action.id.uuidString })
        XCTAssertEqual(before.missed.filter { $0.actionId == action.id.uuidString }.count, 1, "one question per goal")
        XCTAssertNil(asked.journalNote)

        let answer = await CoreGoals.answerMissed(store: store, actionId: asked.actionId, day: asked.day, yes: true, now: now)
        XCTAssertTrue(answer.ok)
        let ticked = try await CoreGoalState.read(store: store) { $0.actions.checkoffs.map(\.id) }
        XCTAssertTrue(ticked.contains(asked.id))
        let after = try await CoreGoals.snapshot(reader: reader, settings: settings, now: now)
        XCTAssertFalse(after.missed.contains { $0.id == asked.id })
    }

    /// The widgets' age follows `ScoreFreshness`: nothing for today's figures, a carried night by its day, stale past
    /// a day and a half.
    func testWidgetScoreAge() throws {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        let now = try XCTUnwrap(f.date(from: "2026-12-17 12:00")).timeIntervalSince1970
        func reply(_ args: [String: Any]) throws -> [String: Any] {
            let json = CoreWidgetAge.run(args)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }
        let fresh = try reply(["scoreDay": "2026-12-17", "asOf": now, "now": now])
        XCTAssertEqual(fresh["stale"] as? Bool, false)
        XCTAssertNil(fresh["charge"] as? [String: Any])
        let carried = try reply(["scoreDay": "2026-12-17", "chargeDay": "2026-12-16", "asOf": now, "now": now])
        XCTAssertEqual((carried["charge"] as? [String: Any])?["kind"] as? String, "yesterday")
        XCTAssertEqual((carried["scores"] as? [String: Any])?["kind"] as? String, "yesterday")
        let old = try reply(["scoreDay": "2026-12-15", "asOf": now - 40 * 3600, "now": now])
        XCTAssertEqual(old["stale"] as? Bool, true)
        XCTAssertEqual((old["charge"] as? [String: Any])?["kind"] as? String, "weekday")
        // 01:00 still belongs to the 17th (the app's day rolls at 04:00): its scores are today's, not yesterday's.
        let oneAM = now + 13 * 3600
        let smallHours = try reply(["scoreDay": "2026-12-17", "asOf": oneAM, "now": oneAM])
        XCTAssertNil(smallHours["charge"] as? [String: Any])
        XCTAssertEqual(ScoreFreshness.dayRolloverHour, LogicalDay.rolloverHour, "one day boundary for scores and widgets")
    }
}
