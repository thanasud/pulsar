import Foundation
import StrandAnalytics
import StrandTraining

// AthleteModel.swift — the Training Studio's personal athlete model (plan point 1): what the solver, the simulation,
// the guided sessions and the coach know about the wearer as an athlete, estimated once a day from the stored
// history (`AthleteModelPass`) and read from the stored profile everywhere else.
//
// Every value is a `StudioEstimate` carrying its range, the number of observations behind it and its basis
// (measured, personal, population), so no screen and no coach can present a population default as the wearer's own
// value. Where a population prior exists, a personal value is blended into it by the one shrinkage rule
// (`StudioEstimate.shrunk`); where none exists (critical speed, resting heart rate, aerobic decoupling), the value is
// nil until the wearer's data carries it.
//
// What is estimated, and from what (docs/fork/training-studio/science.md topics 6, 7, 8, 10, 12, 14):
//   - estimated 1RM per lift: the best set of the last twelve weeks through the app's one e1RM function
//     (`OneRepMax.epley`, Epley with logged reps in reserve, nil above twelve repetitions);
//   - strength gain per week: the log-linear trend of the main lifts' session bests over the last block, shrunk to
//     a population prior by experience, population only below six sessions;
//   - volume tolerance per region: weekly hard sets (`StudioConstants.hardSetRIRMax`, indirect sets
//     `StudioConstants.indirectSetWeight`) against the four-week e1RM change; the set count above which the change
//     stopped rising, by a hinge fit; population (`StudioConstants.hypertrophySetsPerMuscle`) below eight weeks;
//   - critical speed: the two-parameter distance-time line through the best near-maximal GPS efforts of 2 to 15
//     minutes in the last eight weeks (`StudioConstants.csEffortMinutes`, `csWindowWeeks`, `csMinEfforts`; Smyth and
//     Muniz-Pumares 2020; Hunter 2023). D′ is fitted with it but never planned with
//     (`StudioConstants.csUseDPrimeFromHabitualData`): it is kept only in the fit for diagnostics;
//   - maximal heart rate through the app's one resolver (`MaxHeartRate`), resting heart rate from the resolved
//     series, VO₂max from the one resolver (`MeasuredVO2`), aerobic decoupling (Pa:HR) on steady runs of 40 minutes
//     and more, recent running minutes and longest sessions;
//   - recovery hours per session kind: the mornings until daily Charge is back inside the wearer's usual band, at a
//     resolution of one day (24 hours), shrunk to the floors of topic 10;
//   - adherence, usual start time and the share of a planned session's length kept, from `plannedDay` rows and the
//     sessions themselves.
//
// Banister's model is never fitted per person (`StudioConstants.banisterFitPerPerson`). Critical speed from
// habitual data is an estimate, not a measurement; its basis is `.personal`, never `.measured`.
//
// Validation (AGENTS.md, "validate against the artifact"): `AthleteModelTests` recovers several known critical
// speeds from synthetic runners with noise, sub-maximal runs and a GPS glitch mixed in, refuses too few or too
// similar efforts, recovers two different weekly strength gains and two different recovery times. No real-world
// validation against a lab or field test exists yet, so the solver treats critical speed as an estimate with its
// band and the guided sessions keep heart rate and feel beside it.
//
// Analysis migration required: yes — rides on AI-40, new rebuild step (`AnalysisRecipe.RebuildStep.athleteModel`).

/// Everything the athlete model is estimated from, as plain values (`AthleteModelPass` reads them from the store).
public struct AthleteModelInputs: Sendable {

    /// A point of a recorded route: cumulative distance in metres at an active second of the session. Points of one
    /// `segment` are continuous; a pause or a lost signal starts a new segment.
    public struct TracePoint: Equatable, Sendable {
        public var seconds: Double
        public var distanceM: Double
        public var segment: Int
        public init(seconds: Double, distanceM: Double, segment: Int = 0) {
            self.seconds = seconds; self.distanceM = distanceM; self.segment = segment
        }
    }

    /// A heart-rate reading at an active second of the session.
    public struct HeartRatePoint: Equatable, Sendable {
        public var seconds: Double
        public var bpm: Double
        public init(seconds: Double, bpm: Double) { self.seconds = seconds; self.bpm = bpm }
    }

    /// One session of any kind.
    public struct Workout: Equatable, Sendable {
        public var startTs: Int
        /// The local day of the start ("yyyy-MM-dd") and its minutes after local midnight.
        public var day: String
        public var startMinute: Int
        public var family: PlannedDay.Family
        public var durationS: Double
        public var distanceM: Double?
        public var avgHr: Double?
        public var maxHr: Double?
        /// The route as cumulative distance over active seconds: split boundaries or finer. Empty without GPS.
        public var trace: [TracePoint]
        /// Heart rate over the same active seconds. Empty without a recorded timeline.
        public var heartRate: [HeartRatePoint]

        public init(startTs: Int, day: String, startMinute: Int, family: PlannedDay.Family, durationS: Double,
                    distanceM: Double? = nil, avgHr: Double? = nil, maxHr: Double? = nil, trace: [TracePoint] = [],
                    heartRate: [HeartRatePoint] = []) {
            self.startTs = startTs; self.day = day; self.startMinute = startMinute; self.family = family
            self.durationS = durationS; self.distanceM = distanceM; self.avgHr = avgHr; self.maxHr = maxHr
            self.trace = trace; self.heartRate = heartRate
        }
    }

    /// One working set (warm-ups are left out by the reader).
    public struct StrengthSet: Equatable, Sendable {
        public var sessionId: String
        public var day: String
        /// The lift's identity (`ExerciseIdentity` key).
        public var exerciseKey: String
        /// The region of the lift's primary muscles, and the regions it trains secondarily.
        public var region: TrainingBodyRegion
        public var secondaryRegions: [TrainingBodyRegion]
        public var weightKg: Double?
        public var reps: Int?
        /// Repetitions in reserve as logged (10 − RPE), nil when not rated.
        public var rir: Double?
        /// Whether the set counts towards an estimated 1RM (a weight-and-reps exercise).
        public var supportsOneRepMax: Bool

        public init(sessionId: String, day: String, exerciseKey: String, region: TrainingBodyRegion,
                    secondaryRegions: [TrainingBodyRegion] = [], weightKg: Double?, reps: Int?, rir: Double? = nil,
                    supportsOneRepMax: Bool = true) {
            self.sessionId = sessionId; self.day = day; self.exerciseKey = exerciseKey; self.region = region
            self.secondaryRegions = secondaryRegions; self.weightKg = weightKg; self.reps = reps; self.rir = rir
            self.supportsOneRepMax = supportsOneRepMax
        }
    }

