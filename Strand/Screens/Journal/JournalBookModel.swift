import Foundation
import StrandCore
import WhoopStore
import StrandAnalytics

/// The journal page's state on Apple (journal plan 2026-12-07, section G). Every rule lives in the core
/// (`JournalBook`, `JournalInsights`, `JournalCleanup`); this holds what the screen shows and runs the writes.
///
/// Analysis migration required: no. Inputs only.
@MainActor
final class JournalBookModel: ObservableObject {
    /// How many days back the page can be filled in (the core's `canEdit` says the same for each page).
    static let daysBack = 3

    @Published private(set) var page: JournalBook.DayPage?
    /// Each yes of the shown day one by one, so two magnesiums at two times stay two.
    @Published private(set) var intakes: [String: [JournalBook.Intake]] = [:]
    @Published private(set) var stacks: [JournalStack] = []
    @Published private(set) var hints: [JournalInsights.Hint] = []
    @Published private(set) var progress: [JournalInsights.Progress] = []
    @Published private(set) var unsorted: [JournalBook.Unsorted] = []
    /// Every wording each entry was asked as, by entry id.
    @Published private(set) var askedAs: [String: [JournalBook.AskedAs]] = [:]
    /// What to add, at most two, kept for the week they were made in.
    @Published private(set) var suggestions: [JournalSuggestions.Suggestion] = []
    /// The asked entries, least difference first, for "too many questions".
    @Published private(set) var leastDifference: [String] = []
    @Published private(set) var busy = false
    /// The stored effects the cards show: the last 90 days, or all days when those hold nothing to show.
    @Published private(set) var effects: [BehaviourEffectRow] = []
    /// The last seven days in a few figures, for the weekly look on Sundays.
    @Published private(set) var week: JournalInsights.WeekSummary?
    /// Counts the writes, so a screen that derives something from the journal knows when to catch up.
    @Published private(set) var revision = 0

    private(set) var day = ""
    private var repo: Repository?

    /// The page's entries by id, built once per load. This used to be a computed property, so every row, scale and
    /// hint that looked up its entry rebuilt the whole dictionary over the full catalogue on each render of the page.
    private(set) var entries: [String: JournalBook.Entry] = [:]

    /// The day of the newest stored night, by its wake day. Kept by `Repository.days`.
    static var newestNight: String?

    /// Today's journal day: the evening goes on after midnight until the wearer has slept.
    static var today: String { today(now: Date(), newestNight: newestNight) }

    /// Before 04:00 it is always still the evening. From 04:00 the new day starts with its stored night, and at
    /// 07:00 at the latest, so a morning whose night is not read from the strap yet opens on the right day too.
    nonisolated static func today(now: Date, newestNight: String?) -> String {
        let evening = Repository.logicalDayKey(now, rolloverHour: 7)
        let calendarDay = Repository.localDayKey(now)
        guard evening != calendarDay, Repository.logicalDayKey(now) == calendarDay,
              let newestNight, newestNight >= calendarDay else { return evening }
        return calendarDay
    }

    /// Opens a day: the day's own part first, so the page is there at once, then the part read over the whole
    /// history (effects, hints, wordings, the week), which a day switch reuses while nothing was written.
    func load(repo: Repository, day: String) async {
        self.repo = repo
        self.day = day
        guard await loadDay() else { return }
        let key = HistoryKey(today: Self.today, revision: revision, refreshSeq: repo.refreshSeq)
        guard key != historyKey else { return }
        historyTask?.cancel()
        await loadHistory(key: key)
    }

    /// The day's own part: its rows, intakes and sets. Cheap: the core reads the last 90 days for it.
    @discardableResult
    private func loadDay() async -> Bool {
        guard let repo, let store = await repo.storeHandle() else { return false }
        let day = day
        let loaded = await Self.readDay(store: store, reader: repo.storeReader(store), day: day, today: Self.today,
                                        languageTag: JournalLanguage.tag, stored: Self.storedSuggestions())
        // A later load for another day (a quick tap on the day pills) already moved the page on.
        guard self.day == day else { return false }
        applyDay(loaded)
        return true
    }

    /// The history part, read off the main actor and published in one step.
    private func loadHistory(key: HistoryKey) async {
        guard let repo, let store = await repo.storeHandle(), let page else { return }
        let history = await Self.readHistory(store: store, reader: repo.storeReader(store), page: page,
                                             today: key.today)
        guard !Task.isCancelled else { return }
        applyHistory(history)
        historyKey = key
    }

