import Foundation

// MARK: - A race course from a list of points (S1.4, science.md topic 15)
//
// The host reads the wearer's own GPX with the importer that exists (`StrandImport.GpxParser`) and hands the points
// over. This package cannot import StrandImport (the dependency runs the other way), so `CoursePoint` carries the same
// three numbers, and the two rules that decide what a point is worth, the coordinate check and the distance on a
// 6,371 km sphere, are the importer's own (`ActivityFileImporter.validCoordinate`, `haversineMeters`).
//
// Elevation is smoothed before anything reads it: a GPX exported from a map carries terrain-model steps, one from a
// watch carries barometer noise, and either would invent climbs. A course without elevation says so (`elevation ==
// .missing`), and everything that needs height refuses it rather than calling it flat.
//
// Analysis migration required: no

/// One point of a course file. The same fields a GPX track point carries.
public struct CoursePoint: Codable, Equatable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    /// Metres above sea level, nil when the file has none for this point.
    public var elevationM: Double?

    public init(lat: Double, lon: Double, elevationM: Double? = nil) {
        self.lat = lat; self.lon = lon; self.elevationM = elevationM
    }
}

/// Why a file cannot be a course.
public enum CourseRouteError: String, Error, Codable, CaseIterable, Sendable {
    /// No point with a valid position.
    case empty
    /// Shorter than `CourseRoute.minimumLengthM`, or all points in one place.
    case tooShort
    /// Longer than `CourseRoute.maximumLengthM`: not one day's course.
    case tooLong
}

/// A cleaned course: evenly spaced samples with smoothed height and gradient.
public struct CourseRoute: Codable, Equatable, Sendable {

    public enum Elevation: String, Codable, CaseIterable, Sendable {
        /// Every sample rests on a height from the file.
        case complete
        /// Up to `maximumMissingShare` of the course was filled in between known heights.
        case filled
        /// No usable height. Climbs, times and power targets that need it are refused.
        case missing
    }

    /// One evenly spaced sample.
    public struct Sample: Codable, Equatable, Hashable, Sendable {
        public var distanceM: Double
        public var lat: Double
        public var lon: Double
        /// Smoothed height; 0 when `elevation` is missing.
        public var elevationM: Double
        /// Smoothed gradient as a fraction (0.05 = 5 %); 0 when `elevation` is missing.
        public var gradient: Double
        /// Direction of travel, degrees clockwise from north.
        public var bearingDeg: Double

        public init(distanceM: Double, lat: Double, lon: Double, elevationM: Double, gradient: Double,
                    bearingDeg: Double) {
            self.distanceM = distanceM; self.lat = lat; self.lon = lon; self.elevationM = elevationM
            self.gradient = gradient; self.bearingDeg = bearingDeg
        }
    }

    public var samples: [Sample]
    public var elevation: Elevation
    public var lengthM: Double
    public var ascentM: Double
    public var descentM: Double
    /// Points of the file that were dropped (bad position, a lone jump).
    public var droppedPoints: Int

    public var hasElevation: Bool { elevation != .missing }
    public var highestM: Double? { hasElevation ? samples.map(\.elevationM).max() : nil }
    public var lowestM: Double? { hasElevation ? samples.map(\.elevationM).min() : nil }
    public var start: Sample { samples[0] }

    /// Mean height over the distance; what an altitude effect reads.
    public var meanElevationM: Double? {
        guard hasElevation, !samples.isEmpty else { return nil }
        return samples.reduce(0) { $0 + $1.elevationM } / Double(samples.count)
    }

