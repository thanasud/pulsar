import SwiftUI
import StrandCore
import StrandDesign

/// The own records a report can carry: which ones, remembered, and how many entries each brings. Nothing is chosen
/// until the wearer chooses it, because every part leaves the phone with the file.
struct AppointmentReportChoices: View {
    static let key = "report.appointment.parts"

    @Binding var stored: String
    let content: AppointmentReport.Content?

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Add your own records").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text("For an appointment, for example. Only what you switch on is in the file.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(AppointmentReport.Part.allCases, id: \.self) { part in
                Toggle(isOn: binding(part)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(part.title).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                        if let section = content?.sections.first(where: { $0.part == part }) {
                            Text(section.entries == 0 ? "No entries in this period." : "Entries in this period: \(section.entries)")
                                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        }
                    }
                }
                .tint(StrandPalette.accent)
            }
        }
    }

    private func binding(_ part: AppointmentReport.Part) -> Binding<Bool> {
        Binding(get: { AppointmentReport.Part.chosen(stored).contains(part) }, set: { on in
            var parts = AppointmentReport.Part.chosen(stored)
            if on { parts.insert(part) } else { parts.remove(part) }
            stored = AppointmentReport.Part.stored(parts)
        })
    }
}

extension AppointmentReport.Part {
    var title: LocalizedStringKey {
        switch self {
        case .weight: return "Weight"
        case .bloodPressure: return "Blood pressure"
        case .labs: return "Lab values"
        case .medication: return "Medication days"
        }
    }
}

/// The added records on the report page: averages, lowest and highest with their dates. No value is rated.
struct AppointmentReportSections: View {
    let content: AppointmentReport.Content

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            Text("Your own records").font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
            Text("Entered by you or taken over from your health app. NOOP counts them and does not rate them.")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(content.sections) { section in
                NoopCard {
                    VStack(alignment: .leading, spacing: NoopMetrics.space4) {
                        Text(section.part.title).font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                        if section.rows.isEmpty {
                            Text("No entries in this period.").font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        }
                        ForEach(section.rows) { row in
                            if row.id != section.rows.first?.id { Divider().overlay(StrandPalette.hairline) }
                            if section.part == .medication { medication(row) } else { reading(row, weight: section.part == .weight) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func reading(_ row: AppointmentReport.Row, weight: Bool) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline) {
                // The weight has no name of its own: its card says it.
                Text(weight ? "Latest" : LocalizedStringKey(row.name)).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: NoopMetrics.space2)
                Text(verbatim: dated(row.latest, row)).font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
                    .multilineTextAlignment(.trailing)
            }
            if let average = row.average, let low = row.low, let high = row.high {
                ChartFooter([("Average", value(average, row)), ("Lowest", dated(low, row)), ("Highest", dated(high, row)),
                             ("Readings", "\(row.count)")])
            }
            if let reference = row.reference {
                Text("Range on your report: \(reference)").font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func medication(_ row: AppointmentReport.Row) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: row.name).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: NoopMetrics.space2)
                Text("\(row.count) days").font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
            }
            Text(verbatim: days(row)).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let average = row.average, let low = row.low, let high = row.high {
                ChartFooter([("Average a day", value(average, row)), ("Lowest", dated(low, row)), ("Highest", dated(high, row))])
            }
        }
    }

    // MARK: - Text

    private func value(_ number: Double, _ row: AppointmentReport.Row) -> String {
        if row.id == AppointmentReport.Part.weight.rawValue { return UnitFormatter.massFromKilograms(number, system: UnitPrefs.currentSystem()) }
        let text = number.formatted(.number.precision(.fractionLength(row.decimals)).locale(AppLanguage.activeLocale))
        return [text, row.unit].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func dated(_ figure: AppointmentReport.Figure, _ row: AppointmentReport.Row) -> String {
        [figure.value.map { value($0, row) } ?? figure.text ?? "", LabBookView.localDay(key: figure.day)].joined(separator: " · ")
    }

    /// The days as stretches; only the first and the last when there are too many to list.
    private func days(_ row: AppointmentReport.Row) -> String {
        let stretches = row.stretches ?? [.init(from: row.first.day, to: row.latest.day)]
        return stretches.map { s in
            (s.from == s.to ? [s.from] : [s.from, s.to]).map { LabBookView.localDay(key: $0) }.joined(separator: " - ")
        }.joined(separator: ", ")
    }
}
