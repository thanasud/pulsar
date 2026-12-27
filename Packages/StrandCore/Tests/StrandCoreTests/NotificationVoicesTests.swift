import XCTest
import WhoopStore
@testable import StrandCore

/// Every proactive notification is a voice of the ledger (decision 3, 2026-12-17): the dial governs it, the morning
/// has one voice, and the stage decides how loud it is.
final class NotificationVoicesTests: XCTestCase {
    typealias N = NotificationVoice
    typealias L = ConversationLedger
    let today = "2026-12-17"

    func entry(_ id: String, kind: String, moment: String = "morning", channel: String = "push",
               day: String = "2026-12-17") -> ConversationEntryRow {
        ConversationEntryRow(id: id, kind: kind, topic: "t", moment: moment, channel: channel, day: day, saidAt: 0)
    }

    func testEveryVoiceIsOnTheDialPageAndOnlyUrgentOnesHaveNoSwitch() {
        let page = Dictionary(uniqueKeysWithValues: ConversationVoices.catalogue.map { ($0.kind, $0) })
        for voice in N.allCases {
            let row = page[voice.rawValue]
            XCTAssertNotNil(row, voice.rawValue)
            XCTAssertEqual(row?.switchable, voice.profile.priority != .urgent, voice.rawValue)
        }
        XCTAssertEqual(Set(N.allCases.filter { !$0.switchable }), [.illness, .battery, .nightMissing])
        // An alarm the wearer set is no voice: nothing on the page could switch it off.
        for exempt in NotificationExemption.allCases {
            XCTAssertNil(page[exempt.rawValue], exempt.rawValue)
        }
    }

    func testTheDialGovernsEveryVoiceButTheUrgentOnes() {
        let quiet = L.Preferences(level: .quiet)
        for voice in N.allCases {
            let verdict = L.admit(voice.candidate(id: "\(voice.rawValue).1"), entries: [], preferences: quiet,
                                  today: today, now: 0)
            XCTAssertEqual(verdict.speaks, !voice.switchable, voice.rawValue)
        }
        // "Important only" keeps the reminders the wearer timed and the notices that matter, not the nice to know.
        let important = L.Preferences(level: .important)
        func speaks(_ v: N) -> Bool {
            L.admit(v.candidate(id: "\(v.rawValue).1"), entries: [], preferences: important, today: today, now: 0).speaks
        }
        XCTAssertTrue(speaks(.journal))
        XCTAssertTrue(speaks(.windDown))
        XCTAssertTrue(speaks(.strapNotices))
        XCTAssertTrue(speaks(.workoutRating), "a task passes")
        XCTAssertFalse(speaks(.strainTarget))
        XCTAssertFalse(speaks(.coachCheckIn))
        // A voice switched off is silent, a pause holds all but urgent ones.
        let off = L.Preferences(voicesOff: [N.goals.rawValue])
        XCTAssertEqual(L.admit(N.goals.candidate(id: "g"), entries: [], preferences: off, today: today, now: 0),
                       .silent(.voiceOff))
        let paused = L.Preferences(pausedUntil: 100)
        XCTAssertEqual(L.admit(N.journal.candidate(id: "j"), entries: [], preferences: paused, today: today, now: 50),
                       .silent(.paused))
        XCTAssertEqual(L.admit(N.battery.candidate(id: "b"), entries: [], preferences: paused, today: today, now: 50),
                       .speak)
    }

