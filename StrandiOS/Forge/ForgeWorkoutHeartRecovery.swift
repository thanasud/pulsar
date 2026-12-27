#if os(iOS)
import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign

/// Heart rate after training over time (wave 2, the long view), on the Workouts page: how far the pulse fell in the
/// first minute after the recent sessions, the sessions before them beside it, and a small bar per session. The
/// figures are the core's (`HeartRateRecoveryHistoryRead`), every one with the sessions it rests on; no fitness verdict.
/// Hidden until enough sessions were measured. Android: `ForgeHeartRecoveryCard` in `ForgeWorkouts.kt`.
struct ForgeWorkoutHeartRecovery: View {
    @EnvironmentObject private var repo: Repository
    @StateObject private var profile = ProfileStore()
    @State private var summary: HeartRateRecoveryHistory.Summary?

    var body: some View {
        Group {
            if let summary, let recent = summary.recentDrop {
                card(summary, recent: recent)
            }
        }
        .taskEvenWhileEmpty(id: repo.refreshSeq) { await load() }
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        summary = await HeartRateRecoveryHistoryRead.read(reader: repo.storeReader(store), maxHR: Double(profile.hrMax),
                                                          dismissedDetectedSpans: repo.dismissedDetectedWorkoutSpans)
    }

    private func card(_ s: HeartRateRecoveryHistory.Summary, recent: Int) -> some View {
        // The newest twenty first-minute drops, oldest on the left.
        let bars = Array(s.sessions.compactMap(\.dropOneMinute).prefix(20).reversed())
        let top = max(1, bars.max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Heart rate after training").font(.system(.headline)).foregroundStyle(ForgeColor.text)
            Text("Falls by about \(recent) beats in the first minute, the middle of the last \(s.recentCount) sessions.")
                .font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if let earlier = s.earlierDrop {
                Text("The \(s.earlierCount) sessions before: about \(earlier) beats.")
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
            }
            if bars.count >= 2 {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { _, drop in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(ForgeColor.effort.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(4, 44 * CGFloat(max(0, drop)) / CGFloat(top)))
                    }
                }
                .frame(height: 44, alignment: .bottom)
                .accessibilityHidden(true)
            }
            Text("Only sessions that ended hard enough, with the pulse recorded right after, count. Forge reads no fitness verdict from this.")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }
}
#endif
