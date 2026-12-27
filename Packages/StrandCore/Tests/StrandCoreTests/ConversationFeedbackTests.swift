import XCTest
import WhoopStore
@testable import StrandCore

/// The wearer's verdicts on the coach (decision 6, 2026-12-17), where yesterday's answers acted, and the coach's
/// check before it writes a weigh-in far from the trend.
final class ConversationFeedbackTests: XCTestCase {
    typealias F = ConversationFeedback
    let today = "2026-12-17"

    func verdict(_ subject: String, _ v: F.Verdict, topic: String = "coach.training", day: String = "2026-12-16",
                 at: Int = 100) -> ConversationEntryRow {
        F.row(subject: subject, topic: topic, verdict: v, day: day, now: at)
    }

    // MARK: - Less of this

    func testLessOfThisNeedsMoreNotHelpfulThanHelpful() {
        let rows = [verdict("a", .notHelpful), verdict("b", .notHelpful), verdict("c", .helpful),
                    verdict("d", .notHelpful, topic: "coach.sleep"), verdict("e", .helpful, topic: "coach.sleep"),
                    verdict("f", .helpful, topic: "coach.food")]
        XCTAssertEqual(F.lessOfThis(rows), [F.LessOfThis(topic: "coach.training", notHelpful: 2, helpful: 1,
                                                         lastDay: "2026-12-16")])
    }

    func testATakeBackCountsOnlyVerdictsAfterIt() {
        let rows = [verdict("a", .notHelpful, at: 100), verdict("b", .notHelpful, at: 200)]
        XCTAssertEqual(F.lessOfThis(rows, takenBack: ["coach.training": 200]), [])
        let newer = rows + [verdict("c", .notHelpful, day: today, at: 300)]
        XCTAssertEqual(F.lessOfThis(newer, takenBack: ["coach.training": 200]).map(\.notHelpful), [1])
    }

    func testMisfitsAreNewestFirstAndATakeBackHidesOne() {
        let rows = [verdict(F.letterSubject("m1"), .doesNotFit, topic: "letter.morning-letter", at: 100),
                    verdict(F.letterSubject("m2"), .doesNotFit, topic: "letter.morning-letter", at: 200),
                    verdict("x", .notHelpful)]
        XCTAssertEqual(F.misfits(rows).map(\.subject), ["letter.m2", "letter.m1"])
        XCTAssertEqual(F.misfits(rows, takenBack: [F.misfitLineId("letter.m2")]).map(\.subject), ["letter.m1"])
        // A misfit is never a "less of this".
        XCTAssertEqual(F.lessOfThis(rows).map(\.topic), ["coach.training"])
    }

    func testVerdictsTakeNoMomentAndSpendNoBudget() {
        typealias L = ConversationLedger
        // Five verdicts today would fill the companion budget and own the morning if the ledger counted them.
        let rows = (0..<5).map { verdict("v\($0)", .notHelpful, topic: "morningTalk", day: today, at: $0) }
        let morning = L.Candidate(id: "morningTalk.\(today)", kind: "morningTalk", topic: "morningTalk",
                                  moment: .morning, channel: .card)
        XCTAssertEqual(L.admit(morning, entries: rows, preferences: L.Preferences(), today: today, now: 10), .speak)
    }

    func testTheBookKeepsReplacesAndTakesBackAVerdict() async throws {
        let store = try await WhoopStore.inMemory()
        let book = ConversationLedger.Book(store: store)
        await book.rate(subject: "m1", topic: "coach.sleep", verdict: .notHelpful, today: today, now: 10)
        await book.rate(subject: "m2", topic: "coach.sleep", verdict: .notHelpful, today: today, now: 11)
        var less = await book.lessOfThis(today: today)
        XCTAssertEqual(less.map(\.notHelpful), [2])
        await book.rate(subject: "m2", topic: "coach.sleep", verdict: .helpful, today: today, now: 12)
        let replaced = await book.verdict(subject: "m2")
        XCTAssertEqual(replaced, .helpful)
        less = await book.lessOfThis(today: today)
        XCTAssertEqual(less, [])
        await book.rate(subject: "m2", topic: "coach.sleep", verdict: nil, today: today)
        let gone = await book.verdict(subject: "m2")
        XCTAssertNil(gone)
        less = await book.lessOfThis(today: today)
        XCTAssertEqual(less.map(\.topic), ["coach.sleep"])
        // Taking the line back on the learned page silences what came before it.
        try await LearnedAboutYou.setMark(.forgotten, id: F.lessLineId("coach.sleep"), store: store, now: 20)
        less = await book.lessOfThis(today: today)
        XCTAssertEqual(less, [])
        await book.rate(subject: "m3", topic: "coach.sleep", verdict: .notHelpful, today: today, now: 30)
        less = await book.lessOfThis(today: today)
        XCTAssertEqual(less.map(\.notHelpful), [1])
    }

    // MARK: - Learned page

