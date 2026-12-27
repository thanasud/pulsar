#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

/// How a catalogue measure reads on a Forge tile: its figure and its unit in the wearer's units. The Health tab's
/// area pages these helpers were born on are gone (navigation round 2026-12-17: every health feature is listed once
/// under "All in Health"); the tiles on Today and Health still format through here.
enum ForgeMeasureFormat {
    /// Minutes read as hours and minutes; everything else with the catalog's own precision.
    static func format(_ v: Double?, _ m: MetricDescriptor) -> String? {
        guard let v else { return nil }
        if m.unit == "min" {
            let total = Int(v.rounded())
            return "\(total / 60):\(String(format: "%02d", total % 60))"
        }
        let decimals = m.unit == "/100" ? 0 : m.decimals
        let text = (v * massFactor(m)).formatted(.number.precision(.fractionLength(decimals)).locale(AppLanguage.activeLocale))
        // Skin temperature is stored either absolute (imports) or as a change from the wearer's usual: a
        // change carries its sign, so "+0.1 °C" is not read as a body at a tenth of a degree, nor as a
        // second, different temperature beside the Health tab's "33.9 °C".
        if m.key == "skin_temp", v < 20, v >= 0 { return "+" + text }
        return text
    }

    /// What a stored value is multiplied by to be shown: a mass is kept in kilograms and read in the wearer's unit.
    static func massFactor(_ m: MetricDescriptor?) -> Double {
        m?.unit == "kg" && UnitPrefs.currentSystem() == .imperial ? UnitFormatter.kgToPounds(1) : 1
    }

    static func unit(_ m: MetricDescriptor) -> String {
        switch m.unit {
        case "min": return "h"
        // A score out of 100 reads by itself; "0.7" on a 0 to 3 scale needs its ceiling beside it.
        case "/100": return ""
        case "/3", "/5": return m.unit
        case "kg": return UnitFormatter.massUnit(UnitPrefs.currentSystem())
        default: return m.unit
        }
    }
<<<<<<< HEAD

    @ViewBuilder private func link(_ l: FocusLink) -> some View {
        let row = ForgeRow(systemImage: l.symbol, tint: l.tint, title: l.title, subtitle: l.subtitle)
        switch l.target {
        case .forge(let r): NavigationLink(value: r) { row }.buttonStyle(.plain)
        case .tab(let r): NavigationLink(value: r) { row }.buttonStyle(.plain)
        case .more(let r): NavigationLink(value: r) { row }.buttonStyle(.plain)
        }
    }

