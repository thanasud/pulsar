import Foundation

// MARK: - Training Studio: the engine's constants
//
// The one table of numbers the Studio engine plans, checks and simulates with. Every value names its source; the
// full reasoning, evidence grade and what the app must not claim are in docs/fork/training-studio/science.md
// ("Engine constants"). "NOOP" marks a choice informed by, but not stated in, the evidence. Parts of the engine read
// these values; none keeps a second copy.
//
// Analysis migration required: no. Planning defaults, not derived values.

public enum StudioConstants {

    // MARK: Strength and endurance in one week (science.md topic 1, 10)

    /// Hours between a strength session and an endurance session on one day, the least the scheduler ever leaves
    /// (hard). Schumann 2022 and Petré 2021 found the cost of sharing a session for power and for trained lifters;
    /// NOOP keeps the same three hours for everyone who has both on one day. Read by `PlanScheduler`.
    public static let concurrentMinGapHours = 3
    /// Preferred hours between them, taken when the day has the room (soft). Robineau 2016.
    public static let concurrentPreferredGapHours = 6
    /// Strength first on a shared day when a strength goal ranks above the endurance goal; with the endurance goal
    /// ranked higher its session comes first. Murlasits 2018; Eddens 2018. Read by `PlanScheduler.strengthFirst`.
    public static let strengthFirstWhenStrengthRanksHigher = true
    /// No heavy lower-body session in the hours before a key endurance session (hard; Q73, `HybridWeek`). Thomas 2018.
    public static let heavyLegsBeforeKeyRunHours = 48
    /// The most a session lasts on the day before the main race. NOOP assumption, as the race page's "loosen up".
    public static let looseningUpMinutes = 20
    /// Heavy lower-body work taken to failure wants this long before the next hard leg or run session (soft: planned
    /// when the week allows, 48 h stays the hard limit; owner, 2026-12-10).
    /// Morán-Navarro 2017; Thomas 2018.
    public static let heavyLegsToFailureClearHours = 72
    /// A hard run before a heavy leg session (soft). NOOP, from topics 1 and 10.
    public static let hardRunBeforeHeavyLegsHours = 24

    // MARK: Endurance intensity and growth (topics 2, 3, 4)

    /// Share of endurance minutes kept easy (soft; decided 0.80 in Q37). Seiler 2010; Rosenblat 2025.
    public static let easyShareFloor = 0.80
    /// Below three hours of endurance a week the floor is 0.70: at low volume recreational athletes did as well or
    /// better with more moderate work (Festa 2019; Rosenblat 2025, extrapolated by NOOP). Owner, 2026-12-10.
    public static let easyShareFloorLowVolume = 0.70
    public static let lowVolumeWeeklyMinutes = 180
    /// The easy-share floor for a week with this many endurance minutes. Read this, not `easyShareFloor` directly.
    public static func easyShareFloor(weeklyEnduranceMinutes: Int) -> Double {
        weeklyEnduranceMinutes < lowVolumeWeeklyMinutes ? easyShareFloorLowVolume : easyShareFloor
    }
    /// The easy ceiling as a share of critical speed. Hunter 2024 (82.3 %, CI 81.1 to 83.6).
    public static let easyCeilingFractionOfCS = 0.80
    /// Hard endurance sessions a week: one with up to three training days, two with four or more (hard; Q37).
    public static func maxHardEnduranceSessions(trainingDays: Int) -> Int { trainingDays >= 4 ? 2 : 1 }
    /// Hard sessions a week across every sport: hard endurance and heavy leg days together, three with up to five
    /// training days, four with more (hard). NOOP assumption: `maxHardEnduranceSessions` plus the leg days a strength
    /// split holds beside it; the evidence speaks to each kind alone (science.md topic 22).
    public static func maxHardSessions(trainingDays: Int) -> Int { trainingDays >= 6 ? 4 : 3 }
    /// No single session longer than this times the longest of the last 30 days (hard). Frandsen 2025.
    public static let singleSessionCap = 1.10
    /// Weekly endurance growth and ceiling per sport (soft habits). Buist 2008 (null for 10 %); Nielsen 2014. The
    /// ceiling also holds for the week's whole load and for what it asks of the legs (`StudioLegLoad`).
    public static let weeklyGrowth = 1.10
    public static let weeklyCeiling = 1.20
    /// Running over two weeks: no more than this times the most of the weeks before those two. Nielsen 2014: novices
    /// who added more than 30 % in two weeks were hurt more often than those under 10 %. Riding, swimming and rowing
    /// have no such study and keep the weekly ceiling alone.
    public static let twoWeekRunCeiling = 1.30
    /// What the weekly answer "too much" or "too little" changes: about a tenth of the coming days' volume, the habit
    /// growth step above (round 2 B.2.3).
    public static let feedbackVolumeStep = 0.10
    /// Hard sessions of endurance need this many hours between them (hard). Stanley 2013; Wiewelhove 2015.
    public static let hoursBetweenHardEndurance = 48
    /// A threshold session wants at least this long before the next hard one. Stanley 2013. The planner reads it for
    /// the day after a hard session, which holds easy work only (`SolverRules.dayAfterHard`).
    public static let hoursAfterThreshold = 24
    /// Easy days after a race (soft). Bernat-Adell 2021, rounded by NOOP.
    public static let easyDaysAfterRace = 7
    /// Easy days after a race on the way to the main one, by how long it takes. NOOP assumption: a week after a
    /// marathon (Bernat-Adell 2021), fewer after a shorter race.
    public static func easyDaysAfterRace(raceMinutes: Int, tier: StudioGoal.EventTier) -> Int {
        guard tier != .c else { return raceMinutes < 150 ? 1 : 2 }
        switch raceMinutes {
        case ..<80: return 3
        case ..<150: return 5
        default: return easyDaysAfterRace
        }
    }