    func testVerdictsBecomeLinesThatCanOnlyBeTakenBack() {
        let less = F.LessOfThis(topic: "coach.food", notHelpful: 3, helpful: 0, lastDay: today)
        let misfit = F.Misfit(subject: "letter.m1", topic: "letter.morning-letter", day: today, at: 5)
        let items = LearnedAboutYou.items(LearnedAboutYou.Inputs(lessOfThis: [less], misfits: [misfit], today: today))
        XCTAssertEqual(items.map(\.id), ["feedback.less.coach.food", "feedback.misfit.letter.m1"])
        XCTAssertEqual(items.map(\.actions), [[.undo], [.undo]])
        // A "less of this" stays listed under its take-back mark when a newer verdict brought it back.
        let marks: [String: LearnedAboutYou.Mark] = ["feedback.less.coach.food": .forgotten,
                                                     "feedback.misfit.letter.m1": .forgotten]
        XCTAssertEqual(LearnedAboutYou.visible(items, marks: marks).map(\.id), ["feedback.less.coach.food"])
    }

    func testMarksCarryTheirTime() async throws {
        let store = try await WhoopStore.inMemory()
        try await LearnedAboutYou.setMark(.notTrue, id: "plan.coolDown.running", store: store, now: 1_000)
        var prefs = try await store.conversationPreferences()
        XCTAssertEqual(LearnedAboutYou.marks(prefs), ["plan.coolDown.running": .notTrue])
        XCTAssertEqual(LearnedAboutYou.markTimes(prefs), ["plan.coolDown.running": 1_000])
        XCTAssertEqual(LearnedAboutYou.cut("plan.coolDown.running", marks: LearnedAboutYou.marks(prefs),
                                           times: LearnedAboutYou.markTimes(prefs)), 1_000)
        // A mark from before marks carried a time discards everything.
        XCTAssertEqual(LearnedAboutYou.cut("x", marks: ["x": .notTrue], times: [:]), Int.max)
        try await LearnedAboutYou.setMark(nil, id: "plan.coolDown.running", store: store)
        prefs = try await store.conversationPreferences()
        XCTAssertEqual(prefs, [:])
    }

    // MARK: - Answer effects

    func dayOf(_ ts: Int) -> String { ts < 1_000 ? "2026-12-15" : ts < 2_000 ? "2026-12-16" : today }

    func answered(_ id: String, kind: String, answer: String, at: Int) -> ConversationEntryRow {
        ConversationEntryRow(id: id, kind: kind, topic: kind, moment: "afterWorkout", channel: "card", day: "2026-12-16",
                             saidAt: 0, answeredAt: at, answer: answer)
    }

    func testOnlyYesterdaysAnswersActAndOnlyWhereTheyFeedSomething() {
        let rows = [answered("workoutMoment.1", kind: "workoutMoment", answer: "7", at: 1_500),
                    answered("morningTalk.2026-12-16", kind: "morningTalk", answer: "2", at: 1_200),
                    answered("workoutMoment.0", kind: "workoutMoment", answer: "5", at: 500),       // the day before
                    answered("workoutMoment.2", kind: "workoutMoment", answer: "4", at: 2_500),     // today
                    answered("illness.x", kind: "illness", answer: "1", at: 1_600),                 // feeds nothing
                    answered("morningTalk.2026-12-15", kind: "morningTalk", answer: "9", at: 1_100)] // no such answer
        let effects = AnswerEffects.effects(entries: rows, today: today, dayOf: dayOf)
        XCTAssertEqual(effects, [
            AnswerEffects.Effect(id: "workoutMoment.1", place: .trainingLoad, answer: 7, answeredDay: "2026-12-16"),
            AnswerEffects.Effect(id: "morningTalk.2026-12-16", place: .sleepComparison, answer: 2, answeredDay: "2026-12-16"),
        ])
        XCTAssertEqual(AnswerEffects.effect(at: .sleepComparison, entries: rows, today: today, dayOf: dayOf)?.answer, 2)
        XCTAssertNil(AnswerEffects.effect(at: .sleepComparison, entries: rows, today: today, dayOf: dayOf,
                                          ignoring: [.sleepComparison]))
    }

    // MARK: - Journal undo

