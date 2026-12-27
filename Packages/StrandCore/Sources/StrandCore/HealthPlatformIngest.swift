import Foundation
import WhoopProtocol
import WhoopStore
import StrandImport

/// Stores a health platform's single readings (Health Connect on Android) as streams and nights under a
/// health-platform device, through the same `HealthStreamMapping` the Apple Watch path uses, so a watch on
/// either platform scores alike. Android hands its readings over as JSON (`healthPlatform.ingest` in
/// NoopCoreJNI); no mapping lives in Kotlin.
public enum HealthPlatformIngest {
    /// One reading per array: heart rate `[ts, bpm]`, respiratory rate `[ts, breaths]`, skin temperature
    /// `[start, end, °C]` (absolute) or as baseline-and-delta records (`skinTempDeltas`), HRV `[ts, ms, kind]`
    /// (kind 0 SDNN, 1 RMSSD). Sleep stages carry their writer, and
    /// the window says which nights this read covers, so nights the platform no longer reports are replaced.
    public struct Input: Decodable, Sendable {
        public var hr: [[Double]] = []
        public var resp: [[Double]]? = nil
        public var skinTemp: [[Double]]? = nil
        /// Skin-temperature records as Health Connect stores them: a span, an optional baseline and deltas
        /// (`HealthStreamMapping.skinTemperatureSpans` turns them into absolute spans, or drops them).
        public var skinTempDeltas: [SkinTempRecord]? = nil
        public var hrv: [[Double]]? = nil
        public var sleep: [SleepStage]? = nil
        public var windowStart: Int
        public var windowEnd: Int
        /// The writers the readings came from. A reading names its writer by index into this list: the third
        /// element of `hr` and `resp`, the fourth of `hrv`, `src` on a sleep stage or skin-temperature record.
        /// Absent (an older host) means one writer for everything, read as before.
        public var sources: [Source]? = nil
        /// The wearer's pick (`HealthWearableSource.automatic` or a source key); absent is automatic.
        public var preferredSource: String? = nil
        /// The source the last ingest read (`Result.source`), which the automatic choice keeps while it delivers.
        public var previousSource: String? = nil
        /// The wearable's movement: steps and active-energy records over their spans. Stored as five-minute
        /// movement buckets (`movementBuckets`) for the motion gate of the hourly stress and Effort's fill, as the
        /// Apple Health sync stores the Apple Watch's. Absent (an older host) leaves stored movement alone.
        public var movement: [MovementRecord]? = nil
    }

    /// One steps or active-energy record of a wearable: its span, the steps or kilocalories over it, its writer.
    public struct MovementRecord: Decodable, Sendable {
        public var start: Double
        public var end: Double
        public var steps: Double? = nil
        public var kcal: Double? = nil
        public var src: Int? = nil
    }

    /// One writer in Health Connect: the app's package as the key, its label and what Health Connect says it is.
    public struct Source: Decodable, Sendable {
        public var key: String
        public var name: String
        public var kind: String
    }

    /// One `SkinTemperatureRecord`: `deltas` are `[ts, °C change]`, `baseline` is absent when the writer gave
    /// none, `location` is Health Connect's measurement location (0 when not stated).
    public struct SkinTempRecord: Decodable, Sendable {
        public var start: Double
        public var end: Double
        public var baseline: Double? = nil
        public var location: Int? = nil
        public var deltas: [[Double]] = []
        public var src: Int? = nil
    }

    public struct SleepStage: Decodable, Sendable {
        public var start: Double
        public var end: Double
        /// "light", "deep", "rem", "awake", "sleeping" (asleep without a stage), "inBed".
        public var stage: String
        public var source: String
        public var src: Int? = nil
    }

    public struct Result: Equatable, Sendable {
        public let heartRate: Int
        public let nights: Int
        /// The source that was read, nil when none measured anything (or the host named no sources).
        public var source: HealthWearableSource.Candidate? = nil
        /// Every source found in the window, for the wearer's picker.
        public var candidates: [HealthWearableSource.Candidate] = []
        /// The wearer's pick replaced the source read before: this window's readings were cleared and stored
        /// from the pick, and the host should read the pick's older history too.
        public var switched = false

