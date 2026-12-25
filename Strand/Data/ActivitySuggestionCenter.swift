import Foundation
import Combine
import StrandAnalytics
import StrandCore
import WhoopStore

/// The app side of activity detection (fork decision 2026-10-31): the one shared state the Today prompt, the
/// inbox rows, the logging sheet and the notifications read, resolved through `ActivitySuggestions` in the
/// core. Every answer goes through here, so it lands in the answer table once and every surface sees it.
@MainActor
final class ActivitySuggestionCenter: ObservableObject {
    static let shared = ActivitySuggestionCenter()

    /// Every stored suggestion of the last two weeks with its state.
    @Published private(set) var all: [ActivitySuggestions.Suggestion] = []
    /// Suggestions put off with "Later" in this launch. Writes nothing: a later launch asks again.
    @Published private(set) var snoozed: Set<String> = []
    /// A suggestion to open on the logging sheet (a notification tap, "Other kind" on the prompt, an inbox
    /// row). `ActivitySuggestionSheetHost` presents it wherever the app is.
    struct OpenRequest: Identifiable {
        let suggestion: ActivitySuggestions.Suggestion
        let origin: ActivitySuggestionAnswer.Origin
        var id: String { suggestion.id }
    }
    @Published var openRequest: OpenRequest?
    /// When each suggestion was first shown, for the answer delay.
    private var shownAt: [String: Int] = [:]

    private weak var repo: Repository?
    private var refreshWatch: AnyCancellable?
    /// The reload in flight. A caller arriving meanwhile marks `reloadAgain` and waits for it, so it always
    /// returns with state read after its own write.
    private var inflight: Task<Void, Never>?
    private var reloadAgain = false

    /// Internal rather than private so a test can own an instance the running host app never attaches to.
    init() {}

    /// Wires the center to the app's repository once; every data refresh re-reads the suggestions.
    func attach(_ repo: Repository) {
        guard self.repo !== repo else { return }
        self.repo = repo
        // A read already in flight belongs to the previous repository; make it read once more from this one.
        if inflight != nil { reloadAgain = true }
        refreshWatch = repo.$refreshSeq.removeDuplicates().sink { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        }
    }

    nonisolated static var isEnabled: Bool { UserDefaults.standard.bool(forKey: ActivitySuggestions.enabledKey) }

    nonisolated static var settings: ActivitySuggestions.Settings {
        let d = UserDefaults.standard
        let level = d.string(forKey: ActivitySuggestions.levelKey).flatMap(ActivityCandidates.Level.init(rawValue:))
        return .init(level: level ?? .balanced, walks: d.object(forKey: ActivitySuggestions.walksKey) as? Bool ?? true)
    }

    var now: Int { Int(Date().timeIntervalSince1970) }

    /// What Today asks about, newest first.
    var toAsk: [ActivitySuggestions.Suggestion] {
        Self.isEnabled ? ActivitySuggestions.toAsk(all, now: now, snoozed: snoozed) : []
    }

    /// The inbox rows of the last two weeks.
    var inbox: [ActivitySuggestions.Suggestion] {
        Self.isEnabled ? ActivitySuggestions.inbox(all, now: now) : []
    }

    func reload() async {
        if let running = inflight {
            reloadAgain = true
            await running.value
            return
        }
        let task = Task { await self.readAll() }
        inflight = task
        await task.value
        inflight = nil
    }

    private func readAll() async {
        guard repo != nil else { return }
        guard Self.isEnabled else {
            all = []
            return
        }
        // The repository is read again on every pass: `attach` can swap it while a read is in flight, and a
        // pass that kept the one it started with would return the previous store's suggestions.
        repeat {
            reloadAgain = false
            guard let repo else { return }
            all = await repo.activitySuggestions(settings: Self.settings)
        } while reloadAgain
        ActivitySuggestionNotifier.update(with: toAsk, now: now)
    }

    func snooze(_ s: ActivitySuggestions.Suggestion) { snoozed.insert(s.id) }

    func markShown(_ s: ActivitySuggestions.Suggestion) {
        if shownAt[s.id] == nil { shownAt[s.id] = now }
    }

    /// "Not training" or "Housework": an answer row only, never a workout.
    func answer(_ s: ActivitySuggestions.Suggestion, _ answer: ActivitySuggestionAnswer.Answer,
                origin: ActivitySuggestionAnswer.Origin) async {
        guard let repo else { return }
        await repo.recordActivityAnswer(ActivitySuggestions.answer(
            s, answer, sport: nil, origin: origin, shownAt: shownAt[s.id], now: now, workout: nil))
        ActivitySuggestionNotifier.answered(s.id)
        await reload()
    }

