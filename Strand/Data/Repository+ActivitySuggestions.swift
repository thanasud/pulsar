import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

// Activity-detection reads and writes (fork decision 2026-10-31). The suggestions are what the daily pass
// stored; the answers are wearer input; a confirmed session is a workout row under its own source.
extension Repository {

    /// The stored suggestions of the last two weeks, resolved against the answers, the workouts every source
    /// logged and the spans the old Today card was told to forget.
    func activitySuggestions(settings: ActivitySuggestions.Settings) async -> [ActivitySuggestions.Suggestion] {
        guard let store = await storeHandle() else { return [] }
        let now = Int(Date().timeIntervalSince1970)
        let from = now - (ActivitySuggestions.listDays + 1) * 86_400
        let candidates = (try? await store.activityCandidates(deviceId: deviceId, from: from, to: now + 1)) ?? []
        guard !candidates.isEmpty else { return [] }
        let answers = (try? await store.activitySuggestionAnswers(from: from, to: now + 1)) ?? []
<<<<<<< HEAD
        let workouts = await rawWorkoutRows(days: ActivitySuggestions.listDays + 2)
=======
        // Only their times and source are read (`ActivitySuggestions.resolve`), so no heart rate is reconciled.
        let workouts = await workoutRows(days: ActivitySuggestions.listDays + 2, reconcileHrCap: 0)
>>>>>>> v13.2.0-dx
        let dataThrough = await ActivitySuggestions.dataThrough(store: store, deviceId: deviceId)
        let sessions = (try? await store.loggedSessionSpans(from: from, to: now + 1)) ?? []
        // The wearer's own sessions of the last half year teach which kind a span most likely is (`ActivityLikeBefore`).
        // Without what "Not true" on the learned page discarded.
        let history = ActivityLikeBefore.trusted(await confirmedSuggestionRows(days: ActivityLikeBefore.historyDays),
                                                 preferences: (try? await store.conversationPreferences()) ?? [:])
        return ActivitySuggestions.resolve(candidates: candidates, answers: answers, workouts: workouts,
                                           sessions: sessions, legacyDismissed: legacyAutoDetectDismissedWindows,
                                           settings: settings, dataThrough: dataThrough, history: history)
    }

    /// One day's suggestions for the logging sheet: the stored ones when there are any, else computed on
    /// the spot from the stored minutes, so the sheet offers them with detection off too. Read only.
    func activitySuggestions(day: Date, hrMax: Int) async -> [ActivitySuggestions.Suggestion] {
        guard let store = await storeHandle() else { return [] }
        let cal = Calendar.current
        let dayStart = Int(cal.startOfDay(for: day).timeIntervalSince1970)
        let dayEnd = min(Int(cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day))!.timeIntervalSince1970),
                         Int(Date().timeIntervalSince1970))
        guard dayEnd > dayStart else { return [] }
        var rows = (try? await store.activityCandidates(deviceId: deviceId, from: dayStart, to: dayEnd)) ?? []
        if rows.isEmpty {
            rows = ((try? await ActivitySuggestions.dayCandidates(
                store: store, deviceId: deviceId, computedId: Self.whoopSource + "-noop", hrMax: hrMax,
                dayStart: dayStart, dayEnd: dayEnd)) ?? [])
                .map { ActivitySuggestions.row($0, deviceId: deviceId) }
        }
        let answers = (try? await store.activitySuggestionAnswers(from: dayStart, to: dayEnd)) ?? []
<<<<<<< HEAD
        let workouts = await rawWorkoutRows(days: max(2, Int(Date().timeIntervalSince(day) / 86_400) + 2))
=======
        let workouts = await workoutRows(days: max(2, Int(Date().timeIntervalSince(day) / 86_400) + 2), reconcileHrCap: 0)
