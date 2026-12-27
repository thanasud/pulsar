import XCTest
import StrandAnalytics
import StrandCore
import WhoopProtocol
import WhoopStore
@testable import NoopCore

/// A workout Android recorded costs what the iPhone's live save says (`AppModel.endWorkout`), not the retired
/// Keytel figure Android stored until 2026-12-23.
final class CoreSessionEnergyTests: XCTestCase {
    private let start = 1_797_400_800
    private var day: String { StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(start))) }
    /// The profile as `Repository.analyticsProfile` builds it for the arguments below.
    private let profile = UserProfile(weightKg: 80, heightCm: 180, age: 40, sex: "male", maxHR: 180,
                                      basalFormula: .mifflinStJeor)

    private func reader(peakMET: Double?, on peakDay: String? = nil) async throws -> StoreReader {
        let store = try await WhoopStore.inMemory()
        if let peakMET {
            _ = try await store.upsertWhoopDailyEnergy([WhoopDailyEnergyRow(
                day: peakDay ?? day, rawTotalKcal: 2_600, modelVersion: WhoopDailyEnergyEstimate.modelVersion,
                observedSeconds: 60_000, inferredSeconds: 10_000, modeledSeconds: 16_400, uncertaintyFraction: 0.2,
                weightKg: 80, weightSource: .history, peakMET: peakMET, peakMETSource: "jurca")], deviceId: "strap")
        }
        return StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: [])
    }

    private func args(sport: String, bpm: Int, minutes: Int, distanceM: Double? = nil, restingHR: Double? = 58,
                      weightKg: Double = 80) -> [String: Any] {
        var out: [String: Any] = [
            "sex": "male", "sport": sport, "startTs": start,
            "energyProfile": ["weightKg": weightKg, "heightCm": 180.0, "age": 40, "maxHR": 180],
            "hr": (0..<minutes * 60).map { [NSNumber(value: start + $0), NSNumber(value: bpm)] }]
        if let distanceM { out["distanceM"] = distanceM }
        if let restingHR { out["restingHR"] = restingHR }
        return out
    }

    private func samples(_ bpm: Int, _ minutes: Int) -> [HRSample] {
        (0..<minutes * 60).map { HRSample(ts: start + $0, bpm: bpm) }
    }

    func testARunALiftAndAWalkCostWhatTheIPhoneSays() async throws {
        let reader = try await reader(peakMET: 10)
        let sessions: [(sport: String, bpm: Int, minutes: Int, distanceM: Double?)] = [
            ("Running", 150, 45, nil), ("Strength Training", 108, 60, nil), ("Walking", 118, 50, 4_200)]
        for s in sessions {
            let answer = await CoreSessionEnergy.kcal(
                args(sport: s.sport, bpm: s.bpm, minutes: s.minutes, distanceM: s.distanceM), reader: reader)
            let kcal = try XCTUnwrap(answer)
            let iPhone = WorkoutEnergyEstimate.boutKcal(samples(s.bpm, s.minutes), sport: s.sport, profile: profile,
                                                        hrMax: 180, restingHR: 58, peakMET: 10, distanceM: s.distanceM)
            XCTAssertEqual(kcal, iPhone, accuracy: 1e-9, s.sport)
            let retired = Calories.estimateBoutCalories(samples(s.bpm, s.minutes), profile: profile, hrmax: 180,
                                                        restingHR: 58).0
            XCTAssertGreaterThan(abs(retired - kcal), 50, "\(s.sport): \(retired) before, \(kcal) now")
        }
    }

    /// The ceiling of an earlier day carries for 30 days, as the iPhone's newest one does; one from after the session
    /// or older than that does not, and the sport's table prices the session then.
    func testTheCeilingCarriesFromAnEarlierDayOnly() async throws {
        let run = args(sport: "Running", bpm: 150, minutes: 30)
        func priced(_ peak: Double?) -> Double {
            WorkoutEnergyEstimate.boutKcal(samples(150, 30), sport: "Running", profile: profile, hrMax: 180,
                                           restingHR: 58, peakMET: peak)
        }
        XCTAssertNotEqual(priced(12), priced(nil), accuracy: 1)
        for (offset, peak) in [(-10, 12.0), (-31, nil), (1, nil)] as [(Int, Double?)] {
            let reader = try await reader(peakMET: 12, on: WeeklyDigestEngine.addDays(day, offset))
            let kcal = await CoreSessionEnergy.kcal(run, reader: reader)
            XCTAssertEqual(try XCTUnwrap(kcal), priced(peak), accuracy: 1e-9, "\(offset) days")
        }
    }

    /// No resting heart rate yet reads as the default; nothing to price is no figure rather than zero.
    func testMissingInputs() async throws {
        let reader = try await reader(peakMET: 10)
        let withoutResting = await CoreSessionEnergy.kcal(
            args(sport: "Running", bpm: 150, minutes: 30, restingHR: nil), reader: reader)
        let withDefault = await CoreSessionEnergy.kcal(
            args(sport: "Running", bpm: 150, minutes: 30, restingHR: StrainScorer.defaultRestingHR), reader: reader)
        XCTAssertNotNil(withoutResting)
        XCTAssertEqual(withoutResting, withDefault)

        let noWeight = await CoreSessionEnergy.kcal(
            args(sport: "Running", bpm: 150, minutes: 30, weightKg: 0), reader: reader)
        XCTAssertNil(noWeight)
        var single = args(sport: "Running", bpm: 150, minutes: 30)
        single["hr"] = [[NSNumber(value: start), NSNumber(value: 150)]]
        let oneSample = await CoreSessionEnergy.kcal(single, reader: reader)
        XCTAssertNil(oneSample)
        let wire = await CoreSessionEnergy.run(single, reader: reader)
        XCTAssertEqual(wire, #"{"kcal":null}"#)
    }

    /// A session saved without calories (a lift, a hand-entered bout) shows an estimate and says what it is made from;
    /// a recorded figure stands as it is, and nothing is made up without body data.
    func testThePageShowsTheRecordedFigureOrAnEstimateThatSaysSo() async throws {
        let reader = try await reader(peakMET: 10)
        var a = args(sport: "Running", bpm: 150, minutes: 45)
        a["endTs"] = start + 2_700; a["durationS"] = 2_700; a["avgHr"] = 150; a["source"] = "manual"
        func shown(_ a: [String: Any]) async throws -> [String: Any] {
            let json = await CoreSessionEnergy.shown(a, reader: reader)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed) as? [String: Any])
        }
        let estimate = try await shown(a)
        XCTAssertEqual(estimate["source"] as? String, "est. from avg HR")
        XCTAssertGreaterThan(Int(estimate["text"] as? String ?? "") ?? 0, 300)
        a["energyKcal"] = 512
        let recorded = try await shown(a)
        XCTAssertEqual(recorded["text"] as? String, "512")
        XCTAssertNil(recorded["source"] as? String)
        a["energyKcal"] = nil; a["energyProfile"] = nil
        let none = await CoreSessionEnergy.shown(a, reader: reader)
        XCTAssertEqual(none, "null")
    }
}
