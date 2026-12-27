import Foundation

/// A route's heights prepared for the profile, the grade and the grade-adjusted pace.
///
/// Heights come from the barometer when the points carry one (smooth to decimetres), lifted to sea level by
/// the median offset to Apple's absolute altitude where both are known; a route imported from Apple Health
/// carries Apple's altitude only and uses it as it is. Points without a usable height are left out, and
/// distance runs along the route within a segment only, so a gap never reads as a climb or a straight line.
public struct RouteElevationSeries: Equatable, Sendable {
    /// One stored point of a route. `baroM` is a barometric height, comparable within one `segment` only;
    /// `altitudeM` a height above sea level.
    public struct Sample: Equatable, Sendable {
        public let lat: Double, lon: Double
        /// Seconds of the workout, pauses and gaps excluded.
        public let activeSeconds: Double
        public let segment: Int
        public let altitudeM: Double?, baroM: Double?

        public init(lat: Double, lon: Double, activeSeconds: Double, segment: Int, altitudeM: Double?, baroM: Double?) {
            self.lat = lat; self.lon = lon; self.activeSeconds = activeSeconds; self.segment = segment
            self.altitudeM = altitudeM; self.baroM = baroM
        }
    }

    /// Distance, active seconds and the height the grade is read from, one per kept point.
    public let track: [ElevationTrackPoint]
    /// The height to draw for each point of `track`.
    public let heights: [Double]
    /// gpx.studio's grade at each point, per segment.
    public let grades: [Double?]
    /// True when `heights` are above sea level; false when only relative to the start.
    public let isAbsolute: Bool

    public var totalDistanceM: Double { track.last?.distanceM ?? 0 }

    public static func make(samples: [Sample]) -> RouteElevationSeries? {
        let usesBarometer = samples.contains { $0.baroM != nil }
        let kept = samples.filter {
            let height = usesBarometer ? $0.baroM : $0.altitudeM
            return height?.isFinite == true && $0.lat.isFinite && $0.lon.isFinite
        }
        guard kept.count >= 2 else { return nil }
        var track: [ElevationTrackPoint] = []
        var distance = 0.0
        for (index, point) in kept.enumerated() {
            if index > 0, point.segment == kept[index - 1].segment {
                distance += WorkoutRecordingTimeline.haversine(kept[index - 1].lat, kept[index - 1].lon, point.lat, point.lon)
            }
            let height = (usesBarometer ? point.baroM : point.altitudeM) ?? 0
            track.append(ElevationTrackPoint(distanceM: distance, seconds: point.activeSeconds,
                                             elevationM: height, segment: point.segment))
        }
        var heights = track.map { $0.elevationM ?? 0 }
        var absolute = !usesBarometer
        if usesBarometer {
            let offsets = kept.compactMap { point -> Double? in
                guard let a = point.altitudeM, let b = point.baroM, a.isFinite else { return nil }
                return a - b
            }.sorted()
            if !offsets.isEmpty {
                let median = offsets[offsets.count / 2]
                heights = heights.map { $0 + median }
                absolute = true
            } else if let first = heights.first {
                heights = heights.map { $0 - first }
            }
        }
        return RouteElevationSeries(track: track, heights: heights, grades: GradeAdjustedPace.grades(track),
                                      isAbsolute: absolute)
    }

    /// At most `maxPoints` evenly spaced samples for drawing: distance, height and grade.
    public func drawable(maxPoints: Int = 240) -> [(distanceM: Double, heightM: Double, grade: Double)] {
        guard !track.isEmpty else { return [] }
        let step = max(1, Int((Double(track.count) / Double(max(2, maxPoints))).rounded(.up)))
        var indices = Array(stride(from: 0, to: track.count, by: step))
        if indices.last != track.count - 1 { indices.append(track.count - 1) }
        return indices.map { (track[$0].distanceM, heights[$0], grades[$0] ?? 0) }
    }

    /// The grade over the last stretch: gpx.studio's window at the newest point.
    public var currentGrade: Double? { grades.last ?? nil }

    /// Grade-adjusted pace between two active times, for walking or running only.
    public func gradeAdjustedPace(gait: ExerciseVO2max.Gait, from: Double, to: Double) -> Double? {
        GradeAdjustedPace.paceSecPerKm(track, grades: grades, gait: gait, from: from, to: to)
    }

    /// Grade-adjusted pace over the whole route: each segment's moving time over its flat-equivalent
    /// distance, so the time spent in a measurement gap is not charged to any metre.
    public func wholeGradeAdjustedPace(gait: ExerciseVO2max.Gait) -> Double? {
        var seconds = 0.0, meters = 0.0
        var start = 0
        while start < track.count {
            var end = start
            while end + 1 < track.count, track[end + 1].segment == track[start].segment { end += 1 }
            let from = track[start].seconds, to = track[end].seconds
            if to > from, let flat = GradeAdjustedPace.flatEquivalentMeters(track, grades: grades, gait: gait,
                                                                            from: from, to: to) {
                seconds += to - from
                meters += flat
            }
            start = end + 1
        }
        return meters > 0 ? seconds / meters * 1000 : nil
    }

    /// The Minetti curve a sport is adjusted with: running for runs, walking for walks and hikes; nil for
    /// any other sport, which shows no grade-adjusted pace.
    public static func gait(forSport sport: String) -> ExerciseVO2max.Gait? {
        switch sport {
        case "Running", "Treadmill run", "Trail running": return .running
        case "Walking", "Hiking", "Treadmill walk", "Nordic walking", "Rucking": return .walking
        default: return nil
        }
    }
}
