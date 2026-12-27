#if os(iOS)
import Foundation
import HealthKit
import WhoopProtocol
import WhoopStore
import StrandImport
import StrandCore

/// Reads one wearable's single readings out of Apple Health and hands them to the core's
/// `HealthStreamMapping`, so its days score like a strap's under the "apple-watch" device.
///
/// The wearable is an Apple Watch or any app that writes a ring's or band's readings (Oura, Garmin Connect,
/// Polar Flow...). Only ONE source is read (`HealthWearableSource.choose`: the wearer's pick, else the one read
/// last, else the most measured), so two wearables never mix into one baseline; the iPhone's own readings are
/// never taken. Nothing NOOP wrote is read back (`HealthKitBridge.notNoopAuthored`, which in a DEBUG build lets
/// the simulator seed through as the stand-in for a real watch).
enum HealthWatchStreams {
    /// The window one sync reads: enough history for the Charge baselines (90 nights) with room to spare.
    static let maxWindowDays = 120

    struct Result {
        let streams: Streams
        let sessions: [CachedSleepSession]
        let heartRateCount: Int
        let nightCount: Int
        /// Test Centre "Health probe" (Sources domain): what the watch delivered, counted, never judged.
        let probeLine: String
        /// The source read, nil when no wearable measured anything in the window.
        let source: HealthWearableSource.Candidate?
        let candidates: [HealthWearableSource.Candidate]
    }

    /// The readings of `[start, end)` as streams and nights, or nil when a read failed (the sync then
    /// leaves what is stored untouched rather than replacing it with a partial window).
    static func collect(store: HKHealthStore, start: Date, end: Date, preferred: String?,
                        previous: String?, strapRead: Bool = false) async -> Result? {
        // Nights that end in the window began the evening before it.
        let readStart = start.addingTimeInterval(-86_400)
        guard let hr = await quantities(.heartRate, unit: .count().unitDivided(by: .minute()),
                                        store: store, start: readStart, end: end),
              let resp = await quantities(.respiratoryRate, unit: .count().unitDivided(by: .minute()),
                                          store: store, start: readStart, end: end),
              let sdnn = await quantities(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli),
                                          store: store, start: readStart, end: end),
              let temp = await quantities(.appleSleepingWristTemperature, unit: .degreeCelsius(),
                                          store: store, start: readStart, end: end),
              let sleep = await sleepSamples(store: store, start: readStart, end: end)
        else { return nil }

        // Which wearable to read: counted over heart rate at night and sleep, decided by the core.
        var info: [String: (name: String, kind: HealthWearableSource.Kind)] = [:]
        for v in hr { info[v.source] = (v.sourceName, v.kind) }
        for v in sleep { info[v.sample.source] = (v.sourceName, v.kind) }
        let candidates = HealthWearableSource.candidates(
            hr: hr.map { ($0.source, Int($0.startDate.timeIntervalSince1970)) },
            sleep: sleep.map { ($0.sample.source, Int($0.sample.end.timeIntervalSince1970)) }, info: info)
        let chosen = HealthWearableSource.choose(candidates, preferred: preferred, previous: previous,
                                                 strapRead: strapRead)
        let key = chosen?.key
        let hrOwn = hr.filter { $0.source == key }
        let respOwn = resp.filter { $0.source == key }
        let sdnnOwn = sdnn.filter { $0.source == key }
        let tempOwn = temp.filter { $0.source == key }
        let sleepOwn = sleep.filter { $0.sample.source == key }.map(\.sample)

