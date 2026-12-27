import Foundation

// Analysis migration required: no. Presentation: the sentence TalkBack says about a chart, worded by the iPhone's own
// `ChartSpeech`.

/// One chart's values and how they are said, in; its spoken sentence, out. Pure: it reads nothing stored.
enum CoreChartSpeech {
    static func run(_ args: [String: Any]) -> String {
        func number(_ k: String) -> Double? { (args[k] as? NSNumber)?.doubleValue }
        func values(_ from: [String: Any]) -> [Double] {
            (from["values"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
        }
        let figure: ChartSpeech.Figure
        switch args["figure"] as? String {
        case "percent": figure = .percent
        case "duration": figure = .duration
        case "mass": figure = .mass((args["pounds"] as? NSNumber)?.boolValue == true ? .imperial : .metric)
        default: figure = .number(decimals: Int(number("decimals") ?? 0), unit: args["unit"] as? String ?? "")
        }
        // Several lines in one chart, each with its name.
        if let series = args["series"] as? [[String: Any]] {
            return CoreRead.json(["text": ChartSpeech.summary(series.map { ($0["name"] as? String ?? "", values($0)) }, as: figure)])
        }
        let reference: ChartSpeech.Reference?
        switch args["reference"] as? String {
        case "usual"?: reference = number("referenceValue").map { .usual($0) }
        case "need"?: reference = number("referenceValue").map { .need($0) }
        case "goal"?: reference = number("referenceValue").map { .goal($0) }
        default: reference = nil
        }
        return CoreRead.json(["text": ChartSpeech.summary(values(args), as: figure, reference: reference)])
    }
}
