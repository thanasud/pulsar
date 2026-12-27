import Foundation
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopStore

/// Reads the one `TrainingWeek` (Training Load plan Q76) the planned week strip and the coming-load calendar both
/// show, from the same reads the other readers make: the one plan (`PlannedWeek`), the lanes' daily series and
/// `LaneEngine` readings as Training Load builds them (`TrainingLoadLanes`), the stored WHO minutes and the
/// guidance's "enough?" weeks. Shared with the Android core (`training.week`), so both platforms read one week.
enum TrainingWeekReader {
    /// `weekOffset` 0 is the week containing today, -1 the one before, 1 the one after.
    static func read(reader: StoreReader, days: [DailyMetric], options: TrainingGuidanceReader.Options,
                     weekOffset: Int = 0, now: Int = Int(Date().timeIntervalSince1970),
                     cache: CardioLoadCache = CardioLoadCache()) async -> TrainingWeek {
        await WhoopStore.sharingReads {
            await sharedRead(reader: reader, days: days, options: options, weekOffset: weekOffset, now: now, cache: cache)
        }
    }

    private static func sharedRead(reader: StoreReader, days: [DailyMetric], options: TrainingGuidanceReader.Options,
                                   weekOffset: Int, now: Int, cache: CardioLoadCache) async -> TrainingWeek {
        let store = reader.store
        let offset = TimeZone.current.secondsFromGMT()
        let today = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(now)))
        let weekStart = TrainingWeekStart(firstWeekday: options.firstWeekday)
        let first = PlannedWeek.weekStart(containing: PlannedWeek.addDays(today, 7 * weekOffset), weekStart: weekStart)
        let last = PlannedWeek.addDays(first, 6)

        let lookback = TrainingGuidanceReader.lookbackDays + max(0, -weekOffset) * 7
        let from = now - lookback * 86_400
        let fusion = await TrainingSessionResolver.read(reader: reader, from: from, to: now + 86_400,
                                                        dismissedDetectedSpans: options.dismissedWorkoutSpans)
        let strength = await StrengthHistoryReader.read(store: store, days: lookback, now: now) { fusion }
        let resolution = await CardioLoadPricing.price(fusion.sessions, reader: reader, maxHR: options.maxHR,
                                                       sex: options.sex, dataRevision: 0, cache: cache,
                                                       budget: CardioLoadPricing.cardioLoadSessionBudget,
                                                       recompute: false).resolution

        let plan = (try? await store.trainingPlan(weekStartsOn: weekStart)) ?? TrainingPlan()
        let kinds = Dictionary(((try? await store.trainingPrograms()) ?? []).map { ($0.id, $0.kind) },
                               uniquingKeysWith: { first, _ in first })
        let entries = (try? await store.plannedDays(from: first, to: last)) ?? []
        let workouts = (try? await store.nativeWorkouts(from: from, to: now + 8 * 86_400)) ?? []
        let planned = PlannedWeek.resolve(containing: first, weekStart: weekStart, plan: plan, programKinds: kinds,
                                          entries: entries, workouts: workouts, today: today)

        // The lanes exactly as Training Load reads them, through this week's reading day.
        let laneHistory = await TrainingLoadLanes.history(reader: reader, days: lookback, now: now)
        let cardio = TrainingLoadLanes.cardioSeries(sessions: fusion.sessions, resolution: resolution,
                                                    tzOffsetSeconds: offset, history: laneHistory)
        let strengthByDay = TrainingLoadLanes.strengthByDay(strength.workouts, tzOffsetSeconds: offset)
        let strengthActivity = TrainingLoadLanes.strengthActivity(strength.workouts, tzOffsetSeconds: offset,
                                                                  history: laneHistory)
        let strengthDay = TrainingWeek.readingDay(weekStart: first, today: today,
                                                  hasActivityToday: (strengthActivity.sessionsByDay[today] ?? 0) > 0)
        let cardioDay = TrainingWeek.readingDay(weekStart: first, today: today,
                                                hasActivityToday: (cardio.activity.sessionsByDay[today] ?? 0) > 0)
        let strengthReading = LaneEngine.reading(dailyByDay: strengthByDay, activity: strengthActivity,
                                                 lane: .strength, through: strengthDay)
        let cardioReading = LaneEngine.reading(dailyByDay: cardio.byDay, unknownDays: cardio.unknownDays,
                                               activity: cardio.activity, lane: .cardio, through: cardioDay)

        var sessions: [TrainingWeek.Session] = []
        for s in fusion.sessions where s.kind != .strength && !resolution.duplicateSessionIds.contains(s.id) {
            let day = AnalyticsEngine.dayString(s.row.startTs, offsetSec: offset)
            guard day >= first, day <= last else { continue }
            sessions.append(TrainingWeek.Session(id: s.id, day: day, lane: .cardio, sport: s.row.sport,
                                                 startTs: s.row.startTs,
                                                 minutes: max(0, Int((s.row.durationS ?? Double(max(0, s.row.endTs - s.row.startTs))) / 60)),
                                                 load: resolution.loads[s.id]?.trimp))
        }
        for w in strength.workouts {
            let day = AnalyticsEngine.dayString(w.startTs, offsetSec: offset)
            guard day >= first, day <= last else { continue }
            sessions.append(TrainingWeek.Session(id: w.id, day: day, lane: .strength, sport: w.title, startTs: w.startTs,
                                                 minutes: max(0, (w.endTs - w.startTs) / 60),
                                                 load: TrainingLoadLanes.strengthByDay([w], tzOffsetSeconds: offset)[day]))
        }

        // "Enough?" is the guidance's own week, so the ring and the morning sentence can never differ.
        let focus = TrainingFocusResolver.resolve(lane: .cardio, chosen: options.chosenFocus,
                                                  diet: options.dietDirection, dietStartDay: options.dietStartDay,
                                                  goals: options.goals, today: today)
        let ratings = await SessionRPEEntry.read(store: store, from: from, to: now + 86_400)
        let weeks = await TrainingGuidanceReader.enoughWeeks(reader: reader, focus: focus.focus, options: options,
                                                            today: today, sessions: fusion.sessions,
                                                            resolution: resolution, ratings: ratings,
                                                            strengthWorkouts: strength.workouts, offset: offset,
                                                            days: days)
        let active = await reader.storedActiveMinutesByDay(fromDay: first, toDay: last)
        return TrainingWeek.build(planned: planned, today: today, sessions: sessions, strengthByDay: strengthByDay,
                                  cardioByDay: cardio.byDay, cardioUnknownDays: cardio.unknownDays,
                                  activeMinutes: active, strengthReading: strengthReading,
                                  cardioReading: cardioReading, enough: weeks.first { $0.start == first })
    }
}
