import XCTest
@testable import StrandCore
import WhoopStore

final class JournalBookTests: XCTestCase {

    private let today = "2026-12-07"
    private let yesterday = "2026-12-06"

    private func reader(_ store: WhoopStore) -> StoreReader {
        StoreReader(store: store, activeDeviceId: "my-whoop", registeredWhoopIds: [])
    }

    /// Settings with these questions turned on.
    private func on(_ ids: String...) -> [JournalBehaviourSetting] {
        ids.map { JournalBehaviourSetting(id: $0, active: true, updatedTs: 1) }
    }

    func testOnlyTheDayCheckAndTheChosenQuestionsAreAsked() {
        let fresh = JournalBook.entries(settings: [], languageTag: "de")
        XCTAssertEqual(Set(fresh.filter(\.active).map(\.id)), Set(JournalBehaviourCatalog.dayCheck))
        let chosen = JournalBook.entries(settings: on("sauna"), languageTag: "de")
        XCTAssertEqual(Set(chosen.filter(\.active).map(\.id)), Set(JournalBehaviourCatalog.dayCheck + ["sauna"]))
        let mood = fresh.first { $0.id == "mood" }!
        XCTAssertEqual(mood.steps.count, 5)
        XCTAssertFalse(mood.steps[0].emoji.isEmpty)
        XCTAssertEqual(fresh.first { $0.id == "caffeine" }?.name, JournalBehaviourNames.name("caffeine", languageTag: "de"))
    }

    /// An answer given elsewhere (the food page, an import) does not bring its question back.
    func testAnAnswerAloneDoesNotTurnAQuestionOn() async throws {
        let store = try await WhoopStore.inMemory()
        try await JournalBook.answer(store: store, day: yesterday, id: "caffeine", answer: true)
        let page = await JournalBook.dayPage(reader: reader(store), day: today, today: today, languageTag: "en")
        XCTAssertTrue(page.groups.isEmpty)
        XCTAssertEqual(page.dayCheck.map(\.id), JournalBehaviourCatalog.dayCheck)
        let logged = await JournalBook.dayPage(reader: reader(store), day: yesterday, today: today, languageTag: "en")
        XCTAssertEqual(logged.groups.flatMap(\.rows).map(\.id), ["caffeine"], "its own day still shows it")
    }

    func testAFeltScaleIsListedInItsCategoryNotInTheDayCheck() {
        let entries = JournalBook.entries(settings: on("sleep_quality_felt", "muscle_soreness"), languageTag: "en")
        let page = JournalBook.page(day: yesterday, today: today, observations: [], entries: entries)
        XCTAssertEqual(page.dayCheck.map(\.id), JournalBehaviourCatalog.dayCheck)
        let sleep = page.groups.first { $0.category == JournalBehaviourCategory.sleepEvening.rawValue }
        XCTAssertEqual(sleep?.rows.contains { $0.id == "sleep_quality_felt" }, true)
        XCTAssertEqual(entries.first { $0.id == "muscle_soreness" }?.steps.count, 5)
        XCTAssertEqual(page.groups.flatMap(\.rows).first { $0.id == "sleep_quality_felt" }?.state, "open",
                       "a felt scale is never suggested")
    }

