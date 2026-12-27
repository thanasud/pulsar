import StrandTraining
import WhoopStore
import XCTest
@testable import StrandCore

/// Sensor packets of a workout: decoded, kept by sensor, one series each, and safe across a crash. The packets are built
/// from the Bluetooth SIG field tables; no real sensor was involved.
final class SensorRecorderTests: XCTestCase {
    private let t0 = 1_790_000_000.0

    private func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
    /// 2A63: watts, and crank counts when given.
    private func power(_ watts: Int, crank: (Int, Int)? = nil) -> [UInt8] {
        le16(crank == nil ? 0 : 0x20) + le16(watts) + (crank.map { le16($0.0) + le16($0.1) } ?? [])
    }
    /// 2A53: speed and cadence.
    private func pod(_ speed: Double, _ cadence: Int) -> [UInt8] { [0x04] + le16(Int(speed * 256)) + [UInt8(cadence)] }
    /// 2AD2 with instantaneous speed, cadence and power.
    private func bike(_ kmh: Double, _ rpm: Double, _ watts: Int) -> [UInt8] {
        le16(0x44) + le16(Int(kmh * 100)) + le16(Int(rpm * 2)) + le16(watts)
    }

    func testAPowerMeterEndsUpInTheSavedWorkoutWithoutThePauses() async throws {
        let store = try await WhoopStore.inMemory()
        let row = WorkoutRow(startTs: Int(t0), endTs: Int(t0) + 120, sport: "Cycling", source: "manual", durationS: 120,
                             energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        try await store.upsertWorkouts([row], deviceId: "strap")
        let recording = SensorRecording()
        recording.packet(sensor: "A", uuid16: "2A63", power(400), at: t0 - 5)       // before the start: shown, not kept
        XCTAssertEqual(recording.live(at: t0 - 5).watts, 400)
        recording.begin(startTs: Int(t0), file: nil)
        for s in 0..<60 { recording.packet(sensor: "A", uuid16: "2A63", power(200), at: t0 + Double(s)) }
        recording.setPaused(true, at: t0 + 60)
        for s in 60..<90 { recording.packet(sensor: "A", uuid16: "2A63", power(0), at: t0 + Double(s)) }
        recording.setPaused(false, at: t0 + 90)
        for s in 90..<120 { recording.packet(sensor: "A", uuid16: "2A63", power(220), at: t0 + Double(s)) }
        let key = WorkoutKey(deviceId: "strap", startTs: Int(t0), sport: "Cycling")
        let kinds = try await recording.finish(for: key, endTs: Int(t0) + 120, store: store)
        XCTAssertEqual(kinds, [.power])
        let saved = try await store.sessionSeries(for: key)
        XCTAssertEqual(saved.first?.source, .bluetooth)
        XCTAssertEqual(saved.first?.grid.measuredSeconds, 90)
        XCTAssertNil(saved.first?.grid.value(at: Int(t0) + 70))
        XCTAssertFalse(recording.isRecording)
    }

    /// After a crash the same meter has a new number: its two halves are one ride. A second meter beside it is not mixed in.
    func testTheHalvesBeforeAndAfterACrashBelongTogether() {
        var r = SensorRecorder(isRecording: true)
        for s in 0..<35 { r.packet(sensor: "0", uuid16: "2A63", power(200), at: t0 + Double(s)) }
        for s in 40..<65 { r.packet(sensor: "1", uuid16: "2A63", power(300), at: t0 + Double(s)) }
        for s in 10..<30 { r.packet(sensor: "2", uuid16: "2A63", power(900), at: t0 + Double(s)) }
        let watts = r.readings()[.power] ?? []
        XCTAssertEqual(watts.count, 60)
        XCTAssertEqual(watts.map(\.ts), watts.map(\.ts).sorted())
        XCTAssertEqual(watts.map(\.value).max(), 300)
    }

    /// The next workout began before the last one was saved: each keeps its own values.
    func testAWorkoutSavedLateGetsItsOwnValues() async throws {
        let store = try await WhoopStore.inMemory()
        func row(_ start: Int) -> WorkoutRow {
            WorkoutRow(startTs: start, endTs: start + 60, sport: "Cycling", source: "manual", durationS: 60,
                       energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        }
        let a = Int(t0), b = Int(t0) + 100
        try await store.upsertWorkouts([row(a), row(b)], deviceId: "strap")
        let recording = SensorRecording()
        recording.begin(startTs: a, file: nil)
        for s in 0..<60 { recording.packet(sensor: "A", uuid16: "2A63", power(200), at: t0 + Double(s)) }
        recording.begin(startTs: b, file: nil)
        for s in 100..<130 { recording.packet(sensor: "A", uuid16: "2A63", power(300), at: t0 + Double(s)) }
        try await recording.finish(for: WorkoutKey(deviceId: "strap", startTs: a, sport: "Cycling"), endTs: a + 60, store: store)
        XCTAssertTrue(recording.isRecording, "the running one goes on")
        for s in 130..<160 { recording.packet(sensor: "A", uuid16: "2A63", power(300), at: t0 + Double(s)) }
        try await recording.finish(for: WorkoutKey(deviceId: "strap", startTs: b, sport: "Cycling"), endTs: b + 60, store: store)
        let first = try await store.sessionSeries(for: WorkoutKey(deviceId: "strap", startTs: a, sport: "Cycling")).first
        let second = try await store.sessionSeries(for: WorkoutKey(deviceId: "strap", startTs: b, sport: "Cycling")).first
        XCTAssertEqual(first?.grid.measuredSeconds, 60)
        XCTAssertEqual(first?.grid.value(at: a + 10), 200)
        XCTAssertEqual(second?.grid.measuredSeconds, 60)
        XCTAssertEqual(second?.grid.value(at: b + 10), 300)
        XCTAssertFalse(recording.isRecording)
    }

    /// Two workouts later: the first one has nothing left to save, and the running recording is not its own.
    func testALateSaveNeverTakesALaterRecording() async throws {
        let store = try await WhoopStore.inMemory()
        func key(_ start: Int) -> WorkoutKey { WorkoutKey(deviceId: "strap", startTs: start, sport: "Cycling") }
        let a = Int(t0), c = a + 200
        try await store.upsertWorkouts([a, c].map {
            WorkoutRow(startTs: $0, endTs: $0 + 60, sport: "Cycling", source: "manual", durationS: 60, energyKcal: nil,
                       avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        }, deviceId: "strap")
        let recording = SensorRecording()
        for start in [a, a + 100, c] { recording.begin(startTs: start, file: nil) }
        for s in 200..<260 { recording.packet(sensor: "A", uuid16: "2A63", power(300), at: t0 + Double(s)) }
        let late = try await recording.finish(for: key(a), endTs: a + 60, store: store)
        XCTAssertEqual(late, [])
        XCTAssertTrue(recording.isRecording, "the running one goes on")
        recording.discard(startedBefore: a + 60)
        XCTAssertTrue(recording.isRecording)
        let kinds = try await recording.finish(for: key(c), endTs: c + 60, store: store)
        XCTAssertEqual(kinds, [.power])
        XCTAssertFalse(recording.isRecording)
    }

    func testCadenceOutOfCrankTurnsAndStandingStillIsZero() {
        var r = SensorRecorder(isRecording: true)
        var turns = 0
        for s in 0..<20 {                                   // a turn and a half a second: 90 a minute
            turns += s % 2 == 0 ? 1 : 2
            r.packet(sensor: "A", uuid16: "2A63", power(150, crank: (turns, turns * 683 % 65_536)), at: t0 + Double(s))
        }
        XCTAssertEqual(r.live(at: t0 + 19).cadence ?? 0, 90, accuracy: 1)
        for s in 20..<100 { r.packet(sensor: "A", uuid16: "2A63", power(0, crank: (turns, turns * 683 % 65_536)), at: t0 + Double(s)) }
        XCTAssertEqual(r.live(at: t0 + 99).cadence, 0)
        // The first turn after a stop has no usable interval (the sensor's clock wraps after 64 seconds).
        r.packet(sensor: "A", uuid16: "2A63", power(150, crank: (turns + 1, 5)), at: t0 + 100)
        XCTAssertEqual(r.live(at: t0 + 100).cadence, 0)
        XCTAssertNil(r.live(at: t0 + 120).cadence, "an old value is not the value now")
    }

    func testAPodThatCountsOneFootIsDoubled() {
        var r = SensorRecorder(isRecording: true)
        for s in 0..<30 { r.packet(sensor: "P", uuid16: "2A53", pod(3, 85), at: t0 + Double(s)) }
        XCTAssertEqual(r.live(at: t0 + 29).cadence, 170)
        XCTAssertEqual(Set(r.readings()[.cadence]?.map(\.value) ?? []), [170])
        XCTAssertEqual(r.readings()[.speed]?.first?.value ?? 0, 3, accuracy: 0.01)
        var walk = SensorRecorder(isRecording: true)
        for s in 0..<30 { walk.packet(sensor: "P", uuid16: "2A53", pod(1.4, 105), at: t0 + Double(s)) }
        XCTAssertEqual(walk.readings()[.cadence]?.first?.value, 105, "a walk's steps are steps")
    }

    func testThePowerMeterGoesBeforeTheTrainerAndNothingIsAveraged() {
        var r = SensorRecorder(isRecording: true)
        for s in 0..<100 {
            r.packet(sensor: "trainer", uuid16: "2AD2", bike(30, 88, 190), at: t0 + Double(s))
            r.packet(sensor: "meter", uuid16: "2A63", power(204), at: t0 + Double(s))
        }
        XCTAssertEqual(Set(r.readings()[.power]?.map(\.value) ?? []), [204])
        XCTAssertEqual(r.readings()[.cadence]?.first?.value, 88)
        XCTAssertEqual(r.live(at: t0 + 99).watts, 204)
        // A meter that dropped out early leaves the ride to the trainer.
        for s in 100..<200 { r.packet(sensor: "trainer", uuid16: "2AD2", bike(30, 88, 190), at: t0 + Double(s)) }
        XCTAssertEqual(r.readings()[.power]?.count, 200)
    }

    func testAWheelSpeedIsShownAsAnEstimateAndNotStored() {
        var r = SensorRecorder(isRecording: true)
        for s in 0..<10 {
            let n = UInt32(s * 4)
            r.packet(sensor: "C", uuid16: "2A5B", [0x01] + [UInt8(n), 0, 0, 0] + le16(s * 1_024), at: t0 + Double(s))
        }
        let live = r.live(at: t0 + 9)
        XCTAssertEqual(live.speed ?? 0, 4 * 2.105, accuracy: 0.01)
        XCTAssertTrue(live.speedFromWheel)
        XCTAssertNil(r.readings()[.speed])
    }

    func testAfterACrashTheValuesAreThereAgain() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("sensors.txt")
        let first = SensorRecording()
        first.begin(startTs: Int(t0), file: file)
        for s in 0..<61 { first.packet(sensor: "5F-secret-name", uuid16: "2A63", power(210), at: t0 + Double(s)) }
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("secret"), "the file names no device")
        // The app died here. A half-written last line is skipped.
        try (text + "P 0 2A63 17900").write(to: file, atomically: true, encoding: .utf8)
        let second = SensorRecording()
        XCTAssertTrue(second.restore(startTs: Int(t0), file: file))
        second.packet(sensor: "5F-secret-name", uuid16: "2A63", power(210), at: t0 + 90)
        XCTAssertTrue(second.isRecording)
        let replayed = SensorRecording.replay(try String(contentsOf: file, encoding: .utf8))
        XCTAssertGreaterThanOrEqual(replayed.readings()[.power]?.count ?? 0, 55)
        // Another workout's file is not taken over.
        let third = SensorRecording()
        XCTAssertFalse(third.restore(startTs: Int(t0) + 999, file: file))
        third.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
