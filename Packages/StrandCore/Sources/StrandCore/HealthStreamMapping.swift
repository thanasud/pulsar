import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics
import StrandImport

/// Maps a health platform's single readings (Apple Health on iOS, Health Connect on Android) onto the
/// SAME stream tables and sleep sessions a strap writes, under the watch's own device id, so the daily
/// analysis scores a watch night with the formulas it uses for a strap night.
///
/// Pure and platform-neutral: each platform reads its store and hands plain readings in. Nothing here
/// knows HealthKit or Health Connect, so both platforms map identically by construction.
///
/// What it deliberately does NOT do:
/// - stage sleep. The watch's own night is taken as it is (owner decision 2026-12-09); the analysis
///   uses it through the provided-hypnogram branch it already has for rings (#804).
/// - convert SDNN to RMSSD. A night's HRV keeps the kind the watch measured, and the watch's
///   computed rows live under their own id, so its baseline is never mixed with a strap's RMSSD.
public enum HealthStreamMapping {

    /// The device id a watch's mapped streams and nights are stored under. Distinct from
    /// `MetricResolver.appleHealthSource` ("apple-health"), which stays the namespace for Health's daily
    /// totals, workouts, steps and body measurements — the same split Oura keeps between `oura-<serial>`
    /// (the ring's own streams) and `oura-import`.
    public static let watchDeviceId = HealthPlatformDevice.appleWatch

    /// True for a device id whose streams came from a health platform rather than a strap.
    public static func isHealthPlatformDevice(_ deviceId: String) -> Bool {
        HealthPlatformDevice.isHealthPlatform(deviceId)
    }

    /// The worn-gate tolerance for skin temperature on a watch owner: its heart rate arrives about every
    /// five minutes, so an exact-second match (the strap rule) would reject every sample.
    public static let wornToleranceSec = 360

    public struct Reading: Equatable, Sendable {
        public let ts: Int
        public let value: Double
        public init(ts: Int, value: Double) { self.ts = ts; self.value = value }
    }

    /// A reading that covers a span, such as Apple's sleeping wrist temperature (one value per night).
    public struct SpanReading: Equatable, Sendable {
        public let start: Int
        public let end: Int
        public let value: Double
        public init(start: Int, end: Int, value: Double) { self.start = start; self.end = end; self.value = value }
    }

    /// One skin-temperature record as Health Connect stores it (`SkinTemperatureRecord`): a span, an optional
    /// baseline and the changes from that baseline at points inside the span, all in °C. The record does not
    /// always carry an absolute temperature; `skinTemperatureSpans` decides what it means.
    public struct SkinTemperatureDeltas: Equatable, Sendable {
        public let start: Int
        public let end: Int
        /// The absolute temperature the deltas are measured from, or nil when the writer did not give one.
        public let baselineC: Double?
        /// Where it was measured: Health Connect's constants, 0 unknown, 1 finger, 2 toe, 3 wrist.
        public let location: Int
        public let deltas: [Reading]
        public init(start: Int, end: Int, baselineC: Double?, location: Int, deltas: [Reading]) {
            self.start = start; self.end = end; self.baselineC = baselineC; self.location = location
            self.deltas = deltas
        }

        public static let locationUnknown = 0
        public static let locationWrist = 3
    }

    /// Skin-temperature records with a baseline and deltas, as absolute spans for `streams`.
    ///
    /// - With a baseline, each delta becomes `baseline + delta` and holds from its own time to the next
    ///   delta's (the last one to the record's end), so the night's mean in the nightly funnel is the
    ///   time-weighted mean of what the watch reported.
    /// - Without a baseline nothing is stored. A delta alone is a change from a level only its writer knows;
    ///   stored against a made-up level it would read as a real temperature on screen and could never be
    ///   joined to a later record that does carry a baseline. The night reads as "not measured", never as
    ///   zero or as the made-up level.
    /// - Only the wrist (or an unstated location, which the Android reader passes only for records from a
    ///   watch) counts: a finger or toe sits at a different level, and the deviation logic compares every
    ///   night with the device's own nights.
    /// - A delta outside the record's span, or one that is not finite, is dropped; the 25 to 43 °C plausibility
    ///   bound is applied by `streams` as for every source.
    public static func skinTemperatureSpans(_ records: [SkinTemperatureDeltas]) -> [SpanReading] {
        var out: [SpanReading] = []
        for record in records where record.end > record.start
            && (record.location == SkinTemperatureDeltas.locationWrist
                || record.location == SkinTemperatureDeltas.locationUnknown) {
            guard let baseline = record.baselineC, baseline.isFinite else { continue }
            let points = record.deltas
                .filter { $0.value.isFinite && $0.ts >= record.start && $0.ts < record.end }
                .sorted { $0.ts < $1.ts }
            for (i, point) in points.enumerated() {
                let until = i + 1 < points.count ? points[i + 1].ts : record.end
                guard until > point.ts else { continue }
                out.append(SpanReading(start: point.ts, end: until, value: baseline + point.value))
            }
        }
        return out
    }

