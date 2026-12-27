// i18n: data
import Foundation
import StrandAnalytics
import WhoopStore

/// The year letter read from the store (wave 2, package W2-4, `YearReview`): the daily rows and the recorded sessions
/// of a calendar year, built into figures on read. One read for both phones (Apple: `AppModel` and the Trends and
/// inbox rows; Android: op `longview.yearLetter`). Nothing is stored but the message the caller posts.
/// Analysis migration required: no.
public enum YearReviewRead {
    /// The daily rows of `year` and the year before, up to `today`: the rule counts both.
    public static func days(reader: StoreReader, year: Int, today: String) async -> [YearReview.Day] {
        let from = String(format: "%04d-01-01", year - 1)
        let to = min(today, String(format: "%04d-12-31", year))
        let merged = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: to),
                                            computed: await reader.unionComputedDailyMetrics(from: from, to: to))
        return merged.map {
            YearReview.Day(day: $0.day, sleepMin: $0.totalSleepMin, charge: $0.recovery, effort: $0.strain,
                           restingHR: $0.restingHr.map(Double.init), hrv: $0.avgHrv)
        }
    }

    /// The recorded sessions of `year`, one per fused session (a strap and a watch recording one run count once).
    public static func sessions(reader: StoreReader, year: Int, dismissedDetectedSpans: [String]) async -> [YearReview.Session] {
        guard let start = StoreReader.localDay(fromKey: String(format: "%04d-01-01", year)),
              let end = StoreReader.localDay(fromKey: String(format: "%04d-01-01", year + 1)) else { return [] }
        let fusion = await TrainingSessionResolver.read(reader: reader, from: Int(start.timeIntervalSince1970),
                                                        to: Int(end.timeIntervalSince1970),
                                                        dismissedDetectedSpans: dismissedDetectedSpans)
        return fusion.sessions.map { s in
            let row = s.row
            let seconds = row.durationS ?? Double(max(0, row.endTs - row.startTs))
            return YearReview.Session(day: StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(row.startTs))),
                                      minutes: seconds / 60)
        }
    }

    /// The letter of `year` as `kind`, nil with too few days.
    public static func letter(reader: StoreReader, year: Int, kind: YearReview.Kind, today: String,
                              goals: YearReview.Goals?, dismissedDetectedSpans: [String]) async -> YearReview.Letter? {
        let days = await days(reader: reader, year: year, today: today)
        let sessions = await sessions(reader: reader, year: year, dismissedDetectedSpans: dismissedDetectedSpans)
        return YearReview.build(year: year, kind: kind, days: days, sessions: sessions, goals: goals, today: today)
    }

    /// The letter for a wearer who asks for it (Trends, the inbox): `YearReview.onDemand` picks the year. `goals`
    /// answers for a year.
    public static func onDemand(reader: StoreReader, today: String, goals: (Int) -> YearReview.Goals?,
                                dismissedDetectedSpans: [String]) async -> YearReview.Letter? {
        guard let year = Int(today.prefix(4)) else { return nil }
        let days = await days(reader: reader, year: year, today: today)
        guard let pick = YearReview.onDemand(today: today,
                                             dataDaysThisYear: YearReview.dataDays(days, year: year, through: today),
                                             dataDaysLastYear: YearReview.dataDays(days, year: year - 1, through: today))
        else { return nil }
        let sessions = await sessions(reader: reader, year: pick.year, dismissedDetectedSpans: dismissedDetectedSpans)
        let rows = pick.year == year ? days : await self.days(reader: reader, year: pick.year, today: today)
        return YearReview.build(year: pick.year, kind: pick.kind, days: rows, sessions: sessions,
                                goals: goals(pick.year), today: today)
    }

    /// The ledger's question for the letter offered by itself: a voice of the data notices, kept in the inbox, so it
    /// takes no moment and no day budget but follows the dial, a pause and the voice's switch.
    public static func candidate(year: Int) -> ConversationLedger.Candidate {
        let voice = NotificationVoice.dataNotices
        return ConversationLedger.Candidate(id: "year-letter.\(year)", kind: voice.rawValue, topic: voice.profile.topic,
                                            moment: .day, channel: .inbox, priority: .progress, sort: .news)
    }

    /// The letter offered by itself: in the first two weeks of January, for the year before when it holds enough
    /// days (`YearReview.fullYearMinimumDays`), once, and only when the conversation ledger lets it speak. Nil
    /// otherwise.
    public static func annual(reader: StoreReader, now: Date = Date(), goals: (Int) -> YearReview.Goals?,
                              dismissedDetectedSpans: [String]) async -> YearReview.Letter? {
        let today = StoreReader.localDayKey(now)
        guard let year = YearReview.deliveryYear(today: today) else { return nil }
        let days = await days(reader: reader, year: year, today: today)
        guard YearReview.qualifiesAsFullYear(dataDays: YearReview.dataDays(days, year: year, through: today)) else {
            return nil
        }
        // Once a year: a letter the ledger already holds as said is not offered again, read or put away.
        let c = candidate(year: year)
        let said = (try? await reader.store.conversationEntries(fromDay: String(format: "%04d-01-01", year + 1))) ?? []
        guard !said.contains(where: { $0.id == c.id }) else { return nil }
        let verdict = await ConversationLedger.Book(store: reader.store).ask(c, today: today, now: Int(now.timeIntervalSince1970))
        guard verdict.speaks else { return nil }
        let sessions = await sessions(reader: reader, year: year, dismissedDetectedSpans: dismissedDetectedSpans)
        return YearReview.build(year: year, kind: .fullYear, days: days, sessions: sessions, goals: goals(year),
                                today: today)
    }
}

