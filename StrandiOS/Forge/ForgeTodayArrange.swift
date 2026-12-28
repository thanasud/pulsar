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
            group("Measures", measures)
            group("Cards", cards)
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

    @ViewBuilder private func group(_ title: LocalizedStringKey, _ list: [ForgeTodayWidget]) -> some View {
        if !list.isEmpty {
            let ids = list.map(\.id)
            Section {
                ForEach(list) { w in
                    row(w)
                        .accessibilityAction(named: Text("Move up")) { move(w.id, by: -1, in: ids) }
                        .accessibilityAction(named: Text("Move down")) { move(w.id, by: 1, in: ids) }
                        .accessibilityAction(named: Text("Remove")) { store.remove(w.id) }
                        .listRowBackground(ForgeColor.card)
                }
                .onMove { store.reorder(ids, from: $0, to: $1) }
                .onDelete { offsets in offsets.map { ids[$0] }.forEach(store.remove) }
            } header: { Text(title) }
        }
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
