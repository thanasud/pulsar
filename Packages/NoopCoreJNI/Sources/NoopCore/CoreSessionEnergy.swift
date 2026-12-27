import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

/// `workout.energy`: the calories Android stores with a workout it just recorded, priced as the iPhone prices its own
/// (`LiveSessionEnergy`). The body data and the basal formula cross as every energy read sends them
/// (`CoreGoalEnergy.settings`), so the session and the day it belongs to are priced on one profile.
enum CoreSessionEnergy {
    /// `hr` as `[[ts, bpm], …]`, `sport`, `startTs`, `restingHR` and `distanceM` where known. `kcal` is null when the
    /// session cannot be priced, which the caller stores as no figure.
    static func run(_ args: [String: Any], reader: StoreReader) async -> String {
        CoreRead.json(["kcal": await kcal(args, reader: reader)])
    }

    static func kcal(_ args: [String: Any], reader: StoreReader) async -> Double? {
        guard let profile = CoreGoalEnergy.settings(args).energyProfile,
              let startTs = (args["startTs"] as? NSNumber)?.intValue else { return nil }
        return await LiveSessionEnergy.kcal(
            CoreMath.hrSeries(args["hr"]), sport: args["sport"] as? String ?? "", startTs: startTs, profile: profile,
            restingHR: (args["restingHR"] as? NSNumber)?.doubleValue,
            distanceM: (args["distanceM"] as? NSNumber)?.doubleValue,
            store: reader.store, deviceId: reader.activeDeviceId)
    }

    /// `workout.shownEnergy`: the calories a workout's page shows, resolved as the iPhone's page does
    /// (`WorkoutEnergyDisplay`): the recorded figure, else the strap's own for that window, else an estimate that says
    /// what it was made from. `text` is null when nothing can price it. Never stored.
    static func shown(_ args: [String: Any], reader: StoreReader) async -> String {
        func number(_ k: String) -> Double? { (args[k] as? NSNumber)?.doubleValue }
        let settings = CoreGoalEnergy.settings(args)
        guard let start = number("startTs"), let end = number("endTs") else { return "null" }
        let row = WorkoutRow(startTs: Int(start), endTs: Int(end), sport: args["sport"] as? String ?? "",
                             source: args["source"] as? String ?? "", durationS: number("durationS"),
                             energyKcal: number("energyKcal"), avgHr: number("avgHr").map { Int($0) }, maxHr: nil, strain: nil,
                             distanceM: number("distanceM"), zonesJSON: nil, notes: nil, steps: nil)
        // A recorded figure needs no body data.
        let profile = settings.energyProfile ?? UserProfile()
        let recorded = (row.energyKcal ?? 0) > 0
        guard recorded || settings.energyProfile != nil else { return "null" }
        var resting: [String: Double] = [:], strap: [String: Double] = [:], peaks: [String: Double] = [:]
        if !recorded {
            let day = StoreReader.localDayKey(Date(timeIntervalSince1970: start))
            let factor = await CoreEnergyDetail.calibrationFactor(store: reader.store, deviceId: reader.activeDeviceId,
                                                                  optedIn: settings.energyCalibrationEnabled)
            resting = await reader.restingHrByDay(fromDay: day, toDay: day)
            strap = await StrapSessionEnergy.kcal(for: [row], store: reader.store, deviceId: reader.activeDeviceId,
                                                  activeFactor: factor)
            peaks = await EnergyCorrections.peakMETByDay(store: reader.store, deviceId: reader.activeDeviceId,
                                                         fromDay: day, toDay: day)
        }
        let resolved = WorkoutEnergyDisplay.resolve(row, profile: profile, hrMax: profile.maxHR, restingHrByDay: resting,
                                                    strapKcalByKey: strap, peakMETByDay: peaks)
        return CoreRead.json(["text": WorkoutEnergyDisplay.text(resolved, marksEstimate: false),
                              "source": WorkoutEnergyDisplay.caption(resolved)])
    }
}