        public init(heartRate: Int, nights: Int, source: HealthWearableSource.Candidate? = nil,
                    candidates: [HealthWearableSource.Candidate] = [], switched: Bool = false) {
            self.heartRate = heartRate; self.nights = nights; self.source = source; self.candidates = candidates
            self.switched = switched
        }
    }

    /// Keeps only the readings of the one source `HealthWearableSource.choose` picks, so two wearables never
    /// mix into one device. Without a source list everything is kept, as an older host sent it.
    public static func selectingSource(_ input: Input, calendar: Calendar = .current, strapRead: Bool = false)
        -> (Input, HealthWearableSource.Candidate?, [HealthWearableSource.Candidate]) {
        guard let sources = input.sources, !sources.isEmpty else { return (input, nil, []) }
        func key(_ index: Double?) -> String? {
            guard let index, index >= 0, Int(index) < sources.count else { return nil }
            return sources[Int(index)].key
        }
        func key(_ index: Int?) -> String? { key(index.map(Double.init)) }
        var info: [String: (name: String, kind: HealthWearableSource.Kind)] = [:]
        for s in sources { info[s.key] = (s.name, HealthWearableSource.Kind(rawValue: s.kind) ?? .other) }
        let hrTagged = input.hr.compactMap { r -> (source: String, ts: Int)? in
            guard r.count >= 3, let k = key(r[2]) else { return nil }
            return (k, Int(r[0]))
        }
        let sleepTagged = (input.sleep ?? []).compactMap { s -> (source: String, end: Int)? in
            guard let k = key(s.src) else { return nil }
            return (k, Int(s.end))
        }
        let candidates = HealthWearableSource.candidates(hr: hrTagged, sleep: sleepTagged, info: info,
                                                         calendar: calendar)
        guard let chosen = HealthWearableSource.choose(candidates, preferred: input.preferredSource,
                                                       previous: input.previousSource, strapRead: strapRead) else {
            var empty = input
            empty.hr = []; empty.resp = []; empty.hrv = []; empty.sleep = []; empty.skinTemp = []; empty.skinTempDeltas = []
            empty.movement = input.movement == nil ? nil : []
            return (empty, nil, candidates)
        }
        var out = input
        out.hr = input.hr.filter { $0.count >= 3 && key($0[2]) == chosen.key }
        out.resp = input.resp?.filter { $0.count >= 3 && key($0[2]) == chosen.key }
        out.hrv = input.hrv?.filter { $0.count >= 4 && key($0[3]) == chosen.key }
        out.sleep = input.sleep?.filter { key($0.src) == chosen.key }
        out.skinTemp = input.skinTemp?.filter { $0.count >= 4 && key($0[3]) == chosen.key }
        out.skinTempDeltas = input.skinTempDeltas?.filter { key($0.src) == chosen.key }
        out.movement = input.movement?.filter { key($0.src) == chosen.key }
        return (out, chosen, candidates)
    }

    /// Steps and active-energy records spread over the five-minute buckets they cover, in proportion to the
    /// overlap, within `[from, to)`. A bucket holds the steps or energy only when some record measured them.
    public static func movementBuckets(_ records: [MovementRecord], deviceId: String, sourceId: String,
                                       from: Int, to: Int) -> [HealthEnergyBucketRow] {
        let width = HealthEnergyBucketRow.durationSeconds
        var steps: [Int: Double] = [:], kcal: [Int: Double] = [:], cover: [Int: Int] = [:]
        for r in records {
            let start = Int(r.start), end = Int(r.end)
            guard end > start, end > from, start < to else { continue }
            let span = Double(end - start)
            var bucket = (max(start, from) / width) * width
            while bucket < min(end, to) {
                let overlap = min(end, bucket + width) - max(start, bucket)
                if overlap > 0 {
                    let share = Double(overlap) / span
                    if let s = r.steps, s.isFinite, s >= 0 { steps[bucket, default: 0] += s * share }
                    if let k = r.kcal, k.isFinite, k >= 0 { kcal[bucket, default: 0] += k * share }
                    cover[bucket] = min(width, (cover[bucket] ?? 0) + overlap)
                }
                bucket += width
            }
        }
        return Set(steps.keys).union(kcal.keys).sorted().map { b in
            HealthEnergyBucketRow(deviceId: deviceId, sourceId: sourceId, sourceKind: .thirdParty, bucketStart: b,
                                  activeKcal: kcal[b], steps: steps[b].map { Int($0.rounded()) },
                                  coverageSeconds: cover[b] ?? 0, sampleCount: 1)
        }
    }

