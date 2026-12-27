import Foundation
import StrandCore
import StrandDesign
import WhoopStore
import StrandAnalytics

/// The journal page's state on Apple (journal plan 2026-12-07, section G). Every rule lives in the core
/// (`JournalBook`, `JournalInsights`, `JournalCleanup`); this holds what the screen shows and runs the writes.
///
/// A tap changes the page in the same call and is stored behind it (`JournalWriteQueue`): the row never waits for the
/// store, and the day is read again once the taps have been stored.
///
/// Analysis migration required: no. Inputs only.
@MainActor
final class JournalBookModel: ObservableObject {
    /// How many days back the page can be filled in (the core's `canEdit` says the same for each page).
    static let daysBack = 3

    @Published private(set) var page: JournalBook.DayPage?
    /// Each yes of the shown day one by one, so two magnesiums at two times stay two.
    @Published private(set) var intakes: [String: [JournalBook.Intake]] = [:]
    /// The intakes as stored, before those waiting on the undo bar are left out of `intakes`.
    private var storedIntakes: [String: [JournalBook.Intake]] = [:]
    /// Intakes whose removal waits on the shared undo bar (decision 7, 2026-12-17).
    private var hiddenIntakes: Set<String> = []
    /// The undo bar of every journal screen that shows this model (`.forgeUndoBar(model.undo)`).
    let undo = ForgeUndoQueue()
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
    /// Writes are taking long enough to say so.
    @Published private(set) var savingSlowly = false
    /// The last taps could not be stored; the page shows the stored state again.
    @Published private(set) var saveFailed = false
    /// Questions just switched on or off in "What to ask", until the page read back says the same.
    @Published private(set) var switched: [String: Bool] = [:]
    /// Sets being logged: their entries appear once they are stored.
    @Published private(set) var applyingStacks: Set<String> = []
    /// The history part (effects, hints, progress) was read once, so an empty one means there is nothing.
    @Published private(set) var historyLoaded = false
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
        if self.day != day {
            self.day = day
            if saveFailed { saveFailed = false }
        }
        // Before the page offers "When to ask", so a time chosen here is not taken back.
        if let store = await repo.storeHandle() { await JournalMomentStore.shared.releaseOwnEntries(store) }
        guard await loadDay() else { return }
        let key = HistoryKey(today: Self.today, revision: revision, refreshSeq: repo.refreshSeq)
        guard key != historyKey else { return }
        historyTask?.cancel()
        await loadHistory(key: key)
    }

    /// One day's own part alone, for a window that asks a few questions about it: neither now nor after its answers
    /// is the whole history read.
    func open(repo: Repository, day: String) async {
        self.repo = repo
        self.day = day
        dayOnly = true
        await loadDay()
    }
    private var dayOnly = false

    /// The day's own part: its rows, intakes and sets. Cheap: the core reads the last 90 days for it.
    /// Waits for the taps still being stored, and gives up when it is overtaken by a newer load or tap.
    @discardableResult
    private func loadDay() async -> Bool {
        let loaded = await queue.read { [weak self] () -> LoadedDay? in
            guard let self, let repo = self.repo, let store = await repo.storeHandle() else { return nil }
            return await Self.readDay(store: store, reader: repo.storeReader(store), day: self.day, today: Self.today,
                                      languageTag: JournalLanguage.tag, stored: Self.storedSuggestions())
        }
        guard let loaded else { return false }
        applyDay(loaded)
        return true
    }

    /// The history part, read off the main actor through the write queue and published in one step.
    private func loadHistory(key: HistoryKey) async {
        let seen = queue.changes
        let history = await queue.read { [weak self] () -> LoadedHistory? in
            guard let self, let repo = self.repo, let store = await repo.storeHandle(), let page = self.page else {
                return nil
            }
            return await Self.readHistory(store: store, reader: repo.storeReader(store), page: page, today: key.today)
        }
        // A tap in the meantime brings its own read; this one would put back what it changed.
        guard let history, !Task.isCancelled, seen == queue.changes else { return }
        applyHistory(history)
        historyKey = key
    }

    /// After a write the history part follows in the background, once the taps pause: filling in a day is a run
    /// of taps, and each one used to wait for two reads of the whole journal before the page answered.
    private func scheduleHistory() {
        guard let repo, !dayOnly else { return }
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
    private struct LoadedDay: Sendable, Equatable {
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
        if stored?.page.day != loaded.page.day { remembered = [:] }
        stored = loaded
        for row in loaded.page.rows where row.state != "answered" { remembered[row.id] = row }
        if !switched.isEmpty { switched = [:] }
        if page != loaded.page {
            entries = Dictionary(loaded.page.entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            page = loaded.page
        }
        storedIntakes = loaded.intakes
        publishIntakes()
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
        if !historyLoaded { historyLoaded = true }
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

<<<<<<< HEAD
    // MARK: - Writes

    /// A write under way; its value says whether it was stored.
    typealias Save = Task<Bool, Never>
    private struct StoreMissing: Error {}

    private lazy var queue = JournalWriteQueue { [weak self] failed in await self?.settled(failed: failed) }
    /// The shown day as last read from the store, to go back to when neither a write nor the read after it works.
    private var stored: LoadedDay?
    /// The day's rows as they stood unanswered, so taking an answer back shows the suggestion again at once.
    private var remembered: [String: JournalBook.Row] = [:]
    private var slowWatch: Task<Void, Never>?

    #if DEBUG
    /// `--journal-slow-store`: each write takes a second longer, to see that no row waits for it.
    private static let slowStore = CommandLine.arguments.contains("--journal-slow-store")
    #endif

    /// Puts one write in line behind the earlier ones; the day is read again when the last has ended. Every write
    /// belongs to the day on screen, also when another one is chosen meanwhile.
    @discardableResult
    func write(_ body: @escaping @MainActor (WhoopStore) async throws -> Void) -> Save {
        let repo = repo
        let day = page?.day ?? day
        watchSlowWrites()
        return queue.enqueue { [weak self] in
            // Asked for here: a store that cannot be opened is a failed write, not a tap without an answer.
            guard let repo, let store = await repo.storeHandle() else { throw StoreMissing() }
            #if DEBUG
            if Self.slowStore { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            #endif
            try await body(store)
            repo.journalWritten(day: day)
            self?.revision += 1
        }
    }

    /// One tap on the page: shown in this call, stored in the queue. While another day is loading the page still
    /// shows the old one and takes no taps.
    @discardableResult
    private func change(_ change: JournalBook.PageChange) -> Save {
        guard let before = page, before.day == day else { return Save { false } }
        let after = JournalBook.applying(change, to: before, intakes: intakes, remembered: remembered)
        if before != after.page { page = after.page }
        if intakes != after.intakes { intakes = after.intakes }
        // The answer that completes the day feels different from the others.
        let completes = before.answered < before.asked && after.page.answered >= after.page.asked
        (completes ? StrandHaptic.success : .light).play()
        return write { try await JournalBook.write(change, store: $0, page: before) }
    }

    private func watchSlowWrites() {
        guard slowWatch == nil else { return }
        slowWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.savingSlowly = true
        }
    }

    /// The last waiting write has ended: the page is read again, and the history part follows.
    private func settled(failed: Bool) async {
        slowWatch?.cancel()
        slowWatch = nil
        if queue.pending > 0 { watchSlowWrites() } else if savingSlowly { savingSlowly = false }
        if saveFailed != failed { saveFailed = failed }
        let read = await loadDay()
        if !read, failed, queue.pending == 0, let stored, stored.page.day == page?.day { applyDay(stored) }
        if !applyingStacks.isEmpty { applyingStacks = [] }
=======
    /// Runs one write against the store, then re-reads the page. Answers whether the write went through.
    @discardableResult
    func write(_ body: (WhoopStore) async throws -> Void) async -> Bool {
        guard let repo, let store = await repo.storeHandle() else { return false }
        busy = true
        let written: Bool
        do { try await body(store); written = true } catch { written = false }
        repo.journalWritten(day: day)
        revision += 1
        await loadDay()
        busy = false
>>>>>>> v13.2.0-dx
        scheduleHistory()
        return written
    }

    private func publishIntakes() {
        let shown = hiddenIntakes.isEmpty ? storedIntakes
            : storedIntakes.mapValues { $0.filter { !hiddenIntakes.contains($0.id) } }.filter { !$0.value.isEmpty }
        if intakes != shown { intakes = shown }
    }

    @discardableResult
    func answer(_ id: String, yes: Bool, amount: Double? = nil, unit: String? = nil, minute: Int? = nil,
                duration: Double? = nil, origin: JournalEvent.Origin = .new) -> Save {
        change(.answer(id: id, yes: yes, amount: amount, unit: unit, minuteOfDay: minute, durationMinutes: duration,
                       origin: origin))
    }

    /// A step on a feeling scale; nil takes it back.
    @discardableResult
    func rate(_ id: String, step: Int?) -> Save {
        change(step.map { .scale(id: id, step: $0) } ?? .clear(id: id))
    }

    /// Another intake on the same day, at `minute` (now when today).
    @discardableResult
    func addIntake(_ id: String, amount: Double?, unit: String?, minute: Int?, duration: Double? = nil) -> Save {
        change(.addIntake(id: id, amount: amount, unit: unit, minuteOfDay: minute, durationMinutes: duration))
    }

    /// Changes `intake` of the entry `id`.
    @discardableResult
    func updateIntake(_ intake: String, of id: String, amount: Double?, unit: String?, minute: Int?,
                      duration: Double?) -> Save {
        change(.updateIntake(id: id, event: intake, amount: amount, unit: unit, minuteOfDay: minute,
                             durationMinutes: duration))
    }

    @discardableResult
    func removeIntake(_ intake: String, of id: String) -> Save { change(.removeIntake(id: id, event: intake)) }

    @discardableResult
    func clear(_ id: String) -> Save { change(.clear(id: id)) }

    @discardableResult
    func confirmAll() -> Save { change(.confirmAll()) }

    @discardableResult
    func restNo() -> Save { change(.restNo) }

    /// Logs a set. Optimistically marks non-caffeine rows answered on the local page so rapid taps
    /// (Confirm all, Rest no, Yes/No) see them before the store write returns.
    func apply(_ stack: JournalStack) {
        guard let page, page.day == day, !applyingStacks.contains(stack.id) else { return }
        let day = page.day
        let now = Date()
        let minute = day == Self.today ? JournalBook.minuteOfDay(for: now, journalDay: day) : nil
        for item in stack.items where item.behaviourId != "caffeine" {
            self.page = self.page.map {
                JournalBook.applying(.answer(id: item.behaviourId, yes: true, amount: item.amount, unit: item.unit,
                                             minuteOfDay: minute, origin: .stack), to: $0).page
            }
        }
        applyingStacks.insert(stack.id)
        StrandHaptic.light.play()
        write { try await JournalBook.apply(stack: stack, store: $0, day: day, minuteOfDay: minute, now: now) }
    }

<<<<<<< HEAD
    @discardableResult
    func save(_ stack: JournalStack) -> Save { write { try await $0.upsertJournalStack(stack) } }
    @discardableResult
    func deleteStack(_ id: String) -> Save { write { try await $0.deleteJournalStack(id: id) } }

    /// Whether an entry is asked, as the switch just moved says it.
    func isOn(_ entry: JournalBook.Entry) -> Bool { switched[entry.id] ?? entry.active }

    @discardableResult
    func setActive(_ id: String, _ on: Bool) -> Save {
        switched[id] = on
        return write { try await JournalBook.updateSetting(store: $0, id: id) { $0.active = on } }
=======
    /// The intake leaves the page at once and is removed when the undo bar goes (decision 7, 2026-12-17). Undo shows
    /// it again as it was; a removal that fails shows it again and says so. The removal holds the repository and the
    /// day, not the model: the bar is written when the page goes away, often after the model is gone, and the entry
    /// must still leave the store then.
    func removeIntakeWithUndo(_ id: String, label: String) {
        guard let repo else { return }
        let day = day
        hiddenIntakes.insert(id)
        publishIntakes()
        undo.offer(String(localized: "Removed: \(label)"),
                   failure: String(localized: "Not removed. Your entry is still there."),
                   undo: { [weak self] in
                       self?.hiddenIntakes.remove(id)
                       self?.publishIntakes()
                   },
                   commit: { [weak self] in
                       guard let store = await repo.storeHandle() else { return false }
                       let removed: Bool
                       do { try await JournalBook.removeIntake(store: store, id: id); removed = true } catch { removed = false }
                       repo.journalWritten(day: day)
                       guard let self else { return removed }
                       self.revision += 1
                       self.hiddenIntakes.remove(id)
                       await self.loadDay()
                       self.scheduleHistory()
                       return removed
                   })
    }

    func clear(_ id: String) async {
        let day = day
        await write { try await JournalBook.clear(store: $0, day: day, named: id) }
>>>>>>> v13.2.0-dx
    }

    @discardableResult
    func setSection(_ id: String, mostlySame: Bool) -> Save {
        write { try await JournalBook.updateSetting(store: $0, id: id) {
            $0.section = mostlySame ? JournalSection.mostlySame.rawValue : JournalSection.daily.rawValue
        } }
    }

    /// When the windows ask about an entry.
    @discardableResult
    func setAskWhen(_ id: String, _ when: JournalAskWhen) -> Save {
        write { try await JournalBook.updateSetting(store: $0, id: id) { $0.askWhen = when.rawValue } }
    }

    @discardableResult
    func setCoachPrivate(_ id: String, _ on: Bool) -> Save {
        write { try await JournalBook.updateSetting(store: $0, id: id) { $0.coachPrivate = on } }
    }

    @discardableResult
    func setAutoMissingIsNo(_ id: String, _ on: Bool) -> Save {
        write { try await JournalBook.updateSetting(store: $0, id: id) { $0.autoMissingIsNo = on } }
    }

    /// Carries the new entry's id out of the queued write.
    private final class Made { var id: String? }

    /// Creates an own entry; nil when it could not be stored.
    func create(_ own: JournalBook.OwnEntry) async -> String? {
        let made = Made()
        let stored = await write { made.id = try await JournalBook.create(store: $0, own: own, languageTag: JournalLanguage.tag) }.value
        return stored ? made.id : nil
    }

    @discardableResult
    func decide(_ wording: String, behaviourId: String?, qualifier: String? = nil) -> Save {
        decide([wording], behaviourId: behaviourId, qualifier: qualifier)
    }

    @discardableResult
    func apply(_ suggestions: [JournalCleanup.Suggestion]) -> Save {
        sorted(suggestions.map(\.wording))
        return write { try await JournalCleanup.apply(store: $0, suggestions: suggestions, languageTag: JournalLanguage.tag) }
    }

    /// Sorts several wordings the same way: all left out (nil) or all under one entry.
    @discardableResult
    func decide(_ wordings: [String], behaviourId: String?, qualifier: String? = nil) -> Save {
        sorted(wordings)
        return write { try await JournalBook.decide(store: $0, wordings: wordings, behaviourId: behaviourId, qualifier: qualifier) }
    }

    /// Several wordings as one new own entry.
    @discardableResult
    func create(_ own: JournalBook.OwnEntry, fromWordings wordings: [String]) -> Save {
        sorted(wordings)
        return write { _ = try await JournalBook.create(store: $0, own: own, fromWordings: wordings, languageTag: JournalLanguage.tag) }
    }

    /// Takes sorted wordings off the list at once; the history read after the write confirms it.
    private func sorted(_ wordings: [String]) {
        let gone = Set(wordings)
        unsorted.removeAll { gone.contains($0.wording) }
    }

    /// Sends a wording back to the tidy-up.
    @discardableResult
    func release(_ wording: String) -> Save {
        write { try await JournalBook.release(store: $0, wording: wording) }
    }

    @discardableResult
    func merge(_ id: String, into survivor: String) -> Save {
        write { try await JournalBook.merge(store: $0, id, into: survivor) }
    }

    @discardableResult
    func split(_ id: String) -> Save {
        write { try await JournalBook.split(store: $0, id) }
    }

    /// The "New in the catalogue" hint was seen; it does not come back.
    @discardableResult
    func catalogueSeen() -> Save {
        write { try await JournalBook.catalogueSeen(store: $0) }
    }

    /// Takes a hint the wearer acted on off the page; the next history read says whether it still holds.
    func dismiss(_ hint: JournalInsights.Hint) { hints.removeAll { $0 == hint } }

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

    /// Both take the suggestion off the card at once; the kept list follows once the answer is stored, so a failed
    /// write brings it back.
    @discardableResult
    func accept(_ suggestion: JournalSuggestions.Suggestion) -> Save {
        suggestions.removeAll { $0.behaviourId == suggestion.behaviourId }
        return write {
            try await JournalSuggestions.accept(store: $0, suggestion)
            Self.dropSuggestion(suggestion.behaviourId)
        }
    }

    @discardableResult
    func decline(_ suggestion: JournalSuggestions.Suggestion) -> Save {
        suggestions.removeAll { $0.behaviourId == suggestion.behaviourId }
        return write {
            try await JournalSuggestions.decline(store: $0, behaviourId: suggestion.behaviourId)
            Self.dropSuggestion(suggestion.behaviourId)
        }
    }

    private static func dropSuggestion(_ id: String) {
        let rest = storedSuggestions().filter { $0.behaviourId != id }
        UserDefaults.standard.set(try? JSONEncoder().encode(rest), forKey: suggestionsKey)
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
