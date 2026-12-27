import Foundation
import WhoopStore

// WhatWorksFeed.swift — the pairs of "What works for you" (Training Load plan §9.3 Paket 5, Q50, Q66, Q75), built
// from the wearer's own data for `WhatWorks.evaluate`. Every outcome is against the wearer's own course, every factor
// is from before the morning or session it is paired with, and days the journal names being unwell are left out.
//
//   - `alcohol.recovery`: alcohol logged on the evening before (journal day D − 1) against the morning's Charge on
//     day D minus the mean of the 28 days before it (at least 14 of them).
//   - `sleepDebt.strength`: the three nights up to the session averaging under seven hours, against the session's
//     strength: each lift's best estimated maximum against the median of that lift's sessions in the 56 days
//     before (at least three, the session itself never part of its own course), in percent, averaged over the
//     session's lifts.
//   - `sleep.effort`: a night under seven hours before the session, against how hard the sets felt: the wearer's
//     own mean effort rating of the 56 days before minus this session's (so a set that felt easier is positive).
//   - `caffeine.strength`: caffeine logged on the session's day, against the session's strength as above. The plan
//     names repetitions at the same weight; the estimated maximum is that same quantity (weight and repetitions
//     of the best set), so one strength outcome serves both pairs.
//   - `lateTraining.sleep` (Q66, a personal observation, never advice): a strength session starting at 20:00 or
//     later, against that night's sleep minus the mean of the 28 nights before (at least 14).
//   - `sleep.heartCost` (the plan's "sleep and pulse at the same pace"): a night under seven hours before an
//     endurance session, against the beats that session spent per kilometre (`CardioSessionMetrics.beatsPerKm`,
//     the Cardio page's heart cost) relative to the median of the same sport's sessions in the 56 days before (at
//     least three), in percent, fewer beats positive. Beats per kilometre is the pulse at the pace actually run,
//     so it needs no pace matching; it is never compared across sports.
//   - `carbs.longSession` (the plan's "carbohydrates and holding on in long sessions"): at least 30 g of
//     carbohydrate logged in the four hours before an endurance session of an hour or more, against that
//     session's heart cost as above. Only sessions on days with food logged sit on either side. The time is when
//     the food was logged, the nearest the log knows to when it was eaten; 30 g and four hours are NOOP's own
//     round figures for "ate carbohydrate before it", not a dose.
//
// Lighter weeks are left out of the strength and effort pairs: a week whose lifted volume is under 60 % of the mean
// of the four weeks before it (at least two of them with lifting) is a lighter week, and its sessions say nothing
// about a factor. Seven hours is the adult minimum of the AASM/SRS consensus (Watson et al. 2015).
//
// The difference shown is shrunk towards no effect (Q75's cautious prior): shown = w · seen, w = n / (n + k), with n
// the sessions with the factor and k the same pseudo-count `DoseResponseEngine` uses. The stage itself is decided
// by `WhatWorks` on the unshrunk test, so shrinking only keeps an early number from claiming more than it holds.
//
// Analysis migration required: no. Nothing is stored; the finding is worked out from stored inputs when read.

public enum WhatWorksFeed {

    public enum PairId: String, CaseIterable, Sendable {
        case alcoholRecovery = "alcohol.recovery"
        case sleepDebtStrength = "sleepDebt.strength"
        case sleepEffort = "sleep.effort"
        case caffeineStrength = "caffeine.strength"
        case lateTrainingSleep = "lateTraining.sleep"
        case sleepHeartCost = "sleep.heartCost"
        case carbsLongSession = "carbs.longSession"
    }

    /// One logged food's carbohydrate, at the time it was logged.
    public struct CarbIntake: Sendable {
        public let loggedAt: Int, day: String, grams: Double
        public init(loggedAt: Int, day: String, grams: Double) { self.loggedAt = loggedAt; self.day = day; self.grams = grams }
    }
    public static let carbGrams = 30.0
    public static let carbWindowSeconds = 4 * 3600
    public static let longSessionSeconds = 3600.0

    /// A night under this many minutes counts as short.
    public static let shortNightMinutes = 420.0
    /// A session starting at this local hour or later counts as late.
    public static let lateHour = 20
    /// A week under this share of the four weeks before it counts as lighter.
    public static let lighterWeekShare = 0.6

