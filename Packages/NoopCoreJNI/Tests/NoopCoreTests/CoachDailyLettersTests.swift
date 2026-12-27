import XCTest
@testable import NoopCore

/// Pins the coach's morning and evening letters (`CoachDailyLetters`, 2026-12-12): when each is due, how the reply's
/// journal question is read, and how a letter and its answer sit in the message list both phones share.
final class CoachDailyLettersTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: hour, minute: minute))!
    }

    func testTheMorningLetterWaitsForTheScoredNightAndItsEarliestTime() {
        XCTAssertFalse(CoachDailyLetters.morningDue(now: at(5, 59), earliestMinutes: 360, nightScored: true,
                                                    lastDay: nil, today: "2026-12-12", calendar: cal))
        XCTAssertFalse(CoachDailyLetters.morningDue(now: at(7), earliestMinutes: 360, nightScored: false,
                                                    lastDay: nil, today: "2026-12-12", calendar: cal))
        XCTAssertTrue(CoachDailyLetters.morningDue(now: at(6), earliestMinutes: 360, nightScored: true,
                                                   lastDay: "2026-12-11", today: "2026-12-12", calendar: cal))
        // Never once the evening letter's time has come: a morning left unwritten all day is passed over.
        XCTAssertFalse(CoachDailyLetters.morningDue(now: at(21), earliestMinutes: 360, nightScored: true,
                                                    lastDay: nil, today: "2026-12-12", eveningStart: at(20, 30),
                                                    calendar: cal))
        XCTAssertTrue(CoachDailyLetters.morningDue(now: at(12), earliestMinutes: 360, nightScored: true,
                                                   lastDay: nil, today: "2026-12-12", eveningStart: at(20, 30),
                                                   calendar: cal))
        // Once a day.
        XCTAssertFalse(CoachDailyLetters.morningDue(now: at(9), earliestMinutes: 360, nightScored: true,
                                                    lastDay: "2026-12-12", today: "2026-12-12", calendar: cal))
    }

    func testTheEveningLetterComesFromItsStartOutsideQuietHoursOnceADay() {
        let start = at(21, 30)
        XCTAssertFalse(CoachDailyLetters.eveningDue(now: at(21), start: start, lastDay: nil, today: "d", quiet: false))
        XCTAssertTrue(CoachDailyLetters.eveningDue(now: at(21, 30), start: start, lastDay: nil, today: "d", quiet: false))
        XCTAssertFalse(CoachDailyLetters.eveningDue(now: at(22), start: start, lastDay: nil, today: "d", quiet: true))
        XCTAssertFalse(CoachDailyLetters.eveningDue(now: at(22), start: start, lastDay: "d", today: "d", quiet: false))
        // A start inside the quiet hours (a late bedtime) moves to half an hour before they begin; an earlier one stays.
        XCTAssertEqual(CoachDailyLetters.eveningStart(at(22, 30), quietStartMinutes: 22 * 60, day: at(12), calendar: cal),
                       at(21, 30))
        XCTAssertEqual(CoachDailyLetters.eveningStart(at(20), quietStartMinutes: 22 * 60, day: at(12), calendar: cal),
                       at(20))
        XCTAssertEqual(CoachDailyLetters.eveningStart(at(22, 30), quietStartMinutes: 60, day: at(12), calendar: cal),
                       at(22, 30))
    }

    func testTheQuestionLineIsTakenOffTheLetterAndOnlyAnOfferedIdCounts() {
        let reply = "You slept well.\n\nKeep the walk short.\nQUESTION: alcohol"
        let read = CoachDailyLetters.parse(reply, questionIds: ["Alcohol", "caffeine"])
        XCTAssertEqual(read.questionId, "Alcohol")
        XCTAssertFalse(read.text.contains("QUESTION"))
        XCTAssertTrue(read.text.hasSuffix("Keep the walk short."))
        let invented = CoachDailyLetters.parse("Fine day.\nQUESTION: sauna", questionIds: ["alcohol"])
        XCTAssertNil(invented.questionId)
        XCTAssertEqual(invented.text, "Fine day.")
    }

    func testTheHeadlineIsTheFirstSentence() {
        XCTAssertEqual(CoachDailyLetters.headline("\nA calm night. Then more.\nSecond line"), "A calm night.")
        XCTAssertEqual(CoachDailyLetters.headline("No stop here"), "No stop here")
        XCTAssertEqual(CoachDailyLetters.headline("Your effort was 12.4, well above usual. Sleep well."),
                       "Your effort was 12.4, well above usual.")
    }

    func testALetterAndItsAnswerStayInTheSharedList() {
        var inbox = AppMessageInbox()
        let question = LetterQuestion(id: "alcohol", text: "Alcohol", day: "2026-12-12", answer: nil)
        let draft = CoachDailyLetters.Draft(kind: .evening, id: CoachDailyLetters.messageID(.evening, day: "2026-12-12"),
                                            day: "2026-12-12", title: "Good evening", headline: "A good day.",
                                            text: "A good day.\n\nBed by 22:30.", question: question)
        XCTAssertTrue(inbox.postDailyLetter(draft, now: 1_765_560_000))
        XCTAssertFalse(inbox.postDailyLetter(draft, now: 1_765_560_060))
        XCTAssertEqual(inbox.messages.count, 1)
        XCTAssertEqual(inbox.messages[0].kind, .eveningLetter)
        XCTAssertEqual(inbox.recentDailyLetters(), ["A good day.\n\nBed by 22:30."])
        let answered = inbox.answerQuestion(draft.id, answer: false)
        XCTAssertEqual(answered?.id, "alcohol")
        XCTAssertEqual(answered?.answer, false)
        // The answer survives the round trip Android makes through the stored list.
        var again = AppMessageInbox.decode(inbox.encoded())
        XCTAssertEqual(again.messages.first?.question?.answer, false)
        XCTAssertNil(again.answerQuestion("missing", answer: true))
    }

    func testTheBriefingAsksForTheChosenLengthFiguresAndToolsWhenThereAreAny() {
        let short = CoachDailyLetters.rules(.morning, hasQuestions: false, length: .short, toolsActive: false)
        let long = CoachDailyLetters.rules(.evening, hasQuestions: true, length: .long, toolsActive: true)
        XCTAssertTrue(short.contains("about 120 words"))
        XCTAssertFalse(short.contains("tools"))
        XCTAssertTrue(long.contains("about 450 words"))
        XCTAssertTrue(long.contains("with your tools"))
        XCTAssertTrue(long.contains(CoachDailyLetters.questionMarker))
        XCTAssertFalse(short.contains("Do not read the figures out"))
        XCTAssertEqual(CoachDailyLetters.length(defaults: UserDefaults(suiteName: "letters-length-test")!), .normal)
    }

    func testTheHeadlineSkipsAShortGreeting() {
        XCTAssertEqual(CoachDailyLetters.headline("Morning. I have been through your night and I like it.\nMore."),
                       "I have been through your night and I like it.")
        XCTAssertEqual(CoachDailyLetters.headline("A calm long night behind you. Then more."), "A calm long night behind you.")
        XCTAssertEqual(CoachDailyLetters.headline("Morning."), "Morning.")
    }

    func testAFailedLetterStaysDueForAFewTries() {
        let defaults = UserDefaults(suiteName: "CoachDailyLettersTests.retry")!
        defaults.removePersistentDomain(forName: "CoachDailyLettersTests.retry")
        let kind = CoachDailyLetters.Kind.morning
        for attempt in 1...CoachDailyLetters.maxAttempts {
            defaults.set("2026-12-13", forKey: kind.lastDayKey)
            CoachDailyLetters.reopenAfterFailure(kind, day: "2026-12-13", defaults: defaults)
            XCTAssertEqual(defaults.string(forKey: kind.lastDayKey) == nil, attempt < CoachDailyLetters.maxAttempts)
        }
        // The next day starts counting again.
        defaults.set("2026-12-14", forKey: kind.lastDayKey)
        CoachDailyLetters.reopenAfterFailure(kind, day: "2026-12-14", defaults: defaults)
        XCTAssertNil(defaults.string(forKey: kind.lastDayKey))
    }

    @MainActor func testTheUnattendedLetterGetsNoToolThatChangesAnything() {
        for tool in [CoachTool.forgetFact, .rememberFact, .updateFact, .reviseTrainingPlan, .importTrainingPlan,
                     .proposeTrainingPlan, .logWeight] {
            XCTAssertFalse(AICoachEngine.isReadOnlyTool(tool), "\(tool.rawValue)")
        }
        XCTAssertTrue(AICoachEngine.isReadOnlyTool(.tonightSleep))
    }

    func testMorningRewriteIsDueOnceBeforeNoonWhenNightGrew() {
        let today = "2026-12-12"
        // Not written yet today.
        XCTAssertFalse(CoachDailyLetters.morningRewriteDue(now: at(9), lastDay: nil, rewrittenDay: nil, today: today,
                                                           previousSleepMin: 300, currentSleepMin: 360, calendar: cal))
        // Night grew less than 45 min.
        XCTAssertFalse(CoachDailyLetters.morningRewriteDue(now: at(9), lastDay: today, rewrittenDay: nil, today: today,
                                                           previousSleepMin: 300, currentSleepMin: 344, calendar: cal))
        // Due at 11:59 when night grew by 45 min.
        XCTAssertTrue(CoachDailyLetters.morningRewriteDue(now: at(11, 59), lastDay: today, rewrittenDay: nil, today: today,
                                                          previousSleepMin: 300, currentSleepMin: 345, calendar: cal))
        // Never from 12:00 onward.
        XCTAssertFalse(CoachDailyLetters.morningRewriteDue(now: at(12, 0), lastDay: today, rewrittenDay: nil, today: today,
                                                           previousSleepMin: 300, currentSleepMin: 360, calendar: cal))
        // Only once per day.
        XCTAssertFalse(CoachDailyLetters.morningRewriteDue(now: at(10), lastDay: today, rewrittenDay: today, today: today,
                                                           previousSleepMin: 300, currentSleepMin: 360, calendar: cal))
        // Previous or current sleep missing.
        XCTAssertFalse(CoachDailyLetters.morningRewriteDue(now: at(9), lastDay: today, rewrittenDay: nil, today: today,
                                                           previousSleepMin: nil, currentSleepMin: 360, calendar: cal))
        // Stored day:minutes round trip.
        let defaults = UserDefaults(suiteName: "CoachDailyLettersTests.sleptMin")!
        defaults.removePersistentDomain(forName: "CoachDailyLettersTests.sleptMin")
        CoachDailyLetters.storeMorningSleptMinutes(315.5, day: today, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: CoachDailyLetters.morningSleptMinutesKey), "\(today):315.5")
        XCTAssertEqual(CoachDailyLetters.storedMorningSleptMinutes(day: today, defaults: defaults), 315.5)
        XCTAssertNil(CoachDailyLetters.storedMorningSleptMinutes(day: "2026-12-13", defaults: defaults))
    }
}
