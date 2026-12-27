import XCTest
import WhoopStore
@testable import StrandCore

/// The conversation ledger's rules (plan "lebendig", 2026-12-17), each pinned on its own.
final class ConversationLedgerTests: XCTestCase {
    typealias L = ConversationLedger
    let today = "2026-12-17"

    func entry(_ id: String, kind: String, topic: String = "t", moment: L.Moment = .day, channel: L.Channel = .card,
               day: String = "2026-12-17", fact: String? = nil, at: Int = 0, dismissed: Int? = nil,
               answered: Int? = nil) -> ConversationEntryRow {
        ConversationEntryRow(id: id, kind: kind, topic: topic, moment: moment.rawValue, channel: channel.rawValue,
                             day: day, factKey: fact, saidAt: at, answeredAt: answered, dismissedAt: dismissed)
    }

    func cand(_ id: String, kind: String, topic: String = "t", moment: L.Moment = .day, momentKey: String? = nil,
              channel: L.Channel = .card, priority: L.Priority = .progress, sort: L.Sort = .glance,
              fact: String? = nil) -> L.Candidate {
        L.Candidate(id: id, kind: kind, topic: topic, moment: moment, momentKey: momentKey, channel: channel,
                    priority: priority, sort: sort, factKey: fact)
    }

    func testOneVoicePerMorning() {
        let said = [entry("morningLetter.\(today)", kind: "morningLetter", moment: .morning, channel: .cover)]
        let talk = cand("morningTalk.\(today)", kind: "morningTalk", moment: .morning)
        XCTAssertEqual(L.admit(talk, entries: said, preferences: .init(), today: today, now: 0), .silent(.momentTaken))
        // The same voice may keep speaking in its own moment.
        let again = cand("morningLetter.\(today)", kind: "morningLetter", moment: .morning, channel: .cover)
        XCTAssertEqual(L.admit(again, entries: said, preferences: .init(), today: today, now: 0), .speak)
        // Yesterday's morning owner does not hold today's morning.
        let old = [entry("morningLetter.2026-12-16", kind: "morningLetter", moment: .morning, day: "2026-12-16")]
        XCTAssertEqual(L.admit(talk, entries: old, preferences: .init(), today: today, now: 0), .speak)
        // The inbox keeps things for later and never takes the morning.
        let inbox = [entry("morningLetter.\(today)", kind: "morningLetter", moment: .morning, channel: .inbox)]
        XCTAssertEqual(L.admit(talk, entries: inbox, preferences: .init(), today: today, now: 0), .speak)
        // A notification earlier does not keep the card out: inside and outside each have one voice.
        let pushed = [entry("checkIn.\(today)", kind: "checkIn", moment: .morning, channel: .push)]
        XCTAssertEqual(L.admit(talk, entries: pushed, preferences: .init(), today: today, now: 0), .speak)
        // But once the app spoke inside, no notification follows for the same morning.
        let opened = [entry("morningTalk.\(today)", kind: "morningTalk", moment: .morning)]
        let push = cand("checkIn.\(today)", kind: "checkIn", moment: .morning, channel: .push)
        XCTAssertEqual(L.admit(push, entries: opened, preferences: .init(), today: today, now: 0), .silent(.momentTaken))
        // Important things are not kept out of a taken moment.
        let alert = cand("illness.\(today)", kind: "illness", moment: .morning, priority: .important)
        XCTAssertEqual(L.admit(alert, entries: said, preferences: .init(), today: today, now: 0), .speak)
    }

    func testAfterAWorkoutTheMomentIsTheSession() {
        let said = [entry("workoutMoment.1700000000", kind: "workoutMoment", moment: .afterWorkout)]
        let note = cand("afterWorkoutNote.1700000000", kind: "afterWorkoutNote", moment: .afterWorkout,
                        momentKey: "1700000000")
        XCTAssertEqual(L.admit(note, entries: said, preferences: .init(), today: today, now: 0), .silent(.momentTaken))
        let other = cand("afterWorkoutNote.1700009999", kind: "afterWorkoutNote", moment: .afterWorkout,
                         momentKey: "1700009999")
        XCTAssertEqual(L.admit(other, entries: said, preferences: .init(), today: today, now: 0), .speak)
    }

