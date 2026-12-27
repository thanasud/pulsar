import XCTest
@testable import StrandAnalytics

/// A workout bucket carrying the measuring watch's own recorded energy is priced with it, before heart rate,
/// pace and the sport's table; a bucket without one is priced exactly as before.
final class RecordedWorkoutEnergyBucketTests: XCTestCase {
    private let profile = UserProfile(weightKg: 80, heightCm: 180, age: 35, sex: "male")

    func testTheRecordedShareIsTheBucketsActiveEnergy() throws {
        let basal = try XCTUnwrap(Calories.bmrKcalPerDay(profile: profile)) / 86_400 * 300
        let rows = [
            WhoopEnergyBucket(start: 0, averageHR: 150, isWorkout: true, workoutRecordedActiveKcal: 33),
            // On foot with steps: pace would price it, the recorded figure wins.
            WhoopEnergyBucket(start: 300, averageHR: 150, steps: 800, distanceM: 900, isWorkout: true,
                              workoutKind: .endurance, workoutOnFoot: true, workoutRecordedActiveKcal: 41,
                              hasMovementCoverage: true),
            // Without heart rate at all.
            WhoopEnergyBucket(start: 600, isWorkout: true, workoutRecordedActiveKcal: 2),
        ]
        let value = try XCTUnwrap(WhoopEnergyModel.estimate(
            buckets: rows, profile: profile, restingHR: 55, maxHR: 185, peakMET: 14))
        XCTAssertEqual(value.buckets.map(\.activeKcal), [33, 41, 2])
        for bucket in value.buckets {
            XCTAssertEqual(bucket.context, .confirmedWorkout)
            XCTAssertEqual(bucket.everydayKcal, 0)
            XCTAssertEqual(bucket.kcal, basal + bucket.activeKcal, accuracy: 1e-9)
        }
        XCTAssertEqual(value.observedSeconds, 600)
        XCTAssertEqual(value.inferredSeconds, 300)
    }

    func testWithoutAShareTheBucketIsPricedAsBefore() throws {
        let plain = WhoopEnergyBucket(start: 0, averageHR: 150, isWorkout: true)
        let withNil = WhoopEnergyBucket(start: 0, averageHR: 150, isWorkout: true, workoutRecordedActiveKcal: nil)
        let invalid = WhoopEnergyBucket(start: 0, averageHR: 150, isWorkout: true, workoutRecordedActiveKcal: -5)
        XCTAssertEqual(plain, withNil)
        XCTAssertEqual(plain, invalid, "a negative or non-finite figure is no figure")
        let a = try XCTUnwrap(WhoopEnergyModel.estimate(buckets: [plain], profile: profile, restingHR: 55,
                                                        maxHR: 185, peakMET: 14))
        XCTAssertGreaterThan(a.buckets[0].activeKcal, 0)
    }

    func testAShareOutsideAWorkoutBucketIsIgnored() throws {
        // Sleep and off-wrist come first, and a bucket the model does not price as a workout keeps its price.
        let rows = [
            WhoopEnergyBucket(start: 0, averageHR: 58, workoutRecordedActiveKcal: 30, isSleep: true),
            WhoopEnergyBucket(start: 300, averageHR: 70, workoutRecordedActiveKcal: 30, hasMovementCoverage: true),
        ]
        let value = try XCTUnwrap(WhoopEnergyModel.estimate(
            buckets: rows, profile: profile, restingHR: 55, maxHR: 185, peakMET: 14))
        XCTAssertEqual(value.buckets.map(\.activeKcal), [0, 0])
    }

    func testModerateTimeFollowsHeartRateOrTheImpliedMET() throws {
        // 20 minutes: four buckets at 150 bpm (above 40 % of the reserve), then the same without heart rate
        // at a figure that implies well over 3 MET, then one that implies rest.
        let heavy = 3.5 * 80 / 200 * 5 * 6   // 7 MET for five minutes
        func run(_ start: Int, hr: Double?, kcal: Double) -> [WhoopEnergyBucket] {
            (0..<4).map { WhoopEnergyBucket(start: start + $0 * 300, averageHR: hr, isWorkout: true,
                                            workoutRecordedActiveKcal: kcal) }
        }
        let byHeartRate = try XCTUnwrap(WhoopEnergyModel.estimate(
            buckets: run(0, hr: 150, kcal: 1), profile: profile, restingHR: 55, maxHR: 185, peakMET: 14))
        XCTAssertEqual(byHeartRate.aerobicSeconds, 1_200)
        let byFigure = try XCTUnwrap(WhoopEnergyModel.estimate(
            buckets: run(0, hr: nil, kcal: heavy), profile: profile, restingHR: 55, maxHR: 185, peakMET: 14))
        XCTAssertEqual(byFigure.aerobicSeconds, 1_200)
        let resting = try XCTUnwrap(WhoopEnergyModel.estimate(
            buckets: run(0, hr: nil, kcal: 1), profile: profile, restingHR: 55, maxHR: 185, peakMET: 14))
        XCTAssertEqual(resting.aerobicSeconds, 0)
    }
}
