#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore

// Arrange Today (design A, 13.5.0): the measures and the cards on Today as a plain list to move, remove and add.
// Removing only takes it off Today; the gallery brings it back. Analysis migration required: no.

struct ForgeTodayArrange: View {
    @ObservedObject private var store = ForgeTodayWidgetStore.shared
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleEnabled = false
    @State private var adding = false
    /// What was removed last, offered back at the foot of its group.
    @State private var removed: (widget: ForgeTodayWidget, index: Int)?
    @State private var scrolledPast = false

    var body: some View {
        let measures = store.widgets.filter(\.isUsualRow)
        let cards = ForgeTodayWidget.cards(store.widgets, cycleEnabled: cycleEnabled, profile: profile, repo: repo)
        let title = String(localized: "Arrange Today")
        List {
            ForgeDetailHeader(overline: nil, title: title, scrolledPast: $scrolledPast)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
                .moveDisabled(true)
                .deleteDisabled(true)
            group("Measures", measures, removed: removed.map(\.widget).flatMap { $0.isUsualRow ? $0 : nil })
            group("Cards", cards, removed: removed.map(\.widget).flatMap { $0.isUsualRow ? nil : $0 })
            Section {
                Button { adding = true } label: {
                    Label("Add", systemImage: "plus.circle.fill")
                        .font(ForgeFont.body).foregroundStyle(ForgeColor.accent)
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .listRowBackground(ForgeColor.card)
            }
        }
        // Always in edit mode: the handles and the remove buttons are the page.
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(ForgeColor.canvas.ignoresSafeArea())
        .forgeDetailBar(title: title, showsTitle: scrolledPast)
        .sheet(isPresented: $adding) { ForgeWidgetGallery() }
        .sensoryFeedback(.selection, trigger: store.widgets.map(\.id))
    }

    @ViewBuilder private func group(_ title: LocalizedStringKey, _ list: [ForgeTodayWidget],
                                    removed gone: ForgeTodayWidget?) -> some View {
        if !list.isEmpty || gone != nil {
            let ids = list.map(\.id)
            Section {
                ForEach(list) { w in
                    row(w)
                        .accessibilityAction(named: Text("Move up")) { move(w.id, by: -1, in: ids) }
                        .accessibilityAction(named: Text("Move down")) { move(w.id, by: 1, in: ids) }
                        .accessibilityAction(named: Text("Remove")) { remove(w.id) }
                        .listRowBackground(ForgeColor.card)
                }
                .onMove { store.reorder(ids, from: $0, to: $1) }
                .onDelete { offsets in offsets.map { ids[$0] }.forEach(remove) }
                // Not while it is back on the page (added again from the gallery).
                if let gone, !store.widgets.contains(where: { $0.kind == gone.kind && $0.key == gone.key
                    && $0.source == gone.source && ($0.wide ?? false) == (gone.wide ?? false) }) {
                    Button {
                        if let removed { store.insert(removed.widget, at: removed.index) }
                        removed = nil
                    } label: {
                        Label(String(localized: "Add back \(gone.name.title)"), systemImage: "arrow.uturn.backward")
                            .font(ForgeFont.body).foregroundStyle(ForgeColor.accent)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .listRowBackground(ForgeColor.card)
                }
            } header: { Text(title) }
        }
    }

    private func remove(_ id: UUID) {
        guard let index = store.widgets.firstIndex(where: { $0.id == id }) else { return }
        removed = (store.widgets[index], index)
        store.remove(id)
    }

    private func move(_ id: UUID, by delta: Int, in ids: [UUID]) {
        guard let from = ids.firstIndex(of: id), ids.indices.contains(from + delta) else { return }
        store.reorder(ids, from: IndexSet(integer: from), to: delta > 0 ? from + 2 : from - 1)
    }

    private func row(_ w: ForgeTodayWidget) -> some View {
        let name = w.name
        return HStack(spacing: 12) {
            Image(systemName: name.symbol).font(.system(.body)).foregroundStyle(ForgeColor.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(verbatim: name.title).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            // A measure is a row whatever its size; only cards have a real choice.
            if w.kind != .measure, w.resizable {
                Button { store.cycleSize(w.id) } label: {
                    Text(verbatim: Self.sizeName(w.size))
                        .font(.system(.subheadline)).foregroundStyle(ForgeColor.accent)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Change size"))
                .accessibilityValue(Text(verbatim: Self.sizeName(w.size)))
            }
        }
    }

    private static func sizeName(_ size: ForgeTodayWidget.Size) -> String {
        switch size {
        case .small: return String(localized: "Small")
        case .medium: return String(localized: "Half")
        case .wide: return String(localized: "Wide")
        }
    }
}
#endif