    // MARK: Taper (topic 4)

    /// Total volume reduction over a taper, low and high. Bosquet 2007; Wang 2023.
    public static let taperVolumeCut: ClosedRange<Double> = 0.41...0.60
    /// Intensity is kept through a taper (hard). Bosquet 2007.
    public static let taperKeepsIntensity = true
    /// Taper length in days by how long the race takes (owner, 2026-12-19: by duration, so a ride of a hundred
    /// kilometres is not tapered like an ultra run). Runs keep the bands the distances had (about 10 km, half
    /// marathon, marathon): Bosquet 2007; Smyth 2021; Travis 2020 (strength about 7). Other sports: at most about two
    /// weeks, the length Bosquet 2007 found best across swimming, cycling and running; where the short band ends is a
    /// NOOP assumption. An unknown length reads as a week.
    public static func taperDays(raceMinutes: Int?, family: PlannedDay.Family = .running) -> ClosedRange<Int> {
        guard let m = raceMinutes, m > 0 else { return 7...7 }
        guard family == .running else { return m < 150 ? 7...10 : 10...14 }
        switch m {
        case ..<80: return 7...10
        case ..<150: return 10...14
        default: return 14...21
        }
    }

    /// Days of the small taper before a race that is not the main one (tier B): half the shorter end of the full taper,
    /// rounded up. A tier C race gets none and is trained through. NOOP assumption; no study tapers for a race on the way.
    public static func smallTaperDays(raceMinutes: Int?, family: PlannedDay.Family, tier: StudioGoal.EventTier) -> Int {
        tier == .c ? 0 : (taperDays(raceMinutes: raceMinutes, family: family).lowerBound + 1) / 2
    }

    // MARK: Maintenance doses (topic 5)

    /// Keeping endurance: two sessions a week at the usual intensity. Hickson 1981, 1982, 1985; Spiering 2021.
    public static let maintainEnduranceSessions = 2
    /// Keeping strength under 60: one session a week, one set per exercise at the same load; from 60: two sessions of
    /// two to three sets. Spiering 2021; Bickel 2011.
    public static func maintainStrength(age: Int?) -> (sessions: Int, setsPerExercise: Int) {
        (age ?? 0) >= 60 ? (2, 2) : (1, 1)
    }

    // MARK: Strength volume and intensity (topic 6)