    func testPutAwayStaysAway() {
        let said = [entry("a", kind: "x", dismissed: 5)]
        XCTAssertEqual(L.admit(cand("a", kind: "x"), entries: said, preferences: .init(), today: today, now: 9),
                       .silent(.putAway))
    }

    func testUrgentPassesEverything() {
        let prefs = L.Preferences(level: .quiet, pausedUntil: 1_000, voicesOff: ["battery"])
        let c = cand("battery.1", kind: "battery", priority: .urgent)
        XCTAssertEqual(L.admit(c, entries: [], preferences: prefs, today: today, now: 0), .speak)
    }

    func testDialAndPause() {
        let c = cand("a", kind: "x")
        XCTAssertEqual(L.admit(c, entries: [], preferences: .init(level: .quiet), today: today, now: 0), .silent(.dial))
        XCTAssertEqual(L.admit(c, entries: [], preferences: .init(level: .important), today: today, now: 0), .silent(.dial))
        let task = cand("b", kind: "x", sort: .task)
        XCTAssertEqual(L.admit(task, entries: [], preferences: .init(level: .important), today: today, now: 0), .speak)
        XCTAssertEqual(L.admit(c, entries: [], preferences: .init(pausedUntil: 100), today: today, now: 50),
                       .silent(.paused))
        XCTAssertEqual(L.admit(c, entries: [], preferences: .init(pausedUntil: 100), today: today, now: 150), .speak)
    }

    func testVoiceOffAndRarer() {
        XCTAssertEqual(L.admit(cand("a", kind: "x"), entries: [], preferences: .init(voicesOff: ["x"]),
                               today: today, now: 0), .silent(.voiceOff))
        let lastWeek = [entry("x.old", kind: "x", day: "2026-12-12")]
        XCTAssertEqual(L.admit(cand("a", kind: "x"), entries: lastWeek, preferences: .init(voicesRarer: ["x"]),
                               today: today, now: 0), .silent(.rarer))
        let longAgo = [entry("x.old", kind: "x", day: "2026-12-01")]
        XCTAssertEqual(L.admit(cand("a", kind: "x"), entries: longAgo, preferences: .init(voicesRarer: ["x"]),
                               today: today, now: 0), .speak)
    }

    func testATopicPutAwayThreeTimesRestsAWeekThenThreeWeeks() {
        func run(_ days: [String]) -> [ConversationEntryRow] {
            days.enumerated().map { i, d in entry("x.\(d)", kind: "x", topic: "hrv", day: d, at: i, dismissed: i + 1) }
        }
        let three = run(["2026-12-10", "2026-12-11", "2026-12-12"])
        XCTAssertTrue(L.resting(topic: "hrv", entries: three, today: "2026-12-17"))
        XCTAssertFalse(L.resting(topic: "hrv", entries: three, today: "2026-12-19"), "a week after the last one it may speak once")
        // An answer breaks the run.
        var answered = three
        answered[1].answeredAt = 3
        XCTAssertFalse(L.resting(topic: "hrv", entries: answered, today: "2026-12-17"))
        // Rested before: three weeks.
        let six = run(["2026-11-01", "2026-11-02", "2026-11-03", "2026-12-10", "2026-12-11", "2026-12-12"])
        XCTAssertTrue(L.resting(topic: "hrv", entries: six, today: "2026-12-25"))
        XCTAssertFalse(L.resting(topic: "hrv", entries: six, today: "2027-01-03"))
        XCTAssertEqual(L.admit(cand("x.new", kind: "x", topic: "hrv"), entries: three, preferences: .init(),
                               today: today, now: 0), .silent(.resting))
    }

    func testOneFactOneCarrier() {
        let said = [entry("sleepDebt.\(today)", kind: "sleepDebt", fact: "night.short.\(today)")]
        let note = cand("coachNudge.\(today)", kind: "coachNudge", fact: "night.short.\(today)")
        XCTAssertEqual(L.admit(note, entries: said, preferences: .init(), today: today, now: 0), .silent(.factSaid))
    }