    public var workouts: [Workout]
    public var strengthSets: [StrengthSet]
    /// The resolved daily Charge (0 to 100) by day.
    public var charge: [String: Double]
    /// The `plannedDay` rows of the behaviour window, every source.
    public var plannedDays: [PlannedDay]
    /// The resolved resting heart rate by day, bpm.
    public var restingHeartRate: [String: Double]
    /// The maximal heart rate in force (`MaxHeartRate.resolve`).
    public var maxHeartRate: MaxHeartRate.Resolved
    /// The one VO₂max every surface heads with (`MeasuredVO2.resolve`), nil without a measurement.
    public var vo2max: MeasuredVO2.Reading?
    public var sex: StudioSex
    /// The experience the log suggests (`ExperienceCheck`), or the wearer's answer.
    public var experience: TrainingExperience

    public init(workouts: [Workout] = [], strengthSets: [StrengthSet] = [], charge: [String: Double] = [:],
                plannedDays: [PlannedDay] = [], restingHeartRate: [String: Double] = [:],
                maxHeartRate: MaxHeartRate.Resolved = MaxHeartRate.resolve(override: nil, age: 0),
                vo2max: MeasuredVO2.Reading? = nil, sex: StudioSex = .unspecified,
                experience: TrainingExperience = .beginner) {
        self.workouts = workouts; self.strengthSets = strengthSets; self.charge = charge
        self.plannedDays = plannedDays; self.restingHeartRate = restingHeartRate; self.maxHeartRate = maxHeartRate
        self.vo2max = vo2max; self.sex = sex; self.experience = experience
    }
}

public enum AthleteModel {

    // MARK: - Windows and thresholds

    /// The window an estimated 1RM comes from (twelve weeks). NOOP.
    public static let oneRepMaxWindowDays = 84
    /// The block the strength trend is read over (twelve weeks). NOOP.
    public static let strengthBlockDays = 84
    /// Sessions of the main lifts the strength trend needs before it is personal (plan point 1).
    public static let strengthGainMinSessions = 6
    /// How many main lifts the trend reads, and how many sessions a lift needs to be one.
    public static let mainLiftCount = 3
    public static let mainLiftMinSessions = 3
    /// The population prior for the weekly e1RM gain by experience (0.01 = 1 % a week). NOOP's round figures for
    /// the usual slowing of strength gains with training age; not taken from a checked source (no number in
    /// science.md topic 6). Its weight is that of `strengthGainPriorStrength` sessions.
    public static func strengthGainPrior(_ experience: TrainingExperience) -> Double {
        switch experience { case .beginner: return 0.010; case .intermediate: return 0.005; case .advanced: return 0.0025 }
    }
    public static let strengthGainPriorStrength = 6.0
    /// The band of one session's evidence around a weekly gain (±1 % a week), narrowing with √n. NOOP.
    public static let strengthGainSpread = 0.01

    /// Weeks of hard-set data before a volume tolerance is personal (plan point 1), and the window it reads.
    public static let volumeMinWeeks = 8
    public static let volumeWindowWeeks = 26

    /// The duration buckets (minutes) the best efforts are taken from: one effort per bucket, so the fit sees
    /// distinct durations. The edges are NOOP's, spaced to cover 2 to 15 minutes evenly on a log scale.
    public static let csBucketEdges: [Double] = [2, 2.5, 3.5, 4.5, 5.5, 7, 9, 11, 13, 15]
    /// An effort is near-maximal when heart rate at its end reaches this share of the maximum (science.md topic 7:
    /// "end HR below about 90 % HRmax" marks a segment that was not hard) and its pace was even: no quarter of the
    /// window slower than `csEvenPaceShare` of its mean (a window holding a warm-up or a cool-down is not one effort).
    public static let csNearMaxHRFraction = 0.90
    public static let csEvenPaceShare = 0.90
    /// The end of an effort, where `csNearMaxHRFraction` is checked: its last minute.
    public static let csEndHRSeconds = 60.0
    /// A shorter effort that is not at least 1 % faster than a longer one was not maximal for its length (a slice of
    /// a longer effort) and is left out. NOOP.
    public static let csDominanceMargin = 0.01
    /// The longest effort must last this many times the shortest, or the efforts are too similar to fit a line.
    /// NOOP (the protocols spread about 3 to 12 minutes, Jones & Vanhatalo 2017).
    public static let csMinDurationRatio = 2.5
    /// Fit gates: R² of the distance-time line (science.md topic 7 rule 4) and the standard error of CS relative to
    /// CS. Topic 7 quotes 2 % as common practice (UNVERIFIED); habitual-data CS agrees with time trials only to about
    /// 4 to 6 % (Karsten 2015 SEE 4.5 to 5.8 %; Galbraith 2014 typical error 0.14 m/s), so NOOP gates at 5 %.
    public static let csMinR2 = 0.99
    public static let csMaxRelativeSE = 0.05
    /// D′ outside this range (metres) means the efforts were not maximal across their durations (a single steady
    /// run gives D′ near zero). NOOP, around the 100 to 400 m of recreational runners (Galbraith 2014).
    public static let csPlausibleDPrime: ClosedRange<Double> = 20...600
    /// The smallest band around CS: ±3 % (habitual data, see `csMaxRelativeSE`). NOOP.
    public static let csMinBandShare = 0.03
    /// Route points closer together than this are thinned before the windows are searched.
    public static let traceResolutionS = 10.0

    /// Aerobic decoupling reads steady runs of at least this length whose 5-minute speeds vary by no more than
    /// `decouplingMaxSpeedCV` and whose mean heart rate stays below `decouplingMaxHRFraction` of the maximum
    /// (Friel's Pa:HR, an aerobic run). NOOP thresholds.
    public static let decouplingMinMinutes = 40.0
    public static let decouplingMaxSpeedCV = 0.10
    public static let decouplingMaxHRFraction = 0.85
    public static let decouplingWindowDays = 56

    /// Running minutes are averaged over four weeks, the longest session per family over 30 days (the window of
    /// `StudioConstants.singleSessionCap`).
    public static let recentRunDays = 28
    public static let longestDays = 30
    /// Resting heart rate is the median of the last two weeks of resolved nights.
    public static let restingWindowDays = 14

    /// Recovery: Charge mornings are read up to this many days after a session; a session not back by then counts
    /// as this many days. The usual band is read from the 28 days before the session, at least 14 of them.
    public static let recoveryMaxDays = 5
    public static let recoveryBaselineDays = 28
    public static let recoveryMinBaselineDays = 14
    /// The lower edge of the usual band: two robust standard deviations (1.4826 × the median absolute deviation)
    /// below the median, at least `recoveryMinBandDrop` Charge points. Robust because the 28 days before a session
    /// hold the dips of earlier sessions; a quartile would sink with them. NOOP.
    public static let recoveryMinBandDrop = 5.0
    public static let recoveryBandRobustSDs = 2.0
    /// The window recovery sessions are read from (26 weeks), and the weight of the prior in sessions.
    public static let recoveryWindowDays = 182
    public static let recoveryPriorStrength = 3.0
    /// A strength session is heavy with this many hard sets; it is lower-body when legs take at least half. NOOP.
    public static let heavyStrengthMinHardSets = 6.0
    public static let lowerBodyShare = 0.5
    /// An endurance session is long from 90 minutes (science.md topic 10), intervals when its mean heart rate
    /// reaches `intervalsAvgHRFraction` or its peak `intervalsPeakHRFraction` of the maximum. NOOP.
    public static let longEnduranceMinutes = 90.0
    public static let intervalsAvgHRFraction = 0.80
    public static let intervalsPeakHRFraction = 0.92