/// Heart-rate recovery after workouts over the last year, read from the stored sessions and the pulse around their
/// end (wave 2, package W2-4, `HeartRateRecoveryHistory`). Each session goes through the same engine as the workout
/// page (`HeartRateRecovery`), over the narrow window it needs. Computed on read, nothing stored. Android: op
/// `longview.hrrHistory`. Analysis migration required: no.
public enum HeartRateRecoveryHistoryRead {
    /// How far back the history reaches.
    public static let windowDays = 365
    /// The newest sessions read at most, so a busy year stays a short read.
    public static let maximumSessions = 120

    public static func read(reader: StoreReader, maxHR: Double, dismissedDetectedSpans: [String],
                            now: Int = Int(Date().timeIntervalSince1970)) async -> HeartRateRecoveryHistory.Summary {
        guard maxHR > 0 else { return HeartRateRecoveryHistory.summarize([]) }
        let fusion = await TrainingSessionResolver.read(reader: reader, from: now - windowDays * 86_400, to: now,
                                                        dismissedDetectedSpans: dismissedDetectedSpans)
        let rows = fusion.sessions.map(\.row).filter { $0.endTs > $0.startTs && $0.endTs <= now }
            .sorted { $0.startTs > $1.startTs }.prefix(maximumSessions)
        var sessions: [HeartRateRecoveryHistory.Session] = []
        for row in rows {
            let from = max(row.startTs, row.endTs - HeartRateRecovery.eligibilityLookbackSeconds)
            let to = row.endTs + 5 * 60 + HeartRateRecovery.measurementToleranceSeconds
            let samples = await reader.hrSamples(from: from, to: to, limit: 2_000)
            guard let result = HeartRateRecovery.calculate(samples: samples, workoutStart: row.startTs,
                                                           workoutEnd: row.endTs, maxHR: maxHR),
                  let session = HeartRateRecoveryHistory.Session(
                    startTs: row.startTs,
                    day: StoreReader.localDayKey(Date(timeIntervalSince1970: TimeInterval(row.startTs))),
                    sport: row.sport, result: result) else { continue }
            sessions.append(session)
        }
        return HeartRateRecoveryHistory.summarize(sessions)
    }
}

/// The stored days before the app's live window, for the long ranges of Trends and "Jump to date" (wave 2, the long
/// view). The same merge Android's Trends series read (`NoopCore.CoreRead.series`): imported rows win a day, computed
/// ones fill the rest. Read on demand, nothing stored. Analysis migration required: no.
public enum TrendHistoryRead {
    /// Every day with a stored row from the first one held up to the day before `before`, oldest first.
    public static func days(reader: StoreReader, before: String) async -> [DailyMetric] {
        guard let first = StoreReader.localDay(fromKey: before) else { return [] }
        let to = StoreReader.localDayKey(first.addingTimeInterval(-12 * 3600))
        return StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: "2000-01-01", to: to),
                                      computed: await reader.unionComputedDailyMetrics(from: "2000-01-01", to: to))
            .filter { $0.day < before }
            .sorted { $0.day < $1.day }
    }
}
