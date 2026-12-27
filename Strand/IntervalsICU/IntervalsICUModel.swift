import Foundation
import Combine
import StrandCore
import StrandImport
import WhoopStore

/// Drives the intervals.icu page: connect with athlete id and key, the four directions' switches and modes, the
/// wellness preview and send, the button runs, the plan list and the list of what was sent. Every send and fetch is
/// the core's (`IntervalsICUSync`); this keeps the page's state and stores the settings and status the core hands
/// back, after every call, as FACADE.md asks.
///
/// `repo` is passed into each action, never stored, for the reason `HevyConnectModel` gives: it reaches the page
/// through the environment, which is not resolved when this initialiser runs.
@MainActor
final class IntervalsICUModel: ObservableObject {
    /// What the page is doing right now; one thing at a time.
    enum Busy: Equatable {
        case connecting
        case previewing
        case sending
        case disconnecting
        case running(IntervalsICUDirection)
    }

    /// The wellness preview sheet: the days asked for, what would go for each, and after sending how many went.
    struct Preview: Identifiable {
        let id = UUID()
        let requested: [String]
        let days: [IntervalsICUWellnessPreview.Day]
        var sentCount: Int?
    }

    @Published private(set) var busy: Busy?
    @Published private(set) var settings = IntervalsICUSettings.load().normalized
    @Published private(set) var status = IntervalsICUStatus.load()
    @Published private(set) var isConnected = IntervalsICUApp.isConnected
    @Published private(set) var athleteName = IntervalsICUApp.athleteName
    @Published private(set) var plan: [IntervalsICUPlannedWorkout] = []
    @Published private(set) var planFetchedAt: Date?
    @Published private(set) var ledger: [IntervalsICULinkRow] = []
    @Published var preview: Preview?
    /// The last thing that happened, in one line.
    @Published var message: String?
    /// True when `message` describes a failure.
    @Published var failed = false

    var isBusy: Bool { busy != nil }

    // MARK: - Load

    /// Reads what is kept: settings, status, the kept plan and the ledger of sent days.
    func reload(repo: Repository) async {
        settings = IntervalsICUSettings.load().normalized
        status = IntervalsICUStatus.load()
        isConnected = IntervalsICUApp.isConnected
        athleteName = IntervalsICUApp.athleteName
        let cache = IntervalsICUApp.planCache
        planFetchedAt = await cache.snapshot()?.fetchedAt
        if isConnected {
            plan = await IntervalsICUPlan.cachedPlan(cache: cache, zones: IntervalsICUApp.currentZones())
        } else {
            plan = []
        }
        await reloadLedger(repo: repo)
    }

    private func reloadLedger(repo: Repository) async {
        guard isConnected, let store = await repo.storeHandle() else {
            ledger = []
            return
        }
        let rows = (try? await store.intervalsICULinks(kind: .wellness)) ?? []
        ledger = rows.sorted { ($0.day ?? $0.localKey) > ($1.day ?? $1.localKey) }
    }

    // MARK: - Connection

    /// Asks intervals.icu who the key belongs to and keeps the key only when it answers, the way Hevy's card checks
    /// a key before storing it: a mistyped key stored silently would fail later, unseen, in an automatic run.
    func connect(athleteID: String, key: String, repo: Repository) {
        let id = athleteID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !trimmedKey.isEmpty else {
            report(String(localized: "Enter your athlete ID and your API key first."), failed: true)
            return
        }
        busy = .connecting
        message = nil
        Task {
            defer { busy = nil }
            var next = IntervalsICUSettings.load()
            let previousAthlete = next.athleteID
            next.athleteID = id
            guard let sync = await IntervalsICUApp.makeSync(repo: repo, settings: next, apiKey: trimmedKey) else {
                report(String(localized: "Couldn't open the local store."), failed: true)
                return
            }
            let athlete: IntervalsICUAthlete
            do {
                athlete = try await sync.testConnection()
            } catch {
                report(IntervalsICUText.error(error), failed: true)
                return
            }
            // Another calendar, so the wearer looks at the preview again before a plan goes there.
            if previousAthlete != id { next.sendsPlannedSessions = false }
            // Another account: what the ledger says was sent belongs to the old one.
            if !previousAthlete.isEmpty, previousAthlete != id, let store = await repo.storeHandle() {
                try? await IntervalsICUSync.forget(store: store, planCache: IntervalsICUApp.planCache)
                IntervalsICUStatus().save()
                IntervalsICUDirectionStatus().savePlanOut()
            }
            guard IntervalsICUKey.save(trimmedKey) else {
                report(String(localized: "Couldn't save the key to the Keychain. The key was not stored, so try again."),
                       failed: true)
                return
            }
            next.save()
            let name = athlete.name ?? athlete.id ?? id
            IntervalsICUApp.setAthleteName(name)
            await reload(repo: repo)
            report(String(localized: "Connected as \(name)"), failed: false)
        }
    }

