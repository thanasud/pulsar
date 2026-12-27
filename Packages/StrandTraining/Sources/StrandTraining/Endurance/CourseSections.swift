import Foundation

// MARK: - Climbs, descents and sections of a course (S1.4, science.md topic 15)
//
// A climb is a stretch that keeps gaining more height than a gentle reference slope would. Walking along the course the
// search adds "height gained minus reference slope times distance": the sum rises on a climb, falls slowly on the flat
// and fast on a descent. A climb runs from where the sum last started to rise to its highest value, and ends once the
// sum has fallen by a fixed amount. One rule therefore trims the flat run-in, bridges a short dip and separates two
// climbs with a long flat between them. The rule is NOOP's own (assumption); what counts as a cycling climb and its
// category is the convention Strava and Garmin publish.
//
// Analysis migration required: no

/// Which sport reads the course. Cycling and running look for different climbs.
public enum CourseSport: String, Codable, CaseIterable, Sendable { case cycling, running, trail }

/// How demanding a climb or a slope is.
public enum ClimbGrade: String, Codable, CaseIterable, Sendable {
    // Cycling: length times gradient.
    case uncategorised, category4, category3, category2, category1, beyondCategory
    // Running: mean gradient alone.
    case gentle, moderate, steep, verySteep

    /// Cycling category from length (m) times gradient (%): above 8000 category 4, 16000 category 3, 32000 category 2,
    /// 64000 category 1, 80000 beyond category. Strava ("Climb Categorization") and Garmin publish these thresholds;
    /// a convention of the platforms, not the race organisers' rule.
    public static func cycling(lengthM: Double, gradient: Double) -> ClimbGrade {
        switch lengthM * gradient * 100 {
        case let s where s > 80_000: return .beyondCategory
        case let s where s > 64_000: return .category1
        case let s where s > 32_000: return .category2
        case let s where s > 16_000: return .category3
        case let s where s > 8_000: return .category4
        default: return .uncategorised
        }
    }

    /// Running, by mean gradient: below 5, 10 and 15 percent (assumption). From about 15 percent most runners walk.
    public static func running(gradient: Double) -> ClimbGrade {
        switch abs(gradient) {
        case ..<0.05: return .gentle
        case ..<0.10: return .moderate
        case ..<0.15: return .steep
        default: return .verySteep
        }
    }
}

public struct CourseClimb: Codable, Equatable, Hashable, Sendable {
    public var startM: Double
    public var endM: Double
    public var gainM: Double
    /// Mean gradient, a fraction.
    public var gradient: Double
    /// The steepest smoothed gradient on it.
    public var steepest: Double
    public var topElevationM: Double
    public var grade: ClimbGrade

    public var lengthM: Double { endM - startM }
}

/// How hard the ground is to run on, set by the runner per stretch. There is no value for "unknown": a stretch nobody
/// rated carries no surcharge (owner decision G11).
public enum TerrainDifficulty: String, Codable, CaseIterable, Sendable {
    case easy, uneven, technical, veryTechnical

    /// Extra time on this ground (assumption). The order of size follows the hiking-scale surcharges of
    /// ai-running-coach (MIT: 0.06, 0.15 and 0.30 for its second to fourth step), which are that project's own
    /// assumptions too; no study was found that gives a number per terrain class.
    public var timeSurcharge: Double {
        switch self { case .easy: return 0; case .uneven: return 0.06; case .technical: return 0.15
        case .veryTechnical: return 0.30 }
    }
}

/// A stretch the runner rated. Kept by distance, so it survives a new division into sections.
public struct TerrainMark: Codable, Equatable, Hashable, Sendable {
    public var startM: Double
    public var endM: Double
    public var difficulty: TerrainDifficulty

    public init(startM: Double, endM: Double, difficulty: TerrainDifficulty) {
        self.startM = min(startM, endM); self.endM = max(startM, endM); self.difficulty = difficulty
    }
}

public struct CourseSection: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case climb, descent, rolling }

    public var id: Int
    public var kind: Kind
    public var startM: Double
    public var endM: Double
    public var ascentM: Double
    public var descentM: Double
    /// Net gradient, a fraction.
    public var gradient: Double
    /// Set on a climb.
    public var grade: ClimbGrade?
    /// The hardest ground the runner marked on it, nil when nothing was marked.
    public var terrain: TerrainDifficulty?

    public var lengthM: Double { endM - startM }
}

public enum CourseSections {

    /// Search settings per sport (assumptions). The cycling qualification, at least 500 m, 3 percent and length (m)
    /// times gradient (%) above 3500, is navigo's (MIT); running takes shorter hills because 200 m at 5 percent
    /// already changes a runner's pace.
    struct Search {
        var referenceSlope: Double
        /// How far the running sum may fall before the climb is over, metres of height.
        var release: Double
        var minimumLengthM: Double
        var minimumGradient: Double
        var minimumGainM: Double

        static func of(_ sport: CourseSport) -> Search {
            switch sport {
            case .cycling: return Search(referenceSlope: 0.02, release: 10, minimumLengthM: 500, minimumGradient: 0.03,
                                         minimumGainM: 15)
            case .running, .trail: return Search(referenceSlope: 0.02, release: 5, minimumLengthM: 200,
                                                 minimumGradient: 0.03, minimumGainM: 10)
            }
        }
    }

    /// navigo's qualification (MIT): at least 0.5 km, at least 3 percent, and km times percent above 3.5.
    static func qualifiesForCycling(lengthM: Double, gradient: Double) -> Bool {
        lengthM >= 500 && gradient >= 0.03 && lengthM / 1000 * gradient * 100 > 3.5
    }