    /// The sample at or just before a distance.
    public func sampleIndex(at distanceM: Double) -> Int {
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if samples[mid].distanceM <= distanceM { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    // MARK: Limits (assumptions, NOOP)

    /// Below this a course is a parked car, not a race.
    public static let minimumLengthM = 100.0
    /// 1000 km: longer than any single event the plan supports; a guard against a broken file.
    public static let maximumLengthM = 1_000_000.0
    /// Sample spacing. Long courses are sampled coarser so no course exceeds `maximumSamples`.
    public static let spacingM = 25.0
    public static let maximumSamples = 8_000
    /// Moving mean over this distance either side of a sample.
    public static let smoothingM = 40.0
    /// A course may lack height on this share of its length and still be filled in between.
    public static let maximumMissingShare = 0.2
    /// Height change that counts towards ascent only once it exceeds this. Larger than the importer's 1 m because the
    /// source here is often a terrain model.
    public static let ascentHysteresisM = 3.0
    /// A single point this far from both neighbours, while they are close together, is a jump of the receiver.
    static let jumpM = 200.0

    // MARK: Building

    public static func build(_ raw: [CoursePoint]) throws -> CourseRoute {
        var points = raw.filter(isValid)
        guard !points.isEmpty else { throw CourseRouteError.empty }
        points = withoutJumps(points)

        // Standing still adds points but no distance; the later height of one place wins nothing, so the first stays.
        var kept: [CoursePoint] = [points[0]]
        var distances: [Double] = [0]
        for p in points.dropFirst() {
            let d = CourseGeo.distanceM(kept[kept.count - 1], p)
            if d < 0.5 {
                if kept[kept.count - 1].elevationM == nil { kept[kept.count - 1].elevationM = p.elevationM }
                continue
            }
            kept.append(p)
            distances.append(distances[distances.count - 1] + d)
        }
        let length = distances[distances.count - 1]
        guard length >= minimumLengthM else { throw CourseRouteError.tooShort }
        guard length <= maximumLengthM else { throw CourseRouteError.tooLong }

        let (heights, quality) = filledHeights(kept.map(\.elevationM), distances: distances)
        let steps = min(maximumSamples - 1, max(1, Int((length / spacingM).rounded())))
        let step = length / Double(steps)

        var samples: [Sample] = []
        samples.reserveCapacity(steps + 1)
        var j = 0
        for i in 0...steps {
            let d = i == steps ? length : Double(i) * step
            while j + 2 < distances.count, distances[j + 1] < d { j += 1 }
            let span = distances[j + 1] - distances[j]
            let t = span > 0 ? min(1, max(0, (d - distances[j]) / span)) : 0
            let a = kept[j], b = kept[j + 1]
            let h = heights.map { $0[j] + ($0[j + 1] - $0[j]) * t } ?? 0
            samples.append(Sample(distanceM: d, lat: a.lat + (b.lat - a.lat) * t,
                                  lon: a.lon + CourseGeo.wrappedDegrees(b.lon - a.lon) * t, elevationM: h, gradient: 0,
                                  bearingDeg: CourseGeo.bearingDeg(a, b)))
        }

        var ascent = 0.0, descent = 0.0
        if heights != nil {
            let smooth = smoothed(despiked(samples.map(\.elevationM)), spacingM: step)
            let grades = CourseGeo.grades(distancesM: samples.map(\.distanceM), elevationsM: smooth)
            for i in samples.indices { samples[i].elevationM = smooth[i]; samples[i].gradient = grades[i] }
            (ascent, descent) = climbTotals(smooth)
        }
        return CourseRoute(samples: samples, elevation: quality, lengthM: length, ascentM: ascent, descentM: descent,
                           droppedPoints: raw.count - points.count)
    }

    /// The importer's rule: finite, in range, and not the 0,0 fix a receiver sends before it has a position.
    static func isValid(_ p: CoursePoint) -> Bool {
        p.lat.isFinite && p.lon.isFinite && abs(p.lat) <= 90 && abs(p.lon) <= 180 && !(p.lat == 0 && p.lon == 0)
    }

    private static func withoutJumps(_ p: [CoursePoint]) -> [CoursePoint] {
        guard p.count > 2 else { return p }
        var out: [CoursePoint] = [p[0]]
        for i in 1..<(p.count - 1) {
            let before = CourseGeo.distanceM(out[out.count - 1], p[i]), after = CourseGeo.distanceM(p[i], p[i + 1])
            let across = CourseGeo.distanceM(out[out.count - 1], p[i + 1])
            if before > jumpM, after > jumpM, across < 0.2 * min(before, after) { continue }
            out.append(p[i])
        }
        out.append(p[p.count - 1])
        return out
    }

    /// Heights with short gaps filled along the distance, or nil when too much is missing. A file whose heights are
    /// all exactly 0 has none: some exporters write 0 for "unknown".
    private static func filledHeights(_ h: [Double?], distances: [Double]) -> ([Double]?, Elevation) {
        let known = h.indices.filter { h[$0].map { $0.isFinite && $0 > -500 && $0 < 9_000 } ?? false }
        guard known.count >= 2, known.contains(where: { h[$0] != 0 }) else { return (nil, .missing) }
        let total = distances[distances.count - 1]
        var missing = distances[known[0]] + (total - distances[known[known.count - 1]])
        for (a, b) in zip(known, known.dropFirst()) where b - a > 1 { missing += distances[b] - distances[a] }
        guard missing / total <= maximumMissingShare else { return (nil, .missing) }
        var out = [Double](repeating: 0, count: h.count)
        for i in 0...known[0] { out[i] = h[known[0]]! }
        for (a, b) in zip(known, known.dropFirst()) {
            let span = distances[b] - distances[a]
            for i in a...b {
                out[i] = h[a]! + (h[b]! - h[a]!) * (span > 0 ? (distances[i] - distances[a]) / span : 0)
            }
        }
        for i in known[known.count - 1]..<h.count { out[i] = h[known[known.count - 1]]! }
        return (out, known.count == h.count ? .complete : .filled)
    }

    /// Median of three: takes out a single wild height and leaves every slope alone.
    static func despiked(_ h: [Double]) -> [Double] {
        guard h.count > 2 else { return h }
        var out = h
        for i in 1..<(h.count - 1) {
            out[i] = max(min(h[i - 1], h[i]), min(max(h[i - 1], h[i]), h[i + 1]))
        }
        return out
    }

    /// A centred moving mean. Near either end the window shrinks evenly, so the start and finish heights stay.
    static func smoothed(_ h: [Double], spacingM: Double) -> [Double] {
        let reach = max(1, Int((smoothingM / max(1, spacingM)).rounded()))
        var sums = [0.0]
        for v in h { sums.append(sums[sums.count - 1] + v) }
        return h.indices.map { i in
            let r = min(reach, i, h.count - 1 - i)
            return (sums[i + r + 1] - sums[i - r]) / Double(2 * r + 1)
        }
    }

    /// Ascent and descent, counting a turn only once the height has moved `ascentHysteresisM` away from it.
    static func climbTotals(_ h: [Double]) -> (up: Double, down: Double) {
        guard var low = h.first else { return (0, 0) }
        var high = low, up = 0.0, down = 0.0
        var rising: Bool?
        for v in h {
            switch rising {
            case .none:
                low = min(low, v); high = max(high, v)
                if v - low >= ascentHysteresisM { rising = true; high = v } else if high - v >= ascentHysteresisM {
                    rising = false; low = v
                }
            case .some(true):
                if v > high { high = v } else if high - v >= ascentHysteresisM {
                    up += high - low; low = v; rising = false
                }
            case .some(false):
                if v < low { low = v } else if v - low >= ascentHysteresisM {
                    down += high - low; high = v; rising = true
                }
            }
        }
        if rising == true { up += high - low } else if rising == false { down += high - low }
        return (up, down)
    }
}

/// Distances, directions and gradients on a course.
public enum CourseGeo {

    /// `ActivityFileImporter.haversineMeters`: the same formula on the same 6,371 km sphere, so a course and the run
    /// recorded on it measure alike.
    public static func distanceM(_ a: CoursePoint, _ b: CoursePoint) -> Double {
        let r = 6_371_000.0
        let dLat = (b.lat - a.lat) * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let la1 = a.lat * .pi / 180, la2 = b.lat * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(la1) * cos(la2) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2 * atan2(h.squareRoot(), max(0, 1 - h).squareRoot())
    }

    /// Initial great-circle bearing, degrees clockwise from north in 0..<360.
    public static func bearingDeg(_ a: CoursePoint, _ b: CoursePoint) -> Double {
        let la1 = a.lat * .pi / 180, la2 = b.lat * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let y = sin(dLon) * cos(la2), x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dLon)
        let deg = atan2(y, x) * 180 / .pi
        return deg < 0 ? deg + 360 : deg
    }

    /// A difference in degrees brought into -180...180 (a course across the date line).
    static func wrappedDegrees(_ d: Double) -> Double {
        d > 180 ? d - 360 : (d < -180 ? d + 360 : d)
    }

    /// The window either side of a point its gradient is read over: gpx.studio's 50 m.
    public static let gradientWindowM = 50.0

    /// The gradient at every point as gpx.studio computes it (MIT), the same rule the recorded runs use in
    /// `StrandAnalytics.ElevationProfile.grades`; a StrandCore test holds the two together.
    public static func grades(distancesM d: [Double], elevationsM e: [Double]) -> [Double] {
        let n = min(d.count, e.count)
        var out = [Double](repeating: 0, count: n)
        var start = 0
        for i in 0..<n {
            while start + 1 < i, d[i] - d[start] > gradientWindowM { start += 1 }
            var end = min(i + 2, n)
            while end < n, d[end] - d[i] <= gradientWindowM { end += 1 }
            let run = d[end - 1] - d[start], rise = e[end - 1] - e[start]
            out[i] = run > 0 && rise.isFinite ? rise / run : 0
        }
        return out
    }
}
