import SwiftUI
import StrandDesign
import WhoopProtocol

/// How old this testing build is, for About and the Settings hub. One resolver over the build stamp and one
/// clock, so the line under About and the note above the hub cannot name two different ages. The rules
/// (what a stamp says, when a build counts as old) are `BuildFreshness` in the core.
enum BuildAge {
    struct Reading: Equatable {
        /// The UTC day the build was made.
        let builtOn: Date
        let ageDays: Int
        let stale: Bool
    }

    /// Nil for a release, and for a build without a dated stamp.
    static func reading(stamp: String? = LiveState.buildStamp, now: Date = Date()) -> Reading? {
        guard let parsed = BuildFreshness.parse(stamp), parsed.isTesting else { return nil }
        let today = BuildFreshness.utcDay(now)
        guard let age = BuildFreshness.ageDays(buildDay: parsed.day, today: today),
              let day = BuildFreshness.dayNumber(parsed.day) else { return nil }
        return Reading(builtOn: Date(timeIntervalSince1970: TimeInterval(day) * 86_400), ageDays: age,
                       stale: BuildFreshness.isStale(parsed, today: today))
    }

    /// "12 Dec 2026", in the stamp's own calendar day.
    static func dayText(_ reading: Reading) -> String {
        reading.builtOn.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted,
                                                   timeZone: TimeZone(identifier: "UTC")!))
    }

    /// "7 days ago", "yesterday", "today", in the reader's language.
    static func agoText(_ reading: Reading) -> String {
        let f = RelativeDateTimeFormatter()
        f.dateTimeStyle = .named
        f.unitsStyle = .full
        return f.localizedString(from: DateComponents(day: -reading.ageDays))
    }
}

/// The line under the version in About: which day the testing build is from, in words.
struct BuildAgeLine: View {
    let reading: BuildAge.Reading

    var body: some View {
        Text("Testing build from \(BuildAge.dayText(reading)) (\(BuildAge.agoText(reading)))")
            .font(StrandFont.footnote)
            .foregroundStyle(reading.stale ? StrandPalette.statusWarningForeground : StrandPalette.textSecondary)
    }
}

/// Above the Settings groups, only for a testing build from two weeks on. The app cannot know whether a newer
/// testing build exists (it reads only releases), so it says "may"; the row opens About, where Check for updates
/// shows the newest release.
struct StaleBuildNote: View {
    let reading: BuildAge.Reading

    var body: some View {
        NoopCard(padding: 0, cornerRadius: NoopMetrics.groupedRadius) {
            NavigationLink(value: SettingsPage.about) {
                HStack(alignment: .top, spacing: NoopMetrics.space3) {
                    Image(systemName: "clock.badge.exclamationmark")
                        .font(StrandFont.headline)
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                        Text("This testing build was made \(BuildAge.agoText(reading)).")
                            .font(StrandFont.body)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text("A newer testing build or a release may be out. Check for updates under About shows the newest release.")
                            .font(StrandFont.subhead)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: NoopMetrics.space2)
                    Image(systemName: "chevron.right")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, NoopMetrics.space4)
                .padding(.vertical, NoopMetrics.space3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