    /// The population prior and its spread in hours per kind (science.md topic 10). Easy: autonomic recovery within
    /// a day (0 to 24 h, Stanley 2013). Intervals: at least `StudioConstants.hoursBetweenHardEndurance`, up to 72 h
    /// neuromuscular (Wiewelhove 2015). Heavy lower body: between `StudioConstants.heavyLegsBeforeKeyRunHours` and
    /// `heavyLegsToFailureClearHours` (Thomas 2018; Morán-Navarro 2017). Heavy upper body: 48 h for the same muscles.
    /// Long endurance: 48 h before the next hard run (NOOP extrapolation in topic 10).
    public static func recoveryPrior(_ kind: StudioRecoveryKind) -> (hours: Double, spread: Double) {
        switch kind {
        case .easyEndurance: return (12, 12)
        case .intervals:
            return ((Double(StudioConstants.hoursBetweenHardEndurance) + 72) / 2, 12)
        case .heavyLowerBody:
            return (Double(StudioConstants.heavyLegsBeforeKeyRunHours + StudioConstants.heavyLegsToFailureClearHours) / 2,
                    12)
        case .heavyUpperBody: return (48, 12)
        case .longEndurance: return (Double(StudioConstants.hoursBetweenHardEndurance), 24)
        }
    }

    /// Adherence and usual start times read the last twelve weeks; a weekday's start needs two sessions.
    public static let behaviourDays = 84
    public static let usualStartMinSessions = 2
    /// The weight of the wearer's overall adherence when one weekday's is estimated (partial pooling). NOOP.
    public static let adherencePriorStrength = 4.0
    /// The weight of "as planned" (1.0) when the share of a planned length kept is estimated. NOOP.
    public static let durationKeptPriorStrength = 3.0

    // MARK: - The profile

    /// The athlete profile on `today` ("yyyy-MM-dd").
    public static func estimate(inputs: AthleteModelInputs, today: String) -> AthleteProfile {
        evaluate(inputs: inputs, today: today).profile
    }

    /// What `estimate` found, with the instrumentation kept beside it (the critical-speed fit and its D′).
    public struct Evaluation: Sendable {
        public let profile: AthleteProfile
        public let criticalSpeed: CriticalSpeedResult
        /// The raw personal weekly strength gain before shrinkage, nil below `strengthGainMinSessions`.
        public let personalStrengthGain: Double?
    }

    public static func evaluate(inputs: AthleteModelInputs, today: String) -> Evaluation {
        let maxHR = maxHeartRate(inputs.maxHeartRate)
        let hrMax = inputs.maxHeartRate.bpm
        let runs = inputs.workouts.filter { $0.family == .running }
        let cs = criticalSpeed(runs: runs, maxHeartRate: hrMax, today: today)
        let gain = strengthGain(sets: inputs.strengthSets, experience: inputs.experience, today: today)
        let profile = AthleteProfile(
            oneRepMax: oneRepMax(sets: inputs.strengthSets, today: today),
            strengthGainPerWeek: gain.estimate,
            volumeTolerance: volumeTolerance(sets: inputs.strengthSets, experience: inputs.experience, today: today),
            experience: inputs.experience,
            criticalSpeed: cs.fit.map { fit in
                let half = max(1.96 * fit.standardError, csMinBandShare * fit.criticalSpeed)
                return StudioEstimate(value: fit.criticalSpeed, low: fit.criticalSpeed - half,
                                      high: fit.criticalSpeed + half, basis: .personal, observations: fit.efforts.count)
            },
            // Never planned with (`StudioConstants.csUseDPrimeFromHabitualData`); the fitted value stays in `cs.fit`.
            dPrime: nil,
            maxHeartRate: maxHR,
            restingHeartRate: restingHeartRate(inputs.restingHeartRate, today: today),
            vo2max: vo2max(inputs.vo2max),
            aerobicDecoupling: aerobicDecoupling(runs: runs, maxHeartRate: hrMax, today: today),
            recentRunMinutesPerWeek: recentRunMinutesPerWeek(runs: runs, today: today),
            longestRecentMinutes: longestRecentMinutes(inputs.workouts, today: today),
            recoveryHours: recoveryHours(inputs: inputs, today: today),
            adherenceByWeekday: adherenceByWeekday(inputs.plannedDays, today: today),
            usualStartByWeekday: usualStartByWeekday(inputs.workouts, today: today),
            durationKept: durationKept(planned: inputs.plannedDays, workouts: inputs.workouts, today: today),
            computedFor: today, sex: inputs.sex,
            recentMinutesPerWeek: recentMinutesPerWeek(inputs.workouts, today: today))
        return Evaluation(profile: profile, criticalSpeed: cs, personalStrengthGain: gain.personal)
    }

    // MARK: - Strength

    /// The app's one e1RM for a set (`OneRepMax.epley`, with reps in reserve when logged), nil outside its domain.
    static func oneRepMax(_ set: AthleteModelInputs.StrengthSet) -> Double? {
        guard set.supportsOneRepMax, let w = set.weightKg, let r = set.reps else { return nil }
        if let rir = set.rir { return OneRepMax.epley(weightKg: w, reps: r, rir: rir) }
        return OneRepMax.epley(weightKg: w, reps: r)
    }

    /// The best estimated 1RM of each lift in the last `oneRepMaxWindowDays`. A logged single at no reserve is a
    /// measurement; any other set an estimate whose band widens with the repetitions it rests on (±2.5 % plus 0.5 % a
    /// repetition, NOOP; a tested 1RM itself varies by about 4 %, Grgic 2020).
    public static func oneRepMax(sets: [AthleteModelInputs.StrengthSet], today: String) -> [String: StudioEstimate] {
        let from = PlannedWeek.addDays(today, -(oneRepMaxWindowDays - 1))
        var best: [String: (value: Double, set: AthleteModelInputs.StrengthSet)] = [:]
        var sessions: [String: Set<String>] = [:]
        for set in sets where set.day >= from && set.day <= today {
            guard let e = oneRepMax(set) else { continue }
            sessions[set.exerciseKey, default: []].insert(set.sessionId)
            if e > (best[set.exerciseKey]?.value ?? 0) { best[set.exerciseKey] = (e, set) }
        }
        return best.reduce(into: [:]) { out, entry in
            let (value, set) = entry.value
            let reps = Double(set.reps ?? 1) + (set.rir ?? 0)
            let single = set.reps == 1 && (set.rir ?? 0) == 0
            let half = single ? value * 0.025 : value * (0.025 + 0.005 * reps)
            out[entry.key] = StudioEstimate(value: value, low: value - half, high: value + half,
                                            basis: single ? .measured : .personal,
                                            observations: sessions[entry.key]?.count ?? 0)
        }
    }

