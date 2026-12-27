import Foundation
import StrandAnalytics
import StrandTraining

// MARK: - Training Studio: the plan run forward before it starts (plan point 3)
//
// What this simulates, and what it refuses to (docs/fork/training-studio/science.md topics 3, 7, 8 and the first of
// its three findings; TRAINING_LOAD_PLAN.md §9.2 and §9.5):
//
//   - PLANNED LOAD, per lane, in the units the Training Load screen shows. Cardio sessions are priced with the
//     lane's own Banister TRIMP in its average-heart-rate form (`StrainScorer.banisterAverageTRIMP`), each step at
//     the middle of the heart-rate zone its target names (`HRZones`, `StudioEffort.zone`); a walk counts only the
//     steps at or above the moderate edge of the heart-rate reserve, as the lane prices a walk
//     (`CardioLoadPricing.isWalking`, `ActiveMinutes.moderateReserve`, Q69). Strength sessions are priced with the
//     strength lane's effort-weighted working sets (`TrainingLoad.strengthLoad`), each set's planned repetitions in
//     reserve read as RPE (`TrainingEffortRating`). The two lanes are never added: there is no exchange rate between
//     a heart-rate minute and a hard set (`TrainingLoad.swift`), so `run` simulates one lane at a time.
//   - THE LOAD CURVE, not a performance forecast. The planned load runs through the app's one fitness-fatigue
//     recurrence (`TrainingLoadEngine`) with the Studio's fixed time constants (`StudioConstants.banisterTau*`, never
//     fitted per person: `banisterFitPerPerson` is false), seeded from the wearer's own recent lane history, so the
//     first simulated day continues the real curve. "Form" is fitness minus fatigue in the load's own units: a
//     description of how load is built up and shed, never "your form on race day".
//   - VALLEYS: days where that curve dips to a local low below the wearer's usual range of it (their own last six
//     weeks, mean minus one standard deviation). No usual range, no valleys: nothing is judged before the wearer's
//     usual exists (Q10).
//   - GOAL BANDS (`StudioGoalOutlook`), each a `StudioEstimate` with its basis and observations:
//       race     -> the course model's finishing time (below), nil without a critical speed or a known result;
//       strength -> an estimated-1RM band from the wearer's own weekly gain rate over the plan's strength weeks,
//                   nil without a personal rate;
//       health   -> the WHO moderate-equivalent minutes a week the plan reaches, scaled by the wearer's own
//                   adherence when it is known, else the plan's own range labelled as population (it assumes every
//                   session is done, which no data of the wearer says).
//
// RACE TIME. One model answers it, the course model behind the race page (`EnduranceRace`, science.md topics 17 to 19):
// the host hands over the page's own time, and without one a running race is read on a level course
// (`EnduranceRace.levelTime`). This file had a model of its own until 2026-12-22; it carried one exponent to every
// distance and gave a marathon about 3 percent faster, so a wearer saw two times for one race. The error of critical
// speed from training data went with it into `EnduranceRace.ability`. No change of critical speed over the plan is
// assumed: the evidence gives no personal rate of gain, so the time is "at today's fitness" and never a promise.
//
// Analysis migration required: no. Computed on read from the plan, the stored profile and the lane history; nothing is
// stored.

public enum PlanSimulation {

    public typealias DailyLoad = TrainingLoadEngine.DailyLoad

    /// The recurrence's settings: the Studio's fixed time constants, seeded on the first week of the series and usable
    /// from it, so a plan without history still gets a curve (seeded at the wearer's usual load, see `run`).
    public static let configuration = TrainingLoadEngine.Configuration(
        chronicTimeConstantDays: StudioConstants.banisterTauFitnessDays,
        acuteTimeConstantDays: StudioConstants.banisterTauFatigueDays,
        primeDays: 7, minimumDays: 7, establishedDays: 42)

    /// Days of history the wearer's usual daily load is the mean of.
    public static let usualWindowDays = 28
    /// A gap this long or shorter between the last history day and the first simulated day is bridged at the usual
    /// load; a longer one means the history no longer describes the wearer, and the curve starts from the usual load.
    public static let maximumBridgeDays = 7
    /// Modelled history days the usual range of form is read from, and the fewest it needs.
    public static let usualFormWindowDays = 42
    public static let minimumUsualFormDays = 14

