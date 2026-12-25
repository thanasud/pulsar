import Foundation
import StrandAnalytics
import WhoopStore

/// Activity detection in the daily pass and the ONE resolver every surface reads (fork decision 2026-10-31):
/// the Today prompt, the inbox rows, the logging sheet's suggestions and the notifications all ask
/// `ActivitySuggestions.resolve`, so an answer given in one place is the answer everywhere and a span is
/// never offered twice. Suggestions are shown, never scored.
public enum ActivitySuggestions {

    /// How many days the inbox lists.
    public static let listDays = 14
    /// A suggestion is asked about only once the stored data reaches this far past its end. By then it can no
    /// longer grow: the walk track waits out `walkStopMinutes`, the heart-rate track `joinGapMinutes`.
    public static let settleSeconds = 15 * 60
    /// Share of a suggestion a logged workout must cover for the suggestion to count as logged.
    public static let loggedCoverage = 0.5
    /// A heart-rate span this close to a walk the wearer already settled (answered or logged) belongs to that
    /// walk: the stretch before or after it the step track did not reach (real data 2026-11-28).
    public static let besideWalkSeconds = 10 * 60
    /// The most of such a span that may lie outside the walk for it still to be the walk's edge. A longer one, a
    /// run straight after a walk for instance, is its own activity and is asked about.
    public static let walkEdgeSeconds = 20 * 60
    /// How long an open suggestion stays in the inbox. Nobody remembers last week's unlabelled twenty minutes;
    /// asking about them only fills the inbox (owner 2026-11-28: "ganz viele alte Aktivitätenerkennung").
    public static let inboxOpenDays = 3

    public enum State: Equatable, Sendable {
        case open
        case answered(ActivitySuggestionAnswer.Answer)
        /// A workout from any source already covers it, so it is never asked about.
        case logged
    }

    public struct Suggestion: Equatable, Sendable, Identifiable {
        public let track: ActivityCandidates.Track
        public let start: Int
        public let end: Int
        public let avgBpm: Int?
        public let load: Double
        public let kinds: [ActivityDetectionScore.Kind]
        public let ruleVersion: String
        public let state: State
        /// Whether it is asked about at the wearer's level (`ActivityCandidates.Candidate.asks`).
        public let asks: Bool
        /// Newest minute of data the suggestion was computed against; nil before a refresh recorded one.
        public let dataThrough: Int?
        /// `ActivityCandidates.Candidate.strapStepsMissing`: a walk the strap has no step data for, so its
        /// times are a gap's bounds and a screen showing it must say so.
        public let strapStepsMissing: Bool
        /// Start of the wearer's own closest confirmed session of the same kind (`ActivityLikeBefore`), when that kind
        /// was put first because of it: "like on Tuesday".
        public var likeBefore: Int? = nil
        /// The sport the wearer last saved around this time of the week (`usualSport`); the kinds name no match sport.
        public var usualSport: String? = nil

        public var id: String { "\(track.rawValue):\(start)" }
        public var durationMinutes: Int { (end - start) / 60 }
        public var likelyKind: ActivityDetectionScore.Kind { kinds.first ?? .other }
        /// Whether the data already reaches `settleSeconds` past its end.
        public func isSettled(now: Int) -> Bool { end + settleSeconds <= min(now, dataThrough ?? now) }
    }

    public struct Settings: Equatable, Sendable {
        public var level: ActivityCandidates.Level
        public var walks: Bool
        public init(level: ActivityCandidates.Level = .balanced, walks: Bool = true) {
            self.level = level
            self.walks = walks
        }
    }

