import Foundation
import StrandAnalytics
import WhoopStore
import StrandCore
import StrandTraining

/// The Strength and Cardio lane readings, computed as of any day.
///
/// Training Load, Cardio and Strength all show "this lane against your usual", and tapping from one to
/// another must never change the figure. So there is exactly one computation, and the only thing a
/// screen chooses is the day it is read through.
enum TrainingLoadLanes {
    /// History a reading needs before its day: the days `LaneEngine` reads (each day's eight-week
    /// comparison, the hysteresis warm-up and the longest below-usual run), plus the 28 days of earlier
    /// ratings the first of those days weights its unrated sets with. Data older than this does not move
    /// a reading.
    static let lookbackDays = LaneEngine.dependencyDays + TrainingLoad.baselineWindow

    struct CardioSeries: Sendable {
        let byDay: [String: Double]
        /// Days that held training the data could not price. They leave both comparison windows rather
        /// than counting as rest, so a gap in the measurement is never reported as a drop in training.
        let unknownDays: Set<String>
        let measured: Bool
        /// Cardio sessions per day and their minutes — what the lane's guards read.
        let activity: LaneActivity
    }

    /// What the lanes' guards read from the store beyond the sessions of the window: the WHO minutes "enough?"
    /// counts (`WHOGuideline.minutes` over the stored `active_min_*` series, Q69), which the cardio low-volume guard
    /// reads too, and the first day of each lane's whole history, which the learning phase counts from (Q10). Read
    /// once through `history(reader:fromDay:toDay:)`, the one resolver every reader uses.
    ///
    /// It also carries the breaks (Q73): the days of any source that held training, and the pause days
    /// `TrainingComeback.pauseDays` makes of them and of a break or illness the wearer declared, which both lanes
    /// leave out of their comparison windows.
    struct History: Sendable, Equatable {
        var whoMinutesByDay: [String: Double]?
        var start: LaneHistoryStart
        var trainingDays: Set<String>
        var pauseDays: Set<String>
        /// A break or illness the wearer declared is in force now.
        var declaredAway: Bool
        /// The day the wearer said they were back on their feet after an illness (`IllnessComeback`), which starts
        /// the light week however short the illness was.
        var illnessEndedOn: String?

        init(whoMinutesByDay: [String: Double]?, start: LaneHistoryStart, trainingDays: Set<String> = [],
             pauseDays: Set<String> = [], declaredAway: Bool = false, illnessEndedOn: String? = nil) {
            self.whoMinutesByDay = whoMinutesByDay
            self.start = start
            self.trainingDays = trainingDays
            self.pauseDays = pauseDays
            self.declaredAway = declaredAway
            self.illnessEndedOn = illnessEndedOn
        }

        /// Nothing read from the store: guards fall back to session minutes and the series' own first day.
        static let none = History(whoMinutesByDay: nil, start: .unknown)

        /// Where the wearer stands on `today`: away, back in the light week, or neither (`TrainingComeback`).
        func comeback(today: String) -> TrainingComeback.Reading {
            TrainingComeback.reading(trainingDays: trainingDays, today: today, declaredAway: declaredAway,
                                     illnessEndedOn: illnessEndedOn)
        }
    }

    /// The days the wearer declared away, from `fromDay` through `toDay`: the current "on break" or "sick" status,
    /// from the day it was set to the day it ends (Q73). Injured is not away: the wearer may still train around it.
    static func declaredAwayDays(fromDay: String, toDay: String, status: ActivityStatus = ActivityStatusStore.load(),
                                 tzOffsetSeconds: Int = TimeZone.current.secondsFromGMT()) -> Set<String> {
        guard status.state == .onBreak || status.state == .sick else { return [] }
        let first = max(fromDay, AnalyticsEngine.dayString(Int(status.setAt.timeIntervalSince1970), offsetSec: tzOffsetSeconds))
        let last = min(toDay, status.validUntil.map {
            AnalyticsEngine.dayString(Int($0.timeIntervalSince1970) - 1, offsetSec: tzOffsetSeconds) } ?? toDay)
        var out = Set<String>()
        var day = first
        while day <= last { out.insert(day); day = WeeklyDigestEngine.addDays(day, 1) }
        return out
    }