    /// The best e1RM per lift and session over a window, for trends.
    static func sessionBests(_ sets: [AthleteModelInputs.StrengthSet], from: String, to: String)
        -> [String: [(day: String, value: Double)]] {
        var bests: [String: [String: (day: String, value: Double)]] = [:]
        for set in sets where set.day >= from && set.day <= to {
            guard let e = oneRepMax(set) else { continue }
            let current = bests[set.exerciseKey]?[set.sessionId]
            if e > (current?.value ?? 0) { bests[set.exerciseKey, default: [:]][set.sessionId] = (set.day, e) }
        }
        return bests.mapValues { $0.values.sorted { $0.day < $1.day } }
    }

    /// The weekly relative gain of the main lifts over the last block: per lift, the least-squares slope of ln(e1RM)
    /// against weeks over its session bests; lifts weighted by their sessions. Below `strengthGainMinSessions` the
    /// prior alone (population), otherwise shrunk to it.
    static func strengthGain(sets: [AthleteModelInputs.StrengthSet], experience: TrainingExperience, today: String)
        -> (estimate: StudioEstimate, personal: Double?) {
        let prior = strengthGainPrior(experience)
        let from = PlannedWeek.addDays(today, -(strengthBlockDays - 1))
        let lifts = sessionBests(sets, from: from, to: today)
            .filter { $0.value.count >= mainLiftMinSessions }
            .sorted { ($0.value.count, $0.key) > ($1.value.count, $1.key) }
            .prefix(mainLiftCount)
        var weighted = 0.0, n = 0
        for (_, points) in lifts {
            let xs = points.map { Double(dayNumber($0.day) - dayNumber(today)) / 7 }
            let ys = points.map { log($0.value) }
            guard let slope = linearFit(xs, ys)?.slope else { continue }
            weighted += (exp(slope) - 1) * Double(points.count)
            n += points.count
        }
        guard n >= strengthGainMinSessions else {
            return (StudioEstimate(value: prior, low: prior - strengthGainSpread, high: prior + strengthGainSpread,
                                   basis: .population, observations: n), nil)
        }
        let personal = weighted / Double(n)
        return (StudioEstimate.shrunk(personal: personal, observations: n, prior: prior,
                                      priorStrength: strengthGainPriorStrength, spread: strengthGainSpread), personal)
    }

    /// Weekly hard sets per region (primary 1, secondary `StudioConstants.indirectSetWeight`), keyed by the
    /// Monday of the week. A set counts as hard up to `StudioConstants.hardSetRIRMax` in reserve, or unrated.
    static func weeklyHardSets(_ sets: [AthleteModelInputs.StrengthSet], from: String, to: String)
        -> [String: [TrainingBodyRegion: Double]] {
        var out: [String: [TrainingBodyRegion: Double]] = [:]
        for set in sets where set.day >= from && set.day <= to {
            if let rir = set.rir, rir > StudioConstants.hardSetRIRMax { continue }
            let week = PlannedWeek.weekStart(containing: set.day, weekStart: .monday)
            out[week, default: [:]][set.region, default: 0] += 1
            for secondary in Set(set.secondaryRegions) where secondary != set.region {
                out[week, default: [:]][secondary, default: 0] += StudioConstants.indirectSetWeight
            }
        }
        return out
    }

    /// The weekly hard sets above which the region's four-week e1RM change stopped rising (personal volume
    /// tolerance). The change at week w is the median over the region's lifts of best(w−1…w) ÷ best(w−5…w−4) − 1,
    /// paired with the mean weekly hard sets of w−3…w; a hinge `change = a + b·min(sets, k)` is fitted over every
    /// candidate k and the k with the least squared error is the tolerance, when b > 0 and k lies below the most
    /// sets seen (a plateau was observed). Population prior (`StudioConstants.regionHardSets`) below
    /// `volumeMinWeeks` weeks with sets or without a plateau.
    public static func volumeTolerance(sets: [AthleteModelInputs.StrengthSet], experience: TrainingExperience,
                                       today: String) -> [TrainingBodyRegion: StudioEstimate] {
        let lastWeek = PlannedWeek.weekStart(containing: today, weekStart: .monday)
        let firstWeek = PlannedWeek.addDays(lastWeek, -7 * (volumeWindowWeeks - 1))
        let weekly = weeklyHardSets(sets, from: firstWeek, to: today)
        let weeks = (0..<volumeWindowWeeks).map { PlannedWeek.addDays(firstWeek, 7 * $0) }
        // Best e1RM per lift and week, and the lifts of each region (by their primary region).
        var liftWeekBest: [String: [Int: Double]] = [:]
        var regionLifts: [TrainingBodyRegion: Set<String>] = [:]
        for set in sets where set.day >= firstWeek && set.day <= today {
            guard let e = oneRepMax(set) else { continue }
            let w = (dayNumber(set.day) - dayNumber(firstWeek)) / 7
            liftWeekBest[set.exerciseKey, default: [:]][w] = max(liftWeekBest[set.exerciseKey]?[w] ?? 0, e)
            regionLifts[set.region, default: []].insert(set.exerciseKey)
        }
        var out: [TrainingBodyRegion: StudioEstimate] = [:]
        let regions = Set(weekly.values.flatMap(\.keys)).subtracting([.other])
        for region in regions {
            let perWeek = weeks.map { weekly[$0]?[region] ?? 0 }
            let weeksWithSets = perWeek.filter { $0 > 0 }.count
            let range = StudioConstants.regionHardSets(region, experience)
            let prior = Double(range.lowerBound + range.upperBound) / 2
            let priorHalf = Double(range.upperBound - range.lowerBound) / 2
            func population() -> StudioEstimate {
                StudioEstimate(value: prior, low: Double(range.lowerBound), high: Double(range.upperBound),
                               basis: .population, observations: weeksWithSets)
            }
            guard weeksWithSets >= volumeMinWeeks else { out[region] = population(); continue }
            var pairs: [(sets: Double, change: Double)] = []
            for w in 5..<weeks.count {
                let changes = (regionLifts[region] ?? []).compactMap { lift -> Double? in
                    let b = liftWeekBest[lift] ?? [:]
                    guard let end = [b[w - 1], b[w]].compactMap({ $0 }).max(),
                          let start = [b[w - 5], b[w - 4]].compactMap({ $0 }).max(), start > 0 else { return nil }
                    return end / start - 1
                }
                guard let change = median(changes) else { continue }
                pairs.append(((perWeek[(w - 3)...w].reduce(0, +)) / 4, change))
            }
            guard pairs.count >= 4, let k = hingeKnee(pairs) else { out[region] = population(); continue }
            out[region] = StudioEstimate.shrunk(personal: k, observations: weeksWithSets, prior: prior,
                                                priorStrength: Double(volumeMinWeeks), spread: priorHalf * 2)
        }
        return out
    }

