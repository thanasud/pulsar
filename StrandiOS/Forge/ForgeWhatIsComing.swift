import StrandAnalytics
import StrandCore
import StrandDesign
import SwiftUI

/// The first-week line on Today, which opens the list of what is still coming (`WhatIsComing`) while something is.
/// Once everything is there the line is only a line, as before.
struct ForgeWhatIsComingLine: View {
    let text: String
    var onClose: (() -> Void)? = nil

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var rows: [WhatIsComing.Row] = []
    @State private var open = false

    var body: some View {
        Group {
            if WhatIsComing.isComplete(rows) {
                ForgeFirstWeekLine(text: text, onClose: onClose)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForgeFirstWeekLine(text: text, onClose: onClose)
                    Button { open = true } label: {
                        HStack(spacing: 4) {
                            Text(WhatIsComing.title)
                            Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
                        }
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(ForgeColor.accent)
                        // Under the words of the line above, past its symbol.
                        .padding(.leading, 28)
                        .frame(maxWidth: .infinity, minHeight: NoopButtonMetrics.minHitTarget, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                // The words of the line open it too; its cross keeps its own tap.
                .contentShape(Rectangle())
                .onTapGesture { open = true }
            }
        }
        .task(id: repo.refreshSeq) { await load() }
        .sheet(isPresented: $open) { ForgeWhatIsComingSheet(rows: rows) }
    }

    private func load() async {
        rows = WhatIsComing.rows(
            days: repo.days, sleeps: repo.sleeps, ageLessGap: await HealthspanSnapshot.gap(repo: repo),
            hasAgeLess: !(await repo.healthspanSeries(key: DailyAnalysis.healthspanAgeKey, days: nil)).isEmpty,
            hasSex: HealthspanEngine.Sex(profileValue: profile.sex) != nil, now: Date())
    }
}

private struct ForgeWhatIsComingSheet: View {
    let rows: [WhatIsComing.Row]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows, id: \.item) { row in
                            if row.item != rows.first?.item { Divider() }
                            self.row(row)
                        }
                    }
                    .forgeCard(radius: ForgeRadius.card, padding: 16)
                    Text(WhatIsComing.footer)
                        .font(ForgeFont.caption)
                        .foregroundStyle(ForgeColor.secondary)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .background(StrandPalette.surfaceBase.ignoresSafeArea())
            .navigationTitle(WhatIsComing.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ row: WhatIsComing.Row) -> some View {
        let ready = row.progress == .ready
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(WhatIsComing.name(row.item))
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(ForgeColor.text)
                Text(WhatIsComing.detail(row.item))
                    .font(ForgeFont.caption)
                    .foregroundStyle(ForgeColor.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if ready {
                Label(WhatIsComing.status(row.progress), systemImage: "checkmark")
                    .foregroundStyle(ForgeColor.accent)
            } else {
                Text(WhatIsComing.status(row.progress))
                    .foregroundStyle(ForgeColor.text)
                    .multilineTextAlignment(.trailing)
            }
        }
        .font(.system(.subheadline, weight: .semibold))
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
