import Foundation
import StrandAnalytics
import WhoopStore

// JournalSources.swift — what the journal can know without asking (journal plan 2026-12-07, section D): meals,
// alcohol and caffeine from the food log, sauna, stretching, yoga and meditation from workouts, naps from the strap's
// own sleep blocks, and the samples Apple Health and Health Connect hand over (caffeine, alcoholic drinks, mindful
// minutes, time in daylight, sexual activity).
//
// Every source writes its own `journalEvent` rows, replaced per source and day range, so a re-read updates instead
// of piling up and a deleted food entry takes its event with it. A source never overrides the wearer: the fold in
// `JournalObservations` lets the wearer's answer win, and a measured value only prefills (`JournalPrefill`).
// The day a moment belongs to is the journal's (`JournalObservations.day(forTimestamp:mainSleepOnset:)`): a coffee
// at 00:30 before bed belongs to the evening before.
//
// Analysis migration required: no. Stored inputs from sources; the effects read them on their next run.

public enum JournalSources {

    /// The days each pass rebuilds, back from today.
    public static let passDays = 21
    /// The days one slice of the analysis rebuild's food step covers.
    public static let rebuildSliceDays = 90
    /// A nap: a sleep block other than the night's main sleep, at least this long.
    public static let napMinimumMinutes = 10.0

    // MARK: - Day

