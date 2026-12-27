import Foundation
import WhoopProtocol

/// Fills the minutes between a watch's heart-rate readings for Effort, from the wearer's movement in them.
///
/// A watch outside a workout measures about every five minutes. `StrainScorer` credits each reading with the gap
/// to the next one, so two minutes of stairs between two readings at rest were scored as rest. The watch's own
/// movement (its active energy and steps, `Activity`, in five-minute buckets) is there for those minutes.
///
/// The model, per local day, on a one-minute grid:
/// - **Movement to heart rate.** Each minute's movement is the active energy (kcal per minute) of its bucket,
///   steps standing in where a bucket carries no energy, followed with a lag of `responseMinutes` (heart rate
///   rises and falls with a delay). Heart rate is fitted as `rest + offset + gain × movement` by least squares
///   over the day's own readings, so the response is the wearer's, not a population's. With too few readings
///   or no movement that varies, the gain is zero and the fill is an interpolation between readings.
/// - **What movement does not explain.** The rest of the heart rate is a mean-reverting random walk with a time
///   constant of `residualMinutes` (Ornstein-Uhlenbeck), and each reading measures heart rate with a noise of
///   `readingNoiseBpm`. A Kalman filter forward and a Rauch-Tung-Striebel pass backward give every minute an
///   expected heart rate and its uncertainty, held to the readings where there are readings.
/// - **Effort over the uncertainty.** Effort weighs a minute exponentially by its intensity, so the expected
///   weight of an uncertain minute is above the weight of its expected heart rate. Each filled minute is given
///   the heart rate whose weight is the expected weight (three-point Gauss-Hermite over the estimate).
///
/// Only gaps longer than `minFillGapSeconds` are filled, up to `maxFillGapSeconds`, or `maxWornGapSeconds` while
/// the watch recorded movement through the gap: shorter ones are already measured densely, longer ones are time
/// the watch was off the wrist, which stays without heart rate.
///
/// What it corrects, found on synthetic days (`SparseHeartRateFillTests`): readings taken at an even cadence
/// regardless of movement already estimate a day's Effort without bias, and the fill only adds a little noise.
/// A watch, though, measures in the background when the wrist is still, so its readings miss movement by
/// design and its Effort reads low; there the fill recovers most of what was missed. Whether the Apple Watch's
/// readings lean to stillness is to be measured on paired strap and watch days. Until then the fill is behind
/// a default-off Lab switch (AGENTS.md, a derived signal validated on synthetic data only).
/// The readings themselves are kept unchanged. The fill is for Effort only; resting heart rate, HRV, Charge and
/// the illness reading never read it.
public enum SparseHeartRateFill {

    /// The movement of one bucket of the watch's own day, as Apple Health or Health Connect stored it.
    public struct Activity: Equatable, Sendable {
        public var start: Int
        public var seconds: Int
        public var activeKcal: Double?
        public var steps: Int?

        public init(start: Int, seconds: Int, activeKcal: Double?, steps: Int?) {
            self.start = start
            self.seconds = seconds
            self.activeKcal = activeKcal
            self.steps = steps
        }
    }

    public static let minFillGapSeconds = 90
    public static let maxFillGapSeconds = 1_800
    /// A longer gap is filled only while the watch recorded movement through it (`worn`): a watch measures heart
    /// rate in the background when the wrist is still, so an hour's walk can pass without one reading.
    public static let maxWornGapSeconds = 3 * 3_600
    /// Heart rate's lag behind movement.
    public static let responseMinutes = 1.5
    /// How long a departure from what movement explains lasts.
    public static let residualMinutes = 6.0
    public static let readingNoiseBpm = 2.0
    /// Active energy per step where a bucket has steps but no energy: about 0.04 kcal for an adult walking.
    public static let kcalPerStep = 0.04
    /// Readings the gain is fitted on at least; with fewer the fill only interpolates.
    public static let minFitReadings = 12

    /// Off by default (the type's header says why). The app sets it from its Lab switch.
    public static var isEnabled: Bool { enabledFlag.value }

    /// Switch the fill on or off for the whole process.
    public static func setEnabled(_ on: Bool) { enabledFlag.set(on) }

