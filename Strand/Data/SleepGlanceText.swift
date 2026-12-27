import Foundation
import StrandCore

/// The words of `SleepGlance` for the Last night and the Sleep duration cards, written once for both phones (Android
/// reads them through the core op `sleep.glance`). Analysis migration required: no.
enum SleepGlanceText {
    /// "52 min longer than usual", "about usual", or nil while there is no usual to compare with.
    static func againstUsual(_ g: SleepGlance) -> String? {
        guard let delta = g.deltaMinutes else { return nil }
        if g.isUsual { return String(localized: "about usual") }
        let difference = MomentumBuilder.durationText(abs(delta))
        return delta > 0 ? String(localized: "\(difference) longer than usual")
                         : String(localized: "\(difference) shorter than usual")
    }

    /// "usually 7 h 40 min", nil without a usual.
    static func usual(_ g: SleepGlance) -> String? {
        g.usualMinutes.map { String(localized: "usually \(MomentumBuilder.durationText($0))") }
    }

    /// The highest whole hour the week's bars need, never under eight, so a normal week keeps one scale.
    static func axisHours(_ g: SleepGlance) -> Int {
        let top = max(g.week.compactMap(\.minutes).max() ?? 0, g.usualMinutes ?? 0)
        let hours = max(8, Int((Double(top) / 60).rounded(.up)))
        return hours % 2 == 0 ? hours : hours + 1
    }
}