    /// Every stored suggestion with its state. `legacyDismissed` are the spans the old Today card was told
    /// to forget; they stay forgotten. Walk suggestions are left out when walks are switched off.
    public static func resolve(candidates: [ActivityCandidateRow], answers: [ActivitySuggestionAnswer],
                               workouts: [WorkoutRow], sessions: [Range<Int>] = [], legacyDismissed: [Range<Int>] = [],
                               settings: Settings, dataThrough: Int? = nil,
                               history: [WorkoutRow] = [], calendar: Calendar = .current) -> [Suggestion] {
        let logged = workouts.filter { WorkoutSource.classify($0.source) != .detected && $0.endTs > $0.startTs }
            .map { $0.startTs..<$0.endTs } + sessions
        let first = candidates.compactMap { row -> Suggestion? in
            guard let track = ActivityCandidates.Track(rawValue: row.track), row.endTs > row.startTs else { return nil }
            if track == .walk, !settings.walks { return nil }
            if legacyDismissed.contains(where: { $0.lowerBound < row.endTs && row.startTs < $0.upperBound }) { return nil }
            let length = Double(row.endTs - row.startTs)
            let covered = logged.contains { w in
                Double(max(0, min(w.upperBound, row.endTs) - max(w.lowerBound, row.startTs))) / length >= loggedCoverage
            }
            let state: State
            let own = self.answers(answers, track: track == .walk ? .walk : .heartRate, start: row.startTs, end: row.endTs)
            if let a = own.max(by: { $0.answeredAtTs < $1.answeredAtTs }) {
                state = .answered(a.answer)
            } else {
                state = covered ? .logged : .open
            }
            let candidate = ActivityCandidates.Candidate(
                track: track, start: row.startTs, end: row.endTs, avgBpm: row.avgBpm, peakBpm: row.peakBpm,
                load: row.load, cadence: row.cadence, locomotionShare: row.locomotionShare, kinds: [])
            var kinds = row.kinds.compactMap(ActivityDetectionScore.Kind.init(rawValue:))
            var likeBefore: Int?
            // An open heart-rate span takes the kind of the wearer's own most similar confirmed sessions first; a
            // walk stays a walk (its own detector already knows).
            if state == .open, track == .heartRate,
               let hint = ActivityLikeBefore.hint(start: row.startTs, end: row.endTs, avgBpm: row.avgBpm, history: history) {
                kinds = [hint.kind] + kinds.filter { $0 != hint.kind }
                likeBefore = hint.exampleStart
            }
            return Suggestion(track: track, start: row.startTs, end: row.endTs, avgBpm: row.avgBpm, load: row.load,
                              kinds: kinds,
                              ruleVersion: row.ruleVersion, state: state, asks: candidate.asks(at: settings.level),
                              dataThrough: dataThrough, strapStepsMissing: candidate.strapStepsMissing,
                              likeBefore: likeBefore,
                              usualSport: state == .open && track == .heartRate
                                ? usualSport(at: row.startTs, history: history, calendar: calendar) : nil)
        }
        // A heart-rate span right beside a walk the wearer already settled is that walk's edge, not a second
        // activity: it follows the walk instead of asking again.
        // Only a walk that is in the workouts (logged, or answered as a walk or sport, which saves one) counts, so
        // "Already in your workouts" stays true; a walk answered as everyday or housework saved nothing.
        let savedWalks = first.filter { s in
            guard s.track == .walk else { return false }
            switch s.state {
            case .logged, .answered(.walk), .answered(.sport): return true
            default: return false
            }
        }
        return first.map { s in
            guard s.track == .heartRate, s.state == .open,
                  savedWalks.contains(where: { isWalkEdge(s, of: $0) })
            else { return s }
            return Suggestion(track: s.track, start: s.start, end: s.end, avgBpm: s.avgBpm, load: s.load, kinds: s.kinds,
                              ruleVersion: s.ruleVersion, state: .logged, asks: s.asks, dataThrough: s.dataThrough,
                              strapStepsMissing: s.strapStepsMissing, likeBefore: s.likeBefore)
        }
    }

    /// Whether heart-rate span `s` is the edge of `walk`: it starts or ends within `besideWalkSeconds` of the walk,
    /// and at most `walkEdgeSeconds` of it lies outside the walk.
    static func isWalkEdge(_ s: Suggestion, of walk: Suggestion) -> Bool {
        guard walk.start - besideWalkSeconds < s.end, s.start < walk.end + besideWalkSeconds else { return false }
        let overlap = max(0, min(s.end, walk.end) - max(s.start, walk.start))
        return (s.end - s.start) - overlap <= walkEdgeSeconds
    }

    /// Whether an open suggestion is still worth asking about: settled, above the wearer's level and from the last
    /// `inboxOpenDays` days. The inbox, the Today prompt and the notification all ask through this one test.
    static func isAskable(_ s: Suggestion, now: Int) -> Bool {
        s.state == .open && s.asks && s.isSettled(now: now) && s.end > now - inboxOpenDays * 86_400
    }

