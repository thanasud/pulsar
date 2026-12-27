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
}

/// The old name, kept so the tiles of other packages (Today's widgets, Health's measure tiles) compile unchanged.
typealias ForgeFocusView = ForgeMeasureFormat
#endif
