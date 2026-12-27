#if os(iOS)
import Foundation
import HealthKit
import StrandDesign
import WhoopStore

/// Blood pressure from Apple Health into the health records, read only. It has a switch of its own on the Health
/// records page and asks for its two types there, never with the app's other Health access and never at launch.
@MainActor
enum BloodPressureImport {
    static let enabledKey = "labbook.bloodPressure.fromHealth"
    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    static var isOn: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    enum Outcome: Equatable {
        /// How many readings Apple Health handed over. Apple does not say whether access was refused, so none can
        /// mean either.
        case read(Int)
        case failed
    }

    private static let store = HKHealthStore()

    /// The wearer switched it on: iOS asks once for the two numbers, then every reading is brought in.
    static func turnOn(repo: Repository) async -> Outcome {
        let types = [HKQuantityTypeIdentifier.bloodPressureSystolic, .bloodPressureDiastolic]
            .compactMap { HKObjectType.quantityType(forIdentifier: $0) }
        do { try await store.requestAuthorization(toShare: [], read: Set(types)) } catch { return .failed }
        UserDefaults.standard.set(true, forKey: enabledKey)
        return await refresh(repo: repo)
    }

    /// The imported readings leave again; what was typed by hand stays.
    static func turnOff(repo: Repository) async {
        UserDefaults.standard.set(false, forKey: enabledKey)
        guard let whoop = await repo.storeHandle() else { return }
        try? await whoop.removeHealthBloodPressure(source: "apple-health")
        await repo.refresh()
    }

    /// Brings the records up to date with Apple Health, deletions included. A read that failed changes nothing, and
    /// neither does an empty one: refused access reads as "no readings" too (a restored backup on a new phone, a
    /// permission taken back), and the readings already here are not dropped on that. The switch takes them out.
    @discardableResult
    static func refresh(repo: Repository) async -> Outcome {
        guard isOn, isAvailable, let whoop = await repo.storeHandle(), let readings = await readings() else { return .failed }
        guard !readings.isEmpty else { return .read(0) }
        do {
            // The page reloads on `repo.refresh`; it is only called when a reading came, changed or went.
            if try await whoop.replaceHealthBloodPressureSnapshot(readings, source: "apple-health",
                                                                  from: "0000-01-01", to: "9999-12-31") { await repo.refresh() }
        } catch { return .failed }
        return .read(readings.count)
    }

    /// Every reading Apple Health holds. Nil when the read failed.
    private static func readings() async -> [HealthBloodPressure]? {
        guard let type = HKObjectType.correlationType(forIdentifier: .bloodPressure),
              let systolicType = HKObjectType.quantityType(forIdentifier: .bloodPressureSystolic),
              let diastolicType = HKObjectType.quantityType(forIdentifier: .bloodPressureDiastolic) else { return nil }
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                guard error == nil, let samples else { continuation.resume(returning: nil); return }
                let unit = HKUnit.millimeterOfMercury()
                continuation.resume(returning: samples.compactMap { sample in
                    guard let pair = sample as? HKCorrelation,
                          let systolic = pair.objects(for: systolicType).first as? HKQuantitySample,
                          let diastolic = pair.objects(for: diastolicType).first as? HKQuantitySample else { return nil }
                    return HealthBloodPressure(id: pair.uuid.uuidString, takenAt: Int(pair.startDate.timeIntervalSince1970),
                                               day: Repository.localDayKey(pair.startDate),
                                               systolic: systolic.quantity.doubleValue(for: unit),
                                               diastolic: diastolic.quantity.doubleValue(for: unit))
                })
            }
            store.execute(query)
        }
    }
}
#endif
