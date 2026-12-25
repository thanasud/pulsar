import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

// What the journal went with (journal plan 2026-12-07, section 2 item 9): the stored comparisons of the daily
// analysis pass, split into what helps and what holds back, for the body and for the feelings. Nothing is
// computed here; the screen reads `behaviourEffect` through the model.
//
// Analysis migration required: no.

struct JournalEffectsSection: View {
    @ObservedObject var model: JournalBookModel
    @State private var side: Side = .body

    enum Side: String, CaseIterable, Identifiable {
        case body, feelings
        var id: String { rawValue }
        var label: String {
            switch self {
            case .body: return String(localized: "Body")
            case .feelings: return String(localized: "Feelings")
            }
        }
    }

    private var name: (String) -> String {
        let entries = model.entries
        return { key in
            let id = key.split(separator: ".").first.map(String.init) ?? key
            return entries[key]?.name ?? entries[id]?.name ?? JournalAnswers.label(forStored: key, languageTag: JournalLanguage.tag)
        }
    }

    /// The step an entry's amount is compared in, as the core wrote it for the entry.
    private func step(_ key: String) -> String? {
        model.entries[key]?.effectStep ?? model.entries[key.split(separator: ".").first.map(String.init) ?? key]?.effectStep
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isSunday, let week = model.week, week.daysAnswered > 0 { weekCard(week) }
            SegmentedPillControl(Side.allCases, selection: $side) { $0.label }
            let cards = JournalInsights.cards(model.effects, feelings: side == .feelings)
            if cards.helps.isEmpty && cards.holdsBack.isEmpty {
                NoopCard(padding: 16) {
                    Text(!model.historyLoaded ? "Looking at your answers…" : side == .body
                         ? "Nothing clear yet. Each entry needs days with it and days without it; the lines below say how many."
                         : "Nothing clear yet. The day check at the top of the journal feeds this side.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !cards.helps.isEmpty {
                list(title: side == .body ? String(localized: "What helps you") : String(localized: "What lifts you"),
                     rows: cards.helps, color: StrandPalette.chargeColor)
            }
            if !cards.holdsBack.isEmpty {
                list(title: side == .body ? String(localized: "What holds you back") : String(localized: "What weighs on you"),
                     rows: cards.holdsBack, color: StrandPalette.effortColor)
            }
            progressCard
            Text("What went together on your days, not what caused it. Sick and travel days are left out; training and sleep length are taken into account where there are enough days.")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var isSunday: Bool { Calendar.current.component(.weekday, from: Date()) == 1 }

    private func list(title: String, rows: [BehaviourEffectRow], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: title).strandOverline()
            NoopCard(padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(rows.prefix(6).enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: 12) {
                            Circle().fill(color).frame(width: 8, height: 8).padding(.top, 6)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: name(row.behaviourId))
                                    .font(StrandFont.subhead.weight(.semibold)).foregroundStyle(StrandPalette.textPrimary)
                                Text(verbatim: JournalEffectText.line(row, step: step(row.behaviourId)))
                                    .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(verbatim: [JournalEffectText.stage(row), String(localized: "\(row.nWith) days with it, \(row.nWithout) without")].joined(separator: " · "))
                                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var progressCard: some View {
        let lines = model.progress.prefix(4)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("On the way").strandOverline()
                NoopCard(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(lines), id: \.behaviourId) { p in
                            Text(verbatim: JournalProgressText.line(p, name: name(p.behaviourId)))
                                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func weekCard(_ week: JournalInsights.WeekSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your week").strandOverline()
            NoopCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Journal filled in on \(week.daysAnswered) of 7 days.")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    let top = week.totals.prefix(3).map { t -> String in
                        let amount = t.amount.map { " (" + JournalFormat.amount($0, entry: model.entries[t.behaviourId]) + ")" } ?? ""
                        return "\(name(t.behaviourId)) \(t.days)×\(amount)"
                    }
                    if !top.isEmpty {
                        Text(verbatim: top.joined(separator: " · "))
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    }
                    if let h = week.highlight {
                        Text(verbatim: "\(name(h.behaviourId)): \(JournalEffectText.line(h))")
                            .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
