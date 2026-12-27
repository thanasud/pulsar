import Foundation
import StrandAnalytics

/// What a chart shows, in one sentence for VoiceOver and TalkBack: its range, its latest value and where it is going.
/// The iPhone, the Mac and Android (`CoreChartSpeech`) all say this one, so a chart sounds the same on every phone.
enum ChartSpeech {
    /// How a value of the chart is said.
    enum Figure: Equatable {
        /// A number with its unit, "62 bpm"; an empty unit leaves the number alone.
        case number(decimals: Int = 0, unit: String = "")
        /// 0 to 100.
        case percent
        /// Minutes, said as hours and minutes.
        case duration
        /// Kilograms, said in the wearer's unit.
        case mass(UnitSystem)

        func text(_ value: Double) -> String {
            guard value.isFinite else { return "—" }
            switch self {
            case .number(let decimals, let unit):
                let number = decimals <= 0 ? "\(Int(value.rounded()))"
                    : UnitFormatter.localizedMark(String(format: "%.\(decimals)f", value))
                return unit.isEmpty ? number : number + " " + unit
            case .percent:
                return UnitFormatter.percent(value)
            case .duration:
                let total = max(0, Int(value.rounded())), h = total / 60, m = total % 60
                if h == 0 { return String(localized: "\(m) min") }
                return m == 0 ? String(localized: "\(h) h") : String(localized: "\(h) h \(m) min")
            case .mass(let system):
                return UnitFormatter.massFromKilograms(value, system: system)
            }
        }
    }

    /// The line a chart is measured against.
    enum Reference: Equatable { case usual(Double), need(Double), goal(Double) }

    /// "Lowest 41, highest 88, latest 72, rising". A direction is said only where the values show one
    /// (`SeriesDirection`), and one reading is said as one.
    static func summary(_ values: [Double], as figure: Figure, reference: Reference? = nil) -> String {
        let v = values.filter(\.isFinite)
        guard let latest = v.last, let low = v.min(), let high = v.max() else { return String(localized: "No data") }
        var parts: [String]
        let lowText = figure.text(low), highText = figure.text(high)
        if v.count == 1 {
            parts = [String(localized: "One reading: \(figure.text(latest))")]
        } else if lowText == highText {
            parts = [String(localized: "Steady at \(figure.text(latest))")]
        } else {
            parts = [String(localized: "Lowest \(lowText), highest \(highText), latest \(figure.text(latest))")]
            switch SeriesDirection.read(v) {
            case .rising?: parts.append(String(localized: "rising"))
            case .falling?: parts.append(String(localized: "falling"))
            case .unclear?: parts.append(String(localized: "no clear direction"))
            case nil: break
            }
        }
        switch reference {
        case .usual(let r)?: parts.append(String(localized: "usually \(figure.text(r))"))
        case .need(let r)?: parts.append(String(localized: "need \(figure.text(r))"))
        case .goal(let r)?: parts.append(String(localized: "goal \(figure.text(r))"))
        case nil: break
        }
        return parts.joined(separator: ", ")
    }

    /// Several lines in one chart, each under its name: "This week: lowest …. Last week: …". One without a reading
    /// is left out.
    static func summary(_ series: [(name: String, values: [Double])], as figure: Figure) -> String {
        let said = series.filter { $0.values.contains(where: \.isFinite) }
        guard !said.isEmpty else { return String(localized: "No data") }
        return said.map { $0.name + ": " + summary($0.values, as: figure) }.joined(separator: ". ")
    }
}