    public struct Day: Sendable {
        public let day: String
        public let recovery: Double?
        public let sleepMinutes: Double?
        public init(day: String, recovery: Double?, sleepMinutes: Double?) {
            self.day = day; self.recovery = recovery; self.sleepMinutes = sleepMinutes
        }
    }

    static func add(_ day: String, _ n: Int) -> String { WeeklyDigestEngine.addDays(day, n) }

    /// The Monday-based week a day falls in, counted from 1970-01-05 (a Monday).
    static func week(_ day: String) -> Int {
        let days = daysSinceMonday(day)
        return days >= 0 ? days / 7 : (days - 6) / 7
    }

    /// The weekday, 0 for Monday to 6 for Sunday.
    static func weekday(_ day: String) -> Int { ((daysSinceMonday(day) % 7) + 7) % 7 }

    /// Days since 1970-01-05, a Monday.
    static func daysSinceMonday(_ day: String) -> Int {
        let parts = DayKeyNumbers.of(day)
        guard parts.count == 3 else { return 0 }
        // Days since 1970-01-01 from the civil date (Hinnant's days_from_civil), with no calendar object per call.
        let y = parts[1] <= 2 ? parts[0] - 1 : parts[0]
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (parts[1] + 9) % 12
        let doy = (153 * mp + 2) / 5 + parts[2] - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468 - 4
    }

    /// Q75's adjustment for weekday and the value before: each session's value minus its weekday's own offset (the
    /// mean of that weekday's sessions minus the mean of all, once the weekday has three or more), then minus the
    /// part the previous session's value explains (the least-squares slope of value on previous value, from ten
    /// pairs, kept between 0 and 1 so it never overcorrects). Fitted on all sessions of the pair together, with and
    /// without the factor, so it cannot carry the factor's own effect into the slope more than the share it is in.
    static func adjusted(_ sessions: [WhatWorks.Session]) -> [WhatWorks.Session] {
        guard sessions.count >= 10 else { return sessions }
        let mean = sessions.map(\.value).reduce(0, +) / Double(sessions.count)
        var byDay: [Int: [Double]] = [:]
        for s in sessions { byDay[weekday(s.day), default: []].append(s.value) }
        let offset = byDay.mapValues { $0.count >= 3 ? $0.reduce(0, +) / Double($0.count) - mean : 0 }
        let step1 = sessions.map { WhatWorks.Session(day: $0.day, value: $0.value - (offset[weekday($0.day)] ?? 0)) }
        let pairs = zip(step1, step1.dropFirst()).map { ($0.value, $1.value) }
        let mx = pairs.map(\.0).reduce(0, +) / Double(pairs.count), my = pairs.map(\.1).reduce(0, +) / Double(pairs.count)
        let sxx = pairs.map { ($0.0 - mx) * ($0.0 - mx) }.reduce(0, +)
        let sxy = pairs.map { ($0.0 - mx) * ($0.1 - my) }.reduce(0, +)
        let slope = sxx > 0 ? min(1, max(0, sxy / sxx)) : 0
        return step1.enumerated().map { i, s in
            i == 0 ? s : WhatWorks.Session(day: s.day, value: s.value - slope * (step1[i - 1].value - mx))
        }
    }

    /// The weeks whose lifted volume is under `lighterWeekShare` of the mean of the four weeks before.
    static func lighterWeeks(_ lifts: [[ExercisePerformancePoint]]) -> Set<Int> {
        var volume: [Int: Double] = [:]
        for p in lifts.joined() { volume[week(p.day), default: 0] += p.volumeLoadKg }
        return Set(volume.keys.filter { w in
            let before = (1...4).compactMap { volume[w - $0] }.filter { $0 > 0 }
            guard before.count >= 2 else { return false }
            return volume[w]! < lighterWeekShare * before.reduce(0, +) / Double(before.count)
        })
    }

    /// One morning's or night's value against the mean of the 28 before it, nil with fewer than 14.
    static func againstMonth(_ d: String, _ value: (String) -> Double?) -> Double? {
        guard let v = value(d) else { return nil }
        let prior = (1...28).compactMap { value(add(d, -$0)) }
        guard prior.count >= 14 else { return nil }
        return v - prior.reduce(0, +) / Double(prior.count)
    }