    func testDayBudgetCountsOnlyWhatSpokeInTheMoment() {
        let five = (0..<5).map { entry("n\($0)", kind: "k\($0)", topic: "t\($0)") }
        XCTAssertEqual(L.admit(cand("z", kind: "z", topic: "z"), entries: five, preferences: .init(), today: today, now: 0),
                       .silent(.budget))
        let inbox = (0..<5).map { entry("n\($0)", kind: "k\($0)", topic: "t\($0)", channel: .inbox) }
        XCTAssertEqual(L.admit(cand("z", kind: "z", topic: "z"), entries: inbox, preferences: .init(), today: today, now: 0),
                       .speak)
        XCTAssertEqual(L.admit(cand("z", kind: "z", topic: "z", sort: .task), entries: five, preferences: .init(),
                               today: today, now: 0), .speak)
    }

    func testPreferencesReadFromStore() {
        let p = L.Preferences(stored: ["level": "important", "pausedUntil": "77", "voice.off.a": "1", "voice.rarer.b": "1",
                                       "voice.off.c": "0"])
        XCTAssertEqual(p, L.Preferences(level: .important, pausedUntil: 77, voicesOff: ["a"], voicesRarer: ["b"]))
    }

    func testTheBookRecordsWhatSpokeSoTheNextVoiceSeesIt() async throws {
        let store = try await WhoopStore.inMemory()
        let book = L.Book(store: store)
        let first = await book.ask(cand("morningTalk.\(today)", kind: "morningTalk", moment: .morning), today: today, now: 1)
        XCTAssertEqual(first, .speak)
        let second = await book.ask(cand("checkIn.\(today)", kind: "checkIn", moment: .morning, channel: .push),
                                    today: today, now: 2)
        XCTAssertEqual(second, .silent(.momentTaken))
        let peeked = await book.peek(cand("morningTalk.\(today)", kind: "morningTalk", moment: .morning), today: today)
        XCTAssertEqual(peeked, .speak)
        await book.putAway("morningTalk.\(today)", now: 3)
        let after = await book.ask(cand("morningTalk.\(today)", kind: "morningTalk", moment: .morning), today: today, now: 4)
        XCTAssertEqual(after, .silent(.putAway))
    }

    // MARK: - Review fixes (2026-12-18)

    func testAPauseHoldsARepostOfTheSameSaying() {
        let said = [entry("a", kind: "x")]
        XCTAssertEqual(L.admit(cand("a", kind: "x"), entries: said, preferences: .init(pausedUntil: 100), today: today,
                               now: 50), .silent(.paused))
        XCTAssertEqual(L.admit(cand("a", kind: "x"), entries: said, preferences: .init(), today: today, now: 50), .speak)
        // The dial still lets the same saying keep its place; only urgent things pass a pause.
        XCTAssertEqual(L.admit(cand("a", kind: "x"), entries: said, preferences: .init(level: .quiet), today: today,
                               now: 50), .speak)
        XCTAssertEqual(L.admit(cand("a", kind: "x", priority: .urgent), entries: said,
                               preferences: .init(pausedUntil: 100), today: today, now: 50), .speak)
    }

    func testTheBudgetIsSpentOnlyByWhatWasNiceToKnow() {
        let z = cand("z", kind: "z", topic: "z")
        func five(_ kind: String, channel: L.Channel = .push) -> [ConversationEntryRow] {
            (0..<5).map { entry("\(kind).\($0)", kind: kind, topic: "t\($0)", channel: channel) }
        }
        // Reminders the wearer timed and tasks spend nothing.
        XCTAssertEqual(L.admit(z, entries: five(NotificationVoice.journal.rawValue), preferences: .init(), today: today,
                               now: 0), .speak)
        XCTAssertEqual(L.admit(z, entries: five(NotificationVoice.workoutRating.rawValue), preferences: .init(),
                               today: today, now: 0), .speak)
        // Cards that ask a question or matter spend nothing either.
        XCTAssertEqual(L.admit(z, entries: five("morningTalk", channel: .card), preferences: .init(), today: today,
                               now: 0), .speak)
        XCTAssertEqual(L.admit(z, entries: five(LifeEvents.backOnFeetKind, channel: .card), preferences: .init(),
                               today: today, now: 0), .speak)
        // What was only nice to know spends it, a notification or a card.
        XCTAssertEqual(L.admit(z, entries: five(NotificationVoice.strainTarget.rawValue), preferences: .init(),
                               today: today, now: 0), .silent(.budget))
        XCTAssertEqual(L.admit(z, entries: five(ForgeUnlocks.kind, channel: .card), preferences: .init(), today: today,
                               now: 0), .silent(.budget))
    }