    // MARK: Running the plan forward

    /// The plan run forward on one lane from `from` (yyyy-MM-dd) to its last day.
    ///
    /// `history` is the lane's own daily load (`TrainingLoadEngine.DailyLoad`, nil for a day without an observation)
    /// up to the day before `from`; later rows are ignored. Days of the simulation before the plan starts, and a short
    /// gap between the history and `from`, carry the wearer's usual daily load. The outlooks do not depend on the lane.
    public static func run(plan: StudioPlan, profile: AthleteProfile, history: [DailyLoad], from: String,
                           lane: TrainingLaneKind = .cardio, strengthRPEHistory: [Double] = [],
                           catalog: [TrainingExercise] = [],
                           raceTimes: [String: TimeRange] = [:]) -> StudioForecast {
        let goalOutlooks = outlooks(plan: plan, profile: profile, from: from, catalog: catalog, raceTimes: raceTimes)
        let end = StudioDay.add(plan.startDay, plan.totalWeeks * 7 - 1)
        guard plan.totalWeeks > 0, let span = StudioDay.days(from: from, to: end), span >= 0 else {
            return StudioForecast(days: [], outlooks: goalOutlooks, valleys: [])
        }
        let planned = plannedLoad(plan: plan, profile: profile, lane: lane, strengthRPEHistory: strengthRPEHistory)
        let past = history.filter { $0.day < from }.sorted { $0.day < $1.day }
        let usual = usualDailyLoad(past, before: from)
        let future: [DailyLoad] = (0...span).map { k in
            let day = StudioDay.add(from, k)
            return DailyLoad(day: day, load: day < plan.startDay ? usual : (planned[day] ?? 0))
        }
        let dayBefore = StudioDay.add(from, -1)

        // Seeded from the real history when it reaches (nearly) up to `from` and the engine models its last day.
        var seededFromHistory = false
        var points: [TrainingLoadEngine.Point] = []
        if let last = past.last?.day, let gap = StudioDay.days(from: last, to: from), gap - 1 <= maximumBridgeDays {
            let bridge = (1..<max(1, gap)).map { DailyLoad(day: StudioDay.add(last, $0), load: usual) }
            let result = TrainingLoadEngine.evaluate(days: past + bridge + future, through: end,
                                                     configuration: configuration)
            if result.points.contains(where: { $0.day == dayBefore }) {
                points = result.points
                seededFromHistory = true
            }
        }
        if !seededFromHistory {
            // No usable history: one priming week at the usual load (zero without any), so day one has a state.
            let prime = (1...configuration.primeDays).reversed().map { DailyLoad(day: StudioDay.add(from, -$0), load: usual) }
            points = TrainingLoadEngine.evaluate(days: prime + future, through: end, configuration: configuration).points
        }

        let days = forecastDays(points, from: from)
        // The usual range of form comes from observed history days only, never from bridged or primed ones.
        let observed = Set(past.compactMap { $0.load == nil ? nil : $0.day })
        let usualLow = seededFromHistory ? usualFormLow(points.filter { $0.day < from && observed.contains($0.day) })
                                         : nil
        // The real past shown before the plan: observed history only, from the first observed day of the window on.
        var shownPast: [StudioForecast.Day] = []
        if seededFromHistory {
            let start = StudioDay.add(from, -pastShownDays)
            let firstObserved = observed.filter { $0 >= start }.min()
            if let firstObserved { shownPast = forecastDays(points, from: firstObserved).filter { $0.day < from } }
        }
        return StudioForecast(days: days, outlooks: goalOutlooks, valleys: valleys(days, below: usualLow),
                              past: shownPast)
    }

    /// Days of the wearer's real past the forecast shows before the plan.
    static let pastShownDays = 42

