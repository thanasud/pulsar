import SwiftUI
import StrandAnalytics
import StrandDesign

/// Today's "What changed" card: every key measure's mean over the last days against the same span before it, ranked by
/// how far it moved and by whether that move is good for the wearer. The Trends page has its own reading, against the
/// wearer's usual (`TrendsPageModel.changes`).
enum TrendsChangeSummary {
    struct Row: Identifiable, Equatable {
        let id: String
        /// The catalog key, for the measure's picture and colour.
        let key: String
        let title: String
        let icon: String
        /// The daily values of both spans, oldest first; `split` is the first index of the recent span.
        let values: [Double]
        let split: Int
        let beforeMean: Double
        let nowMean: Double
        let before: String
        let now: String
        /// Relative change, -1...+inf.
        let change: Double
        let verdict: Verdict
        /// The source it was read from, so a tap opens the same series.
        var source: String = ""
    }

    /// The verdicts, the measures and their order are the shared core's (`WhatChanged`), so Android's card
    /// reads the same rows; only the wording and the formatting are this screen's.
    typealias Verdict = WhatChanged.Verdict

    /// The span in a word and the measure behind it.
    static func headline(_ rows: [Row]) -> (title: String, detail: String) {
        let resolved = WhatChanged.resolve(verdicts: rows.map(\.verdict))
        guard let index = resolved.leadIndex else {
            return (String(localized: "Steady"), String(localized: "No real change. Steady is good when the level is where you want it."))
        }
        let top = rows[index]
        switch resolved.headline {
        case .strong:
            return (String(localized: "Strong stretch"), String(localized: "\(top.title) improved the most."))
        case .tougher:
            return (String(localized: "Tougher stretch"), String(localized: "\(top.title) needs the most attention."))
        case .mixed, .steady:
            return (String(localized: "Mixed picture"), String(localized: "\(top.title) moved the most."))
        }
    }

    /// A category's mark: the measure's symbol in its colour, in a column as wide as the old square so rows still
    /// line up. The coloured square behind it went in the calm-chrome round (owner 2026-12-14).
    static func categoryMark(_ symbol: String, tint: Color, size: CGFloat = 32) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size * 0.8, height: size)
            .accessibilityHidden(true)
    }

    // MARK: - Data

    /// The measures that moved over `span` days against the span before, largest move first. The one
    /// reading behind the card; the comparison, the verdicts and
    /// the order are the shared core's (`WhatChanged.summarize`), the same Android's card reads.
    static func rows(repo: Repository, span: Int) async -> [Row] {
        var series: [String: [(day: String, value: Double)]] = [:]
        var metrics: [String: MetricDescriptor] = [:]
        for m in WhatChanged.measures {
            guard let d = MetricCatalog.metric(key: m.key, source: m.source) else { continue }
            metrics[m.key] = d
            series[m.key] = await repo.exploreSeries(key: m.key, source: m.source,
                                                     days: WhatChanged.readDays(forSpan: span))
        }
        let today = Repository.localDayKey(Date())
        return WhatChanged.summarize(series: series, span: span, today: today).rows.compactMap { core in
            metrics[core.key].map { row(core, metric: $0) }
        }
    }

    private static func row(_ core: WhatChanged.Row, metric: MetricDescriptor) -> Row {
        Row(id: metric.id, key: core.key, title: metric.title, icon: metric.icon, values: core.values, split: core.split,
            beforeMean: core.beforeMean, nowMean: core.nowMean, before: format(core.beforeMean, metric),
            now: format(core.nowMean, metric), change: core.change, verdict: core.verdict,
            source: core.source)
    }

    /// Minutes as hours and minutes, everything else with the catalog's precision and unit.
    private static func format(_ value: Double, _ metric: MetricDescriptor) -> String {
        if metric.unit == "min" {
            let total = Int(value.rounded())
            return "\(total / 60):\(String(format: "%02d", total % 60)) h"
        }
        let decimals = metric.unit == "/100" ? 0 : metric.decimals
        let number = value.formatted(.number.precision(.fractionLength(decimals)).locale(AppLanguage.activeLocale))
        switch metric.unit {
        case "", "/100", "/3", "/5": return number
        default: return "\(number) \(metric.unit)"
        }
    }
}