    func testPageOrdersDayCheckGroupsAndMostlySameAndNeverSuggestsFeelings() {
        let entries = JournalBook.entries(settings: on("single", "magnesium"), languageTag: "en")
        let observations = [
            JournalObservation(day: yesterday, behaviourId: "magnesium", answer: true, amount: 300, unit: "mg",
                               provenance: .wearer),
            JournalObservation(day: yesterday, behaviourId: "mood", answer: nil, scale: 4, provenance: .wearer),
            JournalObservation(day: yesterday, behaviourId: "single", answer: true, provenance: .wearer),
        ]
        let page = JournalBook.page(day: today, today: today, observations: observations, entries: entries)
        XCTAssertEqual(page.dayCheck.map(\.id), ["mood", "tension", "energy"])
        XCTAssertTrue(page.dayCheck.allSatisfy { $0.state == "open" }, "a feeling is never prefilled")
        let magnesium = page.groups.flatMap(\.rows).first { $0.id == "magnesium" }
        XCTAssertEqual(magnesium?.state, "suggested")
        XCTAssertEqual(magnesium?.basis, "yesterday")
        XCTAssertEqual(magnesium?.amount, 300)
        XCTAssertEqual(page.mostlySame.map(\.id), ["single"])
        XCTAssertEqual(page.mostlySame.first?.state, "suggested")
        XCTAssertTrue(page.canEdit)
        XCTAssertEqual(page.answered, 0)
        let order = page.groups.map(\.category)
        XCTAssertEqual(order, JournalBehaviourCategory.displayOrder.map(\.rawValue).filter(order.contains))
    }

    /// The morning sheet opens once a morning while yesterday still asks something, never for a new wearer.
    func testMorningSheetOpensOnceWhileYesterdayAsks() {
        let entries = JournalBook.entries(settings: [], languageTag: "en")
        let open = JournalBook.page(day: yesterday, today: today, observations: [], entries: entries)
        XCTAssertTrue(JournalBook.morningDue(yesterday: open, today: today, shownOn: nil, hour: 7, hasHistory: true))
        XCTAssertFalse(JournalBook.morningDue(yesterday: open, today: today, shownOn: today, hour: 7, hasHistory: true))
        XCTAssertFalse(JournalBook.morningDue(yesterday: open, today: today, shownOn: nil, hour: 15, hasHistory: true))
        XCTAssertFalse(JournalBook.morningDue(yesterday: open, today: today, shownOn: nil, hour: 7, hasHistory: false))
        let answered = open.dayCheck.map {
            JournalObservation(day: yesterday, behaviourId: $0.id, answer: nil, scale: 3, provenance: .wearer)
        } + open.groups.flatMap(\.rows).map {
            JournalObservation(day: yesterday, behaviourId: $0.id, answer: false, provenance: .wearer)
        }
        let done = JournalBook.page(day: yesterday, today: today, observations: answered, entries: entries)
        XCTAssertFalse(JournalBook.morningDue(yesterday: done, today: today, shownOn: nil, hour: 7, hasHistory: true))
    }

    func testWritesCountOnlyOnceConfirmed() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertJournalBehaviourSettings(on("magnesium", "caffeine", "muscle_soreness"))
        try await JournalBook.answer(store: store, day: yesterday, id: "magnesium", answer: true, amount: 300, unit: "mg",
                                     minuteOfDay: 21 * 60)
        var page = await JournalBook.dayPage(reader: reader(store), day: today, today: today, languageTag: "en")
        XCTAssertEqual(page.groups.flatMap(\.rows).first { $0.id == "magnesium" }?.state, "suggested")

        let confirmed = try await JournalBook.confirmSuggestions(store: store, page: page)
        XCTAssertGreaterThanOrEqual(confirmed, 1)
        let noes = try await JournalBook.restNo(store: store,
                                                page: await JournalBook.dayPage(reader: reader(store), day: today,
                                                                                today: today, languageTag: "en"))
        XCTAssertGreaterThan(noes, 0)
        page = await JournalBook.dayPage(reader: reader(store), day: today, today: today, languageTag: "en")
        let magnesium = page.groups.flatMap(\.rows).first { $0.id == "magnesium" }
        XCTAssertEqual(magnesium?.state, "answered")
        XCTAssertEqual(magnesium?.basis, "yesterday")
        XCTAssertEqual(magnesium?.minuteOfDay, 21 * 60)
        XCTAssertTrue(page.dayCheck.allSatisfy { $0.state == "open" }, "the rest-no leaves the feelings")
        let felt = page.groups.flatMap(\.rows).filter { $0.id == "muscle_soreness" }
        XCTAssertEqual(felt.map(\.state), ["open"], "and a felt scale in a category")
        let empty = try await store.journalEvents(from: today, to: today, behaviourId: "muscle_soreness")
        XCTAssertTrue(empty.isEmpty, "a scale without a step is not stored")
        XCTAssertTrue(page.groups.flatMap(\.rows).filter { $0.id != "muscle_soreness" }.allSatisfy { $0.state == "answered" })

