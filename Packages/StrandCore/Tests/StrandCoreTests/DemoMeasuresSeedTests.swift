import XCTest
@testable import StrandCore
import StrandTraining
import WhoopStore

/// The demo's measured sessions fill the cards that read them: an offer for both thresholds, a steady ride, lengths with
/// strokes and running form.
final class DemoMeasuresSeedTests: XCTestCase {

    func testEveryMeasureCardHasSomethingToSay() async throws {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour) = (2026, 12, 9, 15)
        let now = try XCTUnwrap(Calendar.current.gregorianForDayKeys.date(from: parts)), nowTs = Int(now.timeIntervalSince1970)
        let store = try await WhoopStore.inMemory()
        let run = WorkoutRow(startTs: nowTs - 5 * 86_400, endTs: nowTs - 5 * 86_400 + 2_400, sport: "Running",
                             source: "my-whoop", durationS: 2_400, energyKcal: 420, avgHr: 146, maxHr: 166, strain: 50,
                             distanceM: 7_000, zonesJSON: nil, notes: nil, steps: nil)
        _ = try await store.upsertWorkouts([run], deviceId: "my-whoop")
        await DemoMeasuresSeed.write(store: store, now: now, calendar: .current)

        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
        let learned = await SessionMeasures.learn(reader: reader, maxHeartRate: 183, weightKg: 82, now: now)
        let power = try XCTUnwrap(learned.first { $0.kind == .cyclingPower }?.offer)
        XCTAssertEqual(power.learned.value, 250, accuracy: 5)
        let swim = try XCTUnwrap(learned.first { $0.kind == .swimSpeed }?.offer)
        XCTAssertEqual(swim.learned.value, 200 / 212, accuracy: 0.02)

        let sessions = await SessionMeasures.sessions(store: store, from: nowTs - 40 * 86_400, to: nowTs)
        let ride = try XCTUnwrap(sessions.last { $0.family == .cycling })
        let trace = await SessionMeasures.trace(ride, reader: reader)
        guard case .success(let steady) = SessionInsights.decoupling(trace, maxHeartRate: 183) else {
            return XCTFail("the newest ride says nothing about how steady it was")
        }
        XCTAssertEqual(steady.output, .power)
        XCTAssertTrue((1...6).contains(steady.percent), "\(steady.percent)")
        let lengths = try XCTUnwrap(sessions.last { $0.family == .swimming }?.lengths)
        XCTAssertEqual(lengths.count, 48)
        XCTAssertTrue(lengths.allSatisfy { $0.isValid && $0.strokes != nil })
        XCTAssertNotNil(sessions.first { $0.family == .running }?.series[.groundContact])
    }
}