    /// Every pair from the wearer's days, yes-answers of the journal and lift histories (one list per exercise).
    /// `tzOffsetSeconds` places a session's start on the local clock.
    public static func pairs(days: [Day], journal: [(day: String, question: String, notes: String?)],
                             lifts: [[ExercisePerformancePoint]], cardio: [CardioSessionMetrics] = [],
                             carbs: [CarbIntake] = [], tzOffsetSeconds: Int = 0) -> [WhatWorks.Pair] {
        let alcohol = JournalCauseMatch.days(of: .alcohol, in: journal)
        let caffeine = JournalCauseMatch.days(of: .caffeine, in: journal)
        let unwell = JournalCauseMatch.days(of: .sick, in: journal)
        func ill(_ d: String) -> Bool { unwell.contains(d) || unwell.contains(add(d, -1)) }
        let byDay = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        func sleep(_ d: String) -> Double? { byDay[d]?.sleepMinutes }

        // Alcohol the evening before and the morning's Charge against its own month.
        var recoverySessions: [WhatWorks.Session] = []
        var alcoholMornings = Set<String>()
        for d in days.map(\.day).sorted() where !ill(d) {
            guard let v = againstMonth(d, { byDay[$0]?.recovery }) else { continue }
            recoverySessions.append(.init(day: d, value: v))
            if alcohol.contains(add(d, -1)) { alcoholMornings.insert(d) }
        }

        // Strength sessions: one value per session day, from each lift against its own course; lighter weeks out.
        let lighter = lighterWeeks(lifts)
        var strength: [String: [Double]] = [:]
        var effort: [String: [Double]] = [:]
        var lateDays = Set<String>(), sessionDays = Set<String>()
        for points in lifts {
            for p in points {
                sessionDays.insert(p.day)
                if ((p.startTs + tzOffsetSeconds) % 86_400 + 86_400) % 86_400 >= lateHour * 3600 { lateDays.insert(p.day) }
                guard !lighter.contains(week(p.day)) else { continue }
                let before = points.filter { $0.day < p.day && $0.day >= add(p.day, -56) }
                if let e = p.bestE1RMKg {
                    let course = before.compactMap(\.bestE1RMKg).sorted()
                    if course.count >= 3 {
                        let median = course.count % 2 == 0
                            ? (course[course.count / 2 - 1] + course[course.count / 2]) / 2 : course[course.count / 2]
                        if median > 0 { strength[p.day, default: []].append(100 * (e / median - 1)) }
                    }
                }
                if let rpe = p.meanRpe {
                    let course = before.compactMap(\.meanRpe)
                    if course.count >= 3 { effort[p.day, default: []].append(course.reduce(0, +) / Double(course.count) - rpe) }
                }
            }
        }
        func sessions(_ m: [String: [Double]]) -> [WhatWorks.Session] {
            m.keys.sorted().filter { !ill($0) }.map { .init(day: $0, value: m[$0]!.reduce(0, +) / Double(m[$0]!.count)) }
        }
        let strengthSessions = sessions(strength), effortSessions = sessions(effort)

        // A session without the nights its factor needs cannot sit on either side.
        let knownThree = strengthSessions.filter { s in (0...2).allSatisfy { sleep(add(s.day, -$0)) != nil } }
        let debtDays = Set(knownThree.map(\.day).filter { d in
            (0...2).compactMap { sleep(add(d, -$0)) }.reduce(0, +) / 3 < shortNightMinutes
        })
        let knownNight = effortSessions.filter { sleep($0.day) != nil }
        let shortDays = Set(knownNight.map(\.day).filter { sleep($0)! < shortNightMinutes })

        // Late training and that night's sleep (the night ending the next morning).
        let nightSessions: [WhatWorks.Session] = sessionDays.sorted().filter { !ill($0) }.compactMap { d in
            againstMonth(add(d, 1), sleep).map { .init(day: d, value: $0) }
        }

        // Heart cost of endurance sessions against the same sport's own course; one value per day.
        var cost: [String: [Double]] = [:]
        var longCost: [String: [Double]] = [:], fedDays = Set<String>()
        let foodDays = Set(carbs.map(\.day))
        let bySport = Dictionary(grouping: cardio.filter { $0.beatsPerKm != nil }, by: \.sport)
        for (_, list) in bySport {
            for c in list {
                let course = list.filter { $0.day < c.day && $0.day >= add(c.day, -56) }.compactMap(\.beatsPerKm).sorted()
                guard course.count >= 3, let b = c.beatsPerKm else { continue }
                let median = course.count % 2 == 0
                    ? (course[course.count / 2 - 1] + course[course.count / 2]) / 2 : course[course.count / 2]
                guard median > 0 else { continue }
                let value = 100 * (1 - b / median)
                cost[c.day, default: []].append(value)
                if (c.durationS ?? 0) >= longSessionSeconds, foodDays.contains(c.day) {
                    longCost[c.day, default: []].append(value)
                    let before = carbs.filter { $0.loggedAt <= c.startTs && $0.loggedAt > c.startTs - carbWindowSeconds }
                    if before.map(\.grams).reduce(0, +) >= carbGrams { fedDays.insert(c.day) }
                }
            }
        }
        let costSessions = sessions(cost).filter { sleep($0.day) != nil }
        let costShort = Set(costSessions.map(\.day).filter { sleep($0)! < shortNightMinutes })

        return [
            .init(id: PairId.alcoholRecovery.rawValue, factorDays: alcoholMornings, sessions: recoverySessions),
            .init(id: PairId.sleepDebtStrength.rawValue, factorDays: debtDays, sessions: knownThree),
            .init(id: PairId.sleepEffort.rawValue, factorDays: shortDays, sessions: knownNight),
            .init(id: PairId.caffeineStrength.rawValue, factorDays: caffeine.intersection(strengthSessions.map(\.day)),
                  sessions: strengthSessions),
            .init(id: PairId.lateTrainingSleep.rawValue, factorDays: lateDays, sessions: nightSessions),
            .init(id: PairId.sleepHeartCost.rawValue, factorDays: costShort, sessions: costSessions),
            .init(id: PairId.carbsLongSession.rawValue, factorDays: fedDays, sessions: sessions(longCost)),
        ]
    }