    /// The climbs of a course in order. Empty without elevation.
    public static func climbs(_ route: CourseRoute, sport: CourseSport) -> [CourseClimb] {
        guard route.hasElevation else { return [] }
        return stretches(route, sign: 1, search: .of(sport)).compactMap { a, b in
            let s = route.samples
            let length = s[b].distanceM - s[a].distanceM, gain = s[b].elevationM - s[a].elevationM
            guard length > 0 else { return nil }
            let g = gain / length
            if sport == .cycling, !qualifiesForCycling(lengthM: length, gradient: g) { return nil }
            return CourseClimb(startM: s[a].distanceM, endM: s[b].distanceM, gainM: gain, gradient: g,
                               steepest: s[a...b].map(\.gradient).max() ?? g, topElevationM: s[b].elevationM,
                               grade: sport == .cycling ? .cycling(lengthM: length, gradient: g)
                                                        : .running(gradient: g))
        }
    }

    /// Sample ranges that keep rising (sign 1) or falling (sign -1).
    private static func stretches(_ route: CourseRoute, sign: Double, search: Search) -> [(Int, Int)] {
        let s = route.samples
        var out: [(Int, Int)] = []
        var i = 0
        while i < s.count - 1 {
            // From here: the running sum, restarted whenever it is not above zero.
            var start = i, best = i, sum = 0.0, top = 0.0
            var j = i + 1
            while j < s.count {
                sum += sign * (s[j].elevationM - s[j - 1].elevationM)
                    - search.referenceSlope * (s[j].distanceM - s[j - 1].distanceM)
                if sum <= 0, top < search.release { sum = 0; top = 0; start = j; best = j }
                if sum > top { top = sum; best = j }
                if top - sum >= search.release { break }
                j += 1
            }
            if best > start {
                let length = s[best].distanceM - s[start].distanceM
                let gain = sign * (s[best].elevationM - s[start].elevationM)
                if length >= search.minimumLengthM, gain >= search.minimumGainM,
                   gain / length >= search.minimumGradient { out.append((start, best)) }
            }
            if best == start, j == s.count { break }   // nothing rose up to the finish
            i = max(best, i + 1)
        }
        return out
    }

    /// Longest rolling section before it is divided (assumption): a pacing card needs a line now and then.
    static func longestRolling(_ sport: CourseSport) -> Double { sport == .cycling ? 15_000 : 5_000 }
    /// A leftover shorter than this joins its neighbour.
    static let shortestRollingM = 200.0

    /// The whole course as climbs, descents and what lies between, without gaps. A course without elevation comes back
    /// as rolling sections with no height.
    public static func sections(_ route: CourseRoute, sport: CourseSport, terrain: [TerrainMark] = []) -> [CourseSection] {
        let s = route.samples
        var marks: [(Int, Int, CourseSection.Kind)] = []
        if route.hasElevation {
            for c in climbs(route, sport: sport) {
                marks.append((route.sampleIndex(at: c.startM), route.sampleIndex(at: c.endM), .climb))
            }
            for (a, b) in stretches(route, sign: -1, search: .of(sport)) { marks.append((a, b, .descent)) }
            marks.sort { $0.0 < $1.0 }
        }
        // Fill between; climbs and descents can touch but, by construction of the search, a small overlap is cut.
        var parts: [(Int, Int, CourseSection.Kind)] = []
        var at = 0
        for m in marks {
            let a = max(m.0, at)
            guard m.1 > a else { continue }
            if a > at {
                if s[a].distanceM - s[at].distanceM < shortestRollingM {
                    parts.append((at, m.1, m.2)); at = m.1; continue
                }
                parts.append((at, a, .rolling))
            }
            parts.append((a, m.1, m.2)); at = m.1
        }
        if at < s.count - 1 {
            if !parts.isEmpty, s[s.count - 1].distanceM - s[at].distanceM < shortestRollingM {
                parts[parts.count - 1].1 = s.count - 1
            } else { parts.append((at, s.count - 1, .rolling)) }
        }
        let limit = longestRolling(sport)
        var out: [CourseSection] = []
        for (a, b, kind) in parts {
            let length = s[b].distanceM - s[a].distanceM
            let pieces = kind == .rolling ? min(b - a, max(1, Int((length / limit).rounded(.up)))) : 1
            for p in 0..<pieces {
                let x = a + (b - a) * p / pieces, y = a + (b - a) * (p + 1) / pieces
                guard y > x else { continue }
                let (up, down) = CourseRoute.climbTotals(s[x...y].map(\.elevationM))
                let len = s[y].distanceM - s[x].distanceM
                let g = len > 0 ? (s[y].elevationM - s[x].elevationM) / len : 0
                let grade: ClimbGrade? = kind != .climb ? nil
                    : (sport == .cycling ? .cycling(lengthM: len, gradient: g) : .running(gradient: g))
                out.append(CourseSection(id: out.count, kind: kind, startM: s[x].distanceM, endM: s[y].distanceM,
                                         ascentM: up, descentM: down, gradient: g, grade: grade,
                                         terrain: hardest(terrain, from: s[x].distanceM, to: s[y].distanceM)))
            }
        }
        return out
    }

    /// The surcharge at one place: the hardest mark covering it, 0 where nobody marked anything.
    public static func terrainSurcharge(_ marks: [TerrainMark], at distanceM: Double) -> Double {
        marks.filter { $0.startM <= distanceM && distanceM < $0.endM }.map(\.difficulty.timeSurcharge).max() ?? 0
    }

    private static func hardest(_ marks: [TerrainMark], from: Double, to: Double) -> TerrainDifficulty? {
        marks.filter { $0.startM < to && $0.endM > from }.map(\.difficulty)
            .max { $0.timeSurcharge < $1.timeSurcharge }
    }
}