    public static func ingest(_ given: Input, deviceId: String, store: WhoopStore) async throws -> Result {
        let strapRead = HealthWearableSource.readsStrapItself(
            (try? DeviceRegistryStore(dbQueue: store.registryWriter).all()) ?? [])
        let (input, chosen, candidates) = selectingSource(given, strapRead: strapRead)
        // The wearer picked another wearable: what the last one wrote in this window goes, so its nights never
        // hold two sensors. Readings outside the window stay.
        let switched = HealthWearableSource.switched(from: given.previousSource, to: chosen?.key,
                                                     preferred: given.preferredSource, strapRead: strapRead)
        if switched {
            try await store.clearHealthPlatformStreams(deviceId: deviceId, from: input.windowStart - 86_400,
                                                       to: input.windowEnd)
        }
        let hr = input.hr.compactMap { $0.count >= 2 ? HealthStreamMapping.Reading(ts: Int($0[0]), value: $0[1]) : nil }
        let resp = (input.resp ?? []).compactMap { $0.count >= 2 ? HealthStreamMapping.Reading(ts: Int($0[0]), value: $0[1]) : nil }
        let temp = (input.skinTemp ?? []).compactMap {
            $0.count >= 3 ? HealthStreamMapping.SpanReading(start: Int($0[0]), end: Int($0[1]), value: $0[2]) : nil
        } + HealthStreamMapping.skinTemperatureSpans((input.skinTempDeltas ?? []).map { r in
            .init(start: Int(r.start), end: Int(r.end), baselineC: r.baseline,
                  location: r.location ?? HealthStreamMapping.SkinTemperatureDeltas.locationUnknown,
                  deltas: r.deltas.compactMap { $0.count >= 2 ? .init(ts: Int($0[0]), value: $0[1]) : nil })
        })
        let hrv = (input.hrv ?? []).compactMap { r -> HealthStreamMapping.HRVReading? in
            guard r.count >= 3 else { return nil }
            return .init(ts: Int(r[0]), ms: r[1], kind: r[2] >= 1 ? .rmssd : .sdnn)
        }
        let samples = (input.sleep ?? []).compactMap { s -> HealthSleepResolver.Sample? in
            guard let stage = stage(s.stage), s.end > s.start else { return nil }
            return .init(start: Date(timeIntervalSince1970: s.start), end: Date(timeIntervalSince1970: s.end),
                         source: s.source, isWatch: true, stage: stage)
        }
        let nights = HealthSleepResolver.resolve(samples).filter {
            Int($0.end.timeIntervalSince1970) >= input.windowStart && Int($0.end.timeIntervalSince1970) < input.windowEnd
        }
        let streams = HealthStreamMapping.streams(heartRate: hr, respiratoryRate: resp, wristTemperatureC: temp)
        if !streams.hr.isEmpty || !streams.resp.isEmpty || !streams.skinTemp.isEmpty {
            _ = try await store.insert(streams, deviceId: deviceId)
        }
        if let movement = input.movement {
            try await store.deleteHealthEnergyBuckets(deviceId: deviceId, from: input.windowStart, to: input.windowEnd)
            let rows = movementBuckets(movement, deviceId: deviceId, sourceId: chosen?.key ?? deviceId,
                                       from: input.windowStart, to: input.windowEnd)
            if !rows.isEmpty { _ = try await store.upsertHealthEnergyBuckets(rows) }
        }
        let sessions = HealthStreamMapping.sessions(nights: nights, heartRate: hr, hrv: hrv)
        try await store.replaceHealthPlatformSleepSessions(sessions, deviceId: deviceId,
                                                           from: input.windowStart - 86_400, to: input.windowEnd)
        return Result(heartRate: streams.hr.count, nights: sessions.count, source: chosen, candidates: candidates,
                      switched: switched)
    }

