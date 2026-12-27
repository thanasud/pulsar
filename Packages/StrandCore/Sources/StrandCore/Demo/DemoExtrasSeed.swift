// i18n: data (demo rows only; no text a screen shows comes from here)
import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore

/// The pages the demo account left empty, filled once after the shared account (`DemoDataset`) and its journal
/// (`JournalDemoSeed`) are written, so a simulator or emulator photo round shows them as a wearer would see them.
/// Both phones call it from their demo seed (`Repository.ensureStore` on Apple with `--demo-data`, `Bridge.seedDemo`
/// and the `demo.seed` operation on Android), so the two demos stay one account.
///
/// What it writes, all synthetic and deterministic for the day it runs:
/// - a trip planned five days ahead, six hours west of home (east when home is already far west), so the jet-lag
///   page shows a plan while Today shows no card yet (the plan's days start on the travel day);
/// - five ended overnight fasts, the newest ending three days ago, so the fasting card on Today keeps its idle
///   picture (it lists the ended fasts of the last two days) while the history has some;
/// - the pulse around the end of the runs between three weeks and four months ago, falling a little faster on the
///   recent ones, so heart-rate recovery has sessions to read. Only windows of about ten minutes, none in the
///   window the daily pass scores (the last 21 days), so no scored day changes;
/// - how a dozen recent sessions felt and four detected stretches answered as everyday movement or housework, so
///   "What Forge learned" lists what the answers taught it. The newest two days are left unanswered, so Today still
///   asks about the last session;
/// - what sensors measured: rides with watts, swims with pool lengths and running form (`DemoMeasuresSeed`).
///
/// The year letter is not written here: the inbox is each platform's own store, so the hosts post it.
///
/// Runs once per store (`seededCursor`) and only on a store that holds the demo's mornings, so it can never write
/// into a real account. Analysis migration required: no. Demo inputs only; nothing derived changes meaning.
public enum DemoExtrasSeed {
    /// The cursor that marks a store as seeded.
    public static let seededCursor = "demo.extras.v1"
    /// The device the demo's mornings, workouts and pulse are stored under.
    public static let deviceId = JournalDemoSeed.deviceId

    /// How far ahead the planned trip starts, in days.
    static let tripLeadDays = 5
    /// The days before today the fasts end on (each one began the evening before).
    static let fastEndDaysAgo = [3, 5, 6, 9, 12]
    /// The run window whose pulse is written, in days back from today: older than the 21 days the daily pass scores.
    static let pulseDays = 22...120

    /// Writes everything above once. Returns false when it wrote nothing (already seeded, or not a demo store).
    @discardableResult
    public static func seedIfNeeded(store: WhoopStore, now: Date = Date(), calendar: Calendar = .current) async -> Bool {
        guard (try? await store.cursor(seededCursor)) == nil else { return false }
        let today = StoreReader.localDayKey(now)
        let first = WeeklyDigestEngine.addDays(today, -60)
        guard let mornings = try? await store.dailyMetrics(deviceId: deviceId, from: first, to: today),
              mornings.count >= 30 else { return false }
        let reader = StoreReader(store: store, activeDeviceId: deviceId, registeredWhoopIds: [deviceId])
        let nowTs = Int(now.timeIntervalSince1970)

        await planTrip(store: store, now: now, calendar: calendar)
        for fast in fasts(now: now, calendar: calendar) { try? await store.saveFastingWindow(fast) }

        let sessions = await TrainingSessionResolver.read(reader: reader, from: nowTs - 180 * 86_400, to: nowTs,
                                                          dismissedDetectedSpans: []).countableRows
        let pulse = recoveryPulse(sessions: sessions, now: nowTs)
        if !pulse.isEmpty { _ = try? await store.insert(Streams(hr: pulse), deviceId: deviceId) }
        for (start, feel) in feels(sessions: sessions, now: nowTs) {
            try? await LivelyMoments.answerWorkout(store: store, start: start, feel: feel)
        }
        for answer in activityAnswers(now: now, calendar: calendar) {
            _ = try? await store.recordActivitySuggestionAnswer(answer)
        }
        await DemoMeasuresSeed.write(store: store, now: now, calendar: calendar)
        try? await store.setCursor(seededCursor, nowTs)
        return true
    }

    // MARK: - The parts, built without a store so a test can read them

    /// The home and destination offsets of the trip, in minutes east of UTC.
    static func tripOffsets(homeOffsetMinutes home: Int) -> (home: Int, destination: Int) {
        (home, home - 360 >= -720 ? home - 360 : home + 360)
    }

    static func planTrip(store: WhoopStore, now: Date, calendar: Calendar) async {
        guard let start = calendar.date(byAdding: .day, value: tripLeadDays, to: now) else { return }
        let offsets = tripOffsets(homeOffsetMinutes: calendar.timeZone.secondsFromGMT(for: now) / 60)
        await JetLagBook(store: store).planTrip(homeOffsetMinutes: offsets.home, destinationOffsetMinutes: offsets.destination,
                                                startDay: StoreReader.localDayKey(start),
                                                now: Int(now.timeIntervalSince1970))
    }