>>>>>>> v13.2.0-dx
        let sessions = (try? await store.loggedSessionSpans(from: dayStart, to: dayEnd)) ?? []
        // The same history as the inbox, so both name a span's kind alike (review B9).
        let history = ActivityLikeBefore.trusted(await confirmedSuggestionRows(days: ActivityLikeBefore.historyDays),
                                                 preferences: (try? await store.conversationPreferences()) ?? [:])
        let all = ActivitySuggestions.resolve(candidates: rows, answers: answers, workouts: workouts,
                                              sessions: sessions, settings: .init(level: .more, walks: true),
                                              history: history)
        return ActivitySuggestions.forSheet(all, dayStart: dayStart, dayEnd: dayEnd)
    }

    /// Recomputes the recent suggestions now, as the daily pass would, when detection is switched on.
    func refreshActivitySuggestions(hrMax: Int) async {
        guard let store = await storeHandle() else { return }
        _ = try? await ActivitySuggestions.refresh(store: store, deviceId: deviceId,
                                                   computedId: Self.whoopSource + "-noop",
                                                   hrMax: hrMax, now: Int(Date().timeIntervalSince1970))
        await ActivitySuggestionCenter.shared.reload()
    }

    /// Reuse the daily pass's result when it processed the offload. An active app can scan directly
    /// when the pass was deferred or skipped. In the background the scheduled pass owns the scan.
    func refreshActivitySuggestionsAfterOffload(hrMax: Int, previousDataThrough: Int?) async {
        guard !RescoreBackgroundScheduler.isBackgrounded else { return }
        let current = await activitySuggestionsDataThrough()
        guard !RescoreBackgroundScheduler.isBackgrounded,
              UserDefaults.standard.bool(forKey: ActivitySuggestions.enabledKey) else { return }
        if let current, current > (previousDataThrough ?? Int.min) {
            await ActivitySuggestionCenter.shared.reload()
        } else {
            await refreshActivitySuggestions(hrMax: hrMax)
        }
    }

    func activitySuggestionsDataThrough() async -> Int? {
        guard UserDefaults.standard.bool(forKey: ActivitySuggestions.enabledKey),
              let store = await storeHandle() else { return nil }
        return await ActivitySuggestions.dataThrough(store: store, deviceId: deviceId)
    }

    func recordActivityAnswer(_ answer: ActivitySuggestionAnswer) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.recordActivitySuggestionAnswer(answer)
    }

<<<<<<< HEAD
    /// Undo: deletes the workout the answer saved, with all its parts, and the answers of every stretch in it. A
    /// session the wearer logged by hand over the suggestion was not saved by it and stays.
=======
    /// Writes the confirmed session under `detected-confirmed` (never "manual") and the answer pointing at it.
    func confirmActivitySuggestion(row: WorkoutRow, answer: ActivitySuggestionAnswer) async {
        let confirmed = WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: row.sport,
                                   source: WorkoutSource.confirmedSuggestionSource, durationS: row.durationS,
                                   energyKcal: row.energyKcal, avgHr: row.avgHr, maxHr: row.maxHr,
                                   strain: row.strain, distanceM: row.distanceM, zonesJSON: row.zonesJSON,
                                   notes: row.notes, steps: row.steps)
        await saveManualWorkout(confirmed)
        var linked = answer
        linked.workout = .init(deviceId: deviceId, startTs: confirmed.startTs, sport: confirmed.sport)
        await recordActivityAnswer(linked)
        await refresh()
        // A confirmed strap session is the wearer's own recording: it goes to intervals.icu when upload is automatic.
        IntervalsICUAutoRunner.afterWorkoutSaved(repo: self)
    }

    /// Undo: deletes the answer and the confirmed session it saved, if it saved one.
>>>>>>> v13.2.0-dx
    func undoActivitySuggestion(_ s: ActivitySuggestions.Suggestion) async {
        guard let store = await storeHandle() else { return }
        let track: ActivitySuggestionAnswer.Track = s.track == .walk ? .walk : .heartRate
        let stored = (try? await store.activitySuggestionAnswers(from: s.start, to: s.end)) ?? []
        var answers = ActivitySuggestions.answers(stored, track: track, start: s.start, end: s.end)
        let rows = await rawWorkoutRows(days: ActivitySuggestions.listDays + 2).filter {
            [.manual, .confirmed].contains(WorkoutSource.classify($0.source))
        }
        var saved: [WorkoutRow] = []
        for answer in answers {
            guard let key = answer.workout else { continue }
            let row = rows.first { $0.startTs == key.startTs && $0.sport == key.sport }
                // Its start or sport was edited since: the confirmed row over the same stretch.
                ?? rows.first { WorkoutSource.classify($0.source) == .confirmed
                    && $0.startTs < answer.candidateEndTs && $0.endTs > answer.candidateStartTs }
            guard let row, answer.origin != .sheet || WorkoutSource.classify(row.source) == .confirmed else { continue }
            saved += await workoutParts(of: row).filter { part in !saved.contains { $0.startTs == part.startTs } }
        }
        if let from = saved.map(\.startTs).min(), let to = saved.map(\.endTs).max() {
            let others = (try? await store.activitySuggestionAnswers(from: from, to: to)) ?? []
            answers += others.filter { other in
                !answers.contains(other) && saved.contains { $0.startTs == other.workout?.startTs && $0.sport == other.workout?.sport }
            }
        }
        for row in saved { await deleteWorkout(row) }
        for answer in answers {
            _ = try? await store.deleteActivitySuggestionAnswer(track: answer.track, candidateStartTs: answer.candidateStartTs)
        }
        await refresh()
    }
}
