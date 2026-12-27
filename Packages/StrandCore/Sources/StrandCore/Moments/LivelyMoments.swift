// i18n: data
import Foundation
import WhoopStore

/// The lively moments of the memory coach plan (2026-12-12, package 7): the app speaking first, at the few moments
/// where it has something true to say. Two moments live here, both shown as Momentum cards on Today:
///
/// - **The morning talk.** Once the night is in: the night in one sentence and one real question ("How did you
///   sleep?") with three answers. The answer is the journal's own felt sleep scale (`sleep_quality_felt`), so the
///   patterns and effects read it like any other entry, and the card then says what happens with it.
/// - **Honouring a workout.** After a session of at least ten minutes, what makes this one special against the
///   wearer's own sessions: the farthest or longest of its kind, the hardest of the month, a heart that worked less
///   than in similar sessions, a third day in a row. When nothing is special the app stays silent. A felt answer
///   ("easy, right, hard") is kept per session.
///
/// The words live in the app layer (`LivelyMomentsText`); this file decides WHETHER there is a moment and which facts
/// it carries, and guards against saying the same thing twice within three weeks (`RepeatGuard`).
public enum LivelyMoments {
    /// A night that ended longer ago than this is no longer "last night" (the morning sheet's own window).
    public static let freshHours = 14.0
    /// Local hour from which the morning talk card is no longer shown.
    public static let morningCutoffHour = 18
    /// How long after a session the app still honours it.
    public static let workoutWindowHours = 6.0
    /// Shorter sessions are not honoured.
    public static let minimumWorkoutMinutes = 10.0
    /// A difference to the usual night smaller than this is not worth a sentence.
    public static let usualDeltaMinutes = 20
    /// The journal scale the morning answer is stored under.
    public static let sleepScale = "sleep_quality_felt"

    // MARK: - The morning talk

    public struct Night: Equatable, Sendable {
        public let end: Date
        public let asleepMinutes: Double
        public init(end: Date, asleepMinutes: Double) {
            self.end = end
            self.asleepMinutes = asleepMinutes
        }
    }

    public struct Morning: Equatable, Sendable {
        /// The day the answer is stored under: the evening the night began, as the journal keeps the felt sleep scale
        /// (the morning sheet asks it on yesterday's page), so one night has one rating whichever way it was given.
        public let day: String
        public let asleepMinutes: Int
        /// Minutes more (positive) or fewer than the wearer's usual night, nil when within `usualDeltaMinutes` or
        /// when there are too few nights to know the usual.
        public let usualDelta: Int?
        /// 1 poorly, 2 okay, 3 well, once answered.
        public let answer: Int?
        /// Yesterday's answer, the thread from the day before.
        public let yesterdayAnswer: Int?
    }

<<<<<<< HEAD
    /// Part of the day for greeting labels: morning before 12:00, afternoon before 17:00, evening from 17:00.
    public enum DayPart: Equatable, Sendable {
        case morning, afternoon, evening
    }

    public static func dayPart(at now: Date, calendar: Calendar = .current) -> DayPart {
        let hour = calendar.component(.hour, from: now)
        if hour < 12 { return .morning }
        if hour < 17 { return .afternoon }
        return .evening
    }

