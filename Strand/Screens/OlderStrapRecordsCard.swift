import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

/// Records from before a strap was paired: the state Today and Devices both show, and carrying out the answer
/// (`OlderStrapRecords`). One model, so an answer given on one page is gone from the other.
@MainActor
final class OlderStrapRecordsModel: ObservableObject {
    static let shared = OlderStrapRecordsModel()

    @Published private(set) var statuses: [OlderStrapRecords.Status] = []
    /// The pairing whose answer is being carried out.
    @Published private(set) var working: Int64?
    /// What the last answer did, until the wearer closes it.
    @Published private(set) var notice: String?
    /// A Keep that stopped is tried again once per start and on the wearer's tap, not every minute.
    private var stopped = Set<Int64>()
    /// What `refresh` carries on. The model owns it, so leaving the page that started it does not stop it.
    private var carryingOn: Task<Void, Never>?

    /// Read the state, and carry on what an earlier start left unfinished.
    func refresh(app: AppModel) async {
        guard !LiveStoreReplacement.happened else {
            notice = OlderStrapRecordsText.restartFirst
            return
        }
        guard working == nil, let store = await app.repo.storeHandle() else { return }
        await read(store)
        guard carryingOn == nil else { return }
        carryingOn = Task {
            if let unfinished = statuses.first(where: { $0.phase == .keeping && !stopped.contains($0.pairingId) }) {
                await keep(unfinished.pairingId, app: app)
            } else {
                await score(store, app: app)
            }
            carryingOn = nil
        }
    }

    func keep(_ pairingId: Int64, app: AppModel) async {
        guard !LiveStoreReplacement.happened else {
            notice = OlderStrapRecordsText.restartFirst
            return
        }
        guard working == nil, let store = await app.repo.storeHandle() else { return }
        working = pairingId
        notice = nil
        let archive = RawHistoryArchive(subLagInterp: { PuffinExperiment.ppgHrSubLagInterpEnabled })
        do {
            let result = try await OlderStrapRecords.keep(
                pairingId: pairingId, store: store, subLagInterp: PuffinExperiment.ppgHrSubLagInterpEnabled,
                archiveUnreadable: { frames, family in
                    // Durable before the day moves, as in an offload, and off the main actor.
                    let result = await Task.detached(priority: .utility) {
                        archive.archive(frames, trim: 0, family: family)
                    }.value
                    if case .failed = result { return false }
                    return true
                })
            stopped.remove(pairingId)
            let text = OlderStrapRecordsText.kept(result)
            notice = text.isEmpty ? nil : text
        } catch is CancellationError {
            // Stopped from outside, not failed: `refresh` carries on.
        } catch {
            stopped.insert(pairingId)
            app.live.append(log: "Older strap records keep failed: \(error.localizedDescription)")
            notice = OlderStrapRecordsText.keepFailed
        }
        await read(store)
        await score(store, app: app)
        working = nil
    }

    func delete(_ pairingId: Int64, app: AppModel) async {
        guard !LiveStoreReplacement.happened else {
            notice = OlderStrapRecordsText.restartFirst
            return
        }
        guard working == nil, let store = await app.repo.storeHandle() else { return }
        working = pairingId
        notice = nil
        do {
            try await OlderStrapRecords.delete(pairingId: pairingId, store: store)
            notice = OlderStrapRecordsText.deleted
        } catch { notice = OlderStrapRecordsText.deleteFailed }
        await read(store)
        working = nil
    }

    func closeNotice() { notice = nil }

    private func read(_ store: WhoopStore) async {
        guard let next = try? await OlderStrapRecords.status(store: store), next != statuses else { return }
        statuses = next
    }

    /// The filled days, scored by the ordinary pass; unchanged days are reused.
    private func score(_ store: WhoopStore, app: AppModel) async {
        guard let due = try? await OlderStrapRecords.scoreDue(store: store) else { return }
        let engine = app.intelligence
        await engine.scoringKeptOlderDays(store: store) {
            await engine.analyzeRecent(maxDays: due.maxDays, force: true, allowDayReuse: true,
                                       reason: .rawMutation, triggerLabel: "older-strap-days")
        }
        await app.repo.refresh()
    }
}

