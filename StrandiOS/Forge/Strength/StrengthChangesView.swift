#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining
import WhoopStore

/// What a workout, the coach or an offer changed in the routines and plans, newest first, each with its undo.
///
/// Analysis migration required: no.
struct StrengthChangesView: View {
    @EnvironmentObject private var repo: Repository
    @State private var rows: [TrainingChangeRow]?
    @State private var refused: String?
    @State private var scrolledPast = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForgeDetailHeader(overline: nil, title: String(localized: "Changes to your plan"), scrolledPast: $scrolledPast,
                                  picture: PagePicture(symbol: "arrow.uturn.backward", accent: "dumbbell.fill",
                                                       tint: ForgeColor.trainingData))
                if let rows {
                    if rows.isEmpty { empty } else { list(rows) }
                } else {
                    ForgePageLoading(cards: 1)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .training))
        .forgeDetailBar(title: String(localized: "Changes to your plan"), showsTitle: scrolledPast)
        .task { await load() }
    }

    private var empty: some View {
        Text("Nothing was changed yet. What a workout, the coach or an offer changes appears here, and you can undo it.")
            .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary).padding(.horizontal, 4)
    }

    private func list(_ rows: [TrainingChangeRow]) -> some View {
        ForgeGroup {
            ForEach(rows) { row in
                if row != rows.first { ForgeRowDivider(inset: 16) }
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.system(.callout, weight: .semibold)).foregroundStyle(ForgeColor.text)
                        Text(row.line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        Text(Date(timeIntervalSince1970: TimeInterval(row.at)), format: .dateTime.day().month().hour().minute())
                            .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                        if refused == row.id {
                            Text("Edited since, so it stays as it is.").font(ForgeFont.caption.weight(.semibold))
                                .foregroundStyle(ForgeColor.text)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 8)
                    if row.isUndone {
                        Text("Taken back").font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                            .frame(minHeight: 44)
                    } else {
                        Button("Undo") { undo(row) }
                            .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.trainingAccent)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { rows = []; return }
        rows = ((try? await store.trainingChanges()) ?? []).map(TrainingChangeRow.init)
    }

    private func undo(_ row: TrainingChangeRow) {
        Task {
            guard let id = UUID(uuidString: row.id), let store = await repo.storeHandle() else { return }
            let undone = (try? await store.undoTrainingChange(id: id, now: Int(Date().timeIntervalSince1970))) == true
            refused = undone ? nil : row.id
            if undone { await repo.refresh() }
            await load()
        }
    }
}
#endif
