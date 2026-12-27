import XCTest
import StrandAnalytics
import StrandCore
import WhoopStore
@testable import NoopCore

/// The rhythm ops Android calls (phase 3, Q64, Q65, Q71): one sleep window, quiet hours and the training budget,
/// decided by the core with the ledger round-tripping through Kotlin as a string.
final class CoreRhythmTests: XCTestCase {
    private func run(_ op: String, _ args: [String: Any], reader: StoreReader) async throws -> [String: Any] {
        let json = await CoreRhythm.run(op, args: args, reader: reader) ?? "null"
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testTheLedgerStringRoundTripsAndNoBudgetDropsHere() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        // Noon today, local time: outside the standard window and its wind-down.
        let noon = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970) + 12 * 3_600
        var ledger = ""
        for i in 0..<3 {
            let out = try await run("notify.decide", ["kind": "strainTarget", "id": "n\(i)", "at": noon + i * 60,
                                                      "record": true, "ledger": ledger], reader: reader)
            XCTAssertEqual(out["decision"] as? String, "send")
            ledger = out["ledger"] as? String ?? ""
        }
        let fourth = try await run("notify.decide", ["kind": "trainingLoad", "id": "n4", "at": noon + 600,
                                                     "record": true, "ledger": ledger, "urgent": true], reader: reader)
        // The day's count is the conversation ledger's since decision 3 (2026-12-17): this op no longer drops for it.
        XCTAssertEqual(fourth["decision"] as? String, "send")
    }

    func testWithoutNightsTheWindowFallsBackToTheAlarm() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let w = try await run("sleep.window", ["alarmWakeMinute": 390, "sleepNeedMinutes": 480], reader: reader)
        XCTAssertEqual(w["source"] as? String, "alarm")
        XCTAssertEqual(w["bedtime"] as? Int, 22 * 60 + 30)
        let food = try await run("food.reminderTimes", ["alarmWakeMinute": 390, "sleepNeedMinutes": 480], reader: reader)
        XCTAssertEqual(food["morning"] as? Int, 7 * 60)
        XCTAssertEqual(food["eveningAllowed"] as? Bool, true)
    }

    func testAHeldOneIsNotedOnItsMorningAndTheWireSaysWhetherTheDayIsSettled() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        // 03:00 local: inside the standard window, so a detected session is held for the morning.
        let night = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970) + 3 * 3_600
        let held = try await run("notify.decide", ["kind": "activitySuggestion", "id": "s", "at": night,
                                                   "record": true, "ledger": ""], reader: reader)
        XCTAssertEqual(held["decision"] as? String, "hold")
        XCTAssertEqual(held["settles"] as? Bool, false)
        let until = try XCTUnwrap(held["until"] as? Int)
        let ledger = TrainingNotificationLedger.decode(held["ledger"] as? String)
        XCTAssertEqual(ledger.entries.first?.sentAt, until)
        // A strain nudge at the same hour is dropped for the night and is not settled; one dropped by the mode is.
        let night2 = try await run("notify.decide", ["kind": "strainTarget", "id": "t", "at": night, "ledger": ""],
                                   reader: reader)
        XCTAssertEqual(night2["reason"] as? String, "sleep")
        XCTAssertEqual(night2["settles"] as? Bool, false)
        let noon = night + 9 * 3_600
        let mode = try await run("notify.decide", ["kind": "strainTarget", "id": "t", "at": noon, "ledger": "",
                                                   "mode": "essentials"], reader: reader)
        XCTAssertEqual(mode["reason"] as? String, "mode")
        XCTAssertEqual(mode["settles"] as? Bool, true)
    }

    func testTheCoachNotesKeepToTheQuietHoursTheCoreResolved() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        defer { ForgeCoachNotes.night = (22 * 60, 7 * 60) }
        _ = try await run("notify.quiet", ["quietEnabled": true, "quietTimes": "custom", "quietStart": 20 * 60,
                                           "quietEnd": 6 * 60], reader: reader)
        XCTAssertEqual(ForgeCoachNotes.night.start, 20 * 60)
        XCTAssertEqual(ForgeCoachNotes.night.end, 6 * 60)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let at2030 = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 20, minute: 30))!
        let at0630 = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 6, minute: 30))!
        XCTAssertTrue(ForgeCoachNotes.isQuiet(at2030, calendar: cal))
        XCTAssertFalse(ForgeCoachNotes.isQuiet(at0630, calendar: cal))
    }
}
