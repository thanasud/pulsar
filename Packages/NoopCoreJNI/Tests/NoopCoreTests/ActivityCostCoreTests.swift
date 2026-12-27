import Foundation
import XCTest
@testable import NoopCore
import StrandAnalytics
import StrandCore
import WhoopStore

/// The line on a workout's page (`ActivityCostText`, shared by both phones) and the Android ops behind it.
final class ActivityCostCoreTests: XCTestCase {
    private func cost(_ delta: Double, days: Int?, sport: String = "Football", n: Int = 12) -> ActivityCost {
        ActivityCost(sport: sport, delta: delta, meanNextMorning: 60 - delta, baselineMean: 60, daysToBaseline: days,
                     n: n, confidence: .solid)
    }

    func testTheLineSaysHowFarHowLongAndFromHowMany() {
        XCTAssertEqual(ActivityCostText.line(cost(9.2, days: 2)),
                       "After football your Charge is usually 9 lower, back after 2 days (12 sessions).")
        XCTAssertEqual(ActivityCostText.line(cost(9.2, days: nil)),
                       "After football your Charge is usually 9 lower and takes more than a week to come back (12 sessions).")
        XCTAssertEqual(ActivityCostText.line(cost(2, days: 1)),
                       "After football your Charge is usually 2 lower the next morning (12 sessions).")
        XCTAssertEqual(ActivityCostText.line(cost(-4, days: 1)),
                       "After football your Charge is usually 4 higher the next morning (12 sessions).")
        XCTAssertEqual(ActivityCostText.line(cost(0.4, days: 1)),
                       "After football your Charge is usually about the same the next morning (12 sessions).")
    }

    func testASportInsideASentenceKeepsOnlyTheCapitalsItOwns() {
        let en = Locale(identifier: "en_GB"), de = Locale(identifier: "de_DE")
        XCTAssertEqual(ActivityCostText.sportInSentence("Strength Training", locale: en), "strength training")
        XCTAssertEqual(ActivityCostText.sportInSentence("Table tennis", locale: en), "table tennis")
        XCTAssertEqual(ActivityCostText.sportInSentence("American football", locale: en), "American football")
        XCTAssertEqual(ActivityCostText.sportInSentence("HIIT", locale: en), "HIIT")
        XCTAssertEqual(ActivityCostText.sportInSentence("Football", locale: de), "Football", "a noun keeps its capital")
        XCTAssertEqual(ActivityCostText.sportInSentence("Sunday Ride with Sam", locale: en), "Sunday Ride with Sam",
                       "a name the wearer typed is theirs")
    }

    func testTheOpsAnswerFromTheStore() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "my-whoop", mac: nil, name: "WHOOP")
        let now = Date()
        var workouts: [WorkoutRow] = [], charge: [String: Double] = [:]
        func key(_ daysAgo: Int) -> String { StoreReader.localDayKey(now.addingTimeInterval(-Double(daysAgo) * 86_400)) }
        for i in 0..<105 { charge[key(i)] = 70 }
        for i in 1...10 {
            let ago = i * 10
            let start = Int(now.addingTimeInterval(-Double(ago) * 86_400).timeIntervalSince1970)
            workouts.append(WorkoutRow(startTs: start, endTs: start + 1_800, sport: "Football", source: "manual",
                                       durationS: 1_800, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                                       distanceM: nil, zonesJSON: nil, notes: nil, steps: nil))
            charge[key(ago - 1)] = 61
        }
        try await store.upsertDailyMetrics(charge.map {
            DailyMetric(day: $0.key, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: nil, avgHrv: nil, recovery: $0.value, strain: nil, exerciseCount: nil)
        }, deviceId: "my-whoop")
        try await store.upsertWorkouts(workouts, deviceId: "my-whoop")
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])

        let listAnswer = await CoreActivityCost.run("activity.costs", args: [:], reader: reader, now: now)
        let list = try XCTUnwrap(listAnswer)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(list.utf8)) as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["solid"] as? Bool, true)
        let usualAnswer = await CoreActivityCost.run("activity.usual", args: ["sport": "Football"], reader: reader, now: now)
        let usual = try XCTUnwrap(usualAnswer)
        XCTAssertTrue(usual.contains("9 lower"), usual)
        let otherAnswer = await CoreActivityCost.run("activity.usual", args: ["sport": "Yoga"], reader: reader, now: now)
        let other = try XCTUnwrap(otherAnswer)
        XCTAssertFalse(other.contains("Yoga"), other)
        let none = await CoreActivityCost.run("activity.list", args: [:], reader: reader, now: now)
        XCTAssertNil(none, "the hint operations are not this file's")
    }

    /// Nights after demanding days sit five beats higher: the workout's page says so, and its own night is placed.
    func testTheEchoAnswersFromTheStore() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "my-whoop", mac: nil, name: "WHOOP")
        // Noon: a workout before four in the morning belongs to the evening before.
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3_600)
        func key(_ daysAgo: Int) -> String { StoreReader.localDayKey(now.addingTimeInterval(-Double(daysAgo) * 86_400)) }
        try await store.upsertDailyMetrics((0..<90).map { ago in
            // Yesterday (1) was demanding, and so was every third day before it.
            DailyMetric(day: key(ago), totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: ago % 3 == 0 ? 60 : 54 + ago % 2, avgHrv: 40 + Double(ago % 4), recovery: nil,
                        strain: [30, 80, 10][ago % 3] + Double(ago % 7), exerciseCount: nil)
        }, deviceId: "my-whoop")
        let start = Int(now.addingTimeInterval(-86_400).timeIntervalSince1970)
        try await store.upsertWorkouts([WorkoutRow(startTs: start, endTs: start + 3_600, sport: "Running", source: "manual",
                                                   durationS: 3_600, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                                                   distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)], deviceId: "my-whoop")
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: ["my-whoop"])
        let answer = await CoreActivityCost.run("activity.echo", args: ["startTs": start], reader: reader, now: now)
        let card = try XCTUnwrap(answer)
        XCTAssertTrue(card.contains("60 bpm") && card.contains("Higher than usual"), card)
        XCTAssertTrue(card.contains("bpm higher than after easy days"), card)
        let morningAnswer = await CoreActivityCost.run("activity.echoMorning", args: [:], reader: reader, now: now)
        let morning = try XCTUnwrap(morningAnswer)
        XCTAssertTrue(morning.contains("The night after running"), morning)
    }
}