    /// The knee of `change = a + b·min(sets, k)` with the least squared error, nil when no knee below the most sets
    /// seen fits with b > 0.
    static func hingeKnee(_ pairs: [(sets: Double, change: Double)]) -> Double? {
        let candidates = Array(Set(pairs.map(\.sets))).sorted()
        guard candidates.count >= 3, let most = candidates.last else { return nil }
        var best: (k: Double, sse: Double)?
        var bestLinearSSE = Double.infinity
        for k in candidates.dropFirst() {
            let xs = pairs.map { min($0.sets, k) }
            guard let fit = linearFit(xs, pairs.map(\.change)), fit.slope > 0 else { continue }
            let sse = zip(xs, pairs).reduce(0.0) { $0 + pow($1.1.change - (fit.intercept + fit.slope * $1.0), 2) }
            if k == most { bestLinearSSE = sse; continue }
            if sse < (best?.sse ?? .infinity) { best = (k, sse) }
        }
        // A knee must explain the data better than a straight rise over every week.
        guard let best, best.sse < bestLinearSSE else { return nil }
        return best.k
    }

    // MARK: - Critical speed

    /// One best effort of the fit: a duration in seconds and the distance covered in it.
    public struct Effort: Equatable, Sendable {
        public let seconds: Double
        public let meters: Double
        public let day: String
        /// The run it came from (its index in the input) and the active second it began at.
        let run: Int
        let from: Double
        public var speed: Double { meters / seconds }

        /// Whether this effort is `other` with slower running around it: they come from one run, `other` is faster
        /// and lies mostly inside this one, and the part outside it ran below `csEvenPaceShare` of its speed.
        func pads(_ other: Effort) -> Bool {
            guard run == other.run, other.speed > speed, seconds > other.seconds else { return false }
            let overlap = min(from + seconds, other.from + other.seconds) - max(from, other.from)
            guard overlap >= 0.5 * other.seconds else { return false }
            return (meters - other.meters) / (seconds - other.seconds) < csEvenPaceShare * other.speed
        }
    }

    /// The two-parameter fit d = CS·t + D′ over the efforts.
    public struct CriticalSpeedFit: Equatable, Sendable {
        public let criticalSpeed: Double
        /// Instrumentation only: never planned with (`StudioConstants.csUseDPrimeFromHabitualData`).
        public let dPrime: Double
        public let rSquared: Double
        public let standardError: Double
        public let efforts: [Effort]
    }

    /// Why there is no critical speed.
    public enum CriticalSpeedRefusal: String, Equatable, Sendable {
        case noMaximumHeartRate, tooFewEfforts, effortsTooSimilar, implausibleDPrime, poorFit
    }

    public struct CriticalSpeedResult: Equatable, Sendable {
        public let fit: CriticalSpeedFit?
        public let refusal: CriticalSpeedRefusal?
        /// The near-maximal efforts found, one per duration bucket, before the fit.
        public let efforts: [Effort]
    }

    /// Critical speed from the GPS runs of the last `StudioConstants.csWindowWeeks` (science.md topic 7, rule 3):
    /// for every duration bucket of 2 to 15 minutes, the fastest window of any run that was near-maximal (heart rate at
    /// its end at least `csNearMaxHRFraction` of the maximum and evenly paced); slices of a longer effort left out
    /// (`csDominanceMargin`); then the least-squares line d = CS·t + D′ through at least `StudioConstants.csMinEfforts`
    /// of them, gated on duration spread, D′, R² and the standard error of CS. An effort that is a faster one of the
    /// same run with slower running around it (`Effort.pads`) is left out too.
    public static func criticalSpeed(runs: [AthleteModelInputs.Workout], maxHeartRate: Double?,
                                     today: String) -> CriticalSpeedResult {
        guard let maxHeartRate, maxHeartRate > 0 else {
            return CriticalSpeedResult(fit: nil, refusal: .noMaximumHeartRate, efforts: [])
        }
        let from = PlannedWeek.addDays(today, -(StudioConstants.csWindowWeeks * 7 - 1))
        let minS = StudioConstants.csEffortMinutes.lowerBound * 60
        let maxS = StudioConstants.csEffortMinutes.upperBound * 60
        var best: [Int: Effort] = [:]
        for (runIndex, run) in runs.enumerated() where run.day >= from && run.day <= today {
            let points = thinned(run.trace)
            let hr = run.heartRate.sorted { $0.seconds < $1.seconds }
            for i in points.indices {
                for j in (i + 1)..<points.count {
                    guard points[j].segment == points[i].segment else { break }
                    let dt = points[j].seconds - points[i].seconds
                    if dt < minS { continue }
                    if dt > maxS { break }
                    let dd = points[j].distanceM - points[i].distanceM
                    guard dd > 0, let bucket = csBucket(dt / 60) else { continue }
                    // The fastest window of the bucket; on a near tie (0.1 %) the longer one, so an even effort is
                    // read at its full length rather than as its first slice.
                    if let current = best[bucket] {
                        let speed = dd / dt
                        let faster = speed > current.speed * 1.001
                        let tieButLonger = speed > current.speed * 0.999 && dt > current.seconds
                        if !faster && !tieButLonger { continue }
                    }
                    guard isNearMaximal(points[i...j], heartRate: hr, maxHeartRate: maxHeartRate) else { continue }
                    best[bucket] = Effort(seconds: dt, meters: dd, day: run.day, run: runIndex, from: points[i].seconds)
                }
            }
        }
        // A slice of a longer effort is no maximal effort of its own length, and neither is an effort with slower
        // running around it.
        let sorted = best.values.sorted { $0.seconds < $1.seconds }
        let efforts = sorted.enumerated().filter { index, effort in
            !sorted[(index + 1)...].contains { $0.speed * (1 + csDominanceMargin) >= effort.speed }
                && !sorted.contains { effort.pads($0) }
        }.map(\.element)
        guard efforts.count >= StudioConstants.csMinEfforts else {
            return CriticalSpeedResult(fit: nil, refusal: .tooFewEfforts, efforts: efforts)
        }
        guard let shortest = efforts.first?.seconds, let longest = efforts.last?.seconds,
              longest >= shortest * csMinDurationRatio else {
            return CriticalSpeedResult(fit: nil, refusal: .effortsTooSimilar, efforts: efforts)
        }
        guard let line = linearFit(efforts.map(\.seconds), efforts.map(\.meters)), line.slope > 0 else {
            return CriticalSpeedResult(fit: nil, refusal: .poorFit, efforts: efforts)
        }
        guard csPlausibleDPrime.contains(line.intercept) else {
            return CriticalSpeedResult(fit: nil, refusal: .implausibleDPrime, efforts: efforts)
        }
        guard line.rSquared >= csMinR2, line.slopeStandardError <= csMaxRelativeSE * line.slope else {
            return CriticalSpeedResult(fit: nil, refusal: .poorFit, efforts: efforts)
        }
        return CriticalSpeedResult(
            fit: CriticalSpeedFit(criticalSpeed: line.slope, dPrime: line.intercept, rSquared: line.rSquared,
                                  standardError: line.slopeStandardError, efforts: efforts),
            refusal: nil, efforts: efforts)
    }