    func testOneVoiceSaysTheMorning() {
        // Scheduled ahead: the higher one switched on holds the morning.
        XCTAssertEqual(N.morningOwner(over: .coachCheckIn, enabled: [.morningLetter, .coachCheckIn]), .morningLetter)
        XCTAssertEqual(N.morningOwner(over: .coachCheckIn, enabled: [.coachBrief, .coachCheckIn]), .coachBrief)
        XCTAssertEqual(N.morningOwner(over: .morningAdvice, enabled: [.coachCheckIn, .morningAdvice]), .coachCheckIn)
        XCTAssertNil(N.morningOwner(over: .morningLetter, enabled: Set(N.morningOrder)))
        XCTAssertNil(N.morningOwner(over: .coachCheckIn, enabled: [.coachCheckIn, .morningAdvice]))
        XCTAssertNil(N.morningOwner(over: .journal, enabled: Set(N.morningOrder)), "no morning voice")
        // Posted when ready: the first that spoke keeps the morning, the next morning voice stays silent.
        let letter = entry("letter.1", kind: N.morningLetter.rawValue)
        for voice in [N.morningAdvice, .coachBrief, .coachCheckIn] {
            XCTAssertEqual(L.admit(voice.candidate(id: "\(voice.rawValue).x"), entries: [letter], preferences: .init(),
                                   today: today, now: 0), .silent(.momentTaken), voice.rawValue)
        }
        // A reminder the wearer timed is a task: it never yields its time to a morning voice.
        XCTAssertEqual(L.admit(N.journal.candidate(id: "j"), entries: [letter], preferences: .init(), today: today, now: 0),
                       .speak)
    }

    func testAMorningVoiceTheWearerSilencedHoldsNothing() {
        let both: Set<N> = [.morningLetter, .coachBrief]
        XCTAssertEqual(N.morningOwner(over: .coachBrief, enabled: both, day: today, at: 0, preferences: .init()),
                       .morningLetter)
        // The letter switched off, the brief says the morning.
        let off = L.Preferences(voicesOff: [N.morningLetter.rawValue])
        XCTAssertNil(N.morningOwner(over: .coachBrief, enabled: both, day: today, at: 0, preferences: off))
        // "Important only" silences both morning voices: the letter holds nothing.
        XCTAssertNil(N.morningOwner(over: .coachBrief, enabled: both, day: today, at: 0,
                                    preferences: L.Preferences(level: .important)))
        // A pause that has ended holds nothing any more.
        XCTAssertNil(N.morningOwner(over: .coachBrief, enabled: both, day: today, at: 50,
                                    preferences: L.Preferences(pausedUntil: 100)))
        XCTAssertEqual(N.morningOwner(over: .coachBrief, enabled: both, day: today, at: 150,
                                      preferences: L.Preferences(pausedUntil: 100)), .morningLetter)
    }

    func testThePushAfterAWorkoutYieldsToTheCardThatAlreadyAsked() {
        let card = ConversationEntryRow(id: "workoutMoment.1700000000", kind: "workoutMoment", topic: "training",
                                        moment: "afterWorkout", channel: "card", day: today, saidAt: 0)
        let push = N.workoutRating.candidate(id: "workout-rating.1700000000", momentKey: "1700000000")
        XCTAssertEqual(L.admit(push, entries: [card], preferences: .init(), today: today, now: 0), .silent(.momentTaken))
        // Another session is another moment.
        let other = N.workoutRating.candidate(id: "workout-rating.1700099999", momentKey: "1700099999")
        XCTAssertEqual(L.admit(other, entries: [card], preferences: .init(), today: today, now: 0), .speak)
    }

    func testAPlannedRatingYieldsToTheCardOfItsOwnSession() {
        let start = 1_700_000_000
        let card = ConversationEntryRow(id: "workoutMoment.\(start)", kind: "workoutMoment", topic: "training",
                                        moment: "afterWorkout", channel: "card", day: today, saidAt: 0)
        let id = N.ratingEntryID(startTs: start)
        XCTAssertEqual(id, "workout-rating.1700000000")
        XCTAssertFalse(N.workoutRating.mayPlan(id: id, fireDay: today, fireAt: 0, entries: [card], preferences: .init(),
                                               momentKey: String(start)))
        XCTAssertTrue(N.workoutRating.mayPlan(id: N.ratingEntryID(startTs: start + 1), fireDay: today, fireAt: 0,
                                              entries: [card], preferences: .init(), momentKey: String(start + 1)))
        // Android's summary after a workout is a glance of the day and never takes the question's moment.
        let summary = ConversationEntryRow(id: "workout-summary.\(start)", kind: N.workoutSummary.rawValue, topic: "training",
                                           moment: N.workoutSummary.profile.moment.rawValue, channel: "push", day: today,
                                           saidAt: 0)
        XCTAssertTrue(N.workoutRating.mayPlan(id: id, fireDay: today, fireAt: 0, entries: [summary],
                                              preferences: .init(), momentKey: String(start)))
    }