    /// Planned load per day (yyyy-MM-dd) of one lane, every week of the plan read through `StudioPlan.datedWeek`.
    public static func plannedLoad(plan: StudioPlan, profile: AthleteProfile, lane: TrainingLaneKind,
                                   strengthRPEHistory: [Double] = []) -> [String: Double] {
        var out: [String: Double] = [:]
        for w in 0..<plan.totalWeeks {
            for (day, session) in plan.datedWeek(w) {
                let load = lane == .cardio ? cardioLoad(session, profile: profile)
                                           : strengthLoad(session, rpeHistory: strengthRPEHistory)
                out[day, default: 0] += load
            }
        }
        return out
    }

    /// One session's cardio-lane load: Banister TRIMP of each step at its average heart rate (`timedSteps`).
    public static func cardioLoad(_ session: StudioSession, profile: AthleteProfile) -> Double {
        let hr = HeartRates(profile)
        let walking = CardioLoadPricing.isWalking(sport: session.family.rawValue)
        return timedSteps(session, profile: profile).reduce(0) { sum, step in
            if walking, hr.reserveShare(step.heartRate) < ActiveMinutes.moderateReserve { return sum }
            return sum + (StrainScorer.banisterAverageTRIMP(minutes: step.minutes, averageHR: step.heartRate,
                                                            maxHR: hr.max, restingHR: hr.resting,
                                                            sex: profile.sex.rawValue) ?? 0)
        }
    }

    /// One session's strength-lane load: effort-weighted working sets, each set's planned repetitions in reserve read
    /// as RPE; a set without one takes the lane's unrated weight (the wearer's own median with `rpeHistory`).
    public static func strengthLoad(_ session: StudioSession, rpeHistory: [Double] = []) -> Double {
        guard case .strength(let strength) = session.content else { return 0 }
        let rpes: [Double?] = strength.exercises.flatMap { exercise in
            exercise.sets.filter { $0.kind != .warmup }.map { set in
                set.rir.flatMap { TrainingEffortRating(scale: .rir, value: $0)?.converted(to: .rpe)?.value }
            }
        }
        guard !rpes.isEmpty else { return 0 }
        return TrainingLoad.strengthLoad(setRpes: rpes, historicalRpes: rpeHistory).weightedSets
    }

    // MARK: Steps and heart rate

    /// The wearer's heart-rate anchors for pricing: the profile's values, else the scorer's start values.
    struct HeartRates {
        let max: Double
        let resting: Double
        init(_ profile: AthleteProfile) {
            max = profile.maxHeartRate?.value ?? Double(StrainScorer.defaultMaxHR())
            resting = profile.restingHeartRate?.value ?? StrainScorer.defaultRestingHR
        }
        /// Share of the heart-rate reserve `bpm` stands at, 0 to 1.
        func reserveShare(_ bpm: Double) -> Double {
            let reserve = max - resting
            return reserve > 0 ? Swift.min(1, Swift.max(0, (bpm - resting) / reserve)) : 0
        }
        /// The middle of zone `zone` (1 to 5) on the app's five-zone scale.
        func zoneMiddle(_ zone: Int) -> Double {
            let z = HRZones.zones(maxHR: max).zones[Swift.min(Swift.max(zone, 1), 5) - 1]
            return (z.lower + z.upper) / 2
        }
    }

    /// A session as minutes at an average heart rate, step by step. A step of known length takes its time (a distance
    /// at the target's speed); steps of open length share what is left of the session's planned minutes. A session
    /// without steps is its planned minutes at its effort. Strength, mobility and rest give none.
    static func timedSteps(_ session: StudioSession, profile: AthleteProfile) -> [(minutes: Double, heartRate: Double)] {
        let hr = HeartRates(profile)
        let cs = profile.criticalSpeed?.value
        let sessionHR = hr.zoneMiddle(session.effort.zone)
        switch session.content {
        case .fixed:
            return session.minutes > 0 ? [(Double(session.minutes), sessionHR)] : []
        case .endurance(let endurance):
            let steps = endurance.flattened
            guard !steps.isEmpty else { return session.minutes > 0 ? [(Double(session.minutes), sessionHR)] : [] }
            let read = steps.map { step -> (minutes: Double?, heartRate: Double) in
                let bpm = heartRate(step.target, sessionHR: sessionHR, hr: hr, cs: cs)
                return (minutes(step, cs: cs), bpm)
            }
            let known = read.compactMap(\.minutes).reduce(0, +)
            let open = read.filter { $0.minutes == nil }.count
            let share = open > 0 ? max(0, Double(session.minutes) - known) / Double(open) : 0
            return read.map { ($0.minutes ?? share, $0.heartRate) }.filter { $0.0 > 0 }
        case .strength, .mobility, .rest:
            return []
        }
    }