    /// The answers a span resolves to: those of its track over the same stretch, not only those with its exact
    /// start. A new rule can move a start or join two spans, and what the wearer said still stands.
    public static func answers(_ all: [ActivitySuggestionAnswer], track: ActivitySuggestionAnswer.Track,
                               start: Int, end: Int) -> [ActivitySuggestionAnswer] {
        all.filter { $0.track == track && $0.candidateStartTs < end && $0.candidateEndTs > start }
    }

    /// What the Today prompt and a notification ask about: the askable ones (`isAskable`, the inbox's own test),
    /// newest first. `snoozed` are ids the wearer put off with "Later" in this launch.
    public static func toAsk(_ all: [Suggestion], now: Int, snoozed: Set<String> = []) -> [Suggestion] {
        all.filter { isAskable($0, now: now) && !snoozed.contains($0.id) }
            .sorted { $0.start > $1.start }
    }

    /// The inbox rows: only what still waits for an answer, newest first. Answered, auto-saved and logged spans
    /// stay out: they listed two weeks of "Walk detected · Saved as walk" under "Waiting for you" with no way to
    /// clear them (owner 2026-12-07). A saved walk is undone where it lives, in the workouts.
    public static func inbox(_ all: [Suggestion], now: Int) -> [Suggestion] {
        all.filter { $0.end > now - listDays * 86_400 && $0.isSettled(now: now) && isAskable($0, now: now) }
            .sorted { $0.start > $1.start }
    }

    // MARK: - One evening is one question

    /// The longest rest between two stretches of one workout. A heart-rate stretch is asked about only once the data
    /// reaches this far past it too, so an evening of matches is not asked about after the first one.
    public static let groupRestSeconds = 30 * 60

    /// Open stretches that belong to one workout, oldest first: a walk alone, or heart-rate stretches with short
    /// rests between them.
    public struct Group: Equatable, Sendable, Identifiable {
        public let members: [Suggestion]

        /// The first member's, so it stays the same when a later stretch joins.
        public var id: String { members[0].id }
        public var start: Int { members[0].start }
        public var end: Int { members[members.count - 1].end }
        public var track: ActivityCandidates.Track { members[0].track }
        public var likelyKind: ActivityDetectionScore.Kind { members[0].likelyKind }
        public var usualSport: String? { members.lazy.compactMap(\.usualSport).first }
        /// The minutes of the stretches, without the rests.
        public var activeMinutes: Int { members.reduce(0) { $0 + $1.durationMinutes } }
        /// The average over the stretches, each by its length.
        public var avgBpm: Int? {
            let measured = members.compactMap { m in m.avgBpm.map { (bpm: $0, seconds: m.end - m.start) } }
            let seconds = measured.reduce(0) { $0 + $1.seconds }
            guard seconds > 0 else { return nil }
            return Int((Double(measured.reduce(0) { $0 + $1.bpm * $1.seconds }) / Double(seconds)).rounded())
        }

        public init(_ first: Suggestion, _ others: [Suggestion] = []) { members = [first] + others }

        /// Asked about when one stretch is worth it (`isAskable`) and none can follow any more.
        func isAskable(now: Int) -> Bool {
            members.contains { ActivitySuggestions.isAskable($0, now: now) } && members.allSatisfy { m in
                m.track == .walk ? m.isSettled(now: now) : m.end + groupRestSeconds <= min(now, m.dataThrough ?? now)
            }
        }
    }

    /// The open suggestions as the workouts they are asked about, newest first: heart-rate stretches of one day (from
    /// 04:00) with rests of at most `groupRestSeconds` that could be the same activity.
    public static func grouped(_ all: [Suggestion], calendar: Calendar = .current) -> [Group] {
        var groups: [Group] = []
        var joinable: Int?
        for s in all.filter({ $0.state == .open }).sorted(by: { $0.start < $1.start }) {
            guard s.track == .heartRate else {
                groups.append(Group(s))
                continue
            }
            if let i = joinable, let last = groups[i].members.last, s.start - last.end <= groupRestSeconds,
               dayKey(last.start - 4 * 3600, calendar) == dayKey(s.start - 4 * 3600, calendar),
               couldBeTheSame(last, s) {
                groups[i] = Group(groups[i].members[0], Array(groups[i].members.dropFirst()) + [s])
            } else {
                joinable = groups.count
                groups.append(Group(s))
            }
        }
        return groups.sorted { $0.start > $1.start }
    }