    /// The lanes' store reads for a window from `fromDay` through `toDay`.
    static func history(reader: StoreReader, fromDay: String, toDay: String,
                        tzOffsetSeconds: Int = TimeZone.current.secondsFromGMT()) async -> History {
        let stored = await reader.storedActiveMinutesByDay(fromDay: fromDay, toDay: toDay)
        let fromTs = PlannedWeek.dayNumber(fromDay).map { $0 * 86_400 - tzOffsetSeconds } ?? 0
        let toTs = PlannedWeek.dayNumber(toDay).map { ($0 + 1) * 86_400 - tzOffsetSeconds } ?? Int.max
        let starts = (try? await reader.store.trainingStarts(fromTs: fromTs, toTs: toTs)) ?? []
        let trainingDays = Set(starts.map { AnalyticsEngine.dayString($0, offsetSec: tzOffsetSeconds) })
        let declared = declaredAwayDays(fromDay: fromDay, toDay: toDay, tzOffsetSeconds: tzOffsetSeconds)
        let status = ActivityStatusStore.load().state
        return History(whoMinutesByDay: WHOGuideline.minutes(stored),
                       start: await reader.laneHistoryStart(tzOffsetSeconds: tzOffsetSeconds),
                       trainingDays: trainingDays,
                       pauseDays: TrainingComeback.pauseDays(trainingDays: trainingDays, from: fromDay, through: toDay,
                                                             declared: declared),
                       declaredAway: status == .onBreak || status == .sick,
                       illnessEndedOn: IllnessComeback.endedOn())
    }