    /// The average heart rate a target stands for: its own beats, else the middle of its zone.
    static func heartRate(_ target: StudioTarget?, sessionHR: Double, hr: HeartRates, cs: Double?) -> Double {
        guard let target else { return sessionHR }
        switch target {
        case .heartRate(let low, let high): return Double(low + high) / 2
        case .zone(let z): return hr.zoneMiddle(z)
        case .pace(let fast, let slow):
            if let cs, cs > 0, fast + slow > 0 {
                let share = 1000 / (Double(fast + slow) / 2) / cs
                return hr.zoneMiddle(StudioTarget.criticalSpeedShare(low: share, high: share).effort.zone)
            }
            return hr.zoneMiddle(target.effort.zone)
        default: return hr.zoneMiddle(target.effort.zone)
        }
    }

    /// A step's minutes when its length says them, nil for an open step or a distance without a speed.
    static func minutes(_ step: StudioStep, cs: Double?) -> Double? {
        switch step.length {
        case .seconds(let s): return Double(s) / 60
        case .untilHeartRateBelow(_, let maxSeconds): return Double(maxSeconds) / 60
        case .open: return nil
        case .meters(let m):
            guard let speed = speed(step.target, cs: cs), speed > 0 else { return nil }
            return m / speed / 60
        }
    }

    /// Metres per second a target asks for, when it names one.
    static func speed(_ target: StudioTarget?, cs: Double?) -> Double? {
        switch target {
        case .pace(let fast, let slow)?: return fast + slow > 0 ? 1000 / (Double(fast + slow) / 2) : nil
        case .criticalSpeedShare(let low, let high)?: return cs.map { $0 * (low + high) / 2 }
        default: return nil
        }
    }

    // MARK: Usual load and valleys

    /// Mean daily load over the `usualWindowDays` before `day`, zero without any observation there.
    static func usualDailyLoad(_ past: [DailyLoad], before day: String) -> Double {
        let first = StudioDay.add(day, -usualWindowDays)
        let loads = past.filter { $0.day >= first && $0.day < day }.compactMap(\.load)
        return loads.isEmpty ? 0 : loads.reduce(0, +) / Double(loads.count)
    }

    /// The lower edge of the wearer's usual form: mean minus one standard deviation over the last
    /// `usualFormWindowDays` modelled history days; nil with fewer than `minimumUsualFormDays`.
    static func usualFormLow(_ history: [TrainingLoadEngine.Point]) -> Double? {
        let form = history.suffix(usualFormWindowDays).map(\.balance)
        guard form.count >= minimumUsualFormDays else { return nil }
        let mean = form.reduce(0, +) / Double(form.count)
        let sd = (form.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(form.count - 1)).squareRoot()
        return mean - sd
    }

    /// Days where form reaches a local low below `low`: lower than the day before and not higher than the day after
    /// (the first day of a flat bottom). None without a usual range.
    static func valleys(_ days: [StudioForecast.Day], below low: Double?) -> [String] {
        guard let low, days.count >= 3 else { return [] }
        var out: [String] = []
        for i in 1..<(days.count - 1) {
            let f = days[i].form
            if f < low, f < days[i - 1].form, f <= days[i + 1].form { out.append(days[i].day) }
        }
        return out
    }

    /// The forecast days from `from` on. Form is read the morning of each day: the balance after the day before,
    /// so a race day shows how fresh the wearer starts it, not the dip its own load causes that evening.
    static func forecastDays(_ points: [TrainingLoadEngine.Point], from: String) -> [StudioForecast.Day] {
        points.indices.compactMap { i in
            let point = points[i]
            guard point.day >= from else { return nil }
            let morning = i > 0 ? points[i - 1].balance : point.balance
            return StudioForecast.Day(day: point.day, load: point.load, fitness: point.chronicLoad,
                                      fatigue: point.acuteLoad, form: morning)
        }
    }

