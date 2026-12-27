import Foundation

/// Strength training beside running, cycling or triathlon, by the phase of the season (plan S2.6, decision G14).
///
/// What the numbers rest on, checked against the papers' abstracts:
/// - Two to three strength sessions a week, mixing kinds, are likely to help middle- and long-distance runners
///   (Blagrove et al. 2018, doi 10.1007/s40279-017-0835-7).
/// - High loads, and several kinds of strength work combined, improved running performance; submaximal loads and jumps
///   alone did not show it (Llanos-Lagos et al. 2024, doi 10.1007/s40279-024-02018-z). For running economy, heavy work
///   did more than jumps, near-maximal loads and ten to fourteen weeks more than less (Eihara et al. 2022,
///   doi 10.1186/s40798-022-00511-1).
/// - Cyclists: heavy strength work has the clearest case (Rønnestad and Mujika 2014, doi 10.1111/sms.12104). Twice a
///   week for twelve weeks, then once a week, kept the strength through thirteen weeks of races (Rønnestad et al.
///   2010, doi 10.1007/s00421-010-1622-4; twelve cyclists).
/// - Forty weeks of it made competitive runners stronger and more economical without making them heavier (Beattie et
///   al. 2017, doi 10.1519/JSC.0000000000001464).
///
/// Assumptions of this app, not findings: which exercises stand in, the sets, the reserve kept, the lighter weights of
/// the first weeks, the single light session in the taper and its distance from the race, and the mobility list,
/// which is there for comfort and is not claimed to prevent injuries.
///
/// Analysis migration required: no. A template that makes ordinary routines.
public enum EnduranceStrength {
    public enum Sport: String, Codable, CaseIterable, Sendable { case running, cycling, triathlon }

    public enum Phase: String, Codable, CaseIterable, Sendable {
        /// Between seasons, and the first weeks for anyone new to it: learning the movements.
        case transition
        case base
        case build
        /// The last block before the race, where the endurance sessions come first.
        case specific
        case taper
        case raceWeek = "race_week"
    }

    public enum Gear: String, Codable, CaseIterable, Sendable { case gym, dumbbells, none }

    public struct Prescription: Codable, Equatable, Sendable {
        /// Strength sessions a week, zero in the race week.
        public let sessionsPerWeek: Int
        public let sets: Int
        public let repsMin: Int
        public let repsMax: Int
        /// Repetitions kept in reserve.
        public let reserve: Double
        public let restSeconds: Int
        /// Sets of short jumps before the lifts, for runners; zero leaves them out.
        public let jumpSets: Int
        /// Days between the last strength session and the race.
        public let daysBeforeRace: Int
    }

    public static func prescription(_ sport: Sport, phase: Phase) -> Prescription {
        func make(_ perWeek: Int, _ sets: Int, _ reps: ClosedRange<Int>, _ reserve: Double, _ rest: Int, _ jumps: Int)
            -> Prescription {
            Prescription(sessionsPerWeek: perWeek, sets: sets, repsMin: reps.lowerBound, repsMax: reps.upperBound,
                         reserve: reserve, restSeconds: rest, jumpSets: sport == .cycling ? 0 : jumps, daysBeforeRace: 7)
        }
        switch phase {
        case .transition: return make(2, 3, 8...10, 3, 120, 0)
        case .base: return make(2, 3, 5...8, 2, 150, 2)
        case .build: return make(2, 3, 3...6, 2, 180, 3)
        case .specific: return make(1, 3, 3...5, 2, 180, 2)
        case .taper: return make(1, 2, 3...5, 4, 180, 1)
        case .raceWeek: return make(0, 0, 3...5, 4, 180, 0)
        }
    }

    /// The phase for a race `days` away, when the plan names none: a week, two weeks before that, six before those,
    /// then the build. Without a race it is the base.
    public static func phase(daysToRace days: Int?) -> Phase {
        guard let days, days >= 0 else { return .base }
        switch days {
        case ...7: return .raceWeek
        case ...21: return .taper
        case ...63: return .specific
        case ...133: return .build
        default: return .base
        }
    }

    /// One place in a session: the exercise per gear, by catalogue id.
    private struct Place {
        let gym: String, dumbbells: String, none: String
        /// Time held instead of repetitions.
        var seconds: Int?
        /// Light work around the lifts: fixed sets and repetitions in every phase.
        var isSmall = false
        func id(_ gear: Gear) -> String { gear == .gym ? gym : gear == .dumbbells ? dumbbells : none }
    }

    private static let squat = Place(gym: "exdb:0043", dumbbells: "exdb:1760", none: "exdb:1476")
    private static let splitSquat = Place(gym: "exdb:0410", dumbbells: "exdb:0410", none: "exdb:2368")
    private static let hinge = Place(gym: "exdb:0085", dumbbells: "exdb:1459", none: "exdb:3561")
    private static let singleHinge = Place(gym: "exdb:1757", dumbbells: "exdb:1757", none: "exdb:3645", seconds: nil)
    private static let calf = Place(gym: "exdb:1372", dumbbells: "exdb:0409", none: "exdb:1387")
    private static let press = Place(gym: "exdb:0739", dumbbells: "exdb:0413", none: "exdb:1476")
    private static let pull = Place(gym: "exdb:2330", dumbbells: "exdb:0293", none: "exdb:3168")
    private static let trunk = Place(gym: "exdb:0276", dumbbells: "exdb:0276", none: "exdb:0276", isSmall: true)
    private static let hipSide = Place(gym: "exdb:0710", dumbbells: "exdb:0710", none: "exdb:0710", isSmall: true)
    private static let sidePlank = Place(gym: "exdb:1775", dumbbells: "exdb:1775", none: "exdb:1775", seconds: 25, isSmall: true)
    private static let jumps = "exdb:0514"