    func testUndoingACoachAnswerPutsBackWhatItReplaced() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-12-16"
        try await JournalBook.answer(store: store, day: day, id: "magnesium", answer: true, amount: 300, unit: "mg")
        try await JournalBook.answer(store: store, day: day, id: "caffeine", answer: true)
        let before = await JournalBook.ownEvents(store: store, day: day)
        try await JournalBook.answer(store: store, day: day, id: "magnesium", answer: false)
        let change = JournalBook.change(before: before, after: await JournalBook.ownEvents(store: store, day: day))
        XCTAssertEqual(change.added.count, 1)
        XCTAssertEqual(change.replaced.map(\.behaviourId), ["magnesium"])
        try await JournalBook.undo(change, store: store)
        let restored = await JournalBook.ownEvents(store: store, day: day)
        XCTAssertEqual(restored.sorted { $0.id < $1.id }, before.sorted { $0.id < $1.id })
        // A write that changed nothing has nothing to undo.
        XCTAssertTrue(JournalBook.change(before: restored, after: restored).isEmpty)
    }

    func testUndoRefusesOnceTheWearerChangedTheDay() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-12-16"
        try await JournalBook.answer(store: store, day: day, id: "magnesium", answer: true, amount: 300, unit: "mg")
        let before = await JournalBook.ownEvents(store: store, day: day)
        try await JournalBook.answer(store: store, day: day, id: "magnesium", answer: false)
        let change = JournalBook.change(before: before, after: await JournalBook.ownEvents(store: store, day: day))
        // The wearer answers the behaviour again after the coach's write: the coach's entry is replaced.
        try await JournalBook.answer(store: store, day: day, id: "magnesium", answer: true, amount: 200, unit: "mg")
        let theirs = await JournalBook.ownEvents(store: store, day: day)
        let undone = try await JournalBook.undo(change, store: store)
        XCTAssertFalse(undone)
        let after = await JournalBook.ownEvents(store: store, day: day)
        XCTAssertEqual(after, theirs)

        // An entry still there but edited since refuses too.
        var edited = try XCTUnwrap(change.addedEvents?.first)
        edited.note = "changed"
        XCTAssertFalse(JournalBook.mayUndo(change, current: [edited]))
        XCTAssertTrue(JournalBook.mayUndo(change, current: change.addedEvents ?? []))
        // A receipt written before the added entries were kept only checks that they are there.
        let old = JournalBook.WriteChange(added: change.added, replaced: change.replaced)
        XCTAssertTrue(JournalBook.mayUndo(old, current: [edited]))
        XCTAssertFalse(JournalBook.mayUndo(old, current: []))
    }

    // MARK: - Weight check

    func history(_ kg: Double, days: Int, now: Date) -> [(date: Date, value: Double)] {
        (1...days).map { (now.addingTimeInterval(-Double($0) * 86_400), kg + (Double($0 % 3) - 1) * 0.4) }
    }

    func testAWeighInNearTheTrendIsWrittenAsGiven() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(CoachWeightCheck.question(kg: 83.1, history: history(82, days: 20, now: now), now: now))
        // Without recent weigh-ins there is nothing to hold it against.
        let old = history(82, days: 10, now: now.addingTimeInterval(-90 * 86_400))
        XCTAssertNil(CoachWeightCheck.question(kg: 92, history: old, now: now))
    }

    func testAMisheardTensDigitIsAskedBackWithTheOtherReading() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let q = try XCTUnwrap(CoachWeightCheck.question(kg: 92.4, history: history(82, days: 20, now: now), now: now))
        XCTAssertEqual(q.trendKg, 82, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(q.alternativeKg), 82.4, accuracy: 0.001)
        // A pounds wearer is offered ten pounds, not ten kilograms.
        let lb = 2.20462
        let p = try XCTUnwrap(CoachWeightCheck.question(kg: 190 / lb, history: history(180 / lb, days: 20, now: now),
                                                        now: now, unitFactor: lb))
        XCTAssertEqual(try XCTUnwrap(p.alternativeKg) * lb, 180, accuracy: 0.001)
    }

    // MARK: - Corrections other readers obey

    func testNotTrueOnConfirmedActivitiesDropsTheSessionsBeforeItFromTheHints() {
        func row(_ start: Int) -> WorkoutRow {
            WorkoutRow(startTs: start, endTs: start + 3_600, sport: "Cycling",
                       source: WorkoutSource.confirmedSuggestionSource, durationS: 3_600, energyKcal: nil, avgHr: 130,
                       maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
        }
        let history = [row(1_000), row(5_000), row(9_000)]
        XCTAssertEqual(ActivityLikeBefore.trusted(history, preferences: [:]).count, 3)
        let key = LearnedAboutYou.keyPrefix + ActivityLikeBefore.learnedLineId
        let marked = [key: LearnedAboutYou.Mark.notTrue.rawValue, key + ".at": "6000"]
        XCTAssertEqual(ActivityLikeBefore.trusted(history, preferences: marked).map(\.startTs), [9_000])
        // A mark from before marks carried a time discards all of it.
        XCTAssertTrue(ActivityLikeBefore.trusted(history, preferences: [key: LearnedAboutYou.Mark.forgotten.rawValue])
            .isEmpty)
    }

    func testAFindMarkedOnTheLearnedPageIsDisowned() {
        let marks: [String: LearnedAboutYou.Mark] = [
            LearnedAboutYou.patternId("p1", .knew): .notTrue,
            LearnedAboutYou.patternId("p2", .new): .forgotten,
            "sleep.felt": .notTrue,
        ]
        XCTAssertEqual(HiddenPatternsPass.disownedIds(marks), ["p1", "p2"])
    }
}