    /// Saves the workout the wearer confirmed (straight from the prompt, or from the editor after they adjusted
    /// it) and, only once it is stored, an answer pointing at it for every suggestion it still holds: one the
    /// wearer took out stays open. False when nothing was saved, and every suggestion is then open as before.
    @discardableResult
    func confirm(_ suggestions: [ActivitySuggestions.Suggestion], parts: [WorkoutRow], typedKcal: Double? = nil,
                 origin: ActivitySuggestionAnswer.Origin) async -> Bool {
        guard let repo, await repo.saveWorkoutParts(parts, replacing: [], typedKcal: typedKcal, answersSuggestions: false)
        else { return false }
        for s in suggestions where suggestions.count == 1 || ActivitySuggestions.isCovered(s, by: parts) {
            if let row = Self.part(over: s, in: parts) { await recordSaved(s, as: row, origin: origin, repo: repo) }
        }
        // Another found stretch the wearer added in the editor.
        await noteLogged(parts, except: Set(suggestions.map(\.id)))
        await repo.refresh()
        await reload()
        Task {
            await repo.rescoreAfterWorkoutChange?()
            await repo.refresh()
        }
        return true
    }

    private nonisolated static func part(over s: ActivitySuggestions.Suggestion, in rows: [WorkoutRow]) -> WorkoutRow? {
        func held(_ row: WorkoutRow) -> Int { min(row.endTs, s.end) - max(row.startTs, s.start) }
        return rows.max { held($0) < held($1) }
    }

    private func recordSaved(_ s: ActivitySuggestions.Suggestion, as row: WorkoutRow,
                             origin: ActivitySuggestionAnswer.Origin, repo: Repository) async {
        let isWalk = ActivityDetectionScore.Kind.of(sport: row.sport) == .walk
        await repo.recordActivityAnswer(ActivitySuggestions.answer(
            s, isWalk ? .walk : .sport, sport: isWalk ? nil : row.sport, origin: origin, shownAt: shownAt[s.id],
            now: now, workout: .init(deviceId: repo.deviceId, startTs: row.startTs, sport: row.sport)))
        ActivitySuggestionNotifier.answered(s.id)
    }

    /// A session logged by hand (the sheet from the menu, a live session) over open activity suggestions answers
    /// them, so learning sees the answer and the inbox shows them as logged. Called with every part of the saved
    /// workout, and only once it is saved; `except` are the ones a confirmation answers itself.
    func noteLogged(_ rows: [WorkoutRow], except: Set<String> = []) async {
        guard let repo, Self.isEnabled else { return }
        for s in all where s.state == .open && !except.contains(s.id) {
            let span = ActivityDetectionScore.Span(start: s.start, end: s.end)
            func iou(_ row: WorkoutRow) -> Double {
                ActivityDetectionScore.iou(.init(start: row.startTs, end: row.endTs), span)
            }
            guard let row = rows.max(by: { iou($0) < iou($1) }), iou(row) > 0,
                  iou(row) >= ActivityDetectionScore.minimumIoU
                    || (rows.count > 1 && ActivitySuggestions.isCovered(s, by: rows)) else { continue }
            await recordSaved(s, as: row, origin: .sheet, repo: repo)
        }
    }

    /// Undo from the inbox: the suggestion is open again, and a session it saved is removed.
    func undo(_ s: ActivitySuggestions.Suggestion) async {
        guard let repo else { return }
        await repo.undoActivitySuggestion(s)
        await reload()
    }

    /// The row a suggestion is saved as or opens the editor with: its span and its most likely kind.
    nonisolated static func prefill(_ s: ActivitySuggestions.Suggestion, kind: ActivityDetectionScore.Kind? = nil) -> WorkoutRow {
        part(s, sport: sportToken(kind ?? s.likelyKind))
    }

    /// A suggestion as one part of a workout, under the confirmed-suggestion source (never "manual").
    nonisolated static func part(_ s: ActivitySuggestions.Suggestion, sport: String) -> WorkoutRow {
        WorkoutRow(startTs: s.start, endTs: s.end, sport: sport, source: WorkoutSource.confirmedSuggestionSource,
                   durationS: Double(s.end - s.start), energyKcal: nil, avgHr: s.avgBpm, maxHr: nil, strain: nil,
                   distanceM: nil, zonesJSON: nil, notes: nil, steps: nil)
    }

    /// The stored sport a kind is saved as: locale-stable, the spelling the rest of the app already reads.
    nonisolated static func sportToken(_ kind: ActivityDetectionScore.Kind) -> String {
        switch kind {
        case .walk: return "Walking"
        case .run: return "Running"
        case .cycle: return "Cycling"
        case .strength: return "Strength Training"
        case .other: return "Workout"
        }
    }

    /// The kind in the wearer's language.
    nonisolated static func kindName(_ kind: ActivityDetectionScore.Kind) -> String {
        switch kind {
        case .walk: return String(localized: "Walk")
        case .run: return String(localized: "sport.running", defaultValue: "Running")
        case .cycle: return String(localized: "Cycling")
        case .strength: return String(localized: "Strength")
        case .other: return String(localized: "Other")
        }
    }
}