    /// After a write the history part follows in the background, once the taps pause: filling in a day is a run
    /// of taps, and each one used to wait for two reads of the whole journal before the page answered.
    private func scheduleHistory() {
        guard let repo else { return }
        historyTask?.cancel()
        historyTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.loadHistory(key: HistoryKey(today: Self.today, revision: self.revision,
                                                   refreshSeq: repo.refreshSeq))
        }
    }

    private struct HistoryKey: Equatable { let today: String; let revision: Int; let refreshSeq: Int }
    private var historyKey: HistoryKey?
    private var historyTask: Task<Void, Never>?
    /// Every stored effect, kept from the last history read so a day's "least difference" needs no new read.
    private var allEffects: [BehaviourEffectRow] = []

    /// What one day shows of its own.
    private struct LoadedDay: Sendable {
        var page: JournalBook.DayPage
        var intakes: [String: [JournalBook.Intake]]
        var stacks: [JournalStack]
        var suggestions: [JournalSuggestions.Suggestion]
    }

    /// What is read over the whole journal history.
    private struct LoadedHistory: Sendable {
        var hints: [JournalInsights.Hint]
        var all: [BehaviourEffectRow]
        var effects: [BehaviourEffectRow]
        var progress: [JournalInsights.Progress]
        var unsorted: [JournalBook.Unsorted]
        var askedAs: [String: [JournalBook.AskedAs]]
        var week: JournalInsights.WeekSummary?
    }

    private nonisolated static func readDay(store: WhoopStore, reader: StoreReader, day: String, today: String,
                                            languageTag: String,
                                            stored: [JournalSuggestions.Suggestion]) async -> LoadedDay {
        let page = await JournalBook.dayPage(reader: reader, day: day, today: today, languageTag: languageTag)
        let intakes = (try? await JournalBook.intakes(store: store, day: day)) ?? [:]
        let stacks = (try? await store.journalStacks()) ?? []
        return LoadedDay(page: page, intakes: intakes, stacks: stacks, suggestions: stored.filter { s in
            // A suggestion the wearer answered in the meantime (here or in the catalogue) is gone.
            page.entries.first { $0.id == s.behaviourId }.map { !$0.active } ?? false
        })
    }

    /// The reads and every derivation over the whole journal history, off the main actor. Same calls, same inputs,
    /// same results as before; they no longer stand between a tap and the page.
    private nonisolated static func readHistory(store: WhoopStore, reader: StoreReader, page: JournalBook.DayPage,
                                                today: String) async -> LoadedHistory {
        let hints = await JournalBook.hints(reader: reader, page: page, today: today)
        let all = (try? await store.behaviourEffects(window: "all")) ?? []
        let recent = (try? await store.behaviourEffects(window: "90")) ?? []
        let observations = await JournalObservations.read(reader: reader, from: "2000-01-01", to: today)
        return LoadedHistory(
            hints: hints,
            all: all,
            effects: recent.contains(where: \.shown) ? recent : all,
            progress: JournalInsights.progress(all),
            unsorted: JournalBook.unsorted(observations),
            askedAs: JournalBook.askedAs(observations, resolver: JournalWordingResolver.latest),
            week: JournalInsights.week(to: today, observations: observations, effects: all))
    }

    /// Publishes only what changed: a refresh that brings the same page back (most data refreshes) does not
    /// re-render every row of it.
    private func applyDay(_ loaded: LoadedDay) {
        if page != loaded.page {
            entries = Dictionary(loaded.page.entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            page = loaded.page
        }
        if intakes != loaded.intakes { intakes = loaded.intakes }
        if stacks != loaded.stacks { stacks = loaded.stacks }
        if suggestions != loaded.suggestions { suggestions = loaded.suggestions }
        updateLeastDifference()
    }

    private func applyHistory(_ loaded: LoadedHistory) {
        allEffects = loaded.all
        if hints != loaded.hints { hints = loaded.hints }
        if effects != loaded.effects { effects = loaded.effects }
        if progress != loaded.progress { progress = loaded.progress }
        if unsorted != loaded.unsorted { unsorted = loaded.unsorted }
        if askedAs != loaded.askedAs { askedAs = loaded.askedAs }
        if week != loaded.week { week = loaded.week }
        updateLeastDifference()
    }

    private func updateLeastDifference() {
        guard let page else { return }
        let least = JournalInsights.leastDifferenceFirst(page.groups.flatMap(\.rows).map(\.id), rows: allEffects)
        if leastDifference != least { leastDifference = least }
    }

    func reload() async {
        guard let repo else { return }
        await load(repo: repo, day: day)
    }

    /// Runs one write against the store, then re-reads the page.
    func write(_ body: (WhoopStore) async throws -> Void) async {
        guard let repo, let store = await repo.storeHandle() else { return }
        busy = true
        try? await body(store)
        repo.journalWritten(day: day)
        revision += 1
        await loadDay()
        busy = false
        scheduleHistory()
    }

    // MARK: - Writes

    func answer(_ id: String, yes: Bool, amount: Double? = nil, unit: String? = nil, minute: Int? = nil,
                duration: Double? = nil, scale: Int? = nil, origin: JournalEvent.Origin = .new) async {
        let day = day
        await write { try await JournalBook.answer(store: $0, day: day, id: id, answer: yes, amount: amount, unit: unit,
                                                   minuteOfDay: minute, durationMinutes: duration, scale: scale,
                                                   origin: origin) }
    }

    /// Another intake on the same day, at `minute` (now when today).
    func addIntake(_ id: String, amount: Double?, unit: String?, minute: Int?, duration: Double? = nil) async {
        let day = day
        await write { try await JournalBook.add(store: $0, day: day, id: id, amount: amount, unit: unit, minuteOfDay: minute,
                                                durationMinutes: duration) }
    }

    func updateIntake(_ id: String, amount: Double?, unit: String?, minute: Int?, duration: Double?) async {
        await write { try await JournalBook.updateIntake(store: $0, id: id, amount: amount, unit: unit, minuteOfDay: minute,
                                                         durationMinutes: duration) }
    }

    func removeIntake(_ id: String) async {
        await write { try await JournalBook.removeIntake(store: $0, id: id) }
    }

    func clear(_ id: String) async {
        let day = day
        await write { try await JournalBook.clear(store: $0, day: day, named: id) }
    }

    func confirmAll() async {
        guard let page else { return }
        await write { _ = try await JournalBook.confirmSuggestions(store: $0, page: page) }
    }

    func restNo() async {
        guard let page else { return }
        await write { _ = try await JournalBook.restNo(store: $0, page: page) }
    }

    func apply(_ stack: JournalStack) async {
        let day = day
        let minute = day == Self.today ? Self.minuteNow() : nil
        await write { try await JournalBook.apply(stack: stack, store: $0, day: day, minuteOfDay: minute) }
    }

    func save(_ stack: JournalStack) async { await write { try await $0.upsertJournalStack(stack) } }
    func deleteStack(_ id: String) async { await write { try await $0.deleteJournalStack(id: id) } }

    func setActive(_ id: String, _ on: Bool) async {
        await write { try await JournalBook.updateSetting(store: $0, id: id) { $0.active = on } }
    }

    func setSection(_ id: String, mostlySame: Bool) async {
        await write { try await JournalBook.updateSetting(store: $0, id: id) {
            $0.section = mostlySame ? JournalSection.mostlySame.rawValue : JournalSection.daily.rawValue
        } }
    }

    func setCoachPrivate(_ id: String, _ on: Bool) async {
        await write { try await JournalBook.updateSetting(store: $0, id: id) { $0.coachPrivate = on } }
    }

    func setAutoMissingIsNo(_ id: String, _ on: Bool) async {
        await write { try await JournalBook.updateSetting(store: $0, id: id) { $0.autoMissingIsNo = on } }
    }

    @discardableResult
    func create(_ own: JournalBook.OwnEntry) async -> String? {
        var id: String?
        await write { id = try await JournalBook.create(store: $0, own: own, languageTag: JournalLanguage.tag) }
        return id
    }

    func decide(_ wording: String, behaviourId: String?, qualifier: String? = nil) async {
        await write { try await JournalBook.decide(store: $0, wording: wording, behaviourId: behaviourId, qualifier: qualifier) }
    }

    func apply(_ suggestions: [JournalCleanup.Suggestion]) async {
        await write { try await JournalCleanup.apply(store: $0, suggestions: suggestions, languageTag: JournalLanguage.tag) }
    }

    /// Sorts several wordings the same way: all left out (nil) or all under one entry.
    func decide(_ wordings: [String], behaviourId: String?, qualifier: String? = nil) async {
        await write { try await JournalBook.decide(store: $0, wordings: wordings, behaviourId: behaviourId, qualifier: qualifier) }
    }

    /// Several wordings as one new own entry.
    func create(_ own: JournalBook.OwnEntry, fromWordings wordings: [String]) async {
        await write { _ = try await JournalBook.create(store: $0, own: own, fromWordings: wordings, languageTag: JournalLanguage.tag) }
    }

    /// Sends a wording back to the tidy-up.
    func release(_ wording: String) async {
        await write { try await JournalBook.release(store: $0, wording: wording) }
    }

    func merge(_ id: String, into survivor: String) async {
        await write { try await JournalBook.merge(store: $0, id, into: survivor) }
    }

    func split(_ id: String) async {
        await write { try await JournalBook.split(store: $0, id) }
    }

    /// The "New in the catalogue" hint was seen; it does not come back.
    func catalogueSeen() async {
        await write { try await JournalBook.catalogueSeen(store: $0) }
    }

    // MARK: - Suggestions

    private static let suggestionsKey = "journal.suggestions.current"

    static func storedSuggestions() -> [JournalSuggestions.Suggestion] {
        guard let data = UserDefaults.standard.data(forKey: suggestionsKey) else { return [] }
        return (try? JSONDecoder().decode([JournalSuggestions.Suggestion].self, from: data)) ?? []
    }

    /// Makes this week's suggestions when a new set is due: with `ask` (the coach's cheap model) from its reply,
    /// otherwise computed. Kept until the next set, so the same two show all week.
    /// `goals` and `chatMessages` are asked for only when a set is due, so an ordinary opening of the page does not
    /// walk the whole coach history on the main thread.
    func refreshSuggestions(ask: ((String, String) async -> String?)?, goals goalsSource: () -> [String],
                            chatMessages chatSource: () -> [String]) async {
        guard let repo, let store = await repo.storeHandle() else { return }
        guard JournalSuggestions.due(lastTs: await JournalSuggestions.lastSetTs(store: store), now: Date()) else { return }
        let goals = goalsSource()
        let chatMessages = chatSource()
        let reader = repo.storeReader(store)
        let mentioned = JournalSuggestions.mentioned(in: chatMessages)
        let context = await JournalSuggestions.context(reader: reader, today: Self.today, languageTag: JournalLanguage.tag,
                                                       mentioned: ask == nil ? [] : mentioned)
        var made: [JournalSuggestions.Suggestion]
        if let ask {
            let names = mentioned.sorted().compactMap { JournalBehaviourNames.name($0, languageTag: "en") }
            let user = JournalSuggestions.prompt(context: context, goals: goals, chatMentions: names,
                                                 languageTag: JournalLanguage.tag)
            // A failed call is no reason to wait a week: nothing is stored and the next opening tries again.
            guard let reply = await ask(JournalSuggestions.system, user) else { return }
            made = JournalSuggestions.parse(reply, context: context)
        } else {
            made = JournalSuggestions.computed(candidates: context.candidates, unexplained: context.unexplained.count,
                                               dailyQuestionCount: context.dailyQuestionCount,
                                               leastDifference: context.leastDifference)
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(made), forKey: Self.suggestionsKey)
        try? await JournalSuggestions.markSet(store: store)
        suggestions = made
    }

    func accept(_ suggestion: JournalSuggestions.Suggestion) async {
        dropSuggestion(suggestion.behaviourId)
        await write { try await JournalSuggestions.accept(store: $0, suggestion) }
    }

    func decline(_ suggestion: JournalSuggestions.Suggestion) async {
        dropSuggestion(suggestion.behaviourId)
        await write { try await JournalSuggestions.decline(store: $0, behaviourId: suggestion.behaviourId) }
    }

    private func dropSuggestion(_ id: String) {
        let rest = Self.storedSuggestions().filter { $0.behaviourId != id }
        UserDefaults.standard.set(try? JSONEncoder().encode(rest), forKey: Self.suggestionsKey)
        suggestions.removeAll { $0.behaviourId == id }
    }

    /// One entry's days over the last `days` days, for its history.
    func history(_ id: String, days: Int = 56) async -> [JournalObservation] {
        guard let repo, let store = await repo.storeHandle() else { return [] }
        let today = Self.today
        return await JournalObservations.read(reader: repo.storeReader(store), from: WeeklyDigestEngine.addDays(today, -(days - 1)),
                                              to: today).filter { $0.behaviourId == id }
    }

    // MARK: - Helpers

    static func minuteNow(_ date: Date = Date()) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    static func day(offset: Int) -> String { WeeklyDigestEngine.addDays(today, -offset) }
}
