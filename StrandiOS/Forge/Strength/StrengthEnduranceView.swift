#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining
import WhoopStore

/// Strength beside running or cycling: how much at this distance from a race, the sessions with their exercises, and
/// one button that puts them into the library. The phase follows the followed plan's race until another is picked.
///
/// Analysis migration required: no.
struct StrengthEnduranceView: View {
    @EnvironmentObject private var repo: Repository
    @State private var ask = StrengthRound.EnduranceAsk()
    @State private var page: StrengthEndurancePage?
    @State private var saved: UUID?
    @State private var failed = false
    @State private var saving = false
    @State private var photoGone = false
    @State private var explains = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioPhotoHeader(photo: ask.sport == .cycling ? "goalPhoto_ride" : "goalPhoto_run",
                                  eyebrow: page?.race, title: String(localized: "Strength for endurance"), height: 280)
                    .studioPhotoGone($photoGone)
                VStack(alignment: .leading, spacing: 16) {
                    choices
                    if let page {
                        prescription(page)
                        ForEach(page.sessions) { session($0) }
                        actions(page)
                    } else {
                        ForgePageLoading(cards: 2)
                    }
                }
                .padding(16).padding(.bottom, 32)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(ForgeColor.canvas.ignoresSafeArea())
        .studioPhotoPage(title: String(localized: "Strength for endurance"), photoGone: photoGone)
        .tint(ForgeColor.trainingAccent)
        .task(id: ask) { await load() }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Sport", selection: $ask.sport) {
                ForEach([EnduranceStrength.Sport.running, .cycling], id: \.self) { Text(StrengthRoundText.sport($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            choice("When") {
                Picker("When", selection: Binding(get: { ask.phase ?? page?.ownPhase ?? .base }, set: { ask.phase = $0 })) {
                    ForEach(EnduranceStrength.Phase.allCases, id: \.self) { Text(StrengthRoundText.phase($0)).tag($0) }
                }
            }
            choice("Where") {
                Picker("Where", selection: $ask.gear) {
                    ForEach(EnduranceStrength.Gear.allCases, id: \.self) { Text(StrengthRoundText.gear($0)).tag($0) }
                }
            }
            Toggle("With a short session to loosen up", isOn: $ask.mobility)
                .font(ForgeFont.body)
        }
        .forgeCard()
    }

    /// One menu beside its name, under it when the chosen value is too long: a menu wraps its value but keeps the
    /// height of one line, so a long phase ran over the row below.
    private func choice(_ title: LocalizedStringKey, @ViewBuilder menu: () -> some View) -> some View {
        let name = Text(title).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
        let value = menu().pickerStyle(.menu).labelsHidden()
        return ViewThatFits(in: .horizontal) {
            HStack { name; Spacer(minLength: 12); value.fixedSize() }
            VStack(alignment: .leading, spacing: 4) { name; value }
        }
    }

    private func prescription(_ page: StrengthEndurancePage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(page.title).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                Spacer()
                Button { explains = true } label: {
                    Image(systemName: "info.circle").foregroundStyle(ForgeColor.secondary).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Where this comes from"))
                .popover(isPresented: $explains) {
                    Text(StrengthRoundText.enduranceSource).font(ForgeFont.body).padding(16).frame(maxWidth: 320)
                        .fixedSize(horizontal: false, vertical: true)
                        .presentationCompactAdaptation(.popover)
                }
            }
            ForEach(page.lines, id: \.self) { line in
                Text(line).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .forgeCard()
    }

    private func session(_ session: StrengthEndurancePage.Session) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.title).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
            ForEach(Array(session.exercises.enumerated()), id: \.offset) { _, name in
                Text(name).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func actions(_ page: StrengthEndurancePage) -> some View {
        if saved != nil {
            HStack {
                Label("In your routines now", systemImage: "checkmark.circle.fill").font(.system(.callout, weight: .semibold))
                    .foregroundStyle(ForgeColor.text)
                Spacer()
                Button("Undo") { undo() }.font(.system(.callout, weight: .semibold)).frame(minHeight: 44)
            }
            .forgeCard()
        } else if !page.routines.isEmpty {
            Button { save(page) } label: {
                Text("Add to my routines").font(.system(.body, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .modifier(StudioProminentText())
        }
        if failed {
            Text("That could not be saved. Nothing was changed.").font(ForgeFont.caption).foregroundStyle(ForgeColor.text)
        }
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        let next = await StrengthRound.endurance(store: store, ask)
        guard !Task.isCancelled else { return }
        page = next
        saved = nil
    }

    private func save(_ page: StrengthEndurancePage) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            guard let store = await repo.storeHandle() else { failed = true; return }
            saved = await StrengthRound.createEndurance(store: store, page)
            failed = saved == nil
            if saved != nil { await repo.refresh() }
        }
    }

    private func undo() {
        Task {
            guard let id = saved, let store = await repo.storeHandle() else { return }
            let undone = (try? await store.undoTrainingChange(id: id, now: Int(Date().timeIntervalSince1970))) == true
            failed = !undone
            if undone { saved = nil; await repo.refresh(); await load() }
        }
    }
}
#endif
