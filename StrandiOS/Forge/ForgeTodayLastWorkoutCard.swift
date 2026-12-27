#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore

/// The body of the wide latest-workout card: how long it was as the one figure, its Effort at the right, the sport's
/// symbol with the session's name, when it was, and where the pulse was in the zone bar.
struct ForgeLastWorkoutCard: View {
    let row: WorkoutRow
    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    var body: some View {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let minutes = (row.durationS ?? Double(max(row.endTs - row.startTs, 0))) / 60
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: Self.length(minutes))
                        .font(ForgeFont.figure(28)).foregroundStyle(ForgeColor.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 8)
                    if let strain = row.strain {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(DomainTheme.effort.productName).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            Text(ForgeToday.effortText(strain, scale: UnitPrefs.resolveEffortScale(effortScaleRaw)))
                                .font(ForgeFont.body.weight(.semibold).monospacedDigit()).foregroundStyle(ForgeColor.text)
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // The sport's symbol in its colour, no square behind it (calm-chrome round, 2026-12-14).
                    WorkoutTypeIcon(workoutType: row.sport, size: 15, weight: .semibold,
                                    color: AppleInspiredColors.role(forSport: row.sport).color)
                        .accessibilityHidden(true)
                    Text(Repository.sessionName(row, titles: repo.sessionTitles))
                        .font(ForgeFont.rowLabel).foregroundStyle(ForgeColor.text)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                Text(verbatim: LiquidTodayView.workoutDayText(start) + " "
                     + start.formatted(.dateTime.hour().minute().locale(AppLanguage.activeLocale)))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            // Where the effort went: the heart-rate zones of the session, when it stored them.
            if let zones = WorkoutZones.percents(row.zonesJSON) {
                ForgeZoneBar(percents: zones, minutes: minutes)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "56 min", "1 h 12 min": the length with its units, so it never reads as a time of day.
    static func length(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        if total < 60 { return String(localized: "\(total) min") }
        return total % 60 == 0 ? String(localized: "\(total / 60) h")
            : String(localized: "\(total / 60) h \(total % 60) min")
    }
}
#endif
