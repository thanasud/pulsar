import XCTest
@testable import NoopCore
import StrandTraining
import WhoopStore

/// The stage 5 operations as Kotlin calls them: arguments and answers as JSON.
final class CoreTrainerExportTests: XCTestCase {
    private func json<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
    }

    /// Through text and back, as the bridge does it.
    private func call(_ op: String, _ args: [String: Any], store: WhoopStore? = nil) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: args)
        let read = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let db: WhoopStore
        if let store { db = store } else { db = try await WhoopStore.inMemory() }
        let ran = await CoreTrainerExport.run(op, read, store: db)
        let answer = try XCTUnwrap(ran)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])
    }

    /// `XCTAssertEqual` and `XCTUnwrap` take autoclosures, which cannot await.
    private func same<T: Equatable>(_ a: T?, _ b: T?, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a, b, message, line: line)
    }
    private func need<T>(_ value: T?, line: UInt = #line) throws -> T { try XCTUnwrap(value, line: line) }

    private var ride: StudioSession {
        StudioSession(id: "s1", family: .cycling, effort: .hard, title: "Intervals", weekday: .monday, minutes: 45,
                      content: .endurance(StudioEndurance(steps: [
                          StudioStep(id: "on", role: .work, length: .seconds(60), target: .criticalPowerShare(low: 1, high: 1.1)),
                          StudioStep(id: "off", role: .recover, length: .seconds(30), target: .effort(.recovery)),
                      ])))
    }
    private var athlete: AthleteProfile {
        var p = AthleteProfile(computedFor: "2026-12-22")
        p.criticalPower = StudioEstimate(value: 200, basis: .personal)
        return p
    }

    func testOtherOperationsPassThrough() async throws {
        let store = try await WhoopStore.inMemory()
        for op in ["intervalsICU.plan", "studio.load", "food.plan"] {
            let answer = await CoreTrainerExport.run(op, [:], store: store)
            XCTAssertNil(answer, op)
        }
    }

    // MARK: Files

    func testEveryFileOfASessionIsWrittenAndWorded() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("offers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func offers(_ athlete: AthleteProfile?) async throws -> [[String: Any]] {
            var args: [String: Any] = ["session": try json(ride), "directory": folder.path]
            if let athlete { args["profile"] = try json(athlete) }
            let answer = try await call("sessionFile.offers", args)
            return try need(answer["offers"] as? [[String: Any]])
        }
        let all = try await offers(athlete)
        XCTAssertEqual(all.compactMap { $0["id"] as? String },
                       ["zwo-percent", "fit-absolute", "fit-percent", "erg-absolute", "mrc-percent"])
        for offer in all {
            let path = try need(offer["path"] as? String)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), path)
        }
        XCTAssertEqual(Set(all.compactMap { $0["path"] as? String }).count, 5, "the two FIT files do not share a place")
        let without = try await offers(nil)
        let watts = try need(without.first { $0["id"] as? String == "erg-absolute" })
        XCTAssertNil(watts["path"])
        XCTAssertEqual(watts["line"] as? String, "This file needs your threshold power. Add it to your training profile.")
    }

    // MARK: The trainer

    func testATrainerFromStartToHandBack() async throws {
        let token = try need(try await call("trainer.open", [:])["token"] as? String)
        func trainer(_ op: String, _ now: Double, _ more: [String: Any] = [:]) async throws -> [String: Any] {
            try await call("trainer." + op, more.merging(["token": token, "now": now]) { a, _ in a })
        }
        func writes(_ page: [String: Any]) -> [String] {
            (page["actions"] as? [[String: Any]] ?? []).compactMap { $0["write"] as? String }
        }
        // Power target (bit 3), 25 to 800 W in steps of 5.
        let ready = try await trainer("connected", 1, ["featureHex": "0040000008000000", "powerRangeHex": "190020030500"])
        XCTAssertEqual(ready["phase"] as? String, "ready")
        XCTAssertEqual(ready["range"] as? [String: Int], ["minimum": 25, "maximum": 800, "step": 5, "start": 100, "press": 10, "highest": 800])
        XCTAssertNil(ready["startBlocker"])

        let unpressed = try await trainer("start", 2, ["watts": 200])
        XCTAssertEqual(unpressed["error"] as? String, "press", "no start without the wearer's tap")
        let stale = try await trainer("start", 60, ["watts": 200, "wearerPressed": true, "pressedAt": 2])
        XCTAssertEqual(stale["refusal"] as? String, "pressNotFresh")
        XCTAssertEqual(writes(stale), [])

        same(writes(try await trainer("start", 61, ["watts": 203, "wearerPressed": true, "pressedAt": 61])), ["00"])
        same(writes(try await trainer("answer", 62, ["hex": "800001"])), ["07"])
        same(writes(try await trainer("answer", 63, ["hex": "80 07 01"])), ["05cd00"])
        let refused = try await trainer("answer", 64, ["hex": "800504"])
        XCTAssertEqual((refused["lastRefusal"] as? [String: Any])?["result"] as? String, "failed")
        XCTAssertEqual((refused["lastRefusal"] as? [String: Any])?["command"] as? String, "setTargetPower")

        let closing = try await call("trainer.close", ["token": token])
        XCTAssertEqual(closing["error"] as? String, "active", "a braking trainer is not forgotten")
        same(writes(try await trainer("stop", 65)), ["0801"])
        same(writes(try await trainer("answer", 66, ["hex": "800801"])), ["01"])
        let over = try await trainer("answer", 67, ["hex": "800101"])
        XCTAssertEqual(over["ended"] as? String, "stoppedByWearer")
        XCTAssertEqual(over["active"] as? Bool, false)
        let log = try need(try await call("trainer.log", ["token": token])["log"] as? String)
        XCTAssertTrue(log.contains("answer setTargetPower failed code=4"), log)
        same(try await call("trainer.close", ["token": token])["closed"] as? Bool, true)
        same(try await trainer("tick", 68)["error"] as? String, "token")
    }

    func testBadBytesAreRefused() async throws {
        let token = try need(try await call("trainer.open", [:])["token"] as? String)
        for hex in ["8", "zz", "+1"] {
            let answer = try await call("trainer.answer", ["token": token, "now": 1, "hex": hex])
            XCTAssertEqual(answer["error"] as? String, "bytes", hex)
        }
        same(try await call("trainer.tick", ["token": token])["error"] as? String, "now")
        let bike = try await call("trainer.bikeData", ["hex": "4400b80bb400c800"])
        XCTAssertEqual(bike["watts"] as? Int, 200)
        XCTAssertEqual(bike["cadence"] as? Double, 90)
        XCTAssertNil(bike["heartRate"])
    }

    // MARK: Files

    func testFiles() async throws {
        let session = try json(ride), profile = try json(athlete)
        let formats = try need(try await call("sessionFile.formats", ["session": session])["formats"] as? [[String: Any]])
        XCTAssertEqual(formats.compactMap { $0["format"] as? String }, ["zwo", "fit", "erg", "mrc"])
        let fit = try await call("sessionFile.write", ["session": session, "format": "fit", "profile": profile, "createdAt": 1_798_000_000])
        XCTAssertEqual(fit["filename"] as? String, "Intervals.fit")
        XCTAssertNotNil((fit["base64"] as? String).flatMap { Data(base64Encoded: $0) })
        let refused = try await call("sessionFile.write", ["session": session, "format": "erg"])
        XCTAssertEqual(refused["refusal"] as? String, "thresholdMissing")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zwo").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let zwo = try await call("sessionFile.write", ["session": session, "format": "zwo", "path": path, "name": "Vier"])
        XCTAssertNil(zwo["base64"])
        XCTAssertTrue(try String(contentsOfFile: path, encoding: .utf8).contains("<name>Vier</name>"))
    }

    // MARK: Pacing

    func testPacing() async throws {
        let open = try await call("pacing.open", ["session": try json(ride), "profile": try json(athlete)])
        let token = try XCTUnwrap(open["token"] as? String)
        XCTAssertEqual((open["events"] as? [[String: Any]])?.first?["cue"] as? String, "start")
        let page = try await call("pacing.tick", ["token": token, "seconds": 20, "watts": 190])
        let now = try XCTUnwrap(page["pacing"] as? [String: Any])
        XCTAssertEqual(now["trainerWatts"] as? Int, 210)
        XCTAssertEqual(now["position"] as? String, "below")
        XCTAssertEqual((now["band"] as? [String: Any])?["measure"] as? String, "power")
        _ = try await call("pacing.pause", ["token": token, "paused": true])
        let held = try await call("pacing.tick", ["token": token, "seconds": 60])
        XCTAssertEqual((held["pacing"] as? [String: Any])?["stepIndex"] as? Int, 0, "a pause stands still")
        _ = try await call("pacing.pause", ["token": token, "paused": false])
        let next = try await call("pacing.tick", ["token": token, "seconds": 40])
        XCTAssertEqual((next["pacing"] as? [String: Any])?["stepIndex"] as? Int, 1)
        same(try await call("pacing.close", ["token": token])["closed"] as? Bool, true)
    }
}