    static func csBucket(_ minutes: Double) -> Int? {
        guard let first = csBucketEdges.first, let last = csBucketEdges.last, minutes >= first, minutes <= last else {
            return nil
        }
        return csBucketEdges.lastIndex { $0 <= minutes }.map { min($0, csBucketEdges.count - 2) }
    }

    /// Route points at least `traceResolutionS` apart, sorted; the last point of each segment is kept.
    static func thinned(_ trace: [AthleteModelInputs.TracePoint]) -> [AthleteModelInputs.TracePoint] {
        let sorted = trace.sorted { ($0.segment, $0.seconds) < ($1.segment, $1.seconds) }
        var out: [AthleteModelInputs.TracePoint] = []
        for (index, p) in sorted.enumerated() {
            let lastOfSegment = index == sorted.count - 1 || sorted[index + 1].segment != p.segment
            if let last = out.last, last.segment == p.segment, p.seconds - last.seconds < traceResolutionS,
               !lastOfSegment { continue }
            out.append(p)
        }
        return out
    }

    /// Whether a window was one near-maximal effort: heart rate at its end high enough, and evenly paced.
    static func isNearMaximal(_ window: ArraySlice<AthleteModelInputs.TracePoint>,
                              heartRate: [AthleteModelInputs.HeartRatePoint], maxHeartRate: Double) -> Bool {
        guard let first = window.first, let last = window.last else { return false }
        let end = last.seconds
        let endHR = heartRate.lazy.filter { $0.seconds >= end - csEndHRSeconds && $0.seconds <= end + 5 }.map(\.bpm).max()
        guard let endHR, endHR >= csNearMaxHRFraction * maxHeartRate else { return false }
        let mean = (last.distanceM - first.distanceM) / (last.seconds - first.seconds)
        let points = Array(window)
        if points.count >= 5 {
            // Quarters of the window by time, each at least `csEvenPaceShare` of the mean speed.
            let span = last.seconds - first.seconds
            for q in 0..<4 {
                let a = first.seconds + span * Double(q) / 4, b = first.seconds + span * Double(q + 1) / 4
                guard let da = distance(at: a, in: points), let db = distance(at: b, in: points), b > a else {
                    return false
                }
                if (db - da) / (b - a) < csEvenPaceShare * mean { return false }
            }
        } else {
            for (a, b) in zip(points, points.dropFirst()) where b.seconds > a.seconds {
                if (b.distanceM - a.distanceM) / (b.seconds - a.seconds) < csEvenPaceShare * mean { return false }
            }
        }
        return true
    }

    /// The distance at `seconds`, linearly between the route points around it.
    static func distance(at seconds: Double, in points: [AthleteModelInputs.TracePoint]) -> Double? {
        guard let first = points.first, let last = points.last, seconds >= first.seconds - 1e-9,
              seconds <= last.seconds + 1e-9 else { return nil }
        for (a, b) in zip(points, points.dropFirst()) where seconds <= b.seconds + 1e-9 {
            guard b.seconds > a.seconds else { return b.distanceM }
            let f = min(1, max(0, (seconds - a.seconds) / (b.seconds - a.seconds)))
            return a.distanceM + f * (b.distanceM - a.distanceM)
        }
        return last.distanceM
    }

    // MARK: - Heart rate and VO₂max

    /// The resolved maximum as an estimate: the wearer's own setting is measured, a level held in workouts on two
    /// days personal (a lower bound of the true maximum, so its band reaches 5 bpm above), the age formula population
    /// (Gellish 2007, ±10 bpm, NOOP's round band for the spread of age formulas).
    static func maxHeartRate(_ resolved: MaxHeartRate.Resolved) -> StudioEstimate? {
        guard let bpm = resolved.bpm else { return nil }
        switch resolved.source {
        case .override: return StudioEstimate(value: bpm, basis: .measured, observations: 1)
        case .measured: return StudioEstimate(value: bpm, low: bpm, high: bpm + 5, basis: .personal,
                                              observations: MaxHeartRate.confirmingDays)
        case .gellish: return StudioEstimate(value: bpm, low: bpm - 10, high: bpm + 10, basis: .population)
        case .default: return nil
        }
    }

    /// The median of the last `restingWindowDays` resolved nights, its band the interquartile range.
    static func restingHeartRate(_ series: [String: Double], today: String) -> StudioEstimate? {
        let from = PlannedWeek.addDays(today, -(restingWindowDays - 1))
        let values = series.filter { $0.key >= from && $0.key <= today && $0.value > 0 }.map(\.value).sorted()
        guard let mid = median(values) else { return nil }
        return StudioEstimate(value: mid, low: quantile(values, 0.25), high: quantile(values, 0.75),
                              basis: .personal, observations: values.count)
    }

    /// The one VO₂max (`MeasuredVO2`) as an estimate: an entered lab value ±5 %, a strap field test ±10 %
    /// (the field formulas' error), a watch or Health Connect value ±15 % and personal, not measured (another device's
    /// estimate). NOOP bands.
    static func vo2max(_ reading: MeasuredVO2.Reading?) -> StudioEstimate? {
        guard let reading else { return nil }
        let v = reading.value
        switch reading.source {
        case .lab: return StudioEstimate(value: v, low: v * 0.95, high: v * 1.05, basis: .measured, observations: 1)
        case .strapTest: return StudioEstimate(value: v, low: v * 0.9, high: v * 1.1, basis: .measured, observations: 1)
        case .appleHealth, .healthConnect:
            return StudioEstimate(value: v, low: v * 0.85, high: v * 1.15, basis: .personal, observations: 1)
        }
    }

    // MARK: - Endurance habits

