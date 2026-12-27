import Foundation

// MARK: - The same route again (stage 3, S3.4)
//
// Two sessions ran the same route when both followed the same line in the same direction. They are then compared like
// for like: time, heart rate, power, and how much pace or power each heartbeat gave.
//
// Analysis migration required: no.

public struct RouteFix: Codable, Equatable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

public enum RouteMatch {
    /// How far apart two tracks of one road may lie, metres. Assumption: phone GPS is off by 5 to 10 m in the open and
    /// more between houses, on both tracks, and the two sides of a road add their width.
    public static let toleranceM = 40.0
    /// Share of the route that must lie within the tolerance. Assumption.
    public static let minShare = 0.9
    /// Largest difference in length. Assumption.
    public static let maxLengthDifference = 0.08
    /// Shorter tracks are not compared, metres. Assumption.
    public static let minMeters = 500.0
    static let steps = 100

    /// Whether `b` followed `a` from start to end.
    public static func same(_ a: [RouteFix], _ b: [RouteFix]) -> Bool {
        guard let x = Track(a), let y = Track(b) else { return false }
        return x.follows(y)
    }

    /// The indices of `candidates` on the same route as `route`. Resamples `route` once.
    public static func matches(_ route: [RouteFix], in candidates: [[RouteFix]]) -> [Int] {
        guard let own = Track(route) else { return [] }
        return candidates.indices.filter { Track(candidates[$0]).map(own.follows) ?? false }
    }

    /// Google's encoded polyline at five decimals, the form `workout.routePolyline` holds. nil when it is broken.
    public static func decode(_ polyline: String) -> [RouteFix]? {
        var out: [RouteFix] = []
        var lat = 0, lon = 0
        var bytes = polyline.utf8.makeIterator()
        func next() -> Int?? {
            var result = 0, shift = 0
            while let byte = bytes.next() {
                let v = Int(byte) - 63
                guard v >= 0, v < 64, shift <= 30 else { return .some(nil) }
                result |= (v & 0x1F) << shift
                if v < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : result >> 1 }
                shift += 5
            }
            return shift == 0 ? nil : .some(nil)
        }
        while let first = next() {
            guard let dLat = first, let second = next(), let dLon = second else { return nil }
            lat += dLat; lon += dLon
            let fix = RouteFix(lat: Double(lat) / 1e5, lon: Double(lon) / 1e5)
            guard abs(fix.lat) <= 90, abs(fix.lon) <= 180 else { return nil }
            out.append(fix)
        }
        return out
    }

    /// A track as `steps + 1` points evenly spaced along it.
    struct Track {
        let meters: Double
        let points: [RouteFix]

        init?(_ fixes: [RouteFix]) {
            guard fixes.count >= 2 else { return nil }
            var along = [0.0]
            for (a, b) in zip(fixes, fixes.dropFirst()) { along.append(along[along.count - 1] + RouteMatch.distance(a, b)) }
            let total = along[along.count - 1]
            guard total >= RouteMatch.minMeters else { return nil }
            meters = total
            var j = 0
            points = (0...RouteMatch.steps).map { i in
                let target = total * Double(i) / Double(RouteMatch.steps)
                while j < along.count - 2, along[j + 1] < target { j += 1 }
                let span = along[j + 1] - along[j]
                let f = span > 0 ? min(1, max(0, (target - along[j]) / span)) : 0
                return RouteFix(lat: fixes[j].lat + f * (fixes[j + 1].lat - fixes[j].lat),
                                lon: fixes[j].lon + f * (fixes[j + 1].lon - fixes[j].lon))
            }
        }

        /// Each point of one track lies near the other's line at about the same share of the way. The window along the
        /// way lets the lengths differ and still tells a loop from the same loop run backwards.
        func follows(_ other: Track) -> Bool {
            guard abs(meters - other.meters) <= RouteMatch.maxLengthDifference * max(meters, other.meters) else {
                return false
            }
            let window = Int((RouteMatch.maxLengthDifference * Double(RouteMatch.steps)).rounded(.up))
            let near = points.indices.filter { i in
                let from = max(0, i - window), to = min(RouteMatch.steps, i + window)
                return (from..<to).contains {
                    RouteMatch.distance(points[i], toSegment: other.points[$0], other.points[$0 + 1]) <= RouteMatch.toleranceM
                }
            }.count
            return Double(near) >= RouteMatch.minShare * Double(points.count)
        }
    }

    /// Length of a line, metres.
    public static func length(_ line: [RouteFix]) -> Double { zip(line, line.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) } }

    static let metersPerDegree = 111_195.0

    /// Metres between two points on a flat map around them; over the few hundred metres between fixes the error is far
    /// below GPS noise.
    static func distance(_ a: RouteFix, _ b: RouteFix) -> Double {
        let (x, y) = flat(b, around: a)
        return (x * x + y * y).squareRoot()
    }

    static func distance(_ p: RouteFix, toSegment a: RouteFix, _ b: RouteFix) -> Double {
        let (ax, ay) = flat(a, around: p), (bx, by) = flat(b, around: p)
        let (dx, dy) = (bx - ax, by - ay)
        let length = dx * dx + dy * dy
        let t = length > 0 ? min(1, max(0, -(ax * dx + ay * dy) / length)) : 0
        let (x, y) = (ax + t * dx, ay + t * dy)
        return (x * x + y * y).squareRoot()
    }

    private static func flat(_ p: RouteFix, around o: RouteFix) -> (Double, Double) {
        var dLon = p.lon - o.lon
        if dLon > 180 { dLon -= 360 } else if dLon < -180 { dLon += 360 }
        return (dLon * cos(o.lat * .pi / 180) * metersPerDegree, (p.lat - o.lat) * metersPerDegree)
    }
}