    public enum HRVKind: String, Sendable { case sdnn, rmssd }

    public struct HRVReading: Equatable, Sendable {
        public let ts: Int
        public let ms: Double
        public let kind: HRVKind
        public init(ts: Int, ms: Double, kind: HRVKind) { self.ts = ts; self.ms = ms; self.kind = kind }
    }

    // MARK: - Streams

    /// Heart rate, respiratory rate and wrist temperature as stream rows.
    ///
    /// - Heart rate: one row per reading, rounded to whole bpm; a second reading in the same second keeps
    ///   the first (the table is keyed by second). Outside 25...250 bpm is dropped as not a heart rate.
    /// - Respiratory rate: the watch's own per-window RATE, stored like an Oura ring's (milli-bpm with
    ///   the `milli_bpm` unit), which keeps it out of the stager and hands it to the night's value.
    /// - Wrist temperature: Apple writes one value per night over the sleep span. It is laid onto that
    ///   span once a minute in centi-degrees (the convention every skin-temperature reader uses), so the
    ///   nightly funnel's sample floor and worn gate apply unchanged and its mean is exactly the value.
    public static func streams(heartRate: [Reading], respiratoryRate: [Reading],
                               wristTemperatureC: [SpanReading]) -> Streams {
        var out = Streams()
        var seen = Set<Int>()
        for r in heartRate.sorted(by: { $0.ts < $1.ts }) {
            let bpm = Int(r.value.rounded())
            guard (25...250).contains(bpm), seen.insert(r.ts).inserted else { continue }
            out.hr.append(HRSample(ts: r.ts, bpm: bpm))
        }
        var seenResp = Set<Int>()
        for r in respiratoryRate.sorted(by: { $0.ts < $1.ts })
        where r.value > 2 && r.value < 60 && seenResp.insert(r.ts).inserted {
            out.resp.append(RespSample(ts: r.ts, raw: OuraRespScale.milliBpm(fromBreathsPerMin: r.value),
                                       unit: OuraRespScale.unitTag))
        }
        var seenTemp = Set<Int>()
        for t in wristTemperatureC.sorted(by: { $0.start < $1.start })
        where t.end > t.start && (25.0...43.0).contains(t.value) {
            let raw = Int((t.value * 100).rounded())
            var ts = t.start
            while ts < t.end {
                if seenTemp.insert(ts).inserted {
                    out.skinTemp.append(SkinTempSample(ts: ts, raw: raw, unit: "centi_c"))
                }
                ts += 60
            }
        }
        return out
    }

    // MARK: - Nights

    /// Resolved nights as sleep sessions with stage segments, resting heart rate and HRV.
    ///
    /// - Stages: core → light, deep → deep, REM → rem, awake → wake, and an unspecified block (an older
    ///   watch without stages) → light.
    /// - Resting HR: `nightRestingHR`.
    /// - HRV: `nightHRV`, in the kind the watch measured.
    /// - Efficiency: asleep time over the night's span.
    public static func sessions(nights: [HealthSleepResolver.Night], heartRate: [Reading],
                                hrv: [HRVReading]) -> [CachedSleepSession] {
        let hrSorted = heartRate.sorted { $0.ts < $1.ts }
        return nights.compactMap { night in
            let start = Int(night.start.timeIntervalSince1970)
            let end = Int(night.end.timeIntervalSince1970)
            guard end > start else { return nil }
            let segments: [StageSegment] = night.spans.compactMap { span in
                let s = Int(span.start.timeIntervalSince1970), e = Int(span.end.timeIntervalSince1970)
                guard e > s else { return nil }
                let stage: String
                switch span.stage {
                case .deep: stage = "deep"
                case .rem: stage = "rem"
                case .core, .unspecified: stage = "light"
                case .awake, .inBed: stage = "wake"
                }
                return StageSegment(start: s, end: e, stage: stage)
            }
            guard !segments.isEmpty else { return nil }
            let asleepSec = segments.filter { $0.stage != "wake" }.reduce(0) { $0 + ($1.end - $1.start) }
            let rhr = nightRestingHR(start: start, end: end, heartRate: hrSorted)
            let hrvValue = nightHRV(start: start, end: end, hrv: hrv)
            return CachedSleepSession(startTs: start, endTs: end,
                                      efficiency: Double(asleepSec) / Double(end - start),
                                      restingHr: rhr, avgHrv: hrvValue,
                                      stagesJSON: AnalyticsEngine.encodeStages(segments))
        }
    }