    /// Heart-rate drift against pace on steady runs (Pa:HR), percent: (EF first half − EF second half) ÷ EF first
    /// half, EF = speed ÷ heart rate; the median over the steady runs of the last `decouplingWindowDays`.
    static func aerobicDecoupling(runs: [AthleteModelInputs.Workout], maxHeartRate: Double?,
                                  today: String) -> StudioEstimate? {
        let from = PlannedWeek.addDays(today, -(decouplingWindowDays - 1))
        var values: [Double] = []
        for run in runs where run.day >= from && run.day <= today {
            if let v = decoupling(run, maxHeartRate: maxHeartRate) { values.append(v) }
        }
        values.sort()
        guard let mid = median(values) else { return nil }
        return StudioEstimate(value: mid, low: values.first ?? mid, high: values.last ?? mid, basis: .personal,
                              observations: values.count)
    }

    static func decoupling(_ run: AthleteModelInputs.Workout, maxHeartRate: Double?) -> Double? {
        let points = run.trace.sorted { $0.seconds < $1.seconds }
        guard Set(points.map(\.segment)).count == 1, let first = points.first, let last = points.last,
              last.seconds - first.seconds >= decouplingMinMinutes * 60, !run.heartRate.isEmpty else { return nil }
        let span = last.seconds - first.seconds
        // Steady: 5-minute speeds vary little.
        let chunks = Int(span / 300)
        var speeds: [Double] = []
        for c in 0..<chunks {
            let a = first.seconds + Double(c) * 300
            guard let da = distance(at: a, in: points), let db = distance(at: a + 300, in: points) else { continue }
            speeds.append((db - da) / 300)
        }
        guard speeds.count >= 4, let meanSpeed = mean(speeds), meanSpeed > 0 else { return nil }
        let sd = sqrt(speeds.reduce(0) { $0 + pow($1 - meanSpeed, 2) } / Double(speeds.count))
        guard sd / meanSpeed <= decouplingMaxSpeedCV else { return nil }
        let mid = first.seconds + span / 2
        let hr1 = mean(run.heartRate.filter { $0.seconds >= first.seconds && $0.seconds < mid }.map(\.bpm))
        let hr2 = mean(run.heartRate.filter { $0.seconds >= mid && $0.seconds <= last.seconds }.map(\.bpm))
        guard let hr1, let hr2, hr1 > 0, hr2 > 0 else { return nil }
        if let maxHeartRate, (hr1 + hr2) / 2 > decouplingMaxHRFraction * maxHeartRate { return nil }
        guard let dMid = distance(at: mid, in: points) else { return nil }
        let ef1 = (dMid - first.distanceM) / (mid - first.seconds) / hr1
        let ef2 = (last.distanceM - dMid) / (last.seconds - mid) / hr2
        guard ef1 > 0 else { return nil }
        return (ef1 - ef2) / ef1 * 100
    }

    /// Running minutes a week over the last `recentRunDays`, nil without a run.
    static func recentRunMinutesPerWeek(runs: [AthleteModelInputs.Workout], today: String) -> Int? {
        let from = PlannedWeek.addDays(today, -(recentRunDays - 1))
        let recent = runs.filter { $0.day >= from && $0.day <= today }
        guard !recent.isEmpty else { return nil }
        let minutes = recent.reduce(0.0) { $0 + $1.durationS / 60 }
        return Int((minutes / (Double(recentRunDays) / 7)).rounded())
    }

    /// Minutes a week per endurance sport over the last `recentRunDays`, the window running always had; nil without a
    /// session. The planner starts a ride, a swim or a row from it as it starts a run from the running minutes.
    static func recentMinutesPerWeek(_ workouts: [AthleteModelInputs.Workout], today: String)
        -> [PlannedDay.Family: Int]? {
        let from = PlannedWeek.addDays(today, -(recentRunDays - 1))
        let sports: Set<PlannedDay.Family> = [.running, .cycling, .walking, .hiking, .swimming, .rowing]
        let seconds = workouts.filter { $0.day >= from && $0.day <= today && sports.contains($0.family) }
            .reduce(into: [PlannedDay.Family: Double]()) { $0[$1.family, default: 0] += $1.durationS }
        return seconds.isEmpty ? nil : seconds.mapValues { Int(($0 / 60 / (Double(recentRunDays) / 7)).rounded()) }
    }

    /// The longest session per family over the last `longestDays`, minutes.
    static func longestRecentMinutes(_ workouts: [AthleteModelInputs.Workout], today: String)
        -> [PlannedDay.Family: Int] {
        let from = PlannedWeek.addDays(today, -(longestDays - 1))
        return workouts.filter { $0.day >= from && $0.day <= today }.reduce(into: [:]) { out, w in
            out[w.family] = max(out[w.family] ?? 0, Int((w.durationS / 60).rounded()))
        }
    }

    // MARK: - Recovery

    /// The kind of each session the recovery model reads, keyed by day: strength sessions from their sets,
    /// endurance sessions from their family, length and heart rate.
    static func recoverySessions(_ inputs: AthleteModelInputs, from: String, to: String)
        -> [(day: String, kind: StudioRecoveryKind)] {
        var out: [(day: String, kind: StudioRecoveryKind)] = []
        var bySession: [String: (day: String, hard: Double, legs: Double)] = [:]
        for set in inputs.strengthSets where set.day >= from && set.day <= to {
            if let rir = set.rir, rir > StudioConstants.hardSetRIRMax { continue }
            var entry = bySession[set.sessionId] ?? (set.day, 0, 0)
            entry.hard += 1
            if set.region == .legs { entry.legs += 1 }
            bySession[set.sessionId] = entry
        }
        for session in bySession.values where session.hard >= heavyStrengthMinHardSets {
            out.append((session.day, session.legs / session.hard >= lowerBodyShare ? .heavyLowerBody : .heavyUpperBody))
        }
        let maxHR = inputs.maxHeartRate.bpm
        for w in inputs.workouts where w.day >= from && w.day <= to {
            let minutes = w.durationS / 60
            switch w.family {
            case .strength, .mobility, .other: continue
            case .hiit:
                out.append((w.day, .intervals))
            case .walking:
                out.append((w.day, .easyEndurance))
            case .running, .cycling, .hiking, .swimming, .rowing:
                if minutes >= longEnduranceMinutes { out.append((w.day, .longEndurance)); continue }
                let hard = maxHR.map { m in
                    (w.avgHr.map { $0 >= intervalsAvgHRFraction * m } ?? false)
                        || (w.maxHr.map { $0 >= intervalsPeakHRFraction * m } ?? false)
                } ?? false
                out.append((w.day, hard ? .intervals : .easyEndurance))
            }
        }
        return out
    }

