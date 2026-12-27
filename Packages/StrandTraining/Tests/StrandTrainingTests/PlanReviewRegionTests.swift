import XCTest
@testable import StrandTraining

/// A plan's week by body region counts hard sets, not the muscle credits behind them: the Kraftplan board showed
/// 42 to 48 "sets" on the legs of a beginner's four-day plan that holds 20, against a band made for one muscle
/// group.
final class PlanReviewRegionTests: XCTestCase {

    private var library: [TrainingExercise] { TrainingStarterCatalog.exercises + BundledExerciseCatalog.exercises }
    private var byId: [String: TrainingExercise] {
        Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func review(_ request: PlanRequest) -> (PlanReview, workSets: Int) {
        let (program, routines) = PlanBuilder.build(request, exercises: library, now: 1_000)
        let byRoutine = Dictionary(routines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var work = 0
        for ids in program.schedule.values {
            for id in ids {
                work += (byRoutine[id]?.exercises ?? []).reduce(0) { $0 + $1.sets.filter { $0.phase == .work }.count }
            }
        }
        return (PlanReview.evaluate(program: program, routines: routines, exercises: byId,
                                    askedMinutesPerSession: request.minutesPerSession), work)
    }

    func testASquatSetCountsOnceForTheLegsNotOncePerMuscle() {
        let squat = TrainingExercise(id: "squat", title: "Back Squat", mode: .weightReps,
                                     primaryMuscleId: "quadriceps", secondaryMuscleIds: ["glutes", "hamstrings"],
                                     equipmentIds: ["barbell"], source: .noop)
        let routine = TrainingRoutine(title: "Legs", exercises: [
            RoutineExercise(exerciseId: squat.id, sets: (0..<3).map { _ in RoutineSetPlan(repsMin: 5, repsMax: 5) },
                            restSeconds: 120)])
        let regions = TrainingMuscleProjection.routineRegions(routine, exercises: [squat.id: squat])
        XCTAssertEqual(regions[.legs], 3)
        XCTAssertEqual(regions.count, 1)
    }

    func testARegionOnlyASecondaryMuscleReachesGetsHalf() {
        let bench = TrainingExercise(id: "bench", title: "Barbell Bench Press", mode: .weightReps,
                                     primaryMuscleId: "chest", secondaryMuscleIds: ["triceps", "front_delts"],
                                     equipmentIds: ["barbell"], source: .noop)
        let routine = TrainingRoutine(title: "Push", exercises: [
            RoutineExercise(exerciseId: bench.id, sets: (0..<4).map { _ in RoutineSetPlan(repsMin: 8, repsMax: 8) },
                            restSeconds: 120)])
        let regions = TrainingMuscleProjection.routineRegions(routine, exercises: [bench.id: bench])
        XCTAssertEqual(regions[.chest], 4)
        XCTAssertEqual(regions[.arms], 2)
        XCTAssertEqual(regions[.shoulders], 2)
    }

    func testNoRegionOfAPlanHoldsMoreSetsThanThePlanDoes() {
        for experience in [TrainingExperience.beginner, .intermediate, .advanced] {
            for days in 2...6 {
                for emphasis in [TrainingEmphasis.balanced, .strength, .hypertrophy] {
                    var request = PlanRequest(daysPerWeek: days, experience: experience)
                    request.emphasis = emphasis
                    request.minutesPerSession = 60
                    let (review, work) = review(request)
                    for (region, sets) in review.weeklySetsByRegion {
                        XCTAssertLessThanOrEqual(Int(sets), work, "\(region) \(experience) \(days) days \(emphasis)")
                    }
                }
            }
        }
    }

    /// The case from the walk-through: a beginner who wants to get stronger, four days, an hour, a gym.
    func testABeginnersFourDayStrengthPlanHasItsLegsInsideTheLegBand() {
        var request = PlanRequest(daysPerWeek: 4, experience: .beginner)
        request.emphasis = .strength
        request.minutesPerSession = 60
        let (review, _) = review(request)
        let legs = review.weeklySetsByRegion[.legs] ?? 0
        let band = VolumeTargets.range(.beginner, region: .legs)
        XCTAssertLessThan(legs, 30, "42 before the count was by region")
        XCTAssertTrue(band.contains(Int(legs)), "\(legs) legs sets against \(band)")
    }

    func testARegionsBandIsOneGroupsRangeTimesTheGroupsItHolds() {
        XCTAssertEqual(VolumeTargets.range(.beginner, region: .chest), 6...10)
        XCTAssertEqual(VolumeTargets.range(.beginner, region: .legs), 18...30)
        XCTAssertEqual(VolumeTargets.range(.intermediate, region: .back), 20...32)
        for region in TrainingBodyRegion.allCases {
            XCTAssertGreaterThanOrEqual(VolumeTargets.groups(in: region), 1)
        }
    }

    func testTheReviewOfAPlanUsesTheRegionCount() {
        let squat = TrainingExercise(id: "squat", title: "Back Squat", mode: .weightReps,
                                     primaryMuscleId: "quadriceps", secondaryMuscleIds: ["glutes"],
                                     equipmentIds: ["barbell"], source: .noop)
        let routine = TrainingRoutine(title: "Legs", exercises: [
            RoutineExercise(exerciseId: squat.id, sets: (0..<3).map { _ in RoutineSetPlan(repsMin: 5, repsMax: 5) },
                            restSeconds: 120)])
        var program = TrainingProgram(title: "Plan")
        program.schedule = [.monday: [routine.id]]
        let planned = PlanReview.evaluate(program: program, routines: [routine], exercises: [squat.id: squat])
        XCTAssertEqual(planned.weeklySetsByRegion[.legs], 3)
    }
}
