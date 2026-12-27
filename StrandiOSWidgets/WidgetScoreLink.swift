import SwiftUI
import StrandDesign

/// Where a tap on one score of a widget goes: that score's own page, through the deep link the fitness widgets
/// already use (`noop://metric/<catalog key>`, `FitnessWidgetLink`), so Charge opens Charge, Effort opens Effort and
/// Rest opens Rest instead of whatever page the app was left on.
enum WidgetScoreLink {
    static let charge = URL(string: "noop://metric/recovery")!
    static let effort = URL(string: "noop://metric/strain")!
    static let rest = URL(string: "noop://metric/sleep_performance")!
}

/// The age of the scores a widget shows, in the watch's words (`WidgetSnapshot.scoresAge`, `ScoreFreshness`): nothing
/// while they are today's, "Yesterday" or a weekday once they are older. In the first nights, when there is no Charge
/// yet, it says how many nights are left.
struct WidgetScoreAge: View {
    let snapshot: WidgetSnapshot
    let now: Date
    var font: Font = .system(size: 11, weight: .semibold)

    var body: some View {
        if let age = snapshot.scoresAge(now: now) {
            Text(age)
                .font(font)
                .foregroundStyle(StrandPalette.textTertiary)
                .lineLimit(1)
                .accessibilityLabel(Text(String(localized: "Scores from \(age)")))
        } else if let wait = snapshot.chargeWait {
            Text(wait)
                .font(font)
                .foregroundStyle(StrandPalette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

extension WidgetSnapshot {
    /// "Recovery in 2 nights" while the first Charge is still being learned, under the wearer's name for the score.
    var chargeWait: String? {
        chargeNightsShown.map { String(localized: "\(DomainTheme.charge.productName) in \($0) nights") }
    }

    /// "in 2 nights", for a widget that already names the score beside it.
    var chargeWaitShort: String? { chargeNightsShown.map { String(localized: "in \($0) nights") } }

    private var chargeNightsShown: Int? { recovery == nil ? chargeNightsLeft : nil }
}