    // MARK: Goal outlooks

    /// What the plan is expected to do for each goal, from `from` on. Goals without a model here (muscle, mobility,
    /// sport, weight loss, maintain) are left out; a modelled goal without the data it needs has `expected` nil.
    /// `catalog` resolves a goal lift's id to the key the wearer's 1RM is stored under.
    public static func outlooks(plan: StudioPlan, profile: AthleteProfile, from: String,
                                catalog: [TrainingExercise] = [],
                                raceTimes: [String: TimeRange] = [:]) -> [StudioGoalOutlook] {
        plan.goals.goals.compactMap { goal in
            switch goal.kind {
            case .race: return raceOutlook(goal, plan: plan, profile: profile, from: from,
                                                  time: raceTimes[goal.id])
            case .strength: return strengthOutlook(goal, plan: plan, profile: profile, from: from, catalog: catalog)
            case .health: return healthOutlook(goal, plan: plan, profile: profile, from: from)
            default: return nil
            }
        }
    }

    /// The plan's weeks (index, dated sessions) that overlap `from` ... `through`, sessions outside it dropped.
    static func weeks(_ plan: StudioPlan, from: String, through: String?) -> [(index: Int, sessions: [StudioSession])] {
        (0..<plan.totalWeeks).compactMap { w in
            let s = plan.datedWeek(w).filter { entry in entry.day >= from && (through.map { entry.day <= $0 } ?? true) }
            let start = plan.weekStart(w), end = StudioDay.add(start, 6)
            guard end >= from, through.map({ start <= $0 }) ?? true else { return nil }
            return (w, s.map(\.session))
        }
    }

    /// `time` is the race page's own time, course and weather included, when the host knows it. Without it a running
    /// race reads the same course model on a level course, so the forecast and the race page never disagree.
    static func raceOutlook(_ goal: StudioGoal, plan: StudioPlan, profile: AthleteProfile,
                            from: String, time: TimeRange? = nil) -> StudioGoalOutlook {
        let family = goal.family ?? .running, families = goal.families.isEmpty ? [family] : goal.families
        let raceWeeks = weeks(plan, from: from, through: goal.dueDay)
        let served = raceWeeks.filter { week in
            week.sessions.filter { s in families.contains(s.family) && { if case .endurance = s.content { return true }
                                                                 return false }() }.count
                >= StudioConstants.maintainEnduranceSessions
        }.count
        let coverage = raceWeeks.isEmpty ? 0 : Double(served) / Double(raceWeeks.count)
        guard let time = time ?? EnduranceRace.levelTime(goal, profile: profile) else {
            return StudioGoalOutlook(goalId: goal.id, measure: .raceTimeS, now: nil, expected: nil, coverage: coverage)
        }
        let estimate = EnduranceRace.estimate(time, goal: goal, profile: profile)
        return StudioGoalOutlook(goalId: goal.id, measure: .raceTimeS, now: estimate.value, expected: estimate,
                                 coverage: coverage)
    }

    static func strengthOutlook(_ goal: StudioGoal, plan: StudioPlan, profile: AthleteProfile,
                                from: String, catalog: [TrainingExercise] = []) -> StudioGoalOutlook {
        let span = weeks(plan, from: from, through: goal.dueDay).filter { !plan.isLighterWeek($0.index) }
        let strengthCount = span.map { $0.sessions.filter { s in
            if case .strength = s.content { return true }
            return false
        }.count }
        let strengthWeeks = strengthCount.filter { $0 > 0 }.count
        let served = strengthCount.filter { $0 >= StudioConstants.strengthFrequencyPerPattern.lowerBound }.count
        let coverage = span.isEmpty ? 0 : Double(served) / Double(span.count)
        let maxima = goal.lifts.map { profile.oneRepMax(ofExercise: $0.exerciseId, catalog: catalog) }
        guard !maxima.isEmpty, maxima.allSatisfy({ $0 != nil }) else {
            return StudioGoalOutlook(goalId: goal.id, measure: .oneRepMaxKg, now: nil, expected: nil, coverage: coverage)
        }
        let lifts = maxima.compactMap { $0 }
        let now = lifts.reduce(0) { $0 + $1.value }
        // Only the wearer's own rate moves the band; a population rate would look personal and is not used.
        guard let gain = profile.strengthGainPerWeek, gain.basis != .population, gain.observations > 0 else {
            return StudioGoalOutlook(goalId: goal.id, measure: .oneRepMaxKg, now: now, expected: nil, coverage: coverage)
        }
        let n = Double(strengthWeeks)
        let value = lifts.reduce(0) { $0 + $1.value * pow(1 + gain.value, n) }
        let low = lifts.reduce(0) { $0 + $1.low * pow(1 + min(gain.low, gain.value), n) }
        let high = lifts.reduce(0) { $0 + $1.high * pow(1 + max(gain.high, gain.value), n) }
        let estimate = StudioEstimate(value: value, low: low, high: high, basis: .personal,
                                      observations: gain.observations)
        return StudioGoalOutlook(goalId: goal.id, measure: .oneRepMaxKg, now: now, expected: estimate,
                                 coverage: coverage)
    }