    /// Registers the watch once it has delivered something, and makes it the active device only where no real
    /// source is in use (`autoActivates`). A strap, a ring or any device the wearer chose stays active.
    public static func register(_ result: Result, deviceId: String, hasHrv: Bool, store: WhoopStore,
                                now: Date = Date()) async throws {
        guard result.heartRate > 0 || result.nights > 0 else { return }
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        let devices = try registry.all()
        let existing = devices.first { $0.id == deviceId }
        var caps: Set<Metric> = existing?.capabilities ?? []
        if result.heartRate > 0 { caps.insert(.hr) }
        if result.nights > 0 { caps.insert(.sleep) }
        if hasHrv { caps.insert(.hrv) }
        let ts = Int(now.timeIntervalSince1970)
        // The row names the wearable read ("Oura", "Galaxy Watch"), the platform's label until one was read.
        try registry.add(PairedDevice(id: deviceId, brand: "Health Connect",
                                      model: result.source?.name ?? existing?.model ?? "Watch",
                                      nickname: existing?.nickname, peripheralId: nil,
                                      sourceKind: .healthConnectWatch, capabilities: caps,
                                      status: existing?.status ?? .paired,
                                      addedAt: existing?.addedAt ?? ts, lastSeenAt: ts))
        guard existing?.status != .active else { return }
        _ = try await activateIfAllowed(deviceId: deviceId, devices: devices, registry: registry, store: store, now: ts)
    }

    /// The wearer chose this watch in setup. Registers its row before any reading arrived, with heart rate as
    /// its one capability (every watch measures it; the first import adds or trims the rest), and makes it the
    /// active device where `autoActivates` allows. So a watch wearer who skips the import, or whose import
    /// brings nothing yet, is not left on the seeded strap row with strap pages and strap wording. Returns
    /// whether the watch is the active device afterwards.
    @discardableResult
    public static func chooseInSetup(deviceId: String, brand: String, model: String, sourceKind: SourceKind,
                                     store: WhoopStore, now: Date = Date()) async throws -> Bool {
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        let devices = try registry.all()
        let existing = devices.first { $0.id == deviceId }
        let ts = Int(now.timeIntervalSince1970)
        if existing == nil {
            try registry.add(PairedDevice(id: deviceId, brand: brand, model: model, nickname: nil, peripheralId: nil,
                                          sourceKind: sourceKind, capabilities: [.hr], status: .paired,
                                          addedAt: ts, lastSeenAt: ts))
        }
        if existing?.status == .active { return true }
        return try await activateIfAllowed(deviceId: deviceId, devices: devices, registry: registry, store: store,
                                           now: ts)
    }

    private static func activateIfAllowed(deviceId: String, devices: [PairedDevice], registry: DeviceRegistryStore,
                                          store: WhoopStore, now ts: Int) async throws -> Bool {
        let activeId = try registry.activeDeviceId()
        let current = devices.first { $0.id == activeId }
        var recent = false
        if let current {
            let since = ts - 14 * 86_400
            recent = !((try? await store.hrSamples(deviceId: current.id, from: since, to: ts, limit: 1)) ?? []).isEmpty
        }
        guard autoActivates(current: current, currentHasRecentData: recent) else { return false }
        try registry.setActive(deviceId)
        return true
    }

    /// A watch takes over only from the empty WHOOP row the first launch seeds: active, no strap ever bound
    /// to it, no recent data. Never from a real strap, a ring or another source the wearer chose. The Apple
    /// Watch follows the same rule (`AppleWatchDevice.shouldAutoActivate`).
    public static func autoActivates(current: PairedDevice?, currentHasRecentData: Bool) -> Bool {
        guard let current else { return true }
        return current.id == MetricResolver.whoopSource
            && current.status == .active
            && current.sourceKind == .liveBLE
            && current.brand.caseInsensitiveCompare("WHOOP") == .orderedSame
            && current.model.caseInsensitiveCompare("WHOOP") == .orderedSame
            && current.peripheralId == nil
            && !currentHasRecentData
    }

    static func stage(_ name: String) -> HealthSleepResolver.Stage? {
        switch name {
        case "light", "core": return .core
        case "deep": return .deep
        case "rem": return .rem
        case "awake", "outOfBed": return .awake
        case "sleeping", "unspecified": return .unspecified
        case "inBed": return .inBed
        default: return nil
        }
    }
}
