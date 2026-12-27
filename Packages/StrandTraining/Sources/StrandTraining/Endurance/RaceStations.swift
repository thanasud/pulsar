import Foundation

// MARK: - Aid stations and time limits (S1.7, G11, science.md topic 19)
//
// Analysis migration required: no

public struct StationPlan: Codable, Equatable, Hashable, Sendable {
    /// How a time limit looks at the expected pace.
    public enum Limit: String, Codable, CaseIterable, Sendable {
        /// Reached with room even on a slow day.
        case safe
        /// Reached at the expected pace, but not on a slow day or with less than half an hour in hand.
        case tight
        /// Missed at the expected pace.
        case missed
    }

    public var station: AidStation
    public var arrival: TimeRange
    /// Seconds in hand at the expected pace, negative when late. nil without a time limit.
    public var spareS: Double?
    public var limit: Limit?
    public var dark: Bool?
}

public enum RaceStations {

    /// Room wanted before a time limit, 30 minutes (assumption, as in ai-running-coach).
    static let comfortS = 1_800.0

    /// The stations in order of distance. One beyond the course is left out. A time limit is met by arriving in time;
    /// where the organiser counts leaving, the wearer enters the limit minus the stop.
    public static func plan(_ course: CoursePlan, route: CourseRoute, setting: RaceSetting) -> [StationPlan] {
        setting.stations.filter { $0.distanceM.isFinite && $0.distanceM > 0 && $0.distanceM <= route.lengthM * 1.02 }
            .sorted { $0.distanceM < $1.distanceM }
            .map { st in
                let t = course.arrival(at: st.distanceM, on: route)
                let spare = st.cutoffS.map { $0 - t.valueS }
                let limit: StationPlan.Limit? = st.cutoffS.map { c in
                    c < t.valueS ? .missed : (c - t.valueS < comfortS || c < t.highS ? .tight : .safe)
                }
                return StationPlan(station: st, arrival: t, spareS: spare, limit: limit,
                                   dark: setting.isDark(seconds: t.valueS))
            }
    }
}