    /// The minimum number of heart-rate readings a night needs before it states a resting HR.
    public static let minNightHRReadings = 12

    /// The night's resting heart rate on the watch's cadence: the lowest mean of three consecutive
    /// readings that lie within 20 minutes of each other. That is the strap rule (the lowest
    /// well-populated five-minute bin) carried to a source that reads about every five minutes: one
    /// reading alone is never the floor, a short quiet stretch is.
    public static func nightRestingHR(start: Int, end: Int, heartRate sortedHR: [Reading]) -> Int? {
        let inNight = sortedHR.filter { $0.ts >= start && $0.ts <= end && (30.0...220.0).contains($0.value) }
        guard inNight.count >= minNightHRReadings else { return nil }
        var best: Double?
        for i in 0...(inNight.count - 3) where inNight[i + 2].ts - inNight[i].ts <= 20 * 60 {
            let mean = (inNight[i].value + inNight[i + 1].value + inNight[i + 2].value) / 3
            if best == nil || mean < best! { best = mean }
        }
        return best.map { Int($0.rounded()) }
    }

    /// The minimum number of HRV readings inside a night before it states a nightly HRV.
    public static let minNightHRVReadings = 1

    /// The night's HRV: the mean of the readings inside the night. When a night holds both kinds (a
    /// watch that exports beat-to-beat RMSSD next to its own SDNN), RMSSD wins, because it is the kind
    /// the scoring was built on; the two are never averaged together.
    /// The fewest successive beat differences one heartbeat series needs before it states an RMSSD. Apple's
    /// series last about a minute, so this keeps a series cut short by movement out.
    public static let minSeriesBeatDiffs = 30

    /// RMSSD (ms) of one heartbeat series as the watch recorded it: each beat's time in seconds from the series
    /// start and whether a gap came before it. The intervals are cleaned exactly as the strap's are
    /// (`HRVAnalyzer.cleanRRGapAware`: range, then ectopic rejection) and a difference is counted only between
    /// adjacent beats, never across a gap or a dropped beat (`rmssdGapAware`). So the watch's night HRV is the
    /// strap's measure on fewer beats, not Apple's SDNN.
    public static func rmssd(beatTimes: [Double], precededByGap: [Bool]) -> Double? {
        guard beatTimes.count >= 2, beatTimes.count == precededByGap.count else { return nil }
        var segments: [[Double]] = [[]]
        for i in 1..<beatTimes.count {
            if precededByGap[i] { segments.append([]); continue }
            segments[segments.count - 1].append((beatTimes[i] - beatTimes[i - 1]) * 1_000)
        }
        var sumSq = 0.0, count = 0
        for rr in segments where rr.count >= 2 {
            let clean = HRVAnalyzer.cleanRRGapAware(rr)
            for i in clean.nn.indices.dropFirst() where clean.contiguous[i] {
                let d = clean.nn[i] - clean.nn[i - 1]
                sumSq += d * d
                count += 1
            }
        }
        guard count >= minSeriesBeatDiffs else { return nil }
        return (sumSq / Double(count)).squareRoot()
    }

    public static func nightHRV(start: Int, end: Int, hrv: [HRVReading]) -> Double? {
        let inNight = hrv.filter { $0.ts >= start && $0.ts <= end && $0.ms > 0 && $0.ms < 400 }
        let rmssd = inNight.filter { $0.kind == .rmssd }
        let chosen = rmssd.isEmpty ? inNight : rmssd
        guard chosen.count >= minNightHRVReadings else { return nil }
        return chosen.map(\.ms).reduce(0, +) / Double(chosen.count)
    }
}