    /// Hours until Charge was back inside the usual band after sessions of each kind, in steps of 24 (one morning a
    /// day): the median over the sessions of the last `recoveryWindowDays` shrunk to the topic-10 prior. A session
    /// followed by another non-easy one the next day is left out, since the two cannot be told apart.
    static func recoveryHours(inputs: AthleteModelInputs, today: String) -> [StudioRecoveryKind: StudioEstimate] {
        let from = PlannedWeek.addDays(today, -(recoveryWindowDays - 1))
        let sessions = recoverySessions(inputs, from: from, to: today)
        let hardDays = Set(sessions.filter { $0.kind != .easyEndurance }.map(\.day))
        var hours: [StudioRecoveryKind: [Double]] = [:]
        var seen = Set<String>()
        for session in sessions {
            // One reading per day and kind.
            guard seen.insert(session.day + "|" + session.kind.rawValue).inserted else { continue }
            if hardDays.contains(PlannedWeek.addDays(session.day, 1)) { continue }
            guard let h = hoursBackInBand(after: session.day, charge: inputs.charge, today: today) else { continue }
            hours[session.kind, default: []].append(h)
        }
        var out: [StudioRecoveryKind: StudioEstimate] = [:]
        for kind in StudioRecoveryKind.allCases {
            let prior = recoveryPrior(kind)
            let values = (hours[kind] ?? []).sorted()
            out[kind] = StudioEstimate.shrunk(personal: median(values) ?? prior.hours, observations: values.count,
                                              prior: prior.hours, priorStrength: recoveryPriorStrength,
                                              spread: prior.spread)
        }
        return out
    }

    /// 24 × the first morning after `day` whose Charge is back at or above the usual band's lower edge, capped at
    /// `recoveryMaxDays`; nil without a usual band or without any morning read.
    static func hoursBackInBand(after day: String, charge: [String: Double], today: String) -> Double? {
        let baseline = (1...recoveryBaselineDays).compactMap { charge[PlannedWeek.addDays(day, -$0)] }.sorted()
        guard baseline.count >= recoveryMinBaselineDays, let mid = median(baseline) else { return nil }
        let mad = median(baseline.map { abs($0 - mid) }) ?? 0
        let lower = mid - max(recoveryBandRobustSDs * 1.4826 * mad, recoveryMinBandDrop)
        var read = false
        for k in 1...recoveryMaxDays {
            let next = PlannedWeek.addDays(day, k)
            guard next <= today else { break }
            guard let value = charge[next] else { continue }
            read = true
            if value >= lower { return Double(24 * k) }
        }
        // Not back within the window: counted at the cap, if the whole window has passed.
        return read && PlannedWeek.addDays(day, recoveryMaxDays) <= today ? Double(24 * recoveryMaxDays) : nil
    }

    // MARK: - Behaviour

    /// Planned entries that count for adherence: on the plan, past, and not rest.
    static func pastPlanned(_ planned: [PlannedDay], today: String) -> [PlannedDay] {
        let from = PlannedWeek.addDays(today, -(behaviourDays - 1))
        return planned.filter {
            $0.day >= from && $0.day < today && $0.intent != .rest
                && [.planned, .moved, .done, .skipped].contains($0.status)
        }
    }

    /// Done ÷ planned by weekday over the last `behaviourDays`, each weekday shrunk to the wearer's overall share.
    static func adherenceByWeekday(_ planned: [PlannedDay], today: String) -> [TrainingWeekday: StudioEstimate] {
        let past = pastPlanned(planned, today: today)
        guard !past.isEmpty else { return [:] }
        let overall = Double(past.filter { $0.status == .done }.count) / Double(past.count)
        let grouped = Dictionary(grouping: past) { PlannedWeek.weekday(of: $0.day) }
        return grouped.reduce(into: [:]) { out, entry in
            let share = Double(entry.value.filter { $0.status == .done }.count) / Double(entry.value.count)
            var e = StudioEstimate.shrunk(personal: share, observations: entry.value.count, prior: overall,
                                          priorStrength: adherencePriorStrength, spread: 0.5)
            e.low = max(0, e.low); e.high = min(1, e.high)
            out[entry.key] = e
        }
    }

    /// The median start (minutes after midnight) of the sessions on each weekday over the last `behaviourDays`.
    static func usualStartByWeekday(_ workouts: [AthleteModelInputs.Workout], today: String) -> [TrainingWeekday: Int] {
        let from = PlannedWeek.addDays(today, -(behaviourDays - 1))
        let grouped = Dictionary(grouping: workouts.filter { $0.day >= from && $0.day <= today }) {
            PlannedWeek.weekday(of: $0.day)
        }
        return grouped.reduce(into: [:]) { out, entry in
            guard entry.value.count >= usualStartMinSessions,
                  let mid = median(entry.value.map { Double($0.startMinute) }.sorted()) else { return }
            out[entry.key] = Int(mid.rounded())
        }
    }

    /// The share of a done entry's planned minutes the sessions of that day and family lasted (capped at 1.5 per
    /// entry), median over the last `behaviourDays`, shrunk to 1.0 (as planned).
    static func durationKept(planned: [PlannedDay], workouts: [AthleteModelInputs.Workout],
                             today: String) -> StudioEstimate? {
        let done = pastPlanned(planned, today: today).filter { $0.status == .done && ($0.durationMin ?? 0) > 0 }
        var shares: [Double] = []
        for entry in done {
            let same = workouts.filter { $0.day == entry.day && (entry.family == nil || $0.family == entry.family) }
            guard !same.isEmpty, let planned = entry.durationMin else { continue }
            let minutes = same.reduce(0.0) { $0 + $1.durationS / 60 }
            shares.append(min(1.5, minutes / Double(planned)))
        }
        shares.sort()
        guard let mid = median(shares) else { return nil }
        var e = StudioEstimate.shrunk(personal: mid, observations: shares.count, prior: 1.0,
                                      priorStrength: durationKeptPriorStrength, spread: 0.3)
        e.low = max(0, e.low)
        return e
    }

    // MARK: - Arithmetic

    static func dayNumber(_ day: String) -> Int { PlannedWeek.dayNumber(day) ?? 0 }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// Linear interpolation between order statistics of sorted values.
    static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let pos = q * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down)), hi = min(sorted.count - 1, lo + 1)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - Double(lo))
    }

    struct LineFit {
        let slope: Double, intercept: Double, rSquared: Double, slopeStandardError: Double
    }

    /// Ordinary least squares y = intercept + slope·x; nil with fewer than two distinct x.
    static func linearFit(_ xs: [Double], _ ys: [Double]) -> LineFit? {
        let n = Double(xs.count)
        guard xs.count == ys.count, xs.count >= 2, let mx = mean(xs), let my = mean(ys) else { return nil }
        let sxx = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        guard sxx > 0 else { return nil }
        let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let slope = sxy / sxx, intercept = my - slope * mx
        let sse = zip(xs, ys).reduce(0) { $0 + pow($1.1 - (intercept + slope * $1.0), 2) }
        let sst = ys.reduce(0) { $0 + ($1 - my) * ($1 - my) }
        let r2 = sst > 0 ? 1 - sse / sst : 1
        let se = xs.count > 2 ? sqrt(sse / (n - 2) / sxx) : 0
        return LineFit(slope: slope, intercept: intercept, rSquared: r2, slopeStandardError: se)
    }
}