    /// The morning moment, or nil. `previousAsleep` are the asleep minutes of the nights before this one.
    public static func morning(latest: Night?, previousAsleep: [Double], answer: Int?, yesterdayAnswer: Int?,
=======
    /// The morning moment, or nil. `usualAsleep` is the wearer's usual night as the Sleep page states it
    /// (`NightSummaryFacts.typicalAsleepMin`), nil while there are too few nights to know one.
    public static func morning(latest: Night?, usualAsleep: Double?, answer: Int?, yesterdayAnswer: Int?,
>>>>>>> v13.2.0-dx
                               now: Date, calendar: Calendar = .current) -> Morning? {
        guard let night = latest, night.asleepMinutes > 0 else { return nil }
        guard calendar.component(.hour, from: now) < morningCutoffHour else { return nil }
        let age = now.timeIntervalSince(night.end)
        guard age >= 0, age <= freshHours * 3_600, calendar.isDate(night.end, inSameDayAs: now) else { return nil }
        var delta: Int?
        if let usualAsleep, usualAsleep > 0 {
            // In the whole minutes the sentence prints, as the Last night card counts them (`SleepGlance`).
            let d = Int(night.asleepMinutes.rounded()) - Int(usualAsleep.rounded())
            if abs(d) >= usualDeltaMinutes { delta = d }
        }
        return Morning(day: sleepDay(wakeDay: night.end, calendar: calendar),
                       asleepMinutes: Int(night.asleepMinutes.rounded()),
                       usualDelta: delta, answer: answer, yesterdayAnswer: yesterdayAnswer)
    }

    /// The journal day a night's felt sleep belongs to: the day before the wake day (the evening it began).
    public static func sleepDay(wakeDay end: Date, calendar: Calendar = .current) -> String {
        dayKey(calendar.date(byAdding: .day, value: -1, to: end) ?? end, calendar: calendar)
    }

    /// The three answers on the felt sleep scale (1...5): poorly 2, okay 3, well 4.
    public static func scale(forAnswer answer: Int) -> Int? {
        switch answer {
        case 1: return 2
        case 2: return 3
        case 3: return 4
        default: return nil
        }
    }

    /// A stored felt sleep scale back to the three answers.
    public static func answer(forScale scale: Int) -> Int {
        scale <= 2 ? 1 : scale == 3 ? 2 : 3
    }

    // MARK: - Honouring a workout

    public struct Session: Equatable, Sendable {
        public let start: Int
        public let end: Int
        public let sport: String
        public let strain: Double?
        public let distanceM: Double?
        public let avgHr: Int?
        public var minutes: Double { Double(end - start) / 60 }
        public init(start: Int, end: Int, sport: String, strain: Double? = nil, distanceM: Double? = nil,
                    avgHr: Int? = nil) {
            self.start = start
            self.end = end
            self.sport = sport
            self.strain = strain
            self.distanceM = distanceM
            self.avgHr = avgHr
        }
    }

    /// What makes a session special, in the order the app prefers to say it.
    public enum Highlight: Equatable, Sendable {
        /// The farthest session of its kind in 90 days, against `previous` earlier ones.
        case farthest(previous: Int, km: Double)
        /// The longest session of its kind in 90 days.
        case longest(previous: Int)
        /// The highest effort of all sessions in 30 days.
        case hardest(previous: Int)
        /// The heart averaged `bpm` beats lower than in `similar` sessions of the same kind and length.
        case calmer(bpm: Int, similar: Int)
        /// The `days`-th day in a row with a session.
        case daysInRow(Int)
    }

    public struct Workout: Equatable, Sendable {
        public let start: Int
        public let sport: String
        public let minutes: Int
        public let highlight: Highlight
        /// 1 easy, 2 right, 3 hard, once answered.
        public let feel: Int?
        public init(start: Int, sport: String, minutes: Int, highlight: Highlight, feel: Int?) {
            self.start = start
            self.sport = sport
            self.minutes = minutes
            self.highlight = highlight
            self.feel = feel
        }
    }

    /// The latest session, when it ended in the last `workoutWindowHours` and something about it is special; nil
    /// otherwise, so the app says nothing rather than a compliment it cannot back.
    public static func workout(sessions: [Session], feel: (Int) -> Int?, now: Date,
                               calendar: Calendar = .current) -> Workout? {
        let nowTs = Int(now.timeIntervalSince1970)
        guard let latest = sessions.filter({ $0.end <= nowTs }).max(by: { $0.end < $1.end }),
              Double(nowTs - latest.end) <= workoutWindowHours * 3_600,
              latest.minutes >= minimumWorkoutMinutes,
              let highlight = highlight(of: latest, among: sessions, calendar: calendar) else { return nil }
        return Workout(start: latest.start, sport: latest.sport, minutes: Int(latest.minutes.rounded()),
                       highlight: highlight, feel: feel(latest.start))
    }

    static func highlight(of s: Session, among all: [Session], calendar: Calendar) -> Highlight? {
        let before = all.filter { $0.end < s.end && $0.start != s.start }
        let sameKind = before.filter { $0.sport == s.sport && s.start - $0.start <= 90 * 86_400 }
        if let km = s.distanceM.map({ $0 / 1_000 }), km >= 1 {
            let distances = sameKind.compactMap(\.distanceM)
            if distances.count >= 3, distances.allSatisfy({ $0 < s.distanceM! }) {
                return .farthest(previous: distances.count, km: km)
            }
        }
        if sameKind.count >= 3, sameKind.allSatisfy({ $0.minutes < s.minutes }) {
            return .longest(previous: sameKind.count)
        }
        if let strain = s.strain {
            let month = before.filter { s.start - $0.start <= 30 * 86_400 }.compactMap(\.strain)
            if month.count >= 5, month.allSatisfy({ $0 < strain }) { return .hardest(previous: month.count) }
        }
        if let hr = s.avgHr {
            let similar = sameKind.filter { abs($0.minutes - s.minutes) <= 0.15 * s.minutes }.compactMap(\.avgHr)
            if similar.count >= 3 {
                let mean = Double(similar.reduce(0, +)) / Double(similar.count)
                let lower = Int((mean - Double(hr)).rounded())
                if lower >= 3 { return .calmer(bpm: lower, similar: similar.count) }
            }
        }
        let days = Set((before + [s]).map { dayKey(Date(timeIntervalSince1970: TimeInterval($0.end)), calendar: calendar) })
        var run = 0
        var cursor = Date(timeIntervalSince1970: TimeInterval(s.end))
        while days.contains(dayKey(cursor, calendar: calendar)) {
            run += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return run >= 3 ? .daysInRow(run) : nil
    }

    /// Where a session's felt answer is kept: a store cursor per session start.
    public static func feelCursor(_ start: Int) -> String { "moment.feel.\(start)" }

    // MARK: - Reading

    public struct Facts: Equatable, Sendable {
        public let morning: Morning?
        public let workout: Workout?
    }

    /// Both moments as they stand now, read from the store.
    public static func read(reader: StoreReader, now: Date = Date(), calendar: Calendar = .current,
                            dismissedDetectedSpans: [String] = []) async -> Facts {
        let store = reader.store
        let nowTs = Int(now.timeIntervalSince1970)
        let today = dayKey(now, calendar: calendar)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now).map { dayKey($0, calendar: calendar) } ?? today

        // The morning: the latest night's end, its asleep minutes as the Sleep page counts them, and the usual night, read
        // over the rows the Sleep page reads it over.
        let from = StoreReader.localDayKey(now.addingTimeInterval(-Double(NightSummaryFacts.typicalNights + 30) * 86_400))
        let to = StoreReader.localDayKey(now.addingTimeInterval(86_400))
        let days = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: to),
                                          computed: await reader.unionComputedDailyMetrics(from: from, to: to))
        let asleep = Dictionary(days.compactMap { d in d.totalSleepMin.map { (d.day, $0) } }, uniquingKeysWith: { a, _ in a })
        let sessions = await reader.allSleepSessions(from: nowTs - 2 * 86_400, to: nowTs + 3_600)
        let last = sessions.filter { $0.endTs - $0.effectiveStartTs >= 3 * 3_600 && $0.endTs <= nowTs }.max { $0.endTs < $1.endTs }
        let offsetSec = calendar.timeZone.secondsFromGMT(for: now)
        let habitual = await reader.habitualMidsleepSec(from: nowTs - 4_000 * 86_400, to: nowTs + 86_400, offsetSec: offsetSec)
        let night = last.flatMap { s -> Night? in
            let end = Date(timeIntervalSince1970: TimeInterval(s.endTs))
            // The minutes the Sleep page shows: the main night's own blocks. The wake day's row can differ from them
            // (a corrected night, an imported total), so it only answers for a night without stages.
            let shown = SleepNight.days(sessions, calendar: calendar).first { $0.contains { $0.startTs == s.startTs } }
                .map { SleepNight.mainGroup($0, offsetSec: offsetSec, habitualMidsleepSec: habitual) }?
                .reduce(0) { $0 + SleepNight.asleepMinutes($1.stagesJSON, effectiveStartTs: $1.effectiveStartTs) } ?? 0
            return (shown > 0 ? shown : asleep[dayKey(end, calendar: calendar)]).map { Night(end: end, asleepMinutes: $0) }
        }
        // The felt sleep of this night lives on the evening before the wake day, the one before on the day before.
        let evening = yesterday
        let eveningBefore = calendar.date(byAdding: .day, value: -2, to: now).map { dayKey($0, calendar: calendar) } ?? yesterday
        let morning = morning(latest: night, usualAsleep: NightSummaryFacts.typicalAsleepMin(days),
                              answer: await sleepAnswer(store: store, day: evening, wakeDay: today),
                              yesterdayAnswer: await sleepAnswer(store: store, day: eveningBefore, wakeDay: yesterday),
                              now: now, calendar: calendar)