    /// Overnight fasts after dinner, ended at breakfast, aiming for twelve hours. None ends today or yesterday.
    static func fasts(now: Date, calendar: Calendar) -> [FastingWindow] {
        fastEndDaysAgo.enumerated().compactMap { n, back in
            guard let endDay = calendar.date(byAdding: .day, value: -back, to: now),
                  let startDay = calendar.date(byAdding: .day, value: -1, to: endDay),
                  let start = calendar.date(bySettingHour: 19, minute: [30, 40, 25, 35, 45][n % 5], second: 0, of: startDay),
                  let end = calendar.date(bySettingHour: 7, minute: [30, 35, 20, 30, 40][n % 5], second: 0, of: endDay)
            else { return nil }
            let startTs = Int(start.timeIntervalSince1970)
            return FastingWindow(id: "demo-fast-\(StoreReader.localDayKey(endDay))", startTs: startTs,
                                 endTs: Int(end.timeIntervalSince1970), targetMinutes: 720, endAsked: true,
                                 createdTs: startTs)
        }
    }

    /// The pulse for the last five minutes of each run in `pulseDays` and the five minutes after it: held just under
    /// the end pulse, then falling toward rest. The first-minute drop grows from about 23 to about 30 beats from the
    /// oldest run to the newest, as fitness builds. One sample a second; the same values on every run of the seed.
    static func recoveryPulse(sessions: [WorkoutRow], now: Int) -> [HRSample] {
        let runs = sessions.filter { row in
            let back = (now - row.endTs) / 86_400
            return pulseDays.contains(back) && row.endTs - row.startTs >= 15 * 60
                && row.sport.lowercased().contains("run")
        }
        var out: [HRSample] = []
        let rest = 92.0
        for (n, run) in runs.sorted(by: { $0.startTs < $1.startTs }).enumerated() {
            let back = Double((now - run.endTs) / 86_400)
            let progress = 1 - (back - Double(pulseDays.lowerBound)) / Double(pulseDays.upperBound - pulseDays.lowerBound)
            let endHR = 158.0 + Double(n % 5) * 2
            let dropOneMinute = 23 + 7 * min(max(progress, 0), 1)
            // The time constant that gives that drop after sixty seconds on an exponential fall toward `rest`.
            let tau = -60 / log(1 - dropOneMinute / (endHR - rest))
            func jitter(_ ts: Int) -> Double { Double(((ts % 3) + 3) % 3) - 1 }
            for ts in (run.endTs - 300)...run.endTs {
                let ramp = 6 * Double(ts - (run.endTs - 300)) / 300
                out.append(HRSample(ts: ts, bpm: Int((endHR - 6 + ramp + (ts == run.endTs ? 0 : jitter(ts))).rounded())))
            }
            for t in 1...320 {
                let bpm = rest + (endHR - rest) * exp(-Double(t) / tau) + jitter(run.endTs + t)
                out.append(HRSample(ts: run.endTs + t, bpm: Int(bpm.rounded())))
            }
        }
        return out
    }

    /// How the newest dozen sessions felt (1 easy, 2 about right, 3 hard), keyed by the session's start as Training
    /// lists it, leaving out the last two days so Today still asks about the latest one.
    static func feels(sessions: [WorkoutRow], now: Int) -> [(start: Int, feel: Int)] {
        let answered = sessions.filter { $0.endTs <= now - 2 * 86_400 }
            .sorted { $0.startTs > $1.startTs }.prefix(12)
        return answered.enumerated().map { n, row in
            (start: row.startTs, feel: n % 5 == 2 ? 3 : (n % 4 == 3 ? 1 : 2))
        }
    }

    /// Stretches the detector offered that the wearer called everyday movement (three) or housework (one).
    static func activityAnswers(now: Date, calendar: Calendar) -> [ActivitySuggestionAnswer] {
        let spans: [(back: Int, hour: Int, minutes: Int, answer: ActivitySuggestionAnswer.Answer)] = [
            (6, 10, 25, .everyday), (9, 17, 40, .housework), (13, 11, 30, .everyday), (20, 16, 20, .everyday)]
        return spans.compactMap { s in
            guard let day = calendar.date(byAdding: .day, value: -s.back, to: now),
                  let start = calendar.date(bySettingHour: s.hour, minute: 10, second: 0, of: day) else { return nil }
            let from = Int(start.timeIntervalSince1970), to = from + s.minutes * 60
            return ActivitySuggestionAnswer(track: .walk, candidateStartTs: from, candidateEndTs: to, answer: s.answer,
                                            sport: nil, origin: .today, shownKind: nil, shownScore: nil,
                                            modelVersion: ActivityCandidates.ruleVersion,
                                            startWeightVersion: ActivityCandidates.ruleVersion,
                                            shownAtTs: to + 15 * 60, answeredAtTs: to + 20 * 60, workout: nil)
        }
    }
}