/// Each measure's picture: its symbol large on a glowing disc in the measure's own colour, with two small
/// motifs around it that say what the measure is about. Drawn, not a file, so it follows light and dark.
struct TrendIllustration: View {
    let key: String
    let up: Bool

    /// The measure's identity colour across Trends, so a tab carries more than two hues.
    static func color(_ key: String) -> Color {
        switch key {
        case "recovery": return StrandPalette.chargeColor
        case "hrv": return StrandPalette.metricPurple
        case "rhr": return StrandPalette.metricRose
        case "sleep_total_min": return StrandPalette.restColor
        case "sleep_consistency": return .indigo
        case "stress": return StrandPalette.metricCyan
        case "steps": return StrandPalette.metricAmber
        case "strain": return StrandPalette.effortColor
        case "resp_rate": return .teal
        default: return .pink
        }
    }

    /// The measure's main symbol, for its category mark.
    static func symbol(_ key: String, up: Bool) -> String { TrendIllustration(key: key, up: up).motif.main }

    private var motif: (main: String, a: String, b: String) {
        switch key {
        case "recovery": return ("bolt.heart.fill", "sparkle", "sun.max.fill")
        case "hrv": return ("waveform.path.ecg", "heart.fill", "sparkle")
        case "rhr": return ("heart.fill", "waveform.path.ecg", "sparkle")
        case "sleep_total_min": return ("moon.zzz.fill", "star.fill", "sparkle")
        case "sleep_consistency": return ("bed.double.fill", "alarm.fill", "star.fill")
        case "stress": return (up ? "cloud.bolt.fill" : "leaf.fill", "wind", "sparkle")
        case "steps": return ("figure.walk", "shoeprints.fill", "sun.max.fill")
        case "strain": return ("flame.fill", "bolt.fill", "sparkle")
        case "resp_rate": return ("lungs.fill", "wind", "sparkle")
        default: return ("scalemass.fill", "leaf.fill", "sparkle")
        }
    }

    var body: some View {
        CoachPicture(main: motif.main, accentA: motif.a, accentB: motif.b, tint: Self.color(key))
    }
}

/// The coach cards' picture: a symbol large on a glowing disc in a given colour, with two small motifs
/// around it, breathing gently. Drawn, not a file, so it follows light and dark and every size.
struct CoachPicture: View {
    let main: String
    let accentA: String
    let accentB: String
    let tint: Color
    @State private var lift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                // A faint halo, not a glow: Apple's symbols sit on colour, they do not shine.
                Circle().fill(tint.opacity(0.14)).blur(radius: side * 0.12).scaleEffect(0.95)
                Circle()
                    .fill(tint)
                    .frame(width: side * 0.78, height: side * 0.78)
                    .shadow(color: tint.opacity(0.22), radius: side * 0.05, y: side * 0.03)
                Image(systemName: main)
                    .font(.system(size: side * 0.34, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                    .offset(y: lift ? -2 : 1)
                Image(systemName: accentA)
                    // One icon style per level: every badge glyph filled, never a mix of outline and filled.
                    .symbolVariant(.fill)
                    .font(.system(size: side * 0.15, weight: .bold))
                    .foregroundStyle(tint)
                    .padding(side * 0.06)
                    .background(Circle().fill(StrandPalette.surfaceBase))
                    .shadow(color: tint.opacity(0.3), radius: 4, y: 2)
                    .offset(x: side * 0.33, y: -side * 0.30)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
        .onAppear {
            guard !motion.poseStill(reduceMotion) else { return }
            // A short float as the page opens, then still. Endless, it redrew for as long as the page was open, also
            // scrolled out of sight: Today idled at 18 to 20 % of a core for a symbol moving three points
            // (2026-12-22). An odd count, so the last pass ends where the state says.
            withAnimation(.easeInOut(duration: 2.4).repeatCount(3, autoreverses: true)) { lift = true }
        }
    }
}

/// The three sizes a coach picture comes in, so the same picture never appears at a dozen near-equal sizes.
enum CoachPictureSize {
    /// Tiles, routines, devices.
    static let small: CGFloat = 56
    /// Page heads and banners.
    static let medium: CGFloat = 72
    /// Coach cards and empty states.
    static let large: CGFloat = 96
}
