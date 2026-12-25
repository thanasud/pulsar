import XCTest
import StrandAnalytics
@testable import StrandCore
import WhoopStore
import WhoopProtocol

final class ActivitySuggestionsTests: XCTestCase {
    typealias S = ActivitySuggestions

    private func candidate(_ start: Int, minutes: Int = 30, track: String = "heartRate", load: Double = 100,
                           kinds: [String] = ["strength", "cycle", "other"],
                           share: Double? = nil) -> ActivityCandidateRow {
        ActivityCandidateRow(deviceId: "my-whoop", track: track, startTs: start, endTs: start + minutes * 60,
                             ruleVersion: ActivityCandidates.ruleVersion, avgBpm: 128, peakBpm: 150, load: load,
                             cadence: nil, locomotionShare: share, kinds: kinds)
    }
    private func workout(_ start: Int, _ end: Int, source: String = "manual") -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: "Strength Training", source: source,
                   durationS: Double(end - start), energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                   distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    func testOneResolverGivesEveryStateAndAnAnswerCountsEverywhere() {
        let rows = [candidate(10_000), candidate(20_000), candidate(30_000), candidate(40_000, track: "walk", kinds: ["walk"])]
        let suggestion = S.resolve(candidates: [rows[1]], answers: [], workouts: [], settings: .init())[0]
        let answered = S.answer(suggestion, .everyday, sport: nil, origin: .notification, shownAt: 21_000,
                                now: 22_000, workout: nil)
        let all = S.resolve(candidates: rows, answers: [answered], workouts: [workout(30_100, 31_700)],
                            settings: .init())
        XCTAssertEqual(all.map(\.state), [.open, .answered(.everyday), .logged, .open])
        XCTAssertEqual(answered.origin, .notification)
        XCTAssertEqual(answered.answerDelaySeconds, 1_000)
        XCTAssertEqual(answered.shownKind, "strength")
    }

    func testAnAnswerStandsWhenANewRuleMovesTheStartOrJoinsTwoSpans() {
        // Answered under the old rule as two walks; the new rule reads one walk that starts earlier.
        let old = [candidate(10_600, minutes: 20, track: "walk", kinds: ["walk"]),
                   candidate(12_400, minutes: 20, track: "walk", kinds: ["walk"])]
        let second = S.resolve(candidates: [old[1]], answers: [], workouts: [], settings: .init())[0]
        let answered = S.answer(second, .everyday, sport: nil, origin: .today, shownAt: nil, now: 20_000, workout: nil)
        let joined = candidate(10_000, minutes: 60, track: "walk", kinds: ["walk"])
        XCTAssertEqual(S.resolve(candidates: [joined], answers: [answered], workouts: [], settings: .init()).map(\.state),
                       [.answered(.everyday)])
        // The same stretch on the other track, or a later walk, is another question.
        let other = candidate(10_000, minutes: 60)
        let later = candidate(20_000, minutes: 60, track: "walk", kinds: ["walk"])
        XCTAssertEqual(S.resolve(candidates: [other, later], answers: [answered], workouts: [], settings: .init()).map(\.state),
                       [.open, .open])
    }

    func testALegacyDetectedRowDoesNotCountAsLoggedButAConfirmedOneDoes() {
        let all = S.resolve(candidates: [candidate(10_000), candidate(20_000)], answers: [],
                            workouts: [workout(10_000, 11_800, source: "my-whoop-noop"),
                                       workout(20_000, 21_800, source: WorkoutSource.confirmedSuggestionSource)],
                            settings: .init())
        XCTAssertEqual(all.map(\.state), [.open, .logged])
    }