        // The workout: the sessions of the last 90 days as Training shows them, one per session however many sources
        // recorded it (strap, Watch, a manual entry), and without the detected ones the wearer deleted.
        let fused = await TrainingSessionResolver.read(reader: reader, from: nowTs - 91 * 86_400, to: nowTs + 3_600,
                                                       dismissedDetectedSpans: dismissedDetectedSpans)
        let workoutSessions = fused.countableRows.map { Session(start: $0.startTs, end: $0.endTs, sport: $0.sport,
                                                                strain: $0.strain, distanceM: $0.distanceM, avgHr: $0.avgHr) }
        var feels: [Int: Int] = [:]
        // The same session `workout` picks: the latest one already over.
        if let latest = workoutSessions.filter({ $0.end <= nowTs }).max(by: { $0.end < $1.end }),
           let value = try? await store.cursor(feelCursor(latest.start)) {
            feels[latest.start] = value
        }
        let workout = workout(sessions: workoutSessions, feel: { feels[$0] }, now: now, calendar: calendar)
        return Facts(morning: morning, workout: workout)
    }

    /// The question text of the old morning sheet, kept on the wake day in both the old `noop-journal` table
    /// and as a custom `JournalEvent`.
    public static let legacySleepQuestion = "How did you sleep?"

    /// The wearer's sleep answer for one night: the felt sleep scale on its evening (`day`), else the custom
    /// event the old morning sheet wrote on `wakeDay`, else the older morning rating (1...3) kept
    /// in `noop-journal` on the wake day.
    public static func sleepAnswer(store: WhoopStore, day: String, wakeDay: String) async -> Int? {
        let events = (try? await store.journalEvents(from: day, to: day, behaviourId: sleepScale)) ?? []
        if let scale = events.filter({ $0.answer }).compactMap(\.scale).last { return answer(forScale: scale) }
        let legacyId = JournalAdoption.customId(for: legacySleepQuestion)
        let wakeEvents = (try? await store.journalEvents(from: wakeDay, to: wakeDay, behaviourId: legacyId)) ?? []
        if let amount = wakeEvents.filter({ $0.answer }).compactMap(\.amount).last {
            return min(3, max(1, Int(amount.rounded())))
        }
        let rows = (try? await store.journalEntries(deviceId: "noop-journal", from: wakeDay, to: wakeDay)) ?? []
        if let value = rows.first(where: { $0.question == legacySleepQuestion })?.numericValue {
            return min(3, max(1, Int(value.rounded())))
        }
        return nil
    }

