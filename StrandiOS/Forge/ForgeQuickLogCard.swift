#if os(iOS)
import StrandCore
import StrandDesign
import SwiftUI
import WhoopStore

/// Mood and medication logged where the plus sheet opens: one tap on a face or on a medication the wearer takes
/// enters it for now, and the line below takes it back. The rules are the core's (`QuickLog`), shared with the Log
/// widget and the Shortcuts. A medication nobody uses yet is not shown; the grid's Medication entry opens the journal.
struct ForgeQuickLogCard: View {
    /// Whether the card lists medication of its own.
    @Binding var showsMedication: Bool
    @EnvironmentObject private var repo: Repository
    @State private var items: [QuickLog.Item] = []
    /// Each entry's token for its next tap; a new one once it is stored.
    @State private var tokens: [String: String] = [:]
    @State private var last: (item: QuickLog.Item, scale: Int?, receipt: QuickLog.Receipt)?
    @State private var failed = false

    private var mood: QuickLog.Item? { items.first { $0.id == QuickLog.mood } }
    private var medications: [QuickLog.Item] { items.filter { $0.medication && $0.active } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let mood { faces(mood) }
            if !medications.isEmpty {
                Text("Medication").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                FlowRows(spacing: 8) { ForEach(medications) { chip($0) } }
            }
            if failed {
                Text("Not saved. Try again.").font(ForgeFont.caption).foregroundStyle(StrandPalette.statusWarning)
            } else if let last {
                undoLine(last.item, scale: last.scale)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 12)
        // The card stands from the first frame, so the sheet does not jump when the entries arrive.
        .frame(minHeight: 84)
        .task { await load() }
    }

    private func faces(_ mood: QuickLog.Item) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Mood today").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            HStack(spacing: 4) {
                ForEach(mood.steps, id: \.value) { step in
                    Button { Task { await log(mood, scale: step.value) } } label: {
                        Text(verbatim: step.emoji).font(.title2)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Capsule().fill(mood.scale == step.value ? ForgeColor.accent.opacity(0.22) : Color.clear))
                            .opacity(mood.scale == nil || mood.scale == step.value ? 1 : 0.5)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: step.word))
                    .accessibilityAddTraits(mood.scale == step.value ? .isSelected : [])
                }
            }
        }
    }

    private func chip(_ item: QuickLog.Item) -> some View {
        Button { Task { await log(item, scale: nil) } } label: {
            HStack(spacing: 8) {
                Image(systemName: item.logged ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.accent)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: item.name).font(.system(.callout, weight: .medium)).foregroundStyle(ForgeColor.text)
                    if let line = second(item) {
                        Text(verbatim: line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .frame(minHeight: 44)
            .background(Capsule().fill(ForgeColor.fill))
        }
        .buttonStyle(.plain)
        .accessibilityHint(item.logged ? Text("Logged") : Text("Tap to log"))
    }

    /// The amount a tap enters, then when it was logged today: "30 mg · 08:12".
    private func second(_ item: QuickLog.Item) -> String? {
        let time = item.logged ? item.loggedAt.map { clock($0) } : nil
        let parts = [item.detail, time, item.tally].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func clock(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts))
            .formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(AppLanguage.activeLocale))
    }

    private func undoLine(_ item: QuickLog.Item, scale: Int?) -> some View {
        let word = scale.flatMap { value in item.steps.first { $0.value == value }?.word }
        return HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(StrandPalette.statusPositive).accessibilityHidden(true)
            Text("Logged: \([item.name, word ?? item.detail].compactMap { $0 }.joined(separator: ", "))")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.text).lineLimit(2)
            Spacer(minLength: 8)
            Button { Task { await undo() } } label: {
                Text("Undo").font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.accent)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func load() async {
        guard let board = await QuickLogWidgetBridge.board(repo: repo) else { return }
        items = board.items
        showsMedication = !medications.isEmpty
        for item in items where tokens[item.id] == nil { tokens[item.id] = UUID().uuidString }
    }

    private func log(_ item: QuickLog.Item, scale: Int?) async {
        guard let token = tokens[item.id],
              QuickLog.counts(token: token, current: token, loggedAt: scale == nil ? item.loggedAt : nil) else { return }
        guard let receipt = await QuickLogWidgetBridge.store(repo: repo, id: item.id, token: token, amount: item.amount,
                                                             unit: item.unit, scale: scale) else { failed = true; return }
        failed = false
        // The second of two quick taps carried the same token: the entry is stored, its undo line stands already.
        if tokens[item.id] == token { tokens[item.id] = UUID().uuidString }
        if receipt.logged { withAnimation(.smooth) { last = (item, scale, receipt) } }
        await load()
        await QuickLogWidgetBridge.refresh(repo: repo)
    }

    private func undo() async {
        guard let taken = last, let store = await repo.storeHandle() else { return }
        // Refused when the entry was changed since; then there is nothing left to take back here either.
        guard (try? await JournalBook.undo(taken.receipt.change, store: store)) != nil else { failed = true; return }
        failed = false
        withAnimation(.smooth) { last = nil }
        repo.journalWritten(day: taken.receipt.day, answersDay: false)
        await load()
        await QuickLogWidgetBridge.refresh(repo: repo)
    }
}
#endif
