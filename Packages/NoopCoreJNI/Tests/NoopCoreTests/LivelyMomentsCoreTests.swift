import XCTest
import StrandAnalytics
import StrandCore
@testable import WhoopStore
@testable import NoopCore

/// The lively moments as both phones show them (memory coach plan, package 7): the words of the morning talk and of an
/// honoured workout, two wordings each so the repeat guard has somewhere to go, the answered row, the rows the shared
/// feed builds from a store, and the answer stored through the core op.
final class LivelyMomentsCoreTests: XCTestCase {
    private func morning(delta: Int? = nil, answer: Int? = nil, yesterday: Int? = nil) -> LivelyMoments.Morning {
        // Woken at 08:00 local: a fixed UTC time was no morning in some zones, and the unwrap below ended the test run.
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_765_526_400)).addingTimeInterval(8 * 3_600)
        let night = LivelyMoments.Night(end: end, asleepMinutes: 432)
        let usual = delta.map { 432.0 - Double($0) }
        return LivelyMoments.morning(latest: night, usualAsleep: usual, answer: answer, yesterdayAnswer: yesterday,
                                     now: night.end.addingTimeInterval(3_600), calendar: calendar)!
    }

    func testTheMorningSaysTheNightAndAsks() {
        let plain = LivelyMomentsText.morningHeadlines(morning())
        XCTAssertEqual(plain, ["You slept 7 h 12 min last night.", "Last night brought 7 h 12 min of sleep."])
        XCTAssertEqual(LivelyMomentsText.morningHeadlines(morning(delta: 45))[0], "You slept 7 h 12 min, 45 min longer than usual.")
        XCTAssertEqual(LivelyMomentsText.morningHeadlines(morning(delta: -90))[1],
                       "Last night: 7 h 12 min of sleep, 1 h 30 min under your usual.")
        let m = LivelyMomentsText.message(morning(), headline: plain[0])
        XCTAssertEqual(m.kind, .morningTalk)
        XCTAssertEqual(m.detail, "How did you sleep?")
        XCTAssertEqual(m.answers.map(\.title), ["Poorly", "Okay", "Rested"])
        XCTAssertEqual(m.answers.map(\.value), [1, 2, 3])
        XCTAssertNil(m.answered)
        XCTAssertEqual(m.answerKey, morning().day)
    }

    func testTheMorningCarriesYesterdaysThreadAndThenSaysWhatHappens() {
        XCTAssertEqual(LivelyMomentsText.morningDetail(morning(yesterday: 1)),
                       "Yesterday you said you slept poorly. How was this night?")
        XCTAssertEqual(LivelyMomentsText.morningDetail(morning(yesterday: 3)), "Yesterday you woke up rested. And this night?")
        XCTAssertEqual(LivelyMomentsText.morningDetail(morning(yesterday: 2)), "How did you sleep?")
        XCTAssertTrue(LivelyMomentsText.morningDetail(morning(answer: 2)).hasPrefix("Noted in your journal."))
    }

    func testEveryHighlightHasTwoDifferentWordings() {
        let highlights: [LivelyMoments.Highlight] = [.farthest(previous: 4, km: 12.34), .longest(previous: 5),
                                                     .hardest(previous: 9), .calmer(bpm: 6, similar: 3), .daysInRow(4)]
        for h in highlights {
            let w = LivelyMoments.Workout(start: 1, sport: "cycling", minutes: 75, highlight: h, feel: nil)
            let texts = LivelyMomentsText.workoutHeadlines(w)
            XCTAssertEqual(texts.count, 2, "\(h)")
            XCTAssertLessThan(LivelyMoments.RepeatGuard.similarity(texts[0], texts[1]), LivelyMoments.RepeatGuard.sameness,
                              "\(h): \(texts)")
            XCTAssertTrue(texts.allSatisfy { $0.contains("Cycling") }, "\(texts)")
        }
        let far = LivelyMoments.Workout(start: 1, sport: "cycling", minutes: 75, highlight: .farthest(previous: 4, km: 12.34),
                                        feel: nil)
        // The distance in the wearer's own number format.
        let distance = 12.34.formatted(.number.precision(.fractionLength(1)))
        XCTAssertEqual(LivelyMomentsText.workoutHeadlines(far)[0], "Cycling: your farthest in three months, \(distance) km.")
    }

    /// One question after a workout (owner 2026-12-17): the card asks the session rating 1 to 10, the value the
    /// rating reminder and Training Load use; with rating switched off it only says what was special.
    func testTheWorkoutAsksForTheSessionRatingAndThenKeepsIt() {
        let calmer = LivelyMoments.Workout(start: 42, sport: "running", minutes: 40, highlight: .calmer(bpm: 6, similar: 3),
                                           feel: nil)
        let m = LivelyMomentsText.message(calmer, headline: "x")
        XCTAssertEqual(m.kind, .workoutMoment)
        XCTAssertEqual(m.tone, .positive)
        XCTAssertEqual(m.answerKey, "42:running")
        XCTAssertEqual(m.answers.map(\.value), Array(1...10))
        XCTAssertTrue(m.detail.contains("6 beats a minute"), m.detail)
        XCTAssertTrue(m.detail.hasSuffix("10 is all you had."), m.detail)
        let rated = LivelyMomentsText.message(calmer, headline: "x", rated: 7)
        XCTAssertEqual(rated.answered, 7)
        XCTAssertEqual(rated.detail, "Noted. It counts toward your training load.")
        let silent = LivelyMomentsText.message(calmer, headline: "x", asks: false)
        XCTAssertTrue(silent.answers.isEmpty)
        XCTAssertFalse(silent.detail.contains("How hard"), silent.detail)
        XCTAssertEqual(LivelyMomentsText.ledgerID(kind: .workoutMoment, key: "42:running"), "workoutMoment.42")
    }

    func testAnsweringMarksTheRowAndSaysWhatHappens() {
        let m = LivelyMomentsText.message(morning(), headline: "Hello")
        let answered = LivelyMomentsText.answering(m, value: 3)
        XCTAssertEqual(answered.answered, 3)
        XCTAssertEqual(answered.headline, "Hello")
        XCTAssertEqual(answered.answers, m.answers)
        XCTAssertTrue(answered.detail.hasPrefix("Noted in your journal."))
        // A row that asks nothing keeps its words.
        let other = MomentumMessage(kind: .streak, tone: .positive, headline: "h", detail: "d")
        XCTAssertEqual(LivelyMomentsText.answering(other, value: 1).detail, "d")
    }

    func testTheFeedHonoursARecordWorkoutOnceAndStoresTheAnswer() async throws {
        let store = try await WhoopStore.inMemory()
        let now = Date()
        let nowTs = Int(now.timeIntervalSince1970)
        func ride(daysAgo: Int, km: Double) -> WorkoutRow {
            let end = nowTs - daysAgo * 86_400 - 3_600
            return WorkoutRow(startTs: end - 3_600, endTs: end, sport: "cycling", source: WorkoutSource.appleHealthSource,
                              durationS: 3_600, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                              distanceM: km * 1_000, zonesJSON: nil, notes: nil, steps: nil)
        }
        _ = try await store.upsertWorkouts([ride(daysAgo: 9, km: 20), ride(daysAgo: 6, km: 22), ride(daysAgo: 3, km: 21),
                                            ride(daysAgo: 0, km: 30)], deviceId: WorkoutSource.appleHealthSource)
        let reader = StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
        let defaults = UserDefaults(suiteName: "lively-core-\(UUID().uuidString)")!
        let rows = await LivelyMomentsText.messages(reader: reader, now: now, defaults: defaults)
        let workout = try XCTUnwrap(rows.first { $0.kind == .workoutMoment })
        XCTAssertTrue(workout.headline.contains("\(30.0.formatted(.number.precision(.fractionLength(1)))) km"), workout.headline)
        XCTAssertNil(rows.first { $0.kind == .morningTalk }, "no night stored, no morning talk")
        // Read again the same day: the same words, not the second wording.
        let again = await LivelyMomentsText.messages(reader: reader, now: now, defaults: defaults)
        XCTAssertEqual(again.first { $0.kind == .workoutMoment }?.headline, workout.headline)

        let key = try XCTUnwrap(workout.answerKey)
        await CoreMomentum.answer(store: store, kind: "workoutMoment", key: key, value: 3)
        let after = await LivelyMomentsText.messages(reader: reader, now: now, defaults: defaults)
        XCTAssertEqual(after.first { $0.kind == .workoutMoment }?.answered, 3)
        // An unknown kind is ignored.
        await CoreMomentum.answer(store: store, kind: "nonsense", key: key, value: 1)
    }

    func testOneMomentKeepsItsWordsAcrossMidnight() {
        // Review 2026-12-12: a 22:00 workout read again after midnight switched to its second wording and then
        // blocked both for three weeks.
        let variants = ["A", "B"]
        let log = LivelyMoments.RepeatGuard.logging("A", kind: "workoutMoment", moment: "session:1", into: [],
                                                    today: "2026-12-11")
        XCTAssertEqual(LivelyMoments.RepeatGuard.choose(variants, kind: "workoutMoment", moment: "session:1", log: log,
                                                        today: "2026-12-12"), "A")
        XCTAssertEqual(LivelyMoments.RepeatGuard.choose(variants, kind: "workoutMoment", moment: "session:2", log: log,
                                                        today: "2026-12-12"), "B", "another session finds A said")
    }

    func testAFarthestSessionSpeaksInTheWearersUnit() {
        let w = LivelyMoments.Workout(start: 1, sport: "running", minutes: 60, highlight: .farthest(previous: 3, km: 10),
                                      feel: nil)
        XCTAssertTrue(LivelyMomentsText.workoutHeadlines(w, distance: .imperial)[0].contains("mi"))
        XCTAssertFalse(LivelyMomentsText.workoutHeadlines(w, distance: .imperial)[0].contains("km"))
    }

    func testTheSameRecordIsNotRepeatedTheNextWeekInTheSameWords() async throws {
        let store = try await WhoopStore.inMemory()
        let now = Date()
        let defaults = UserDefaults(suiteName: "lively-core-\(UUID().uuidString)")!
        let today = StoreReader.localDayKey(now)
        let w = LivelyMoments.Workout(start: 1, sport: "cycling", minutes: 60, highlight: .farthest(previous: 3, km: 30),
                                      feel: nil)
        let first = LivelyMomentsText.workoutHeadlines(w)[0]
        LivelyMoments.RepeatGuard.save([.init(day: StoreReader.localDayKey(now.addingTimeInterval(-7 * 86_400)),
                                              kind: "workoutMoment", text: first)], defaults)
        XCTAssertEqual(LivelyMoments.RepeatGuard.choose(LivelyMomentsText.workoutHeadlines(w), kind: "workoutMoment",
                                                        log: LivelyMoments.RepeatGuard.load(defaults), today: today),
                       LivelyMomentsText.workoutHeadlines(w)[1])
        _ = store
    }

    // Plan "lebendig" 2026-12-17: "Noted" says what the answer leads to.
    func testTheAnswerSaysHowFarTheComparisonIsAndThenTheComparison() {
        let waiting = LivelyMoments.FeltSleep(answered: 3, poorNights: 1, restedNights: 2, poorMinutes: nil, restedMinutes: nil)
        XCTAssertTrue(LivelyMomentsText.feltLine(waiting).contains("5 poor and 5 rested mornings"))
        let shorter = LivelyMoments.FeltSleep(answered: 12, poorNights: 5, restedNights: 6, poorMinutes: 380, restedMinutes: 450)
        XCTAssertTrue(LivelyMomentsText.feltLine(shorter).contains("shorter"))
        let same = LivelyMoments.FeltSleep(answered: 12, poorNights: 5, restedNights: 6, poorMinutes: 440, restedMinutes: 450)
        XCTAssertTrue(LivelyMomentsText.feltLine(same).contains("about equally long"))
    }

    func testTheMorningTalkCarriesTheLetterUntilAnsweredThenYesterdaysJournal() {
        XCTAssertEqual(LivelyMomentsText.morningAction(answered: false, letter: true, journalOpen: true)?.destination,
                       .morningLetter)
        XCTAssertEqual(LivelyMomentsText.morningAction(answered: true, letter: true, journalOpen: true)?.destination,
                       .journalYesterday)
        XCTAssertEqual(LivelyMomentsText.morningAction(answered: true, letter: true, journalOpen: false)?.destination,
                       .morningLetter)
        XCTAssertNil(LivelyMomentsText.morningAction(answered: false, letter: false, journalOpen: false))
    }

    func testTodaysMorningLetterIsFoundInTheList() {
        var inbox = AppMessageInbox()
        _ = inbox.upsert(kind: .morningLetter, id: "morning-letter:2026-12-16", title: "t", body: "b", now: 1)
        _ = inbox.upsert(kind: .morningLetter, id: "morning-letter:2026-12-17", title: "t", body: "b", now: 2)
        XCTAssertEqual(LivelyMomentsText.morningLetterID(in: inbox, today: "2026-12-17"), "morning-letter:2026-12-17")
        XCTAssertNil(LivelyMomentsText.morningLetterID(in: inbox, today: "2026-12-18"))
    }

    /// The letter is keyed by its 04:00 day, so at 01:30 the morning talk still offers the evening's day letter, and
    /// a dismissed letter is offered neither by the talk nor by the action that opens it (review 2026-12-18).
    func testMorningLetterLookupUsesTheLogicalDayAndSkipsADismissedLetter() {
        var inbox = AppMessageInbox()
        _ = inbox.upsert(kind: .morningLetter, id: "morning-letter:2026-12-17", title: "t", body: "b", now: 1)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let night = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 1, minute: 30))!
        XCTAssertEqual(LivelyMomentsText.morningLetterID(in: inbox, now: night), "morning-letter:2026-12-17")
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 4, minute: 30))!
        XCTAssertNil(LivelyMomentsText.morningLetterID(in: inbox, now: morning))
        inbox.dismiss("morning-letter:2026-12-17", now: 2)
        XCTAssertNil(LivelyMomentsText.morningLetterID(in: inbox, now: night))
    }
}