    /// Forgets the account on this phone: the key, the settings and status, the list of what was sent and the kept
    /// plan. Data already in intervals.icu and activities already imported stay.
    func disconnect(repo: Repository) {
        busy = .disconnecting
        Task {
            defer { busy = nil }
            var ledgerGone = true
            if let store = await repo.storeHandle() {
                do { try await IntervalsICUSync.forget(store: store, planCache: IntervalsICUApp.planCache) }
                catch { ledgerGone = false }
            } else {
                ledgerGone = false
            }
            IntervalsICUKey.clear()
            IntervalsICUStatus.reset()
            IntervalsICUApp.setAthleteName(nil)
            await reload(repo: repo)
            if ledgerGone {
                report(String(localized: "Disconnected. The key and the list of what was sent are gone from this phone."),
                       failed: false)
            } else {
                report(String(localized: "Disconnected, and the key is gone. The list of what was sent could not be removed."),
                       failed: true)
            }
        }
    }

    // MARK: - Switches

    // Each starts from the stored settings: the page's planned-sessions switch is stored by another model
    // (`IntervalsICUPlanOutModel`), and an old copy here would undo it.

    func setEnabled(_ on: Bool, _ direction: IntervalsICUDirection) {
        var next = IntervalsICUSettings.load()
        next.setEnabled(on, direction)
        store(next)
    }

    func setMode(_ mode: IntervalsICUMode, _ direction: IntervalsICUDirection) {
        var next = IntervalsICUSettings.load()
        next.setMode(mode, direction)
        store(next)
    }

    func setField(_ on: Bool, _ field: IntervalsICUWellnessField) {
        var next = IntervalsICUSettings.load()
        next.setOn(on, field)
        store(next)
    }

    private func store(_ next: IntervalsICUSettings) {
        next.save()
        settings = next.normalized
    }

    // MARK: - Wellness

    /// Builds the preview of the last `count` days (yesterday and today by default) and opens the sheet.
    func openPreview(count: Int = 2, repo: Repository) {
        busy = .previewing
        Task {
            defer { busy = nil }
            guard let sync = await IntervalsICUApp.makeSync(repo: repo, settings: settings) else {
                report(String(localized: "Couldn't open the local store."), failed: true)
                return
            }
            let today = IntervalsICUWellnessBuilder.dayKey(Date())
            let days = IntervalsICUWellnessBuilder.recentDays(count: count, today: today)
            let built = await sync.previewWellness(days: days, pounds: IntervalsICUApp.previewInPounds)
            preview = Preview(requested: days, days: built, sentCount: nil)
        }
    }

    /// Sends exactly the days the open preview shows.
    func sendPreview(repo: Repository) {
        guard let current = preview, !current.days.isEmpty else { return }
        busy = .sending
        Task {
            defer { busy = nil }
            guard let sync = await IntervalsICUApp.makeSync(repo: repo, settings: settings) else {
                report(String(localized: "Couldn't open the local store."), failed: true)
                return
            }
            do {
                let result = try await sync.sendWellness(days: current.requested)
                await keep(sync)
                if preview?.id == current.id { preview?.sentCount = result.sentDays.count }
                report(String(localized: "Days sent: \(result.sentDays.count)"), failed: false)
            } catch {
                await keep(sync)
                report(IntervalsICUText.error(error), failed: true)
            }
            await reloadLedger(repo: repo)
        }
    }

    // MARK: - The other directions

    /// Runs one direction now, whatever its mode: "Fetch now", "Fetch plan".
    func run(_ direction: IntervalsICUDirection, repo: Repository) {
        busy = .running(direction)
        Task {
            defer { busy = nil }
            guard let sync = await IntervalsICUApp.makeSync(repo: repo, settings: settings,
                                                             zones: IntervalsICUApp.currentZones()) else {
                report(String(localized: "Couldn't open the local store."), failed: true)
                return
            }
            do {
                let count = try await sync.run(direction, automatic: false)
                await keep(sync)
                if direction == .download, (count ?? 0) > 0 { await repo.refresh() }
                await reload(repo: repo)
                message = nil
            } catch {
                await keep(sync)
                status = IntervalsICUStatus.load()
                report(IntervalsICUText.error(error), failed: true)
            }
        }
    }

    /// Stores what the core recorded, merged by direction into the stored status (an automatic run may have saved
    /// another direction meanwhile), and shows it.
    private func keep(_ sync: IntervalsICUSync) async {
        status = IntervalsICUStatus.saveChanges(await sync.statusChanges)
    }

    // MARK: - Status lines

    /// "Last checked 2 hours ago" / "Last fetched" line for a direction: its last run without error, nil before
    /// the first.
    func lastSuccess(_ direction: IntervalsICUDirection) -> Date? {
        status[direction].lastSuccessAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    /// "Last sent 2 hours ago": the last run that sent something, nil before the first.
    func lastSent(_ direction: IntervalsICUDirection) -> Date? {
        status[direction].lastSentAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    /// The last error of a direction in words, nil while it works.
    func lastError(_ direction: IntervalsICUDirection) -> String? {
        status[direction].lastError.map { IntervalsICUText.error(code: $0) }
    }

    /// True when the direction has kept failing for three days.
    func longFailing(_ direction: IntervalsICUDirection) -> Bool {
        status.needsInbox(direction, now: Int(Date().timeIntervalSince1970))
    }

    /// How many the last download skipped.
    var lastDownloadSkipped: Int { status.download.lastSkipped?.values.reduce(0, +) ?? 0 }

    private func report(_ text: String, failed: Bool) {
        message = text
        self.failed = failed
    }
}