        // A changed answer replaces the earlier one; a second intake adds to it.
        try await JournalBook.answer(store: store, day: today, id: "caffeine", answer: false)
        try await JournalBook.add(store: store, day: today, id: "caffeine", amount: 80, unit: "mg", minuteOfDay: 9 * 60)
        try await JournalBook.add(store: store, day: today, id: "caffeine", amount: 60, unit: "mg", minuteOfDay: 14 * 60)
        let caffeine = try await store.journalEvents(from: today, to: today, behaviourId: "caffeine")
        XCTAssertEqual(caffeine.count, 2)
        XCTAssertTrue(caffeine.allSatisfy(\.answer))
    }

    func testIntakesAreListedChangedAndRemovedOneByOne() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertJournalBehaviourSettings(on("magnesium"))
        try await JournalBook.answer(store: store, day: today, id: "magnesium", answer: true)
        var list = try await JournalBook.intakes(store: store, day: today)["magnesium"] ?? []
        XCTAssertEqual(list.count, 1)
        XCTAssertNil(list[0].amount, "a plain yes is one intake without details")

        // The plain yes gets its details in place, then a second intake joins it.
        try await JournalBook.updateIntake(store: store, id: list[0].id, amount: 300, unit: "mg", minuteOfDay: 21 * 60,
                                           durationMinutes: nil)
        try await JournalBook.add(store: store, day: today, id: "magnesium", amount: 200, unit: "mg", minuteOfDay: 8 * 60)
        list = try await JournalBook.intakes(store: store, day: today)["magnesium"] ?? []
        XCTAssertEqual(list.map(\.amount), [200, 300], "in the order of the day")
        XCTAssertEqual(list.map(\.minuteOfDay), [8 * 60, 21 * 60])
        var page = await JournalBook.dayPage(reader: reader(store), day: today, today: today, languageTag: "en")
        var row = page.groups.flatMap(\.rows).first { $0.id == "magnesium" }
        XCTAssertEqual(row?.count, 2)
        XCTAssertEqual(row?.amount, 500)

        // A sauna keeps its start and its minutes.
        try await JournalBook.answer(store: store, day: today, id: "sauna", answer: true, minuteOfDay: 18 * 60,
                                     durationMinutes: 20)
        let sauna = try await JournalBook.intakes(store: store, day: today)["sauna"]?.first
        XCTAssertEqual(sauna?.minuteOfDay, 18 * 60)
        XCTAssertEqual(sauna?.durationMinutes, 20)

        // Removing one leaves the other; removing the last opens the day again.
        try await JournalBook.removeIntake(store: store, id: list[0].id)
        page = await JournalBook.dayPage(reader: reader(store), day: today, today: today, languageTag: "en")
        row = page.groups.flatMap(\.rows).first { $0.id == "magnesium" }
        XCTAssertEqual(row?.count, 1)
        XCTAssertEqual(row?.amount, 300)
        try await JournalBook.removeIntake(store: store, id: list[1].id)
        page = await JournalBook.dayPage(reader: reader(store), day: today, today: today, languageTag: "en")
        XCTAssertNotEqual(page.groups.flatMap(\.rows).first { $0.id == "magnesium" }?.state, "answered")
    }

    func testOwnEntryReusesACatalogueNameAndOtherwiseCreatesOne() async throws {
        let store = try await WhoopStore.inMemory()
        let reused = try await JournalBook.create(
            store: store, own: .init(name: "Sauna", category: "movement", captures: [], unit: nil, section: "daily",
                                     askWhen: "morning"), languageTag: "en")
        XCTAssertEqual(reused, "sauna")
        let own = try await JournalBook.create(
            store: store, own: .init(name: "Nasal strip", category: "sleepEvening", captures: ["time"], unit: nil,
                                     section: "daily", askWhen: "evening"), languageTag: "en")
        XCTAssertTrue(own.hasPrefix("custom."))
        let entries = JournalBook.entries(settings: try await store.journalBehaviourSettings(), languageTag: "en")
        let entry = try XCTUnwrap(entries.first { $0.id == own })
        XCTAssertEqual(entry.name, "Nasal strip")
        XCTAssertEqual(entry.captures, ["time"])
        XCTAssertTrue(entry.active)
    }

    func testUnsortedWordingsAndDeciding() async throws {
        let unknown = JournalObservations.unknownKey(for: "Walked the dog?")
        let obs = [
            JournalObservation(day: "2026-12-01", behaviourId: unknown, answer: true, provenance: .imported),
            JournalObservation(day: "2026-12-02", behaviourId: unknown, answer: false, provenance: .imported),
        ]
        XCTAssertEqual(JournalBook.unsorted(obs), [.init(wording: "Walked the dog?", answers: 2, lastDay: "2026-12-02")])
        let store = try await WhoopStore.inMemory()
        try await JournalBook.decide(store: store, wording: "Walked the dog?", behaviourId: "outdoors")
        let resolver = await JournalAnswers.resolver(store: store)
        XCTAssertEqual(resolver.resolve("Walked the dog?"), .behaviour("outdoors", nil))
    }

    func testTidyUpSortsSeveralWordingsAtOnce() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertJournal([
            JournalEntry(day: "2026-12-01", question: "Walked the dog?", answeredYes: true, notes: nil),
            JournalEntry(day: "2026-12-01", question: "Dog walk done?", answeredYes: true, notes: nil),
            JournalEntry(day: "2026-12-01", question: "Watered plants?", answeredYes: true, notes: nil),
            JournalEntry(day: "2026-12-01", question: "Fed the cat?", answeredYes: false, notes: nil),
        ], deviceId: "my-whoop")
        var obs = await JournalObservations.read(reader: reader(store), from: "2026-12-01", to: today)
        XCTAssertEqual(JournalBook.unsorted(obs).count, 4)

        try await JournalBook.decide(store: store, wordings: ["Watered plants?", "Fed the cat?"], behaviourId: nil)
        let own = try await JournalBook.create(
            store: store, own: .init(name: "Dog walk", category: "movement", captures: [], unit: nil, section: "daily",
                                     askWhen: "morning"),
            fromWordings: ["Walked the dog?", "Dog walk done?"], languageTag: "en")
        obs = await JournalObservations.read(reader: reader(store), from: "2026-12-01", to: today)
        XCTAssertTrue(JournalBook.unsorted(obs).isEmpty)
        let walk = try XCTUnwrap(obs.first { $0.behaviourId == own })
        XCTAssertEqual(walk.answer, true)
        XCTAssertEqual(Set(walk.wordings), ["Walked the dog?", "Dog walk done?"], "both wordings fold into one answer")
    }

    func testReleasingAWordingSendsItBackToTheTidyUpEvenFromTheTable() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertJournal([
            JournalEntry(day: "2026-12-01", question: "Koffein konsumiert?", answeredYes: true, notes: nil),
            JournalEntry(day: "2026-12-02", question: "Koffein konsumiert?", answeredYes: false, notes: nil),
        ], deviceId: "my-whoop")
        var obs = await JournalObservations.read(reader: reader(store), from: "2026-12-01", to: today)
        let asked = JournalBook.askedAs(obs, resolver: JournalWordingResolver.latest)["caffeine"]
        XCTAssertEqual(asked?.map(\.wording), ["Koffein konsumiert?"])
        XCTAssertEqual(asked?.first?.origin, .table)
        XCTAssertEqual(asked?.first?.answers, 2)

        try await JournalBook.release(store: store, wording: "Koffein konsumiert?")
        obs = await JournalObservations.read(reader: reader(store), from: "2026-12-01", to: today)
        XCTAssertNil(obs.first { $0.behaviourId == "caffeine" }, "nothing counts as caffeine any more")
        XCTAssertEqual(JournalBook.unsorted(obs).map(\.wording), ["Koffein konsumiert?"])
        XCTAssertNil(JournalBook.askedAs(obs, resolver: JournalWordingResolver.latest)["caffeine"])

        try await JournalBook.decide(store: store, wording: "Koffein konsumiert?", behaviourId: "caffeine")
        obs = await JournalObservations.read(reader: reader(store), from: "2026-12-01", to: today)
        XCTAssertEqual(JournalBook.askedAs(obs, resolver: JournalWordingResolver.latest)["caffeine"]?.first?.origin, .user)
    }

    func testMergingCountsAnswersUnderTheSurvivorAndSplittingUndoesIt() async throws {
        let store = try await WhoopStore.inMemory()
        let coffee = try await JournalBook.create(
            store: store, own: .init(name: "Coffee cups", category: "drinks", captures: ["amount"], unit: "mg",
                                     section: "daily", askWhen: "morning"), languageTag: "en")
        let at = Date(timeIntervalSince1970: 1_764_576_000) // 2025-12-01, mid-morning in most zones
        let day = StoreReader.localDayKey(at)
        try await JournalBook.answer(store: store, day: day, id: coffee, answer: true, amount: 80, unit: "mg")
        try await JournalBook.answer(store: store, day: day, id: "caffeine", answer: true, amount: 100, unit: "mg")

        try await JournalBook.merge(store: store, coffee, into: "caffeine")
        var obs = await JournalObservations.read(reader: reader(store), from: day, to: day)
        XCTAssertNil(obs.first { $0.behaviourId == coffee })
        XCTAssertEqual(obs.first { $0.behaviourId == "caffeine" }?.amount, 180, "own intakes add up")
        var entries = JournalBook.entries(settings: try await store.journalBehaviourSettings(), languageTag: "en")
        let merged = try XCTUnwrap(entries.first { $0.id == coffee })
        XCTAssertTrue(merged.archived)
        XCTAssertEqual(merged.mergedInto, "caffeine")

        // A merge into the merged entry itself is refused instead of making a loop.
        try await JournalBook.merge(store: store, "caffeine", into: coffee)
        let caffeineSetting = try await store.journalBehaviourSettings().first { $0.id == "caffeine" }
        XCTAssertNil(caffeineSetting?.mergedInto)

        try await JournalBook.split(store: store, coffee)
        obs = await JournalObservations.read(reader: reader(store), from: day, to: day)
        XCTAssertEqual(obs.first { $0.behaviourId == coffee }?.amount, 80)
        XCTAssertEqual(obs.first { $0.behaviourId == "caffeine" }?.amount, 100)
        entries = JournalBook.entries(settings: try await store.journalBehaviourSettings(), languageTag: "en")
        XCTAssertEqual(entries.first { $0.id == coffee }?.archived, false)
        XCTAssertEqual(entries.first { $0.id == coffee }?.active, true)
    }

    func testNewInCatalogueShowsOnceForAnExistingWearerOnly() async throws {
        let fresh = try await WhoopStore.inMemory()
        var n = await JournalBook.newInCatalogueCount(store: fresh, settings: [], answered: [])
        XCTAssertEqual(n, 0, "a new wearer starts on the current catalogue")
        n = await JournalBook.newInCatalogueCount(store: fresh, settings: [], answered: ["caffeine"])
        XCTAssertEqual(n, 0, "and is not told later either")

        let existing = try await WhoopStore.inMemory()
        let settings = [JournalBehaviourSetting(id: "glycine", active: true, updatedTs: 1)]
        n = await JournalBook.newInCatalogueCount(store: existing, settings: settings, answered: ["caffeine"])
        XCTAssertEqual(n, JournalBehaviourCatalog.newInGeneration2.count - 1, "what is already on is not offered")
        try await JournalBook.catalogueSeen(store: existing)
        n = await JournalBook.newInCatalogueCount(store: existing, settings: settings, answered: ["caffeine"])
        XCTAssertEqual(n, 0)
    }

    func testTheMoodRatingKeepsTheMoodSeriesInStep() async throws {
        let store = try await WhoopStore.inMemory()
        let d = "2026-12-07"
        try await JournalBook.answer(store: store, day: d, id: "mood", answer: true, scale: 4)
        var series = try await store.metricSeries(deviceId: "noop-mood", key: "mood", from: d, to: d)
        XCTAssertEqual(series.map(\.value), [4])
        try await JournalBook.answer(store: store, day: d, id: "mood", answer: true, scale: 2)
        series = try await store.metricSeries(deviceId: "noop-mood", key: "mood", from: d, to: d)
        XCTAssertEqual(series.map(\.value), [2])
        let ids = try await store.journalEvents(from: d, to: d, behaviourId: "mood").map(\.id)
        try await JournalBook.remove(store: store, eventIds: ids)
        series = try await store.metricSeries(deviceId: "noop-mood", key: "mood", from: d, to: d)
        XCTAssertTrue(series.isEmpty)
    }

    func testAnswersByNameResolveFeelingsAndOwnEntries() async throws {
        let store = try await WhoopStore.inMemory()
        let d = "2026-12-07"
        let wording = JournalWordingTable.entries.first { $0.target.behaviourId == "alcohol" }!.wording
        try await JournalBook.answer(store: store, day: d, named: wording, answer: true, amount: 2)
        try await JournalBook.answer(store: store, day: d, named: "tension.high", answer: true)
        try await JournalBook.answer(store: store, day: d, named: "Walked the dog", answer: true)
        try await JournalBook.answer(store: store, day: d, named: "sauna", answer: true)
        let events = try await store.journalEvents(from: d, to: d)
        XCTAssertEqual(events.first { $0.behaviourId == "alcohol" }?.amount, 2)
        XCTAssertEqual(events.first { $0.behaviourId == "tension" }?.scale, 4)
        XCTAssertTrue(events.contains { $0.behaviourId == "sauna" }, "a catalogue name in any language")
        let own = JournalAdoption.customId(for: "Walked the dog")
        XCTAssertTrue(events.contains { $0.behaviourId == own })
        let settings = try await store.journalBehaviourSettings()
        XCTAssertEqual(settings.first { $0.id == own }?.nameOverride, "Walked the dog")

        try await JournalBook.clear(store: store, day: d, named: wording)
        let left = try await store.journalEvents(from: d, to: d)
        XCTAssertFalse(left.contains { $0.behaviourId == "alcohol" })
        XCTAssertEqual(left.count, 3)
    }

    func testAskWhenSetDistinguishesUnsetFromExplicitMorningAndAnyTime() {
        let unset = JournalBook.entries(settings: [], languageTag: "en").first { $0.id == "caffeine" }!
        XCTAssertNil(unset.askWhenSet)
        XCTAssertEqual(unset.askWhen, JournalAskWhen.morning.rawValue)

        let explicit = JournalBook.entries(
            settings: [
                JournalBehaviourSetting(id: "caffeine", askWhen: JournalAskWhen.morning.rawValue, active: true, updatedTs: 1),
                JournalBehaviourSetting(id: "alcohol", askWhen: JournalAskWhen.anyTime.rawValue, active: true, updatedTs: 1),
            ],
            languageTag: "en"
        )
        XCTAssertEqual(explicit.first { $0.id == "caffeine" }?.askWhenSet, JournalAskWhen.morning.rawValue)
        XCTAssertEqual(explicit.first { $0.id == "alcohol" }?.askWhenSet, JournalAskWhen.anyTime.rawValue)
    }

    func testMinuteOfDayCountsFromJournalDayMidnightIncludingAfterMidnight() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 7, minute: 15))!
        let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 21, minute: 0))!
        let afterMidnight = cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 0, minute: 30))!
        XCTAssertEqual(JournalBook.minuteOfDay(for: morning, journalDay: "2026-12-24", calendar: cal), 435)
        XCTAssertEqual(JournalBook.minuteOfDay(for: evening, journalDay: "2026-12-24", calendar: cal), 1260)
        XCTAssertEqual(JournalBook.minuteOfDay(for: afterMidnight, journalDay: "2026-12-24", calendar: cal), 1470)
        XCTAssertNil(JournalBook.minuteOfDay(for: afterMidnight, journalDay: "bad-day", calendar: cal))
    }

    func testSetCupsReplacesOnlyMomentCoffeeKeysAndTimesOnlyLastCup() async throws {
        let store = try await WhoopStore.inMemory()
        let d = "2026-12-07"
        let midnight = Int(StoreReader.localDay(fromKey: d)!.timeIntervalSince1970)
        let now = Date(timeIntervalSince1970: TimeInterval(midnight + 13 * 3600))

        // Unrelated manual row and caffeine-log row must survive.
        try await JournalBook.logIntake(store: store, key: "caffeine-log:abc", id: "caffeine",
                                        at: Date(timeIntervalSince1970: TimeInterval(midnight + 8 * 3600)),
                                        amount: 60, unit: "mg", now: now)
        try await JournalBook.add(store: store, day: d, id: "caffeine", amount: 40, unit: "mg",
                                  minuteOfDay: 10 * 60, now: now)

        try await JournalBook.setCups(store: store, day: d, count: 3, lastMinuteOfDay: 12 * 60, now: now)
        var events = try await store.journalEvents(from: d, to: d, behaviourId: "caffeine")
        var moment = events.filter { $0.externalId?.hasPrefix("moment-coffee:\(d):") == true }
            .sorted { ($0.externalId ?? "") < ($1.externalId ?? "") }
        XCTAssertEqual(moment.map(\.externalId), ["moment-coffee:\(d):1", "moment-coffee:\(d):2", "moment-coffee:\(d):3"])
        XCTAssertNil(moment[0].ts)
        XCTAssertNil(moment[1].ts)
        XCTAssertEqual(moment[2].ts, midnight + 12 * 3600)
        XCTAssertTrue(moment.allSatisfy { $0.amount == 80 && $0.unit == "mg" })

        // Shrinking to 1 replaces the 3 moment-coffee rows and keeps the others.
        try await JournalBook.setCups(store: store, day: d, count: 1, lastMinuteOfDay: 9 * 60, now: now)
        events = try await store.journalEvents(from: d, to: d, behaviourId: "caffeine")
        moment = events.filter { $0.externalId?.hasPrefix("moment-coffee:\(d):") == true }
        XCTAssertEqual(moment.map(\.externalId), ["moment-coffee:\(d):1"])
        XCTAssertEqual(moment[0].ts, midnight + 9 * 3600)
        XCTAssertEqual(events.count, 3)

        // Count 0 clears only moment-coffee rows.
        try await JournalBook.setCups(store: store, day: d, count: 0, lastMinuteOfDay: nil, now: now)
        events = try await store.journalEvents(from: d, to: d, behaviourId: "caffeine")
        XCTAssertTrue(events.filter { $0.externalId?.hasPrefix("moment-coffee:\(d):") == true }.isEmpty)
        XCTAssertEqual(events.count, 2)
    }
}
