#if os(iOS)
import SwiftUI
import Charts
import StrandCore
import WhoopStore

/// The last weeks' notes as bars on a labelled 0 to 10 axis, each bar the seven days ending on its date.
struct FoodNoteTrend: View {
    let notes: [FoodQuality.Note]
    @State private var picked: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The touched week in words, or how to get them.
            if let note = notes.first(where: { label($0.day) == picked }) {
                Text("7 days to \(label(note.day)): \(FoodText.note(note.score)) of 10")
                    .font(.footnote.weight(.semibold)).foregroundStyle(ForgeColor.text)
            } else {
                Text("Touch a bar to see its week.").font(.footnote).foregroundStyle(ForgeColor.secondary)
            }
            chart
        }
    }

    private var chart: some View {
        Chart(notes, id: \.day) { note in
            BarMark(x: .value("Week", label(note.day)), y: .value("Note", note.score), width: .ratio(0.6))
                .foregroundStyle(ForgeColor.nutrientLeaf.gradient)
                .clipShape(.rect(cornerRadius: 4))
                .annotation(position: .top) {
                    Text(FoodText.note(note.score)).font(.caption2.weight(.semibold)).foregroundStyle(ForgeColor.secondary)
                        .monospacedDigit()
                }
        }
        .chartXSelection(value: $picked)
        .chartYScale(domain: 0...10)
        .chartYAxis { AxisMarks(values: [0, 5, 10]) }
        .frame(height: 160)
        .padding(.vertical, 8)
        .spokenChart(String(localized: "Food note of the last weeks"), .dated(notes.compactMap { note in
            WeightSeries.date(forDay: note.day).map { (date: $0, value: note.score) }
        }), as: .number(decimals: 1))
    }

    private func label(_ day: String) -> String {
        guard let date = WeightSeries.date(forDay: day) else { return day }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
#endif