    /// A working set counts as hard up to this many repetitions in reserve. Robinson 2024.
    public static let hardSetRIRMax = 4.0
    /// Indirect sets count half. Pelland 2026.
    public static let indirectSetWeight = 0.5
    /// Weekly hard sets per muscle for a muscle goal by experience (soft; at least 10 from intermediate).
    /// Schoenfeld 2017; Baz-Valle 2022; ACSM 2026.
    public static func hypertrophySetsPerMuscle(_ e: TrainingExperience) -> ClosedRange<Int> {
        switch e { case .beginner: return 6...10; case .intermediate: return 10...16; case .advanced: return 12...20 }
    }
    /// Major muscle groups a body region bundles, so a region's weekly hard sets are judged against the per-muscle
    /// range times this count (legs hold quadriceps, hamstrings and glutes; back lats and upper back; arms biceps and
    /// triceps). NOOP's mapping of `TrainingBodyRegion` onto the per-muscle evidence.
    public static func majorMuscleGroups(_ region: TrainingBodyRegion) -> Int {
        switch region {
        case .legs: return 3
        case .back, .arms: return 2
        case .chest, .shoulders, .core, .other: return 1
        }
    }

    /// Weekly hard sets for a whole region at an experience level: the per-muscle range times its muscle groups.
    /// The one range the solver, the validator, the audit and the athlete model's population prior read.
    public static func regionHardSets(_ region: TrainingBodyRegion, _ e: TrainingExperience) -> ClosedRange<Int> {
        let r = hypertrophySetsPerMuscle(e), n = majorMuscleGroups(region)
        return (r.lowerBound * n)...(r.upperBound * n)
    }
    /// Weekly hard sets per movement pattern for a strength goal. Ralston 2017; Pelland 2026.
    public static let strengthSetsPerPattern: ClosedRange<Int> = 4...10
    /// Sessions a week per main lift for a strength goal. Grgic 2018; Currier 2023; Pelland 2026.
    public static let strengthFrequencyPerPattern: ClosedRange<Int> = 2...3
    /// Main strength work at or above this share of the estimated 1RM. Currier 2023; ACSM 2026.
    public static let strengthLoadFloor = 0.80
    /// Repetitions for muscle work (isolation up to 30). Lopez 2021; Schoenfeld 2021.
    public static let hypertrophyReps: ClosedRange<Int> = 6...15
    /// Target repetitions in reserve. Robinson 2024; Refalo 2023.
    public static let targetRIRStrength: ClosedRange<Double> = 1...3
    public static let targetRIRHypertrophy: ClosedRange<Double> = 0...3
    /// How far reported RIR is usually off. Halperin 2022.
    public static let rirReportError = 1.0
    /// When the reported RIR is off by at least two, the next set's load is offered this much lighter or heavier.
    /// NOOP.
    public static let autoregLoadDown = 0.05
    public static let autoregLoadUp: ClosedRange<Double> = 0.025...0.05
    /// Share of sets kept in a lighter week taken on need (Q20). Bell 2023.
    public static let deloadSetShare = 0.55
    /// A fixed lighter week every so many weeks: beginners 3, others 4 (practice).
    public static func lighterEveryWeeks(_ e: TrainingExperience) -> Int { e == .beginner ? 3 : 4 }

    // MARK: Critical speed (topic 7)

    /// At least this many best efforts are needed for a critical-speed value (hard). Smyth 2020; Muniz-Pumares 2019.
    public static let csMinEfforts = 3
    /// The efforts' durations. Jones & Vanhatalo 2017; Muniz-Pumares 2019.
    public static let csEffortMinutes: ClosedRange<Double> = 2...15
    /// The window the efforts come from. Hunter 2023.
    public static let csWindowWeeks = 8
    /// D′ from ordinary runs does not agree with tests: never used for planning (hard). Hunter 2023; Galbraith 2014.
    public static let csUseDPrimeFromHabitualData = false

    // MARK: Load model (topic 8)

    /// The load model's time constants describe the curve; they are never fitted per person (hard). Hellard 2006.
    public static let banisterTauFitnessDays = 42.0
    public static let banisterTauFatigueDays = 7.0
    public static let banisterFitPerPerson = false

    // MARK: Health floor and busy weeks (topic 11)

    /// WHO 2020: 150 to 300 moderate or 75 to 150 vigorous minutes a week and strength on at least two days.
    public static let whoModerateMinutes: ClosedRange<Int> = 150...300
    public static let whoVigorousMinutes: ClosedRange<Int> = 75...150
    public static let whoStrengthDays = 2
    /// Strength minutes a week for health. Momma 2022.
    public static let strengthForHealthMinutes: ClosedRange<Int> = 30...60