    /// Two different sessions, so a week with two does not repeat one.
    private static func places(_ sport: Sport) -> [[Place]] {
        switch sport {
        case .running: return [[squat, hinge, calf, trunk], [splitSquat, singleHinge, calf, hipSide, sidePlank]]
        case .cycling: return [[squat, hinge, calf, trunk], [press, singleHinge, pull, sidePlank]]
        case .triathlon: return [[squat, hinge, calf, trunk], [splitSquat, pull, calf, hipSide, sidePlank]]
        }
    }

    /// Mobility after an easy session or on a day off: holds of 30 seconds, both sides where there are two.
    public static func mobility(_ sport: Sport) -> [String] {
        let shared = ["exdb:1604", "exdb:2567", "exdb:0613"]
        switch sport {
        case .running: return shared + ["exdb:1407", "exdb:1548"]
        case .cycling: return shared + ["exdb:1405", "exdb:1424"]
        case .triathlon: return shared + ["exdb:1407", "exdb:1405"]
        }
    }

    /// Every catalogue id the template can use, so a test can hold it against the shipped catalogue.
    static var allIds: Set<String> {
        Set(Sport.allCases.flatMap { sport in
            places(sport).flatMap { $0.flatMap { [$0.gym, $0.dumbbells, $0.none] } } + mobility(sport)
        } + [jumps])
    }

    /// The week's strength sessions as ordinary routines: `titles` name them in the app's language, first and second.
    /// Lifts carry double progression with the equipment's own step; the jumps and small exercises carry none.
    public static func routines(_ sport: Sport, phase: Phase, gear: Gear, library: [String: TrainingExercise],
                                titles: [String], programId: UUID? = nil, now: Int) -> [TrainingRoutine] {
        let p = prescription(sport, phase: phase)
        return places(sport).prefix(p.sessionsPerWeek).enumerated().map { index, places in
            var lines: [RoutineExercise] = []
            if index == 0, p.jumpSets > 0, library[jumps] != nil {
                lines.append(RoutineExercise(exerciseId: jumps, sets: (0..<p.jumpSets).map { _ in
                    RoutineSetPlan(repsMin: 5, repsMax: 5)
                }, restSeconds: 90, progression: ProgressionConfiguration(policy: .off)))
            }
            for place in places {
                guard let exercise = library[place.id(gear)] else { continue }
                lines.append(line(place, exercise: exercise, p: p, phase: phase))
            }
            return TrainingRoutine(title: titles.indices.contains(index) ? titles[index] : "", exercises: lines,
                                   programId: programId, createdAt: now, updatedAt: now)
        }
    }

    public static func mobilityRoutine(_ sport: Sport, library: [String: TrainingExercise], title: String,
                                       programId: UUID? = nil, now: Int) -> TrainingRoutine {
        TrainingRoutine(title: title, exercises: mobility(sport).filter { library[$0] != nil }.map { id in
            RoutineExercise(exerciseId: id, sets: [RoutineSetPlan(targetDurationS: 30), RoutineSetPlan(targetDurationS: 30)],
                            restSeconds: 15, progression: ProgressionConfiguration(policy: .off))
        }, excludeFromProgression: true, programId: programId, createdAt: now, updatedAt: now)
    }

    private static func line(_ place: Place, exercise: TrainingExercise, p: Prescription, phase: Phase) -> RoutineExercise {
        let timed = !exercise.mode.recordsRepetitions
        if place.isSmall || timed {
            let sets = phase == .taper ? 1 : 2
            return RoutineExercise(exerciseId: exercise.id, sets: (0..<sets).map { _ in
                timed ? RoutineSetPlan(targetDurationS: place.seconds ?? 25) : RoutineSetPlan(repsMin: 8, repsMax: 12)
            }, restSeconds: 60, progression: ProgressionConfiguration(policy: .off))
        }
        // Without added weight three repetitions are no heavy set: bodyweight work keeps the higher range.
        let loaded = exercise.mode == .weightReps || exercise.mode == .weightedBodyweight
        let reps = loaded ? (p.repsMin, p.repsMax) : (8, 15)
        // A taper keeps, it does not build.
        let builds = phase != .taper
        return RoutineExercise(exerciseId: exercise.id, sets: (0..<p.sets).map { _ in
            RoutineSetPlan(repsMin: reps.0, repsMax: reps.1, targetRIR: p.reserve)
        }, restSeconds: loaded ? p.restSeconds : 90,
           progression: ProgressionConfiguration(policy: builds ? .doubleProgression : .off, repsMin: reps.0,
                                                 repsMax: reps.1, equipmentStep: true))
    }
}
