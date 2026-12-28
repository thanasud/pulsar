import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

// The windows that ask by time of day (PLAN_smooth.C.md, C2). The rule is the core's (`JournalMoment.due`); this
// keeps what the wearer did with earlier windows and reads what the rule needs.
//
// Analysis migration required: no. Journal answers and ratings are inputs.

/// One window about to open: what it asks and the pages its answers go to. They are read before it opens, so it
/// has its full height from the first frame.
@MainActor
struct JournalMomentWindow: Identifiable {
    nonisolated let id = UUID()
    let ask: JournalMoment.Ask
    /// By journal day.
    let pages: [String: JournalBookModel]
    /// Opened by the wearer from Today's row: closing it without an answer is not a window left unanswered.
    var byHand = false

    init(ask: JournalMoment.Ask, repo: Repository) async {
        var pages: [String: JournalBookModel] = [:]
        for day in Set(ask.questions.map(\.day)) {
            let model = JournalBookModel()
            await model.open(repo: repo, day: day)
            pages[day] = model
        }
        (self.ask, self.pages) = (ask, pages)
    }
}

@MainActor
final class JournalMomentStore: ObservableObject {
    static let shared = JournalMomentStore()

    nonisolated static let memoryKey = "journal.moments"
    nonisolated private static let ownEntriesKey = "journal.moments.ownEntries"

    @Published private(set) var memory: JournalMoment.Memory
    private let defaults: UserDefaults

    /// Takes the old morning sheet's switch and its last day over once, the first time there is no memory yet.
    init(defaults: UserDefaults = .standard, today: String = Repository.localDayKey(Date())) {
        self.defaults = defaults
        let kept = defaults.data(forKey: Self.memoryKey)
        memory = JournalMoment.migrate(existingData: kept,
                                       morningEnabled: defaults.object(forKey: "journal.morning.enabled") as? Bool,
                                       morningShownOn: defaults.string(forKey: "journal.morning.shownOn"), today: today)
        if kept == nil { save() }
    }

    func update(_ change: (inout JournalMoment.Memory) -> Void) {
        var next = memory
        change(&next)
        guard next != memory else { return }
        memory = next
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(memory) else { return }
        defaults.set(data, forKey: Self.memoryKey)
    }

    // MARK: - The next window

    /// The window due now, ready to open, or nil. `isBusy` is asked after every read, since something else may have
    /// opened meanwhile. Counts as an opening of the app, so a workout is asked about once after it.
    func next(repo: Repository, now: Date = Date(), isBusy: () -> Bool) async -> JournalMomentWindow? {
        let nowTs = Int(now.timeIntervalSince1970)
        // The rule says so too; asked first, because the app opens far more often than a window does.
        if let last = memory.lastShownTs, nowTs - last < JournalMoment.minGapSeconds { return nil }
        guard let store = await repo.storeHandle() else { return nil }
        await releaseOwnEntries(store)
        let reader = repo.storeReader(store)
        let calendarDay = Repository.localDayKey(now)
        let newestNight = await Self.newestNight(reader, upTo: calendarDay)
        let journalDay = JournalBookModel.today(now: now, newestNight: newestNight)
        let yesterday = WeeklyDigestEngine.addDays(journalDay, -1)

        let unrated = await unratedWorkout(repo: repo, store: store, calendarDay: calendarDay, now: now)
        let today = await JournalBook.dayPage(reader: reader, day: journalDay, today: journalDay, languageTag: JournalLanguage.tag)
        let before = await JournalBook.dayPage(reader: reader, day: yesterday, today: journalDay, languageTag: JournalLanguage.tag)
        let recent = await JournalObservations.read(reader: reader, from: WeeklyDigestEngine.addDays(journalDay, -30), to: journalDay)
        let effects = (try? await store.behaviourEffects(window: "all")) ?? []
        let settings = (try? await store.journalBehaviourSettings()) ?? []
        let sleepAnswered = await LivelyMoments.isSleepAnswered(store: store, day: yesterday, wakeDay: calendarDay)
        let coffee = await Self.caffeineLogged(store: store, day: journalDay, now: now)

        let busy = isBusy()
        let ask = JournalMoment.due(
            now: now, journalDay: journalDay, calendarDay: calendarDay, pageToday: today, pageYesterday: before,
            unrated: unrated, effects: effects, memory: memory, isBusy: busy,
            hasHistory: recent.contains { $0.provenance == .wearer }, sleepAnswered: sleepAnswered,
            caffeineLoggedToday: coffee, nightStored: (newestNight ?? "") >= calendarDay,
            sleepQualitySwitchedOff: settings.contains { $0.id == LivelyMoments.sleepScale && !$0.active })
        // `recordOpened` is stamped by the caller (`SelfOpeningWindows`) once it confirms nothing else is open.
        guard let ask else { return nil }
        return await JournalMomentWindow(ask: ask, repo: repo)
    }

    // MARK: - Coffee on Today

    /// The journal day coffee is still open for (`JournalMoment.coffeeOpen`), with its page to answer on, or nil.
    func openCoffee(repo: Repository, now: Date = Date()) async -> JournalBookModel? {
        guard let store = await repo.storeHandle() else { return nil }
        let reader = repo.storeReader(store)
        let newestNight = await Self.newestNight(reader, upTo: Repository.localDayKey(now))
        let day = JournalBookModel.today(now: now, newestNight: newestNight)
        guard let minute = JournalBook.minuteOfDay(for: now, journalDay: day) else { return nil }
        let model = JournalBookModel()
        await model.open(repo: repo, day: day)
        let recent = await JournalObservations.read(reader: reader, from: WeeklyDigestEngine.addDays(day, -30), to: day)
        let logged = await Self.caffeineLogged(store: store, day: day, now: now)
        guard let page = model.page, JournalMoment.coffeeOpen(
            page: page, memory: memory, caffeineLogged: logged,
            hasHistory: recent.contains { $0.provenance == .wearer }, minuteOfDay: minute) else { return nil }
        return model
    }

