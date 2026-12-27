#if os(iOS)
import SwiftUI
import StrandDesign

// Analysis migration required: no. Shows a download's progress; no stored or derived value changes.

/// The strap's first history download on Today (package E, 2026-12-17): "Loading strap history: 40 %" while the
/// first week runs and the strap is handing over its history, so a new wearer sees that something is happening
/// instead of an empty page. The percent comes from the window the strap reported at connect and the newest record
/// banked so far (`FirstWeekLine.historyPercent`); without that window the line says it is loading without a number.
/// It owns its `LiveState` observation, so Today does not re-render for every chunk.
struct ForgeFirstSyncLine: View {
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var repo: Repository

    var body: some View {
        if live.backfilling, let text = line {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(ForgeColor.accent)
                    .accessibilityHidden(true)
                Text(text)
                    .font(ForgeFont.caption)
                    .foregroundStyle(ForgeColor.secondaryOnPicture)
                    .fixedSize(horizontal: false, vertical: true)
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        }
    }

    /// The loading line, through the same resolver as the first-week line, or nil once the first week is over.
    private var line: String? {
        let percent = FirstWeekLine.historyPercent(oldestUnix: live.strapRange?.oldestUnix,
                                                   newestUnix: live.strapRange?.newestUnix,
                                                   frontierUnix: live.historyFrontierUnix)
        let state = FirstWeekLine.state(days: repo.days, todayKey: Repository.logicalDayKey(Date()),
                                        startDay: UserDefaults.standard.string(forKey: FirstWeekLine.startDayKey),
                                        loading: .some(percent))
        guard let state, case .loadingHistory = state else { return nil }
        return FirstWeekLine.text(state)
    }
}
#endif