    /// Whether two stretches share one of their two likeliest kinds. The kind is only a guess from the steps, and the
    /// matches of one evening are guessed as "walk" or "strength" by chance; lifting and then a run stay two.
    private static func couldBeTheSame(_ a: Suggestion, _ b: Suggestion) -> Bool {
        a.likelyKind == b.likelyKind || !Set(a.kinds.prefix(2)).isDisjoint(with: b.kinds.prefix(2))
    }

    /// The groups to ask about, newest first, by the same test as `toAsk`. A stretch below the wearer's level comes
    /// along with its neighbours. "Later" on one member put off the whole group.
    public static func groupsToAsk(_ all: [Suggestion], now: Int, snoozed: Set<String> = [],
                                   calendar: Calendar = .current) -> [Group] {
        grouped(all, calendar: calendar).filter { group in
            group.isAskable(now: now) && !group.members.contains { snoozed.contains($0.id) }
        }
    }

    /// The sport of the wearer's own last workout on that weekday that began within two hours of that time of day:
    /// Thursday evening is football. A walk names nothing, and neither does "Workout".
    static func usualSport(at start: Int, history: [WorkoutRow], calendar: Calendar) -> String? {
        func week(_ ts: Int) -> (weekday: Int, minute: Int) {
            let c = calendar.dateComponents([.weekday, .hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
            return (c.weekday ?? 0, (c.hour ?? 0) * 60 + (c.minute ?? 0))
        }
        let at = week(start)
        return history.filter { row in
            guard row.startTs < start, [.manual, .confirmed].contains(WorkoutSource.classify(row.source)),
                  ActivityDetectionScore.Kind.of(sport: row.sport) != .walk,
                  !["workout", "activity", "other", "detected"].contains(row.sport.lowercased()) else { return false }
            let then = week(row.startTs)
            return then.weekday == at.weekday && abs(then.minute - at.minute) <= 120
        }.max { $0.startTs < $1.startTs }?.sport
    }

    /// The logging sheet's chips for a day: every open suggestion of that day, below the level too, so a
    /// wearer logging by hand can pick the span the detector saw.
    public static func forSheet(_ all: [Suggestion], dayStart: Int, dayEnd: Int) -> [Suggestion] {
        all.filter { $0.state == .open && $0.start < dayEnd && $0.end > dayStart }.sorted { $0.start < $1.start }
    }

    /// Whether the parts of one workout together hold at least `loggedCoverage` of a suggestion.
    public static func isCovered(_ s: Suggestion, by parts: [WorkoutRow]) -> Bool {
        let held = parts.reduce(0) { $0 + max(0, min($1.endTs, s.end) - max($1.startTs, s.start)) }
        return Double(held) >= Double(s.end - s.start) * loggedCoverage
    }

    /// What the last `refresh` of this device saw, for `resolve`.
    public static func dataThrough(store: WhoopStore, deviceId: String) async -> Int? {
        try? await store.cursor(WhoopStore.activityCandidateDataThroughCursor(deviceId))
    }

    /// The answer row for a suggestion, with what was shown and when.
    public static func answer(_ s: Suggestion, _ answer: ActivitySuggestionAnswer.Answer, sport: String?,
                              origin: ActivitySuggestionAnswer.Origin, shownAt: Int?, now: Int,
                              workout: ActivitySuggestionAnswer.WorkoutKey?) -> ActivitySuggestionAnswer {
        ActivitySuggestionAnswer(
            track: s.track == .walk ? .walk : .heartRate, candidateStartTs: s.start, candidateEndTs: s.end,
            answer: answer, sport: sport, origin: origin, shownKind: s.likelyKind.rawValue, shownScore: s.load,
            modelVersion: s.ruleVersion, startWeightVersion: ActivityCandidates.ruleVersion,
            shownAtTs: shownAt, answeredAtTs: now, workout: workout)
    }

    // MARK: - Daily pass

    /// The stored switch for activity detection (the same key the old Today card used, so a wearer who had
    /// it on keeps it on). Off, the pass computes nothing and every surface stays empty.
    public static let enabledKey = "noopAutoDetectWorkouts"
    public static let walksKey = "noop.activityDetection.walks"
    public static let levelKey = "noop.activityDetection.level"
    public static let notificationsKey = "noop.activityDetection.notifications"

    /// How many recent days every pass recomputes. Older days of the window are recomputed only when the
    /// rule changed, since their data no longer moves.
    public static let refreshDays = 3

    /// Recomputes the suggestions of the recent days from the stored minutes and writes them. Each day reads
    /// only the two weeks before it for the everyday level and the resting heart rate measured that morning
    /// (else the day before), so a day's suggestions never depend on a later day.
    @discardableResult
    public static func refresh(store: WhoopStore, deviceId: String, computedId: String, hrMax: Int, now: Int,
                               calendar: Calendar = .current) async throws -> [ActivityCandidates.Candidate] {
        // Day boundaries come from the calendar, never from 86,400-second steps: across a clock change a day is
        // 23 or 25 hours, and a fixed step lands beside midnight and skips today.
        let todayDate = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now)))
        let today = Int(todayDate.timeIntervalSince1970)
        func daysBefore(_ n: Int) -> Int {
            Int(calendar.date(byAdding: .day, value: -n, to: todayDate)!.timeIntervalSince1970)
        }
        let windowStart = daysBefore(listDays - 1)
        let stored = try await store.activityCandidates(deviceId: deviceId, from: windowStart, to: now + 1)
        let stale = stored.isEmpty || stored.contains { $0.ruleVersion != ActivityCandidates.ruleVersion }
        let firstDay = stale ? windowStart : daysBefore(refreshDays - 1)

