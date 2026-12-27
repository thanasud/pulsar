#if os(iOS)
import Foundation
import HealthKit
import StrandCore

/// The iPhone's side of the on-demand watch session (`LiveHeartRateHub`): starts NOOP's watch app with a workout
/// configuration (`HKHealthStore.startWatchApp`), which the watch's app delegate answers with a session it
/// streams from, repeats the request while the hub holds one, and ends it. The messages go through the one
/// WatchConnectivity owner, `WatchSessionBridge`.
@MainActor
final class WatchLiveHeartRateDriver: LiveHeartRateWatchDriver {
    private weak var bridge: WatchSessionBridge?
    private let store: HKHealthStore

    init(bridge: WatchSessionBridge, store: HKHealthStore = HKHealthStore()) {
        self.bridge = bridge
        self.store = store
    }

    /// Known only once the watch link has activated; false also when no watch is paired, since there is then
    /// nothing to start either.
    var watchAppInstalled: Bool? {
        guard let bridge, bridge.watchStateKnown else { return nil }
        return bridge.hasPairedWatch && bridge.isWatchAppInstalled
    }

    func startSession(sport: String?, completion: @escaping @MainActor (Bool) -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion(false)
            return
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = sport.map { HealthKitBridge.activityType(forSport: $0) } ?? .other
        configuration.locationType = .unknown
        store.startWatchApp(with: configuration) { accepted, _ in
            Task { @MainActor in completion(accepted) }
        }
    }

    func keepAlive(workout: Bool) {
        bridge?.sendLiveHeartRateKeepAlive(workout: workout)
    }

    func stopSession(save: Bool) {
        bridge?.sendLiveHeartRateStop(save: save)
    }

    /// The newest heart rate in Apple Health within `LiveHeartRateResolver.healthRecentWithin`, not written by
    /// NOOP (its own write-back would otherwise come back as "Apple Health"). Nil when Health is disconnected in
    /// the app, not readable, or holds nothing that recent. A build signed without the HealthKit entitlement is
    /// asked nothing: `HKSource.default()` (inside `notNoopAuthored`) raises an exception there and ends the app.
    static func latestHealthHeartRate(store: HKHealthStore, now: Date = Date()) async -> (bpm: Int, at: Date)? {
        guard await MainActor.run(body: { HealthKitBridge.hasHealthKitEntitlement }),
              HKHealthStore.isHealthDataAvailable(), !HealthConnectionPolicy.isDisconnected(),
              let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return nil }
        let window = HKQuery.predicateForSamples(
            withStart: now.addingTimeInterval(-LiveHeartRateResolver.healthRecentWithin),
            end: now.addingTimeInterval(LiveHeartRateResolver.clockSkewTolerance), options: [])
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [window, HealthKitBridge.notNoopAuthored])
        let newestFirst = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let unit = HKUnit.count().unitDivided(by: .minute())
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 1,
                                      sortDescriptors: [newestFirst]) { _, samples, _ in
                guard let sample = samples?.first as? HKQuantitySample else {
                    continuation.resume(returning: nil)
                    return
                }
                let bpm = Int(sample.quantity.doubleValue(for: unit).rounded())
                continuation.resume(returning: (bpm: bpm, at: sample.endDate))
            }
            store.execute(query)
        }
    }
}
#endif
