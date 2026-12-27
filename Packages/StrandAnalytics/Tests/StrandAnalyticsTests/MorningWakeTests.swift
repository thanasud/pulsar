import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class MorningWakeTests: XCTestCase {
    private let sleepEnd = 1_765_500_000 / 60 * 60 // minute-aligned

    /// Builds a 1 Hz-style stream with `steps` counted inside each given minute offset from `sleepEnd`.
    private func makeSamples(walkingMinutes: [Int], stepsPerMinute: Int = 15, baseCounter: Int = 100) -> [StepSample] {
        var samples: [StepSample] = []
        var counter = baseCounter
        // Anchor sample before walking so the first increment is counted.
        if let first = walkingMinutes.min() {
            samples.append(StepSample(ts: sleepEnd + first * 60 - 1, counter: counter, activityClass: 0))
        }
        for offset in walkingMinutes {
            let start = sleepEnd + offset * 60
            // 1 Hz samples across the first `stepsPerMinute` seconds, 1 tick/s (well inside plausibility).
            for s in 0..<stepsPerMinute {
                counter = (counter + 1) & 0xFFFF
                samples.append(StepSample(ts: start + s, counter: counter, activityClass: 1))
            }
        }
        return samples
    }

    func testToiletTripThenStillIsFalse() {
        let steps = makeSamples(walkingMinutes: [2, 4, 6])
        XCTAssertFalse(MorningWake.isUp(sleepEndTs: sleepEnd, steps: steps, nowTs: sleepEnd + 60 * 60, confirmed: false))
    }

    func testTwoToiletTrips70MinutesApartIsFalse() {
        let steps = makeSamples(walkingMinutes: [2, 4, 6, 76, 78, 80])
        XCTAssertFalse(MorningWake.isUp(sleepEndTs: sleepEnd, steps: steps, nowTs: sleepEnd + 120 * 60, confirmed: false))
    }

    func testGettingReadyIsTrueFromMinute14AndFalseAtMinute8() {
        let steps = makeSamples(walkingMinutes: [2, 3, 7, 11, 14])
        XCTAssertFalse(MorningWake.isUp(sleepEndTs: sleepEnd, steps: steps, nowTs: sleepEnd + 8 * 60, confirmed: false))
        XCTAssertTrue(MorningWake.isUp(sleepEndTs: sleepEnd, steps: steps, nowTs: sleepEnd + 14 * 60, confirmed: false))
    }

    func testNoStepsWaitsThreeHours() {
        XCTAssertFalse(MorningWake.isUp(sleepEndTs: sleepEnd, steps: [], nowTs: sleepEnd + 3 * 3600 - 1, confirmed: false))
        XCTAssertTrue(MorningWake.isUp(sleepEndTs: sleepEnd, steps: [], nowTs: sleepEnd + 3 * 3600, confirmed: false))
    }

    func testConfirmedIsImmediatelyTrue() {
        XCTAssertTrue(MorningWake.isUp(sleepEndTs: sleepEnd, steps: [], nowTs: sleepEnd, confirmed: true))
    }

    func testCounterResetAndLargeWrapMakeNoWalking() {
        // A reset from 1000 down to 0 wraps to 64536 (>= maxStepDelta 512), so StepsCounter rejects it.
        var samples: [StepSample] = []
        for offset in [2, 3, 7, 11, 14] {
            let start = sleepEnd + offset * 60
            samples.append(StepSample(ts: start, counter: 1000, activityClass: 1))
            samples.append(StepSample(ts: start + 1, counter: 0, activityClass: 1))
            samples.append(StepSample(ts: start + 2, counter: 1000, activityClass: 1))
        }
        XCTAssertFalse(MorningWake.isUp(sleepEndTs: sleepEnd, steps: samples, nowTs: sleepEnd + 20 * 60, confirmed: false))
    }

    func testStepsBeforeSleepEndDoNotCount() {
        let steps = makeSamples(walkingMinutes: [-14, -11, -7, -3, -2])
        XCTAssertFalse(MorningWake.isUp(sleepEndTs: sleepEnd, steps: steps, nowTs: sleepEnd + 30 * 60, confirmed: false))
    }

    func testNightGrewThresholdsAndNil() {
        XCTAssertFalse(MorningWake.nightGrew(fromMinutes: 300, toMinutes: 344))
        XCTAssertTrue(MorningWake.nightGrew(fromMinutes: 300, toMinutes: 345))
        XCTAssertFalse(MorningWake.nightGrew(fromMinutes: nil, toMinutes: 345))
        XCTAssertFalse(MorningWake.nightGrew(fromMinutes: 300, toMinutes: nil))
        XCTAssertFalse(MorningWake.nightGrew(fromMinutes: nil, toMinutes: nil))
    }
}