<<<<<<< HEAD
    /// Whether the wearer has already rated this night through any sleep-rating path.
    public static func isSleepAnswered(store: WhoopStore, day: String, wakeDay: String) async -> Bool {
        await sleepAnswer(store: store, day: day, wakeDay: wakeDay) != nil
=======
    // MARK: - How you felt against the measured night

    /// What the morning answers add up to (plan "lebendig", 2026-12-17): the morning talk promised that over the weeks
    /// the wearer sees whether how they feel matches the measured night, and this keeps the promise. Only a
    /// description of the wearer's own nights, never a cause: the nights called poor against the ones woken rested from.
    public struct FeltSleep: Equatable, Sendable {
        /// Answers on the felt sleep scale in the window.
        public let answered: Int
        public let poorNights: Int
        public let restedNights: Int
        /// Mean asleep minutes of the nights called poor, and of the ones woken rested from; nil until each side has
        /// `minimumPerSide` nights with a measured night.
        public let poorMinutes: Int?
        public let restedMinutes: Int?
        /// How many more poor or rested nights are needed before the comparison, 0 once it stands.
        public var missing: Int { max(0, minimumPerSide - poorNights) + max(0, minimumPerSide - restedNights) }

        public init(answered: Int, poorNights: Int, restedNights: Int, poorMinutes: Int?, restedMinutes: Int?) {
            self.answered = answered; self.poorNights = poorNights; self.restedNights = restedNights
            self.poorMinutes = poorMinutes; self.restedMinutes = restedMinutes
        }
    }

    /// Nights per side before the comparison is said.
    public static let minimumPerSide = 5
    /// The window the comparison reads.
    public static let feltWindowDays = 120

    /// The comparison from answers (day of the evening, felt scale 1...5) and asleep minutes per wake day.
    public static func feltSleep(answers: [String: Int], asleepByWakeDay: [String: Double]) -> FeltSleep {
        var poor: [Double] = [], rested: [Double] = []
        for (day, scale) in answers {
            guard let minutes = asleepByWakeDay[ConversationLedger.day(day, minus: -1)], minutes > 0 else { continue }
            if scale <= 2 { poor.append(minutes) } else if scale >= 4 { rested.append(minutes) }
        }
        func mean(_ v: [Double]) -> Int? {
            v.count >= minimumPerSide ? Int((v.reduce(0, +) / Double(v.count)).rounded()) : nil
        }
        let both = poor.count >= minimumPerSide && rested.count >= minimumPerSide
        return FeltSleep(answered: answers.count, poorNights: poor.count, restedNights: rested.count,
                         poorMinutes: both ? mean(poor) : nil, restedMinutes: both ? mean(rested) : nil)
    }

    /// The comparison read from the store, ending at `now`.
    public static func feltSleep(reader: StoreReader, now: Date = Date()) async -> FeltSleep {
        let to = StoreReader.localDayKey(now)
        let from = StoreReader.localDayKey(now.addingTimeInterval(-Double(feltWindowDays) * 86_400))
        let events = (try? await reader.store.journalEvents(from: from, to: to, behaviourId: sleepScale)) ?? []
        var answers: [String: Int] = [:]
        for e in events where e.answer { if let scale = e.scale { answers[e.day] = scale } }
        let days = StoreReader.mergeDaily(imported: await reader.unionDailyMetrics(from: from, to: to),
                                          computed: await reader.unionComputedDailyMetrics(from: from, to: to))
        let asleep = Dictionary(days.compactMap { d in d.totalSleepMin.map { (d.day, $0) } }, uniquingKeysWith: { a, _ in a })
        return feltSleep(answers: answers, asleepByWakeDay: asleep)
>>>>>>> v13.2.0-dx
    }

    // MARK: - Answering

    /// Stores the morning answer (1...3) as the felt sleep scale under `day`, the night's evening (`Morning.day`).
    public static func answerMorning(store: WhoopStore, day: String, answer: Int) async throws {
        guard let scale = scale(forAnswer: answer) else { return }
        try await JournalBook.answer(store: store, day: day, id: sleepScale, answer: true, scale: scale)
    }

    /// Stores how a session felt (1 easy, 2 right, 3 hard).
    public static func answerWorkout(store: WhoopStore, start: Int, feel: Int) async throws {
        guard (1...3).contains(feel) else { return }
        try await store.setCursor(feelCursor(start), feel)
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.gregorianForDayKeys.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: - Saying it only once

    /// Never the same thing twice within `days` (owner plan: repeat protection). The log keeps what each kind said on
    /// each day; a candidate that reads almost like something said on another day of the window is not said again,
    /// and the next wording is tried instead. Without a free wording the moment stays silent.
    public enum RepeatGuard {
        public static let days = 21
        /// Two texts at least this alike (shared words over all words) count as the same thing.
        public static let sameness = 0.8
        public static let defaultsKey = "moments.shown"

        public struct Shown: Codable, Equatable, Sendable {
            public let day: String
            public let kind: String
            public let text: String
            /// Which moment said it (a night's day, a session's start), so the same moment keeps its words across
            /// midnight; nil in logs written before it was kept.
            public let moment: String?
            public init(day: String, kind: String, text: String, moment: String? = nil) {
                self.day = day
                self.kind = kind
                self.text = text
                self.moment = moment
            }
        }

        public static func similarity(_ a: String, _ b: String) -> Double {
            let wa = words(a), wb = words(b)
            guard !wa.isEmpty || !wb.isEmpty else { return 1 }
            return Double(wa.intersection(wb).count) / Double(wa.union(wb).count)
        }

        static func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }

        /// The first wording not said by this kind for another moment of the window, or nil. A moment that already
        /// spoke keeps its words (a 22:00 workout read again after midnight); without `moment` the day stands in.
        public static func choose(_ variants: [String], kind: String, moment: String? = nil, log: [Shown],
                                  today: String) -> String? {
            func same(_ e: Shown) -> Bool { e.kind == kind && (moment.map { e.moment == $0 } ?? (e.day == today)) }
            if let said = log.first(where: { same($0) && within($0.day, of: today) }), variants.contains(said.text) {
                return said.text
            }
            let earlier = log.filter { $0.kind == kind && !same($0) && within($0.day, of: today) }
            return variants.first { v in !earlier.contains { similarity($0.text, v) >= sameness } }
        }

        /// The log with this moment's text for this kind, older entries than the window dropped.
        public static func logging(_ text: String, kind: String, moment: String? = nil, into log: [Shown],
                                   today: String) -> [Shown] {
            func same(_ e: Shown) -> Bool { e.kind == kind && (moment.map { e.moment == $0 } ?? (e.day == today)) }
            return log.filter { within($0.day, of: today) && !same($0) }
                + [Shown(day: today, kind: kind, text: text, moment: moment)]
        }

        static func within(_ day: String, of today: String) -> Bool {
            guard let a = date(day), let b = date(today) else { return false }
            let gap = Int((b.timeIntervalSince(a) / 86_400).rounded())
            return gap >= 0 && gap < days
        }

        static func date(_ key: String) -> Date? {
            let p = DayKeyNumbers.of(key)
            guard p.count == 3 else { return nil }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC")!
            return utc.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
        }

        public static func load(_ defaults: UserDefaults = .standard) -> [Shown] {
            guard let data = defaults.data(forKey: defaultsKey) else { return [] }
            return (try? JSONDecoder().decode([Shown].self, from: data)) ?? []
        }

        public static func save(_ log: [Shown], _ defaults: UserDefaults = .standard) {
            defaults.set(try? JSONEncoder().encode(log), forKey: defaultsKey)
        }
    }
}