    /// The findings on `today`, in the order of `PairId`, with the shown difference shrunk towards no effect.
    public static func findings(days: [Day], journal: [(day: String, question: String, notes: String?)],
                                lifts: [[ExercisePerformancePoint]], cardio: [CardioSessionMetrics] = [],
                                carbs: [CarbIntake] = [], tzOffsetSeconds: Int = 0, today: String) -> [WhatWorks.Finding] {
        WhatWorks.evaluate(pairs(days: days, journal: journal, lifts: lifts, cardio: cardio, carbs: carbs,
                                 tzOffsetSeconds: tzOffsetSeconds),
                           today: today).map(shrunk)
    }

    /// The order the card shows findings in: clear first, then first impressions, then unclear, then the ones still
    /// counting, each group in the order of `PairId`. One order for both apps.
    public static func displayOrder(_ findings: [WhatWorks.Finding]) -> [WhatWorks.Finding] {
        func rank(_ s: WhatWorks.Stage) -> Int {
            switch s { case .clear: return 0; case .firstImpression: return 1; case .unclear: return 2; case .notEnough: return 3 }
        }
        let index = Dictionary(uniqueKeysWithValues: PairId.allCases.enumerated().map { ($1.rawValue, $0) })
        return findings.sorted { (rank($0.stage), index[$0.id] ?? 99) < (rank($1.stage), index[$1.id] ?? 99) }
    }

    /// Q75's cautious prior on the number shown (see the header).
    static func shrunk(_ f: WhatWorks.Finding) -> WhatWorks.Finding {
        guard let d = f.difference else { return f }
        let w = Double(f.sessionsWith) / (Double(f.sessionsWith) + DoseResponseEngine.shrinkageK)
        return WhatWorks.Finding(id: f.id, stage: f.stage, difference: w * d, low: f.low.map { w * $0 },
                                 high: f.high.map { w * $0 }, sessionsWith: f.sessionsWith,
                                 sessionsWithout: f.sessionsWithout)
    }
}
