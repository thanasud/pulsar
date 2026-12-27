import XCTest
import StrandAnalytics
import StrandCore
import WhoopStore
@testable import NoopCore

/// The wrist-alert ops Android calls (PR #124): the bridge carries the facts in and the core's answers out unchanged.
final class CoreWristTests: XCTestCase {
    private func run(_ op: String, _ args: [String: Any]) throws -> [String: Any] {
        let json = CoreWrist.run(op, args) ?? "null"
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func with(_ base: [String: Any], _ extra: [String: Any]) -> [String: Any] {
        base.merging(extra) { $1 }
    }

    /// Today at `minute` past local midnight, as unix seconds.
    private func today(_ minute: Int) -> Int {
        Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970) + minute * 60
    }

    func testQuietHoursCarryTheLeadAndTheSwitches() throws {
        let base: [String: Any] = ["enabled": true, "times": "sleep", "baseStart": 23 * 60, "baseEnd": 7 * 60,
                                   "lead": 60]
        let evening = try run("wrist.quiet", with(base, ["at": today(22 * 60 + 30)]))
        XCTAssertEqual(evening["quiet"] as? Bool, true)
        XCTAssertEqual(evening["start"] as? Int, 22 * 60)
        XCTAssertEqual(evening["end"] as? Int, 7 * 60)
        XCTAssertNotNil(evening["nextBoundaryMs"] as? Int64 ?? (evening["nextBoundaryMs"] as? Int).map(Int64.init))
        let noon = try run("wrist.quiet", with(base, ["at": today(12 * 60)]))
        XCTAssertEqual(noon["quiet"] as? Bool, false)
        // Do Not Disturb, when followed, counts only while quiet hours are on.
        XCTAssertEqual(try run("wrist.quiet", with(base, ["at": today(12 * 60), "dnd": true]))["quiet"] as? Bool,
                       true)
        XCTAssertEqual(try run("wrist.quiet", with(base, ["at": today(12 * 60), "dnd": true, "enabled": false]))["quiet"] as? Bool,
                       false)
        // The smart alarm ends the window it rang in.
        let rang = try run("wrist.quiet", with(base, ["at": today(6 * 60 + 30), "alarmAt": today(6 * 60)]))
        XCTAssertEqual(rang["quiet"] as? Bool, false)
        // The wearer's own times ignore the lead.
        let custom = try run("wrist.quiet", with(base, ["times": "custom", "at": today(22 * 60 + 30)]))
        XCTAssertEqual(custom["start"] as? Int, 23 * 60)
        XCTAssertEqual(custom["quiet"] as? Bool, false)
        XCTAssertEqual(custom["times"] as? String, "custom")
        // No stored choice: the wearer's own times once they set any, else the sleep window.
        XCTAssertEqual(try run("wrist.quiet", ["enabled": true, "customSet": true])["times"] as? String, "custom")
        XCTAssertEqual(try run("wrist.quiet", ["enabled": true])["times"] as? String, "sleep")
    }

    func testTheDecisionComesBackByName() throws {
        let facts: [String: Any] = ["master": true, "channelEnabled": true, "strapReady": true, "worn": true]
        XCTAssertEqual(try run("wrist.decide", facts)["decision"] as? String, "buzz")
        XCTAssertEqual(try run("wrist.decide", with(facts, ["quiet": true]))["decision"] as? String, "quiet")
        XCTAssertEqual(try run("wrist.decide", with(facts, ["quiet": true, "cue": "haptics.breathing"]))["decision"] as? String,
                       "buzz")
        XCTAssertEqual(try run("wrist.decide", with(facts, ["post": ["groupSummary": true]]))["decision"] as? String,
                       "keep")
        XCTAssertEqual(try run("wrist.decide", with(facts, ["post": ["update": true, "ongoing": true]]))["decision"] as? String,
                       "keep")
        XCTAssertEqual(try run("wrist.decide", [:])["decision"] as? String, "notReady")
    }

    func testThePlanAndTheStepsCrossTheBridge() throws {
        let out = try run("wrist.plan", ["kind": "UntilTapped", "loops": 2, "delay": 5, "timeout": 9_999,
                                         "dismiss": true, "source": "external"])
        let plan = try XCTUnwrap(out["plan"] as? [String: Any])
        XCTAssertEqual(plan["repeats"] as? Bool, true)
        XCTAssertEqual(plan["pulses"] as? Int, 2)
        XCTAssertEqual(plan["timeoutMs"] as? Int, WristAlertRepeat.hardStopSeconds * 1000)
        let tap = try XCTUnwrap(out["tap"] as? [String: Any])
        XCTAssertEqual(tap["stop"] as? Bool, true)
        XCTAssertEqual(tap["dismiss"] as? Bool, true)
        XCTAssertEqual(out["remembersSilence"] as? Bool, true)
        let step = try run("wrist.step", ["dueMs": 0, "nowMs": 100, "remainingMs": 60_000, "intervalMs": 5000,
                                          "valid": true])
        XCTAssertEqual(step["step"] as? String, "buzz")
        XCTAssertEqual(step["nextDueMs"] as? Int, 5000)
        XCTAssertEqual(try run("wrist.step", ["remainingMs": 0, "valid": true])["step"] as? String, "timedOut")
        XCTAssertEqual(try run("wrist.step", ["remainingMs": 10, "valid": false])["step"] as? String, "gone")
    }

    func testCallsAndBuzzPayloads() throws {
        let call = try run("wrist.call", ["incoming": true, "phoneCallAlerts": true, "waited": true, "ringing": true])
        XCTAssertEqual(call["waits"] as? Bool, true)
        XCTAssertEqual(call["mayBuzz"] as? Bool, false)
        XCTAssertEqual(try run("wrist.buzzPayload", ["pulses": 3, "family": "whoop4"])["payload"] as? [Int], [2, 2, 0, 0, 0])
        XCTAssertEqual(try run("wrist.buzzPayload", ["pulses": 3, "family": "whoop5"])["payload"] as? [Int], [2, 3, 0, 0, 0])
    }

    func testAnEmptyStoreConfirmsNoWake() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let now = Int(Date().timeIntervalSince1970)
        let json = await CoreRhythm.run("notify.confirmedWake", args: ["windowStart": now - 8 * 3600, "at": now],
                                        reader: reader) ?? "null"
        let out = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertTrue(out["wake"] == nil || out["wake"] is NSNull)
    }
}
