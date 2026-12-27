import StrandCore
import StrandTraining
import WhoopStore
import XCTest
@testable import NoopCore

/// The `measures.*`, `thresholds.*`, `radar.*` and `sensors.*` ops as Android calls them.
final class CoreMeasuresTests: XCTestCase {

    private func object(_ text: String?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(text).utf8)) as? [String: Any], text ?? "nil")
    }

    private func reader() async throws -> StoreReader {
        StoreReader(store: try await WhoopStore.inMemory(), activeDeviceId: "strap", registeredWhoopIds: ["strap"])
    }

    private func add(_ start: Int, _ sport: String, _ store: WhoopStore) async throws -> [String: Any] {
        try await store.upsertWorkouts([WorkoutRow(
            startTs: start, endTs: start + 3_600, sport: sport, source: "manual", durationS: 3_600, energyKcal: nil, avgHr: nil,
            maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)], deviceId: "strap")
        return ["deviceId": "strap", "startTs": start, "sport": sport]
    }

    func testWhatIsSavedComesBackInTheSession() async throws {
        let reader = try await reader()
        let swim = try await add(1_790_000_000, "Swimming", reader.store)
        var args = swim
        args["endTs"] = 1_790_003_600; args["source"] = "health-connect"
        args["series"] = ["speed": [[1_790_000_001, 1.1], [1_790_000_002, 1.2]]]
        args["lengths"] = [["startTs": 1_790_000_000, "seconds": 25, "meters": 25, "strokes": 18, "style": "freestyle"]]
        let saved = try object(await CoreMeasures.run("measures.save", args, reader: reader))
        XCTAssertEqual(saved["kinds"] as? [String], ["speed"])
        let session = try object(await CoreMeasures.run("measures.session", swim, reader: reader))
        XCTAssertEqual((session["swim"] as? [String: Any])?["swolf"] as? Double, 43)
        XCTAssertEqual(((session["series"] as? [[String: Any]])?.first)?["source"] as? String, "health-connect")
        XCTAssertEqual((session["decoupling"] as? [String: Any])?["reason"] as? String, "noHeartRate")
        args["series"] = ["warp": [[1, 1]]]
        let refused = try object(await CoreMeasures.run("measures.save", args, reader: reader))
        XCTAssertEqual(refused["error"] as? String, "kind")
    }

    /// A ride with a power meter as Android sends it: packets in, the series with the saved workout.
    func testTheSensorsOfAWorkoutAreSavedWithIt() async throws {
        let reader = try await reader()
        let ride = try await add(1_790_000_000, "Cycling", reader.store)
        _ = CoreMeasures.sensors("sensors.live.begin", ["startTs": 1_790_000_000])
        for s in 0..<20 {
            _ = CoreMeasures.sensors("sensors.live.packet", ["sensor": "A", "uuid": "2A63", "hex": "0000c800", "at": 1_790_000_000 + s])
        }
        let now = try object(CoreMeasures.sensors("sensors.live.now", ["at": 1_790_000_020]))
        XCTAssertEqual(now["watts"] as? Double, 200)
        var args = ride
        args["endTs"] = 1_790_003_600
        let done = try object(await CoreMeasures.run("measures.finishSensors", args, reader: reader))
        XCTAssertEqual(done["kinds"] as? [String], ["power"])
        let waiting = try object(await CoreMeasures.run("measures.waitingForHealth", ["from": 1_789_999_000, "to": 1_790_010_000],
                                                        reader: reader))
        XCTAssertEqual((waiting["sessions"] as? [[String: Any]])?.first?["family"] as? String, "cycling")
    }

    func testAMergedWorkoutTakesItsMeasurementsAlong() async throws {
        let reader = try await reader()
        let old = try await add(1_790_000_000, "Cycling", reader.store), new = try await add(1_790_000_000, "Gravel", reader.store)
        var args = old
        args["source"] = "bluetooth"; args["endTs"] = 1_790_003_600; args["series"] = ["power": [[1_790_000_000, 210]]]
        _ = await CoreMeasures.run("measures.save", args, reader: reader)
        let done = try object(await CoreMeasures.run("measures.carry", ["from": [old], "to": new], reader: reader))
        XCTAssertEqual(done["ok"] as? Bool, true)
        let moved = try await reader.store.sessionSeries(for: XCTUnwrap(CoreMeasures.key(new)))
        XCTAssertEqual(moved.first?.grid.values, [210])
    }

    /// Android moves an edited workout's laps through the old op; the measurements follow on the same call.
    func testAnEditedWorkoutKeepsWhatWasMeasured() async throws {
        let reader = try await reader()
        let old = try await add(1_790_000_000, "Cycling", reader.store), new = try await add(1_790_000_060, "Cycling", reader.store)
        var args = old
        args["source"] = "bluetooth"; args["endTs"] = 1_790_003_600; args["series"] = ["power": [[1_790_000_100, 210]]]
        _ = await CoreMeasures.run("measures.save", args, reader: reader)
        let done = try object(await CoreIntervals.run("intervals.moveLaps", ["from": old, "to": new], store: reader.store))
        XCTAssertEqual(done["ok"] as? Bool, true)
        let moved = try await reader.store.sessionSeries(for: XCTUnwrap(CoreMeasures.key(new)))
        XCTAssertEqual(moved.first?.grid.values, [210])
    }

    func testAnOfferGoesBackAsItCameAndIsKept() async throws {
        let reader = try await reader()
        // As `thresholds.learn` answers it and the phone sends it back.
        let raw: [String: Any] = ["kind": "swimSpeed", "learned": ["method": "poolLengths", "value": 1.2, "low": 1.16, "high": 1.24,
                                                                   "efforts": [Any](), "reserve": 20, "atLeast": true]]
        let done = try object(await CoreMeasures.run("thresholds.answer", ["offer": raw, "answer": "accepted"], reader: reader))
        XCTAssertEqual(done["ok"] as? Bool, true)
        let kept = try await reader.store.thresholdDecisions()
        XCTAssertEqual(kept.map(\.value), [1.2])
        _ = await CoreMeasures.run("thresholds.clear", ["kind": "swimSpeed"], reader: reader)
        let after = try await reader.store.thresholdDecisions()
        XCTAssertNil(ThresholdOffers.current(.swimSpeed, in: after))
        let bad = try object(await CoreMeasures.run("thresholds.answer", ["offer": raw, "answer": "maybe"], reader: reader))
        XCTAssertEqual(bad["ok"] as? Bool, false)
    }

    func testTheRadarAnswersWithReasonsWhenNothingIsKnown() async throws {
        let reader = try await reader()
        let picture = try object(await CoreMeasures.run("radar.read", [
            "race": ["sport": "running", "seconds": 14_400, "distanceM": 42_195, "ascentM": 0], "maxHR": 190], reader: reader))
        let axes = try XCTUnwrap(picture["axes"] as? [[String: Any]])
        XCTAssertEqual(axes.count, 5)
        XCTAssertTrue(axes.allSatisfy { $0["ratio"] == nil && $0["gap"] != nil })
        XCTAssertNil(picture["focus"])
    }

    func testASensorCheckNeedsNoStore() throws {
        let answer = try object(CoreMeasures.sensors("sensors.diagnose", [
            "device": "powerMeter", "startedAt": 0, "events": [
                ["type": "connected", "at": 1], ["type": "service", "at": 1.5, "uuid": "1818", "characteristics": ["2A63"]],
                ["type": "packet", "at": 2, "uuid": "2A63", "hex": "2000fa00e8030008"],
                ["type": "error", "at": 3, "stage": "disconnect", "domain": "androidGatt", "code": 8],
            ]]))
        XCTAssertEqual(answer["verdict"] as? String, "works")
        XCTAssertEqual(((answer["heard"] as? [String: Any])?["power"] as? [String: Any])?["last"] as? Double, 250)
        XCTAssertTrue((answer["report"] as? String)?.contains("disconnect androidGatt 8") ?? false)
        XCTAssertNil(CoreMeasures.bytes("abc"))
        XCTAssertNil(CoreMeasures.bytes("zz"))
    }
}
