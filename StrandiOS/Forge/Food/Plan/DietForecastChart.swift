#if os(iOS)
import SwiftUI
import Charts
import StrandCore

/// Where the plan's weight is heading: a band, not a promise. The middle line runs through it, the goal is a quiet
/// rule, the weeks after reaching it read as holding.
struct DietForecastChart: View {
    let forecast: DietForecast.Forecast
    let goalKg: Double?
    /// Weeks shown: a little past the goal when it is in reach, else half a year, at most the whole forecast.
    private var weeks: Int {
        let all = forecast.weeks.count - 1
        guard goalKg != nil else { return min(26, all) }
        guard let range = forecast.goalWeeks else { return all }
        return min(all, max(12, range.upperBound + 6))
    }

    private var shown: [DietForecast.Week] { Array(forecast.weeks.prefix(weeks + 1)) }
    /// Plotted in the unit the labels show, so the axis lands on round pounds under Imperial rather than on round
    /// kilograms printed as "176.4 lb". The forecast itself stays in kilograms.
    private var perKg: Double { DietText.unitSystem == .imperial ? UnitFormatter.poundsPerKilogram : 1 }

    var body: some View {
        Chart {
            ForEach(shown, id: \.week) { w in
                AreaMark(x: .value("Week", w.week), yStart: .value("Low", w.lowKg * perKg), yEnd: .value("High", w.highKg * perKg))
                    .foregroundStyle(ForgeColor.food.opacity(ForgeOpacity.band))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Week", w.week), y: .value("Weight", w.midKg * perKg))
                    .foregroundStyle(ForgeColor.food)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            if let goalKg {
                RuleMark(y: .value("Goal", goalKg * perKg))
                    .foregroundStyle(ForgeColor.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal \(DietText.weight(goalKg))").font(.caption2).foregroundStyle(ForgeColor.secondary)
                    }
            }
        }
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: .stride(by: weeks > 30 ? 8 : 4)) { value in
                AxisGridLine().foregroundStyle(ForgeColor.fill)
                AxisValueLabel { if let w = value.as(Int.self) { Text("Wk \(w)") } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(ForgeColor.fill)
                AxisValueLabel { if let plotted = value.as(Double.self) { Text(DietText.weight(plotted / perKg)) } }
            }
        }
        .frame(height: 200)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(summary))
        .chartAudio(String(localized: "Weight"), [.placed(shown.map {
            (at: Double($0.week), when: String(localized: "Week \($0.week)"), value: $0.midKg)
        })], as: .mass(DietText.unitSystem))
    }

    /// The axis counts in the wearer's own unit, so its steps are round there too.

    private var yDomain: ClosedRange<Double> {
        let values = (shown.flatMap { [$0.lowKg, $0.highKg] } + (goalKg.map { [$0] } ?? [])).map { $0 * perKg }
        let low = (values.min() ?? 0), high = (values.max() ?? 1)
        let pad = max(perKg, (high - low) * 0.1)
        return (low - pad)...(high + pad)
    }

    private var summary: String {
        guard let last = shown.last else { return "" }
        return String(localized: "In \(last.week) weeks about \(DietText.weight(last.midKg)), between \(DietText.weight(last.lowKg)) and \(DietText.weight(last.highKg)).")
    }
}

/// When the goal is reached, in words: a range of weeks, never a date to be held to.
enum DietForecastText {
    static func goal(_ forecast: DietForecast.Forecast, hasGoal: Bool) -> String? {
        guard hasGoal else { return nil }
        guard let range = forecast.goalWeeks else { return String(localized: "Your goal lies beyond a year at this pace.") }
        if range.lowerBound == range.upperBound {
            // One week has its own sentence: "about 1 weeks" read wrong in every language.
            if range.lowerBound == 1 { return String(localized: "Goal in about a week.") }
            return String(localized: "Goal in about \(range.lowerBound) weeks.")
        }
        return String(localized: "Goal in about \(range.lowerBound) to \(range.upperBound) weeks.")
    }
}

/// A picture card for a choice: still life on top, the words under it, a check when chosen.
struct DietChoiceCard: View {
    /// Nil for a card that only differs in its words, so one picture is not repeated down a list.
    let image: String?
    let title: String
    let detail: String
    var badge: String? = nil
    var effort: Int? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                if let image {
                    Image(image).resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: 96).clipped()
                        .clipShape(.rect(cornerRadius: ForgeRadius.inner))
                        .accessibilityHidden(true)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline).foregroundStyle(ForgeColor.text)
                    Spacer(minLength: 4)
                    if let effort { DietEffortDots(effort: effort) }
                }
                if let badge {
                    Text(badge).font(.caption.weight(.semibold)).foregroundStyle(ForgeColor.accent)
                }
                Text(detail).font(.footnote).foregroundStyle(ForgeColor.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ForgeColor.fill.opacity(0.6), in: .rect(cornerRadius: ForgeRadius.card))
            .overlay {
                RoundedRectangle(cornerRadius: ForgeRadius.card)
                    .strokeBorder(selected ? ForgeColor.accent : .clear, lineWidth: 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Effort as five small dots, the number in words for VoiceOver.
struct DietEffortDots: View {
    let effort: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { i in
                Circle().fill(i <= effort ? DietText.effortTint(Double(effort)) : ForgeColor.fill).frame(width: 6, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Effort \(effort) of 5"))
    }
}

/// One of the planner's explainer cards: a calm picture, a title, a few sentences, the sources behind the button.
struct DietExplainCard: View {
    let image: String?
    let title: String
    let text: String
    var sources: String = DietText.sources
    @State private var expanded = false

    /// The first two sentences, shown before "Read more"; a short text shows whole.
    private var lead: String {
        var count = 0
        for i in text.indices {
            let c = text[i]
            if c == "。" || c == "！" || c == "？" || ((c == "." || c == "!" || c == "?") && text.index(after: i) < text.endIndex && text[text.index(after: i)] == " ") {
                count += 1
                if count == 2 { return String(text[...i]) }
            }
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let image {
                Image(image).resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: 150).clipped()
                    .clipShape(.rect(cornerRadius: ForgeRadius.inner))
                    .accessibilityHidden(true)
            }
            Text(title).font(.headline).foregroundStyle(ForgeColor.text)
            Text(expanded ? text : lead).font(.subheadline).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if expanded {
                Text(sources).font(.caption).foregroundStyle(ForgeColor.secondary)
            }
            Button(expanded ? String(localized: "Show less") : String(localized: "Read more")) {
                withAnimation(.smooth) { expanded.toggle() }
            }
            .font(.subheadline.weight(.semibold)).tint(ForgeColor.accent)
            .frame(minHeight: 44)
        }
        .forgeCard(padding: 12)
    }
}
#endif