    /// Moderate-equivalent minutes a session gives (WHO 2020: vigorous minutes count double), read from its steps'
    /// heart rate against the reserve edges the WHO minutes use (`ActiveMinutes`).
    static func equivalentMinutes(_ session: StudioSession, profile: AthleteProfile) -> Double {
        let hr = HeartRates(profile)
        var moderate = 0.0, vigorous = 0.0
        for step in timedSteps(session, profile: profile) {
            let share = hr.reserveShare(step.heartRate)
            if share >= ActiveMinutes.vigorousReserve { vigorous += step.minutes }
            else if share >= ActiveMinutes.moderateReserve { moderate += step.minutes }
        }
        // `ActiveMinutesDay.equivalentMinutes` is the one place vigorous minutes count double; it counts whole minutes.
        return Double(ActiveMinutesDay(sessionModerate: Int(moderate.rounded()),
                                       sessionVigorous: Int(vigorous.rounded())).equivalentMinutes)
    }

    static func healthOutlook(_ goal: StudioGoal, plan: StudioPlan, profile: AthleteProfile,
                              from: String) -> StudioGoalOutlook {
        let span = weeks(plan, from: from, through: goal.dueDay)
        guard !span.isEmpty else {
            return StudioGoalOutlook(goalId: goal.id, measure: .activeMinutesPerWeek, now: nil, expected: nil,
                                     coverage: 0)
        }
        let personal = profile.adherenceByWeekday.filter { $0.value.basis != .population }
        let kept = profile.durationKept.flatMap { $0.basis == .population ? nil : $0 }
        let fallback = personal.isEmpty ? nil : personal.values.reduce(0) { $0 + $1.value } / Double(personal.count)
        var planned: [Double] = [], value = 0.0, low = 0.0, high = 0.0
        for week in span {
            var total = 0.0
            for session in week.sessions {
                let minutes = equivalentMinutes(session, profile: profile)
                total += minutes
                let done = personal[session.weekday]
                value += minutes * (done?.value ?? fallback ?? 1) * (kept?.value ?? 1)
                low += minutes * (done?.low ?? fallback ?? 1) * (kept?.low ?? 1)
                high += minutes * (done?.high ?? fallback ?? 1) * (kept?.high ?? 1)
            }
            planned.append(total)
        }
        let weeksCount = Double(span.count)
        let estimate: StudioEstimate
        if personal.isEmpty {
            // As planned: every session done. That is an assumption, not the wearer's data, so it says population.
            estimate = StudioEstimate(value: planned.reduce(0, +) / weeksCount, low: planned.min(), high: planned.max(),
                                      basis: .population, observations: 0)
        } else {
            let observations = personal.values.reduce(0) { $0 + $1.observations }
            estimate = StudioEstimate(value: value / weeksCount, low: max(0, min(low, value)) / weeksCount,
                                      high: max(high, value) / weeksCount, basis: .personal, observations: observations)
        }
        let coverage = estimate.value / Double(StudioConstants.whoModerateMinutes.lowerBound)
        return StudioGoalOutlook(goalId: goal.id, measure: .activeMinutesPerWeek, now: nil, expected: estimate,
                                 coverage: coverage)
    }
}