        let readFrom = firstDay - 14 * 86_400
        let minutes = try await activityMinutes(store: store, deviceId: deviceId, computedId: computedId,
                                                from: readFrom, to: now + 1)
        let restingByDay = try await restingByDay(store: store, deviceId: deviceId, computedId: computedId,
                                                  from: dayKey(readFrom, calendar), to: dayKey(now, calendar))
        let phoneSteps = await phoneStepHours(store: store, from: firstDay, to: now + 1)

        var found: [ActivityCandidates.Candidate] = []
        var day = firstDay
        while day <= today {
            let next = Int(calendar.date(byAdding: .day, value: 1, to: Date(timeIntervalSince1970: TimeInterval(day)))!
                .timeIntervalSince1970)
            let key = dayKey(day, calendar), previous = dayKey(day - 43_200, calendar)
            if let rest = restingByDay[key] ?? restingByDay[previous] {
                let dayMinutes = slice(minutes, day, next)
                let everyday = ActivityCandidates.everydayHRR(history: slice(minutes, day - 14 * 86_400, day),
                                                              restingHR: rest, hrMax: hrMax)
                found += ActivityCandidates.candidates(dayMinutes, restingHR: rest, hrMax: hrMax,
                                                       everydayHRR: everyday, phoneStepHours: phoneSteps)
            }
            day = next
        }
        try await store.replaceActivityCandidates(deviceId: deviceId, from: firstDay, to: now + 1,
                                                  rows: found.map { row($0, deviceId: deviceId) },
                                                  scannedThrough: minutes.last?.ts)
        return found
    }

    /// One day's suggestions computed on demand, for the logging sheet when detection is off or the day is
    /// older than the stored window. The same reads and rules as `refresh`, never written anywhere.
    public static func dayCandidates(store: WhoopStore, deviceId: String, computedId: String, hrMax: Int,
                                     dayStart: Int, dayEnd: Int, calendar: Calendar = .current) async throws
        -> [ActivityCandidates.Candidate] {
        let minutes = try await activityMinutes(store: store, deviceId: deviceId, computedId: computedId,
                                                from: dayStart - 14 * 86_400, to: dayEnd)
        let resting = try await restingByDay(store: store, deviceId: deviceId, computedId: computedId,
                                             from: dayKey(dayStart - 43_200, calendar), to: dayKey(dayStart, calendar))
        guard let rest = resting[dayKey(dayStart, calendar)] ?? resting[dayKey(dayStart - 43_200, calendar)]
        else { return [] }
        let everyday = ActivityCandidates.everydayHRR(history: slice(minutes, dayStart - 14 * 86_400, dayStart),
                                                      restingHR: rest, hrMax: hrMax)
        return ActivityCandidates.candidates(slice(minutes, dayStart, dayEnd), restingHR: rest, hrMax: hrMax,
                                             everydayHRR: everyday,
                                             phoneStepHours: await phoneStepHours(store: store, from: dayStart,
                                                                                  to: dayEnd))
    }

    /// The PHONE's own hourly steps over the window, for the walks the strap never delivered. Read from both
    /// sources a phone can carry them in, Apple Health on iOS and Health Connect on Android, taking the
    /// larger of the two for an hour rather than their sum: a phone and a watch writing the same hour are
    /// the same steps twice (#589). The core owns the rule, each platform only fills the table.
    static func phoneStepHours(store: WhoopStore, from: Int, to: Int) async -> [Int: Int] {
        var perSource: [[(ts: Int, steps: Int)]] = []
        for id in PhoneHealthReads.sources {
            perSource.append((try? await store.appleStepHours(deviceId: id, fromTs: from, toTs: to)) ?? [])
        }
        return Dictionary(uniqueKeysWithValues: PhoneHealthReads.mergedHours(perSource).map { ($0.ts, $0.steps) })
    }

    /// The stored row of a computed candidate.
    public static func row(_ c: ActivityCandidates.Candidate, deviceId: String) -> ActivityCandidateRow {
        ActivityCandidateRow(deviceId: deviceId, track: c.track.rawValue, startTs: c.start, endTs: c.end,
                             ruleVersion: ActivityCandidates.ruleVersion, avgBpm: c.avgBpm, peakBpm: c.peakBpm,
                             load: c.load, cadence: c.cadence, locomotionShare: c.locomotionShare,
                             kinds: c.kinds.map(\.rawValue))
    }

    /// Resting heart rate by day: what the daily pass computed, else what the strap's own rows carry (an
    /// imported day), so a day the pass has not scored yet is not skipped.
    static func restingByDay(store: WhoopStore, deviceId: String, computedId: String,
                             from: String, to: String) async throws -> [String: Int] {
        var out: [String: Int] = [:]
        for d in try await store.dailyMetrics(deviceId: deviceId, from: from, to: to) { out[d.day] = d.restingHr ?? out[d.day] }
        for d in try await store.dailyMetrics(deviceId: computedId, from: from, to: to) where d.restingHr != nil {
            out[d.day] = d.restingHr
        }
        return out
    }

    /// The minutes the tracks read: heart rate where at least 30 seconds were measured, the strap's step
    /// minutes where a step stream exists, and sleep from the stored sessions.
    static func activityMinutes(store: WhoopStore, deviceId: String, computedId: String,
                                from: Int, to: Int) async throws -> [ActivityCandidates.Minute] {
        let hr = try await store.hrBuckets(deviceId: deviceId, from: from, to: to, bucketSeconds: 60)
        let steps = try await store.stepMinutes(deviceId: deviceId, from: from, to: to)
        var sleep: [(start: Int, end: Int)] = []
        for id in Set([deviceId, computedId]) {
            sleep += try await store.sleepSessions(deviceId: id, from: from - 86_400, to: to, limit: 10_000)
                .map { ($0.startTs, $0.endTs) }
        }
        sleep.sort { $0.start < $1.start }
        let bpmByMinute = Dictionary(hr.filter { $0.sampleSeconds >= 30 }.map { ($0.ts, $0.bpm) },
                                     uniquingKeysWith: { a, _ in a })
        let stepByMinute = Dictionary(steps.map { ($0.ts, $0) }, uniquingKeysWith: { a, _ in a })
        var sleepIndex = 0
        return Set(bpmByMinute.keys).union(stepByMinute.keys).sorted().map { ts in
            while sleepIndex < sleep.count, sleep[sleepIndex].end <= ts { sleepIndex += 1 }
            let asleep = sleep[sleepIndex...].prefix { $0.start <= ts }.contains { ts < $0.end }
            let st = stepByMinute[ts]
            return ActivityCandidates.Minute(ts: ts, bpm: bpmByMinute[ts], steps: st?.steps,
                                             walkSeconds: st?.walkSeconds, runSeconds: st?.runSeconds,
                                             classSeconds: st?.classSeconds, asleep: asleep)
        }
    }

    static func slice(_ minutes: [ActivityCandidates.Minute], _ from: Int, _ to: Int) -> [ActivityCandidates.Minute] {
        func first(_ bound: Int) -> Int {
            var lo = 0, hi = minutes.count
            while lo < hi { let mid = (lo + hi) / 2; if minutes[mid].ts >= bound { hi = mid } else { lo = mid + 1 } }
            return lo
        }
        return Array(minutes[first(from) ..< first(to)])
    }

    public static func dayKey(_ ts: Int, _ calendar: Calendar) -> String {
        let c = calendar.gregorianForDayKeys.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(ts)))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