    /// `history(reader:fromDay:toDay:)` over the `days` days up to `now`, the window the lanes are read over.
    static func history(reader: StoreReader, days: Int, now: Int = Int(Date().timeIntervalSince1970)) async -> History {
        await history(reader: reader,
                      fromDay: StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(now - days * 86_400))),
                      toDay: StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(now))))
    }

    static func strengthByDay(_ workouts: [HevyWorkout], tzOffsetSeconds: Int) -> [String: Double] {
        StrengthSession.weightedSetsByDay(workouts, tzOffsetSeconds: tzOffsetSeconds)
    }

    /// The cardio lane as daily loads up to yesterday, the unit the Training Load screen and the Studio's forecast share:
    /// priced load per day, zero for a day without cardio, nil for a day whose training could not be priced. Days before
    /// the wearer's first cardio workout are left out, so they never read as rest. One rule for the iPhone's
    /// `Repository.cardioLaneDailyLoads` and the Android core's Studio host.
    static func cardioDailyLoads(byDay: [String: Double], unknownDays: Set<String>, firstCardio: String?, today: String,
                                 days: Int = lookbackDays) -> [TrainingLoadEngine.DailyLoad] {
        let first = firstCardio ?? byDay.keys.min() ?? today
        return (1...days).reversed().compactMap { back -> TrainingLoadEngine.DailyLoad? in
            let day = StudioDay.add(today, -back)
            guard day >= first else { return nil }
            return TrainingLoadEngine.DailyLoad(day: day, load: unknownDays.contains(day) ? nil : byDay[day] ?? 0)
        }
    }

    static func cardioSeries(sessions: [UnifiedTrainingSession], resolution: TrainingCardioLoadResolution,
                             tzOffsetSeconds: Int, history: History) -> CardioSeries {
        let series = TrainingLoadPreparation.cardioDailyLoad(sessions: sessions, loads: resolution.loads,
                                                       duplicates: resolution.duplicateSessionIds,
                                                       tzOffsetSeconds: tzOffsetSeconds)
        return CardioSeries(byDay: series.byDay, unknownDays: series.unknownDays, measured: series.measured,
                            activity: cardioActivity(sessions: sessions, duplicates: resolution.duplicateSessionIds,
                                                     tzOffsetSeconds: tzOffsetSeconds, history: history))
    }

    /// Strength sessions per day and their minutes, for the lane's guards, and the lane's first history day.
    static func strengthActivity(_ workouts: [HevyWorkout], tzOffsetSeconds: Int, history: History) -> LaneActivity {
        var sessions: [String: Int] = [:]
        var minutes: [String: Double] = [:]
        for workout in workouts {
            let day = AnalyticsEngine.dayString(workout.startTs, offsetSec: tzOffsetSeconds)
            sessions[day, default: 0] += 1
            minutes[day, default: 0] += Double(max(0, workout.endTs - workout.startTs)) / 60
        }
        return LaneActivity(sessionsByDay: sessions, minutesByDay: minutes, firstHistoryDay: history.start.strength,
                            pauseDays: history.pauseDays)
    }

    /// Cardio sessions per day and their minutes, for the lane's guards: every non-strength session long
    /// enough to be priced, whether or not its heart rate could be, and each bout counted once. The low-volume
    /// guard reads the WHO minutes of `history` instead of session length when they were read, the same series
    /// "enough?" counts, so a slow stroll below the moderate edge never lifts the cap (Q69).
    static func cardioActivity(sessions: [UnifiedTrainingSession], duplicates: Set<String>,
                               tzOffsetSeconds: Int, history: History) -> LaneActivity {
        var count: [String: Int] = [:]
        var minutes: [String: Double] = [:]
        for session in sessions where session.kind != .strength && !duplicates.contains(session.id) {
            let window = session.row.endTs - session.row.startTs
            guard window >= CardioLoadPricing.cardioLoadMinimumSeconds else { continue }
            let day = AnalyticsEngine.dayString(session.row.startTs, offsetSec: tzOffsetSeconds)
            count[day, default: 0] += 1
            minutes[day, default: 0] += (session.row.durationS ?? Double(window)) / 60
        }
        return LaneActivity(sessionsByDay: count, minutesByDay: minutes, whoMinutesByDay: history.whoMinutesByDay,
                            firstHistoryDay: history.start.cardio, pauseDays: history.pauseDays)
    }

    /// `activity` is the lane's `strengthActivity`, read with the store's `History`.
    static func strengthLane(workouts: [HevyWorkout], byDay: [String: Double], activity: LaneActivity,
                             through day: String, tzOffsetSeconds: Int) -> TrainingLoadPreparation.Lane {
        let recent = inLastSeven(workouts, through: day, tzOffsetSeconds: tzOffsetSeconds) { $0.startTs }
        let pooled = StrengthSession.strengthLoad(recent)
        let reading = LaneEngine.reading(dailyByDay: byDay, activity: activity, lane: .strength, through: day)
        return TrainingLoadPreparation.Lane(
            sevenDayTotal: lastSeven(byDay, through: day),
            sevenDayWorkingSets: recent.flatMap { $0.exercises.flatMap(\.workingSets) }.count,
            trend: comparisonTrend(reading),
            relative: reading.relative,
            isLowerBound: false,
            distribution: TrainingLoad.distribution(dailyByDay: byDay, through: day),
            weekOverWeek: TrainingLoad.weekOverWeek(dailyByDay: byDay, through: day),
            measuredCount: pooled.ratedSets,
            possibleCount: pooled.workingSets,
            reading: reading)
    }

    static func cardioLane(sessions: [UnifiedTrainingSession], resolution: TrainingCardioLoadResolution,
                           series: CardioSeries, through day: String,
                           tzOffsetSeconds: Int) -> TrainingLoadPreparation.Lane {
        // A session skipped because another one already priced the same minutes is NOT a session with
        // missing heart rate, so it must not widen the coverage denominator.
        let recent = inLastSeven(sessions, through: day, tzOffsetSeconds: tzOffsetSeconds) { $0.row.startTs }
            .filter {
                ($0.row.endTs - $0.row.startTs) >= CardioLoadPricing.cardioLoadMinimumSeconds
                    && !resolution.duplicateSessionIds.contains($0.id)
            }
        let reading = LaneEngine.reading(dailyByDay: series.byDay, unknownDays: series.unknownDays,
                                         activity: series.activity, lane: .cardio, through: day)
        return TrainingLoadPreparation.Lane(
            sevenDayTotal: lastSeven(series.byDay, through: day),
            sevenDayWorkingSets: 0,
            trend: comparisonTrend(reading),
            relative: reading.relative,
            isLowerBound: lastSevenContainsUnknown(series.unknownDays, through: day),
            distribution: TrainingLoad.distribution(dailyByDay: series.byDay, through: day,
                                                    unknownDays: series.unknownDays),
            weekOverWeek: TrainingLoad.weekOverWeek(dailyByDay: series.byDay, through: day,
                                                    unknownDays: series.unknownDays),
            measuredCount: recent.filter { resolution.loads[$0.id] != nil }.count,
            possibleCount: recent.count,
            heartRateCount: recent.filter { resolution.loads[$0.id] != nil || ($0.row.avgHr ?? 0) > 0 }.count,
            reading: reading)
    }

    /// The 56 daily readings ending at `day`, per lane — the same readings the hero shows, day by day,
    /// so the chart's line and colours can never disagree with the label above them. A lane the caller
    /// did not read stays nil.
    static func ratios(strengthByDay: [String: Double]?, strengthActivity: LaneActivity? = nil,
                       cardio: CardioSeries?, through day: String) -> [TrainingLoadPreparation.RatioPoint] {
        let days = (0..<56).reversed().map { WeeklyDigestEngine.addDays(day, -$0) }
        let strength = strengthByDay.map {
            LaneEngine.readings(dailyByDay: $0, activity: strengthActivity ?? .none, lane: .strength, days: days)
        }
        let cardio = cardio.map {
            LaneEngine.readings(dailyByDay: $0.byDay, unknownDays: $0.unknownDays, activity: $0.activity,
                                lane: .cardio, days: days)
        }
        return days.indices.map { index in
            TrainingLoadPreparation.RatioPoint(day: days[index],
                                         strength: strength.flatMap { comparisonTrend($0[index])?.ratio },
                                         cardio: cardio.flatMap { comparisonTrend($0[index])?.ratio },
                                         strengthBand: strength?[index].band,
                                         cardioBand: cardio?[index].band)
        }
    }

    /// The Strength and Cardio lanes as Readiness reads them, through the same reading days the Training
    /// Load screen uses (`LaneEngine.readingDay`), so Today's load signal and the screen's hero can never
    /// name two different bands. Session Load stays out: it is not a heart-rate or set measure and has
    /// no guard of its own (Q18).
    static func readinessContext(strengthWorkouts: [HevyWorkout], cardio: CardioSeries, today: String,
                                 tzOffsetSeconds: Int, history: History) -> ReadinessLoadContext {
        let strengthByDay = strengthByDay(strengthWorkouts, tzOffsetSeconds: tzOffsetSeconds)
        let strengthActivity = strengthActivity(strengthWorkouts, tzOffsetSeconds: tzOffsetSeconds, history: history)
        let strengthDay = LaneEngine.readingDay(today: today,
                                                hasActivityToday: (strengthActivity.sessionsByDay[today] ?? 0) > 0)
        let cardioDay = LaneEngine.readingDay(today: today,
                                              hasActivityToday: (cardio.activity.sessionsByDay[today] ?? 0) > 0)
        let strength = LaneEngine.reading(dailyByDay: strengthByDay, activity: strengthActivity,
                                          lane: .strength, through: strengthDay)
        let cardioReading = LaneEngine.reading(dailyByDay: cardio.byDay, unknownDays: cardio.unknownDays,
                                               activity: cardio.activity, lane: .cardio, through: cardioDay)
        return ReadinessLoadContext(lanes: [
            ReadinessLoadContext.Lane(kind: .strength, reading: strength, dailyByDay: strengthByDay),
            ReadinessLoadContext.Lane(kind: .cardio, reading: cardioReading, dailyByDay: cardio.byDay,
                                      unknownDays: cardio.unknownDays)
        ])
    }

    /// The day a week is read through: its Sunday, or — while the week is still running — today once
    /// something was logged today, otherwise yesterday (`LaneEngine.readingDay`).
    static func readingDay(monday: String, today: String, hasActivityToday: Bool) -> String {
        min(WeeklyDigestEngine.addDays(monday, 6),
            LaneEngine.readingDay(today: today, hasActivityToday: hasActivityToday))
    }

    static func inLastSeven<T>(_ items: [T], through day: String, tzOffsetSeconds: Int,
                               start: (T) -> Int) -> [T] {
        let cutoff = WeeklyDigestEngine.addDays(day, -6)
        return items.filter {
            let itemDay = AnalyticsEngine.dayString(start($0), offsetSec: tzOffsetSeconds)
            return itemDay >= cutoff && itemDay <= day
        }
    }

    static func lastSeven(_ values: [String: Double], through day: String) -> Double {
        var total = 0.0
        var cursor = day
        for _ in 0..<7 {
            total += values[cursor] ?? 0
            cursor = WeeklyDigestEngine.addDays(cursor, -1)
        }
        return total
    }

    static func lastSevenContainsUnknown(_ unknownDays: Set<String>, through day: String) -> Bool {
        var cursor = day
        for _ in 0..<7 {
            if unknownDays.contains(cursor) { return true }
            cursor = WeeklyDigestEngine.addDays(cursor, -1)
        }
        return false
    }
    /// The hero and curve share the lane guard; an unavailable comparison has no visible trend.
    static func comparisonTrend(_ reading: LaneReading) -> LoadTrend? {
        reading.band == nil ? nil : reading.trend
    }

}
