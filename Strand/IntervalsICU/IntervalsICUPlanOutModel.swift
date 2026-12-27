import Combine
import Foundation
import StrandCore
import StrandImport
import StrandTraining
import WhoopStore

/// Planned sessions on the wearer's intervals.icu calendar (training overhaul S5.1): the preview, the send, taking them
/// off again and the runs after an analysis pass. The core decides what goes (`IntervalsICUPlanOut`) and carries it
/// (`IntervalsICUSync.sendPlan`); the switch is set by the wearer pressing Send under the preview and by nothing else.
///
/// Analysis migration required: no.
@MainActor
final class IntervalsICUPlanOutModel: ObservableObject {
    enum Busy: Equatable { case previewing, sending, clearing }

    struct Preview: Identifiable {
        let id = UUID()
        var content: IntervalsICUPlanOutPreview
        var result: IntervalsICUPlanOutResult?
    }

    @Published private(set) var busy: Busy?
    @Published private(set) var isOn = IntervalsICUSettings.load().sendsPlannedSessions
    @Published private(set) var status = IntervalsICUDirectionStatus.loadPlanOut()
    /// Sessions Forge sent that are still on the calendar from today on.
    @Published private(set) var left = 0
    @Published var preview: Preview?
    @Published private(set) var problem: String?

    var isBusy: Bool { busy != nil }

    func reload(repo: Repository) async {
        isOn = IntervalsICUSettings.load().sendsPlannedSessions
        status = .loadPlanOut()
        guard IntervalsICUApp.isConnected, let sync = await IntervalsICUApp.makeSync(repo: repo) else { left = 0; return }
        left = (try? await sync.planOutRemovals().count) ?? 0
    }

    func openPreview(repo: Repository) {
        guard busy == nil else { return }
        busy = .previewing
        problem = nil
        Task {
            defer { busy = nil }
            guard let sync = await IntervalsICUApp.makeSync(repo: repo) else {
                problem = String(localized: "Couldn't open the local store.")
                return
            }
            do { preview = Preview(content: try await sync.previewPlanOut(await Self.input(repo: repo))) }
            catch { problem = IntervalsICUText.error(error) }
        }
    }

    /// The press under the preview: switches the sending on and sends.
    func send(repo: Repository) {
        guard busy == nil, let current = preview else { return }
        busy = .sending
        problem = nil
        Task {
            defer { busy = nil }
            Self.setOn(true)
            do {
                let result = try await Self.send(repo: repo)
                if preview?.id == current.id { preview?.result = result }
            } catch { problem = IntervalsICUText.error(error) }
            await reload(repo: repo)
        }
    }

    /// Stops the sending; with `takeOff` what Forge put on the calendar from today on comes off too.
    func stop(takeOff: Bool, repo: Repository) {
        guard busy == nil else { return }
        Self.setOn(false)
        isOn = false
        problem = nil
        guard takeOff else { return }
        busy = .clearing
        Task {
            defer { busy = nil }
            do { try await Self.carry(repo: repo) { sync in .init(removed: try await sync.clearPlan()) } }
            catch { problem = IntervalsICUText.error(error) }
            await reload(repo: repo)
        }
    }

    var lastSent: Date? { status.lastSentAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    var lastChecked: Date? {
        guard let at = status.lastSuccessAt, at > (status.lastSentAt ?? 0) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(at))
    }

    // MARK: - The send, for the button and the automatic run

    /// One exchange about the calendar at a time, so a send under way cannot put back what the wearer takes off.
    private static var carrying = false

    static func send(repo: Repository) async throws -> IntervalsICUPlanOutResult? {
        let input = await input(repo: repo)
        return try await carry(repo: repo) { sync in try await sync.sendPlan(input) }
    }

    @discardableResult
    private static func carry(repo: Repository,
                              _ work: (IntervalsICUSync) async throws -> IntervalsICUPlanOutResult?) async throws
        -> IntervalsICUPlanOutResult? {
        while carrying { try await Task.sleep(for: .milliseconds(300)) }
        carrying = true
        defer { carrying = false }
        // Built here, after the wait, with the switch as it stands now.
        guard let sync = await IntervalsICUApp.makeSync(repo: repo) else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        do {
            let result = try await work(sync)
            if let result {
                IntervalsICUDirectionStatus.loadPlanOut().succeeded(count: result.sent + result.removed, now: now).savePlanOut()
            }
            return result
        } catch let error as IntervalsICUError {
            IntervalsICUDirectionStatus.loadPlanOut().failed(error, now: now).savePlanOut()
            throw error
        }
    }

    private static func input(repo: Repository) async -> IntervalsICUPlanOutInput {
        let store = await repo.storeHandle()
        let maximum = ProfileStore().hrMax
        var profile: AthleteProfile?
        if let store { profile = await AthleteModelPass.latest(store: store) }
        return IntervalsICUPlanOutInput(profile: profile, populationMaxHeartRate: maximum > 0 ? Double(maximum) : nil) {
            StudioSessionText.title($0)
        }
    }

    private static func setOn(_ on: Bool) {
        var settings = IntervalsICUSettings.load()
        settings.sendsPlannedSessions = on
        settings.save()
    }
}
