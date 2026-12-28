import XCTest
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import StrandCore

final class NightHeartRateTests: XCTestCase {
    private let onset = 1_766_000_000 / 300 * 300   // a 5-minute boundary
    private var night: NightHeartRate.Window {
        NightHeartRate.Window(day: "2026-12-17", onset: onset, wake: onset + 8 * 3_600)
    }

    private func buckets(from: Int, to: Int, bpm: Double) -> [HRBucket] {
        stride(from: from, to: to, by: 300).map { HRBucket(ts: $0, bpm: bpm, minBpm: bpm, maxBpm: bpm) }
    }

    func testTheGridLeavesAHoleWhereTheStoreHasNoStep() {
        let b = buckets(from: onset, to: onset + 900, bpm: 60).filter { $0.ts != onset + 300 }
        XCTAssertEqual(NightHeartRate.grid(b, from: onset, to: onset + 900), [60, nil, 60])
    }

    func testTheDipComparesTheNightWithTheWakingHoursBefore() throws {
        let b = buckets(from: onset - 12 * 3_600, to: onset, bpm: 80) + buckets(from: onset, to: night.wake, bpm: 60)
        let dip = try XCTUnwrap(NightHeartRate.dip(buckets: b, night: night, previousWake: nil))
        XCTAssertEqual(dip.awakeBpm, 80)
        XCTAssertEqual(dip.asleepBpm, 60)
        XCTAssertEqual(dip.percentLower, 25)
        XCTAssertEqual(dip.awakeHours, 12, accuracy: 0.01)
    }

    func testTheWakingHoursStopAtThePreviousNightsWake() throws {
        // A previous night ending two hours before onset leaves too few waking steps (24 < 30) for a comparison.
        let b = buckets(from: onset - 12 * 3_600, to: onset, bpm: 80) + buckets(from: onset, to: night.wake, bpm: 60)
        XCTAssertNil(NightHeartRate.dip(buckets: b, night: night, previousWake: onset - 2 * 3_600))
        let window = NightHeartRate.awakeWindow(night: night, previousWake: onset - 5 * 3_600)
        XCTAssertEqual(window.from, onset - 5 * 3_600)
    }

    func testNoDipWithoutEnoughHeartRateAsleep() {
        let b = buckets(from: onset - 12 * 3_600, to: onset, bpm: 80) + buckets(from: onset, to: onset + 3_600, bpm: 60)
        XCTAssertNil(NightHeartRate.dip(buckets: b, night: night, previousWake: nil))
    }

    private func samples(before start: Int, bpm: Int) -> [HRSample] {
        stride(from: start - 1_800, to: start, by: 60).map { HRSample(ts: $0, bpm: bpm) }
    }

    func testThePreSleepReadingNeedsAUsualFromEarlierNights() throws {
        let hr = samples(before: onset, bpm: 70)
        XCTAssertNil(NightHeartRate.preSleep(night: night, hr: hr, history: []), "no usual yet, so nothing to show")

        // Six earlier nights around 64, the newest yesterday.
        let history = (1...6).map {
            PreSleepHeartRateFeedback.HistoricalReading(day: String(format: "2026-12-%02d", 10 + $0),
                                                        meanBpm: $0.isMultiple(of: 2) ? 65 : 63)
        }
        let reading = try XCTUnwrap(NightHeartRate.preSleep(night: night, hr: hr, history: history))
        XCTAssertEqual(reading.meanBpm, 70)
        XCTAssertEqual(reading.usualBpm, 64)
        XCTAssertEqual(reading.deltaBpm, 6)
        XCTAssertEqual(reading.nights, 6)
    }

    func testNoPreSleepReadingFromAThinHalfHour() {
        let hr = Array(samples(before: onset, bpm: 70).prefix(5))
        let history = (1...6).map {
            PreSleepHeartRateFeedback.HistoricalReading(day: String(format: "2026-12-%02d", 10 + $0), meanBpm: 64)
        }
        XCTAssertNil(NightHeartRate.preSleep(night: night, hr: hr, history: history))
        XCTAssertNil(NightHeartRate.preSleepMean(night: night, hr: hr))
    }

    /// An eight-hour night at 66 bpm that drops to 55 after `step` 5-minute steps.
    private func settling(after step: Int) -> [HRBucket] {
        buckets(from: onset, to: onset + step * 300, bpm: 66)
            + buckets(from: onset + step * 300, to: night.wake, bpm: 55)
    }

    func testSettlesEarly() {
        XCTAssertEqual(NightHeartRate.settled(buckets: settling(after: 8), night: night),
                       NightHeartRate.Settled(at: onset + 8 * 300, minutes: 40))
    }

    func testABriefStirDoesNotDelayIt() {
        let stir = onset + 10 * 300
        let stirring = settling(after: 8).map {
            $0.ts == stir ? HRBucket(ts: stir, bpm: 66, minBpm: 66, maxBpm: 66) : $0
        }
        XCTAssertEqual(NightHeartRate.settled(buckets: stirring, night: night)?.minutes, 40)
    }

    func testSettlesLate() {
        XCTAssertEqual(NightHeartRate.settled(buckets: settling(after: 60), night: night)?.minutes, 300)
    }

    func testTheMomentIsTheStartOfAGridStep() {
        let late = NightHeartRate.Window(day: night.day, onset: onset - 120, wake: night.wake)
        XCTAssertEqual(NightHeartRate.settled(buckets: settling(after: 8), night: late),
                       NightHeartRate.Settled(at: onset + 8 * 300, minutes: 42))
    }

    func testNoMomentWhenItNeverSettlesOrTheNightIsFlat() {
        // Swinging all night: no half hour stays near the low.
        let swinging = (0..<96).map { i -> HRBucket in
            let bpm: Double = i < 6 || (i / 3).isMultiple(of: 2) ? 70 : 55
            return HRBucket(ts: onset + i * 300, bpm: bpm, minBpm: bpm, maxBpm: bpm)
        }
        XCTAssertNil(NightHeartRate.settled(buckets: swinging, night: night))
        XCTAssertNil(NightHeartRate.settled(buckets: buckets(from: onset, to: night.wake, bpm: 55), night: night))
    }

    func testNoMomentAfterAGapShortlyBeforeIt() {
        let gapped = settling(after: 20).filter { !(onset + 10 * 300..<onset + 13 * 300).contains($0.ts) }
        XCTAssertNil(NightHeartRate.settled(buckets: gapped, night: night))
        // The same gap an hour and more before the moment does not matter.
        let early = settling(after: 40).filter { !(onset + 10 * 300..<onset + 13 * 300).contains($0.ts) }
        XCTAssertNotNil(NightHeartRate.settled(buckets: early, night: night))
    }

    func testNoMomentFromTooLittleData() {
        let thin = settling(after: 8).filter { $0.ts < onset + 70 * 300 }
        XCTAssertNil(NightHeartRate.settled(buckets: thin, night: night), "under 80% of the night")
        let short = NightHeartRate.Window(day: night.day, onset: onset, wake: onset + 2 * 3_600)
        XCTAssertNil(NightHeartRate.settled(buckets: settling(after: 8), night: short))
    }

    func testTheUsualNeedsSevenNights() {
        XCTAssertNil(NightHeartRate.usualSettled([60, 70, 80, 90, 100, 110]))
        XCTAssertEqual(NightHeartRate.usualSettled([60, 70, 80, 90, 100, 110, 120]), 90)
    }
}