    private var links: [FocusLink] {
        switch area {
        case .fitness:
            return [FocusLink(title: String(localized: "Cardio"), subtitle: String(localized: "Load, pace and bests"), symbol: "figure.run", tint: ForgeColor.effort, target: .tab(.cardio)),
                    FocusLink(title: String(localized: "Strength"), subtitle: String(localized: "Volume, sessions and muscles"), symbol: "dumbbell.fill", tint: ForgeColor.rest, target: .forge(.strength)),
                    FocusLink(title: String(localized: "Training load"), subtitle: String(localized: "Both lanes against your usual"), symbol: "chart.bar.fill", tint: ForgeColor.effort, target: .tab(.trainingLoad)),
                    FocusLink(title: String(localized: "Workouts"), subtitle: String(localized: "Thirteen weeks at a glance"), symbol: "calendar", tint: ForgeColor.effort, target: .forge(.workouts))]
        case .sleep:
            return [FocusLink(title: String(localized: "Sleep details"), subtitle: String(localized: "Every night, stages and history"), symbol: "bed.double.fill", tint: ForgeColor.rest, target: .tab(.sleep)),
                    FocusLink(title: String(localized: "Smart alarm"), subtitle: String(localized: "Wake window and wind-down"), symbol: "alarm.fill", tint: ForgeColor.rest, target: .more(.alarms))]
        case .vitals:
            return [FocusLink(title: String(localized: "Heart rate"), subtitle: String(localized: "The whole day, beat by beat"), symbol: "waveform.path.ecg", tint: .red, target: .tab(.fullDayChart)),
                    FocusLink(title: String(localized: "Heart rhythm"), subtitle: String(localized: "Beat to beat, experimental"), symbol: "waveform.path", tint: .pink, target: .more(.rhythm))]
        case .body:
            return [FocusLink(title: String(localized: "Weight"), subtitle: String(localized: "Weigh-ins and trend"), symbol: "scalemass.fill", tint: .indigo, target: .tab(.weight)),
                    FocusLink(title: String(localized: "Body"), subtitle: String(localized: "Measurements and composition"), symbol: "figure.stand", tint: .teal, target: .more(.body)),
                    FocusLink(title: String(localized: "Energy"), subtitle: String(localized: "Burned and eaten"), symbol: "flame.fill", tint: .orange, target: .tab(.energy)),
                    FocusLink(title: String(localized: "Water"), subtitle: String(localized: "Today and the last week"), symbol: "drop.fill", tint: .blue, target: .tab(.hydration)),
                    FocusLink(title: String(localized: "Health records"), subtitle: String(localized: "Blood tests, blood pressure, measurements"), symbol: "testtube.2", tint: .purple, target: .more(.labBook))]
                + (!cycleHidden && (cycleEnabled || profile.cycleAwarenessApplies)
                   ? [FocusLink(title: String(localized: "Cycle"), subtitle: String(localized: "Phase, period and your nights"), symbol: "drop.circle.fill", tint: ForgeColor.cyclePeriod, target: .forge(.cycle))]
                   : [])
        case .mind:
            return [FocusLink(title: String(localized: "Stress"), subtitle: String(localized: "Through the day"), symbol: "bolt.heart.fill", tint: .orange, target: .tab(.stress)),
                    FocusLink(title: String(localized: "Breathe"), subtitle: String(localized: "Guided breathing"), symbol: "wind", tint: .teal, target: .more(.breathe)),
                    FocusLink(title: String(localized: "What works"), subtitle: String(localized: "What helps you, what hurts you"), symbol: "lightbulb.fill", tint: .yellow, target: .more(.insightsHub)),
                    FocusLink(title: String(localized: "Journal"), subtitle: String(localized: "Habits and experiments"), symbol: "book.closed.fill", tint: .brown, target: .more(.insights)),
                    FocusLink(title: String(localized: "Momentum"), subtitle: String(localized: "What matters most right now"), symbol: "bolt.horizontal", tint: .orange, target: .more(.momentum))]
        case .more:
            var out = [FocusLink(title: String(localized: "Trends"), subtitle: String(localized: "Charge, Effort and Rest over months"), symbol: "chart.line.uptrend.xyaxis", tint: ForgeColor.charge, target: .tab(.trends)),
                       FocusLink(title: String(localized: "All metrics"), subtitle: String(localized: "Every metric, compare freely"), symbol: "square.grid.2x2.fill", tint: .blue, target: .tab(.metricExplorer)),
                       FocusLink(title: String(localized: "Compare"), subtitle: String(localized: "Two metrics side by side"), symbol: "arrow.left.arrow.right", tint: .blue, target: .more(.compare)),
                       FocusLink(title: String(localized: "Daily rhythm"), subtitle: String(localized: "Your rhythm age from movement over the day"), symbol: "sun.and.horizon", tint: ForgeColor.charge, target: .more(.rhythmAge))]
            if healthspanEnabled {
                out.insert(FocusLink(title: "AgeLess", subtitle: String(localized: "Your health age"), symbol: "hourglass", tint: .mint, target: .forge(.ageless)), at: 0)
            }
            return out
        }
    }
=======
>>>>>>> v13.2.0-dx
}

/// The old name, kept so the tiles of other packages (Today's widgets, Health's measure tiles) compile unchanged.
typealias ForgeFocusView = ForgeMeasureFormat
#endif
