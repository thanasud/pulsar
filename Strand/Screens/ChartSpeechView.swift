import SwiftUI
import StrandDesign

/// One line or row of bars of a chart, as it is said: its name where several stand side by side, its readings oldest
/// first, and what to call the moment of each ("Mon 3 Mar", "23:10", "Week 4").
struct SpokenSeries {
    struct Reading {
        let x: Double
        let value: Double
        let when: () -> String
    }
    var name = ""
    let readings: [Reading]

    /// How a dated reading names its moment.
    enum Moment { case day, time, month }

    static func dated(_ readings: [(date: Date, value: Double)], as moment: Moment = .day, name: String = "") -> SpokenSeries {
        SpokenSeries(name: name, readings: readings.map { r in
            Reading(x: r.date.timeIntervalSince1970, value: r.value) {
                let style: Date.FormatStyle
                switch moment {
                case .day: style = .dateTime.weekday(.abbreviated).day().month(.wide)
                case .time: style = .dateTime.hour().minute()
                case .month: style = .dateTime.month(.wide).year()
                }
                return r.date.formatted(style.locale(AppLanguage.activeLocale))
            }
        })
    }

    /// Readings placed by position, each with its own words for it.
    static func placed(_ readings: [(at: Double, when: String, value: Double)], name: String = "") -> SpokenSeries {
        SpokenSeries(name: name, readings: readings.map { r in Reading(x: r.at, value: r.value) { r.when } })
    }
}

/// Every chart an app screen draws itself speaks through this: one element with the chart's title, the shared sentence
/// about it (`ChartSpeech`, the same on Android) and an audio graph that plays the readings and steps through them.
extension View {
    func spokenChart(_ title: String, _ series: SpokenSeries, as figure: ChartSpeech.Figure,
                     reference: ChartSpeech.Reference? = nil) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(verbatim: ChartSpeech.summary(series.readings.map(\.value), as: figure, reference: reference)))
            .chartAudio(title, [series], as: figure)
    }

    /// Several series in one chart: each says its own sentence under its name.
    func spokenChart(_ title: String, _ series: [SpokenSeries], as figure: ChartSpeech.Figure) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(verbatim: ChartSpeech.summary(series.map { ($0.name, $0.readings.map(\.value)) }, as: figure)))
            .chartAudio(title, series, as: figure)
    }

    /// The audio graph alone, for a chart that already has words of its own. The points are built when VoiceOver opens
    /// the graph, not while the page draws.
    func chartAudio(_ title: String, _ series: [SpokenSeries], as figure: ChartSpeech.Figure) -> some View {
        audioGraph(AudioGraphPlan.series(
            title: title, xLabel: String(localized: "Time"), yLabel: title,
            named: series.map { one in
                AudioGraphPlan.Series(name: one.name.isEmpty ? title : one.name, points: one.readings.map {
                    AudioGraphPoint(x: $0.x, y: $0.value, label: "\($0.when()), \(figure.text($0.value))")
                })
            }))
    }
}