    func testTheLevelGatesHeartRateSpansAndTheWalkSwitchHidesWalks() {
        let rows = [candidate(10_000, load: 70), candidate(20_000, track: "walk", load: 20, kinds: ["walk"])]
        let balanced = S.resolve(candidates: rows, answers: [], workouts: [], settings: .init(level: .balanced))
        XCTAssertEqual(balanced.map(\.asks), [false, true])
        let more = S.resolve(candidates: rows, answers: [], workouts: [], settings: .init(level: .more))
        XCTAssertEqual(more.map(\.asks), [true, true])
        let noWalks = S.resolve(candidates: rows, answers: [], workouts: [], settings: .init(walks: false))
        XCTAssertEqual(noWalks.map(\.track), [.heartRate])
    }

    func testOnlySettledOpenSuggestionsAboveTheLevelAreAskedNewestFirst() {
        let rows = [candidate(10_000), candidate(20_000), candidate(30_000, load: 40), candidate(40_000)]
        let all = S.resolve(candidates: rows, answers: [], workouts: [], settings: .init())
        let now = 40_000 + 30 * 60 + 5 * 60   // the last one ended five minutes ago
        XCTAssertEqual(S.toAsk(all, now: now).map(\.start), [20_000, 10_000])
        XCTAssertEqual(S.toAsk(all, now: now, snoozed: ["heartRate:20000"]).map(\.start), [10_000])
    }

    /// 2026-11-04: a notification at 07:27:50 for a walk that went on until 07:29, because a span computed
    /// mid-walk ends where its data ended and the wait ran on the clock.
    func testTheWaitIsMeasuredOnTheDataNotOnTheClock() {
        let end = 10_000 + 30 * 60
        let later = end + 3 * 3_600
        func resolve(through: Int?) -> [S.Suggestion] {
            S.resolve(candidates: [candidate(10_000, track: "walk", kinds: ["walk"])], answers: [], workouts: [],
                      settings: .init(), dataThrough: through)
        }
        XCTAssertTrue(S.toAsk(resolve(through: end), now: later).isEmpty, "the data stops where the span stops")
        XCTAssertTrue(S.inbox(resolve(through: end), now: later).isEmpty)
        XCTAssertTrue(S.toAsk(resolve(through: end + S.settleSeconds - 60), now: later).isEmpty)
        XCTAssertEqual(S.toAsk(resolve(through: end + S.settleSeconds), now: later).map(\.start), [10_000])
        XCTAssertTrue(S.toAsk(resolve(through: end + S.settleSeconds), now: end + 60).isEmpty, "nor ahead of the clock")
        XCTAssertEqual(S.toAsk(resolve(through: nil), now: later).map(\.start), [10_000], "before the first refresh")
    }

    // MARK: One evening is one question