/// One time over the route.
public struct RouteAttempt: Codable, Equatable, Hashable, Sendable {
    public var startTs: Int
    public var day: String
    public var seconds: Double
    public var meters: Double
    public var heartRate: Double?
    public var power: Double?
    public init(startTs: Int, day: String, seconds: Double, meters: Double, heartRate: Double? = nil,
                power: Double? = nil) {
        self.startTs = startTs; self.day = day; self.seconds = seconds; self.meters = meters
        self.heartRate = heartRate; self.power = power
    }

    /// Watts per heartbeat a minute, or metres per heartbeat without a power meter.
    func perBeat(power usePower: Bool) -> Double? {
        guard let h = heartRate, h > 0, seconds > 0 else { return nil }
        return usePower ? power.map { $0 / h } : meters / seconds * 60 / h
    }
}

/// This time against the others on the same route.
public struct RouteComparison: Codable, Equatable, Sendable {
    /// Oldest first, this one included.
    public var attempts: [RouteAttempt]
    /// Place by time, 1 = fastest.
    public var rank: Int
    public var fastestSeconds: Double
    /// The attempt before this one; nil for a route's first time.
    public var previous: RouteAttempt?
    /// Seconds against the previous attempt, negative = faster.
    public var secondsToPrevious: Double?
    /// Beats per minute against the previous attempt.
    public var heartRateToPrevious: Double?
    /// Pace or power per heartbeat against the mean of the earlier attempts, percent. Positive = more for the same
    /// effort. Heat, wind and sleep move it by several percent from day to day, so it is told only from three earlier
    /// attempts (assumption).
    public var perBeatChange: Double?

    /// nil when no other attempt is given.
    public init?(_ this: RouteAttempt, others: [RouteAttempt]) {
        let others = others.filter { $0.startTs != this.startTs && $0.seconds > 0 }
        guard !others.isEmpty, this.seconds > 0 else { return nil }
        attempts = (others + [this]).sorted { $0.startTs < $1.startTs }
        rank = 1 + others.filter { $0.seconds < this.seconds }.count
        fastestSeconds = attempts.map(\.seconds).min() ?? this.seconds
        let earlier = others.filter { $0.startTs < this.startTs }.sorted { $0.startTs < $1.startTs }
        previous = earlier.last
        secondsToPrevious = previous.map { this.seconds - $0.seconds }
        heartRateToPrevious = previous?.heartRate.flatMap { h in this.heartRate.map { $0 - h } }
        let usePower = this.power != nil && earlier.filter { $0.power != nil }.count >= 3
        let past = earlier.compactMap { $0.perBeat(power: usePower) }
        perBeatChange = this.perBeat(power: usePower).flatMap { now in
            guard past.count >= 3 else { return nil }
            return (now / (past.reduce(0, +) / Double(past.count)) - 1) * 100
        }
    }
}
