import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore

/// What a workout the app timed itself cost, priced once when it is saved.
///
/// The iPhone prices its live save with `WorkoutEnergyEstimate.boutKcal` against the aerobic ceiling of the
/// session's day (`AppModel.endWorkout`). Android asked for the retired Keytel figure instead, so one session had
/// two costs depending on the phone. This is the same price with the ceiling read from the store, for a caller
/// that holds no energy model result in memory.
public enum LiveSessionEnergy {
    /// Gross kcal, or nil when nothing can price the session: fewer than two heart-rate samples, or no body data.
    ///
    /// `restingHR` is the day's shown resting heart rate, nil before the day has one. A day without its own ceiling
    /// takes the newest earlier one (`EnergyModelRefresh.peakMET`); without any, the sport's table MET prices it.
    public static func kcal(_ samples: [HRSample], sport: String, startTs: Int, profile: UserProfile,
                            restingHR: Double?, distanceM: Double?, store: WhoopStore,
                            deviceId: String) async -> Double? {
        guard samples.count >= 2 else { return nil }
        let day = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(startTs)))
        let peaks = await EnergyCorrections.peakMETByDay(store: store, deviceId: deviceId, fromDay: day, toDay: day)
        let kcal = WorkoutEnergyEstimate.boutKcal(
            samples, sport: sport, profile: profile, hrMax: profile.maxHR,
            restingHR: restingHR ?? StrainScorer.defaultRestingHR,
            peakMET: EnergyModelRefresh.peakMET(on: day, in: peaks), distanceM: distanceM)
        return kcal > 0 ? kcal : nil
    }
}