    private var bangkok: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        return calendar
    }
    /// Thursday 24 December 2026, `hour`:`minute` in Bangkok.
    private func at(_ hour: Int, _ minute: Int, day: Int = 24) -> Int {
        Int(bangkok.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!.timeIntervalSince1970)
    }
    private func open(_ rows: [ActivityCandidateRow], through: Int? = nil, history: [WorkoutRow] = []) -> [S.Suggestion] {
        S.resolve(candidates: rows, answers: [], workouts: [], settings: .init(), dataThrough: through, history: history,
                  calendar: bangkok)
    }
    private var evening: [ActivityCandidateRow] {
        [candidate(at(19, 2), minutes: 19), candidate(at(19, 38), minutes: 22, load: 60, kinds: ["walk", "strength", "other"]),
         candidate(at(20, 21), minutes: 20)]
    }

    func testAnEveningOfMatchesIsOneQuestionAndALongRestMakesTwo() {
        let groups = S.grouped(open(evening), calendar: bangkok)
        XCTAssertEqual(groups.map { $0.members.map(\.start) }, [[at(19, 2), at(19, 38), at(20, 21)]], "rests of 17 and 21 minutes")
        XCTAssertEqual(groups[0].id, "heartRate:\(at(19, 2))")
        XCTAssertEqual(groups[0].activeMinutes, 61)
        XCTAssertEqual(groups[0].avgBpm, 128)
        let apart = S.grouped(open([candidate(at(18, 0)), candidate(at(19, 15))]), calendar: bangkok)
        XCTAssertEqual(apart.map(\.start), [at(19, 15), at(18, 0)], "a rest of 45 minutes, newest first")
    }

    func testWalksOtherKindsAndTheNextDayStayTheirOwnQuestion() {
        let run = ["run", "walk", "other"], lift = ["strength", "cycle", "other"]
        XCTAssertEqual(S.grouped(open([candidate(at(18, 0), kinds: lift), candidate(at(18, 40), kinds: run)]), calendar: bangkok).count, 2,
                       "lifting, then a run")
        XCTAssertEqual(S.grouped(open([candidate(at(18, 0)), candidate(at(18, 35), track: "walk", kinds: ["walk"]),
                                       candidate(at(18, 55))]), calendar: bangkok).map { $0.members.count }.sorted(), [1, 2],
                       "a walk between two stretches stays a walk")
        XCTAssertEqual(S.grouped(open([candidate(at(3, 20)), candidate(at(4, 5))]), calendar: bangkok).count, 2, "the day begins at 04:00")
    }

    func testAnEveningIsAskedAboutOnceNoOtherStretchCanFollow() {
        let end = at(20, 41), late = at(23, 0)
        XCTAssertTrue(S.groupsToAsk(open(evening, through: end + 20 * 60), now: late, calendar: bangkok).isEmpty,
                      "another match could still follow")
        let asked = S.groupsToAsk(open(evening, through: end + S.groupRestSeconds), now: late, calendar: bangkok)
        XCTAssertEqual(asked.map { $0.members.count }, [3], "a stretch below the level comes along")
        XCTAssertTrue(S.groupsToAsk(open([evening[1]]), now: late, calendar: bangkok).isEmpty, "alone it is not asked about")
        XCTAssertTrue(S.groupsToAsk(open(evening), now: late, snoozed: ["heartRate:\(at(19, 38))"], calendar: bangkok).isEmpty)
        let walk = candidate(at(21, 0), track: "walk", kinds: ["walk"])
        XCTAssertEqual(S.groupsToAsk(open([walk], through: at(21, 30) + S.settleSeconds), now: late, calendar: bangkok).count, 1,
                       "a walk waits as long as before")
    }

    func testTheUsualSportIsTheLastOneAtThisTimeOfTheWeek() {
        func row(_ start: Int, _ sport: String, source: String = "manual") -> WorkoutRow {
            WorkoutRow(startTs: start, endTs: start + 3_600, sport: sport, source: source, durationS: 3_600, energyKcal: nil,
                       avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        }
        let history = [row(at(19, 30, day: 10), "Tennis"), row(at(20, 15, day: 17), "Soccer"), row(at(19, 0, day: 23), "Running"),
                       row(at(7, 0, day: 17), "Yoga"), row(at(18, 40, day: 17), "Walking"), row(at(19, 40, day: 17), "Workout"),
                       row(at(19, 10, day: 17), "Boxing", source: "apple-health")]
        XCTAssertEqual(open(evening, history: history).map(\.usualSport), ["Soccer", "Soccer", "Soccer"])
        XCTAssertEqual(open([candidate(at(9, 30))], history: history).map(\.usualSport), [nil])
        XCTAssertEqual(open([candidate(at(19, 2), track: "walk", kinds: ["walk"])], history: history).map(\.usualSport), [nil])
    }

    func testAHeartRateSpanBelowTheLoadIsNotAskedHoweverMuchOfItWasWalked() {
        // There is no mixed way any more (rule activity-v3): a way with a stop in it is two walks on the
        // walk track, so a share of walking never lets a heart-rate span past its load.
        let rows = [candidate(10_000, load: 35, kinds: ["walk", "strength", "other"], share: 0.6),
                    candidate(20_000, load: 35, share: 0.5), candidate(30_000, load: 35)]
        func asks(_ level: ActivityCandidates.Level) -> [Bool] {
            S.resolve(candidates: rows, answers: [], workouts: [], settings: .init(level: level)).map(\.asks)
        }
        XCTAssertEqual(asks(.more), [false, false, false])
        XCTAssertEqual(asks(.balanced), [false, false, false])
        XCTAssertEqual(asks(.onlyClear), [false, false, false])
        let walk = [candidate(40_000, track: "walk", load: 12, kinds: ["walk"], share: 0.9)]
        XCTAssertEqual(S.resolve(candidates: walk, answers: [], workouts: [],
                                 settings: .init(level: .onlyClear)).map(\.asks), [true],
                       "a walk is asked about at every level")
    }

    func testARefreshRecordsTheNewestMinuteItSawForThatDevice() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let store = try await WhoopStore.inMemory()
        let now = 1_793_900_000
        let steps = (0..<120).map { StepSample(ts: now - 7_200 + $0, counter: $0, activityClass: 1) }
        try await store.insert(Streams(steps: steps), deviceId: "my-whoop")
        try await S.refresh(store: store, deviceId: "my-whoop", computedId: "my-whoop-noop", hrMax: 180, now: now,
                            calendar: calendar)
        let expected = ((now - 7_200 + 119) / 60) * 60
        let seen = await S.dataThrough(store: store, deviceId: "my-whoop")
        let other = await S.dataThrough(store: store, deviceId: "whoop-b")
        XCTAssertEqual(seen, expected)
        XCTAssertNil(other)
    }

    func testAnOlderScanCannotReplaceTheNewerSuggestions() async throws {
        let store = try await WhoopStore.inMemory()
        let latest = candidate(12_000)
        try await store.replaceActivityCandidates(deviceId: "my-whoop", from: 10_000, to: 20_000,
                                                   rows: [latest], scannedThrough: 19_980)
        try await store.replaceActivityCandidates(deviceId: "my-whoop", from: 10_000, to: 19_000,
                                                   rows: [candidate(11_000)], scannedThrough: 18_960)
        let rows = try await store.activityCandidates(deviceId: "my-whoop", from: 10_000, to: 20_000)
        let dataThrough = await S.dataThrough(store: store, deviceId: "my-whoop")
        XCTAssertEqual(rows, [latest])
        XCTAssertEqual(dataThrough, 19_980)
    }

    func testTheInboxListsOnlyOpenOnesAndTheSheetOffersTheDaysOpenOnes() {
        let rows = [candidate(10_000), candidate(20_000), candidate(30_000, load: 40)]
        let a = S.answer(S.resolve(candidates: [rows[0]], answers: [], workouts: [], settings: .init())[0],
                         .sport, sport: "Strength Training", origin: .today, shownAt: nil, now: 50_000, workout: nil)
        let all = S.resolve(candidates: rows, answers: [a], workouts: [], settings: .init())
        XCTAssertEqual(S.inbox(all, now: 60_000).map(\.start), [20_000],
                       "an open span below the wearer's level is not asked about and an answered one waits for nothing, so the inbox leaves both out")
        XCTAssertEqual(S.forSheet(all, dayStart: 0, dayEnd: 86_400).map(\.start), [20_000, 30_000],
                       "the sheet offers spans below the level too, never answered ones")
    }

    // Real data 2026-11-28: strength sessions logged in NOOP's own logger sat open in the inbox for days, heart-rate
    // edges of confirmed walks asked a second time, and week-old open spans filled the inbox.

    func testASessionLoggedInTheTrainingLoggerCountsAsLogged() {
        let all = S.resolve(candidates: [candidate(10_000, minutes: 60)], answers: [], workouts: [],
                            sessions: [10_500..<13_000], settings: .init())
        XCTAssertEqual(all.first?.state, .logged)
    }

    func testAHeartRateSpanBesideASettledWalkFollowsTheWalk() {
        let walk = candidate(20_000, minutes: 30, track: "walk", kinds: ["walk"])
        let edge = candidate(20_000 + 30 * 60 + 120, minutes: 20)
        let far = candidate(40_000, minutes: 20)
        let walkAnswer = S.answer(S.resolve(candidates: [walk], answers: [], workouts: [], settings: .init())[0],
                                  .walk, sport: nil, origin: .today, shownAt: nil, now: 50_000, workout: nil)
        let all = S.resolve(candidates: [walk, edge, far], answers: [walkAnswer], workouts: [], settings: .init())
        XCTAssertEqual(all.map(\.state), [.answered(.walk), .logged, .open])
        // A run straight after the walk is its own activity, not the walk's edge.
        let run = candidate(20_000 + 30 * 60 + 300, minutes: 40)
        XCTAssertEqual(S.resolve(candidates: [walk, run], answers: [walkAnswer], workouts: [], settings: .init())
                        .map(\.state), [.answered(.walk), .open])
        // A walk answered as everyday saved no workout, so its edge is not "already in your workouts".
        let everyday = S.answer(S.resolve(candidates: [walk], answers: [], workouts: [], settings: .init())[0],
                                .everyday, sport: nil, origin: .today, shownAt: nil, now: 50_000, workout: nil)
        XCTAssertEqual(S.resolve(candidates: [walk, edge], answers: [everyday], workouts: [], settings: .init())
                        .map(\.state), [.answered(.everyday), .open])
    }

    func testTheTodayPromptAsksOnlyWhatTheInboxShows() {
        let day = 86_400
        let all = S.resolve(candidates: [candidate(0), candidate(5 * day)], answers: [], workouts: [], settings: .init())
        XCTAssertEqual(S.toAsk(all, now: 6 * day).map(\.start), [5 * day])
        XCTAssertEqual(S.toAsk(all, now: 6 * day).map(\.id), S.inbox(all, now: 6 * day).filter { $0.state == .open }.map(\.id))
    }

    func testAnOpenSpanLeavesTheInboxAfterThreeDays() {
        let day = 86_400
        let old = candidate(0)
        let recent = candidate(5 * day)
        let all = S.resolve(candidates: [old, recent], answers: [], workouts: [], settings: .init())
        XCTAssertEqual(S.inbox(all, now: 6 * day).map(\.start), [5 * day])
    }

    /// Two weeks back from 2026-10-31 cross the end of summer time in Berlin: the refresh must still reach today.
    func testTheRefreshReachesTodayAcrossAClockChange() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let store = try await WhoopStore.inMemory()
        let todayStart = Int(calendar.date(from: DateComponents(year: 2026, month: 10, day: 31))!.timeIntervalSince1970)
        let lift = todayStart + 15 * 3_600
        var hr: [HRSample] = []
        for t in stride(from: lift - 3_600, to: lift + 50 * 60, by: 1) {
            hr.append(HRSample(ts: t, bpm: t >= lift ? 140 : 62))
        }
        try await store.insert(Streams(hr: hr), deviceId: "my-whoop")
        try await store.upsertDailyMetrics([DailyMetric(day: "2026-10-31", totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil, restingHr: 55, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil)], deviceId: "my-whoop")
        let found = try await S.refresh(store: store, deviceId: "my-whoop", computedId: "my-whoop-noop", hrMax: 185,
                                        now: lift + 2 * 3_600, calendar: calendar)
        XCTAssertEqual(found.map(\.start), [lift])
        XCTAssertEqual(found.first?.durationMinutes, 50)
    }

    func testALegacyDismissedSpanStaysForgotten() {
        let all = S.resolve(candidates: [candidate(10_000)], answers: [], workouts: [],
                            legacyDismissed: [10_500 ..< 11_000], settings: .init())
        XCTAssertTrue(all.isEmpty)
    }
}