    /// "No" writes the answer a window's "No" writes and drops a "Not yet" of before, or the evening would ask again.
    func answerNoCoffee(_ model: JournalBookModel) async -> Bool {
        guard await model.answer("caffeine", yes: false).value else { return false }
        update { $0.notYet["caffeine"] = nil }
        return true
    }

    /// The question window with the coffee question alone, where the cups are entered.
    func coffeeWindow(day: String, repo: Repository, now: Date = Date()) async -> JournalMomentWindow {
        let minute = JournalBook.minuteOfDay(for: now, journalDay: day) ?? 0
        let question = JournalMoment.Question(
            id: "caffeine", day: day,
            kind: .cups(presetId: JournalMoment.coffeePresetId, mg: JournalMoment.coffeePresetMg))
        var window = await JournalMomentWindow(
            ask: .init(slot: minute >= 1260 ? .evening : .afternoon, day: day, content: .questions([question])),
            repo: repo)
        window.byHand = true
        return window
    }

    /// The newest stored night up to today, by its wake day. Read here because `Repository.days` can still be the
    /// list from before the night came off the strap.
    private static func newestNight(_ reader: StoreReader, upTo day: String) async -> String? {
        let from = WeeklyDigestEngine.addDays(day, -1)
        let rows = await reader.unionDailyMetrics(from: from, to: day)
            + (await reader.unionComputedDailyMetrics(from: from, to: day))
        return rows.filter { $0.totalSleepMin != nil }.map(\.day).max()
    }

    /// Whether any caffeine is known for `day`: a journal answer, the caffeine log and Apple Health, or a food entry.
    private static func caffeineLogged(store: WhoopStore, day: String, now: Date) async -> Bool {
        if logged(CaffeineLogStore.shared.allIntakes, on: day, now: now) { return true }
        let events = (try? await store.journalEvents(from: day, to: day, behaviourId: "caffeine")) ?? []
        if events.contains(where: \.answer) { return true }
        let food = (try? await store.foodLogEntries(from: day, to: day)) ?? []
        return food.contains { ($0.totals[FoodNutrient.caffeineMg.rawValue] ?? 0) > 0 }
    }

    nonisolated static func logged(_ intakes: [CaffeineIntake], on day: String, now: Date) -> Bool {
        guard let midnight = StoreReader.localDay(fromKey: day) else { return false }
        let start = Calendar.current.date(byAdding: .hour, value: JournalBook.logicalDayRolloverHour, to: midnight) ?? midnight
        return intakes.contains { $0.at >= start && $0.at <= now }
    }

    /// The latest finished session without a rating, leaving out those the wearer skipped.
    private func unratedWorkout(repo: Repository, store: WhoopStore, calendarDay: String,
                                now: Date) async -> JournalMoment.WorkoutAsk? {
        let nowTs = Int(now.timeIntervalSince1970), from = nowTs - 2 * 86_400
        let skipped = memory.skippedWorkouts
        let sessions = await repo.trainingSessions(from: from, to: nowTs).sessions.filter { !skipped.contains($0.id) }
        guard !sessions.isEmpty,
              let ask = TrainingGuidanceReader.ratingToAsk(
                sessions: sessions, ratings: await SessionRPEEntry.read(store: store, from: from, to: nowTs),
                today: calendarDay, offset: TimeZone.current.secondsFromGMT(for: now), now: nowTs),
              let row = sessions.first(where: { $0.id == ask.sessionId })?.row else { return nil }
        let parts = ask.sessionId.hasPrefix(WhoopStore.workoutPartsSessionPrefix) ? await repo.workoutParts(of: row) : [row]
        return JournalMoment.WorkoutAsk(
            sessionId: ask.sessionId, sport: ask.sport, startTs: ask.startTs, endTs: ask.endTs, durationS: ask.durationS,
            parts: parts.map { .init(startTs: $0.startTs, endTs: $0.endTs) }, editable: ask.editable)
    }

    /// The stored workout behind `ask`, as the workout editor takes it.
    func storedWorkout(_ ask: JournalMoment.WorkoutAsk, repo: Repository) async -> WorkoutRow? {
        await repo.canonicalTrainingSession(containingStartTs: ask.startTs)?.components
            .first { $0.row.startTs == ask.startTs && $0.row.sport == ask.sport }?.row
    }

    /// Until "When to ask" could be chosen, every own entry not set to the evening was stored as "morning". That was
    /// never the wearer's choice, and now it would keep the entry out of the other windows, so it is taken back once.
    func releaseOwnEntries(_ store: WhoopStore) async {
        guard !defaults.bool(forKey: Self.ownEntriesKey),
              let settings = try? await store.journalBehaviourSettings() else { return }
        for own in settings where own.custom && own.askWhen == JournalAskWhen.morning.rawValue {
            do { try await JournalBook.updateSetting(store: store, id: own.id) { $0.askWhen = nil } } catch { return }
        }
        defaults.set(true, forKey: Self.ownEntriesKey)
    }
}