/// The question itself. Today shows it while it waits for an answer or is being carried out; Devices also shows records
/// that are still arriving and those that stayed out, so it can always be found again.
struct OlderStrapRecordsCard: View {
    enum Place { case today, devices }
    let place: Place

    @EnvironmentObject private var app: AppModel
    @ObservedObject private var older = OlderStrapRecordsModel.shared
    @State private var deleting: OlderStrapRecords.Status?

    private var shown: [OlderStrapRecords.Status] {
        older.statuses.filter { place == .devices || $0.phase == .ask || $0.phase == .keeping }
    }

    var body: some View {
        Group {
            if older.notice != nil || !shown.isEmpty {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    if let notice = older.notice { noticeCard(notice) }
                    ForEach(shown) { card($0) }
                }
                // On what is drawn, not on the Group: SwiftUI drops a sheet on a view that is empty.
                .sheet(item: $deleting) { status in
                    OlderStrapRecordsDeleteSheet { Task { await older.delete(status.pairingId, app: app) } }
                }
            }
        }
        .animation(.snappy, value: older.statuses)
        .animation(.snappy, value: older.notice)
    }

    private func card(_ status: OlderStrapRecords.Status) -> some View {
        let words = OlderStrapRecordsText.words(status)
        let busy = older.working == status.pairingId
        return NoopCard(padding: 14) {
            VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(StrandPalette.textSecondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: words.title)
                            .font(StrandFont.headline)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text(verbatim: words.detail)
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if busy { ProgressView().controlSize(.small) }
                }
                if LiveStoreReplacement.happened {
                    Text(verbatim: OlderStrapRecordsText.restartFirst)
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if words.keep != nil || words.delete != nil {
                    // The same weight for both: neither answer is suggested.
                    HStack(spacing: NoopMetrics.space2) {
                        if let keep = words.keep {
                            Button { Task { await older.keep(status.pairingId, app: app) } } label: { Text(verbatim: keep) }
                        }
                        if let delete = words.delete {
                            Button { deleting = status } label: { Text(verbatim: delete) }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(older.working != nil)
                } else if status.phase == .keeping, older.working == nil {
                    Button("Try again") { Task { await older.keep(status.pairingId, app: app) } }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func noticeCard(_ text: String) -> some View {
        NoopCard(padding: 14) {
            HStack(alignment: .top, spacing: 12) {
                Text(verbatim: text)
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { older.closeNotice() } label: { Image(systemName: "xmark").font(StrandFont.subhead) }
                    .buttonStyle(.plain)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .accessibilityLabel("Close")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Deleting is for good, so it takes the typed word, as merging two WHOOP entries does.
private struct OlderStrapRecordsDeleteSheet: View {
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    private let words = OlderStrapRecordsText.Confirm.current

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            Text(verbatim: words.title)
                .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
            Text(verbatim: words.detail)
                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: words.hint)
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
            TextField(words.word, text: $typed)
                .textFieldStyle(.plain)
                .font(StrandFont.body)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                #endif
                .padding(12)
                .background(StrandPalette.surfaceInset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityLabel("Confirmation word")
            HStack(spacing: NoopMetrics.space2) {
                Button(role: .cancel) { dismiss() } label: { Text(verbatim: words.cancel) }
                    .buttonStyle(.bordered)
                Spacer()
                Button {
                    dismiss()
                    onDelete()
                } label: { Text(verbatim: words.delete) }
                    .buttonStyle(.noopProminent)
                    .appleInspiredTint("deviceSetup")
                    .disabled(!words.matches(typed))
            }
        }
        .padding(NoopMetrics.space4)
        .presentationDetents([.medium])
    }
}

/// Keeps the question current while a page with the card is on screen. In the page's background and not on the card:
/// the card draws nothing until there is something to say, and SwiftUI never runs a task on nothing.
struct OlderStrapRecordsTicker: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                while !Task.isCancelled {
                    await OlderStrapRecordsModel.shared.refresh(app: app)
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }
}