    // MARK: Adherence and choices (topic 12)

    /// Offer two to four options, not more. Patall 2008.
    public static let choiceOptions: ClosedRange<Int> = 2...4
    /// Keep a plan's shape stable this many weeks so it can become a habit. Lally 2010.
    public static let planStabilityWeeks = 8

    // MARK: Cycle, tests, reporting (topics 13, 14)

    /// No planning by cycle phase (hard). McNulty 2020; Colenso-Semple 2023; §9.5.
    public static let cyclePhasePlanning = false
    /// A field test is offered every this many weeks. Q34, Q78; Hunter 2023.
    public static let testEveryWeeks: ClosedRange<Int> = 6...8
    /// A change in estimated 1RM is reported only from this share. Grgic 2020; Hopkins 2000.
    public static let reportableOneRMChange = 0.06

    // MARK: Balance (round-2 plan E slice 6)

    /// The age from which the builder offers balance work and the audit counts balance days (WHO 2020, Bull 2020:
    /// older adults do balance and strength work on three or more days a week).
    public static let balanceOfferAge = 65
    /// Balance days a week (WHO 2020) and minutes of one block (NOOP: the Otago home programme's half hour split over
    /// short sessions, Campbell 1997, Robertson 2002).
    public static let balanceDays = 3
    public static let balanceMinutes = 15...20

    // MARK: Cycling power (round-2 plan E slice 1)

    /// Critical power a wearer may state, watts (the spec's fit gate, 50 to 600 W).
    public static let criticalPowerRangeW = 50...600

    /// A recreational swimmer's critical swim speed (1:40 per 100 m), used only to draw a swim's bars when the wearer
    /// has no swim test: easy lengths then read about 2:00 per 100 m, the Studio's planning pace for swims. NOOP figure.
    public static let typicalCriticalSwimSpeed = 1.0

    /// Easy riding ends at this share of critical power: the Coggan "endurance" zone ends at 75 % of FTP, read on CP
    /// (CP sits close to FTP for most riders; Jones 2019 places CP at the maximal metabolic steady state). NOOP
    /// mapping, labelled so.
    public static let easyCeilingFractionOfCP = 0.75

    // MARK: Match days (round-2 plan E slice 4a)

    /// The day before and the day after a match hold at most easy work of this length, or mobility, and no strength.
    /// Malone 2015 (IJSPP 10:489-97): the load of professional players is lowest on the day before a match; Nédélec
    /// 2012 (Sports Med 42:997-1015): recovery after a match takes about 72 h. The 30 minutes are a NOOP choice.
    public static let matchNeighbourMaxMinutes = 30
}

/// The light-day rule around matches, one reader for the solver and the audit.
public enum StudioMatchRule {
    /// Whether a session of this family, effort and length fits the day before or after a match.
    public static func fitsNextToMatch(family: PlannedDay.Family, effort: StudioEffort, minutes: Int,
                                       isStrength: Bool) -> Bool {
        if family == .mobility { return true }
        if isStrength { return false }
        return effort <= .easy && minutes <= StudioConstants.matchNeighbourMaxMinutes
    }

    public static func fitsNextToMatch(_ s: StudioSession) -> Bool {
        if case .fixed = s.content { return true }
        if case .rest = s.content { return true }
        var strength = false
        if case .strength = s.content { strength = true }
        return fitsNextToMatch(family: s.family, effort: s.effort, minutes: s.minutes, isStrength: strength)
    }

    /// Whether `day` is the day before (`eve`) or after (`after`) one of `matches`.
    public static func neighbour(_ day: TrainingWeekday, matches: [TrainingWeekday]) -> (eve: Bool, after: Bool) {
        let eve = matches.contains { (($0.rawValue - day.rawValue + 7) % 7) == 1 }
        let after = matches.contains { ((day.rawValue - $0.rawValue + 7) % 7) == 1 }
        return (eve, after)
    }
}

/// The planning engine's version, stored in every plan the solver makes (`StudioPlan.engine`). Bump it with any
/// change that alters a persona bank golden (`StudioPersonaBankTests`) or how a stored plan's weeks expand, so a
/// running plan is never silently changed: a newer engine may only offer a rebuild (S27).
public enum StudioEngine {
    public static let version = 5
}