    private static let enabledFlag = Flag()

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        var value: Bool { lock.lock(); defer { lock.unlock() }; return on }
        func set(_ v: Bool) { lock.lock(); on = v; lock.unlock() }
    }

    /// The series Effort scores: `hr` filled from `activity` while the fill is switched on and the caller handed a
    /// watch's movement (nil for every strap or ring day), else `hr` unchanged. The one gate every Effort path of
    /// a watch day goes through, so the daily pass, today's recompute and a cycle cannot score one day apart.
    public static func effortHeartRate(_ hr: [HRSample], activity: [Activity]?, restingHR: Double,
                                       maxHR: Double?) -> [HRSample] {
        guard isEnabled, let activity else { return hr }
        return effortSeries(hr: hr, activity: activity, restingHR: restingHR, maxHR: maxHR)
    }

    /// The readings with the gaps filled, time-ordered; `hr` itself when nothing qualifies.
    public static func effortSeries(hr: [HRSample], activity: [Activity], restingHR: Double,
                                    maxHR: Double?) -> [HRSample] {
        let sorted = hr.sorted { $0.ts < $1.ts }
        guard sorted.count >= 2, restingHR.isFinite, restingHR > 0 else { return hr }
        let gaps = zip(sorted, sorted.dropFirst()).filter {
            let g = $1.ts - $0.ts
            guard g > minFillGapSeconds else { return false }
            return g <= maxFillGapSeconds || (g <= maxWornGapSeconds && worn(activity, from: $0.ts, to: $1.ts))
        }
        guard !gaps.isEmpty else { return hr }

        let origin = (sorted[0].ts / 60) * 60
        let count = (sorted[sorted.count - 1].ts - origin) / 60 + 1
        let movement = laggedMovement(activity, origin: origin, count: count)
        let spread = placementVariance(activity, origin: origin, count: count)

        // The readings per minute (a dense stretch has many in one minute).
        var observed = [Double?](repeating: nil, count: count)
        var sums = [Double](repeating: 0, count: count), counts = [Int](repeating: 0, count: count)
        for s in sorted where s.bpm > 0 {
            let i = (s.ts - origin) / 60
            sums[i] += Double(s.bpm); counts[i] += 1
        }
        for i in 0..<count where counts[i] > 0 { observed[i] = sums[i] / Double(counts[i]) }

        let fit = fitResponse(observed: observed, movement: movement, restingHR: restingHR)
        let prior = movement.map { restingHR + fit.offset + fit.gain * $0 }
        // A reading's departure from the prior that the placement of its bucket's movement explains is not
        // carried to the minutes around it: it is noise of that reading, not a trend.
        let noise = spread.map { readingNoiseBpm * readingNoiseBpm + fit.gain * fit.gain * $0 }
        let smoothed = smooth(observed: observed, prior: prior, residualVariance: fit.residualVariance,
                              readingVariance: noise)

        var filled = sorted
        for (a, b) in gaps {
            var ts = (a.ts / 60 + 1) * 60
            while ts < b.ts {
                let i = (ts - origin) / 60
                let variance = smoothed.variance[i] + fit.gain * fit.gain * spread[i]
                let bpm = equivalentBpm(mean: smoothed.mean[i], variance: variance,
                                        restingHR: restingHR, maxHR: maxHR)
                filled.append(HRSample(ts: ts, bpm: Int(bpm.rounded())))
                ts += 60
            }
        }
        return filled.sorted { $0.ts < $1.ts }
    }

    /// Whether the watch's movement covers at least nine tenths of `[from, to)`: it records energy only on the wrist.
    static func worn(_ activity: [Activity], from: Int, to: Int) -> Bool {
        guard to > from else { return false }
        var covered = 0
        for bucket in activity where bucket.seconds > 0 && (bucket.activeKcal != nil || bucket.steps != nil) {
            let overlap = min(to, bucket.start + bucket.seconds) - max(from, bucket.start)
            if overlap > 0 { covered += overlap }
        }
        return Double(covered) >= 0.9 * Double(to - from)
    }

    /// Movement per minute (kcal per minute), followed with the heart rate's lag.
    static func laggedMovement(_ activity: [Activity], origin: Int, count: Int) -> [Double] {
        var raw = [Double](repeating: 0, count: count)
        for bucket in activity where bucket.seconds > 0 {
            let kcal = bucket.activeKcal ?? bucket.steps.map { Double($0) * kcalPerStep }
            guard let kcal, kcal.isFinite, kcal > 0 else { continue }
            let perMinute = kcal / (Double(bucket.seconds) / 60)
            var ts = bucket.start
            while ts < bucket.start + bucket.seconds {
                let i = (ts - origin) / 60
                if ts >= origin, i < count { raw[i] = perMinute }
                ts += 60
            }
        }
        let alpha = 1 - exp(-1 / responseMinutes)
        var out = raw, level = raw.first ?? 0
        for i in raw.indices {
            level += alpha * (raw[i] - level)
            out[i] = level
        }
        return out
    }

    /// Share of a five-minute bucket its movement above the still rate is assumed to fill. Apple Health keeps the
    /// energy per bucket, not per minute, and Effort weighs a minute exponentially, so three minutes of stairs and
    /// five minutes of walking with the same energy do not score alike. Nothing in the bucket says which it was:
    /// the movement is taken to fill `activeShare` of it, at an unknown place, and that uncertainty is carried
    /// into the expected Effort instead of spreading the movement evenly.
    public static let activeShare = 0.6

    /// The variance of each minute's lagged movement that comes from not knowing where in its bucket the
    /// movement happened (`activeShare`). Only movement above both the day's still rate (the lower quartile of its
    /// buckets) and the quieter of the bucket's neighbours counts: in the middle of a long walk the movement
    /// fills the bucket, and only a burst, or the edge of a bout, can sit anywhere in it.
    static func placementVariance(_ activity: [Activity], origin: Int, count: Int) -> [Double] {
        let rates = activity.compactMap { bucket -> (Activity, Double)? in
            guard bucket.seconds > 0 else { return nil }
            let kcal = bucket.activeKcal ?? bucket.steps.map { Double($0) * kcalPerStep }
            guard let kcal, kcal.isFinite, kcal >= 0 else { return nil }
            return (bucket, kcal / (Double(bucket.seconds) / 60))
        }
        guard !rates.isEmpty else { return [Double](repeating: 0, count: count) }
        let sortedRates = rates.map(\.1).sorted()
        let still = sortedRates[(sortedRates.count - 1) / 4]
        let alpha = 1 - exp(-1 / responseMinutes)
        let lagFactor = alpha / (2 - alpha)
        var out = [Double](repeating: 0, count: count)
        let byStart = Dictionary(rates.map { ($0.0.start, $0.1) }, uniquingKeysWith: { a, _ in a })
        for (bucket, rate) in rates {
            let before = byStart[bucket.start - bucket.seconds] ?? still
            let after = byStart[bucket.start + bucket.seconds] ?? still
            let excess = max(0, rate - max(still, min(before, after)))
            let variance = excess * excess * (1 / activeShare - 1) * lagFactor
            var ts = bucket.start
            while ts < bucket.start + bucket.seconds {
                let i = (ts - origin) / 60
                if ts >= origin, i < count { out[i] = variance }
                ts += 60
            }
        }
        return out
    }

    struct Response: Equatable {
        var offset: Double
        var gain: Double
        var residualVariance: Double
    }

    /// `bpm - rest = offset + gain × movement` by least squares over the minutes with readings.
    static func fitResponse(observed: [Double?], movement: [Double], restingHR: Double) -> Response {
        var xs: [Double] = [], ys: [Double] = []
        for i in observed.indices { if let y = observed[i] { xs.append(movement[i]); ys.append(y - restingHR) } }
        guard !ys.isEmpty else { return Response(offset: 0, gain: 0, residualVariance: 100) }
        let n = Double(ys.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        let sxx = zip(xs, xs).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - mx) }
        let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        var gain = (ys.count >= minFitReadings && sxx > 1e-6) ? sxy / sxx : 0
        gain = max(0, min(gain, 25))
        let offset = max(-15, min(60, my - gain * mx))
        let residuals = zip(xs, ys).map { $0.1 - (offset + gain * $0.0) }
        let variance = residuals.reduce(0) { $0 + $1 * $1 } / n
        return Response(offset: offset, gain: gain, residualVariance: max(4, min(400, variance)))
    }

    /// The expected heart rate of every minute and its variance: a Kalman filter on what movement does not
    /// explain, then the Rauch-Tung-Striebel pass backward.
    static func smooth(observed: [Double?], prior: [Double], residualVariance: Double, readingVariance: [Double])
        -> (mean: [Double], variance: [Double]) {
        let count = observed.count
        let phi = exp(-1 / residualMinutes)
        let q = residualVariance * (1 - phi * phi)
        var filteredMean = [Double](repeating: 0, count: count)
        var filteredVar = [Double](repeating: 0, count: count)
        var predictedMean = [Double](repeating: 0, count: count)
        var predictedVar = [Double](repeating: 0, count: count)
        var m = 0.0, p = residualVariance
        for i in 0..<count {
            if i > 0 { m = phi * m; p = phi * phi * p + q }
            predictedMean[i] = m; predictedVar[i] = p
            if let y = observed[i] {
                let k = p / (p + readingVariance[i])
                m += k * (y - prior[i] - m)
                p *= (1 - k)
            }
            filteredMean[i] = m; filteredVar[i] = p
        }
        var mean = filteredMean, variance = filteredVar
        if count > 1 {
            for i in stride(from: count - 2, through: 0, by: -1) {
                let c = filteredVar[i] * phi / predictedVar[i + 1]
                mean[i] = filteredMean[i] + c * (mean[i + 1] - predictedMean[i + 1])
                variance[i] = filteredVar[i] + c * c * (variance[i + 1] - predictedVar[i + 1])
            }
        }
        return (zip(mean, prior).map { $0 + $1 }, variance.map { max(0, $0) })
    }

    /// The heart rate whose Effort weight is the expected weight of a minute estimated at `mean` ± `variance`,
    /// on the reserve the day is scored with (`maxHR` − rest, 190 − rest without a maximum).
    static func equivalentBpm(mean: Double, variance: Double, restingHR: Double, maxHR: Double?) -> Double {
        let sd = variance.squareRoot()
        guard sd > 0.5 else { return mean }
        let reserve = max(40, (maxHR ?? 190) - restingHR)
        func weight(_ bpm: Double) -> Double {
            StrainScorer.effortWeight(pctHRR: StrainScorer.pctHRR(bpm, restingHR: restingHR, hrReserve: reserve))
        }
        let spread = (3 * variance).squareRoot()
        let expected = (2.0 / 3.0) * weight(mean) + (1.0 / 6.0) * (weight(mean - spread) + weight(mean + spread))
        var low = mean - spread, high = mean + spread
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if weight(mid) < expected { low = mid } else { high = mid }
        }
        return (low + high) / 2
    }
}
