import SwiftUI
import MuscleMap
import StrandDesign
import StrandTraining

enum TrainingMuscleMapAppearance {
    /// Under the redesign's chrome a share reads as one violet ramp (strength's colour there), and a selected
    /// muscle is outlined in the text colour: its ember accent drew a brown rim that read as an error.
    private static var forge: Bool { NoopVisualStyle.skin == .forge }
    /// The lit muscles take the Training area's orange (2026-12-05): worked muscles are load, which reads warm, and
    /// graphite sat too close to the figure's own shading. From the design system, so Android's generated token
    /// draws the same figure in the same colour.
    private static let forgeStrength = StrandPalette.forgeTrainingAccent

    /// The colour training work is drawn in: the lit muscles, a plan's training days, a session's
    /// figure. One place, so the pictures of one subject are one colour.
    static var accent: Color { forge ? forgeStrength : StrandPalette.strengthColor }

    static var scale: HeatmapColorScale {
        forge
            ? HeatmapColorScale(colors: [StrandPalette.hairline, forgeStrength.opacity(0.45), forgeStrength],
                                interpolation: .easeInOut)
            : HeatmapColorScale(colors: [StrandPalette.hairline, StrandPalette.metricCyan,
                                         StrandPalette.accent, StrandPalette.effortColor],
                                interpolation: .easeInOut)
    }

    static var style: BodyViewStyle {
        BodyViewStyle(
            defaultFillColor: StrandPalette.hairline.opacity(0.65),
            strokeColor: StrandPalette.textTertiary.opacity(0.22), strokeWidth: 0.5,
            selectionColor: forge ? forgeStrength : StrandPalette.accent,
            selectionStrokeColor: forge ? StrandPalette.textPrimary : StrandPalette.accent, selectionStrokeWidth: 1.5,
            headColor: StrandPalette.hairline.opacity(0.75),
            hairColor: StrandPalette.textTertiary.opacity(0.45))
    }

    static func muscle(_ id: String) -> Muscle? { TrainingMuscleMapIds.muscle(id) }

    static func intensities(_ values: [String: Double]) -> [MuscleIntensity] {
        TrainingMuscleMapIds.intensities(values)
    }

    static func boundedIntensities(_ values: [String: Double]) -> [MuscleIntensity] {
        var merged: [Muscle: Double] = [:]
        for (key, value) in values {
            guard let muscle = muscle(key) else { continue }
            merged[muscle] = max(merged[muscle] ?? 0, min(1, max(0, value)))
        }
        return merged.map { MuscleIntensity(muscle: $0.key, intensity: $0.value) }
    }

    static func ids(for renderedMuscle: Muscle) -> [String] {
        TrainingMuscleCatalog.all.compactMap { muscle($0.id) == renderedMuscle ? $0.id : nil }
    }
}

struct TrainingMiniMusclePreview: View {
    let values: [String: Double]

    var body: some View {
        HStack(spacing: 2) {
            body(.front)
            body(.back)
        }
        .frame(width: 72, height: 82)
        .accessibilityLabel(String(localized: "Planned muscle involvement"))
    }

    private func body(_ side: BodySide) -> some View {
        MuscleMap.BodyView(gender: .male, side: side, style: TrainingMuscleMapAppearance.style)
            .heatmap(TrainingMuscleMapAppearance.intensities(values),
                     colorScale: TrainingMuscleMapAppearance.scale)
            .showSubGroups()
    }
}

/// The shared detailed muscle map for every strength source. It deliberately does not split left and
/// right: the logs describe an exercise, not side-specific anatomy evidence.
struct TrainingMuscleMapCard: View {
    let history: ResolvedStrengthHistory
    @State private var showingDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Muscle analytics", overline: "All strength sources")
            NoopCard {
                VStack(alignment: .leading, spacing: NoopMetrics.space3) {
                    MuscleAnalyticsSurface(history: history, compact: true)
                    NoopButton("Explore muscles", systemImage: "figure.strengthtraining.traditional",
                               kind: .secondary) {
                        showingDetails = true
                    }
                }
            }
        }
        .sheet(isPresented: $showingDetails) {
            NavigationStack { MuscleAnalyticsView(history: history) }
        }
    }
}

struct TrainingActivityHeatmap: View {
    let days: [TrainingActivityDay]

    var body: some View {
        let values = days
        let activeDays = values.filter { $0.minutes > 0 }.count
        let totalMinutes = values.reduce(0) { $0 + $1.minutes }
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            SectionHeader("Consistency", overline: "Past year",
                          trailing: NoopVisualStyle.skin == .forge ? String(localized: "Past year") : nil)
            NoopCard {
                VStack(alignment: .leading, spacing: 8) {
                    // Each column is one calendar week starting on the chosen training week start, so a
                    // row always holds the same weekday. The whole year fits the card's width: fixed 7 pt
                    // squares made it ~580 pt wide, so every phone showed a cut-off strip that had to be
                    // scrolled, a small one most of all. The squares scale with the width instead.
                    let columns = max(1, Int((Double(values.count) / 7).rounded(.up)))
                    Canvas { context, size in
                        let pitch = size.width / CGFloat(columns)
                        let gap = max(1, pitch * 0.22)
                        let cell = pitch - gap
                        for (index, value) in values.enumerated() {
                            let rect = CGRect(x: CGFloat(index / 7) * pitch,
                                              y: CGFloat(index % 7) * pitch,
                                              width: cell, height: cell)
                            context.fill(Path(roundedRect: rect, cornerRadius: min(2, cell * 0.25)),
                                         with: .color(color(minutes: value.minutes)))
                        }
                    }
                    .aspectRatio(CGFloat(columns) / 7, contentMode: .fit)
                    // 370 unlabeled squares are not navigable with VoiceOver; one summary carries the facts.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Training days in the past year: \(activeDays). Time logged: \(durationText(totalMinutes))."))
                    Text(NoopVisualStyle.skin == .forge
                         ? String(localized: "A stronger colour means more minutes. Empty days are rest or no workout.")
                         : String(localized: "Darker squares mean more time logged. Empty days are rest or no workout."))
                        .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                }
            }
        }
    }

    private func durationText(_ minutes: Double) -> String {
        Duration.seconds(Int((minutes * 60).rounded()))
            .formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    private func color(minutes: Double) -> Color {
        guard minutes > 0 else { return StrandPalette.hairline.opacity(0.55) }
        let fraction = min(1, max(0.18, minutes / 90))
        return StrandPalette.accent.opacity(0.25 + fraction * 0.75)
    }

}