    /// The journal day of `ts` given the night onsets keyed by evening day.
    static func day(_ ts: Int, onsets: [String: Int]) -> String {
        let calendarDay = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(ts)))
        let onset = onsets[WeeklyDigestEngine.addDays(calendarDay, -1)] ?? onsets[calendarDay]
        return JournalObservations.day(forTimestamp: ts, mainSleepOnset: onset)
    }

    static func event(_ id: String, ts: Int, endTs: Int? = nil, amount: Double? = nil, unit: JournalUnit? = nil,
                      source: String, externalId: String, onsets: [String: Int], now: Int) -> JournalEvent {
        JournalEvent(id: source + ":" + externalId, behaviourId: id, day: day(ts, onsets: onsets), ts: ts, endTs: endTs,
                     amount: amount, unit: unit?.rawValue, answer: true, source: source, externalId: externalId,
                     prefillOrigin: .data, createdTs: now, updatedTs: now)
    }

    // MARK: - Food log

    /// Meals, alcohol (standard drinks) and caffeine (mg) from food log entries.
    public static func foodEvents(_ entries: [FoodLogEntry], onsets: [String: Int], now: Int) -> [JournalEvent] {
        var out: [JournalEvent] = []
        let source = JournalEvent.Source.foodLog
        for meal in FoodLog.meals(entries) {
            let id: String
            switch meal.kind {
            case .breakfast: id = "breakfast"
            case .lunch: id = "lunch"
            case .dinner: id = "dinner"
            case .snack: id = "snacks"
            }
            let ts = Int(meal.start.timeIntervalSince1970)
            out.append(event(id, ts: ts, source: source, externalId: "meal:" + meal.id, onsets: onsets, now: now))
        }
        for entry in entries {
            if let grams = entry.totals[FoodNutrient.alcoholG.rawValue], grams > 0 {
                out.append(event("alcohol", ts: entry.loggedAt, amount: grams / JournalBehaviourCatalog.gramsPerStandardDrink,
                                 unit: .drinks, source: source, externalId: "alcohol:" + entry.id, onsets: onsets, now: now))
            }
            if let mg = entry.totals[FoodNutrient.caffeineMg.rawValue], mg > 0 {
                out.append(event("caffeine", ts: entry.loggedAt, amount: mg, unit: .mg, source: source,
                                 externalId: "caffeine:" + entry.id, onsets: onsets, now: now))
            }
        }
        return out
    }

    // MARK: - Workouts

    /// The behaviour a session stands for, by its sport name in any source's spelling.
    public static func behaviour(forSport sport: String) -> String? {
        let s = sport.lowercased()
        if s.contains("sauna") { return "sauna" }
        if s.contains("yoga") || s.contains("stretch") || s.contains("mobility") || s.contains("pilates") { return "stretching" }
        if s.contains("breath") { return "breathing" }
        if s.contains("meditat") || s.contains("mindful") { return "meditation" }
        if s.contains("ice bath") || s.contains("cold plunge") || s.contains("cold water") { return "cold_exposure" }
        if s.contains("massage") || s.contains("foam") { return "massage" }
        if s.contains("strength") || s.contains("weight") || s.contains("lifting") { return "strength_training" }
        return nil
    }

    /// Sessions that rest the body rather than load it; they never count as a workout close to bedtime.
    static let recoveryBehaviours: Set<String> = ["sauna", "stretching", "breathing", "meditation", "cold_exposure", "massage"]

    /// Sauna, stretching, breathing, meditation, cold, massage and strength sessions with their minutes, and a
    /// workout close to bedtime for any other session that ends within `lateWorkoutHoursBeforeSleep` of the
    /// night's sleep onset.
    public static func workoutEvents(_ rows: [WorkoutRow], onsets: [String: Int], now: Int) -> [JournalEvent] {
        var out: [JournalEvent] = []
        for row in rows where row.endTs > row.startTs {
            let id = behaviour(forSport: row.sport)
            let externalId = "\(row.source):\(row.startTs):\(row.sport)"
            if let id {
                let minutes = row.durationS.map { $0 / 60 } ?? Double(row.endTs - row.startTs) / 60
                out.append(event(id, ts: row.startTs, endTs: row.endTs, amount: minutes, unit: .minutes,
                                 source: JournalEvent.Source.workouts, externalId: externalId, onsets: onsets, now: now))
            }
            if !recoveryBehaviours.contains(id ?? ""), let onset = onsets[day(row.endTs, onsets: onsets)],
               row.endTs <= onset, Double(onset - row.endTs) <= JournalBehaviourCatalog.lateWorkoutHoursBeforeSleep * 3600 {
                out.append(event("late_workout", ts: row.endTs, source: JournalEvent.Source.workouts,
                                 externalId: "late:" + externalId, onsets: onsets, now: now))
            }
        }
        return out
    }

    // MARK: - Strap naps

    /// Every sleep block that is not its wake day's longest, as a nap with its minutes.
    public static func napEvents(_ sessions: [CachedSleepSession], onsets: [String: Int], now: Int) -> [JournalEvent] {
        var longest: [String: Int] = [:]
        func wake(_ s: CachedSleepSession) -> String { StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(s.endTs))) }
        for s in sessions { longest[wake(s)] = max(longest[wake(s)] ?? 0, s.endTs - s.effectiveStartTs) }
        return sessions.compactMap { s in
            let length = s.endTs - s.effectiveStartTs
            let minutes = Double(length) / 60
            guard length < longest[wake(s)] ?? 0, minutes >= napMinimumMinutes else { return nil }
            return event("nap", ts: s.effectiveStartTs, endTs: s.endTs, amount: minutes, unit: .minutes,
                         source: JournalEvent.Source.strap, externalId: "nap:\(s.effectiveStartTs)", onsets: onsets, now: now)
        }
    }

    // MARK: - Health platforms

    /// One sample from Apple Health or Health Connect, as the platform hands it over.
    public struct HealthSample: Codable, Equatable, Sendable {
        /// `caffeine` (mg), `alcohol` (drinks), `mindful` (a span), `daylight` (a span), `sexual` (a moment),
        /// `menstrual` (a day with flow).
        public var kind: String
        public var id: String
        public var start: Int
        public var end: Int?
        public var value: Double?

        public init(kind: String, id: String, start: Int, end: Int? = nil, value: Double? = nil) {
            self.kind = kind
            self.id = id
            self.start = start
            self.end = end
            self.value = value
        }
    }

    /// Morning light: daylight within this many hours after waking.
    public static let morningLightHours = 2.0

    /// Events from health samples. Daylight gives time outdoors, and morning light when it falls soon after the
    /// wake time of the night before (`wakeByDay`, the wake moment keyed by wake day).
    public static func healthEvents(_ samples: [HealthSample], source: String, onsets: [String: Int],
                                    wakeByDay: [String: Int], now: Int) -> [JournalEvent] {
        var out: [JournalEvent] = []
        for s in samples {
            let minutes = s.end.map { Double($0 - s.start) / 60 }
            switch s.kind {
            case "caffeine":
                guard let mg = s.value, mg > 0 else { continue }
                out.append(event("caffeine", ts: s.start, amount: mg, unit: .mg, source: source, externalId: s.id,
                                 onsets: onsets, now: now))
            case "alcohol":
                guard let drinks = s.value, drinks > 0 else { continue }
                out.append(event("alcohol", ts: s.start, amount: drinks, unit: .drinks, source: source, externalId: s.id,
                                 onsets: onsets, now: now))
            case "mindful":
                guard let minutes, minutes > 0 else { continue }
                out.append(event("meditation", ts: s.start, endTs: s.end, amount: minutes, unit: .minutes, source: source,
                                 externalId: s.id, onsets: onsets, now: now))
            case "daylight":
                guard let minutes, minutes > 0 else { continue }
                out.append(event("outdoors", ts: s.start, endTs: s.end, amount: minutes, unit: .minutes, source: source,
                                 externalId: s.id, onsets: onsets, now: now))
                let calendarDay = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(s.start)))
                if let wake = wakeByDay[calendarDay], s.start >= wake,
                   Double(s.start - wake) <= morningLightHours * 3600 {
                    out.append(event("morning_light", ts: s.start, source: source, externalId: "morning:" + s.id,
                                     onsets: onsets, now: now))
                }
            case "sexual":
                out.append(event("sexual_activity", ts: s.start, source: source, externalId: s.id, onsets: onsets, now: now))
            case "menstrual":
                out.append(event("period", ts: s.start, source: source, externalId: s.id, onsets: onsets, now: now))
            default:
                continue
            }
        }
        return out
    }

    /// Stores what a health platform handed over for `from` through `to` (journal days), replacing that source's
    /// earlier events in the range. Nil samples mean the read failed: nothing is deleted.
    public static func storeHealth(reader: StoreReader, samples: [HealthSample]?, source: String, from: String, to: String,
                                   now: Date = Date()) async throws {
        guard let samples else { return }
        let (onsets, wakes) = await nights(reader: reader, from: WeeklyDigestEngine.addDays(from, -1), now: now)
        let events = healthEvents(samples, source: source, onsets: onsets, wakeByDay: wakes,
                                  now: Int(now.timeIntervalSince1970))
            .filter { $0.day >= from && $0.day <= to }
        try await reader.store.replaceJournalEvents(events, source: source, from: from, to: to)
    }

    // MARK: - Pass

    /// Rebuilds the food log, workout and nap events of the last `days` days. Called by the daily pass.
    public static func run(reader: StoreReader, days: Int = passDays, now: Date = Date()) async {
        let today = StoreReader.localDayKey(now)
        let from = WeeklyDigestEngine.addDays(today, -(days - 1))
        let readFrom = WeeklyDigestEngine.addDays(from, -1)
        let stamp = Int(now.timeIntervalSince1970)
        let (onsets, _) = await nights(reader: reader, from: readFrom, now: now)
        let lo = Int((StoreReader.localDay(fromKey: readFrom) ?? now).timeIntervalSince1970)
        let hi = stamp + 86_400

        await refreshFood(reader: reader, from: from, to: today, now: now, onsets: onsets)
        let workouts = await reader.rawWorkoutRows(from: lo, to: hi, dismissedDetectedSpans: [])
        try? await reader.store.replaceJournalEvents(
            workoutEvents(workouts, onsets: onsets, now: stamp).filter { $0.day >= from && $0.day <= today },
            source: JournalEvent.Source.workouts, from: from, to: today)
        let sleep = await reader.allSleepSessions(from: lo, to: hi)
        try? await reader.store.replaceJournalEvents(
            napEvents(sleep, onsets: onsets, now: stamp).filter { $0.day >= from && $0.day <= today },
            source: JournalEvent.Source.strap, from: from, to: today)
    }

    /// Everything the food log tells the journal from `from` to `to`: meals, alcohol and caffeine, and the day
    /// answers (`JournalFoodDay`), replaced together for that range. The daily pass runs it over its 21 days; the
    /// analysis rebuild (`AnalysisRecipe.RebuildStep.journalFood`) over the whole history in slices.
    public static func refreshFood(reader: StoreReader, from: String, to: String, now: Date = Date(),
                                   onsets known: [String: Int]? = nil) async {
        let readFrom = WeeklyDigestEngine.addDays(from, -1)
        let readTo = WeeklyDigestEngine.addDays(to, 1)
        let stamp = Int(now.timeIntervalSince1970)
        let onsets: [String: Int]
        if let known { onsets = known } else { onsets = await nights(reader: reader, from: readFrom, now: now, through: readTo).onsets }
        guard let food = try? await reader.store.foodLogEntries(from: readFrom, to: readTo) else { return }
        var facts: [String: FoodScore.FoodFacts] = [:]
        for id in Set(food.compactMap(\.foodId)) where !id.hasPrefix("bls:") {
            if let item = await FoodLibrary.item(store: reader.store, id: id) { facts[id] = item.scoreFacts }
        }
        let today = StoreReader.localDayKey(now)
        // Completeness on the journal's own days, so a snack after midnight counts for its evening (finding 7).
        let complete = await FoodDayComplete.days(store: reader.store, from: readFrom, to: readTo, today: today,
                                                  day: { day($0.loggedAt, onsets: onsets) })
        let events = (foodEvents(food, onsets: onsets, now: stamp)
                      + JournalFoodDay.events(food, facts: facts, completeDays: complete, onsets: onsets, now: stamp))
            .filter { $0.day >= from && $0.day <= to }
        try? await reader.store.replaceJournalEvents(events, source: JournalEvent.Source.foodLog, from: from, to: to)
    }

    /// Night onsets keyed by evening day and wake moments keyed by wake day, from the main sleep of each wake day,
    /// from `from` up to `through` (now when nil).
    static func nights(reader: StoreReader, from: String, now: Date,
                       through: String? = nil) async -> (onsets: [String: Int], wakes: [String: Int]) {
        let start = Int((StoreReader.localDay(fromKey: from) ?? now).timeIntervalSince1970)
        let end = through.flatMap { StoreReader.localDay(fromKey: $0) }.map { Int($0.timeIntervalSince1970) + 2 * 86_400 }
        let sessions = await reader.allSleepSessions(from: start, to: min(end ?? Int.max, Int(now.timeIntervalSince1970) + 86_400))
        var longest: [String: CachedSleepSession] = [:]
        for s in sessions {
            let wake = StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(s.endTs)))
            if let kept = longest[wake], kept.endTs - kept.effectiveStartTs >= s.endTs - s.effectiveStartTs { continue }
            longest[wake] = s
        }
        var onsets: [String: Int] = [:], wakes: [String: Int] = [:]
        for (wake, s) in longest {
            onsets[WeeklyDigestEngine.addDays(wake, -1)] = s.effectiveStartTs
            wakes[wake] = s.endTs
        }
        return (onsets, wakes)
    }
}
