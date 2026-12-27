import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// The Apple host of `CoachDataReading`: the Repository's own reads, unchanged, plus the hooks the coach starts
/// that only the app can run. Kept apart from the protocol so the protocol file links into the Android core.
extension Repository: CoachDataReading {
    // `Repository.workoutRows` itself stays whole for the screens; the coach holds the protocol and gets these.
    func coachWorkouts(days: Int, reconcileHrCap: Int?) async -> CoachWorkouts {
        let rows: [WorkoutRow] = await workoutRows(days: days, reconcileHrCap: reconcileHrCap)
        return await CoachWorkouts.read(rows, store: await storeHandle())
    }
    func planMatchingWorkouts(days: Int) async -> [WorkoutRow] { await workoutRows(days: days, reconcileHrCap: 0) }
    var cardioLoadMaxHR: Double { Self.cardioLoadMaxHR(strainProfile) }
    var strainProfileSex: String { strainProfile?.sex ?? "" }
    func enteredVO2max() -> (day: String, value: Double)? { Self.enteredVO2max() }
    func coachProfile() -> CoachProfile {
        let p = ProfileStore()
        return CoachProfile(sex: p.sex, age: p.age, heightCm: p.heightCm, weightKg: p.weightKg, hrMax: p.hrMax,
                            hrZoneSet: p.hrZoneSet, analytics: Self.analyticsProfile(p))
    }
    func refreshCoachCheckIn() async { await CoachCheckIn.refreshDynamicSchedule(repo: self) }
    func daytimeStressToday() async -> DaytimeStress.Result {
        await StressDayCurve.today(repo: self)?.result ?? .empty
    }
    func trainingLoadBrief() async -> String {
        CoachTrainingLoadBrief.text(await TrainingLoadModel.snapshot(repo: self).prepared)
    }
}
