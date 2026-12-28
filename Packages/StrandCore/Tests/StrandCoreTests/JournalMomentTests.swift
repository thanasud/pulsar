import XCTest
@testable import StrandCore
import WhoopStore

final class JournalMomentTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        return c
    }()

    private let yesterday = "2026-12-24"
    private let today = "2026-12-25"

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func emptyPage(day: String, canEdit: Bool = true, settings: [JournalBehaviourSetting] = [],
                           observations: [JournalObservation] = []) -> JournalBook.DayPage {
        let entries = JournalBook.entries(settings: settings, languageTag: "en")
        var page = JournalBook.page(day: day, today: today, observations: observations, entries: entries)
        if !canEdit {
            page = JournalBook.DayPage(day: page.day, canEdit: false, dayCheck: page.dayCheck,
                                       groups: page.groups, mostlySame: page.mostlySame,
                                       answered: page.answered, asked: page.asked, entries: page.entries)
        }
        return page
    }

    private func on(_ ids: String...) -> [JournalBehaviourSetting] {
        ids.map { JournalBehaviourSetting(id: $0, active: true, updatedTs: 1) }
    }

    private func effect(id: String, stage: String = "collecting", daysToNext: Int? = nil,
                        needsSide: String? = "with", unchanged30: Bool = false,
                        outcome: String = "recovery") -> BehaviourEffectRow {
        BehaviourEffectRow(
            behaviourId: id, outcome: outcome, kind: "occurrence", window: "all", lag: 1,
            nWith: 2, nWithout: 4, meanWith: nil, meanWithout: nil, delta: nil,
            adjustedDelta: nil, cohensD: nil, p: nil, q: nil, stage: stage, shown: false,
            weekdayShare: nil, carriedShare: nil, daysToNextStage: daysToNext,
            needsSide: needsSide, unchanged30: unchanged30, computedDay: today
        )
    }

    private func workout(id: String = "w1", endAt: Date, durationS: Int = 2700,
                         parts: [JournalMoment.WorkoutAsk.Part] = [],
                         editable: Bool = true) -> JournalMoment.WorkoutAsk {
        let endTs = Int(endAt.timeIntervalSince1970)
        return JournalMoment.WorkoutAsk(sessionId: id, sport: "soccer", startTs: endTs - durationS,
                                        endTs: endTs, durationS: durationS, parts: parts, editable: editable)
    }

    // MARK: - Slot edges (C1, R2, R3)

    func testSlotEdgesSameDayAndAfterMidnight() {
        // Same journal day as calendar day
        XCTAssertNil(JournalMoment.slot(minuteOfDay: 239, journalDay: today, calendarDay: today, nightStored: true)) // 03:59
        XCTAssertEqual(JournalMoment.slot(minuteOfDay: 240, journalDay: today, calendarDay: today, nightStored: true), .morning) // 04:00 stored
        XCTAssertNil(JournalMoment.slot(minuteOfDay: 240, journalDay: today, calendarDay: today, nightStored: false)) // 04:00 not stored
        XCTAssertEqual(JournalMoment.slot(minuteOfDay: 420, journalDay: today, calendarDay: today, nightStored: false), .morning) // 07:00
        XCTAssertEqual(JournalMoment.slot(minuteOfDay: 719, journalDay: today, calendarDay: today), .morning) // 11:59
        XCTAssertEqual(JournalMoment.slot(minuteOfDay: 720, journalDay: today, calendarDay: today), .afternoon) // 12:00
        XCTAssertEqual(JournalMoment.slot(minuteOfDay: 1019, journalDay: today, calendarDay: today), .afternoon) // 16:59
        XCTAssertNil(JournalMoment.slot(minuteOfDay: 1020, journalDay: today, calendarDay: today)) // 17:00
        XCTAssertNil(JournalMoment.slot(minuteOfDay: 1259, journalDay: today, calendarDay: today)) // 20:59
        XCTAssertEqual(JournalMoment.slot(minuteOfDay: 1260, journalDay: today, calendarDay: today), .evening) // 21:00

        // After midnight while journal day is still yesterday (R2, R3)
        XCTAssertEqual(JournalMoment.slot(minuteOfDay: 1470, journalDay: yesterday, calendarDay: today), .evening) // 00:30
        XCTAssertEqual(JournalMoment.slot(minuteOfDay: 1679, journalDay: yesterday, calendarDay: today), .evening) // 03:59
        XCTAssertNil(JournalMoment.slot(minuteOfDay: 1680, journalDay: yesterday, calendarDay: today)) // 04:00 awake
        XCTAssertNil(JournalMoment.slot(minuteOfDay: 1859, journalDay: yesterday, calendarDay: today)) // 06:59 awake
    }

    // MARK: - Morning day assignment & R4/R6

    func testMorningAsksSleepQualityOnYesterdayEvenWhenNotSwitchedOn() {
        let pY = emptyPage(day: yesterday)
        let pT = emptyPage(day: today)
        let ask = JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: pT, pageYesterday: pY, unrated: nil, effects: [],
            memory: .init(), isBusy: false, hasHistory: true, sleepAnswered: false,
            calendar: calendar
        )
        XCTAssertEqual(ask?.slot, .morning)
        XCTAssertEqual(ask?.day, today) // keyed on calendarDay for morning (R4)
        XCTAssertEqual(ask?.questions.first?.id, "sleep_quality_felt")
        XCTAssertEqual(ask?.questions.first?.day, yesterday)
        XCTAssertEqual(ask?.questions.first?.kind, .scale)
    }

    func testMorningSkipsSleepQualityWhenAnsweredOrSwitchedOff() {
        let dayCheckDone = JournalBehaviourCatalog.dayCheck.map {
            JournalObservation(day: yesterday, behaviourId: $0, answer: nil, scale: 3, provenance: .wearer)
        }
        let pY = emptyPage(day: yesterday, observations: dayCheckDone)
        let pT = emptyPage(day: today)
        let answered = JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: pT, pageYesterday: pY, unrated: nil, effects: [],
            memory: .init(), isBusy: false, hasHistory: true, sleepAnswered: true,
            calendar: calendar
        )
        XCTAssertNil(answered)

        let off = JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: pT, pageYesterday: pY, unrated: nil, effects: [],
            memory: .init(), isBusy: false, hasHistory: true, sleepAnswered: false,
            sleepQualitySwitchedOff: true, calendar: calendar
        )
        XCTAssertNil(off)
    }

    func testMorningPutsNightQuestionsOnYesterdayAndMorningLightOnToday() {
        let settings = [
            JournalBehaviourSetting(id: "bedroom_warm", active: true, updatedTs: 1),
            JournalBehaviourSetting(id: "morning_light", active: true, updatedTs: 1),
            JournalBehaviourSetting(id: "screen_in_bed", askWhen: JournalAskWhen.evening.rawValue, active: true, updatedTs: 1),
        ]
        let ask = JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: settings),
            pageYesterday: emptyPage(day: yesterday, settings: settings),
            unrated: nil, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        let qs = ask?.questions ?? []
        XCTAssertEqual(qs.map(\.id), ["sleep_quality_felt", "bedroom_warm", "morning_light"])
        XCTAssertEqual(qs.map(\.day), [yesterday, yesterday, today])
    }

    /// The questions of a morning window at 08:00.
    private func morning(_ settings: [JournalBehaviourSetting], yesterday observations: [JournalObservation] = [],
                         effects: [BehaviourEffectRow] = [], sleepAnswered: Bool = false) -> [JournalMoment.Question] {
        JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: settings),
            pageYesterday: emptyPage(day: yesterday, settings: settings, observations: observations),
            unrated: nil, effects: effects, memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: sleepAnswered, calendar: calendar
        )?.questions ?? []
    }

    private var dayCheckOfYesterday: [JournalObservation] {
        JournalBehaviourCatalog.dayCheck.map {
            JournalObservation(day: yesterday, behaviourId: $0, answer: nil, scale: 3, provenance: .wearer)
        }
    }

    func testAnOwnMorningEntryIsAskedAboutTodayAndACatalogueOneIsNot() {
        let settings = [
            JournalBehaviourSetting(id: "own-1", custom: true, nameOverride: "Stretching",
                                    askWhen: JournalAskWhen.morning.rawValue, active: true, updatedTs: 1),
            JournalBehaviourSetting(id: "alcohol", askWhen: JournalAskWhen.morning.rawValue, active: true, updatedTs: 1),
        ]
        let days = Dictionary(uniqueKeysWithValues: morning(settings, yesterday: dayCheckOfYesterday).map { ($0.id, $0.day) })
        XCTAssertEqual(days["own-1"], today)
        XCTAssertEqual(days["alcohol"], yesterday, "the day that has just begun has no evening yet")
    }

    func testARatedNightIsNotAskedAgainWhenItsEntryIsOn() {
        let asked = morning(on("sleep_quality_felt", "bedroom_warm"), yesterday: dayCheckOfYesterday, sleepAnswered: true)
        XCTAssertEqual(asked.map(\.id), ["bedroom_warm"])
    }

    func testTheNightQuestionClosestToAResultComesBeforeTheListOrder() {
        let settings = on("bedroom_warm", "screen_in_bed", "noisy_night", "sleep_mask")
        XCTAssertEqual(morning(settings).map(\.id), ["sleep_quality_felt", "bedroom_warm", "screen_in_bed"])
        let close = morning(settings, effects: [effect(id: "sleep_mask", daysToNext: 2), effect(id: "bedroom_warm", daysToNext: 6)])
        XCTAssertEqual(close.map(\.id), ["sleep_quality_felt", "sleep_mask", "bedroom_warm"])
    }

    func testYesterdaysOpenDayCheckIsOneBlockInTheMorning() {
        let asked = morning(on("morning_light"))
        XCTAssertEqual(asked.map(\.id), ["sleep_quality_felt", "morning_light", JournalMoment.dayCheckBlockId])
        XCTAssertEqual(asked.last?.ids, JournalBehaviourCatalog.dayCheck)
        XCTAssertEqual(asked.last?.day, yesterday)
        let rest = morning([], yesterday: Array(dayCheckOfYesterday.prefix(1)))
        XCTAssertEqual(rest.last?.ids, Array(JournalBehaviourCatalog.dayCheck.dropFirst()), "only what is still open")
    }

    func testUneditableYesterdayPageIsSkippedInMorning() {
        let settings = on("bedroom_warm", "morning_light")
        let ask = JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: settings),
            pageYesterday: emptyPage(day: yesterday, canEdit: false, settings: settings),
            unrated: nil, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        XCTAssertEqual(ask?.questions.map(\.id), ["morning_light"])
        XCTAssertEqual(ask?.questions.map(\.day), [today])
    }

    // MARK: - Limits, busy, history

    func testThreeHourGapAndOncePerSlotAndStopped() {
        let pY = emptyPage(day: yesterday)
        let pT = emptyPage(day: today)
        let now = at(25, 13)
        var memory = JournalMoment.Memory()
        memory.lastShownTs = Int(now.timeIntervalSince1970) - (2 * 3600 + 59 * 60)
        XCTAssertNil(JournalMoment.due(
            now: now, journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: on("caffeine")), pageYesterday: pY,
            unrated: nil, effects: [], memory: memory, isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        ))

        memory.lastShownTs = Int(now.timeIntervalSince1970) - 3 * 3600
        XCTAssertEqual(JournalMoment.due(
            now: now, journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: on("caffeine")), pageYesterday: pY,
            unrated: nil, effects: [], memory: memory, isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )?.slot, .afternoon)

        // Already shown today for afternoon
        memory.shownOn[.afternoon] = today
        XCTAssertNil(JournalMoment.due(
            now: now, journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: on("caffeine")), pageYesterday: pY,
            unrated: nil, effects: [], memory: memory, isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        ))

        // Stopped slot
        memory = .init(stopped: [.morning])
        XCTAssertNil(JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: pT, pageYesterday: pY, unrated: nil, effects: [],
            memory: memory, isBusy: false, hasHistory: true, sleepAnswered: false,
            calendar: calendar
        ))
    }

    func testBusySuppressesEvenWorkoutAndRunningWorkoutIsNotDue() {
        let now = at(25, 18)
        let w = workout(endAt: at(25, 17, 30))
        XCTAssertNil(JournalMoment.due(
            now: now, journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today), pageYesterday: emptyPage(day: yesterday),
            unrated: w, effects: [], memory: .init(), isBusy: true,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        ))

        let running = workout(endAt: at(25, 19)) // ends in the future
        XCTAssertNil(JournalMoment.due(
            now: now, journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today), pageYesterday: emptyPage(day: yesterday),
            unrated: running, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        ))
    }

    func testNoHistoryOnlyGetsWorkoutWindow() {
        let pY = emptyPage(day: yesterday)
        let pT = emptyPage(day: today)
        XCTAssertNil(JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: pT, pageYesterday: pY, unrated: nil, effects: [],
            memory: .init(), isBusy: false, hasHistory: false, sleepAnswered: false,
            calendar: calendar
        ))

        let w = workout(endAt: at(25, 7))
        let ask = JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: pT, pageYesterday: pY, unrated: w, effects: [],
            memory: .init(), isBusy: false, hasHistory: false, sleepAnswered: false,
            calendar: calendar
        )
        XCTAssertEqual(ask?.content, .workout(w))
    }

    // MARK: - Workout priority & skip

    func testWorkoutWinsOverTimeSlotAndRespectsSkipAndLastOpened() {
        let now = at(25, 22)
        let w = workout(id: "s1", endAt: at(25, 20), parts: [.init(startTs: 1, endTs: 2)])
        let ask = JournalMoment.due(
            now: now, journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today), pageYesterday: emptyPage(day: yesterday),
            unrated: w, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        XCTAssertEqual(ask?.slot, .workout)
        XCTAssertEqual(ask?.content, .workout(w))

        // Skipped does not increment closedInRow and suppresses the session.
        var memory = JournalMoment.Memory()
        memory.recordSkipWorkout("s1")
        XCTAssertEqual(memory.closedInRow[.workout], nil)
        let afterSkip = JournalMoment.due(
            now: now, journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today), pageYesterday: emptyPage(day: yesterday),
            unrated: w, effects: [], memory: memory, isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        XCTAssertEqual(afterSkip?.slot, .evening)

        // Ended more than 6h ago, still due if it ended after lastOpenedTs.
        let older = workout(id: "s2", endAt: at(25, 14))
        XCTAssertEqual(JournalMoment.due(
            now: now, journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today), pageYesterday: emptyPage(day: yesterday),
            unrated: older, effects: [],
            memory: .init(lastOpenedTs: Int(at(25, 13).timeIntervalSince1970)),
            isBusy: false, hasHistory: true, sleepAnswered: false, calendar: calendar
        )?.slot, .workout)
    }

    // MARK: - Closed 3 times -> keepAsking

    func testClosedThreeTimesShowsKeepAskingAndResponsesWork() {
        var memory = JournalMoment.Memory()
        memory.recordClosed(slot: .evening, answered: false, at: 1)
        memory.recordClosed(slot: .evening, answered: false, at: 2)
        memory.recordClosed(slot: .evening, answered: false, at: 3)

        let ask = JournalMoment.due(
            now: at(25, 21, 30), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today), pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: [], memory: memory, isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        XCTAssertEqual(ask?.content, .keepAsking(.evening))

        var yes = memory
        yes.recordKeepWindowResponse(slot: .evening, keep: true)
        XCTAssertEqual(yes.closedInRow[.evening], 0)
        XCTAssertFalse(yes.stopped.contains(.evening))

        var no = memory
        no.recordKeepWindowResponse(slot: .evening, keep: false)
        XCTAssertTrue(no.stopped.contains(.evening))
    }

    // MARK: - Afternoon, R1, R8

    func testAfternoonFiltersEveningSupplementsAndPainReliefAndCaffeineLogged() {
        let settings = on("caffeine", "morning_light", "magnesium", "multivitamin",
                          "melatonin", "glycine", "l_theanine", "valerian", "cbd",
                          "adhd_medication", "pain_relief")
        let pT = emptyPage(day: today, settings: settings)
        let ask = JournalMoment.due(
            now: at(25, 13), journalDay: today, calendarDay: today,
            pageToday: pT, pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, caffeineLoggedToday: false,
            calendar: calendar
        )
        XCTAssertEqual(ask?.questions.map(\.id), ["caffeine", "morning_light", "magnesium"])
        XCTAssertEqual(ask?.questions[0].kind, .cups(presetId: "coffee_cup", mg: 80))

        // With caffeine already logged from any source, caffeine is omitted.
        let noCaffeine = JournalMoment.due(
            now: at(25, 13), journalDay: today, calendarDay: today,
            pageToday: pT, pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, caffeineLoggedToday: true,
            calendar: calendar
        )
        XCTAssertFalse(noCaffeine?.questions.contains { $0.id == "caffeine" } ?? false)

        // Evening supplements and pain_relief never appear in afternoon; presetless entries are yesNo.
        let onlyBlockedAndSimple = on("melatonin", "glycine", "l_theanine", "valerian", "cbd", "pain_relief", "multivitamin")
        let filtered = JournalMoment.due(
            now: at(25, 13), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: onlyBlockedAndSimple),
            pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        XCTAssertEqual(filtered?.questions.map(\.id), ["multivitamin"])
        XCTAssertEqual(filtered?.questions.first?.kind, .yesNo)
    }

    // MARK: - Evening, notYet, max 3 blocks, dayCheck

    func testEveningGroupsDayCheckAsOneBlockAndRespectsNotYet() {
        let settings = on("alcohol", "caffeine", "magnesium", "sauna")
        var memory = JournalMoment.Memory()
        memory.recordNotYet(id: "caffeine", day: today)
        XCTAssertNil(memory.closedInRow[.afternoon]) // notYet does not count as closing

        let ask = JournalMoment.due(
            now: at(25, 22), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: settings),
            pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: [], memory: memory, isBusy: false,
            hasHistory: true, sleepAnswered: false, caffeineLoggedToday: false,
            calendar: calendar
        )
        let qs = ask?.questions ?? []
        XCTAssertEqual(qs.count, 3) // capped at 3 blocks
        XCTAssertEqual(qs[0].id, JournalMoment.dayCheckBlockId)
        XCTAssertEqual(qs[0].ids, ["mood", "tension", "energy"])
        XCTAssertEqual(qs[1].id, "alcohol")
        XCTAssertEqual(qs[2].id, "caffeine")
    }

    // MARK: - Coffee open (the windows and Today's row)

    private func coffee(hour: Int, settings: [JournalBehaviourSetting]? = nil,
                        observations: [JournalObservation] = [], memory: JournalMoment.Memory = .init(),
                        logged: Bool = false, hasHistory: Bool = true) -> Bool {
        JournalMoment.coffeeOpen(
            page: emptyPage(day: today, settings: settings ?? on("caffeine"), observations: observations),
            memory: memory, caffeineLogged: logged, hasHistory: hasHistory, minuteOfDay: hour * 60)
    }

    private var noCoffee: [JournalObservation] {
        [JournalObservation(day: today, behaviourId: "caffeine", answer: false, provenance: .wearer)]
    }

    func testCoffeeOpenFromNoonForAWearerWhoIsAsked() {
        XCTAssertFalse(coffee(hour: 11))
        XCTAssertTrue(coffee(hour: 12))
        XCTAssertTrue(coffee(hour: 18))
        XCTAssertFalse(coffee(hour: 13, hasHistory: false))
        for never in [JournalAskWhen.whenItHappens, .morning] {
            XCTAssertFalse(coffee(hour: 22, settings: [JournalBehaviourSetting(
                id: "caffeine", askWhen: never.rawValue, active: true, updatedTs: 1)]))
        }
        XCTAssertFalse(coffee(hour: 22, settings: [JournalBehaviourSetting(id: "caffeine", active: false, updatedTs: 1)]))
        let evening = [JournalBehaviourSetting(id: "caffeine", askWhen: JournalAskWhen.evening.rawValue,
                                               active: true, updatedTs: 1)]
        XCTAssertFalse(coffee(hour: 13, settings: evening))
        XCTAssertTrue(coffee(hour: 21, settings: evening))
    }

    func testCoffeeClosedOnceAnsweredOrLogged() {
        XCTAssertFalse(coffee(hour: 13, observations: noCoffee))
        XCTAssertFalse(coffee(hour: 22, observations: noCoffee))
        XCTAssertFalse(coffee(hour: 13, logged: true))
        XCTAssertFalse(coffee(hour: 22, logged: true))
    }

    func testCoffeeNotYetWaitsForTheEvening() {
        var memory = JournalMoment.Memory()
        memory.recordNotYet(id: "caffeine", day: today)
        XCTAssertFalse(coffee(hour: 13, memory: memory))
        XCTAssertFalse(coffee(hour: 20, memory: memory))
        XCTAssertTrue(coffee(hour: 21, memory: memory))
    }

    func testCoffeeNotYetThenNoIsNotAskedAgain() {
        var memory = JournalMoment.Memory()
        memory.recordNotYet(id: "caffeine", day: today)
        XCTAssertFalse(coffee(hour: 22, observations: noCoffee, memory: memory))
        let ask = JournalMoment.due(
            now: at(25, 22), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: on("caffeine"), observations: noCoffee),
            pageYesterday: emptyPage(day: yesterday), unrated: nil, effects: [], memory: memory, isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar)
        XCTAssertFalse(ask?.questions.contains { $0.id == "caffeine" } ?? false)
    }

    func testEveningDoesNotAskCoffeeLoggedElsewhere() {
        let ask = JournalMoment.due(
            now: at(25, 22), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: on("caffeine")),
            pageYesterday: emptyPage(day: yesterday), unrated: nil, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, caffeineLoggedToday: true, calendar: calendar)
        XCTAssertFalse(ask?.questions.contains { $0.id == "caffeine" } ?? false)
    }

    private func due(_ now: Date, today settings: [JournalBehaviourSetting] = [],
                     yesterday before: [JournalBehaviourSetting] = [], unrated: JournalMoment.WorkoutAsk? = nil,
                     memory: JournalMoment.Memory = .init()) -> JournalMoment.Ask? {
        JournalMoment.due(now: now, journalDay: today, calendarDay: today,
                          pageToday: emptyPage(day: today, settings: settings),
                          pageYesterday: emptyPage(day: yesterday, settings: before),
                          unrated: unrated, effects: [], memory: memory, isBusy: false,
                          hasHistory: true, sleepAnswered: true, calendar: calendar)
    }

    func testEveningNeverAsksAboutTheNightThatHasNotHappened() {
        let ids = due(at(25, 22), today: on("bedroom_warm", "sleep_quality_felt", "pain_relief", "sauna"))?.questions.map(\.id)
        XCTAssertEqual(ids, [JournalMoment.dayCheckBlockId, "sauna"])
        var bedtime = on("bedroom_warm")
        bedtime[0].askWhen = JournalAskWhen.evening.rawValue
        XCTAssertEqual(due(at(25, 22), today: bedtime)?.questions.map(\.id), [JournalMoment.dayCheckBlockId, "bedroom_warm"])
    }

    func testMorningDoesNotAskYesterdaysCoffeeOrPainRelief() {
        XCTAssertEqual(due(at(25, 9), yesterday: on("caffeine", "pain_relief", "bedroom_warm"))?.questions.map(\.id).first, "bedroom_warm")
        let ids = due(at(25, 9), yesterday: on("caffeine", "pain_relief", "bedroom_warm"))?.questions.map(\.id) ?? []
        XCTAssertFalse(ids.contains("caffeine") || ids.contains("pain_relief"))
    }

    func testTwoWorkoutsOnOneDayAreEachAskedOnce() throws {
        var memory = JournalMoment.Memory()
        let gym = try XCTUnwrap(due(at(25, 10), unrated: workout(id: "gym", endAt: at(25, 9))))
        memory.recordShown(gym, at: Int(at(25, 10).timeIntervalSince1970))
        XCTAssertNotEqual(due(at(25, 14), unrated: workout(id: "gym", endAt: at(25, 9)), memory: memory)?.slot, .workout)
        XCTAssertEqual(due(at(25, 20, 45), unrated: workout(id: "football", endAt: at(25, 20, 41)), memory: memory)?.slot, .workout)
    }

    // MARK: - R5 suggested & mostlySame

    func testYesterdaySuggestionsAskedMeasuredAndMostlySameSkipped() {
        let settings = on("magnesium", "zinc", "single")
        let observations = [
            // magnesium: suggested from yesterday (asked)
            JournalObservation(day: yesterday, behaviourId: "magnesium", answer: true, amount: 200, unit: "mg", provenance: .wearer),
            // zinc: measured today (counts as answered)
            JournalObservation(day: today, behaviourId: "zinc", answer: true, amount: 10, unit: "mg", provenance: .measured),
            // single: mostlySame (never asked in window)
            JournalObservation(day: yesterday, behaviourId: "single", answer: true, provenance: .wearer),
        ]
        let ask = JournalMoment.due(
            now: at(25, 13), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: settings, observations: observations),
            pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        XCTAssertEqual(ask?.questions.map(\.id), ["magnesium"])
    }

    // MARK: - R10 reason & unchanged30 offerStop

    func testReasonUsesFirstResultOnlyAndOfferStopIsAtMostOne() {
        let settings = on("magnesium", "zinc", "vitamin_d")
        let effects = [
            effect(id: "magnesium", stage: "collecting", daysToNext: 5, unchanged30: true),
            effect(id: "zinc", stage: "tendency", daysToNext: 2, unchanged30: true), // next stage is clear -> no reason
            effect(id: "vitamin_d", stage: "collecting", daysToNext: 3, unchanged30: false),
        ]
        let ask = JournalMoment.due(
            now: at(25, 13), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: settings),
            pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: effects, memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        let qs = ask?.questions ?? []
        XCTAssertEqual(qs.map(\.id), ["vitamin_d", "magnesium", "zinc"])
        XCTAssertEqual(qs[0].reason, .needsDays(3))
        XCTAssertNil(qs[1].reason) // unchanged30 entries are excluded by JournalInsights.progress
        XCTAssertNil(qs[2].reason) // tendency -> clear is not the first result
        XCTAssertEqual(qs.filter(\.offerStop).count, 1) // at most one per window
        XCTAssertEqual(qs[1].offerStop, true)

        // keepAsking suppresses offerStop on magnesium, so zinc gets it instead.
        var memory = JournalMoment.Memory()
        memory.recordKeepAsking("magnesium")
        let ask2 = JournalMoment.due(
            now: at(25, 13), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: settings),
            pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: effects, memory: memory, isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        XCTAssertEqual(ask2?.questions.first { $0.id == "magnesium" }?.offerStop, false)
        XCTAssertEqual(ask2?.questions.first { $0.id == "zinc" }?.offerStop, true)
    }

    // MARK: - whenItHappens

    func testWhenItHappensNeverAppearsInAnyWindow() {
        let settings = [
            JournalBehaviourSetting(id: "caffeine", askWhen: JournalAskWhen.whenItHappens.rawValue, active: true, updatedTs: 1),
        ]
        let ask = JournalMoment.due(
            now: at(25, 13), journalDay: today, calendarDay: today,
            pageToday: emptyPage(day: today, settings: settings),
            pageYesterday: emptyPage(day: yesterday),
            unrated: nil, effects: [], memory: .init(), isBusy: false,
            hasHistory: true, sleepAnswered: false, calendar: calendar
        )
        XCTAssertNil(ask)
    }

    // MARK: - Memory Codable tolerance (R9) & Migration (R15)

    func testMemoryDecodingToleratesMissingKeysAndRoundTrips() throws {
        let empty = try JSONDecoder().decode(JournalMoment.Memory.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, JournalMoment.Memory())

        let full = JournalMoment.Memory(
            lastShownTs: 1000,
            shownOn: [.morning: today],
            closedInRow: [.evening: 2],
            stopped: [.afternoon],
            keepAsking: ["magnesium"],
            notYet: ["caffeine": today],
            lastClosedTs: 900,
            lastOpenedTs: 800,
            skippedWorkouts: ["w1"]
        )
        let data = try JSONEncoder().encode(full)
        let decoded = try JSONDecoder().decode(JournalMoment.Memory.self, from: data)
        XCTAssertEqual(decoded, full)
    }

    func testMigrationRunsOnceAndDoesNotOverrideReEnabledMorning() throws {
        let migrated = JournalMoment.migrate(
            existingData: nil, morningEnabled: false, morningShownOn: today, today: today
        )
        XCTAssertTrue(migrated.stopped.contains(.morning))
        XCTAssertEqual(migrated.shownOn[.morning], today)

        // Old shownOn from yesterday is ignored.
        let stale = JournalMoment.migrate(
            existingData: nil, morningEnabled: true, morningShownOn: yesterday, today: today
        )
        XCTAssertFalse(stale.stopped.contains(.morning))
        XCTAssertNil(stale.shownOn[.morning])

        // Once journal.moments exists with morning re-enabled, legacy false does not override it.
        var reEnabled = migrated
        reEnabled.setStopped(.morning, false)
        let data = try JSONEncoder().encode(reEnabled)
        let loaded = JournalMoment.migrate(
            existingData: data, morningEnabled: false, morningShownOn: today, today: today
        )
        XCTAssertFalse(loaded.stopped.contains(.morning))
    }

    func testCatalogueMorningEntryIsNotAskedOnTodayWhenYesterdayIsAnswered() {
        let setting = JournalBehaviourSetting(id: "alcohol", askWhen: JournalAskWhen.morning.rawValue,
                                              active: true, updatedTs: 1)
        let obs = [JournalObservation(day: yesterday, behaviourId: "alcohol", answer: false, scale: nil,
                                      provenance: .wearer)]
        let yPage = emptyPage(day: yesterday, settings: [setting], observations: obs)
        let tPage = emptyPage(day: today, settings: [setting])

        let ask = JournalMoment.due(
            now: at(25, 8), journalDay: today, calendarDay: today,
            pageToday: tPage, pageYesterday: yPage, unrated: nil, effects: [],
            memory: .init(), isBusy: false, hasHistory: true, sleepAnswered: true,
            calendar: calendar
        )
        XCTAssertFalse(ask?.questions.contains { $0.id == "alcohol" } ?? false)
    }
}
