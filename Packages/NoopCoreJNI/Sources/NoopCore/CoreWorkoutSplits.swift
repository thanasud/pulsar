import Foundation
import StrandAnalytics
import StrandCore

/// `workout.splits`: a stored GPS workout's distance splits and its height profile for Android's pages, rebuilt in the
/// core from the route points (`WorkoutRecordingTimeline.fromRoute`), the same sections and words as the iPhone's
/// `WorkoutRecordingSectionsView` and `WorkoutElevationCard`. Every kilometre (or mile) with its time, its pace (its
/// speed for a ride), its climb and its average heart rate; a section with a gap in the route says so instead of a pace.
enum CoreWorkoutSplits {
    struct Row: Encodable {
        var index: Int, distance: String, time: String, pace: String?, bpm: String?, note: String?
        /// The pace this section's effort equals on level ground, for walks and runs on a phone with a barometer.
        var flat: String? = nil
        var climb: String? = nil
    }
    /// `points` are (share of the distance, height in metres, grade) for the drawing, in order, and `said` what a
    /// finger on each of them reads: its distance, height and grade.
    struct Elevation: Encodable {
        var climbed: String, descended: String, steepest: String?, steepestGrade: Double?, flat: String?
        var low: String, high: String, distance: String, points: [[Double]], said: [String]
    }
    struct Output: Encodable { var title: String, rows: [Row], elevation: Elevation? = nil }

    /// `heartRate` (seconds, bpm). `sport` decides between pace and speed.
    static func splits(fixes: [WorkoutRecordingTimeline.RouteFix], heartRate: [(seconds: Double, bpm: Int)],
                       sport: String = "", imperial: Bool) -> Output {
        let length = imperial ? 1609.344 : 1000
        let units: UnitSystem = imperial ? .imperial : .metric
        let name = WorkoutCatalog.sport(named: sport)?.name ?? sport
        let gait = RouteElevationSeries.gait(forSport: name)
        let built = WorkoutRecordingTimeline.fromRoute(fixes: fixes, heartRate: heartRate, splitLengthM: length)
        let series = RouteElevationSeries.make(samples: built.heights)
        let rows = built.timeline.sections(at: built.activeSeconds).map { s -> Row in
            let distance = (s.distanceM ?? 0) / length
            let d = distance.formatted(.number.precision(.fractionLength(0...2))) + (imperial ? " mi" : " km")
            let motion = s.speedMps.flatMap { speed -> String? in
                WorkoutCatalog.usesSpeedReadout(for: name)
                    ? UnitFormatter.speedFromKilometersPerHour(speed * 3.6, system: units)
                    : RunTimesText.time(length / speed) + (imperial ? " /mi" : " /km")
            }
            let flat = gait.flatMap { series?.gradeAdjustedPace(gait: $0, from: s.startSeconds, to: s.endSeconds) }
            return Row(index: s.index, distance: d, time: RunTimesText.time(s.duration),
                       pace: s.interrupted ? nil : motion, bpm: built.timeline.averageBpm(in: s).map(GuidedWorkoutText.bpm),
                       note: s.interrupted ? GuidedWorkoutText.measurementGap : (s.partial ? GuidedWorkoutText.lastSection : nil),
                       flat: s.interrupted ? nil : flat.map { UnitFormatter.paceFromSecPerKm($0, system: units) },
                       climb: s.ascentM.map { "↑ " + UnitFormatter.elevationFromMeters($0, system: units) })
        }
        return Output(title: GuidedWorkoutText.splitsTitle, rows: rows,
                      elevation: series.flatMap { elevation($0, timeline: built.timeline, gait: gait, units: units) })
    }

    private static func elevation(_ series: RouteElevationSeries, timeline: WorkoutRecordingTimeline,
                                  gait: ExerciseVO2max.Gait?, units: UnitSystem) -> Elevation? {
        guard let up = timeline.ascentM, let down = timeline.descentM, series.totalDistanceM > 0 else { return nil }
        let samples = series.drawable()
        let height = { UnitFormatter.elevationFromMeters($0, system: units) }
        let steepest = GradeAdjustedPace.extremes(series.grades)?.maxUp
        return Elevation(climbed: height(up), descended: height(down), steepest: steepest.map(UnitFormatter.gradePercent),
                         steepestGrade: steepest,
                         flat: gait.flatMap { series.wholeGradeAdjustedPace(gait: $0) }
                             .map { UnitFormatter.paceFromSecPerKm($0, system: units) },
                         low: height(samples.map(\.heightM).min() ?? 0), high: height(samples.map(\.heightM).max() ?? 0),
                         distance: UnitFormatter.distanceFromMeters(series.totalDistanceM, system: units),
                         points: samples.map { [$0.distanceM / series.totalDistanceM, $0.heightM, $0.grade] },
                         said: samples.map {
                             [UnitFormatter.distanceFromMeters($0.distanceM, system: units), height($0.heightM),
                              UnitFormatter.gradePercent($0.grade)].joined(separator: " · ")
                         })
    }

    /// `workout.personalBest`: a recorded route against the earlier routes of the same sport, as iOS compares a
    /// finished recording (`Repository.personalBest`). The note for the messages page when its best measured split
    /// beats every earlier comparable one; `kind` nil otherwise, and for the first qualifying recording.
    struct Best: Encodable {
        let kind: String?
        let id: String?
        let numbers: [String: Double]
    }

    static func personalBest(sport: String, startTs: Int, points: [(ms: Double, lat: Double, lon: Double)],
                             previous: [[(ms: Double, lat: Double, lon: Double)]], imperial: Bool) -> Best {
        let length = imperial ? 1609.344 : 1000
        func candidate(_ route: [(ms: Double, lat: Double, lon: Double)]) -> WorkoutPersonalBest.Candidate? {
            let built = WorkoutRecordingTimeline.fromRoute(points: route.map { (seconds: $0.ms / 1000, lat: $0.lat, lon: $0.lon) },
                                                           heartRate: [], splitLengthM: length)
            return WorkoutPersonalBest.candidate(timeline: built.timeline, sport: sport)
        }
        guard let current = candidate(points) else { return Best(kind: nil, id: nil, numbers: [:]) }
        // A malformed or gapped older route makes no comparison, never a false record.
        let best = previous.compactMap(candidate).filter { WorkoutPersonalBest.comparable(current, $0) }
            .min { $0.seconds < $1.seconds }
        guard let result = WorkoutPersonalBest.improvement(current: current, previous: best) else {
            return Best(kind: nil, id: nil, numbers: [:])
        }
        let m = AppMessageText.personalBestMessage(recordingStart: startTs, seconds: result.current.seconds,
                                                   previousSeconds: result.previous.seconds, meters: result.current.meters)
        return Best(kind: m.kind.rawValue, id: m.id, numbers: m.numbers)
    }
}