    func testTheRatingButtonsAreGroupsOfTheSessionScale() {
        XCTAssertEqual(N.ratingAnswers.map(\.rpe), [2, 3, 5, 7, 10])
        XCTAssertEqual(Set(N.ratingAnswers.map(\.key)).count, N.ratingAnswers.count)
        for answer in N.ratingAnswers {
            XCTAssertEqual(N.rating(action: N.ratingAction(answer)), answer.rpe)
            XCTAssertTrue((1...10).contains(answer.rpe))
        }
        XCTAssertNil(N.rating(action: "noop.rating.4"), "only the offered groups")
        XCTAssertNil(N.rating(action: "com.apple.UNNotificationDefaultActionIdentifier"))
    }

    func testStagesMapToLoudness() {
        XCTAssertEqual(N.delivery(.info), .init(interruption: .passive, sound: false, channel: "forge_voice_quiet"))
        XCTAssertEqual(N.delivery(.progress).interruption, .active)
        XCTAssertEqual(N.delivery(.important).sound, true)
        XCTAssertEqual(N.delivery(.urgent), .init(interruption: .timeSensitive, sound: true, channel: "forge_voice_urgent"))
        XCTAssertEqual(N.syncReminder.delivery.interruption, .passive, "the sync reminder stays quiet")
        // Only urgent voices may break through a Focus.
        for voice in N.allCases where voice.delivery.interruption == .timeSensitive {
            XCTAssertFalse(voice.switchable, voice.rawValue)
        }
        XCTAssertEqual(N.Channel.allCases.map(\.importance), [2, 3, 4])
    }

    func testAppMessagesSpeakForTheirTopic() {
        XCTAssertEqual(N.forMessage(kind: "battery-critical", topic: "strap"), .battery)
        XCTAssertEqual(N.forMessage(kind: "battery-low", topic: "strap"), .strapNotices)
        XCTAssertEqual(N.forMessage(kind: "resting-hr-up", topic: "body"), .bodySignals)
        XCTAssertEqual(N.forMessage(kind: "illness", topic: "body"), .illness)
        XCTAssertEqual(N.forMessage(kind: "morning-letter", topic: "coach"), .morningLetter)
        XCTAssertEqual(N.forMessage(kind: "coach-plan", topic: "coach"), .coachMessage)
        XCTAssertEqual(N.forMessage(kind: "goal-review", topic: "goals"), .goals)
        XCTAssertEqual(N.priority(message: "urgent"), .urgent)
        XCTAssertEqual(N.priority(message: "info"), .info)
    }

    func testAPlannedReminderFollowsThePauseAtItsOwnTimeAndCountsOnceItArrives() async throws {
        let store = try await WhoopStore.inMemory()
        let book = L.Book(store: store)
        await book.pause(until: 10_000)
        var may = await book.mayPlan(.journal, id: "journal.\(today)", fireDay: today, fireAt: 9_000)
        XCTAssertFalse(may, "inside the pause")
        may = await book.mayPlan(.journal, id: "journal.\(today)", fireDay: today, fireAt: 11_000)
        XCTAssertTrue(may, "after the pause ends")
        await book.setVoice(N.journal.rawValue, state: .off)
        may = await book.mayPlan(.journal, id: "journal.\(today)", fireDay: today, fireAt: 11_000)
        XCTAssertFalse(may, "switched off")
        // A planned morning voice that arrived takes the morning for the voices after it, once.
        let checkIn = N.coachCheckIn.candidate(id: "coach-checkin.\(today)")
        await book.recordArrived(checkIn, day: today, at: 1)
        await book.recordArrived(checkIn, day: today, at: 2)
        let entries = try await store.conversationEntries(fromDay: today)
        XCTAssertEqual(entries.filter { $0.id == checkIn.id }.count, 1)
        XCTAssertEqual(entries.first?.saidAt, 1)
        let advice = await book.peek(N.morningAdvice.candidate(id: "morningAdvice-\(today)"), today: today, now: 20_000)
        XCTAssertEqual(advice, .silent(.momentTaken))
    }
}
