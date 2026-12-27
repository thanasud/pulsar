import Foundation

// WorkoutRecordingTimeline+Route.swift — the same distance splits the iPhone records live, rebuilt from a route the
// phone stored point by point (Android keeps each GPS workout's points with their times). The points are fed through
// `recordDistance` exactly as live fixes are, so a split boundary is interpolated only inside one measured leg.
// A gap longer than `gapSeconds` between two points is unknown movement: the next point starts a new segment, the
// section it falls in is marked as a measurement gap, and the gap's time does not count as active time (a stored
// route holds no pause marks, and a pause is the usual reason for a gap).
//
// Analysis migration required: no. Worked out when a workout is opened, nothing stored.

extension WorkoutRecordingTimeline {
    public static let routeGapSeconds = 30.0

    /// One stored point of a route: when, where and, with a barometer, how high.
    public struct RouteFix: Equatable, Sendable {
        public let seconds: Double, lat: Double, lon: Double
        public let heightM: Double?

        public init(seconds: Double, lat: Double, lon: Double, heightM: Double? = nil) {
            self.seconds = seconds; self.lat = lat; self.lon = lon; self.heightM = heightM
        }
    }

    public static func fromRoute(points: [(seconds: Double, lat: Double, lon: Double)],
                                 heartRate: [(seconds: Double, bpm: Int)] = [], splitLengthM: Double,
                                 gapSeconds: Double = routeGapSeconds) -> (timeline: WorkoutRecordingTimeline, activeSeconds: Double) {
        let built = fromRoute(fixes: points.map { RouteFix(seconds: $0.seconds, lat: $0.lat, lon: $0.lon) },
                              heartRate: heartRate, splitLengthM: splitLengthM, gapSeconds: gapSeconds)
        return (built.timeline, built.activeSeconds)
    }

    /// `heights` are the same points for the profile (`RouteElevationSeries`), empty when none carries a height.
    public static func fromRoute(fixes: [RouteFix], heartRate: [(seconds: Double, bpm: Int)] = [], splitLengthM: Double,
                                 gapSeconds: Double = routeGapSeconds)
        -> (timeline: WorkoutRecordingTimeline, activeSeconds: Double, heights: [RouteElevationSeries.Sample]) {
        var timeline = WorkoutRecordingTimeline(splitLengthM: splitLengthM)
        let sorted = levelled(fixes.filter { $0.seconds.isFinite && $0.lat.isFinite && $0.lon.isFinite }
            .sorted { $0.seconds < $1.seconds })
        guard let first = sorted.first else { return (timeline, 0, []) }
        var meters = 0.0, segment = 0, skipped = 0.0
        var previous = first
        // Active seconds at a raw time: the time since the start, less the gaps counted out so far.
        var gapsBefore: [(at: Double, length: Double)] = []
        var climb = BarometricElevationCounter()
        var heights: [RouteElevationSeries.Sample] = []
        func measure(_ p: RouteFix) {
            guard let height = p.heightM, height.isFinite else { return }
            let step = climb.add(pressureHPa: BarometricElevationCounter.pressureHPa(altitudeM: height))
            timeline.recordElevation(gainM: step.gainM, lossM: step.lossM)
            heights.append(.init(lat: p.lat, lon: p.lon, activeSeconds: p.seconds - first.seconds - skipped,
                                 segment: segment, altitudeM: nil, baroM: height))
        }
        timeline.recordDistance(0, at: 0, segment: 0)
        measure(first)
        for p in sorted.dropFirst() {
            let dt = p.seconds - previous.seconds
            guard dt > 0 else { continue }
            if dt > gapSeconds {
                segment += 1
                skipped += dt
                gapsBefore.append((at: p.seconds, length: dt))
                // A lift taken during a pause is not a climb.
                climb.restartBaseline()
            } else {
                meters += haversine(previous.lat, previous.lon, p.lat, p.lon)
            }
            measure(p)
            timeline.recordDistance(meters, at: p.seconds - first.seconds - skipped, segment: segment)
            previous = p
        }
        for h in heartRate.sorted(by: { $0.seconds < $1.seconds }) where h.seconds >= first.seconds && h.seconds <= previous.seconds {
            let removed = gapsBefore.filter { $0.at <= h.seconds }.map(\.length).reduce(0, +)
            timeline.recordHeartRate(h.bpm, at: max(0, h.seconds - first.seconds - removed))
        }
        return (timeline, previous.seconds - first.seconds - skipped, heights)
    }

    /// A phone that learned its height above sea level in the middle of a route stored a step there of up to a few
    /// hundred metres. Nobody climbs `stepMetersPerSecond`, so such a step is taken out of the heights after it.
    static func levelled(_ fixes: [RouteFix]) -> [RouteFix] {
        var shift = 0.0
        var last: (seconds: Double, height: Double)?
        return fixes.map { p in
            guard let height = p.heightM, height.isFinite else { return p }
            if let last {
                let change = height - last.height
                let dt = p.seconds - last.seconds
                let climbable = max(dt, 1) * stepMetersPerSecond
                let possible = dt > routeGapSeconds ? climbable : min(climbable, stepMeters)
                if abs(change) > 10, abs(change) > possible { shift += change }
            }
            last = (p.seconds, height)
            return RouteFix(seconds: p.seconds, lat: p.lat, lon: p.lon, heightM: height - shift)
        }
    }

    static let stepMetersPerSecond = 8.0
    /// Between two fixes closer than a pause, more than this is a step however long they lie apart.
    static let stepMeters = 60.0

    static func haversine(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0, rad = Double.pi / 180
        let dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, a.squareRoot()))
    }
}