    func testAReminderTheWearerTimedNeitherRestsNorRestsItsTopic() {
        let plan = NotificationVoice.trainingPlan
        let swiped = ["2026-12-10", "2026-12-11", "2026-12-12"].enumerated().map { i, d in
            entry("plan.\(d)", kind: plan.rawValue, topic: "training", day: d, at: i, dismissed: i + 1)
        }
        // Three swiped plan reminders do not rest the training voices,
        XCTAssertEqual(L.admit(NotificationVoice.trainingLoad.candidate(id: "load.1"), entries: swiped,
                               preferences: .init(), today: today, now: 0), .speak)
        // nor the plan reminder itself, even when the topic rests for another reason.
        let advice = ["2026-12-10", "2026-12-11", "2026-12-12"].enumerated().map { i, d in
            entry("advice.\(d)", kind: "morningAdvice", topic: "training", day: d, at: i, dismissed: i + 1)
        }
        XCTAssertEqual(L.admit(NotificationVoice.trainingLoad.candidate(id: "load.1"), entries: advice,
                               preferences: .init(), today: today, now: 0), .silent(.resting))
        XCTAssertEqual(L.admit(plan.candidate(id: "plan.new"), entries: advice, preferences: .init(), today: today,
                               now: 0), .speak)
    }

    func testThreeSwipedRatingsRestOnlyTheRating() {
        let rating = NotificationVoice.workoutRating
        XCTAssertEqual(rating.profile.topic, "rating")
        let swiped = ["2026-12-10", "2026-12-11", "2026-12-12"].enumerated().map { i, d in
            entry("\(rating.rawValue).\(i)", kind: rating.rawValue, topic: rating.profile.topic, day: d, at: i,
                  dismissed: i + 1)
        }
        XCTAssertEqual(L.admit(rating.candidate(id: NotificationVoice.ratingEntryID(startTs: 9)), entries: swiped,
                               preferences: .init(), today: today, now: 0), .silent(.resting))
        for voice in [NotificationVoice.trainingLoad, .activitySuggestion, .trainingPlan] {
            XCTAssertEqual(L.admit(voice.candidate(id: "\(voice.rawValue).1"), entries: swiped, preferences: .init(),
                                   today: today, now: 0), .speak, voice.rawValue)
        }
    }

    func testRarerHoldsOnlyAVoiceThatOffersIt() {
        let lastWeek = [entry("journal.old", kind: NotificationVoice.journal.rawValue, day: "2026-12-14")]
        let prefs = L.Preferences(voicesRarer: [NotificationVoice.journal.rawValue])
        XCTAssertFalse(NotificationVoice.journal.offersRarer)
        XCTAssertEqual(L.admit(NotificationVoice.journal.candidate(id: "journal.new"), entries: lastWeek,
                               preferences: prefs, today: today, now: 0), .speak)
        XCTAssertTrue(NotificationVoice.goals.offersRarer)
        let goals = [entry("goal.old", kind: NotificationVoice.goals.rawValue, day: "2026-12-14")]
        XCTAssertEqual(L.admit(NotificationVoice.goals.candidate(id: "goal.new"), entries: goals,
                               preferences: L.Preferences(voicesRarer: [NotificationVoice.goals.rawValue]), today: today,
                               now: 0), .silent(.rarer))
    }

    func testTwoVoicesAskingAtOnceTakeTheMorningOnce() async throws {
        let store = try await WhoopStore.inMemory()
        let book = L.Book(store: store)
        let verdicts = await withTaskGroup(of: L.Verdict.self) { group in
            for i in 0..<8 {
                group.addTask {
                    await book.ask(self.cand("v\(i).\(self.today)", kind: "v\(i)", moment: .morning, channel: .push),
                                   today: self.today, now: i)
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(verdicts.filter(\.speaks).count, 1)
        let said = try await store.conversationEntries(fromDay: today)
        XCTAssertEqual(said.count, 1)
    }

    func testPruneKeepsTheWindowTheRulesRead() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.recordConversation(entry("old", kind: "x", day: "2026-10-01"))
        try await store.recordConversation(entry("new", kind: "x", day: "2026-12-01"))
        await L.Book(store: store).prune(today: today)
        let kept = try await store.conversationEntries(fromDay: "2000-01-01").map(\.id)
        XCTAssertEqual(kept, ["new"])
    }
}