        let hrReadings = hrOwn.map { HealthStreamMapping.Reading(ts: Int($0.startDate.timeIntervalSince1970), value: $0.value) }
        let respReadings = respOwn.map { HealthStreamMapping.Reading(ts: Int($0.startDate.timeIntervalSince1970), value: $0.value) }
        let tempSpans = tempOwn.map {
            HealthStreamMapping.SpanReading(start: Int($0.startDate.timeIntervalSince1970),
                                            end: Int($0.endDate.timeIntervalSince1970), value: $0.value)
        }
        // The watch's beat-to-beat series give the strap's own measure (RMSSD); a night that has them uses only
        // them (`nightHRV`), and Apple's SDNN stands in only where there are none.
        let beats = key == HealthWearableSource.appleWatchKey
            ? await beatSeriesRMSSD(store: store, start: readStart, end: end) : []
        let hrv = beats + sdnnOwn.map {
            HealthStreamMapping.HRVReading(ts: Int($0.startDate.timeIntervalSince1970), ms: $0.value, kind: .sdnn)
        }
        let nights = HealthSleepResolver.resolve(sleepOwn).filter { $0.end >= start && $0.end < end }
        return Result(
            streams: HealthStreamMapping.streams(heartRate: hrReadings, respiratoryRate: respReadings,
                                                 wristTemperatureC: tempSpans),
            sessions: HealthStreamMapping.sessions(nights: nights, heartRate: hrReadings, hrv: hrv),
            heartRateCount: hrReadings.count, nightCount: nights.count,
            probeLine: probeLine(nights: nights, hr: hrReadings, hrv: hrv, temp: tempSpans, resp: respReadings,
                                 writers: Set(sleepOwn.map(\.source)), start: start, end: end)
                + " source=\(key ?? "none") candidates=\(candidates.count)",
            source: chosen, candidates: candidates)
    }

    /// Readings per hour by day and by night, HRV readings and wrist temperatures per night, and the sleep
    /// writers, over the read window. Decides from real data whether the cadence and HRV rules fit.
    static func probeLine(nights: [HealthSleepResolver.Night], hr: [HealthStreamMapping.Reading],
                          hrv: [HealthStreamMapping.HRVReading], temp: [HealthStreamMapping.SpanReading],
                          resp: [HealthStreamMapping.Reading], writers: Set<String>,
                          start: Date, end: Date) -> String {
        let spans = nights.map { (Int($0.start.timeIntervalSince1970), Int($0.end.timeIntervalSince1970)) }
        func inNight(_ ts: Int) -> Bool { spans.contains { ts >= $0.0 && ts < $0.1 } }
        let nightSec = spans.reduce(0) { $0 + ($1.1 - $1.0) }
        let windowSec = max(1, Int(end.timeIntervalSince(start)))
        let inWindow = hr.filter { $0.ts >= Int(start.timeIntervalSince1970) && $0.ts < Int(end.timeIntervalSince1970) }
        let nightHr = inWindow.filter { inNight($0.ts) }.count
        let dayHr = inWindow.count - nightHr
        let perHour = { (n: Int, sec: Int) in sec > 0 ? Double(n) * 3_600 / Double(sec) : 0 }
        let n = max(1, nights.count)
        let hrvNight = Double(hrv.filter { inNight($0.ts) && $0.kind == .sdnn }.count) / Double(n)
        let beatNight = Double(hrv.filter { inNight($0.ts) && $0.kind == .rmssd }.count) / Double(n)
        let tempNights = nights.filter { night in
            temp.contains { $0.start < Int(night.end.timeIntervalSince1970) && $0.end > Int(night.start.timeIntervalSince1970) }
        }.count
        let respNight = Double(resp.filter { inNight($0.ts) }.count) / Double(n)
        return String(format: "health probe nights=%d hr/h day=%.1f night=%.1f sdnn/night=%.1f beatSeries/night=%.1f "
                      + "resp/night=%.1f wristTempNights=%d sleepWriters=%d",
                      nights.count, perHour(dayHr, windowSec - nightSec), perHour(nightHr, nightSec),
                      hrvNight, beatNight, respNight, tempNights, writers.count)
    }

    // MARK: - Reads

    private struct Value {
        let startDate: Date
        let endDate: Date
        let value: Double
        /// `HealthWearableSource.appleSource`'s key, name and kind for the writer.
        let source: String
        let sourceName: String
        let kind: HealthWearableSource.Kind
    }

    private struct SleepValue {
        let sample: HealthSleepResolver.Sample
        let sourceName: String
        let kind: HealthWearableSource.Kind
    }

    /// The writer of a sample as the core names it. A seeded DEBUG sample stands in for an Apple Watch.
    private static func source(of sample: HKSample) -> (key: String, name: String, kind: HealthWearableSource.Kind) {
        if isFromSeed(sample) { return (HealthWearableSource.appleWatchKey, "Apple Watch", .watch) }
        let src = sample.sourceRevision.source
        let found = HealthWearableSource.appleSource(bundleId: src.bundleIdentifier, name: src.name,
                                                     productType: sample.sourceRevision.productType,
                                                     deviceModel: sample.device?.model)
        return (found.key, found.key == HealthWearableSource.appleWatchKey ? "Apple Watch" : src.name, found.kind)
    }

    private static var predicateNotNoop: NSPredicate { HealthKitBridge.notNoopAuthored }

    private static func isFromSeed(_ sample: HKSample) -> Bool {
        #if DEBUG
        return (sample.metadata?[DebugHealthKitSeed.markerKey] as? Bool) == true
        #else
        return false
        #endif
    }

    /// True when a watch wrote the sample: the source's product type or name says Watch.
    static func isWatch(_ sample: HKSample) -> Bool {
        if isFromSeed(sample) { return true }
        if HealthKitBridge.isNoopAuthored(sample) { return false }
        let product = sample.sourceRevision.productType?.lowercased() ?? ""
        if product.hasPrefix("watch") { return true }
        return (sample.device?.model?.lowercased() ?? "") == "watch"
    }

    private static func quantities(_ id: HKQuantityTypeIdentifier, unit: HKUnit, store: HKHealthStore,
                                   start: Date, end: Date) async -> [Value]? {
        guard let type = HKObjectType.quantityType(forIdentifier: id) else { return [] }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: []), predicateNotNoop])
        do {
            let samples = try await HealthSampleWriter.query(type: type, predicate: predicate, store: store)
            return samples.compactMap { object -> Value? in
                guard let q = object as? HKQuantitySample, !HealthKitBridge.isNoopAuthored(q),
                      q.quantity.is(compatibleWith: unit) else { return nil }
                let from = source(of: q)
                guard from.kind != .phone else { return nil }
                return Value(startDate: q.startDate, endDate: q.endDate, value: q.quantity.doubleValue(for: unit),
                             source: from.key, sourceName: from.name, kind: from.kind)
            }
        } catch {
            // A type the wearer has not shared reads as empty, not as a failure; anything else is one.
            if (error as? HKError)?.code == .errorAuthorizationNotDetermined
                || (error as? HKError)?.code == .errorAuthorizationDenied { return [] }
            return nil
        }
    }

    /// RMSSD of every heartbeat series the watch wrote in the window (`HealthStreamMapping.rmssd`). A series never
    /// changes once written, so each is read once per launch; a failed read only leaves the night on SDNN.
    private static func beatSeriesRMSSD(store: HKHealthStore, start: Date, end: Date) async
        -> [HealthStreamMapping.HRVReading] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: []), predicateNotNoop])
        guard let samples = try? await HealthSampleWriter.query(type: HKSeriesType.heartbeat(), predicate: predicate,
                                                                 store: store) else { return [] }
        var out: [HealthStreamMapping.HRVReading] = []
        for case let series as HKHeartbeatSeriesSample in samples where isWatch(series) {
            let value: Double?
            if let known = await BeatSeriesCache.shared.value(series.uuid) {
                value = known
            } else {
                value = await rmssd(of: series, store: store)
                await BeatSeriesCache.shared.set(series.uuid, value)
            }
            if let value {
                out.append(.init(ts: Int(series.startDate.timeIntervalSince1970), ms: value, kind: .rmssd))
            }
        }
        return out
    }

    private static func rmssd(of series: HKHeartbeatSeriesSample, store: HKHealthStore) async -> Double? {
        await withCheckedContinuation { (cont: CheckedContinuation<Double?, Never>) in
            let beats = BeatCollector()
            let query = HKHeartbeatSeriesQuery(heartbeatSeries: series) { _, sinceStart, precededByGap, done, error in
                if let result = beats.add(sinceStart, gap: precededByGap, done: done, failed: error != nil) {
                    cont.resume(returning: result)
                }
            }
            store.execute(query)
        }
    }

    /// The beats of one series as HealthKit hands them over, one callback per beat on its own queue.
    private final class BeatCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var times: [Double] = []
        private var gaps: [Bool] = []
        private var finished = false

        /// Non-nil exactly once: when the series is complete or the read failed.
        func add(_ time: Double, gap: Bool, done: Bool, failed: Bool) -> Double?? {
            lock.lock(); defer { lock.unlock() }
            guard !finished else { return nil }
            if failed { finished = true; return .some(nil) }
            times.append(time)
            gaps.append(gap)
            guard done else { return nil }
            finished = true
            return .some(HealthStreamMapping.rmssd(beatTimes: times, precededByGap: gaps))
        }
    }

    /// RMSSD by series, kept for the launch: `nil` inside means "read, too short to state one".
    private actor BeatSeriesCache {
        static let shared = BeatSeriesCache()
        private var values: [UUID: Double?] = [:]
        func value(_ id: UUID) -> Double?? { values[id] }
        func set(_ id: UUID, _ value: Double?) { values[id] = value }
    }

    private static func sleepSamples(store: HKHealthStore, start: Date, end: Date) async -> [SleepValue]? {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: []), predicateNotNoop])
        do {
            let samples = try await HealthSampleWriter.query(type: type, predicate: predicate, store: store)
            return samples.compactMap { object -> SleepValue? in
                guard let s = object as? HKCategorySample, !HealthKitBridge.isNoopAuthored(s) else { return nil }
                let from = source(of: s)
                guard from.kind != .phone else { return nil }
                let stage: HealthSleepResolver.Stage
                switch s.value {
                case HKCategoryValueSleepAnalysis.asleepDeep.rawValue: stage = .deep
                case HKCategoryValueSleepAnalysis.asleepREM.rawValue: stage = .rem
                case HKCategoryValueSleepAnalysis.asleepCore.rawValue: stage = .core
                case HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue: stage = .unspecified
                case HKCategoryValueSleepAnalysis.awake.rawValue: stage = .awake
                default: return nil
                }
                // The resolver groups by writer; only one source is kept, so its key is the writer.
                return SleepValue(sample: .init(start: s.startDate, end: s.endDate, source: from.key,
                                                isWatch: from.kind == .watch, stage: stage),
                                  sourceName: from.name, kind: from.kind)
            }
        } catch {
            if (error as? HKError)?.code == .errorAuthorizationNotDetermined
                || (error as? HKError)?.code == .errorAuthorizationDenied { return [] }
            return nil
        }
    }
}
#endif
