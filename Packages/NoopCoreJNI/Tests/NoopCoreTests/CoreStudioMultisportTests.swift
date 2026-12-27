import XCTest
@testable import NoopCore
import StrandCore
import StrandTraining
import WhoopStore

/// A triathlon through the bridge the Android pages use: the demo's plan, its goal's sheet and a session's sheet.
final class CoreStudioMultisportTests: XCTestCase {
    private func call(_ op: String, _ args: [String: Any] = [:], _ reader: StoreReader) async throws -> [String: Any] {
        let text = await CoreStudio.run(op, args, reader: reader)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    func testTheDemoTriathlonIsFollowedAndItsRunFollowsItsRide() async throws {
        let reader = StoreReader(store: try await WhoopStore.inMemory(), activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let page = try await call("studio.entry.demoPage", ["page": "triathlon"], reader)
        let json = try JSONSerialization.data(withJSONObject: try XCTUnwrap(page["plan"] as? [String: Any]))
        let plan = try JSONDecoder().decode(StudioPlan.self, from: json)
        XCTAssertEqual(plan.goals.goals.first?.multisport?.format, .triOlympic)
        let week = plan.week(0), run = try XCTUnwrap(week.first { $0.brickAfter != nil })
        XCTAssertEqual(week.first { $0.id == run.brickAfter }?.family, .cycling)
        // Asked a second time, the plan that is followed stays.
        let again = try await call("studio.entry.demoPage", ["page": "triathlon"], reader)
        XCTAssertEqual((again["plan"] as? [String: Any])?["id"] as? String, plan.id)
    }

    func testASessionsSheetOffersOtherRidesAndTheTreadmill() async throws {
        let reader = StoreReader(store: try await WhoopStore.inMemory(), activeDeviceId: "my-whoop", registeredWhoopIds: [])
        func object<T: Encodable>(_ value: T) throws -> Any {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        }
        let setup = try object(StudioSetup())
        let ride = StudioSession(id: "q", family: .cycling, effort: .threshold,
                                 title: StudioSessionTitle.threshold.english(.cycling), weekday: .tuesday, minutes: 75,
                                 content: .endurance(StudioEndurance(steps: [
                                     StudioStep(id: "w", role: .work, length: .seconds(600), target: .effort(.threshold))])))
        let sheet = try await call("studio.plan.sheet", ["session": try object(ride), "setup": setup], reader)
        let rides = try XCTUnwrap(sheet["rides"] as? [String])
        XCTAssertGreaterThan(rides.count, 1)
        XCTAssertEqual(Set(rides).count, rides.count)
        XCTAssertNil(sheet["treadmill"])
        let chosen = try await call("studio.plan.sheet", ["session": try object(ride), "setup": setup, "edit": ["ride": 0]], reader)
        let session = try XCTUnwrap(chosen["session"] as? [String: Any])
        XCTAssertEqual(session["id"] as? String, "q")
        XCTAssertFalse((chosen["rides"] as? [String] ?? []).contains(rides[0]), "the chosen ride is no other ride")

        let run = StudioSession(id: "r", family: .running, effort: .easy, title: "Easy run", weekday: .wednesday, minutes: 40,
                                content: .endurance(StudioEndurance(steps: [
                                    StudioStep(id: "m", role: .steady, length: .seconds(2400), target: .effort(.easy))])))
        let before = try await call("studio.plan.sheet", ["session": try object(run), "setup": setup], reader)
        XCTAssertEqual(before["treadmill"] as? Bool, false)
        let belt = try await call("studio.plan.sheet", ["session": try object(run), "edit": ["treadmill": true]], reader)
        XCTAssertEqual(belt["treadmill"] as? Bool, true)
        let back = try await call("studio.plan.sheet", ["session": try XCTUnwrap(belt["session"]), "edit": ["treadmill": false]], reader)
        XCTAssertEqual(back["treadmill"] as? Bool, false)
    }
}
