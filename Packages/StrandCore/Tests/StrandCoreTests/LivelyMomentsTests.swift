import XCTest
@testable import StrandCore
import WhoopStore

final class LivelyMomentsTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: Morning

    func testMorningNeedsAFreshNightOfToday() {
        let night = LivelyMoments.Night(end: at(12, 7), asleepMinutes: 420)
        XCTAssertNotNil(LivelyMoments.morning(latest: night, usualAsleep: nil, answer: nil, yesterdayAnswer: nil,
                                              now: at(12, 8), calendar: calendar))
        // Yesterday's night is not "last night" any more, even within the hours.
        XCTAssertNil(LivelyMoments.morning(latest: LivelyMoments.Night(end: at(11, 23), asleepMinutes: 420),
                                           usualAsleep: nil, answer: nil, yesterdayAnswer: nil,
                                           now: at(12, 1), calendar: calendar))
        // Too long ago.
        XCTAssertNil(LivelyMoments.morning(latest: LivelyMoments.Night(end: at(12, 5), asleepMinutes: 420),
                                           usualAsleep: nil, answer: nil, yesterdayAnswer: nil,
                                           now: at(12, 20), calendar: calendar))
        // A night that has not ended yet, or one without sleep.
        XCTAssertNil(LivelyMoments.morning(latest: LivelyMoments.Night(end: at(12, 9), asleepMinutes: 420),
                                           usualAsleep: nil, answer: nil, yesterdayAnswer: nil,
                                           now: at(12, 8), calendar: calendar))
        XCTAssertNil(LivelyMoments.morning(latest: LivelyMoments.Night(end: at(12, 7), asleepMinutes: 0),
                                           usualAsleep: nil, answer: nil, yesterdayAnswer: nil,
                                           now: at(12, 8), calendar: calendar))
        XCTAssertNil(LivelyMoments.morning(latest: nil, usualAsleep: nil, answer: nil, yesterdayAnswer: nil,
                                           now: at(12, 8), calendar: calendar))
    }

    func testMorningComparesWithTheUsualNightOnlyWhenItIsKnownAndDifferent() {
        let night = LivelyMoments.Night(end: at(12, 7), asleepMinutes: 480)
        let usual = 420.0
        let m = LivelyMoments.morning(latest: night, usualAsleep: usual, answer: nil, yesterdayAnswer: nil,
                                      now: at(12, 8), calendar: calendar)
        XCTAssertEqual(m?.usualDelta, 60)
        // The night belongs to the evening it began, where the journal keeps the felt scale (review 2026-12-12).
        XCTAssertEqual(m?.day, "2026-12-11")
        XCTAssertEqual(m?.asleepMinutes, 480)
        // Too few nights to know the usual: nothing is compared.
        XCTAssertNil(LivelyMoments.morning(latest: night, usualAsleep: nil, answer: nil,
                                           yesterdayAnswer: nil, now: at(12, 8), calendar: calendar)?.usualDelta)
        // Within twenty minutes is no difference worth saying.
        let close = LivelyMoments.Night(end: at(12, 7), asleepMinutes: 435)
        XCTAssertNil(LivelyMoments.morning(latest: close, usualAsleep: usual, answer: nil, yesterdayAnswer: nil,
                                           now: at(12, 8), calendar: calendar)?.usualDelta)
        // Shorter nights read as negative.
        let short = LivelyMoments.Night(end: at(12, 7), asleepMinutes: 360)
        XCTAssertEqual(LivelyMoments.morning(latest: short, usualAsleep: usual, answer: nil, yesterdayAnswer: nil,
                                             now: at(12, 8), calendar: calendar)?.usualDelta, -60)
        // Counted in the whole minutes the sentence prints.
        XCTAssertEqual(LivelyMoments.morning(latest: .init(end: at(12, 7), asleepMinutes: 479.6), usualAsleep: 420.4,
                                             answer: nil, yesterdayAnswer: nil, now: at(12, 8),
                                             calendar: calendar)?.usualDelta, 60)
    }

    func testMorningCarriesTheAnswerAndYesterdaysThread() {
        let night = LivelyMoments.Night(end: at(12, 7), asleepMinutes: 420)
        let m = LivelyMoments.morning(latest: night, usualAsleep: nil, answer: 3, yesterdayAnswer: 1,
                                      now: at(12, 8), calendar: calendar)
        XCTAssertEqual(m?.answer, 3)
        XCTAssertEqual(m?.yesterdayAnswer, 1)
    }

    func testMorningCardDoesNotShowFrom1800() {
        let night = LivelyMoments.Night(end: at(12, 7), asleepMinutes: 420)
        XCTAssertNotNil(LivelyMoments.morning(latest: night, previousAsleep: [], answer: nil, yesterdayAnswer: nil,
                                              now: at(12, 17, 59), calendar: calendar))
        XCTAssertNil(LivelyMoments.morning(latest: night, previousAsleep: [], answer: nil, yesterdayAnswer: nil,
                                           now: at(12, 18, 0), calendar: calendar))
        XCTAssertNil(LivelyMoments.morning(latest: night, previousAsleep: [], answer: nil, yesterdayAnswer: nil,
                                           now: at(12, 20, 30), calendar: calendar))
    }

    func testDayPartFollowsClock() {
        XCTAssertEqual(LivelyMoments.dayPart(at: at(12, 0, 0), calendar: calendar), .morning)
        XCTAssertEqual(LivelyMoments.dayPart(at: at(12, 11, 59), calendar: calendar), .morning)
        XCTAssertEqual(LivelyMoments.dayPart(at: at(12, 12, 0), calendar: calendar), .afternoon)
        XCTAssertEqual(LivelyMoments.dayPart(at: at(12, 16, 59), calendar: calendar), .afternoon)
        XCTAssertEqual(LivelyMoments.dayPart(at: at(12, 17, 0), calendar: calendar), .evening)
        XCTAssertEqual(LivelyMoments.dayPart(at: at(12, 23, 59), calendar: calendar), .evening)
    }

    func testAnswersMapOntoTheFeltSleepScaleAndBack() {
        XCTAssertEqual((1...3).compactMap(LivelyMoments.scale(forAnswer:)), [2, 3, 4])
        XCTAssertNil(LivelyMoments.scale(forAnswer: 0))
        XCTAssertNil(LivelyMoments.scale(forAnswer: 4))
        XCTAssertEqual((1...5).map(LivelyMoments.answer(forScale:)), [1, 1, 2, 3, 3])
        for a in 1...3 { XCTAssertEqual(LivelyMoments.answer(forScale: LivelyMoments.scale(forAnswer: a)!), a) }
    }

    // MARK: Workout

    private func session(day: Int, hour: Int = 18, minutes: Double = 45, sport: String = "running",
                         strain: Double? = nil, km: Double? = nil, hr: Int? = nil) -> LivelyMoments.Session {
        let start = Int(at(day, hour).timeIntervalSince1970)
        return .init(start: start, end: start + Int(minutes * 60), sport: sport, strain: strain,
                     distanceM: km.map { $0 * 1_000 }, avgHr: hr)
    }

    func testTheFarthestRunIsHonoured() {
        let history = [session(day: 2, km: 5), session(day: 4, km: 6), session(day: 6, km: 7)]
        let w = LivelyMoments.workout(sessions: history + [session(day: 12, km: 10)], feel: { _ in nil },
                                      now: at(12, 20), calendar: calendar)
        XCTAssertEqual(w?.highlight, .farthest(previous: 3, km: 10))
        XCTAssertEqual(w?.sport, "running")
        XCTAssertEqual(w?.minutes, 45)
    }

    func testNothingSpecialMeansSilence() {
        let history = [session(day: 2, minutes: 60, km: 12), session(day: 4, minutes: 60, km: 12),
                       session(day: 6, minutes: 60, km: 12)]
        XCTAssertNil(LivelyMoments.workout(sessions: history + [session(day: 12, km: 6)], feel: { _ in nil },
                                           now: at(12, 20), calendar: calendar))
    }

    func testTooFewEarlierSessionsAreNoRecord() {
        let history = [session(day: 2, km: 5), session(day: 4, km: 6)]
        XCTAssertNil(LivelyMoments.workout(sessions: history + [session(day: 12, km: 10)], feel: { _ in nil },
                                           now: at(12, 20), calendar: calendar))
    }

    func testTheLongestOfItsKindCountsOnlyItsKind() {
        let rides = [session(day: 2, minutes: 120, sport: "cycling")]
        let runs = [session(day: 3, minutes: 30), session(day: 5, minutes: 35), session(day: 7, minutes: 40)]
        let w = LivelyMoments.workout(sessions: rides + runs + [session(day: 12, minutes: 50)], feel: { _ in nil },
                                      now: at(12, 20), calendar: calendar)
        XCTAssertEqual(w?.highlight, .longest(previous: 3))
    }

    func testTheHardestOfTheMonthAcrossKinds() {
        let mixed = (1...5).map { session(day: $0, minutes: 60, sport: $0 % 2 == 0 ? "cycling" : "rowing", strain: 10) }
        let w = LivelyMoments.workout(sessions: mixed + [session(day: 12, minutes: 30, sport: "boxing", strain: 14)],
                                      feel: { _ in nil }, now: at(12, 20), calendar: calendar)
        XCTAssertEqual(w?.highlight, .hardest(previous: 5))
    }

    func testACalmerHeartThanInSimilarSessions() {
        let similar = [session(day: 2, hr: 150), session(day: 5, minutes: 50, hr: 152), session(day: 8, minutes: 42, hr: 148),
                       session(day: 9, minutes: 90, hr: 120)]  // too long to be similar
        let w = LivelyMoments.workout(sessions: similar + [session(day: 12, minutes: 44, hr: 144)], feel: { _ in nil },
                                      now: at(12, 20), calendar: calendar)
        XCTAssertEqual(w?.highlight, .calmer(bpm: 6, similar: 3))
        // Two beats is within the noise.
        XCTAssertNil(LivelyMoments.workout(sessions: similar + [session(day: 12, minutes: 44, hr: 148)],
                                           feel: { _ in nil }, now: at(12, 20), calendar: calendar))
    }

    func testAThirdDayInARow() {
        let w = LivelyMoments.workout(sessions: [session(day: 10, sport: "yoga"), session(day: 11, sport: "rowing"),
                                                 session(day: 12, sport: "boxing")],
                                      feel: { _ in nil }, now: at(12, 20), calendar: calendar)
        XCTAssertEqual(w?.highlight, .daysInRow(3))
        XCTAssertNil(LivelyMoments.workout(sessions: [session(day: 9, sport: "yoga"), session(day: 11, sport: "rowing"),
                                                      session(day: 12, sport: "boxing")],
                                           feel: { _ in nil }, now: at(12, 20), calendar: calendar))
    }

    func testOnlyARecentLongEnoughSessionIsHonoured() {
        let days = [session(day: 10, sport: "yoga"), session(day: 11, sport: "rowing")]
        // Ended more than six hours ago.
        XCTAssertNil(LivelyMoments.workout(sessions: days + [session(day: 12, hour: 8, sport: "boxing")],
                                           feel: { _ in nil }, now: at(12, 20), calendar: calendar))
        // Five minutes is not a session worth a word.
        XCTAssertNil(LivelyMoments.workout(sessions: days + [session(day: 12, minutes: 5, sport: "boxing")],
                                           feel: { _ in nil }, now: at(12, 20), calendar: calendar))
        // Still running.
        XCTAssertNil(LivelyMoments.workout(sessions: days + [session(day: 12, hour: 19, minutes: 120, sport: "boxing")],
                                           feel: { _ in nil }, now: at(12, 20), calendar: calendar))
    }

    func testTheFeltAnswerIsCarried() {
        let latest = session(day: 12, sport: "boxing")
        let w = LivelyMoments.workout(sessions: [session(day: 10, sport: "yoga"), session(day: 11, sport: "rowing"), latest],
                                      feel: { $0 == latest.start ? 2 : nil }, now: at(12, 20), calendar: calendar)
        XCTAssertEqual(w?.feel, 2)
        XCTAssertEqual(LivelyMoments.feelCursor(latest.start), "moment.feel.\(latest.start)")
    }

    // MARK: Repeat guard

    func testSimilarityReadsWordsNotPunctuation() {
        typealias G = LivelyMoments.RepeatGuard
        XCTAssertEqual(G.similarity("Your longest run!", "your longest RUN"), 1)
        XCTAssertEqual(G.similarity("", ""), 1)
        XCTAssertEqual(G.similarity("a b", "c d"), 0)
        XCTAssertEqual(G.similarity("a b c d", "a b c e"), 0.6, accuracy: 1e-9)
    }

    func testTheSameThingIsNotSaidTwiceInThreeWeeks() {
        typealias G = LivelyMoments.RepeatGuard
        let log = [G.Shown(day: "2026-12-01", kind: "workoutMoment", text: "Your longest run in three months.")]
        let variants = ["Your longest run in three months.", "No run of yours in three months lasted this long."]
        XCTAssertEqual(G.choose(variants, kind: "workoutMoment", log: log, today: "2026-12-12"), variants[1])
        // Another kind may say it.
        XCTAssertEqual(G.choose(variants, kind: "morningTalk", log: log, today: "2026-12-12"), variants[0])
        // After the window it may be said again.
        XCTAssertEqual(G.choose(variants, kind: "workoutMoment", log: log, today: "2026-12-22"), variants[0])
        XCTAssertEqual(G.choose(variants, kind: "workoutMoment", log: log, today: "2026-12-21"), variants[1])
        // Every wording used: silence.
        let full = log + [G.Shown(day: "2026-12-05", kind: "workoutMoment", text: variants[1])]
        XCTAssertNil(G.choose(variants, kind: "workoutMoment", log: full, today: "2026-12-12"))
    }

    func testTodaysOwnWordingStaysForTheDay() {
        typealias G = LivelyMoments.RepeatGuard
        let variants = ["First wording here.", "Second wording there."]
        let log = [G.Shown(day: "2026-12-12", kind: "morningTalk", text: variants[1])]
        // Re-reading the feed the same day keeps what the card already said.
        XCTAssertEqual(G.choose(variants, kind: "morningTalk", log: log, today: "2026-12-12"), variants[1])
    }

    func testLoggingReplacesTodayAndDropsTheOld() {
        typealias G = LivelyMoments.RepeatGuard
        let log = [G.Shown(day: "2026-11-01", kind: "morningTalk", text: "old"),
                   G.Shown(day: "2026-12-12", kind: "morningTalk", text: "first"),
                   G.Shown(day: "2026-12-12", kind: "workoutMoment", text: "other")]
        let next = G.logging("second", kind: "morningTalk", into: log, today: "2026-12-12")
        XCTAssertEqual(next.map(\.text), ["other", "second"])
    }

    func testTheLogSurvivesAWriteAndRead() {
        typealias G = LivelyMoments.RepeatGuard
        let defaults = UserDefaults(suiteName: "lively-moments-test-\(UUID().uuidString)")!
        XCTAssertEqual(G.load(defaults), [])
        let log = [G.Shown(day: "2026-12-12", kind: "morningTalk", text: "Hello")]
        G.save(log, defaults)
        XCTAssertEqual(G.load(defaults), log)
    }

    // MARK: Store round trip

    func testAnswersAreStoredWhereTheyAreReadBack() async throws {
        let store = try await WhoopStore.inMemory()
        try await LivelyMoments.answerMorning(store: store, day: "2026-12-12", answer: 1)
        let first = await LivelyMoments.sleepAnswer(store: store, day: "2026-12-12", wakeDay: "2026-12-13")
        XCTAssertEqual(first, 1)
        try await LivelyMoments.answerMorning(store: store, day: "2026-12-12", answer: 3)
        let changed = await LivelyMoments.sleepAnswer(store: store, day: "2026-12-12", wakeDay: "2026-12-13")
        XCTAssertEqual(changed, 3)
        let other = await LivelyMoments.sleepAnswer(store: store, day: "2026-12-11", wakeDay: "2026-12-12")
        XCTAssertNil(other)
        // An answer outside the three is ignored.
        try await LivelyMoments.answerMorning(store: store, day: "2026-12-10", answer: 7)
        let ignored = await LivelyMoments.sleepAnswer(store: store, day: "2026-12-10", wakeDay: "2026-12-11")
        XCTAssertNil(ignored)

        try await LivelyMoments.answerWorkout(store: store, start: 1_000, feel: 3)
        let feel = try await store.cursor(LivelyMoments.feelCursor(1_000))
        XCTAssertEqual(feel, 3)
        try await LivelyMoments.answerWorkout(store: store, start: 2_000, feel: 9)
        let none = try await store.cursor(LivelyMoments.feelCursor(2_000))
        XCTAssertNil(none)
    }

    /// The morning sheet, Today's card and the journal page keep one answer for one night.
    func testTheMorningSheetAndTheCardShareOneAnswer() async throws {
        let store = try await WhoopStore.inMemory()
        try await SleepRating.save(store: store, wakeDay: "2026-12-13", answer: 1)
        let card = await LivelyMoments.sleepAnswer(store: store, day: "2026-12-12", wakeDay: "2026-12-13")
        XCTAssertEqual(card, 1)
        let journal = try await store.journalEvents(from: "2026-12-12", to: "2026-12-13", behaviourId: LivelyMoments.sleepScale)
        XCTAssertEqual(journal.map(\.day), ["2026-12-12"])

        try await LivelyMoments.answerMorning(store: store, day: "2026-12-12", answer: 3)
        let sheet = await SleepRating.stored(store: store, wakeDay: "2026-12-13")
        XCTAssertEqual(sheet, 3)

        // Taken back, the older rating of the same night does not stand in for it.
        try await store.upsertJournal([JournalEntry(day: "2026-12-13", question: "How did you sleep?", answeredYes: true,
                                                    notes: nil, numericValue: 2)], deviceId: "noop-journal")
        try await SleepRating.save(store: store, wakeDay: "2026-12-13", answer: nil)
        let gone = await SleepRating.stored(store: store, wakeDay: "2026-12-13")
        XCTAssertNil(gone)
    }

    func testTheOlderMorningRatingCountsAsAnAnswer() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertJournal([JournalEntry(day: "2026-12-12", question: "How did you sleep?", answeredYes: true,
                                                    notes: nil, numericValue: 2)], deviceId: "noop-journal")
        // The older rating sits on the wake day; the felt scale on the evening before it.
        let answer = await LivelyMoments.sleepAnswer(store: store, day: "2026-12-11", wakeDay: "2026-12-12")
        XCTAssertEqual(answer, 2)
        let answered = await LivelyMoments.isSleepAnswered(store: store, day: "2026-12-11", wakeDay: "2026-12-12")
        XCTAssertTrue(answered)
    }

    func testForgeLastNightCustomEventCountsAsSleepAnswered() async throws {
        let store = try await WhoopStore.inMemory()
        let notYet = await LivelyMoments.isSleepAnswered(store: store, day: "2026-12-11", wakeDay: "2026-12-12")
        XCTAssertFalse(notYet)
        try await JournalBook.answer(store: store, day: "2026-12-12", named: "How did you sleep?", answer: true, amount: 3)
        let answer = await LivelyMoments.sleepAnswer(store: store, day: "2026-12-11", wakeDay: "2026-12-12")
        XCTAssertEqual(answer, 3)
        let answered = await LivelyMoments.isSleepAnswered(store: store, day: "2026-12-11", wakeDay: "2026-12-12")
        XCTAssertTrue(answered)
    }

    // Plan "lebendig" 2026-12-17: the morning answers add up to a comparison of the wearer's own nights.
    func testFeltSleepComparesPoorAndRestedNightsOnlyOnceEachSideHasEnough() {
        var answers: [String: Int] = [:]
        var asleep: [String: Double] = [:]
        for i in 0..<4 {
            let poor = String(format: "2026-11-%02d", 1 + i), rested = String(format: "2026-11-%02d", 11 + i)
            answers[poor] = 1; answers[rested] = 5
            asleep[ConversationLedger.day(poor, minus: -1)] = 360
            asleep[ConversationLedger.day(rested, minus: -1)] = 450
        }
        var felt = LivelyMoments.feltSleep(answers: answers, asleepByWakeDay: asleep)
        XCTAssertEqual(felt.missing, 2)
        XCTAssertNil(felt.poorMinutes, "four nights a side are not enough")
        answers["2026-11-05"] = 2; asleep["2026-11-06"] = 380
        answers["2026-11-15"] = 4; asleep["2026-11-16"] = 470
        answers["2026-11-20"] = 3; asleep["2026-11-21"] = 600
        felt = LivelyMoments.feltSleep(answers: answers, asleepByWakeDay: asleep)
        XCTAssertEqual(felt.missing, 0)
        XCTAssertEqual(felt.poorMinutes, 364)
        XCTAssertEqual(felt.restedMinutes, 454)
        XCTAssertEqual(felt.answered, 11, "an okay night counts as answered but on neither side")
        // A night without a measured sleep does not count.
        XCTAssertEqual(LivelyMoments.feltSleep(answers: ["2026-12-01": 1], asleepByWakeDay: [:]).poorNights, 0)
    }

    // The greeting and the Sleep page name one duration for one night, even when the wake day's row holds another.
    func testTheMorningCountsTheNightsOwnBlocksNotTheDaysRow() async throws {
        let bed = Int(at(11, 23).timeIntervalSince1970), wake = Int(at(12, 7).timeIntervalSince1970)
        func minutes(stages: String?) async throws -> Int? {
            let store = try await WhoopStore.inMemory()
            try await store.upsertDevice(id: "strap", mac: nil, name: nil)
            _ = try await store.upsertDailyMetrics([
                DailyMetric(day: "2026-12-12", totalSleepMin: 435, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                            disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: nil,
                            exerciseCount: nil)], deviceId: "strap")
            try await store.upsertSleepSessions([
                CachedSleepSession(startTs: bed, endTs: wake, efficiency: nil, restingHr: nil, avgHrv: nil,
                                   stagesJSON: stages)], deviceId: "strap")
            let reader = StoreReader(store: store, activeDeviceId: "strap", registeredWhoopIds: ["strap"])
            return await LivelyMoments.read(reader: reader, now: at(12, 9), calendar: calendar).morning?.asleepMinutes
        }
        let shown = try await minutes(stages: #"[{"stage":"light","start":\#(bed),"end":\#(bed + 465 * 60)}]"#)
        XCTAssertEqual(shown, 465)
        let rowOnly = try await minutes(stages: nil)
        XCTAssertEqual(rowOnly, 435, "without stages the row is all there is")
    }
}
